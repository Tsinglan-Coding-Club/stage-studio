import Foundation

@MainActor func runMotionPathTests() throws {
    try checkMotionInterpolations()
    try checkMotionEdits()
    try checkMotionPersistence()
}

private func checkMotionInterpolations() throws {
    let a = StageTransform(x: 240, y: 440, width: 120, height: 90, rotation: -30, opacity: 0.2)
    let b = StageTransform(x: 1840, y: 440, width: 280, height: 310, rotation: 90, opacity: 0.8)
    let legacy = LayerKeyframe(time: 4, transform: b)
    let oldData = try JSONEncoder().encode(legacy)
    let oldRecord = try JSONSerialization.jsonObject(with: oldData) as? [String: Any]
    try expect(oldRecord?["curve"] == nil && oldRecord?["path"] == nil, "旧关键帧不写入空字段")
    let decoded = try JSONDecoder().decode(LayerKeyframe.self, from: oldData)
    try expect(decoded == legacy, "旧记录无需路径或缓动字段")
    for f in [-0.2, 0, 0.125, 0.75, 1, 1.2] {
        try expect(decoded.interpolated(from: a, fraction: f) == a.interpolated(to: b, fraction: f), "默认关键帧完全沿用旧插值")
    }

    // X(u) = u³、Y(u) = u。时间到八分之一时，动画已完成一半。
    let cubeRoot = LayerCurve(x1: 0, y1: 1/3, x2: 0, y2: 2/3)
    let arc = LayerPath(dx1: 0, dy1: -320, dx2: 0, dy2: -320)
    try expect(abs(cubeRoot.progress(at: 0.125) - 0.5) < 1e-10, "时间贝塞尔先反解横坐标")
    let target = LayerKeyframe(time: 4, transform: b, curve: cubeRoot, path: arc)
    var layer = StageLayer(kind: .text, name: "灯牌", transform: a, start: 3, keyframes: [target])
    let midpoint = layer.pose(at: 3.5, includeMotion: false)
    try expect(abs(midpoint.x - 1040) < 1e-8 && abs(midpoint.y - 200) < 1e-8, "空间三次贝塞尔使用缓动后的进度")
    try expect(abs(midpoint.width - 200) < 1e-8 && abs(midpoint.height - 200) < 1e-8 &&
               abs(midpoint.rotation - 30) < 1e-8 && abs(midpoint.opacity - 0.5) < 1e-8, "旋转、尺寸和透明度共享本段进度")
    try expect(layer.pose(at: 2) == a && layer.pose(at: 7) == b && layer.pose(at: 14) == b, "遵守图层起点和末帧保持")
    layer.entrance = .rise
    layer.motionDuration = 1
    let entrance = layer.pose(at: 3.5)
    try expect(abs(entrance.y - midpoint.y - 50) < 1e-8 && abs(entrance.opacity - 0.25) < 1e-8, "路径与进场动作叠加")
    let crossed = LayerCurve(x1: 1, y1: 0, x2: 0, y2: 1)
    for curve in [LayerCurve.linear, .easeIn, .easeOut, .easeInOut, .smooth, crossed, cubeRoot] {
        let values = (0...100).map { curve.progress(at: Double($0) / 100) }
        try expect(values.first == 0 && values.last == 1 && zip(values, values.dropFirst()).allSatisfy { $0 <= $1 },
                   "极端交叉手柄和缓动预设均连续前进")
    }
    try expect(!LayerCurve(x1: -0.1, y1: 0, x2: 1, y2: 1).valid &&
               !LayerCurve(x1: 0, y1: 0, x2: 1, y2: .nan).valid &&
               !LayerPath(dx1: .infinity, dy1: 50, dx2: 0, dy2: 20).valid, "拒绝越界和非有限控制点")
    let turned = arc.scaled(x: 2, y: 0.5).rotated(degrees: 90)
    try expect(abs(turned.dx1 - 160) < 1e-8 && abs(turned.dy2) < 1e-8, "多选缩放与旋转同步变换控制杆")

    for curve: LayerCurve? in [nil, .easeIn, .easeOut, .easeInOut, .smooth, cubeRoot, crossed,
                               LayerCurve(x1: 0.24, y1: 1, x2: 0.72, y2: 0)] {
        layer.keyframes[0].curve = curve
        var split = layer
        let id = split.insertMotionKeyframe(at: 1.37)
        try expect(id != nil && split.keyframes.first?.id == id && split.keyframes.last?.id == target.id,
                   "插点保留目标帧编号并分配独立编号")
        try expect(split.insertMotionKeyframe(at: 1.37) == nil && split.insertMotionKeyframe(at: -1) == nil, "禁止重复或负时间插点")
        let same = (0...80).allSatisfy { step in
            let time = layer.start + Double(step) / 20
            let original = layer.pose(at: time)
            let modified = split.pose(at: time)
            return abs(original.x - modified.x) < 1e-6 && abs(original.y - modified.y) < 1e-6 &&
                abs(original.rotation - modified.rotation) < 1e-6 && abs(original.opacity - modified.opacity) < 1e-6
        }
        try expect(same, "沿曲线加点后逐帧核对路径和缓动")
        let reopened = try JSONDecoder().decode(StageLayer.self, from: JSONEncoder().encode(split))
        try expect(reopened == split && reopened.keyframes.allSatisfy(\.motionValid), "拆段后的控制杆可保存重开")
    }
    try expect(layer.insertMotionKeyframe(at: 0) != nil && layer.keyframes.first?.transform == a,
               "图层开头可补显式首帧")
    layer.locked = true
    try expect(layer.insertMotionKeyframe(at: 0.25) == nil && !MotionPathSheet.canEdit(layer), "锁定图层不可写")
    try expect(!MotionPathSheet.canEdit(nil) && !MotionPathSheet.canEdit(StageLayer(kind: .music, name: "音乐")) &&
               !MotionPathSheet.canEdit(StageLayer(kind: .game, name: "游戏")), "空选区、音轨和游戏实例没有普通图层路径入口")
}

