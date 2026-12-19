import AVFoundation
import Accelerate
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

/// 字幕与舞台提示面板的轻量有声播放器与波形读取器。
final class CaptionAudioPlayer: ObservableObject {
    @Published private(set) var playing = false
    @Published private(set) var peaks: [Float] = []
    @Published private(set) var duration = 0.0
    @Published var rate: Double = 1.0 {
        didSet {
            player?.rate = Float(rate)
        }
    }
    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var musicStart = 0.0
    private var trimStart = 0.0
    private var onTick: ((Double) -> Void)?

    func load(page: StagePage, assets: StudioAssets) {
        stop()
        peaks = []
        duration = 0
        guard let track = page.musicLayer ?? page.layers.first(where: { $0.kind.isAudio && !$0.hidden }),
              let id = track.assetID, let url = assets.url(id) else { return }
        musicStart = track.start
        trimStart = track.trimStart
        if let p = try? AVAudioPlayer(contentsOf: url) {
            p.enableRate = true
            p.prepareToPlay()
            player = p
            duration = p.duration
        }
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
            let total = Double(file.length) / file.processingFormat.sampleRate
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.peaks = values
                if self.duration <= 0 { self.duration = total }
            }
        }
    }

    func toggle(pageTime: Double, onTick: @escaping (Double) -> Void) {
        if playing { stop(); return }
        guard let player else { return }
        let source = max(0, min(player.duration - 0.05, pageTime - musicStart + trimStart))
        player.currentTime = source
        player.rate = Float(rate)
        player.play()
        self.onTick = onTick
        playing = true
        timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            guard let self, let p = self.player, self.playing else { return }
            if !p.isPlaying {
                self.stop()
                return
            }
            let pt = max(0, p.currentTime - self.trimStart + self.musicStart)
            self.onTick?(pt)
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
    }

    func seek(pageTime: Double) {
        guard let player else { return }
        let source = max(0, min(player.duration, pageTime - musicStart + trimStart))
        player.currentTime = source
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        player?.stop()
        if playing { playing = false }
    }

    deinit { stop() }
}
