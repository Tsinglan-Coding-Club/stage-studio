import AVFoundation

/// 局部试玩独占一条原曲。游戏时钟始终以真实秒向前走，只有原曲的采样位置回绕。
final class ExcerptTransport: PlaybackTransport {
    private let excerpt: GameExcerpt
    private let silent: Bool
    private let clock: () -> Double
    private let queue = DispatchQueue(label: "stage.excerpt", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var music: ExcerptMusic?
    private var graph: ScorePlaybackGraph?
    private var meter: StreamPeakMeter?
    private var effects: MediaDeck?
    private var anchor = 0.0, offset = 0.0
    private var running = false
    private var errorText: String?
    private var nextPass = 0, feedbackPass: Int?
    private var master = 1.0
    private var gain = 1.0
    private var ramp: (start: Double, from: Double, duration: Double)?
    private var latency = 0.0

    init(excerpt: GameExcerpt, silent: Bool, clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.excerpt = excerpt
        self.silent = silent
        self.clock = clock
    }

    deinit { timer?.cancel(); graph?.engine.stop(); effects?.stop() }

    var elapsed: Double { queue.sync { current() } }
    var isPlaying: Bool { queue.sync { running } }
    var lastError: String? { queue.sync { errorText } }
    var outputLatency: Double { queue.sync { latency } }
    var mixerChannels: [MixerChannel] {
        queue.sync {
            guard let music else { return [] }
            let time = current(), cue = music.cue
            let active = running && clock() >= anchor && music.position(at: time) != nil
            let value = active ? musicGain(at: time) : 0
            return [MixerChannel(id: cue.id, title: cue.title ?? cue.url.lastPathComponent, kind: .music,
                volume: cue.volume, mix: cue.mix, active: active, hasAudio: true, suppressed: cue.mix.muted,
                gain: value, level: min(1, value * (meter?.peak(pan: cue.mix.pan) ?? 0)))]
        }
    }
    func setChannelMix(for cueID: UUID, volume: Double, mix: ChannelMix) {
        queue.sync {
            guard music?.cue.id == cueID else { return }
            music?.cue.setMix(volume: volume, mix: mix)
            if let node = graph?.nodes[.original] { music?.cue.mix.applyPan(to: node) }
            updateLevel()
        }
    }
    var masterVolume: Double {
        get { queue.sync { master } }
        set { queue.sync {
            guard newValue.isFinite else { return }
            master = min(1, max(0, newValue))
            effects?.masterVolume = master
            updateLevel()
        } }
    }

    private func current() -> Double { offset + (running ? max(0, clock() - anchor) : 0) }

    func elapsed(atHostUptime time: Double) -> Double? {
        queue.sync {
            guard running, time.isFinite, time >= anchor, time <= clock() else { return nil }
            return offset + (time - anchor)
        }
    }

    func prepare(cues: [MediaCue], clapURL: URL?, eventSounds: [String: URL]) throws {
        try queue.sync {
            halt()
            offset = 0; music = nil; effects = nil
            gain = 1; ramp = nil; errorText = nil
            do {
                guard let cue = cues.first(where: { $0.kind == .music }) else {
                    throw MediaError.invalidCue(L("局部试玩需要原曲", "A selection playtest requires the original track."))
                }
                let source = try ExcerptMusic(excerpt: excerpt, cue: cue)
                if !silent {
                    let deck = MediaDeck()
                    try deck.prepare(cues: [], clapURL: clapURL, eventSounds: eventSounds)
                    deck.masterVolume = master
                    effects = deck
                }
                music = source
            } catch { errorText = error.localizedDescription; throw error }
        }
    }

    func play(from: Double, atHostUptime: Double?) throws {
        try queue.sync { try start(from: from, host: atHostUptime) }
    }

    private func start(from: Double, host: Double?) throws {
        guard let music, from.isFinite, (0...1_000_000_000).contains(from),
              host?.isFinite != false else { throw MediaError.invalidCue(L("局部试玩尚未就绪或播放位置无效", "The selection isn’t ready or the playback position is invalid.")) }
        halt()
        offset = from; errorText = nil
        anchor = max(clock(), host ?? 0)
        guard !silent, !music.ended(at: from) else { running = true; return }
        do {
            // 先检查可用输出并预热拍掌节点，按下时不再解码，也不经过保调处理。
            if effects?.lastError != nil { try effects?.recover() }
            try effects?.preloadClap()
            let graph = try ScorePlaybackGraph(files: [.original: music.file], rate: excerpt.rate)
            self.graph = graph
            if let node = graph.nodes[.original] {
                music.cue.mix.applyPan(to: node)
                let peak = StreamPeakMeter()
                peak.observe(node); meter = peak
            }
            graph.engine.mainMixerNode.outputVolume = 0
            graph.engine.prepare()
            try graph.engine.start()
            latency = max(0, graph.timePitch.latency + graph.engine.mainMixerNode.outputPresentationLatency)
            nextPass = music.pass(at: from)
            schedule(through: from + 1)
            let now = clock()
            anchor = max(now + 0.06 + latency, host ?? 0)
            updateLevel()
            graph.nodes[.original]?.play(at: AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: anchor - latency)))
            running = true
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(4), leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume(); self.timer = timer
        } catch { halt(); errorText = error.localizedDescription; throw error }
    }

    private func schedule(through time: Double) {
        guard let music, let node = graph?.nodes[.original] else { return }
        let last = min(music.pass(at: time), nextPass + 4095)
        while nextPass <= last && (excerpt.repeatCount == 0 || nextPass < excerpt.repeatCount) {
            music.schedule(pass: nextPass, from: offset, on: node)
            nextPass += 1
        }
    }

    private func tick() {
        guard running, let music, let graph else { return }
        let time = current()
        if music.ended(at: time) {
            // 尾帧仍需接收判定结算，保留连续时钟并释放声音。
            silence()
            return
        }
        if !graph.engine.isRunning || effects?.lastError != nil {
            errorText = effects?.lastError ?? L("原曲输出已中断，请恢复播放。", "The original track stopped playing. Use Recover to resume.")
            offset = time; halt()
            return
        }
        resetFeedbackIfNeeded(at: time)
        schedule(through: time + 1)
        updateLevel()
    }

    // 保调处理的窗函数可能在段前段后产生短暂尾音，故在保调之后关闭预备和间隔的增益。
    private func updateLevel() {
        guard let graph, let music else { return }
        let time = offset + max(0, clock() - anchor + latency)
        music.applyLevel(to: graph, at: time, gain: musicGain(at: time))
    }

    private func silence() {
        timer?.cancel(); timer = nil
        graph?.nodes[.original]?.stop()
        graph?.engine.stop(); graph = nil; meter = nil; latency = 0
        effects?.stop(); feedbackPass = nil
    }

    private func halt() { running = false; silence() }
    func pause() { queue.sync { offset = current(); halt() } }
    func stop() { queue.sync { halt(); offset = 0; errorText = nil } }
    func resume() throws { try queue.sync { if !running { try start(from: offset, host: nil) } } }
    func recover() throws { try queue.sync { try start(from: current(), host: nil) } }

    private func resetFeedbackIfNeeded(at time: Double) {
        guard let feedbackPass, let music, feedbackPass != music.pass(at: time) else { return }
        effects?.stop()
        self.feedbackPass = nil
    }

    func playClap(volume: Double) { feedback { $0.playClap(volume: volume) } }
    func playEvent(_ name: String, volume: Double) { feedback { $0.playEvent(name, volume: volume) } }

    private func feedback(_ play: (MediaDeck) -> Void) {
        queue.sync {
            guard running, let music, let effects, clock() >= anchor else { return }
            let time = current()
            guard !music.ended(at: time) else { return }
            resetFeedbackIfNeeded(at: time)
            feedbackPass = music.pass(at: time)
            play(effects)
        }
    }

    private func musicGain(at time: Double) -> Double {
        guard let cue = music?.cue, !cue.mix.muted else { return 0 }
        return fadeLevel(at: time) * master * min(1, cue.volume)
    }

    private func fadeLevel(at time: Double) -> Double {
        guard let ramp else { return gain }
        return ramp.from + (gain - ramp.from) * min(1, max(0, (time - ramp.start) / ramp.duration))
    }

    func setMusicGain(_ gain: Double, fadeDuration: Double) {
        queue.sync {
            guard gain.isFinite, fadeDuration.isFinite else { return }
            let time = current()
            ramp = fadeDuration > 0 ? (time, fadeLevel(at: time), fadeDuration) : nil
            self.gain = min(1, max(0, gain))
            updateLevel()
        }
    }

    func videoFrame(for cueID: UUID) -> CGImage? { nil }
    func position(for cueID: UUID) -> Double? {
        queue.sync { music?.cue.id == cueID ? music?.position(at: current()) : nil }
    }
    func naturalEnd(for cueID: UUID) -> Bool {
        queue.sync { music?.cue.id == cueID && music?.ended(at: current()) == true }
    }
    var primaryMusicEnded: Bool { queue.sync { music?.ended(at: current()) == true } }

    func musicStatus(for cueID: UUID?) -> PlaybackMusicStatus? {
        queue.sync {
            guard let music, cueID == nil || cueID == music.cue.id else { return nil }
            let time = current(), cue = music.cue
            let source = music.position(at: time)
            let active = running && clock() >= anchor && source != nil
            let before = !music.ended(at: time) && time < Double(music.pass(at: time)) * excerpt.cycleSeconds + excerpt.preparationSeconds
            return PlaybackMusicStatus(cueID: cue.id, title: cue.title ?? cue.url.lastPathComponent, url: cue.url,
                position: source ?? (before ? excerpt.startTime : excerpt.endTime), duration: music.duration,
                remaining: max(0, (excerpt.elapsedAtEnd ?? .infinity) - time), playing: active,
                gain: active && !silent ? musicGain(at: time) : 0, switched: false,
                looping: excerpt.repeatCount != 1 && !music.ended(at: time))
        }
    }
}