private func checkMotionEdits() throws {
    let layer = StageLayer(kind: .text, name: "路径", start: 6, duration: 2.5)
    var draft = MotionPathDraft(layer: layer, length: layer.duration, playhead: 6)
    try expect(!draft.canInsert && !draft.hasSegment, "空层不自动写入移动")
    draft.appendMove()
    draft.move(.start, to: CGPoint(x: 100, y: 300))
    draft.move(.end, to: CGPoint(x: 1700, y: 500))
    draft.bend(true)
    draft.move(.first, to: CGPoint(x: 160, y: 20))
    draft.move(.second, to: CGPoint(x: 1400, y: -75))
    draft.setCurve(.easeInOut)
    try expect(draft.layer.transform.x == 100 && draft.frame?.transform.y == 500 && draft.frame?.curve == .easeInOut,
               "首段无显式首帧时可直接移动静态起点")
    try expect(draft.frame?.path == LayerPath(dx1: 60, dy1: -280, dx2: -300, dy2: -575), "拖动舞台控制杆按端点保存偏移")
    draft.move(.end, to: CGPoint(x: 1800, y: 490))
    try expect(draft.location(.second) == CGPoint(x: 1500, y: -85), "拖动端点时控制杆一起移动")
    draft.seek(0.4)
    try expect(draft.insert() && draft.layer.keyframes.count == 2 && !draft.canInsert, "播放头插入曲线节点后禁止重复加点")
    draft.retime(5)
    try expect(abs(draft.time - 0.99) < 1e-9, "关键帧不能穿过后继帧")
    draft.select(1)
    draft.retime(8)
    try expect(draft.time == 2.5 && !draft.canAppend, "到达时间不越过剪辑末尾")
    draft.move(.start, to: CGPoint(x: 660, y: 420))
    try expect(draft.layer.keyframes[0].transform.x == 660 && draft.layer.transform.x == 100, "后续段起点与前段终点共享")
    draft.bend(false)
    draft.setCurve(.linear)
    try expect(draft.frame?.path == nil && draft.frame?.curve == nil, "恢复直线和线性时清除可选字段")
    draft.remove()
    draft.remove()
    try expect(draft.frame == nil && draft.time == 0 && draft.valid, "删除至空仍可继续编辑")
    var explicit = layer
    explicit.keyframes = [.init(time: 0, transform: .full), .init(time: 2, transform: .full)]
    var adjusted = MotionPathDraft(layer: explicit, length: 2.5, playhead: 6)
    adjusted.move(.start, to: CGPoint(x: 420, y: 220))
    try expect(adjusted.index == 1 && adjusted.layer.keyframes[0].transform.x == 420 &&
               adjusted.layer.transform == explicit.transform, "显式零秒帧是第一段真正的起点")
    adjusted.select(0)
    try expect(!adjusted.hasSegment, "零时长帧不显示无效控制杆")
}

@MainActor private func checkMotionPersistence() throws {
    let model = try EditorStore.blank()
    let source = StageLayer(kind: .text, name: "标题", text: "序幕", start: 2)
    model.addLayer(source)
    model.playhead = 2.5
    model.activeSheet = .motionPath
    let before = model.state
    guard let edit = MotionPathEdit(model: model) else { throw StudioError.invalid("运动路径面板打开失败") }
    var draft = edit.initial
    draft.appendMove()
    draft.bend(true)
    draft.setCurve(.easeOut)
    draft.retime(3)
    try expect(model.state == before && model.playhead == 2.5, "修改和预览只动草稿")
    model.activeSheet = nil
    try expect(!edit.apply(draft, to: model) && model.state == before, "取消后不能写回旧草稿")
    model.activeSheet = .motionPath
    try expect(edit.apply(draft, to: model) && !edit.apply(draft, to: model), "同一份修改只提交一次")
    let after = model.state
    model.activeSheet = nil
    model.undo()
    try expect(model.state == before, "移动、改时、弯曲和缓动一次撤销")
    model.redo()
    try expect(model.state == after && model.layer?.text == source.text, "一次重做恢复全部运动数据且保留内容")
    let copy = draft.layer.copied()
    try expect(copy.keyframes[0].id != draft.layer.keyframes[0].id && copy.keyframes[0].path == draft.frame?.path &&
               copy.keyframes[0].curve == .easeOut, "复制图层保留路径和曲线，重建关键帧编号")
    var invalid = model.project
    invalid.acts[0].scenes[0].pages[0].layers[0].keyframes[0].curve?.x1 = 1.1
    var rejected = false
    do { try invalid.validateStructure() } catch { rejected = true }
    try expect(rejected, "文稿校验拒绝越界的缓动参数")
    let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("运动路径.stageshow")
    try model.assets.store.save(model.project, to: file)
    try expect(try PackageStore().open(file) == model.project, "保存重开后关键帧、路径和缓动一致")
}
