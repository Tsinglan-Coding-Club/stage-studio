import AppKit
import AVFoundation

@MainActor func runV15PreviewTests() throws {
    let model = try EditorStore.blank()
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("preview-\(UUID()).caf")
    defer { try? FileManager.default.removeItem(at: url) }
    let format = AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32000)!
    buffer.frameLength = 32000
    memset(buffer.floatChannelData![0], 0, 32000 * MemoryLayout<Float>.size)
    do {
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }
    let asset = try model.assets.importFile(url, as: .music)
    let layer = StageLayer(kind: .music, name: "Delayed cropped track", assetID: asset.id,
                           start: 10, duration: 2, trimStart: 1)
    let page = StagePage(name: "Preview timing", layers: [layer])
    let audio = CaptionAudioPlayer()
    audio.load(page: page, assets: model.assets)
    try expect(audio.waveformPosition(at: 0) == nil && audio.waveformPosition(at: 9.999) == nil,
               "字幕波形在媒体入场前留空，不提前播放原曲")
    try expect(audio.waveformPosition(at: 10) == 1 && audio.waveformPosition(at: 11) == 2,
               "字幕波形以页面入场时间和素材裁切点映射原曲")
    try expect(audio.waveformPosition(at: 12) == nil, "字幕波形遵守图层出场裁切")
    var tick: Double?
    audio.toggle(pageTime: 0, silent: true) { tick = $0 }
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.13))
    try expect(tick.map { $0 > 0 && $0 < 1 } == true && audio.playing, "入场前字幕播放头连续走时，不跳到第十秒")
    audio.stop()
    var loop = layer
    loop.loop = true; loop.loopStart = 1; loop.loopEnd = 2; loop.duration = 3
    audio.load(page: StagePage(name: "Loop", layers: [loop]), assets: model.assets)
    try expect(audio.waveformPosition(at: 11.5) == 1.5, "字幕波形沿用局部循环的源位置")
    audio.stop()
    try expect(!audio.playing, "字幕停止幂等且清除播放状态")
    model.silent = true
    model.updatePage("Preview test") { $0.layers = [layer]; $0.mixVolume = 0.25 }
    model.playhead = 0
    model.timelineAudition.toggle(editor: model)
    try expect(model.timelineAudition.playing, "时间轴可在静音测试环境启动统一页内时钟")
    model.playhead = 5
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.08))
    try expect(model.playhead >= 5 && model.playhead < 5.5, "时间轴拖动后从新位置继续，旧时钟不覆盖 seek")
    model.playhead = 0
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.08))
    try expect(model.playhead >= 0 && model.playhead < 0.5, "回到开头后试听时钟不跳回原位置")
    model.activeSheet = .captions
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
    try expect(!model.timelineAudition.playing, "打开字幕工具停止时间轴试听，避免两路声音")
    model.activeSheet = nil
    let image = NSImage(size: NSSize(width: 1920, height: 600))
    let output = StageSignalSimulator.process(image, mode: .stretch1080p)
    try expect(output.size == image.size && output.representations.first?.pixelsWide == 1920 &&
               output.representations.first?.pixelsHigh == 1080, "1080p 模拟经过真实信号栅格并保持舞台显示比例")
}
