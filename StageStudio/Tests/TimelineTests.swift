import Foundation

func runTimelineTests() throws {
    let asset = UUID()
    let layer = StageLayer(kind: .video, name: "片段", assetID: asset, start: 3, trimStart: 2)
    let page = StagePage(layers: [layer])
    try expect(TimelineEditing.length(layer, page: page, durations: [asset: 12]) == 10, "素材余长按 assetID 查询")
    try expect(TimelineEditing.moved(layer, delta: -20).start == 0, "片段不可移到负时间")
    let trimmed = TimelineEditing.resized(layer, length: 10, delta: 2, leading: true)
    try expect(trimmed.start == 5 && trimmed.trimStart == 4 && trimmed.duration == 8, "入点修剪保持末尾与素材同步")
    let extended = TimelineEditing.resized(layer, length: 10, delta: -20, leading: true)
    try expect(extended.start == 1 && extended.trimStart == 0, "不得延伸到素材负入点")
    try expect(TimelineEditing.resized(layer, length: 10, delta: -30, leading: false).duration == 0.1, "片段保留最小长度")
    var locked = layer; locked.locked = true
    try expect(!TimelineEditing.editable(locked, page: page), "锁定图层只读")
    let music = StageLayer(kind: .music, name: "主音乐")
    let gamePage = StagePage(layers: [music], game: GameDocument(typeID: "test", templateID: "test", settings: .null))
    try expect(!TimelineEditing.editable(music, page: gamePage), "游戏主音乐禁止改时间")
    try expect(TimelineEditing.editable(music, page: StagePage(layers: [music])), "普通页音乐可编排")

    let first = LayerKeyframe(time: 1, transform: StageTransform())
    let middle = LayerKeyframe(time: 2, transform: StageTransform())
    let last = LayerKeyframe(time: 3, transform: StageTransform())
    var animated = StageLayer(kind: .text, name: "动画", duration: 5)
    animated.keyframes = [first, middle, last]
    let right = TimelineEditing.keyframeMoved(animated, id: middle.id, delta: 10, length: 5, snap: true)
    try expect(right.keyframes[1].time < 3 && right.keyframes[1].time > 2.9, "关键帧不可跨越右侧邻帧")
    let left = TimelineEditing.keyframeMoved(animated, id: middle.id, delta: -10, length: 5, snap: true)
    try expect(left.keyframes[1].time > 1 && left.keyframes[1].time < 1.1, "关键帧不可碰撞左侧邻帧")
    let snapped = TimelineEditing.keyframeMoved(animated, id: middle.id, delta: 0.24, length: 5, snap: true)
    try expect(abs(snapped.keyframes[1].time - 2.2) < 0.00001, "关键帧吸附到绝对 0.1 秒网格")
    let end = TimelineEditing.keyframeMoved(animated, id: last.id, delta: 10, length: 5, snap: false)
    try expect(end.keyframes.last?.time == 5, "关键帧不可拖出片段结尾")
    let origin = TimelineEditing.keyframeMoved(animated, id: first.id, delta: -10, length: 5, snap: false)
    try expect(origin.keyframes.first?.time == 0, "关键帧不得出现负时间")
    let ticks = TimelineEditing.ticks(offset: 86300 * 100, width: 1000, scale: 100, step: 1)
    try expect(ticks.count <= 12 && ticks.first == 86300, "24 小时时间轴只枚举视口内刻度")
    var peaks: [Float] = [0, 0]
    let samples: [Float] = [0.1, -0.8, 0.2, -0.4]
    samples.withUnsafeBufferPointer { buffer in TimelinePeaks.accumulate(buffer.baseAddress!, count: buffer.count, offset: 0, total: 4, into: &peaks) }
    try expect(abs(peaks[0] - 0.8) < 0.0001 && abs(peaks[1] - 0.4) < 0.0001, "波形每区间保留真实绝对峰值")
    let otherChannel: [Float] = [0.9, 0, 0, -0.7]
    otherChannel.withUnsafeBufferPointer { buffer in TimelinePeaks.accumulate(buffer.baseAddress!, count: buffer.count, offset: 0, total: 4, into: &peaks) }
    try expect(abs(peaks[0] - 0.9) < 0.0001 && abs(peaks[1] - 0.7) < 0.0001, "多声道峰值合并不抵消")
}
