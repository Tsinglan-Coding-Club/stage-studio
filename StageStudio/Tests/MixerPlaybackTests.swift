import AVFoundation

/// 一秒立体声 PCM、手动时钟与离线渲染，不打开系统音频输出。
@MainActor func runMixerPlaybackTests() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("stage-mixer-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("source.wav")
    let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000)!
    buffer.frameLength = buffer.frameCapacity
    for frame in 0..<Int(buffer.frameLength) {
        let sign: Float = frame % 100 < 50 ? 1 : -1
        buffer.floatChannelData![0][frame] = frame < 24_000 ? sign * 0.5 : 0
        buffer.floatChannelData![1][frame] = sign * 0.25
    }
    do {
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let file = try AVAudioFile(forWriting: url, settings: settings)
        try file.write(from: buffer)
    }
    let mix = ChannelMix(muted: true, solo: true, pan: -0.65)
    let stored = try JSONEncoder().encode(mix)
    try expect(try JSONDecoder().decode(ChannelMix.self, from: stored) == mix, "混音状态可独立存回")
    try expect(try JSONDecoder().decode(ChannelMix.self, from: Data("{}".utf8)) == ChannelMix(),
               "缺省的混音字段使用居中原声")
    try expect(!mix.participatesInSolo && mix.isSuppressed(anySolo: false), "静音的独奏轨不压制其他轨")

    let music = MediaCue(url: url, kind: .music, volume: 0.8, fadeIn: 0.5, fadeOut: 0.2, title: "配乐")
    let effect = MediaCue(url: url, kind: .sound, start: 0.2, volume: 0.6, mix: ChannelMix(pan: 1))
    let deck = MediaDeck(offlineAtHostUptime: 10)
    let transport: PlaybackTransport = deck
    transport.masterVolume = 0.5
    try transport.prepare(cues: [music, effect], clapURL: nil, eventSounds: [:])
    try transport.play(from: 0, atHostUptime: 10.125)
    try expect(transport.mixerChannels.allSatisfy { !$0.active && $0.level == 0 }, "等待起播锚点时电平归零")
    try deck.advanceOffline(toHostUptime: 10.25)
    try expect(transport.mixerChannels.map(\.active) == [true, false], "不同入点各自启动")
    try deck.advanceOffline(toHostUptime: 10.375)
    var rows = transport.mixerChannels
    try expect(rows.map(\.id) == [music.id, effect.id] && rows[0].title == "配乐" && rows[1].title == "source.wav",
               "相同素材的两个媒体图层按各自编号和标题显示")
    try expect(abs(rows[0].gain - 0.2) < 1e-6 && abs(rows[0].level - 0.1) < 1e-6,
               "真实 PCM 峰值乘以推子、半程淡入和总音量")
    try expect(abs(rows[1].level - 0.075) < 1e-6, "全右声像仅估算右声道峰值")
    let sourceBefore = transport.position(for: music.id)
    transport.setChannelMix(for: effect.id, volume: 0.4, mix: ChannelMix(solo: true, pan: -1))
    rows = transport.mixerChannels
    try expect(rows[0].suppressed && rows[0].active && rows[0].gain == 0 && rows[0].level == 0
               && abs(rows[1].level - 0.1) < 1e-6, "独奏音效时音乐仍计时，现场声像和推子立即生效")
    try expect(sourceBefore == transport.position(for: music.id) && deck.scheduleResyncCount == 0,
               "混音操作不重播或重排音轨")
    transport.setChannelMix(for: music.id, volume: 1, mix: ChannelMix(solo: true))
    try expect(transport.mixerChannels.allSatisfy { !$0.suppressed && $0.gain > 0 }, "允许多路独奏")
    transport.setChannelMix(for: music.id, volume: 1, mix: ChannelMix())
    transport.setChannelMix(for: effect.id, volume: 0.4, mix: mix)
    try expect(transport.mixerChannels.map(\.suppressed) == [false, true], "被静音的独奏轨不令全场失声")
    let previous = transport.mixerChannels
    transport.setChannelMix(for: effect.id, volume: .nan, mix: ChannelMix())
    transport.setChannelMix(for: music.id, volume: 0, mix: ChannelMix(pan: .infinity))
    transport.setChannelMix(for: UUID(), volume: 0, mix: ChannelMix(muted: true))
    try expect(transport.mixerChannels == previous, "拒绝非有限数值和过期通道编号")
    transport.setChannelMix(for: effect.id, volume: 5, mix: ChannelMix(pan: -5))
    try expect(transport.mixerChannels[1].volume == 1 && transport.mixerChannels[1].mix.pan == -1,
               "推子与声像限制在有效范围内")
    transport.setMusicGain(0, fadeDuration: 0.5)
    try deck.advanceOffline(toHostUptime: 10.625)
    rows = transport.mixerChannels
    try expect(abs(rows[0].gain - 0.25) < 1e-6 && abs(rows[0].level - 0.0625) < 1e-6 && rows[1].gain == 0.5,
               "结算淡出只作用于音乐，电平随实际采样变化")
    transport.pause()
    try expect(transport.mixerChannels.allSatisfy { !$0.active && $0.level == 0 && $0.gain == 0 }, "暂停时清空电平")
    transport.setChannelMix(for: effect.id, volume: 0.7, mix: mix)
    try transport.recover()
    try deck.advanceOffline(toHostUptime: 10.75)
    try expect(transport.mixerChannels[1].mix == mix && !deck.audioOutputActive, "无声恢复保留现场混音且不开设备")
    transport.setMusicGain(1, fadeDuration: 0)
    try deck.seek(to: 0.9)
    try deck.advanceOffline(toHostUptime: 10.775)
    try expect(abs(transport.mixerChannels[0].gain - 0.25) < 1e-6, "定位后仍采用原轨淡出包络")
    transport.stop()

    try verifyMixerContinuation(url: url)
    try verifyMixerExcerpt(url: url)
    try verifyOfflinePan(url: url)
    try verifyMovieMixer(in: directory, music: music)
}

