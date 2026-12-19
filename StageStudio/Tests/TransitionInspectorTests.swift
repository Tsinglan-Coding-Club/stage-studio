import AppKit
import SwiftUI

@MainActor func runTransitionInspectorTests() throws {
    var clock = TransitionPreviewClock()
    clock.play(at: 10, duration: 2)
    clock.tick(at: 10.5, duration: 2)
    try expect(clock.progress == 0.25, "预览按单调时间推进")
    clock.seek(0.6)
    clock.tick(at: 12, duration: 2)
    try expect(clock.start == nil && clock.progress == 0.6, "拖动直接停止，迟到的时钟不覆盖手动进度")
    clock.play(at: 20, duration: 2)
    clock.tick(at: 20.4, duration: 2)
    try expect(abs(clock.progress - 0.8) < 0.001, "从拖动位置继续")
    clock.tick(at: 25, duration: 2)
    try expect(clock.start == nil && clock.progress == 1, "在终点自动停止")
    clock.play(at: 30, duration: 0.01)
    clock.tick(at: 30.02, duration: 0.01)
    try expect(clock.start == nil && clock.progress == 1, "短于一帧的效果仍然正确到达本页")
    clock.seek(0)
    clock.play(at: 30, duration: 0)
    try expect(clock.start == nil && clock.progress == 1, "零时长不启动预览时钟")

    let model = try EditorStore.blank()
    model.updatePage { $0.background = "#FF0000"; $0.transition = .push }
    let source = TransitionEdit(model)
    let original = model.state
    let before = TransitionPreviewFrames(model: model)
    func pixel(_ frames: TransitionPreviewFrames, _ p: Double) throws -> NSColor {
        let frame = frames.frame(SlideTransitionStyle(model.page), progress: p)
        let image = StageRenderer.image(frame, width: 160)
        guard let bitmap = image.representations.first as? NSBitmapImageRep,
              let color = bitmap.colorAt(x: 80, y: 25)?.usingColorSpace(.deviceRGB) else {
            throw StudioError.invalid("转场预览无法取样。")
        }
        return color
    }
    try expect(try pixel(before, 0).redComponent < 0.01, "首张无上页时提供黑场模拟")
    try expect(try pixel(before, 1).redComponent > 0.98, "首张预览恢复本页静态画面")
    source.direction.wrappedValue = .left
    source.easing.wrappedValue = .linear
    try expect(model.state == original && model.page.transitionDirection == nil && model.page.transitionEasing == nil,
               "预览和重复选择旧工程默认选项不新增字段")
    model.appendPage(StagePage(background: "#00FF00", transition: .dissolve))
    let edit = TransitionEdit(model)
    let baseline = model.state
    source.duration.wrappedValue = 42
    source.select(.cut)
    try expect(model.state == baseline, "上一页关闭后的控件不能修改本页")
    let frames = TransitionPreviewFrames(model: model)
    let mix = try pixel(frames, 0.5)
    try expect(abs(mix.redComponent - 0.5) < 0.04 && abs(mix.greenComponent - 0.5) < 0.04,
               "静音预览合成前页和本页的真实背景")
    try expect(model.state == baseline && model.player == nil && model.playhead == 0, "预览不进入演出或改变文稿")
    edit.select(.wipe)
    edit.direction.wrappedValue = .down
    edit.easing.wrappedValue = .easeOut
    edit.duration.wrappedValue = 2.75
    let saved = model.page
    edit.select(.cut)
    try expect(model.page.transitionDuration == 2.75 && model.page.transitionDirection == .down &&
               model.page.transitionEasing == .easeOut, "切为直接切换时保留原参数")
    model.undo()
    try expect(model.page == saved, "一次撤销恢复动效和全部设置")
    edit.duration.wrappedValue = 0
    try expect(try pixel(frames, 1).greenComponent > 0.98, "零时长预览可显示本页")
    try expect(try pixel(frames, 0).redComponent > 0.98, "零时长也可手动检查前页")
    try expect(Set(TransitionKind.allCases.filter(\.supportsDirection)) == [.push, .wipe, .cover, .reveal, .blinds],
               "方向选择器仅用于有方向的动效")
    let samples = TransitionSwatches.images
    try expect(samples.count == 13 && samples.count == TransitionKind.allCases.count, "13 种转场都有示意图")
    try expect(Set(samples.values.compactMap(\.tiffRepresentation)).count == samples.count, "不同动效示意图可区分")
    try expect(samples.values.allSatisfy { $0.size == CGSize(width: 224, height: 70) }, "所有缩略图维持舞台画幅")

    let module = try GameRegistry.standard.require(ClapGameModule.typeID)
    guard let template = module.templates.first(where: { $0.id == "plain" }) else {
        throw StudioError.invalid("找不到游戏模板。")
    }
    let game = try module.makeDocument(template: template.id)
    model.appendPage(StagePage(layers: [StageLayer(kind: .game, name: template.name, transform: .full)],
                               game: game, transition: .push))
    let gameBaseline = model.state
    let history = model.undoTitle
    var hover = TransitionHover()
    hover.track(.cover, inside: true, selected: .push, reduceMotion: false)
    try expect(hover.active == nil && hover.candidate == .cover, "短暂经过不抢占预览")
    hover.track(.wipe, inside: true, selected: .push, reduceMotion: false)
    hover.track(.cover, inside: false, selected: .push, reduceMotion: false)
    hover.activate(.cover, selected: .push)
    try expect(hover.active == nil && hover.candidate == .wipe, "迟到的离开和悬停回调无效")
    hover.activate(.wipe, selected: .push)
    try expect(hover.style(on: model.page)?.kind == .wipe && hover.style(on: model.page)?.seconds == model.page.transitionDuration,
               "试看采用原页时长，候选类型仅供临时合成")
    hover.track(.wipe, inside: false, selected: .push, reduceMotion: false)
    try expect(hover.style(on: model.page) == nil && model.state == gameBaseline && model.undoTitle == history,
               "指针移开不留下文稿或撤销记录")
    hover.track(.zoom, inside: true, selected: .push, reduceMotion: true)
    hover.activate(.zoom, selected: .push)
    try expect(hover.candidate == nil && hover.active == nil, "减少动态效果关闭悬停自动试看")
    let gameFrames = TransitionPreviewFrames(model: model)
    let gameFrame = gameFrames.frame(SlideTransitionStyle(model.page), progress: 0.5)
    try expect(gameFrame.page.game == nil && gameFrame.drawGame == nil && gameFrame.previous != nil,
               "游戏页转场只合成静态图，无逐帧游戏回调")
    let gameImage = StageRenderer.image(gameFrame, width: 320)
    try expect(gameImage.size == CGSize(width: 320, height: 100) && model.state == gameBaseline && model.player == nil,
               "游戏页预览保留画幅和编辑状态")

    let show = try EditorStore.blank()
    var title = StageLayer(kind: .text, name: "幕次", transform: StageTransform(x: 400, width: 600), text: "Encore")
    title.magicKey = "Banner"
    show.updatePage { $0.layers = [title] }
    let sourceID = show.pageID
    show.duplicatePage()
    show.updatePage {
        $0.layers[0].name = "尾声"
        $0.layers[0].transform.x = 2160
        $0.transitionDuration = 2
    }
    let unchanged = show.state
    let match = TransitionMatchReport(show)
    try expect(match.rows.count == 1 && match.rows[0].reason == "Banner" && match.warnings.isEmpty,
               "转场库列出实际配对对象和配对名")
    let preview = TransitionPreviewFrames(model: show)
    var style = show.page
    style.transition = .magicMove
    let audition = preview.frame(SlideTransitionStyle(style), progress: 0.5)
    try expect(audition.magicMove?.previous.page.id == sourceID && audition.page.id == show.pageID
               && audition.magicMove?.pairs.count == 1 && !audition.editing && show.state == unchanged,
               "悬停神奇移动保留真实相邻页的独立图层，不写回文稿")
    let select = TransitionEdit(show)
    select.select(.magicMove)
    try expect(show.page.transition == .magicMove, "单击应用神奇移动")
    show.undo()
    try expect(show.state == unchanged, "应用神奇移动可单步撤销")
    show.redo()
    try expect(show.page.transition == .magicMove, "神奇移动支持重做")
    var now = 10.0
    let player = try ShowPlayer(project: show.project, assets: show.assets, start: sourceID, mode: .show,
                                silent: true, automated: false,
                                factory: { SilentTransport(clock: { now }) }, clock: { now })
    defer { player.stop() }
    now += 1
    player.next()
    now += 1
    player.tick()
    let live = player.frame(curtain: false)
    try expect(live.magicMove?.previous.page.id == sourceID && live.magicMove?.pairs.count == 1
               && live.transitionProgress == 0.5, "切页前保存旧场景，实际放映按演出时钟推进神奇移动")
    let a = StageRenderer.image(audition, width: 640)
    let b = StageRenderer.image(live, width: 640)
    try expect(a.tiffRepresentation == b.tiffRepresentation, "同一静态文稿的神奇移动预览与演出中间帧一致")
    now += 2
    player.tick()
    try expect(player.frame().magicMove == nil && player.frame().previous == nil, "转场结束同时释放旧场景和旧帧")
    show.updatePage { $0.layers[0].magicKey = "Other" }
    try expect(TransitionMatchReport(show).rows.isEmpty && !TransitionMatchReport(show).warnings.isEmpty,
               "检查器明确报告只在一页填写的配对名")
}
