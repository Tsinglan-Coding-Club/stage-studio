import AVFoundation

func runExcerptTransportTests() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("stage-excerpt-\(UUID()).caf")
    defer { try? FileManager.default.removeItem(at: url) }
    let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 66150)!
    buffer.frameLength = buffer.frameCapacity
    for index in 0..<Int(buffer.frameLength) {
        // 选段之外的高音可识别误播文件开头或尾声。
        let frequency = (11025..<55125).contains(index) ? (index < 46305 ? 440.0 : 660.0) : 1320.0
        buffer.floatChannelData![0][index] = Float(sin(Double(index) * 2 * .pi * frequency / 44100) * 0.5)
    }
    do {
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }
    let cue = MediaCue(url: url, kind: .music, volume: 0.7, title: "排练单音")
    let excerpt = GameExcerpt(startTime: 0.25, endTime: 1.25, preparationSeconds: 0.25,
        playingSeconds: 2, cycleSeconds: 2.5, rate: 0.5, repeatCount: 2)
    var now = 100.0
    let deck = ExcerptTransport(excerpt: excerpt, silent: true, clock: { now })
    try deck.prepare(cues: [cue], clapURL: nil, eventSounds: [:])
    try deck.play(from: 0, atHostUptime: 102)
    try expect(deck.elapsed == 0 && deck.elapsed(atHostUptime: 100) == nil, "选段等待主机锚点")
    now = 102.125
    try expect(deck.position(for: cue.id) == nil && deck.musicStatus(for: nil)?.playing == false, "倒数不播原曲")
    try expect(deck.musicStatus(for: nil)?.position == 0.25, "倒数显示原曲 A 点")
    now = 102.25
    try expect(deck.position(for: cue.id) == 0.25, "倒数结束从选段开始")
    try expect(deck.elapsed(atHostUptime: .nan) == nil && deck.elapsed(atHostUptime: 102.5) == nil, "拒绝非法或未来时间")
    now = 103.25
    try expect(deck.elapsed == 1.25 && deck.position(for: cue.id) == 0.75, "慢放只影响曲中位置")
    try expect(deck.musicStatus(for: nil)?.duration == 1.5 && deck.musicStatus(for: nil)?.remaining == 3.5, "状态区分原曲长度和剩余真实秒")
    try expect(deck.musicStatus(for: UUID()) == nil && deck.position(for: UUID()) == nil, "拒绝其他轨道的查询")
    deck.pause()
    now = 120
    try expect(!deck.isPlaying && deck.elapsed == 1.25 && deck.elapsed(atHostUptime: 119) == nil, "暂停冻结选段")
    try deck.resume()
    try expect(deck.elapsed(atHostUptime: 103) == nil, "恢复后拒绝旧输入")
    now = 121
    try expect(deck.position(for: cue.id) == nil && !deck.primaryMusicEnded, "第一轮 B 点进入间隔")
    now = 121.25
    try expect(deck.elapsed == 2.5 && deck.position(for: cue.id) == nil, "第二轮预备时连续计时")
    try expect(deck.elapsed(atHostUptime: 121.125) == 2.375, "跨轮回算输入时间不回绕")
    now = 121.5
    try expect(deck.position(for: cue.id) == 0.25, "第二轮从 A 点重新开始")
    try deck.recover()
    try expect(deck.elapsed == 2.75 && deck.position(for: cue.id) == 0.25, "恢复保留已经过的轮次")
    now = 123.5
    try expect(deck.naturalEnd(for: cue.id) && deck.position(for: cue.id) == nil, "末轮 B 点直接结束")
    try expect(deck.musicStatus(for: nil)?.position == 1.25 && deck.musicStatus(for: nil)?.remaining == 0, "结束显示 B 点")
    now = 130
    try expect(deck.isPlaying && deck.elapsed == 11.25 && deck.primaryMusicEnded, "结束后时钟继续供判定结算")
    deck.stop()
    try expect(!deck.isPlaying && deck.elapsed == 0 && deck.elapsed(atHostUptime: now) == nil, "停止使输入时基失效")
    try deck.play(from: 3, atHostUptime: nil)
    try expect(deck.position(for: cue.id) == 0.375, "定位到第二轮内部")
    var rejected = false
    do { try deck.prepare(cues: [], clapURL: nil, eventSounds: [:]) } catch { rejected = true }
    try expect(rejected && !deck.isPlaying && deck.lastError != nil && deck.musicStatus(for: nil) == nil, "预载失败不保留上一条原曲")
    try deck.prepare(cues: [cue], clapURL: nil, eventSounds: [:])
    try expect(deck.lastError == nil, "重新预载清除错误")
    let infinite = GameExcerpt(startTime: 0.25, endTime: 1.25, preparationSeconds: 0,
        playingSeconds: 0.5, cycleSeconds: 0.5, rate: 2, repeatCount: 0)
    let loop = ExcerptTransport(excerpt: infinite, silent: true, clock: { now })
    try loop.prepare(cues: [cue], clapURL: nil, eventSounds: [:])
    try loop.play(from: 0, atHostUptime: nil)
    now += 50000.25
    try expect(loop.position(for: cue.id) == 0.75 && !loop.primaryMusicEnded, "无限快放可跨过大量轮次")
    now += 0.25
    try expect(loop.position(for: cue.id) == 0.25, "零间隔无预备时直接回绕")
    loop.stop()

    let invalid = GameExcerpt(startTime: 0.25, endTime: 1.75, preparationSeconds: 0,
        playingSeconds: 1.5, cycleSeconds: 1.5, rate: 1, repeatCount: 1)
    rejected = false
    do { _ = try ExcerptMusic(excerpt: invalid, cue: cue) } catch { rejected = true }
    try expect(rejected, "拒绝 B 点越过文件末尾的选段")

    for rate in [0.25, 1.0, 2.0] {
        try verifyExcerptRendering(cue: cue, rate: rate)
    }
    try verifyExcerptRendering(cue: cue, rate: 0.5, from: 1.875)
}

