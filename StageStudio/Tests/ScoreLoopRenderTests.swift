import AVFoundation
import Foundation

/// 用谱面工具的真实保调图离线渲染 100 遍。逐遍检查声音的起点、音高与静音尾部。
func runScoreLoopRenderTests() throws {
    let fm = FileManager.default
    let url = fm.temporaryDirectory.appendingPathComponent("MuxuLoop-\(UUID().uuidString).caf")
    defer { try? fm.removeItem(at: url) }
    let tempo = try RhythmTempoMap(bpm:120, firstBeat:0.4,
        points:[.init(beat:0,bpm:120),.init(beat:32,bpm:150)])
    let config = RhythmRehearsalConfig(startBeat:.init(numerator:28), endBeat:.init(numerator:36),
                                      preparationBeats:0, repeatCount:100, playbackRate:0.75)
    let plan = try RhythmRehearsalPlan(config:config, tempoMap:tempo)
    try expect(abs(plan.startTime-14.4)<1e-8 && abs(plan.playingSeconds-4.8)<1e-8, "变速段 A 点与保调时长")
    let note = ScoreSoundNote(time:14.5, duration:0.3, pitch:69)
    try ScorePitchRenderer.render(notes:[note], duration:18, to:url)
    let file = try AVAudioFile(forReading:url)
    let graph = try ScorePlaybackGraph(files:[.original:file], rate:config.playbackRate, offline:true)
    guard let node = graph.nodes[.original] else { throw ScoreError.message("缺少试听原曲节点") }
    let engine = graph.engine
    let format = engine.manualRenderingFormat
    let rate = format.sampleRate
    let frames = Int((plan.playingSeconds * rate).rounded())
    try expect(rate == 44_100 && frames == 211_680 && file.processingFormat.sampleRate == rate, "保调输出帧数")
    for index in 0..<100 {
        let part = ScoreLoopSchedule.segment(songStart:plan.startTime,
            songLength:plan.playingSeconds*config.playbackRate, outputStart:Double(index)*plan.playingSeconds,
            playbackRate:config.playbackRate, sampleRate:rate, fileFrames:file.length)
        try expect(part.first == 635_040 && part.count == 158_760 && part.timeline == Int64(index)*158_760,
                   "第 \(index+1) 遍从同一原曲帧开始，调度位置无累计取整")
        node.scheduleSegment(file,startingFrame:part.first,frameCount:part.count,
                             at:AVAudioTime(sampleTime:part.timeline,atRate:rate))
    }
    engine.prepare()
    try engine.start()
    node.play()
    defer { node.stop(); engine.stop() }
    guard let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:4096) else { throw ScoreError.message("无法分配试听缓冲") }
    var starts = [Int](), frequencies = [Double]()
    var samples = [Float]()
    samples.reserveCapacity(frames)
    for pass in 1...100 {
        samples.removeAll(keepingCapacity:true)
        var retries = 0
        while samples.count < frames {
            let count = AVAudioFrameCount(min(4096, frames-samples.count))
            let status = try engine.renderOffline(count,to:buffer)
            if status == .success, buffer.frameLength > 0, let channel = buffer.floatChannelData?[0] {
                samples.append(contentsOf: UnsafeBufferPointer(start:channel,count:Int(buffer.frameLength)))
                retries = 0
            } else if status == .error || retries > 40 {
                throw ScoreError.message("第 \(pass) 遍离线保调渲染未完成")
            } else { retries += 1 }
        }
        guard let onset = samples.firstIndex(where:{ abs($0)>0.03 }) else { throw ScoreError.message("第 \(pass) 遍无原曲") }
        starts.append(onset)
        let range = (onset+3000)..<(onset+11820)
        try expect(onset > 1500 && onset < 13_000 && range.upperBound < samples.count,
                   "第 \(pass) 遍起音位于选段前部")
        var crossings = 0
        for i in range where samples[i-1] <= 0 && samples[i] > 0 { crossings += 1 }
        let measured = Double(crossings)*rate/Double(range.count)
        frequencies.append(measured)
        try expect(abs(measured-440)<16, "第 \(pass) 遍仍为 440 Hz 附近，实测 \(measured)")
        // 每隔 16 个采样检查一秒以后的静音区，可发现回绕挂音或异常的第二次发声。
        let tailIsQuiet = stride(from:Int(rate),to:samples.count,by:16).allSatisfy { abs(samples[$0]) < 0.001 }
        try expect(tailIsQuiet, "第 \(pass) 遍尾部无挂音或多余起音")
    }
    let spread = Double(starts.max()! - starts.min()!)*1000/rate
    let difference = Double(starts.last! - starts.first!)*1000/rate
    try expect(abs(difference)<15 && spread<25, "首末起音没有明显累计偏移")
    print(String(format:"离线保调 · 100 遍 × 4.8 秒 · %d 帧 · 估计 %.1f–%.1f Hz · 起音极差 %.3f ms · 末遍相对首遍 %+.3f ms",
                 frames*100,frequencies.min()!,frequencies.max()!,spread,difference))
}
