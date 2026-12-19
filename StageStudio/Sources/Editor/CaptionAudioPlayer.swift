import AVFoundation
import Combine
import Foundation

/// 字幕与舞台提示工具专用：多时间基准换算（页内秒 / 原曲秒 / 小节拍位）。
enum CaptionTimebase {
    static func describe(pageTime: Double, page: StagePage) -> String {
        let clamped = max(0, pageTime)
        var parts = [L("页内 ", "Slide ") + CaptionTiming.display(clamped)]
        if let music = page.musicLayer {
            let source = max(0, clamped - music.start + music.trimStart)
            parts.append(L("原曲 ", "Track ") + CaptionTiming.display(source))
            if let game = page.game, game.typeID == ClapGameModule.typeID,
               let config = try? game.settings.read(RhythmConfig.self),
               let map = try? RhythmTempoMap(bpm: config.bpm, firstBeat: config.firstBeat + config.offsetMS / 1000, points: config.tempoPoints) {
                let beat = max(0, map.beat(atTime: source))
                let bar = Int(floor(beat / Double(max(1, config.beatsPerBar)))) + 1
                let b = Int(floor(beat)) % max(1, config.beatsPerBar) + 1
                parts.append(L("第 \(bar) 小节 第 \(b) 拍", "Bar \(bar) · Beat \(b)"))
            } else if let bpm = music.musicBPM, bpm.isFinite, (1...600).contains(bpm) {
                let first = music.musicFirstBeat ?? 0
                let beat = max(0, (source - first) * bpm / 60.0)
                let bar = Int(floor(beat / 4.0)) + 1
                let b = Int(floor(beat)) % 4 + 1
                parts.append(L("第 \(bar) 小节 第 \(b) 拍", "Bar \(bar) · Beat \(b)"))
            }
        }
        return parts.joined(separator: "  ·  ")
    }
}

/// 字幕试听以页面时间为主时钟，所有音视频轨道沿用演出的裁切、循环和增益规则。
final class CaptionAudioPlayer: ObservableObject {
    @Published private(set) var playing = false
    @Published private(set) var peaks: [Float] = []
    @Published private(set) var duration = 0.0
    @Published var rate: Double = 1 {
        willSet { if playing { position = currentTime; anchor = ProcessInfo.processInfo.systemUptime } }
        didSet { if playing { synchronize() } }
    }
    private struct Track {
        let cue: MediaCue
        let sourceDuration: Double
        let player: AVPlayer
    }
    private var tracks: [Track] = []
    private var waveform: MediaCue?
    private var waveformDuration = 0.0
    private var generation = UUID()
    private var timer: Timer?
    private var position = 0.0
    private var anchor = 0.0
    private var masterVolume = 1.0
    private var onTick: ((Double) -> Void)?
    private var currentTime: Double {
        position + (playing ? max(0, ProcessInfo.processInfo.systemUptime - anchor) * rate : 0)
    }

    func load(page: StagePage, assets: StudioAssets) {
        stop()
        generation = UUID()
        let token = generation
        tracks = []; peaks = []; duration = 0; waveform = nil
        masterVolume = page.mixVolume ?? 1
        for layer in page.layers where !layer.hidden && (layer.kind.isAudio || layer.kind == .video) {
            guard let id = layer.assetID, let url = assets.url(id), let length = assets.duration(id), length > 0 else { continue }
            let cue = MediaCue(id: layer.id, url: url, kind: layer.kind == .video ? .video : .sound,
                start: layer.start, duration: layer.duration, volume: layer.volume, fadeIn: layer.fadeIn,
                fadeOut: layer.fadeOut, loop: layer.loop, trimStart: layer.trimStart,
                loopStart: layer.loopStart, loopEnd: layer.loopEnd, loopCount: layer.loopCount,
                mix: layer.mix ?? ChannelMix())
            tracks.append(Track(cue: cue, sourceDuration: length, player: AVPlayer(url: url)))
            duration = max(duration, cue.start + MediaTimeline.length(cue: cue, sourceDuration: length))
        }
        duration = min(CaptionTiming.limit, max(duration, TimelineEditing.extent(page, durations: assets.durations)))
        guard let track = tracks.first(where: { $0.cue.id == page.musicLayer?.id }) ?? tracks.first else { return }
        waveform = track.cue; waveformDuration = track.sourceDuration
        let url = track.cue.url
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let file = try? AVAudioFile(forReading: url), file.length > 0,
                  let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8192) else { return }
            var values = Array(repeating: Float(0), count: min(1024, Int(file.length)))
            while file.framePosition < file.length {
                let offset = file.framePosition
                guard (try? file.read(into: buf, frameCount: AVAudioFrameCount(min(8192, file.length - offset)))) != nil,
                      buf.frameLength > 0, let channels = buf.floatChannelData else { break }
                TimelinePeaks.accumulate(channels[0], count: Int(buf.frameLength), offset: offset, total: file.length, into: &values)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                self.peaks = values
            }
        }
    }

    /// 波形也沿用播放源位置，入场前、出场后留空，循环显示相应源片段。
    func waveformPosition(at pageTime: Double) -> Double? {
        guard let waveform else { return nil }
        return MediaTimeline.sourcePosition(cue: waveform, sourceDuration: waveformDuration, elapsed: pageTime)
    }

    func peak(at pageTime: Double) -> Float? {
        guard !peaks.isEmpty,
              let source = waveformPosition(at: pageTime),
              waveformDuration > 0 else { return nil }
        return peaks[min(peaks.count - 1, max(0, Int(source / waveformDuration * Double(peaks.count))))]
    }

    func toggle(pageTime: Double, preferredUID: String? = nil, silent: Bool = false, onTick: @escaping (Double) -> Void) {
        if playing { stop(); return }
        guard duration > 0 else { return }
        for track in tracks {
            track.player.isMuted = silent
            track.player.audioOutputDeviceUniqueID = silent || preferredUID?.isEmpty == true ? nil : preferredUID
        }
        position = min(duration, max(0, pageTime))
        anchor = ProcessInfo.processInfo.systemUptime
        self.onTick = onTick
        playing = true
        synchronize(force: true)
        timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self, self.playing else { return }
            let time = min(self.duration, self.currentTime)
            self.onTick?(time)
            if time >= self.duration { self.stop() } else { self.synchronize() }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
    }

    private func synchronize(force: Bool = false) {
        let anySolo = tracks.contains { $0.cue.mix.participatesInSolo }
        for track in tracks {
            guard let source = MediaTimeline.sourcePosition(cue: track.cue, sourceDuration: track.sourceDuration, elapsed: currentTime) else {
                track.player.pause(); continue
            }
            track.player.volume = Float(masterVolume * MediaPlaybackPlan(cue: track.cue, sourceDuration: track.sourceDuration).gain(at: currentTime - track.cue.start, anySolo: anySolo))
            let actual = track.player.currentTime().seconds
            if force || !actual.isFinite || abs(actual - source) > 0.15 {
                track.player.seek(to: CMTime(seconds: source, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            track.player.rate = Float(rate)
        }
    }

    func seek(pageTime: Double) {
        position = min(duration, max(0, pageTime))
        anchor = ProcessInfo.processInfo.systemUptime
        if playing { synchronize(force: true) }
    }

    func stop() {
        position = currentTime
        timer?.invalidate(); timer = nil
        for track in tracks { track.player.pause() }
        playing = false
        onTick = nil
    }
    deinit { stop() }
}
