import AppKit

@MainActor func runTimelinePointerTests() throws {
    let visible = CGRect(x: 0, y: 0, width: 900, height: 220)
    let x = TimelineEditing.labelWidth, y = TimelineEditing.rulerHeight
    func hit(_ layer: StageLayer, _ point: CGPoint, scale: Double = 54, viewport: CGRect? = nil) -> TimelineEditing.Hit? {
        TimelineEditing.hit(point, visible: viewport ?? visible, page: StagePage(layers: [layer]), scale: scale, durations: [:])
    }
    let tiny = StageLayer(kind: .text, name: "短字幕", start: 1, duration: 0.1)
    for scale in [6.0, 54, 100] {
        let start = x + scale, width = max(5, scale * tiny.duration)
        let left = hit(tiny, CGPoint(x: start, y: y + 15), scale: scale)
        let middle = hit(tiny, CGPoint(x: start + width / 2, y: y + 15), scale: scale)
        let right = hit(tiny, CGPoint(x: start + width, y: y + 15), scale: scale)
        try expect(left?.part == .leading && right?.part == .trailing, "短片段的两端对应各自的修剪动作")
        try expect(middle?.part == .move && middle?.part.pointer == .openHand, "缩小时短片段仍可从中间移动")
        try expect(left?.part.pointer == .resizeHorizontal && right?.part.pointer == .resizeHorizontal, "修剪两端显示横向调节")
    }
    var layer = StageLayer(kind: .text, name: "字幕", start: 3)
    let first = LayerKeyframe(time: 0, transform: .init())
    let next = LayerKeyframe(time: 0.01, transform: .init())
    layer.keyframes = [first, next]
    let framePoint = CGPoint(x: x + 3.01 * 54, y: y + 29)
    try expect(hit(layer, framePoint)?.part == .frame(next.id, movable: true), "密集关键帧优先选择离指针最近的帧")
    var packed = layer; packed.keyframes.append(LayerKeyframe(time: 0.02, transform: .init()))
    try expect(hit(packed, framePoint)?.part == .frame(next.id, movable: false), "被左右相邻帧夹住时只能定位")
    var atZero = tiny; atZero.start = 0
    try expect(hit(atZero, CGPoint(x: x, y: y + 15))?.part == .move, "零点最短片段不显示无法拖动的左把手")
    try expect(hit(layer, CGPoint(x: framePoint.x, y: y + 15))?.part == .leading, "重合的关键帧保留上方修剪区")
    try expect(hit(layer, CGPoint(x: x + 8, y: y + 20))?.part == .scrub, "轨道空处只移动播放头")
    try expect(hit(layer, CGPoint(x: x - 2, y: y + 15))?.part == .label, "图层名只选择")
    let scrolled = CGRect(x: 70, y: 9, width: 700, height: 120)
    try expect(hit(layer, CGPoint(x: 71, y: 11), viewport: scrolled) == nil, "固定表头左上角不可操作")
    try expect(hit(layer, CGPoint(x: 200, y: 42), viewport: scrolled)?.part == .label, "滚动后标题列停在视口边缘")
    try expect(hit(layer, CGPoint(x: 320, y: 32), viewport: scrolled)?.part == .scrub, "滚动后固定标尺只定位")
    try expect(hit(layer, CGPoint(x: 42, y: 78), viewport: scrolled) == nil, "视口外不接管鼠标")
    let fixedStart = TimelineEditing.resized(layer, length: 9, delta: 0, leading: true)
    let fixedEnd = TimelineEditing.resized(layer, length: 9, delta: 0, leading: false)
    try expect(fixedStart == layer && fixedEnd == layer, "吸附后无位移不把自动时长写成固定时长")
    var locked = layer; locked.locked = true
    try expect(hit(locked, framePoint)?.part == .frame(next.id, movable: false), "锁定关键帧仍能定位但不能拖动")
    try expect(hit(locked, CGPoint(x: framePoint.x, y: y + 14))?.part == .readOnly, "锁定片段没有剪辑把手")
    let music = StageLayer(kind: .music, name: "主音乐")
    let game = StagePage(layers: [music], game: GameDocument(typeID: "test", templateID: "test", settings: .null))
    let musicHit = TimelineEditing.hit(CGPoint(x: x + 20, y: y + 16), visible: visible, page: game, scale: 54, durations: [:])
    try expect(musicHit?.part == .readOnly, "游戏主音乐只提示选择")

    let editor = try EditorStore.blank()
    editor.addLayer(layer)
    editor.playhead = 1
    try expect(TimelineKeyframeTarget(layer: layer, time: editor.playhead) == .locateStart, "图层起点之前只提示定位")
    editor.toggleKeyframe(layer.id)
    try expect(editor.playhead == 3 && editor.layer == layer, "定位到图层起点不误删已有的起点帧")
    editor.playhead = 3.01
    try expect(editor.selectedKeyframe?.id == next.id, "检查器与时间轴共同选中最近帧")
    editor.toggleKeyframe(layer.id)
    try expect(editor.layer?.keyframes == [first], "执行删除时只移除提示选中的帧")
    editor.undo()
    try expect(editor.layer == layer, "删除关键帧仅需一次撤销")
    var pose = next.transform; pose.x += 10
    editor.changePose(layer.id, pose: pose)
    try expect(editor.layer?.keyframes.first == first && editor.layer?.keyframes.last?.transform == pose,
               "编辑姿态与关键帧提示命中同一帧")
}
