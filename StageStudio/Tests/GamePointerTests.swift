import AppKit

/// 在隐藏窗口中检查真实命中、拖动和取消。测试不要求系统指针进入前台窗口。
@MainActor func runGamePointerTests() throws {
    let editor = try EditorStore.example()
    editor.silent = true
    guard let page = editor.project.pages.first(where:{ $0.game != nil }) else { throw StudioError.invalid("缺少游戏页") }
    editor.selectPage(page.id); editor.enterGame()
    let rect = CGRect(x:0,y:0,width:1280,height:400)
    let window = NSWindow(contentRect:rect,styleMask:.borderless,backing:.buffered,defer:false)
    window.isReleasedWhenClosed = false
    defer { window.contentView = nil; window.close() }
    let view = GameObjectView(model:editor)
    window.contentView = view; view.frame = rect
    func mouse(_ type:NSEvent.EventType,_ p:CGPoint,_ flags:NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with:type,location:window.contentView!.convert(p,to:nil),modifierFlags:flags,timestamp:0,
                           windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
    }
    let map = GameViewMap(editor.page,at:editor.playhead,width:rect.width)
    guard let g = editor.page.game, let module = editor.gameModule, let slice = editor.gameSelection,
          let a = editor.selectedAction, let path = module.trajectory(game:g,object:slice,action:a) else {
        throw StudioError.invalid("缺少飞行轨迹")
    }
    let control = map.screen(path.1)
    view.updatePointer(at:control,modifiers:[])
    try expect(view.displayedPointer == .openHand && view.toolTip?.contains("控制点") == true, "只在实际控制点提供轨迹提示")
    try expect(view.pointer(at:map.screen(path.0),modifiers:[]) == .move, "起点按整菜命中")
    try expect(editor.page.game == g && editor.gameSelection == slice, "悬停不改变文档或选择")
    view.paths = false
    try expect(view.pointer(at:control,modifiers:[]) != .openHand, "隐藏轨迹后无控制点")
    view.paths = true
    editor.modifyObject(slice.id) { $0.locked = true }
    try expect(view.pointer(at:control,modifiers:[]) == .forbidden, "锁定的控制点不可拖")
    editor.undo()
    editor.modifyObject(slice.id) { $0.states = ["waiting"] }
    try expect(view.pointer(at:control,modifiers:[]) != .openHand, "当前状态排除切片时不能调整轨迹")
    editor.undo()
    editor.scrubSimulation(event:a.event,time:0.1)
    try expect(view.pointer(at:control,modifiers:[]) == .pointingHand, "预览仅允许停止")
    view.mouseDown(with:mouse(.leftMouseDown,control))
    view.mouseDragged(with:mouse(.leftMouseDragged,.init(x:control.x+18,y:control.y)))
    view.mouseUp(with:mouse(.leftMouseUp,control))
    try expect(editor.simulatedEvent == nil && editor.page.game == g, "停止预览不会意外编辑")
    try editor.placeShape(.rectangle,fill:"#126EDD",outline:"#FFFFFF",weight:1)
    let lower = editor.gameSelection!
    try editor.placeShape(.circle,fill:"#D01030",outline:"#FFFFFF",weight:1)
    let item = editor.gameSelection!, center = map.screen(item.anchor)
    view.updatePointer(at:center,modifiers:[])
    try expect(view.displayedPointer == .move && view.toolTip?.contains("锚点") == true, "锚点解释旋转中心，拖动仍移动图层")
    view.updatePointer(at:center,modifiers:.option)
    try expect(view.toolTip?.contains(lower.name) == true && editor.gameSelection == item, "Option 预告下层且不切换选择")
    view.mouseDown(with:mouse(.leftMouseDown,center,.option))
    view.mouseUp(with:mouse(.leftMouseUp,center,.option))
    try expect(editor.gameSelection == lower, "Option 命中预告对象")
    editor.selectGameObject(item.id)
    editor.modifyObject(item.id) { $0.pose.rotation = 90 }
    let rotated = editor.gameSelection!, corners = map.corners(rotated)
    try expect(view.pointer(at:corners[0],modifiers:[]) == .resizeNESW, "旋转后左上角的斜向箭头跟随对象")
    try expect(view.pointer(at:view.rotateHandle(corners),modifiers:[]) == .rotate, "旋转把手使用旋转指针")
    let side = CGPoint(x:(corners[1].x+corners[2].x)/2,y:(corners[1].y+corners[2].y)/2)
    try expect(view.pointer(at:side,modifiers:[]) == .resizeVertical, "旋转后右边中点竖向拉伸")
    view.mouseDown(with:mouse(.leftMouseDown,side))
    let end = CGPoint(x:side.x,y:side.y+20)
    view.mouseDragged(with:mouse(.leftMouseDragged,end))
    try expect(view.displayedPointer == .resizeVertical, "拖动保持方向")
    view.mouseUp(with:mouse(.leftMouseUp,end))
    let resized = editor.gameSelection!
    try expect(resized.pose.width == rotated.pose.width+40 && resized.pose.height == rotated.pose.height, "边中点仅影响对象局部宽度")
    editor.undo()
    try expect(editor.gameSelection == rotated, "一步撤销边中点拉伸")
    view.mouseDown(with:mouse(.leftMouseDown,side))
    view.mouseDragged(with:mouse(.leftMouseDragged,end))
    NotificationCenter.default.post(name:NSWindow.didResignKeyNotification,object:window)
    try expect(view.displayedPointer == nil && editor.gameSelection == rotated, "失焦撤销未完成的手势并清除指针")
    editor.modifyObject(item.id) { $0.locked = true }
    view.updatePointer(at:center,modifiers:[])
    try expect(view.toolTip?.contains("已锁定") == true && view.toolTip?.contains(lower.name) == true, "锁层穿透提示下层对象")
    view.updatePointer(at:.init(x:-12,y:0),modifiers:[])
    try expect(view.displayedPointer == nil && view.toolTip == nil, "离开画布清除悬停")

    let pose = StageTransform(x:640,y:205,width:360,height:180,rotation:45)
    let image = NSImage(size:.init(width:800,height:400))
    let layer = StageLayer(kind:.image,name:"裁切")
    var finished = false
    let crop = MediaCropView(frame:rect,layer:layer,image:image,pose:pose,scale:1) { _ in finished = true }
    window.contentView = crop; crop.frame = rect; crop.layoutSubtreeIfNeeded()
    func point(_ x:CGFloat,_ y:CGFloat) -> CGPoint { CanvasGeometry.world(.init(x:x,y:y),in:pose) }
    try expect(crop.pointer(at:point(0,0),modifiers:[]) == .arrow, "完整图像不提示无效平移")
    try expect(crop.pointer(at:point(-180,-90),modifiers:[]) == .resizeVertical, "裁切四角方向随旋转改变")
    let edge = point(183,-42), inward = point(155,-42)
    try expect(crop.pointer(at:edge,modifiers:[]) == .resizeNWSE, "旋转后距边三点的非中点可裁切")
    crop.mouseDown(with:mouse(.leftMouseDown,edge))
    crop.mouseDragged(with:mouse(.leftMouseDragged,inward))
    try expect(crop.displayedPointer == .resizeNWSE && crop.currentCrop.right > 0 && !finished, "抓边拖动期间保持方向，不提交裁切")
    crop.mouseUp(with:mouse(.leftMouseUp,inward))
    try expect(crop.pointer(at:point(0,0),modifiers:[]) == .openHand, "已有裁切可移动图像")
    crop.mouseDown(with:mouse(.leftMouseDown,point(0,0)))
    try expect(crop.displayedPointer == .closedHand, "平移期间使用抓手")
    crop.mouseUp(with:mouse(.leftMouseUp,.init(x:-20,y:0)))
    try expect(crop.displayedPointer == nil, "框外释放不保留抓手")
    crop.cancel()
    try expect(finished && crop.pointer(at:edge,modifiers:[]) == nil, "退出裁切不再接管指针")
}