private func verifyMixerContinuation(url: URL) throws {
    let backing = MediaCue(url: url, kind: .music, loop: true, loopStart: 0.2, loopEnd: 0.5)
    var next = backing
    next.id = UUID(); next.volume = 0.35; next.trimStart = 0.1; next.mix = ChannelMix(pan: 0.75)
    var clock = 0.0
    let deck = MediaDeck(offlineAtHostUptime: 0)
    let silent = SilentTransport(clock: { clock })
    for transport in [deck as PlaybackTransport, silent] {
        clock = 0
        transport.masterVolume = 1
        try transport.prepare(cues: [backing], clapURL: nil, eventSounds: [:])
        try transport.play(from: 0, atHostUptime: 0.125)
        clock = 0.5
        if let deck = transport as? MediaDeck { try deck.advanceOffline(toHostUptime: clock) }
        transport.setChannelMix(for: backing.id, volume: 0, mix: ChannelMix(muted: true))
        try transport.releaseLoop(cueID: backing.id, mode: .endOfIteration)
        try transport.prepare(cues: [next], clapURL: nil, eventSounds: [:], preservingMusic: true)
        try transport.play(from: 0, atHostUptime: nil)
        let row = transport.mixerChannels[0]
        try expect(row.id == next.id && row.mix == next.mix && abs(row.gain - 0.35) < 1e-6,
                   "同曲跨页重新采用目的页声像和推子")
        try expect(abs((transport.position(for: next.id) ?? -1) - 0.375) < 1e-6,
                   "跨页续播保留原曲进度和原入点")
        transport.setChannelMix(for: next.id, volume: 0.75, mix: ChannelMix(muted: true))
        clock = 0.75
        if let deck = transport as? MediaDeck { try deck.advanceOffline(toHostUptime: clock) }
        try expect(abs((transport.position(for: next.id) ?? -1) - 0.625) < 1e-6 && transport.mixerChannels[0].gain == 0,
                   "静音及跨页均保留已申请的循环放行点")
        try transport.preloadMusic(url: url)
        try transport.switchMusic(to: url, volume: 0.4)
        let replacement = transport.mixerChannels[0]
        try expect(replacement.id != next.id && replacement.mix == ChannelMix() && abs(replacement.gain - 0.4) < 1e-6,
                   "结算换曲移除旧轨道和临时混音")
        transport.setChannelMix(for: replacement.id, volume: 0, mix: ChannelMix(muted: true))
        try transport.switchMusic(to: url, volume: 0.6)
        try expect(transport.mixerChannels[0].id != replacement.id && transport.mixerChannels[0].gain == 0.6,
                   "连续选用同一结算音乐时重置旧通道设置和编号")
        transport.stop()
    }
}