/// 以每轮相对于同一主机锚点的绝对位置排程，避免逐轮累加取整误差。
struct ExcerptMusic {
    let excerpt: GameExcerpt
    var cue: MediaCue
    let file: AVAudioFile
    var duration: Double { Double(file.length) / file.processingFormat.sampleRate }

    init(excerpt: GameExcerpt, cue: MediaCue) throws {
        self.excerpt = excerpt; self.cue = cue
        file = try AVAudioFile(forReading: cue.url)
        let sampleRate = file.processingFormat.sampleRate
        guard sampleRate.isFinite, sampleRate > 0, file.length > 0,
              [excerpt.startTime, excerpt.endTime, excerpt.preparationSeconds, excerpt.playingSeconds,
               excerpt.cycleSeconds, cue.volume].allSatisfy({ $0.isFinite && $0 >= 0 }),
              (-1...1).contains(cue.mix.pan), (0.25...2).contains(excerpt.rate), excerpt.repeatCount >= 0,
              excerpt.endTime <= duration + 0.5 / sampleRate, excerpt.endTime > excerpt.startTime,
              excerpt.playingSeconds * sampleRate * excerpt.rate >= 1,
              abs(excerpt.playingSeconds * excerpt.rate - (excerpt.endTime - excerpt.startTime)) < 1e-7,
              excerpt.cycleSeconds >= excerpt.preparationSeconds + excerpt.playingSeconds,
              excerpt.cycleSeconds <= 1_000_000_000 else {
            throw MediaError.invalidCue(L("选段超出原曲或排练参数无效", "The selection extends past the end of the track or the rehearsal settings are invalid."))
        }
    }

