import AVFoundation
import Foundation

/// Uses real decoded PCM and the preview renderer. Never opens an audio output device.
@MainActor func runBeatAnalysisTests() throws {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent("MuxuBeats-\(UUID().uuidString)", isDirectory: true)
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: folder) }
    let cases: [(Double, Double, Double)] = [
        (45, 1.46, 22_050), (72, 0, 16_000), (90, 4, 8_000), (97.35, 0.211, 44_100),
        (127.5, 0.444, 48_000), (154, 0.955, 32_000), (187, 0.020, 8_000), (220, 0.436, 22_050)
    ]
    for (index, values) in cases.enumerated() {
        let (bpm, first, rate) = values
        let url = folder.appendingPathComponent("pulse-\(index).caf")
        try makeBeatFixture(url, rate: rate, duration: 18, signal: .clicks(bpm, first), stereo: index == 3)
        let result = try BeatAnalyzer.analyze(url: url)
        try expect(result.issue == nil && result.recommended != nil, "\(bpm) BPM 应找到拍点")
        guard let best = result.recommended else { continue }
        try expect(abs(best.bpm - bpm) < 0.05, "速度 \(bpm) 实测 \(best.bpm)")
        try expect(abs(best.firstBeat - first) < 0.010, "保留前奏和首拍 \(first)，实测 \(best.firstBeat)")
        try expect(best.confidence >= 0.7 && best.confidence <= 1, "规则音频可信度")
        try expect(result.waveform.count == 3600 && result.waveform.max() == 1, "包络按绝对帧分桶")
        try expect(result.candidates.count <= 3 && best.matchedBeats <= best.totalBeats, "候选数量与匹配拍数")
    }
    let noisy = folder.appendingPathComponent("noisy-intro.caf")
    try makeBeatFixture(noisy, rate: 16_000, duration: 24, signal: .clicks(203, 0.327), noise: 0.18)
    let estimated = try BeatAnalyzer.analyze(url: noisy).recommended
    try expect(abs((estimated?.bpm ?? 0) - 203) < 0.05 && abs((estimated?.firstBeat ?? 0) - 0.327) < 0.012,
               "持续底噪在文件零秒的突变不应提前首拍")
    let silent = folder.appendingPathComponent("silent.caf")
    try makeBeatFixture(silent, rate: 8_000, duration: 183, signal: .silence)
    let long = try BeatAnalyzer.analyze(url: silent)
    try expect(long.issue == .silent && long.candidates.isEmpty, "静音不套用默认速度")
    try expect(long.duration == 183 && long.analyzedDuration == 180 && long.waveform.count == 36_000,
               "长音频仅分析开头三分钟")
    for (index, signal) in [BeatFixtureSignal.noise, .tone(52.55), .tone(442.13)].enumerated() {
        let url = folder.appendingPathComponent("unpitched-\(index).caf")
        try makeBeatFixture(url, rate: 22_050, duration: 15, signal: signal)
        let result = try BeatAnalyzer.analyze(url: url)
        try expect(result.issue == .irregular && result.recommended == nil, "噪声与持续音不应给出稳定节拍")
    }
    let short = folder.appendingPathComponent("short.caf")
    try makeBeatFixture(short, rate: 8_000, duration: 3, signal: .clicks(160, 0.1))
    try expect(try BeatAnalyzer.analyze(url: short).issue == .tooShort, "极短录音说明时长限制")
    let broken = folder.appendingPathComponent("broken.wav")
    try Data("not audio".utf8).write(to: broken)
    try expect((try? BeatAnalyzer.analyze(url: broken)) == nil, "损坏文件不产生可用结果")
    try expect((try? BeatAnalyzer.analyze(url: URL(string: "https://example.invalid/music.wav")!)) == nil,
               "只读取本地文件")
    try checkAnalysisCancellation(silent)
    try checkBeatPreview(silent)

    let media = URL(fileURLWithPath: "tmp/studio/media", isDirectory: true)
    let sample = try BeatAnalyzer.analyze(url: media.appendingPathComponent("rhythm-hotpot.wav"))
    try expect(sample.recommended != nil, "随附曲目应有稳定速度")
    if let best = sample.recommended {
        try expect(abs(best.bpm - 140) < 0.05 && abs(best.firstBeat - 0.4) < 0.015, "随附曲目识别 140 BPM / 0.400 秒")
        try expect(best.matchedBeats >= 210 && best.confidence > 0.7, "随附曲目全段拍点匹配")
        try expect(sample.candidates.contains { abs($0.bpm - 70) < 0.1 }, "提供半速候选")
        print(String(format: "随附伴奏 · %.3f BPM · 首拍 %.3f 秒 · %d/%d 拍匹配",
                     best.bpm, best.firstBeat, best.matchedBeats, best.totalBeats))
    }
    let overture = try BeatAnalyzer.analyze(url: media.appendingPathComponent("overture.wav"))
    try expect(overture.recommended == nil, "序曲不能强套固定拍点")
}

