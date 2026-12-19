import AppKit
import AVFoundation

typealias PlaybackMusicStatus = MediaMusicStatus

/// 演出使用 AVFoundation；无声排练使用同一个页面时基与判定，不访问音频设备。
protocol PlaybackTransport: AnyObject {
    var elapsed: Double { get }
    var isPlaying: Bool { get }
    var lastError: String? { get }
    var masterVolume: Double { get set }
    var mixerChannels: [MixerChannel] { get }
    func setChannelMix(for cueID: UUID, volume: Double, mix: ChannelMix)
    var outputLatency: Double { get }
    func prepare(cues: [MediaCue], clapURL: URL?, eventSounds: [String: URL]) throws
    func play(from: Double, atHostUptime: Double?) throws
    func elapsed(atHostUptime time: Double) -> Double?
    func pause()
    func resume() throws
    func stop()
    func recover() throws
    func playClap(volume: Double)
    func playEvent(_ name: String, volume: Double)
    func setMusicGain(_ gain: Double, fadeDuration: Double)
    func videoFrame(for cueID: UUID) -> CGImage?
    func prepare(cues: [MediaCue], clapURL: URL?, eventSounds: [String: URL], preservingMusic: Bool) throws
    func preloadMusic(url: URL) throws
    func preloadResult(url: URL) throws
    func switchMusic(to url: URL, volume: Double) throws
    func playResult(url: URL, volume: Double) throws
    func releaseLoop(cueID: UUID?, mode: MediaLoopExit) throws
    func naturalEnd(for cueID: UUID) -> Bool
    func position(for cueID: UUID) -> Double?
    var primaryMusicEnded: Bool { get }
    func musicStatus(for cueID: UUID?) -> PlaybackMusicStatus?
    func currentAudioSpectrum() -> AudioSpectrumSnapshot?
    func currentAudioSpectrum(for cueID: UUID?) -> AudioSpectrumSnapshot?

}
extension PlaybackTransport {
    var mixerChannels: [MixerChannel] { [] }
    func setChannelMix(for cueID: UUID, volume: Double, mix: ChannelMix) {}
    func prepare(cues: [MediaCue], clapURL: URL?, eventSounds: [String: URL], preservingMusic: Bool) throws {
        try prepare(cues: cues, clapURL: clapURL, eventSounds: eventSounds)
    }
    func preloadMusic(url: URL) throws {}
    func preloadResult(url: URL) throws {}
    func switchMusic(to url: URL, volume: Double) throws { throw StudioError.invalid(L("此播放设备不支持切换结算音乐。", "This device can’t switch to outcome music.")) }
    func playResult(url: URL, volume: Double) throws { throw StudioError.invalid(L("此播放设备不支持结算音效。", "This device can’t play outcome sounds.")) }
    func releaseLoop(cueID: UUID?, mode: MediaLoopExit) throws { throw StudioError.invalid(L("此播放设备不支持循环放行。", "This device can’t release loops.")) }
    func naturalEnd(for cueID: UUID) -> Bool { false }
    func position(for cueID: UUID) -> Double? { nil }
    var primaryMusicEnded: Bool { false }
    func musicStatus(for cueID: UUID?) -> PlaybackMusicStatus? { nil }
    func currentAudioSpectrum() -> AudioSpectrumSnapshot? { nil }
    func currentAudioSpectrum(for cueID: UUID?) -> AudioSpectrumSnapshot? { cueID == nil ? currentAudioSpectrum() : nil }
}
extension MediaDeck: PlaybackTransport {
    func musicStatus(for cueID: UUID?) -> PlaybackMusicStatus? { mediaMusicStatus(for: cueID) }
    func currentAudioSpectrum() -> AudioSpectrumSnapshot? { audioSpectrumSnapshot() }
    func currentAudioSpectrum(for cueID: UUID?) -> AudioSpectrumSnapshot? { audioSpectrumSnapshot(for: cueID) }
}