    func pass(at time: Double) -> Int { Int(floor(time / excerpt.cycleSeconds + 1e-10)) }
    func ended(at time: Double) -> Bool { time >= (excerpt.elapsedAtEnd ?? .infinity) }

    func position(at time: Double) -> Double? {
        guard !ended(at: time) else { return nil }
        let local = time - Double(pass(at: time)) * excerpt.cycleSeconds - excerpt.preparationSeconds
        guard local >= -1e-10, local < excerpt.playingSeconds - 1e-10 else { return nil }
        return excerpt.startTime + max(0, local) * excerpt.rate
    }

    func applyLevel(to graph: ScorePlaybackGraph, at time: Double, gain: Double) {
        let level: Float = time >= 0 && position(at: time) != nil ? Float(gain) : 0
        let mixer = graph.engine.mainMixerNode
        if mixer.outputVolume != level { mixer.outputVolume = level }
    }

    func schedule(pass: Int, from base: Double, on node: AVAudioPlayerNode) {
        let begin = Double(pass) * excerpt.cycleSeconds + excerpt.preparationSeconds
        let late = max(0, base - begin)
        guard pass >= 0, excerpt.repeatCount == 0 || pass < excerpt.repeatCount,
              late < excerpt.playingSeconds else { return }
        let sampleRate = file.processingFormat.sampleRate
        let segment = ScoreLoopSchedule.segment(songStart: excerpt.startTime + late * excerpt.rate,
            songLength: (excerpt.playingSeconds - late) * excerpt.rate, outputStart: max(0, begin - base),
            playbackRate: excerpt.rate, sampleRate: sampleRate, fileFrames: file.length)
        guard segment.count > 0 else { return }
        node.scheduleSegment(file, startingFrame: segment.first, frameCount: segment.count,
            at: AVAudioTime(sampleTime: segment.timeline, atRate: sampleRate))
    }
}
