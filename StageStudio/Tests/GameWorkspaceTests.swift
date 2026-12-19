import AppKit

/// 隐藏窗口直接投递 NSEvent。只检查编辑器草稿，不启动媒体、设备或演出会话。
@MainActor func runGameWorkspaceTests() throws {
    let editor = try EditorStore.example()
    editor.silent = true
    guard let page = editor.project.pages.first(where:{ $0.game != nil }) else { throw StudioError.invalid("示例缺少游戏页") }
    editor.selectPage(page.id)
    editor.enterGame()
    try expect(editor.gameObjectID == "slice.1" && editor.gameTab == 1 && editor.gamePlayer == 1, "默认打开香菇切片事件")
    guard let game = editor.page.game, let module = editor.gameModule, let slice = editor.gameSelection,
          let action = editor.selectedAction, let path = module.trajectory(game:game,object:slice,action:action) else {
        throw StudioError.invalid("示例缺少命中轨迹")
    }
    try expect(editor.gameLayout.related[slice.id] == "ingredient.1", "可在整菜与切片间切换")
    try expect(editor.gameLayout.poses[slice.id] == nil && editor.gameLayout.poses["splash"] == nil, "未触发的特效不参与命中测试")
    let view = GameObjectView(model:editor)
    let bounds = CGRect(x:0,y:0,width:1280,height:400)
    let window = NSWindow(contentRect:bounds,styleMask:.borderless,backing:.buffered,defer:false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    view.frame = bounds
    defer { window.contentView = nil; window.close() }
    let map = GameViewMap(editor.page,at:editor.playhead,width:bounds.width)
    func send(_ type: NSEvent.EventType, _ p: CGPoint, _ flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.mouseEvent(with:type,location:view.convert(p,to:nil),modifierFlags:flags,timestamp:0,
                                     windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
        switch type {
        case .leftMouseDown: view.mouseDown(with:event)
        case .leftMouseUp: view.mouseUp(with:event)
        default: view.mouseDragged(with:event)
        }
    }
    func drag(_ a: CGPoint, _ b: CGPoint, flags: NSEvent.ModifierFlags = []) {
        send(.leftMouseDown,a,flags)
        send(.leftMouseDragged,.init(x:(a.x+b.x)/2,y:(a.y+b.y)/2),flags)
        send(.leftMouseDragged,b,flags)
        send(.leftMouseUp,b,flags)
    }
    func click(_ p: CGPoint, flags: NSEvent.ModifierFlags = []) {
        send(.leftMouseDown,map.screen(p),flags)
        send(.leftMouseUp,map.screen(p),flags)
    }
    func near(_ a: CGPoint, _ b: CGPoint) -> Bool { hypot(a.x-b.x,a.y-b.y) < 0.01 }
    editor.gameEventID = "miss"
    try expect(editor.selectedAction == action, "动作编号优先于上次事件")
    editor.gameActionID = nil
    try expect(editor.selectedAction == nil, "未绑定的漏拍事件不能沿用命中轨迹")
    editor.selectGameObject(slice.id)
    try expect(editor.gameEventID == "miss" && editor.gameActionID == nil, "再次点击所选图层保留显式事件")
    editor.gameEventID = "hit"
    editor.selectGameObject(slice.id)
    try expect(editor.gameActionID == action.id, "按当前来源恢复对应动作")
    let control = map.screen(path.1)
    drag(control,.init(x:control.x+24,y:control.y+12))
    guard let updated = editor.page.game, let current = editor.selectedAction,
          let moved = module.trajectory(game:updated,object:slice,action:current) else { throw StudioError.invalid("拖动后轨迹丢失") }
    try expect(near(map.screen(moved.1),.init(x:control.x+24,y:control.y+12)), "拖动控制点按实际画布比例反算")
    try expect(path.0 == moved.0 && path.2 == moved.2 && current.id == action.id, "调整弧线保留起点、落点和动作")
    editor.undo()
    try expect(editor.page.game == game, "一次撤销还原完整轨迹手势")
    editor.redo()
    try expect(editor.page.game == updated, "重做还原轨迹")
    editor.undo()
    click(.init(x:2028,y:478))
    try expect(editor.gameObjectID == "board.1", "切片的默认矩形不会遮住砧板")
    editor.selectGameObject(slice.id)
    drag(map.screen(path.0),map.screen(.init(x:path.0.x-40,y:path.0.y+10)))
    try expect(editor.gameObjectID == "ingredient.1" && editor.gameTab == 0, "点击整菜切换到外观")
    try expect(editor.gameSelection?.pose.x == path.0.x-40 && editor.gameSelection?.pose.y == path.0.y+10, "整菜拖动更新位置")
    editor.undo()
    try expect(editor.page.game == game, "整菜拖动合并为一步撤销")
    editor.selectGameObject(nil)
    let knife = editor.gameLayout.poses["knife.1"]!.displayPose
    click(.init(x:knife.x,y:knife.y))
    try expect(editor.gameObjectID == "knife.1", "抬刀位置可选中刀身")
    editor.selectGameObject("ingredient.1")
    editor.modifyObject("ingredient.1") {
        $0.pose.x = 1050; $0.pose.y = 395; $0.pose.rotation = 32; $0.anchorX = 0.1
        $0.flipX = true; $0.flipY = true
    }
    let flipped = editor.gameSelection!
    editor.selectGameObject(nil)
    click(.init(x:flipped.displayPose.x,y:flipped.displayPose.y))
    try expect(editor.gameObjectID == flipped.id, "非中心锚点翻转后可在实际显示位置选中")
    let corners = map.corners(flipped)
    drag(corners[2],.init(x:corners[2].x+36,y:corners[2].y+8),flags:.shift)
    let enlarged = editor.gameSelection!
    let after = map.corners(enlarged)
    try expect(near(corners[0],after[0]) && !near(corners[2],after[2]), "旋转翻转后缩放仍固定对角")
    try expect(abs(enlarged.pose.width/enlarged.pose.height-1) < 0.0001, "Shift 保持宽高比")
    let handle = view.rotateHandle(after), anchor = map.screen(enlarged.anchor)
    drag(handle,.init(x:anchor.x-(handle.y-anchor.y),y:anchor.y+(handle.x-anchor.x)),flags:.shift)
    try expect(abs(editor.gameSelection!.pose.rotation-120) < 0.01, "Shift 旋转以实际锚点为中心吸附到 15 度")
    editor.modifyObject("ingredient.1") { $0.states = ["waiting"] }
    try expect(editor.gameLayout.inactive.contains("ingredient.1"), "排除当前状态不可见的选区及手柄")
    editor.gameState = "waiting"
    try expect(editor.gameLayout.poses["ingredient.1"] != nil, "切换到可见状态可继续编辑")
    editor.setVisibility("ingredient.1")
    try expect(editor.gameLayout.poses["ingredient.1"] == nil, "显隐开关优先于状态")
    editor.setVisibility("ingredient.1")
    editor.scrubSimulation(event:"hit",time:0.12)
    let escape = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,
                                    context:nil,characters:"",charactersIgnoringModifiers:"",isARepeat:false,keyCode:53)!
    view.keyDown(with:escape)
    try expect(editor.simulatedEvent == nil && editor.editingGame, "Esc 优先停止动作预览")
    editor.selectGameObject("board.1")
    let board = editor.gameSelection!
    let boardPoint = CGPoint(x:board.pose.x-50,y:board.pose.y)
    let start = map.screen(boardPoint)
    send(.leftMouseDown,start)
    send(.leftMouseDragged,.init(x:start.x+20,y:start.y-30))
    view.keyDown(with:escape)
    send(.leftMouseUp,start)
    try expect(editor.gameSelection == board, "拖动过程中 Esc 还原初值，松手不重复提交")
    editor.modifyObject(board.id) { $0.locked = true }
    click(boardPoint)
    try expect(editor.gameObjectID != board.id, "锁定的砧板不拦截点击")
    let layerCount = editor.page.layers.count
    try editor.placeShape(.diamond,fill:"#55B7EE",outline:"#FAFAFA",weight:2)
    guard let shape = editor.gameSelection, let image = editor.page.game?.images[shape.id], let url = editor.assets.url(image) else {
        throw StudioError.invalid("游戏图形未保存")
    }
    try expect(shape.custom && editor.page.layers.count == layerCount && editor.gameTab == 0, "添加形状进入本页游戏图层")
    try editor.placeShape(.circle,fill:"#333333",outline:"#FFFFFF",weight:1)
    click(.init(x:1280,y:400),flags:.option)
    try expect(editor.gameObjectID == shape.id, "Option 穿透到下一层实际可见图形")
    editor.assignGameAsset(slot:"ingredient.1",kind:.image,source:url)
    try expect(editor.page.game?.images["ingredient.1"].flatMap(editor.assets.image) != nil && editor.page.game?.images["slice.1"] == nil, "替换整菜不改变切片")
    editor.undo()
    try expect(editor.page.game?.images["ingredient.1"] == nil && editor.page.game?.images[shape.id] == image, "只撤销当前槽位替换")
    editor.editDesign { $0.expandedStaff = true }
    try expect(editor.gameLayout.poses["board.1"] == nil && editor.gameLayout.poses[shape.id] != nil, "扩谱时排除装饰并保留自建对象")
    var cropped = editor.page
    let index = cropped.layers.firstIndex { $0.kind == .game }!
    cropped.layers[index].transform = .init(x:1020,y:351,width:1600,height:470,rotation:29)
    cropped.layers[index].crop = .init(left:0.1,top:0.1,right:0.05,bottom:0.05)
    let nested = GameViewMap(cropped,at:0,width:770)
    try expect(near(nested.local(nested.screen(path.0)),path.0) && !nested.visible.contains(.init(x:35,y:100)), "外层裁切与旋转的坐标可往返")
}