final class SilentTransport: PlaybackTransport {
    var clock: () -> Double
    private var offset = 0.0, anchor = 0.0
    private var running = false
    private var reportedError: String?
    var isPlaying: Bool { running && (video?.isPlaying ?? true) }
    var lastError: String? {
        get { reportedError ?? video?.lastError }
        set { reportedError = newValue }
    }
    private var masterGain = 0.0
    var masterVolume: Double {
        get { masterGain }
        set { if newValue.isFinite { masterGain = min(1, max(0, newValue)) } }
    }
    let outputLatency = 0.0
    var elapsed: Double {
        if let video, running { return video.elapsed }
        return offset + (running ? max(0, clock() - anchor) : 0)
    }
    var loggedEffects: [String] = []
    private var video: MediaDeck?
    private var cues: [MediaCue] = []
    private var durations: [UUID: Double] = [:]
    private var playbackPlans: [UUID: MediaPlaybackPlan] = [:]
    private var silentVideoIDs = Set<UUID>()
    private var anySolo: Bool {
        cues.contains { !silentVideoIDs.contains($0.id) && $0.mix.participatesInSolo }
    }
    var mixerChannels: [MixerChannel] {
        let time = elapsed, active = isPlaying && lastError == nil && clock() >= anchor
        let solo = anySolo, music = currentMusicGain
        return cues.compactMap { cue in
            guard let plan = playbackPlans[cue.id] else { return nil }
            // 静音排练只计算混音后的增益，不解码整份音轨或伪造电平。
            return plan.channel(at: time - plan.cue.start, running: active, hasAudio: !silentVideoIDs.contains(cue.id),
                anySolo: solo, busGain: masterVolume * (cue.kind == .music ? music : 1)) { _ in 0 }
        }
    }
    func setChannelMix(for cueID: UUID, volume: Double, mix: ChannelMix) {
        guard let index = cues.firstIndex(where: { $0.id == cueID }), !silentVideoIDs.contains(cueID) else { return }
        cues[index].setMix(volume: volume, mix: mix)
        playbackPlans[cueID]?.cue.setMix(volume: volume, mix: mix)
    }
    private(set) var musicGains: [(Double, Double)] = []
    private var preloadedDurations: [URL: Double] = [:]
    private var preloadedResults = Set<URL>()
    private var switchedCueID: UUID?
    private var settlementGain = 1.0
    private var gainRamp: (start: Double, from: Double, to: Double, duration: Double)?
    private var currentMusicGain: Double {
        guard let ramp = gainRamp else { return settlementGain }
        let progress = min(1, max(0, (elapsed-ramp.start)/ramp.duration))
        return ramp.from + (ramp.to-ramp.from)*progress
    }
    private let controlledClock: Bool
    private var videoReaders: [UUID:AVAssetImageGenerator] = [:]
    init(clock: (() -> Double)? = nil) {
        self.clock = clock ?? { ProcessInfo.processInfo.systemUptime }
        self.controlledClock = clock != nil
    }
    func prepare(cues: [MediaCue], clapURL: URL?, eventSounds: [String: URL]) throws {
        guard Set(cues.map(\.id)).count == cues.count, cues.allSatisfy({ (-1...1).contains($0.mix.pan) }) else {
            throw MediaError.invalidCue(L("媒体编号重复或声像无效", "Duplicate media ID or invalid pan."))
        }
        self.cues = cues; running = false; reportedError = nil
        switchedCueID = nil; settlementGain = 1; gainRamp = nil
        preloadedDurations.removeAll(); preloadedResults.removeAll()
        durations = Dictionary(uniqueKeysWithValues: cues.map { ($0.id, StudioAssets.length($0.url) ?? 0) })
        playbackPlans = Dictionary(uniqueKeysWithValues: cues.map { ($0.id, MediaPlaybackPlan(cue: $0, sourceDuration: durations[$0.id] ?? 0)) })
        video?.stop(); video = nil
        let clips = cues.filter { $0.kind == .video }
        silentVideoIDs.removeAll()
        videoReaders.removeAll()
        if controlledClock {
            // 测试、离线导出和逐帧回放必须从注入的时钟取视频，不能偷跑硬件时钟。
            for clip in clips {
                if (try? AVAudioFile(forReading: clip.url).length) ?? 0 <= 0 {
                    silentVideoIDs.insert(clip.id)
                }
                let reader = AVAssetImageGenerator(asset:AVURLAsset(url:clip.url))
                reader.appliesPreferredTrackTransform = true
                reader.maximumSize = StageRenderer.nativeSize
                reader.requestedTimeToleranceBefore = .zero
                reader.requestedTimeToleranceAfter = .zero
                _ = try reader.copyCGImage(at:CMTime(seconds:clip.trimStart,preferredTimescale:60_000), actualTime:nil)
                videoReaders[clip.id] = reader
            }
        } else if !clips.isEmpty {
            let deck = MediaDeck(outputEnabled:false)
            deck.masterVolume = 0
            try deck.prepare(cues: clips)
            silentVideoIDs = Set(deck.mixerChannels.filter { !$0.hasAudio }.map(\.id))
            video = deck
        }
    }
    func prepare(cues: [MediaCue], clapURL: URL?, eventSounds: [String: URL], preservingMusic: Bool) throws {
        var old = self.cues.compactMap { $0.id == switchedCueID ? nil : playbackPlans[$0.id] }
        let oldTime = elapsed, continuing = preservingMusic && isPlaying
        try prepare(cues: cues, clapURL: clapURL, eventSounds: eventSounds)
        guard continuing else { return }
        for cue in cues where cue.kind == .music {
            guard let index = old.firstIndex(where: {
                $0.cue.kind == .music && $0.cue.url.standardizedFileURL == cue.url.standardizedFileURL && $0.cue.loop == cue.loop
                    && $0.cue.loopStart == cue.loopStart && $0.cue.loopEnd == cue.loopEnd && $0.cue.loopCount == cue.loopCount
                    && $0.cue.duration == cue.duration && $0.sourcePosition(at: oldTime - $0.cue.start) != nil
            }) else { continue }
            var plan = old.remove(at: index)
            let offset = oldTime - plan.cue.start
            let trimStart = plan.cue.trimStart
            plan.cue = cue; plan.cue.start = -offset; plan.cue.trimStart = trimStart
            playbackPlans[cue.id] = plan
        }
    }
    func play(from: Double, atHostUptime: Double?) throws {
        offset = from; anchor = atHostUptime ?? clock()
        try video?.play(from: from, atHostUptime: anchor)
        running = true
    }
    func elapsed(atHostUptime time: Double) -> Double? {
        guard isPlaying, time >= anchor, time <= clock() else { return nil }
        if let video { return video.elapsed(atHostUptime: time) }
        return offset + time - anchor
    }
    func pause() { offset = elapsed; running = false; video?.pause() }
    func resume() throws { try play(from: offset, atHostUptime: nil) }
    func stop() { offset = 0; running = false; video?.stop() }
    func recover() throws {
        if let video {
            try video.recover()
            running = true
            anchor = clock()
        } else { try play(from: elapsed, atHostUptime: nil) }
        reportedError = nil
    }
    func playClap(volume: Double) { log("press") }
    func playEvent(_ name: String, volume: Double) { log(name) }
    private func log(_ name: String) {
        if loggedEffects.count == 50 { loggedEffects.removeFirst() }
        loggedEffects.append(name)
    }
    func setMusicGain(_ gain: Double, fadeDuration: Double) {
        guard gain.isFinite, fadeDuration.isFinite else { return }
        musicGains.append((gain, fadeDuration))
        let previous = currentMusicGain
        settlementGain = max(0, min(1, gain))
        gainRamp = fadeDuration > 0 ? (elapsed, previous, settlementGain, fadeDuration) : nil
    }
    func preloadMusic(url: URL) throws {
        if preloadedDurations[url] != nil { return }
        guard let length = StudioAssets.length(url) else { throw StudioError.invalid(L("结算音乐无法解码。", "Couldn’t decode the outcome music.")) }
        preloadedDurations[url] = length
    }
    func preloadResult(url: URL) throws {
        try preloadMusic(url: url); preloadedResults.insert(url)
    }
    func switchMusic(to url: URL, volume: Double) throws {
        guard volume.isFinite, let length = preloadedDurations[url] else { throw StudioError.invalid(L("结算音乐尚未预热。", "The outcome music isn’t ready.")) }
        for old in cues where old.kind == .music { playbackPlans[old.id] = nil; durations[old.id] = nil }
        cues.removeAll { $0.kind == .music }
        let cue = MediaCue(url: url, kind: .music, start: elapsed, volume: min(1, max(0, volume)))
        cues.append(cue); durations[cue.id] = length
        playbackPlans[cue.id] = MediaPlaybackPlan(cue: cue, sourceDuration: length)
        switchedCueID = cue.id; settlementGain = 1; gainRamp = nil
        log("music:" + url.lastPathComponent)
    }
    func playResult(url: URL, volume: Double) throws {
        guard preloadedResults.contains(url) else { throw StudioError.invalid(L("结算音效尚未预热。", "The outcome sound isn’t ready.")) }
        log("result:" + url.lastPathComponent)
    }
    func musicStatus(for cueID: UUID?) -> PlaybackMusicStatus? {
        guard let cue = cueID.flatMap({ id in cues.first { $0.id == id && $0.kind == .music } })
                ?? (cueID == nil ? cues.first { $0.kind == .music } : nil),
              let plan = playbackPlans[cue.id] else { return nil }
        let local = elapsed - plan.cue.start
        let remaining = max(0, plan.endOffset - max(0, local))
        let source = plan.sourcePosition(at: local) ?? (local < 0 ? cue.trimStart :
            plan.sourcePosition(at: max(0, plan.endOffset-1e-7)).map { min(plan.sourceDuration, $0+1e-7) } ?? plan.sourceDuration)
        let active = isPlaying && lastError == nil && clock() >= anchor && local >= 0 && remaining > 0
        return PlaybackMusicStatus(cueID: cue.id, title: cue.title ?? cue.url.lastPathComponent, url: cue.url,
            position: source, duration: plan.sourceDuration, remaining: remaining, playing: active,
            gain: active ? plan.gain(at: local, anySolo: anySolo)*currentMusicGain*masterVolume : 0,
            switched: cue.id == switchedCueID, looping: plan.looping && local < plan.loopExit && remaining > 0)
    }
    func position(for cueID: UUID) -> Double? {
        guard let plan = playbackPlans[cueID] else { return nil }
        return plan.sourcePosition(at: elapsed - plan.cue.start)
    }
    func naturalEnd(for cueID: UUID) -> Bool {
        guard let plan = playbackPlans[cueID] else { return false }
        return elapsed >= plan.cue.start + plan.endOffset
    }
    func releaseLoop(cueID: UUID?, mode: MediaLoopExit) throws {
        for id in Array(playbackPlans.keys) where cueID == nil || id == cueID {
            guard var plan = playbackPlans[id] else { continue }
            plan.release(at: elapsed - plan.cue.start, mode: mode)
            playbackPlans[id] = plan
        }
    }
    var primaryMusicEnded: Bool { cues.first(where: { $0.kind == .music }).map { naturalEnd(for: $0.id) } ?? false }
    func videoFrame(for cueID: UUID) -> CGImage? {
        if let reader = videoReaders[cueID], let plan = playbackPlans[cueID],
           let time = plan.sourcePosition(at:elapsed-plan.cue.start) {
            return try? reader.copyCGImage(at:CMTime(seconds:time,preferredTimescale:60_000), actualTime:nil)
        }
        return video?.videoFrame(for: cueID)
    }
}
