import AppKit

@MainActor func runMotionPointerTests() throws {
    let body = MotionBarPart.delay, grip = MotionBarPart.duration
    try expect(MotionBarPart.gripWidth(14) == 6, "最短动作条留 8 点给主体，中心仍可调延迟")
    try expect(MotionBarPart.gripWidth(80) == 10, "长动作条右端有 10 点可拖")
    for width: CGFloat in [0, 4, 8, 14, 21, 24, 200] {
        try expect(MotionBarPart.gripWidth(width) <= width / 2, "右端裁切时右柄不能占据主体中心")
    }
    try expect(body.pointer(locked:false, dragging:false) == .openHand && body.pointer(locked:false, dragging:true) == .closedHand,
               "拖动主体时由张手变为握手")
    try expect(grip.pointer(locked:false, dragging:false) == .resizeHorizontal, "右柄指示横向调整时长")
    try expect([body, grip].allSatisfy { $0.pointer(locked:true, dragging:false) == .forbidden }, "锁定目标不显示可拖动光标")

    let model = try EditorStore.blank()
    model.silent = true
    let target = GameObject(id:"box", name:"色块", pose:StageTransform())
    let first = GameAction(event:"lit", target:target.id, motion:.pulse, enabled:false, delay:0.25, duration:0.01)
    let second = GameAction(event:"lit", target:target.id, motion:.rotate)
    var game = try ColorCueModule().makeDocument(template:"block")
    game.visuals = GameVisuals(objects:[target], actions:[first, second])
    model.updatePage { $0.game = game }
    model.enterGame()
    let before = model.state, history = model.undoTitle
    try expect(body.hint(first, lead:0.5, locked:false).contains("已停用") &&
               grip.hint(first, lead:0.5, locked:true).contains("解锁"), "区分可预调的停用动作和不可编辑的锁定目标")
    guard var move = MotionBarDrag(model:model,action:first,part:body,width:100,span:1) else {
        throw StudioError.invalid("停用的动作仍应允许预先调时")
    }
    try expect(model.state == before && model.undoTitle == history && model.simulatedEvent == nil && model.effectMonitor == nil,
               "读取提示和确定操作不会改动页面、启动预览或播放事件音")
    move.update(model,translation:15)
    move.update(model,translation:25)
    move.finish(model)
    try expect(model.selectedAction?.delay == 0.5 && model.selectedAction?.duration == first.duration &&
               model.selectedAction?.enabled == false, "按拖动起点换算延迟，不累加位移或启用动作")
    try expect(model.design.actions.last == second, "同一图层其余动作保持原样")
    model.undo()
    try expect(model.page.game == game, "多次移动只占一步撤销")

    guard var resize = MotionBarDrag(model:model,action:first,part:grip,width:100,span:1) else {
        throw StudioError.invalid("右柄不可拖动")
    }
    resize.update(model,translation:49)
    try expect(model.selectedAction?.duration == 0.5 && model.selectedAction?.delay == first.delay, "拖右柄只调整时长")
    model.gameActionID = second.id
    let changed = model.page.game
    resize.update(model,translation:85)
    resize.finish(model)
    try expect(model.page.game == changed, "中途切换动作后忽略旧手势")
    model.gameActionID = first.id
    model.modifyObject(target.id) { $0.locked = true }
    let locked = model.page.game
    resize.update(model,translation:80)
    resize.finish(model)
    try expect(model.page.game == locked, "锁定后未释放的旧手势不能覆盖当前编辑")
    if let action = model.selectedAction {
        try expect(MotionBarDrag(model:model,action:action,part:body,width:100,span:1) == nil, "锁定图层无法发起新拖动")
    } else { throw StudioError.invalid("锁定不能取消已选动作") }
}
