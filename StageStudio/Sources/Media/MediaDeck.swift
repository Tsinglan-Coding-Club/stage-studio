import Foundation
import AVFoundation
import CoreGraphics
import CoreImage
import CoreAudio
import AudioToolbox

/// One serialized transport. No completion handlers survive a stop, seek or new page.
final class MediaDeck {
    private struct AudioRange: Hashable { var first: Int64; var count: Int64 }
    private final class Track {
        var cue: MediaCue
        var duration: Double
        var buffer: AVAudioPCMBuffer?
        var analyzer: AudioSpectrumAnalyzer?
        var node: AVAudioPlayerNode?
        var player: AVPlayer?
        var soundtrack: MovieSoundtrack?
        var hasAudio: Bool { buffer != nil || soundtrack != nil }
        var videoScheduled = false
        var output: AVPlayerItemVideoOutput?
        var videoTransform = CGAffineTransform.identity
        var image: CGImage?
        var poster: CGImage?
        var posterTime = 0.0
        var videoPositioned = false
        var failureObserver: NSObjectProtocol?
        func install(_ video: PreparedVideo) {
            player?.replaceCurrentItem(with: nil)
            player = video.player; output = video.output; videoTransform = video.transform
            soundtrack = video.soundtrack
            duration = video.duration; plan.sourceDuration = duration
            poster = video.frame; posterTime = video.frameTime; image = poster; videoPositioned = false
        }
        func resetImage(at time: Double) {
            let source = plan.sourcePosition(at: max(0, offset(time))) ?? cue.trimStart
            image = abs(source - posterTime) < 0.0001 ? poster : nil
        }
        func removeObserver() {
            if let failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
            failureObserver = nil
        }
        deinit { removeObserver() }
        var scheduled = false
        var cycle = -1.0
        var plan: MediaPlaybackPlan
        var timelineOffset = 0.0
        var nextAudioOffset: Double?
        var audioOriginOffset = 0.0
        var audioBuffers: [AudioRange: AVAudioPCMBuffer] = [:]
        var preserveOnNextPlay = false
        var replacementMusic = false
        func offset(_ elapsed: Double) -> Double { elapsed + timelineOffset - cue.start }
        init(_ cue: MediaCue, duration: Double) {
            self.cue = cue; self.duration = duration
            self.plan = MediaPlaybackPlan(cue: cue, sourceDuration: duration)
        }
    }
    private final class Effect {
        let buffer: AVAudioPCMBuffer
        let sourceURL: URL?
        var nodes: [AVAudioPlayerNode] = []
        var next = 0
        var scheduled = Set<Int>()
        init(_ buffer: AVAudioPCMBuffer, url: URL? = nil) { self.buffer = buffer; self.sourceURL = url }
    }
    private let queue = DispatchQueue(label: "stage.media", qos: .userInteractive)
    // 已离页的播放节点同步停声。设备图与视频解码器的最终释放可能占用数十毫秒，
    // 在独立串行队列完成，避免旧设备图拖住下一页的第一段动画。
    private static let disposalQueue = DispatchQueue(label: "stage.media.dispose", qos: .userInitiated)
    private let outputEnabled: Bool
    private let preferredOutputUID: String?
    private var engine = AVAudioEngine()
    private var graphReady = false
    private var needsRecovery = false
    private var outputDevice: AudioDeviceID = 0
    private var boundToPreferred = false
    private var deviceCheckTime = 0.0
    private var tracks: [Track] = []
    private var scheduleResyncs = 0
    private var preparationGeneration: UInt64 = 0
    private var availableForAdoption = false
    private var effects: [String: Effect] = [:]
    private var preparedMusic: [URL: Track] = [:]
    private var preparedResults: [URL: Effect] = [:]
    private var timer: DispatchSourceTimer?
    private var offlineHostTime: Double?
    private var anchor = 0.0
    private var position = 0.0
    private var running = false
    private var pendingStart: (deadline: Double, host: Double?)?
    private var playbackGeneration: UInt64 = 0
    private var errorText: String?
    private var masterGain = 1.0
    var masterVolume: Double {
        get { queue.sync { masterGain } }
        set { queue.sync {
            guard newValue.isFinite else { return }
            masterGain = min(1, max(0, newValue))
            if graphReady { engine.mainMixerNode.outputVolume = Float(masterGain) }
        } }
    }
    private var musicGain = 1.0
    private var gainFrom = 1.0
    private var gainTarget = 1.0
    private var gainStart = 0.0
    private var gainDuration = 0.0
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var configurationObserver: NSObjectProtocol?
    /// Silent rehearsals still follow the real host clock and video output.
    init(outputEnabled: Bool = true, preferredOutputUID: String? = nil) {
        self.outputEnabled = outputEnabled
        self.preferredOutputUID = preferredOutputUID
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now(), repeating: .milliseconds(5), leeway: .milliseconds(1))
        source.setEventHandler { [weak self] in self?.tick() }
        source.resume(); timer = source
        configurationObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil) { [weak self] notification in
            self?.queue.async { [weak self] in
                guard let self, let changed = notification.object as? AVAudioEngine,
                      changed === self.engine, self.graphReady, !self.engine.isRunning else { return }
                self.fail(L("音频设备已改变，播放暂停；请使用恢复。", "Audio device changed. Playback paused. Use Recover to resume."), audio: true)
            }
        }
    }
    /// Offline transport checks drive the same scheduler explicitly. There is
    /// no competing timer, device or wall-clock dependency in this mode.
    init(offlineAtHostUptime time: Double) {
        precondition(time.isFinite && time >= 0)
        outputEnabled = false
        preferredOutputUID = nil
        offlineHostTime = time
    }
    func advanceOffline(toHostUptime time: Double) throws {
        try queue.sync {
            guard let previous = offlineHostTime, time.isFinite, time >= previous else {
                throw MediaError.invalidCue(L("仅能向前推进离线时钟", "The offline clock can only move forward."))
            }
            offlineHostTime = time
            tick()
        }
    }
    deinit {
        timer?.setEventHandler {}; timer?.cancel()
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        if !running, pendingStart == nil, graphReady {
            Self.disposalQueue.async { [engine, tracks, effects, preparedMusic, preparedResults, context] in
                engine.stop()
                withExtendedLifetime((tracks, effects, preparedMusic, preparedResults, context)) {}
            }
        } else {
            engine.stop()
        }
    }
    private var now: Double { offlineHostTime ?? ProcessInfo.processInfo.systemUptime }
    private func current() -> Double { running ? position + max(0, now - anchor) : position }
    var elapsed: Double { queue.sync { current() } }
    var isPlaying: Bool { queue.sync { running } }
    var isWaitingForVideo: Bool { queue.sync { pendingStart != nil } }
    var lastError: String? { queue.sync { errorText } }
    var musicGainLevel: Double { queue.sync { musicGain } }
    var audioOutputActive: Bool { queue.sync { graphReady && engine.isRunning } }
    var outputLatency: Double { queue.sync { graphReady && !needsRecovery ? engine.outputNode.presentationLatency : 0 } }
    private var anySolo: Bool { tracks.contains { $0.hasAudio && $0.cue.mix.participatesInSolo } }
    var mixerChannels: [MixerChannel] {
        queue.sync {
            let time = current(), playing = running && now >= anchor, solo = anySolo
            return tracks.map { track in
                track.plan.channel(at: track.offset(time), running: playing, hasAudio: track.hasAudio,
                    anySolo: solo, busGain: masterGain * (track.cue.kind == .music ? musicGain : 1)) { source in
                    if let buffer = track.buffer {
                        return MixerPeak.estimate(buffer, at: source, pan: track.cue.mix.pan)
                    }
                    return track.soundtrack?.peak(at: source, pan: track.cue.mix.pan) ?? 0
                }
            }
        }
    }
    func setChannelMix(for cueID: UUID, volume: Double, mix: ChannelMix) {
        queue.sync {
            guard let track = tracks.first(where: { $0.cue.id == cueID }), track.hasAudio else { return }
            track.cue.setMix(volume: volume, mix: mix)
            // 保持同一播放计划，不能因调节推子而丢掉循环放行点或跨页偏移。
            track.plan.cue = track.cue
            refreshMix()
        }
    }
    private func refreshMix() {
        let time = current(), solo = anySolo
        for track in tracks {
            if let node = track.node { track.cue.mix.applyPan(to: node) }
            applyVolume(track, offset: track.offset(time), solo: solo)
        }
    }
    private func applyVolume(_ track: Track, offset: Double, solo: Bool) {
        guard let node = track.node else { return }
        let bus = track.cue.kind == .music ? musicGain : 1
        let value = Float(track.plan.gain(at: max(0, offset), anySolo: solo) * bus)
        if node.volume != value { node.volume = value }
    }
    func elapsed(atHostUptime time: Double) -> Double? {
        queue.sync {
            guard running, time.isFinite, time >= anchor, time <= now else { return nil }
            return position + time - anchor
        }
    }
    func position(for cueID: UUID) -> Double? {
        queue.sync {
            guard let track = tracks.first(where: { $0.cue.id == cueID }) else { return nil }
            return track.plan.sourcePosition(at: track.offset(current()))
        }
    }
    func naturalEnd(for cueID: UUID) -> Bool {
        queue.sync {
            guard let track = tracks.first(where: { $0.cue.id == cueID }) else { return false }
            return track.offset(current()) >= track.plan.endOffset
        }
    }
    func mediaMusicStatus(for cueID: UUID? = nil) -> MediaMusicStatus? {
        queue.sync {
            guard let track = cueID.flatMap({ id in tracks.first { $0.cue.id == id && $0.cue.kind == .music } })
                ?? (cueID == nil ? tracks.first { $0.cue.kind == .music } : nil) else { return nil }
            let offset = track.offset(current())
            let remaining = max(0, track.plan.endOffset - max(0, offset))
            let position = track.plan.sourcePosition(at: offset) ?? (offset < 0 ? track.cue.trimStart :
                track.plan.sourcePosition(at: max(0, track.plan.endOffset - 1e-7)).map { min(track.duration, $0 + 1e-7) } ?? track.duration)
            let active = running && now >= anchor && offset >= 0 && remaining > 0
            let title = track.cue.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            return MediaMusicStatus(cueID: track.cue.id,
                title: title.flatMap { $0.isEmpty ? nil : $0 } ?? track.cue.url.lastPathComponent,
                url: track.cue.url, position: position, duration: track.duration,
                remaining: remaining, playing: active,
                gain: active && outputEnabled ? track.plan.gain(at: offset, anySolo: anySolo) * musicGain * masterGain : 0,
                switched: track.replacementMusic,
                looping: track.plan.looping && offset < track.plan.loopExit && remaining > 0)
        }
    }
    var scheduleResyncCount: Int { queue.sync { scheduleResyncs } }
    /// Diagnostics compare the player's actual sample counter with the same host
    /// timestamp on the page clock. They are software estimates, not loopback latency.
    func audioTiming(for cueID: UUID) -> MediaAudioTiming? {
        queue.sync {
            guard let track = tracks.first(where: { $0.cue.id == cueID }),
                  let node = track.node, track.scheduled,
                  let render = node.lastRenderTime, render.isHostTimeValid,
                  let sample = node.playerTime(forNodeTime: render), sample.isSampleTimeValid else { return nil }
            let host = AVAudioTime.seconds(forHostTime: render.hostTime)
            let rendered = track.audioOriginOffset + Double(sample.sampleTime) / sample.sampleRate
            let expected = track.offset(position + max(0, host - anchor))
            return MediaAudioTiming(sourcePosition: track.plan.sourcePosition(at: rendered),
                renderedOffset: rendered, expectedOffset: expected, difference: rendered - expected)
        }
    }
    var primaryMusicEnded: Bool {
        queue.sync {
            guard let track = tracks.first(where: { $0.cue.kind == .music }) else { return false }
            return track.offset(current()) >= track.plan.endOffset
        }
    }
    var primaryMusicPosition: Double? {
        queue.sync {
            guard let track = tracks.first(where: { $0.cue.kind == .music }) else { return nil }
            return track.plan.sourcePosition(at: track.offset(current()))
        }
    }
    func audioSpectrumSnapshot(for cueID: UUID? = nil) -> AudioSpectrumSnapshot? {
        queue.sync {
            let candidate: Track?
            if let cueID {
                candidate = tracks.first { $0.cue.id == cueID && $0.buffer != nil }
            } else {
                candidate = tracks.first(where: { $0.cue.kind == .music && $0.buffer != nil })
                    ?? tracks.first(where: { $0.cue.kind == .sound && $0.buffer != nil })
            }
            guard let track = candidate, let buffer = track.buffer else { return nil }
            let offset = track.offset(current())
            guard let source = track.plan.sourcePosition(at: offset), running, now >= anchor else {
                return .silent(bandCount: AudioSpectrumAnalyzer.defaultBandCount)
            }
            if track.analyzer == nil {
                track.analyzer = try? AudioSpectrumAnalyzer(buffer: buffer)
            }
            guard let analyzer = track.analyzer else { return nil }
            return analyzer.snapshot(at: source, smoothing: 0, gain: 1)
        }
    }
    func sourceDuration(for cueID: UUID) -> Double? { queue.sync { tracks.first { $0.cue.id == cueID }?.duration } }

    /// Decodes before replacing the previous page, so invalid new media preserves old preparation.
    func prepare(cues: [MediaCue], clapURL: URL? = nil, eventSounds: [String: URL] = [:]) throws {
        try prepare(cues: cues, clapURL: clapURL, eventSounds: eventSounds, preservingMusic: false)
    }
    func prepare(cues: [MediaCue], clapURL: URL? = nil, eventSounds: [String: URL] = [:], preservingMusic: Bool) throws {
        let snapshot = queue.sync { () -> (token: UInt64, audio: [URL: AVAudioPCMBuffer], defaultClap: AVAudioPCMBuffer?) in
            preparationGeneration &+= 1
            var audio: [URL: AVAudioPCMBuffer] = [:]
            if preservingMusic && !needsRecovery {
                for track in tracks where track.cue.kind == .music {
                    audio[track.cue.url.standardizedFileURL] = track.buffer
                }
            }
            // Reuse only this deck's immutable synthesized samples. Never carry
            // over a page's custom clap or its scheduled player nodes.
            let clap = effects["__clap"]
            return (preparationGeneration, audio, clap?.sourceURL == nil ? clap?.buffer : nil)
        }
        // Decode outside the scheduling queue: a replacement import must not
        // starve a short ongoing music loop or delay an already-preloaded clap.
        var prepared: [Track] = []
        guard Set(cues.map(\.id)).count == cues.count else { throw MediaError.invalidCue(L("媒体编号重复", "Duplicate media ID.")) }
        for cue in cues {
            guard (-1...1).contains(cue.mix.pan),
                  [cue.start, cue.duration, cue.volume, cue.fadeIn, cue.fadeOut, cue.trimStart].allSatisfy({ $0.isFinite && $0 >= 0 }) else {
                throw MediaError.invalidCue(cue.url.lastPathComponent)
            }
            guard cue.loopCount >= 0, cue.loopCount <= 1_000_000,
                  cue.loopStart.map({ $0.isFinite && $0 >= cue.trimStart }) ?? true,
                  cue.loopEnd.map({ $0.isFinite && $0 > (cue.loopStart ?? cue.trimStart) }) ?? true else {
                throw MediaError.invalidCue(L("循环范围或次数无效", "Invalid loop range or repeat count."))
            }
            if cue.kind == .video {
                let video = try Self.loadVideo(cue)
                let track = Track(cue, duration: video.duration)
                track.install(video)
                try Self.validatePlan(track)
                prepared.append(track)
            } else {
                let retained = cue.kind == .music ? snapshot.audio[cue.url.standardizedFileURL] : nil
                let buffer = try retained ?? Self.decode(cue.url)
                let duration = Double(buffer.frameLength) / buffer.format.sampleRate
                guard cue.trimStart < duration else { throw MediaError.invalidCue(L("裁切超出素材长度", "The trim point is past the end of the asset.")) }
                let track = Track(cue, duration: duration); track.buffer = buffer
                try Self.validatePlan(track)
                Self.cacheBuffers(track)
                prepared.append(track)
            }
        }
        var sounds: [String: Effect] = [:]
        for (name, url) in eventSounds { sounds[name] = Effect(try Self.decode(url), url: url.standardizedFileURL) }
        let clap = try clapURL.map { try Self.decode($0) } ?? snapshot.defaultClap ?? Self.makeClap()
        sounds["__clap"] = Effect(clap, url: clapURL?.standardizedFileURL)
        let page = PreparedPage(tracks: prepared, effects: sounds)
        try install(page, preservingMusic: preservingMusic, token: snapshot.token)
    }
    private struct PreparedPage {
        var tracks: [Track]
        var effects: [String: Effect]
        var music: [URL: Track] = [:]
        var results: [URL: Effect] = [:]
    }

    /// Consume an idle, prepared page once. Moving the warmed players and buffers
    /// avoids reopening video files while a neighboring page's music continues.
    func adoptPreparedPage(_ page: MediaDeck) throws {
        guard page !== self else { throw MediaError.invalidCue(L("不能采用当前播放页作为预热页", "The current slide can’t preload itself.")) }
        let token = queue.sync { preparationGeneration &+= 1; return preparationGeneration }
        let warmed = try page.queue.sync { () throws -> PreparedPage in
            guard page.availableForAdoption, !page.running, page.pendingStart == nil,
                  !page.graphReady, !page.needsRecovery else { throw MediaError.invalidCue(L("下一页的预热已失效", "The preloaded slide is out of date.")) }
            page.preparationGeneration &+= 1; page.availableForAdoption = false
            let result = PreparedPage(tracks: page.tracks, effects: page.effects,
                                      music: page.preparedMusic, results: page.preparedResults)
            page.tracks = []; page.effects = [:]; page.preparedMusic = [:]; page.preparedResults = [:]
            return result
        }
        try install(warmed, preservingMusic: true, token: token)
    }
    private func install(_ page: PreparedPage, preservingMusic: Bool, token: UInt64) throws {
        try queue.sync {
            guard preparationGeneration == token else { throw MediaError.invalidCue(L("媒体预载已被更新的操作取消", "A more recent action cancelled media preloading.")) }
            var prepared = page.tracks, sounds = page.effects
            let rebaseHost = now
            let oldTime = running ? position + max(0, rebaseHost - anchor) : position
            var retained = Set<ObjectIdentifier>()
            if preservingMusic && !needsRecovery && running {
                for index in prepared.indices where prepared[index].cue.kind == .music {
                    let incoming = prepared[index]
                    if let old = tracks.first(where: { $0.cue.kind == .music && !$0.replacementMusic &&
                        !retained.contains(ObjectIdentifier($0)) && $0.plan.sourcePosition(at: $0.offset(oldTime)) != nil &&
                        $0.cue.url.standardizedFileURL == incoming.cue.url.standardizedFileURL &&
                        $0.cue.loop == incoming.cue.loop &&
                        $0.cue.loopStart == incoming.cue.loopStart && $0.cue.loopEnd == incoming.cue.loopEnd &&
                        $0.cue.loopCount == incoming.cue.loopCount && $0.cue.duration == incoming.cue.duration }) {
                        let offset = old.offset(oldTime)
                        // The destination trim is its direct-entry point. A live
                        // continuation keeps the original cue's source mapping.
                        var continued = incoming.cue
                        continued.trimStart = old.cue.trimStart
                        old.cue = continued
                        old.plan.cue = continued
                        old.timelineOffset = offset + incoming.cue.start
                        old.preserveOnNextPlay = true
                        prepared[index] = old; retained.insert(ObjectIdentifier(old))
                    }
                }
            }
            var retainedEffects = Set<ObjectIdentifier>()
            if !retained.isEmpty {
                for name in Array(sounds.keys) {
                    if let incoming = sounds[name], let old = effects[name], incoming.sourceURL == old.sourceURL {
                        sounds[name] = old; retainedEffects.insert(ObjectIdentifier(old))
                    }
                }
            }
            halt(except: retained)
            if retained.isEmpty {
                engine.stop(); engine = AVAudioEngine(); graphReady = false; needsRecovery = false
            } else {
                for track in tracks + Array(preparedMusic.values) where !retained.contains(ObjectIdentifier(track)) {
                    if let node = track.node, node.engine === engine { engine.detach(node) }
                }
                for effect in Array(effects.values) + Array(preparedResults.values) where !retainedEffects.contains(ObjectIdentifier(effect)) {
                    effect.nodes.forEach { engine.detach($0) }
                }
            }
            preparedMusic = page.music; preparedResults = page.results
            availableForAdoption = !preservingMusic
            tracks = prepared; effects = sounds; position = 0; anchor = rebaseHost; errorText = nil
            if retained.isEmpty { running = false }
            if graphReady { attachNodes() }
            musicGain = 1; gainFrom = 1; gainTarget = 1; gainDuration = 0
            refreshMix()
        }
    }
    private struct PreparedVideo {
        let duration: Double
        let player: AVPlayer
        let output: AVPlayerItemVideoOutput
        let transform: CGAffineTransform
        let frame: CGImage
        let frameTime: Double
        let soundtrack: MovieSoundtrack?
    }
    private final class VideoLoadResult {
        typealias Loaded = Result<(Double, CGImage, CGAffineTransform, MovieSoundtrack?), Error>
        let lock = NSLock()
        var value: Loaded?
        func store(_ result: Loaded) { lock.lock(); value = result; lock.unlock() }
        func get() -> Loaded? { lock.lock(); defer { lock.unlock() }; return value }
    }
    private static func videoTransform(for t: CGAffineTransform) -> CGAffineTransform {
        // Track coordinates point down, Core Image points up. Render the entire
        // transformed extent, so any track translation cancels out. Restrict
        // this to phone rotations/reflections, never scale a frame by metadata.
        guard abs(t.a) + abs(t.b) == 1, abs(t.c) + abs(t.d) == 1,
              abs(t.a * t.d - t.b * t.c) == 1 else { return .identity }
        return CGAffineTransform(a: t.a, b: -t.b, c: -t.c, d: t.d, tx: 0, ty: 0)
    }
    private static func loadVideo(_ cue: MediaCue, at sourceTime: Double? = nil) throws -> PreparedVideo {
        guard cue.url.isFileURL else { throw MediaError.invalidCue(L("视频必须位于本机", "Video files must be stored locally.")) }
        let frameTime = sourceTime ?? cue.trimStart
        let asset = AVURLAsset(url: cue.url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 2560, height: 1600)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let result = VideoLoadResult()
        let done = DispatchSemaphore(value: 0)
        // Detached work cannot inherit a main actor caller. Its result is local to
        // this preparation; a cancelled/late completion never edits deck state.
        let task = Task.detached(priority: .userInitiated) {
            defer { done.signal() }
            do {
                let duration = try await asset.load(.duration).seconds
                let videoTracks = try await asset.loadTracks(withMediaType: .video)
                let playable = try await asset.load(.isPlayable)
                guard duration.isFinite, duration > frameTime, let videoTrack = videoTracks.first, playable else {
                    throw MediaError.decoding(L("视频没有可播放的画面或裁切超出长度", "The video has no playable frames or the trim point is past the end."))
                }
                let transform = try await videoTrack.load(.preferredTransform)
                let soundtrack = try await MovieSoundtrack.load(from: asset)
                try Task.checkCancellation()
                let frame = try await generator.image(at: CMTime(seconds: frameTime, preferredTimescale: 60000))
                try Task.checkCancellation()
                result.store(.success((duration, frame.image, Self.videoTransform(for: transform), soundtrack)))
            } catch { result.store(.failure(error)) }
        }
        guard done.wait(timeout: .now() + 10) == .success else {
            task.cancel(); generator.cancelAllCGImageGeneration(); asset.cancelLoading()
            throw MediaError.decoding(L("视频预载超时：\(cue.url.lastPathComponent)", "Video preload timed out · \(cue.url.lastPathComponent)"))
        }
        guard let loaded = result.get() else { throw MediaError.decoding(L("视频预载未返回结果", "Video preload returned no data.")) }
        let (duration, frame, transform, soundtrack) = try loaded.get()
        let item = AVPlayerItem(asset: asset)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        item.add(output)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.volume = 0
        player.automaticallyWaitsToMinimizeStalling = false
        // AVPlayerItem publishes readiness on the main run loop. Never block
        // that loop polling .unknown. The transport gates all tracks in tick().
        guard item.status != .failed, player.status != .failed else {
            player.replaceCurrentItem(with: nil)
            throw item.error ?? player.error ?? MediaError.decoding(L("视频输出未就绪：\(cue.url.lastPathComponent)", "Video output isn’t ready · \(cue.url.lastPathComponent)"))
        }
        return PreparedVideo(duration: duration, player: player, output: output, transform: transform,
                             frame: frame, frameTime: frameTime, soundtrack: soundtrack)
    }
    static func decode(_ url: URL) throws -> AVAudioPCMBuffer {
        do {
            let file = try AVAudioFile(forReading: url)
            guard file.length > 0, file.length <= 40_000_000,
                  file.length * Int64(file.processingFormat.channelCount) * 4 <= 512 * 1024 * 1024,
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
                throw MediaError.decoding(L("素材为空或超过预载上限（4000 万帧）", "The asset is empty or exceeds the preload limit of 40 million frames."))
            }
            try file.read(into: buffer)
            return buffer
        } catch { throw MediaError.decoding(L("\(url.lastPathComponent)：\(error.localizedDescription)", "\(url.lastPathComponent) · \(error.localizedDescription)")) }
    }
    /// 预载时合成一次。掌心形成的短共鸣和手指间隔落下的瞬态均以 48 kHz 计算，
    /// 留出三人同拍时的叠加余量。现场触发只取现有缓冲。
    static func makeClap() -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let count = 7200
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        let samples = buffer.floatChannelData![0]
        var state: UInt32 = 1987
        var low = 0.0, band = 0.0, air = 0.0, peak = 0.0001
        let impacts = [(0,1.0,265.0), (147,0.83,330.0), (351,0.46,370.0), (668,0.20,550.0)]
        for frame in 0..<count {
            state = 1664525 &* state &+ 1013904223
            let noise = Double(state) / Double(UInt32.max) * 2 - 1
            air += 0.63 * (noise-air)
            low += 0.18 * band
            band += 0.18 * (air - low - 0.45 * band)
            var envelope = 0.14 * exp(-Double(frame)/1190)
            for (offset, level, decay) in impacts where frame >= offset {
                envelope += level * exp(-Double(frame-offset)/decay)
            }
            var value = (1.4 * band + 0.42 * (air-low)) * envelope
            for (delay, gain) in [(1041, 0.14), (1602, 0.09), (2301, 0.043)] where frame >= delay {
                value += Double(samples[frame-delay]) * gain
            }
            value *= min(1,Double(count-1-frame)/240)
            peak = max(peak,abs(value))
            samples[frame] = Float(value)
        }
        for frame in 0..<count { samples[frame] *= Float(0.18/peak) }
        return buffer
    }
    private func attachNodes() {
        for track in tracks + Array(preparedMusic.values) where track.node == nil {
            guard let format = track.buffer?.format ?? track.soundtrack?.file.processingFormat else { continue }
            let node = AVAudioPlayerNode(); engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            track.cue.mix.applyPan(to: node)
            track.soundtrack?.meter.observe(node)
            track.node = node
        }
        for effect in Array(effects.values) + Array(preparedResults.values) where effect.nodes.isEmpty {
            attachEffect(effect)
        }
    }
    private func attachEffect(_ effect: Effect) {
            effect.nodes = (0..<8).map { _ in
                let node = AVAudioPlayerNode(); engine.attach(node)
                engine.connect(node, to: engine.mainMixerNode, format: effect.buffer.format)
                return node
            }
    }
    private static func defaultOutputDevice() -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return 0 }
        return device
    }
    private func expectedOutputDevice() -> AudioDeviceID {
        if boundToPreferred, let uid = preferredOutputUID, !uid.isEmpty {
            return AudioDeviceProfile.deviceID(forUID: uid) ?? AudioDeviceID(kAudioObjectUnknown)
        }
        return Self.defaultOutputDevice()
    }
    private func startEngine() throws {
        guard outputEnabled else { return }
        guard !needsRecovery else { throw MediaError.output(errorText ?? L("音频设备需要恢复", "Use Recover to restore the audio device.")) }
        if !graphReady {
            // Query CoreAudio before accessing mainMixerNode: AVAudioEngine can raise
            // an Objective-C exception when its implicit output has a zero-rate format.
            let preferredID = preferredOutputUID.flatMap { $0.isEmpty ? nil : AudioDeviceProfile.deviceID(forUID: $0) }
            if preferredOutputUID?.isEmpty == false && preferredID == nil {
                errorText = AudioDeviceProfile.route(preferredUID: preferredOutputUID).warning
                needsRecovery = true
                throw MediaError.output(errorText ?? L("音频输出不可用。", "Audio output unavailable."))
            }
            let device = preferredID ?? Self.defaultOutputDevice()
            guard device != kAudioObjectUnknown else {
                errorText = L("没有可用的音频输出设备", "No audio output device is available."); needsRecovery = true
                throw MediaError.output(errorText!)
            }
            if let preferredID {
                guard let audioUnit = engine.outputNode.audioUnit else {
                    errorText = L("无法初始化所选音频输出。", "Cannot initialize the selected audio output.")
                    needsRecovery = true
                    throw MediaError.output(errorText!)
                }
                var target = preferredID
                let status = AudioUnitSetProperty(audioUnit,
                                                  kAudioOutputUnitProperty_CurrentDevice,
                                                  kAudioUnitScope_Global,
                                                  0,
                                                  &target,
                                                  UInt32(MemoryLayout<AudioDeviceID>.size))
                guard status == noErr else {
                    errorText = L("无法绑定所选音频输出设备（\(status)）。", "Could not bind the selected audio output device (\(status)).")
                    needsRecovery = true
                    throw MediaError.output(errorText!)
                }
                boundToPreferred = true
            } else {
                boundToPreferred = false
            }
            outputDevice = device
            let format = engine.outputNode.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                errorText = L("音频输出格式无效", "Invalid audio output format."); needsRecovery = true
                throw MediaError.output(errorText!)
            }
            attachNodes(); graphReady = true
            engine.mainMixerNode.outputVolume = Float(masterGain); engine.prepare()
        }
        do { if !engine.isRunning { try engine.start() } }
        catch { errorText = error.localizedDescription; needsRecovery = true; throw MediaError.output(error.localizedDescription) }
    }
    func play(from: Double = 0, atHostUptime: Double? = nil) throws {
        try queue.sync { preparationGeneration &+= 1; try start(from: from, host: atHostUptime) }
    }
    private func start(from: Double, host: Double?) throws {
        guard from.isFinite, from >= 0, host == nil || host!.isFinite else { throw MediaError.invalidCue(L("播放位置", "Invalid playback position.")) }
        guard !needsRecovery else { throw MediaError.output(errorText ?? L("媒体需要操作员恢复", "The operator needs to recover media playback.")) }
        let retained = Set(tracks.filter { $0.preserveOnNextPlay }.map { ObjectIdentifier($0) })
        let previousElapsed = current()
        for track in tracks where retained.contains(ObjectIdentifier(track)) {
            track.timelineOffset += previousElapsed - from
        }
        halt(except: retained); running = false; position = from
        for track in tracks {
            track.preserveOnNextPlay = false
            if track.player != nil && previousElapsed != from { track.resetImage(at: from) }
        }
        errorText = nil
        do {
            guard try videosReady() else {
                // No music, input or page clock may run ahead of the first frame.
                if !retained.isEmpty { halt() }
                pendingStart = (now + 5, host)
                return
            }
            try activate(host: host, continuing: !retained.isEmpty)
            tick()
            if let errorText { throw MediaError.decoding(errorText) }
        } catch { fail(error.localizedDescription); throw error }
    }
    private func videosReady() throws -> Bool {
        var ready = true
        for track in tracks where track.cue.kind == .video {
            guard let player = track.player, let item = player.currentItem,
                  player.status != .failed, item.status != .failed else {
                throw track.player?.currentItem?.error ?? track.player?.error ?? MediaError.decoding(L("视频播放失败，请使用恢复", "Video playback failed. Use Recover to resume."))
            }
            if item.status != .readyToPlay || player.status != .readyToPlay { ready = false }
        }
        return ready
    }
    private func activate(host: Double?, continuing: Bool) throws {
        // Background preparation decodes samples without opening a second audio device.
        if tracks.contains(where: { $0.hasAudio }) || effects.values.contains(where: { $0.sourceURL != nil })
            || !preparedMusic.isEmpty || !preparedResults.isEmpty { try startEngine() }
        let token = playbackGeneration
        for track in tracks {
            guard let player = track.player, let item = player.currentItem else { continue }
            track.failureObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: nil
            ) { [weak self] notification in
                let message = (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
                    ?? L("视频播放中断，请使用恢复", "Video playback was interrupted. Use Recover to resume.")
                self?.queue.async { [weak self] in
                    guard let self, self.playbackGeneration == token, self.running else { return }
                    self.fail(message)
                }
            }
        }
        anchor = continuing ? now : max(now + 0.025, host ?? 0)
        pendingStart = nil; running = true
    }
    private func fail(_ message: String, audio: Bool = false) {
        position = current(); running = false; halt(); errorText = message
        needsRecovery = true
        if audio { engine.stop() }
    }
    private func halt(except retained: Set<ObjectIdentifier> = []) {
        pendingStart = nil; playbackGeneration &+= 1; availableForAdoption = false
        for track in tracks where !retained.contains(ObjectIdentifier(track)) {
            track.removeObserver()
            if track.scheduled || track.node?.isPlaying == true { track.node?.stop() }
            track.player?.pause(); track.player?.currentItem?.cancelPendingSeeks()
            track.videoScheduled = false; track.scheduled = false; track.cycle = -1; track.nextAudioOffset = nil
            track.soundtrack?.meter.reset()
        }
        for effect in Array(effects.values) + Array(preparedResults.values) {
            for index in effect.scheduled { effect.nodes[index].stop() }
            effect.scheduled.removeAll()
        }
    }
    func pause() { queue.sync { preparationGeneration &+= 1; position = current(); running = false; halt() } }
    func resume() throws { try queue.sync { guard !running && pendingStart == nil else { return }; preparationGeneration &+= 1; try start(from: position, host: nil) } }
    func stop() { queue.sync { preparationGeneration &+= 1; running = false; position = 0; halt(); updatePausedVideo() } }
    func seek(to value: Double) throws {
        try queue.sync {
            guard value.isFinite, value >= 0 else { throw MediaError.invalidCue(L("定位位置", "Invalid seek position.")) }
            preparationGeneration &+= 1
            if running || pendingStart != nil { try start(from: value, host: nil) } else { halt(); position = value; updatePausedVideo() }
        }
    }
    func recover() throws {
        let snapshot = queue.sync { () -> (token: UInt64, position: Double, videos: [(MediaCue, Double)]) in
            preparationGeneration &+= 1
            position = current(); running = false; halt()
            engine.stop(); graphReady = false; needsRecovery = true
            errorText = L("媒体恢复尚未完成", "Media recovery is still in progress.")
            let videos = tracks.filter { $0.cue.kind == .video }.map { track in
                (track.cue, track.plan.sourcePosition(at: track.offset(position)) ?? track.cue.trimStart)
            }
            return (preparationGeneration, position, videos)
        }
        do {
            // A terminal player item cannot be reused. Stage all replacements
            // off the transport queue before changing any of the live tracks.
            let videos = try snapshot.videos.map { cue, time -> PreparedVideo in
                let video = try Self.loadVideo(cue, at: time)
                try Self.validatePlan(Track(cue, duration: video.duration))
                return video
            }
            try queue.sync {
                guard preparationGeneration == snapshot.token else { throw MediaError.invalidCue(L("媒体恢复已取消", "Media recovery cancelled.")) }
                for (track, video) in zip(tracks.filter({ $0.cue.kind == .video }), videos) { track.install(video) }
                engine = AVAudioEngine(); needsRecovery = false
                for track in tracks + Array(preparedMusic.values) { track.node = nil }
                for effect in Array(effects.values) + Array(preparedResults.values) {
                    effect.nodes = []; effect.scheduled.removeAll()
                }
                try start(from: snapshot.position, host: nil)
            }
        } catch {
            queue.sync {
                if preparationGeneration == snapshot.token { fail(error.localizedDescription) }
            }
            throw error
        }
    }
    func playClap(volume: Double = 1) { playEvent("__clap", volume: volume) }
    func playEvent(_ name: String, volume: Double = 1) {
        queue.sync {
            guard let effect = effects[name], volume.isFinite else { return }
            do { try startEngine() } catch { return }
            guard outputEnabled else { return }
            let index = effect.next
            let node = effect.nodes[index]; effect.next = (index + 1) % effect.nodes.count
            if effect.scheduled.contains(index) { node.stop() }
            effect.scheduled.insert(index)
            node.volume = Float(min(1, max(0, volume)))
            node.scheduleBuffer(effect.buffer); node.play()
        }
    }
    /// Explicit preparation only. These methods may decode and allocate; outcome
    /// triggers below only use these prepared nodes and buffers.
    func preloadClap() throws { try queue.sync { try startEngine() } }
    func preloadMusic(url: URL) throws {
        let key = url.standardizedFileURL
        let token = queue.sync { () -> UInt64? in preparedMusic[key] == nil ? preparationGeneration : nil }
        guard let token else { return }
        let buffer = try Self.decode(key)
        let track = Track(MediaCue(url: key, kind: .music), duration: Double(buffer.frameLength) / buffer.format.sampleRate)
        track.buffer = buffer; Self.cacheBuffers(track)
        try queue.sync {
            guard token == preparationGeneration else { throw MediaError.invalidCue(L("结算音乐预载已取消", "Outcome music preload cancelled.")) }
            if preparedMusic[key] == nil { preparedMusic[key] = track }
            if running { try startEngine() }; if graphReady { attachNodes() }
        }
    }
    func preloadResult(url: URL) throws {
        let key = url.standardizedFileURL
        let token = queue.sync { () -> UInt64? in preparedResults[key] == nil ? preparationGeneration : nil }
        guard let token else { return }
        let effect = Effect(try Self.decode(key), url: key)
        try queue.sync {
            guard token == preparationGeneration else { throw MediaError.invalidCue(L("结果音效预载已取消", "Outcome sound preload cancelled.")) }
            if preparedResults[key] == nil { preparedResults[key] = effect }
            if running { try startEngine() }; if graphReady { attachNodes() }
        }
    }
    func switchMusic(to url: URL, volume: Double) throws {
        try queue.sync {
            guard volume.isFinite, let replacement = preparedMusic[url.standardizedFileURL] else {
                throw MediaError.invalidCue(L("结算音乐尚未预载", "Outcome music hasn’t been preloaded."))
            }
            try startEngine()
            let time = current()
            for track in tracks where track.cue.kind == .music {
                if track.scheduled { track.node?.stop() }
                track.scheduled = false; track.nextAudioOffset = nil
            }
            tracks.removeAll { $0.cue.kind == .music }
            replacement.replacementMusic = true
            replacement.cue.id = UUID(); replacement.cue.mix = ChannelMix()
            replacement.cue.volume = min(1, max(0, volume))
            replacement.plan = MediaPlaybackPlan(cue: replacement.cue, sourceDuration: replacement.duration)
            replacement.timelineOffset = replacement.cue.start - time
            replacement.scheduled = false; replacement.nextAudioOffset = nil
            tracks.append(replacement)
            musicGain = 1; gainFrom = 1; gainTarget = 1; gainDuration = 0
            refreshMix()
            tick()
        }
    }
    func playResult(url: URL, volume: Double) throws {
        try queue.sync {
            guard volume.isFinite, let effect = preparedResults[url.standardizedFileURL] else {
                throw MediaError.invalidCue(L("结果音效尚未预载", "The outcome sound hasn’t been preloaded."))
            }
            try startEngine()
            guard outputEnabled else { return }
            let index = effect.next
            let node = effect.nodes[index]; effect.next = (index + 1) % effect.nodes.count
            if effect.scheduled.contains(index) { node.stop() }
            effect.scheduled.insert(index); node.volume = Float(min(1, max(0, volume)))
            node.scheduleBuffer(effect.buffer); node.play()
        }
    }
    func releaseLoop(cueID: UUID? = nil, mode: MediaLoopExit = .endOfIteration) throws {
        try queue.sync {
            let selected = cueID.flatMap { id in tracks.first { $0.cue.id == id } }
                ?? (cueID == nil ? tracks.first { $0.cue.kind == .music } : nil)
            guard let track = selected else { throw MediaError.invalidCue(L("找不到要放行的媒体轨", "Can’t find the track to exit the loop.")) }
            let time = current(), offset = max(0, track.offset(current()))
            let previousExit = track.plan.loopExit
            track.plan.release(at: offset, mode: mode)
            guard track.plan.loopExit != previousExit else { return }
            if track.scheduled || track.videoScheduled {
                track.node?.stop(); track.player?.pause()
                track.scheduled = false; track.videoScheduled = false; track.nextAudioOffset = nil
                track.soundtrack?.meter.reset()
                if running {
                    // Manual control may invalidate already queued future passes.
                    // Restart at a shared host instant; source time stays on the
                    // page clock rather than accumulating a restart delay.
                    let host = now + 0.003
                    scheduleAudio(track, offset: track.offset(time + 0.003), host: host)
                    if track.player != nil { scheduleVideo(track, time: time + 0.003, host: host) }
                }
            }
        }
    }
    func setMusicGain(_ gain: Double, fadeDuration: Double = 0) {
        queue.sync {
            guard gain.isFinite, fadeDuration.isFinite else { return }
            gainFrom = musicGain; gainTarget = min(1, max(0, gain)); gainStart = current()
            gainDuration = max(0, fadeDuration)
            if gainDuration == 0 { musicGain = gainTarget; refreshMix() }
        }
    }
    private func tick() {
        let host = now
        if gainDuration > 0 {
            let fraction = min(1, max(0, (current() - gainStart) / gainDuration))
            musicGain = gainFrom + (gainTarget - gainFrom) * fraction
            if fraction == 1 { gainDuration = 0 }
        }
        if graphReady && host - deviceCheckTime > 0.5 {
            deviceCheckTime = host
            if expectedOutputDevice() != outputDevice || !engine.isRunning {
                fail(L("音频设备已改变或停止，播放暂停；请使用恢复。", "Audio device changed or stopped. Playback paused. Use Recover to resume."), audio: true)
            }
        }
        if let pending = pendingStart {
            do {
                guard try videosReady() else {
                    if host >= pending.deadline { fail(L("视频输出等待超时，请使用恢复", "Video output timed out. Use Recover to resume.")) }
                    return
                }
                try activate(host: pending.host, continuing: false)
            } catch { fail(error.localizedDescription); return }
        }
        guard running else { return }
        let time = current(), solo = anySolo
        let transitioning = tracks.contains(where: { $0.preserveOnNextPlay })
        for track in tracks {
            if transitioning && !track.preserveOnNextPlay { continue }
            let cue = track.cue
            if track.player?.currentItem?.status == .failed || track.player?.status == .failed {
                fail(track.player?.currentItem?.error?.localizedDescription ?? L("视频播放失败", "Video playback failed."))
                return
            }
            let offset = track.offset(time)
            guard offset < track.plan.endOffset else {
                if track.scheduled || track.videoScheduled {
                    track.node?.stop(); track.player?.pause(); track.scheduled = false; track.videoScheduled = false
                }
                continue
            }
            applyVolume(track, offset: offset, solo: solo)
            scheduleAudio(track, offset: offset, host: host)
            guard track.player != nil else { continue }
            if !track.videoScheduled {
                scheduleVideo(track, time: time, host: host)
            } else if cue.loop, offset >= 0 {
                let cycle = offset >= track.plan.loopExit ? -2 : floor((offset - track.plan.intro + 1e-9) / track.plan.span)
                if cycle != track.cycle {
                    scheduleVideo(track, time: time, host: host)
                }
            }
        }
    }
    private func scheduleAudio(_ track: Track, offset: Double, host: Double) {
        guard let node = track.node else { return }
        var next = track.nextAudioOffset ?? max(0, offset)
        if track.scheduled && (next < offset - 0.02 || (offset >= 0 && now >= anchor && !node.isPlaying)) {
            // A suspended scheduler must not play old loop passes after waking.
            node.stop(); track.scheduled = false; next = max(0, offset)
            scheduleResyncs += 1
        }
        var count = 0
        while next <= max(0, offset) + 0.3 && count < 512 {
            guard let chunk = track.plan.chunk(at: next) else { break }
            if let soundtrack = track.soundtrack {
                // 与视频采用相同的源时间映射。显式样本时间还原片首、片尾及每圈的静音间隔。
                let rate = soundtrack.file.processingFormat.sampleRate
                let length = min(chunk.duration, Double(AVAudioFrameCount.max - 1) / rate)
                if !track.scheduled { track.audioOriginOffset = next }
                if soundtrack.schedule(on: node, source: chunk.source, duration: length,
                                       timeline: next - track.audioOriginOffset), !track.scheduled {
                    let startHost = max(anchor, host) + max(0, next - offset)
                    node.play(at: AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: startHost)))
                    track.scheduled = true
                }
                next += length
                count += 1
                continue
            }
            guard let source = track.buffer else { break }
            let rate = source.format.sampleRate
            let first = Int64((chunk.source * rate).rounded())
            let end = min(Int64(source.frameLength), Int64(((chunk.source + chunk.duration) * rate).rounded()))
            let key = AudioRange(first: first, count: end - first)
            guard key.count > 0 else { break }
            let buffer: AVAudioPCMBuffer
            if let cached = track.audioBuffers[key] { buffer = cached }
            else if let sliced = Self.slice(source, from: first, to: end) {
                // Only seeks / manual releases need a partial interval; standard
                // intro, loop and outro buffers were cut during preparation.
                buffer = sliced
            } else { break }
            node.scheduleBuffer(buffer)
            if !track.scheduled {
                let startHost = max(anchor, host) + max(0, -offset)
                track.audioOriginOffset = next
                node.play(at: AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: startHost)))
                track.scheduled = true
            }
            next += Double(key.count) / rate
            count += 1
        }
        track.nextAudioOffset = next
    }
    private static func validatePlan(_ track: Track) throws {
        if track.cue.loop {
            guard track.plan.lower >= track.cue.trimStart, track.plan.upper <= track.duration,
                  track.plan.span > 0 else { throw MediaError.invalidCue(L("循环范围超出素材长度", "The loop extends past the end of the asset.")) }
        }
    }
    private static func cacheBuffers(_ track: Track) {
        guard let buffer = track.buffer else { return }
        let rate = buffer.format.sampleRate
        var ranges = [(track.cue.trimStart, track.duration)]
        if track.cue.loop {
            ranges += [(track.cue.trimStart, track.plan.lower), (track.plan.lower, track.plan.upper), (track.plan.upper, track.duration)]
        }
        for (start, end) in ranges where end > start {
            let first = Int64((start * rate).rounded()), last = min(Int64(buffer.frameLength), Int64((end * rate).rounded()))
            let key = AudioRange(first: first, count: last - first)
            if first == 0 && last == buffer.frameLength { track.audioBuffers[key] = buffer }
            else if let cut = slice(buffer, from: first, to: last) { track.audioBuffers[key] = cut }
        }
    }
    private static func slice(_ source: AVAudioPCMBuffer, from: AVAudioFramePosition, to: AVAudioFramePosition) -> AVAudioPCMBuffer? {
        MediaPCMView.slice(source, from: from, to: to)
    }
    private func scheduleVideo(_ track: Track, time: Double, host: Double) {
        let position = track.plan.sourcePosition(at: max(0, track.offset(time))) ?? track.cue.trimStart
        track.videoPositioned = true; track.videoScheduled = true
        track.player?.setRate(1, time: CMTime(seconds: position, preferredTimescale: 60000), atHostTime: CMTime(seconds: max(anchor, host) + max(0, -track.offset(time)), preferredTimescale: 1_000_000_000))
        let offset = track.offset(time)
        track.cycle = offset >= track.plan.loopExit ? -2 : floor((offset - track.plan.intro + 1e-9) / track.plan.span)
    }
    private func updatePausedVideo() {
        for track in tracks where track.player != nil {
            let source = track.plan.sourcePosition(at: track.offset(position)) ?? track.cue.trimStart
            track.videoPositioned = true
            track.player?.seek(to: CMTime(seconds: source, preferredTimescale: 60000), toleranceBefore: .zero, toleranceAfter: .zero)
            track.resetImage(at: position)
        }
    }
    func videoFrame(for cueID: UUID) -> CGImage? {
        queue.sync {
            guard let track = tracks.first(where: { $0.cue.id == cueID }), let output = track.output,
                  track.plan.sourcePosition(at: track.offset(current())) != nil else { return nil }
            guard track.videoPositioned, pendingStart == nil, !running || (track.videoScheduled && now >= anchor),
                  track.player?.currentItem?.status == .readyToPlay else { return track.image }
            let time = output.itemTime(forHostTime: now)
            if output.hasNewPixelBuffer(forItemTime: time),
               let pixel = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) {
                let raw = CIImage(cvPixelBuffer: pixel)
                let image = track.videoTransform.isIdentity ? raw : raw.transformed(by: track.videoTransform)
                track.image = context.createCGImage(image, from: image.extent)
            }
            return track.image
        }
    }
}