private func verifyMixerExcerpt(url: URL) throws {
    var clock = 0.0
    let excerpt = GameExcerpt(startTime: 0.2, endTime: 0.7, preparationSeconds: 0.25,
                              playingSeconds: 1, cycleSeconds: 1.5, rate: 0.5, repeatCount: 2)
    let transport = ExcerptTransport(excerpt: excerpt, silent: true, clock: { clock })
    let cue = MediaCue(url: url, kind: .music, mix: ChannelMix(muted: true, pan: -0.5))
    try transport.prepare(cues: [cue], clapURL: nil, eventSounds: [:])
    try transport.play(from: 0, atHostUptime: nil)
    try expect(!transport.mixerChannels[0].active, "选段预备期无音轨电平")
    clock = 0.75
    try expect(transport.mixerChannels[0].active && transport.mixerChannels[0].gain == 0, "选段静音仍按原速计时")
    transport.setChannelMix(for: cue.id, volume: 0.6, mix: ChannelMix(pan: 0.75))
    try expect(transport.mixerChannels[0].gain == 0.6 && transport.mixerChannels[0].mix.pan == 0.75
               && abs((transport.position(for: cue.id) ?? -1) - 0.45) < 1e-6, "调整选段混音不改变保调慢放位置")
    clock = 1.375
    try expect(!transport.mixerChannels[0].active && transport.mixerChannels[0].gain == 0, "选段间隔保持安静")
    transport.stop()
}

/// AVAudioEngine 开启离线模式后才运行，直接读回两个声道验证真实混音器行为。
private func verifyOfflinePan(url: URL) throws {
    let file = try AVAudioFile(forReading: url)
    let engine = AVAudioEngine(), node = AVAudioPlayerNode()
    let format = AVAudioFormat(standardFormatWithSampleRate: file.processingFormat.sampleRate, channels: 2)!
    engine.attach(node)
    engine.connect(node, to: engine.mainMixerNode, format: file.processingFormat)
    try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1024)
    guard engine.isInManualRenderingMode else { throw MediaError.output("未进入离线渲染") }
    engine.prepare(); try engine.start()
    defer { node.stop(); engine.stop() }
    node.scheduleSegment(file, startingFrame: 0, frameCount: AVAudioFrameCount(file.length), at: nil)
    var plan = MediaPlaybackPlan(cue: MediaCue(url: url, kind: .music, volume: 0.5, mix: ChannelMix(pan: -1)),
                                 sourceDuration: Double(file.length) / format.sampleRate)
    node.volume = Float(plan.gain(at: 0)); plan.cue.mix.applyPan(to: node); node.play()
    let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
    func peaks() throws -> (Float, Float) {
        for _ in 0..<4 {
            let status = try engine.renderOffline(output.frameCapacity, to: output)
            guard status == .success, output.frameLength > 0 else { throw MediaError.output("离线渲染失败") }
        }
        func peak(_ index: Int) -> Float {
            UnsafeBufferPointer(start: output.floatChannelData![index], count: Int(output.frameLength)).reduce(0) { max($0, abs($1)) }
        }
        return (peak(0), peak(1))
    }
    let left = try peaks()
    plan.cue.mix.pan = 1; plan.cue.mix.applyPan(to: node)
    let right = try peaks()
    plan.cue.mix.muted = true
    node.volume = Float(plan.gain(at: 0.2))
    let muted = try peaks()
    try expect(left.0 > 0.01 && left.1 < 0.0001 && right.1 > 0.01 && right.0 < 0.0001,
               "系统混音器离线声道读回验证左右声像")
    try expect(muted.0 < 0.0001 && muted.1 < 0.0001, "离线渲染静音后两侧都无输出")
}