private func verifyExcerptRendering(cue: MediaCue, rate: Double, from base: Double = 0) throws {
    let duration = 1 / rate
    let excerpt = GameExcerpt(startTime: 0.25, endTime: 1.25, preparationSeconds: 0.25,
        playingSeconds: duration, cycleSeconds: duration + 0.5, rate: rate, repeatCount: 2)
    let music = try ExcerptMusic(excerpt: excerpt, cue: cue)
    let graph = try ScorePlaybackGraph(files: [.original: music.file], rate: rate, offline: true)
    let engine = graph.engine
    guard engine.isInManualRenderingMode, let node = graph.nodes[.original] else {
        throw MediaError.output("未启用离线渲染")
    }
    engine.prepare()
    try engine.start()
    defer { node.stop(); engine.stop() }
    music.schedule(pass: 0, from: base, on: node)
    music.schedule(pass: 1, from: base, on: node)
    node.play()
    let block = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 1024)!
    let sampleRate = engine.manualRenderingFormat.sampleRate
    var samples: [Float] = []
    while samples.count < Int((excerpt.elapsedAtEnd! - base + 0.25) * sampleRate) {
        music.applyLevel(to: graph, at: base + Double(samples.count) / sampleRate, gain: cue.volume)
        let status = try engine.renderOffline(block.frameCapacity, to: block)
        guard status == .success, block.frameLength > 0 else { throw MediaError.output("选段离线渲染中断") }
        samples.append(contentsOf: UnsafeBufferPointer(start: block.floatChannelData![0], count: Int(block.frameLength)))
    }
    func window(_ start: Double, _ length: Double) -> ArraySlice<Float> {
        samples[Int((start - base) * sampleRate)..<Int((start + length - base) * sampleRate)]
    }
    if base > 0 {
        // 从选段末尾的 660 Hz 区域恢复，若从头重排则会错误地播出 440 Hz。
        let tone = window(base + 0.1, 0.2)
        let crossings = zip(tone, tone.dropFirst()).filter { $0 <= 0 && $1 > 0 }.count
        try expect(abs(Double(crossings) * 5 - 660) < 20, "从已播放的原曲位置恢复")
    }
    for start in [0.0, 0.25 + duration, excerpt.cycleSeconds, excerpt.elapsedAtEnd!] where start >= base {
        try expect(window(start + 0.075, 0.1).allSatisfy { abs($0) < 0.001 }, "离线 \(rate)× 倒数、间隔和结束后没有原曲")
    }
    for pass in [0.0, 1.0] {
        let center = pass * excerpt.cycleSeconds + excerpt.preparationSeconds + duration * 0.5
        guard center - 0.125 >= base else { continue }
        let tone = window(center - 0.125, 0.25)
        let crossings = zip(tone, tone.dropFirst()).filter { $0 <= 0 && $1 > 0 }.count
        try expect(abs(Double(crossings) * 4 - 440) < 18 && tone.contains { abs($0) > 0.05 },
                   "离线 \(rate)× 第 \(Int(pass) + 1) 轮使用选段并保持 440 Hz")
    }
}
