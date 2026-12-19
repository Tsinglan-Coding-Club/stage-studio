import AppKit

func runCanvasTests() throws {
    let t = StageTransform(x: 400, y: 300, width: 200, height: 80, rotation: 45)
    let p = CanvasGeometry.world(CGPoint(x: 90, y: 30), in: t)
    try expect(CanvasGeometry.contains(p, in: t), "旋转图层须逆变换命中")
    try expect(!CanvasGeometry.contains(CGPoint(x: 495, y: 265), in: t), "包围盒空角不可命中")
    let local = CanvasGeometry.local(p, in: t)
    try expect(abs(local.x - 90) < 0.0001 && abs(local.y - 30) < 0.0001, "局部与舞台坐标往返")
    let handle = CGPoint(x: 1, y: 1)
    let resized = CanvasGeometry.resize(t, handle: handle, delta: CGPoint(x: 50, y: 30), proportional: false)
    let oldAnchor = CanvasGeometry.world(CGPoint(x: -t.width/2, y: -t.height/2), in: t)
    let newAnchor = CanvasGeometry.world(CGPoint(x: -resized.width/2, y: -resized.height/2), in: resized)
    try expect(hypot(oldAnchor.x - newAnchor.x, oldAnchor.y - newAnchor.y) < 0.0001, "旋转缩放固定对角")
    let proportional = CanvasGeometry.resize(t, handle: handle, delta: CGPoint(x: 50, y: 30), proportional: true)
    try expect(abs(proportional.width / proportional.height - 2.5) < 0.0001, "Shift 缩放保持比例")
    let tiny = CanvasGeometry.resize(t, handle: handle, delta: CGPoint(x: -10000, y: -10000), proportional: false)
    try expect(tiny.width >= 1 && tiny.height >= 1, "缩放不得翻转或产生负尺寸")
    let snap = CanvasGeometry.snap(StageTransform(x: 1277, y: 398, width: 100, height: 100), neighbors: [], tolerance: 5)
    try expect(snap.0.x == 1280 && snap.0.y == 400 && snap.1 == [1280] && snap.2 == [400], "舞台中心吸附及参考线")
    let neighbor = StageTransform(x: 600, y: 300, width: 200, height: 100)
    let aligned = CanvasGeometry.snap(StageTransform(x: 449, y: 200, width: 100, height: 50), neighbors: [neighbor], tolerance: 3)
    try expect(aligned.0.x == 450 && aligned.1 == [500], "相邻图层边缘吸附")
    // 原生事件验证回调协议：拖动中不提交，松手恰好提交一次。
    let layer = StageLayer(kind: .text, name: "测试", transform: StageTransform(x: 400, y: 400, width: 200, height: 100))
    var calls: [(StageTransform, Bool)] = []
    var removed = false
    let canvas = StageCanvas(frameData: RenderFrame(page: StagePage(layers: [layer])), selection: layer.id,
                             interactive: true, select: { _ in }, edit: { _ in },
                             transform: { _, pose, final in calls.append((pose, final)) }, remove: { _ in removed = true })
    let view = StageCanvasView(canvas: canvas)
    view.frame = CGRect(x: 0, y: 0, width: 2560, height: 800)
    func mouse(_ type: NSEvent.EventType, _ x: Double) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 400), modifierFlags: [.option], timestamp: 0,
                          windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    view.mouseDown(with: mouse(.leftMouseDown, 400))
    view.mouseDragged(with: mouse(.leftMouseDragged, 420))
    view.mouseDragged(with: mouse(.leftMouseDragged, 430))
    view.mouseUp(with: mouse(.leftMouseUp, 430))
    try expect(calls.count == 3 && calls.map { $0.1 } == [false, false, true], "整次拖动仅 mouseUp 提交撤销分组")
    try expect(calls.last?.0.x == 430, "Option 拖动绕过吸附")
    view.mouseUp(with: mouse(.leftMouseUp, 430))
    try expect(calls.count == 3, "重复 mouseUp 不重复提交")
    view.canvas.frameData.page.layers[0].locked = true
    view.mouseDown(with: mouse(.leftMouseDown, 400))
    view.mouseDragged(with: mouse(.leftMouseDragged, 460))
    view.mouseUp(with: mouse(.leftMouseUp, 460))
    let delete = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                 context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 51)!
    view.keyDown(with: delete)
    try expect(calls.count == 3 && !removed, "锁定图层禁止拖动和删除")
    view.canvas.interactive = false
    view.mouseDown(with: mouse(.leftMouseDown, 400))
    view.mouseDragged(with: mouse(.leftMouseDragged, 460))
    view.mouseUp(with: mouse(.leftMouseUp, 460))
    try expect(calls.count == 3, "播放模式禁止编辑")

}