private func verifyMovieMixer(in directory: URL, music: MediaCue) throws {
    guard let encoder = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]
        .first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return }
    let movie = directory.appendingPathComponent("delayed.mp4")
    let silent = directory.appendingPathComponent("picture.mp4")
    func encode(_ args: [String]) throws {
        let command = Process()
        command.executableURL = URL(fileURLWithPath: encoder)
        command.arguments = ["-v", "error", "-nostdin"] + args
        try command.run(); command.waitUntilExit()
        try expect(command.terminationStatus == 0, "生成混音影片样本")
    }
    try encode(["-f", "lavfi", "-i", "testsrc2=size=128x80:rate=25", "-itsoffset", "0.43", "-f", "lavfi",
                "-i", "sine=frequency=450:sample_rate=48000:duration=0.65", "-t", "2.2", "-c:v", "libx264",
                "-pix_fmt", "yuv420p", "-c:a", "aac", "-ac", "1", movie.path])
    try encode(["-i", movie.path, "-an", "-c:v", "copy", silent.path])
    try expect(abs((StudioAssets.length(movie) ?? -1) - 2.2) < 0.01, "含短原声的影片按完整画面时长排程")
    let delayed = try renderMovieSoundtrack(movie, seconds: 1.4)
    let first = delayed.firstIndex { abs($0) > 0.01 } ?? -1
    try expect(abs(Double(first) / 48_000 - 0.43) < 0.002 && delayed.suffix(8_000).allSatisfy { abs($0) < 0.001 },
               "离线回读保留影片片首空段与提前结束的原声")

    // 音源左声道在 0.5 秒归零，剪去前 0.4 秒后应在 0.1 秒归零。
    let original = directory.appendingPathComponent("untrimmed.mp4")
    try encode(["-i", silent.path, "-i", music.url.path, "-c:v", "copy", "-c:a", "aac", "-t", "1", original.path])
    for ext in ["mov", "mp4"] {
        let cropped = directory.appendingPathComponent("cropped." + ext)
        try encode(["-ss", "0.4", "-i", original.path, "-t", "0.55", "-c", "copy", cropped.path])
        let rendered = try renderMovieSoundtrack(cropped, seconds: 0.4)
        let last = rendered.lastIndex { abs($0) > 0.05 } ?? -1
        try expect(abs(Double(last) / 48_000 - 0.1) < 0.01, "影片裁切及编码前导只扣除一次 · " + ext)
    }
    let video = MediaCue(url: movie, kind: .video, volume: 0.6, mix: ChannelMix(pan: -0.3))
    let picture = MediaCue(url: silent, kind: .video, mix: ChannelMix(solo: true))
    let deck = MediaDeck(offlineAtHostUptime: 0)
    try deck.prepare(cues: [music, video, picture])
    try expect(deck.mixerChannels.map(\.hasAudio) == [true, true, false] && !deck.mixerChannels[0].suppressed,
               "无声影片不能通过独奏压制配乐")
    deck.setChannelMix(for: video.id, volume: 0.2, mix: ChannelMix(solo: true, pan: 1))
    try expect(deck.mixerChannels[0].suppressed && deck.mixerChannels[1].mix.pan == 1
               && deck.videoFrame(for: video.id) != nil && !deck.audioOutputActive, "影片原声调节不影响画面且不开输出设备")
    deck.stop()
    try verifyOfflinePan(url: movie)
}

private func renderMovieSoundtrack(_ url: URL, seconds: Double) throws -> [Float] {
    final class Load: @unchecked Sendable {
        let ready = DispatchSemaphore(value: 0)
        var result: Result<MovieSoundtrack?, Error>?
    }
    let load = Load()
    let task = Task.detached {
        defer { load.ready.signal() }
        do { load.result = .success(try await MovieSoundtrack.load(from: AVURLAsset(url: url))) }
        catch { load.result = .failure(error) }
    }
    guard load.ready.wait(timeout: .now() + 8) == .success, let result = load.result,
          let audio = try result.get() else {
        task.cancel()
        throw MediaError.decoding("影片音轨未就绪")
    }
    let engine = AVAudioEngine(), node = AVAudioPlayerNode()
    let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
    engine.attach(node); engine.connect(node, to: engine.mainMixerNode, format: audio.file.processingFormat)
    audio.meter.observe(node)
    try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1024)
    guard engine.isInManualRenderingMode else { throw MediaError.output("未进入影片离线渲染模式") }
    engine.prepare(); try engine.start()
    defer { node.stop(); engine.stop() }
    try expect(audio.schedule(on: node, source: 0, duration: seconds, timeline: 0), "影片原声已排程")
    node.play()
    var samples: [Float] = []
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
    while samples.count < Int(seconds * format.sampleRate) {
        let status = try engine.renderOffline(buffer.frameCapacity, to: buffer)
        guard status == .success, buffer.frameLength > 0 else { throw MediaError.output("影片原声离线渲染失败") }
        samples.append(contentsOf: UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }
    return samples
}