private enum BeatFixtureSignal {
    case silence, noise, tone(Double), clicks(Double, Double)
}

private func makeBeatFixture(_ url: URL, rate: Double, duration: Double, signal: BeatFixtureSignal,
                             stereo: Bool = false, noise: Float = 0) throws {
    let frames = Int((duration * rate).rounded())
    guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: stereo ? 2 : 1),
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
          let channels = buffer.floatChannelData else { throw BeatAnalysisError.unreadable }
    buffer.frameLength = buffer.frameCapacity
    let sample = channels[0]
    sample.update(repeating: 0, count: frames)
    func addNoise(_ amount: Float) {
        var seed: UInt64 = 1634
        for i in 0..<frames {
            seed = seed &* 6364136223846793005 &+ 1
            sample[i] += (Float(seed >> 32) / Float(UInt32.max) - 0.5) * amount
        }
    }
    switch signal {
    case .silence: break
    case .noise: addNoise(1)
    case .tone(let frequency):
        for i in 0..<frames { sample[i] = Float(0.5 * sin(2 * .pi * frequency * Double(i) / rate)) }
    case .clicks(let bpm, let first):
        var beat = 0
        while true {
            let start = Int(((first + 60 * Double(beat) / bpm) * rate).rounded())
            if start >= frames { break }
            for i in 0..<min(Int(0.032 * rate), frames - start) {
                let time = Double(i) / rate
                sample[start + i] = Float(0.8 * sin(2 * .pi * 910 * time) * exp(-142 * time))
            }
            beat += 1
        }
    }
    if noise > 0 { addNoise(noise) }
    if stereo {
        for i in 0..<frames { channels[1][i] = -sample[i] }
    }
    var settings = format.settings
    settings[AVLinearPCMIsNonInterleaved] = false
    let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    try file.write(from: buffer)
}

private func checkBeatPreview(_ silent: URL) throws {
    let grid = AnalyzedBeatGrid(bpm: 120, firstBeat: 0.4, duration: 3)!
    try expect(AnalyzedBeatGrid(bpm: .infinity, firstBeat: 0, duration: 3) == nil &&
               AnalyzedBeatGrid(bpm: 0, firstBeat: 0, duration: 3) == nil &&
               AnalyzedBeatGrid(bpm: 120, firstBeat: 3, duration: 3) == nil, "拒绝异常速度与首拍")
    try expect(grid.beats(in: 0..<0.4).isEmpty && grid.beats(in: 0.4..<1.4).count == 2,
               "引子无拍点，拍线区间左闭右开")
    let excerpt = 1.0..<2.0
    let dry = try BeatAnalyzer.preview(url: silent, range: excerpt, grid: nil)
    let wet = try BeatAnalyzer.preview(url: silent, range: excerpt, grid: grid)
    try expect(dry.frameLength == 8000 && dry.frameLength == wet.frameLength, "只解码试听选段")
    let source = dry.floatChannelData![0], preview = wet.floatChannelData![0]
    try expect((0..<8000).allSatisfy { source[$0] == 0 }, "原曲试听不叠节拍器")
    let starts = grid.beats(in: excerpt).map { Int((($0 - excerpt.lowerBound) * 8_000).rounded()) }
    try expect(starts == [3200, 7200], "波形拍点按文件时间换算到选段")
    try expect((0..<3200).allSatisfy { preview[$0] == 0 } &&
               starts.allSatisfy { abs(preview[$0 + 1]) > 0.1 }, "节拍器与拍线使用相同起点")
    try expect((try? BeatAnalyzer.preview(url: silent, range: 0..<9, grid: grid)) == nil,
               "试听限制单次解码长度")
}

private func checkAnalysisCancellation(_ url: URL) throws {
    let started = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
    let stopped = DispatchSemaphore(value: 0)
    let task = Task.detached {
        do {
            _ = try BeatAnalyzer.analyze(url: url) { fraction in
                if fraction < 0.01 {
                    started.signal()
                    _ = resume.wait(timeout: .now() + 3)
                }
            }
        } catch is CancellationError { stopped.signal() }
        catch { return }
    }
    let ready = started.wait(timeout: .now() + 3)
    task.cancel()
    resume.signal()
    try expect(ready == .success && stopped.wait(timeout: .now() + 3) == .success, "解码中取消会停止分析")
}
