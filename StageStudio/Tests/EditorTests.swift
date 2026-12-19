import AppKit

func runEditorTests() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let check = try EditorStore.blank()
    check.renameProject("保留")
    let existing = StageLayer(kind: .text, name: "文字", text: "输入文字")
    check.addLayer(existing)
    check.editText(existing.id); check.cancelNewText(existing.id)
    try expect(check.page.layers.contains(where: { $0.id == existing.id }), "取消现存默认文字不撤销历史")
    check.insertText(); let newText = check.layerID!
    check.cancelNewText(newText)
    try expect(!check.page.layers.contains(where: { $0.id == newText }) && check.page.layers.contains(where: { $0.id == existing.id }), "取消新增文字仅撤销插入")
    let lower = StageLayer(kind: .text, name: "下")
    let upper = StageLayer(kind: .text, name: "上")
    let pair = [lower, upper]
    let below = LayerInsertion(target: lower.id, above: false)
    let above = LayerInsertion(target: upper.id, above: true)
    try expect(below.index(moving: upper.id, in: pair) == 0, "上层可拖到最后一行的下方")
    try expect(above.index(moving: lower.id, in: pair) == 1, "下层可拖到开头一行的上方")
    try expect(below.index(moving: lower.id, in: pair) == nil, "不提示插入到自身")
    try expect(LayerInsertion(target: lower.id, above: true).index(moving: upper.id, in: pair) == nil,
               "原位落点不显示插入线")
    var lockedUpper = upper; lockedUpper.locked = true
    try expect(below.index(moving: upper.id, in: [lower,lockedUpper]) == nil, "锁定来源不能改变层序")
    check.addLayer(lower); check.addLayer(upper)
    check.orderLayer(lower.id, above: upper.id)
    try expect(check.page.layers.last?.id == lower.id, "由下拖到上方")
    check.orderLayer(upper.id, above: lower.id)
    try expect(check.page.layers.last?.id == upper.id, "由下向上拖排可逆")
    let target = check.pageID, document = check.documentID
    check.appendPage(StagePage())
    let current = check.pageID
    check.dropFile(StudioResources.artwork("finale"), targetPage: target, document: document, position: CGPoint(x: 300, y: 200))
    let inserted = check.project.pages.first(where: { $0.id == target })!.layers.last!
    try expect(check.pageID == current && inserted.transform.x == 300 && inserted.transform.y == 200, "拖入保留原页面和落点")
    try check.newDocument()
    let count = check.page.layers.count
    check.dropFile(StudioResources.artwork("finale"), targetPage: target, document: document, position: .zero)
    try expect(check.page.layers.count == count, "旧文档拖入回调失效")
    let editor = try EditorStore.example()
    try expect(editor.project.acts.count == 2 && editor.project.pages.count == 5, "两幕示例")
    try expect(PlaybackPlan.concerns(in: editor.project, assets: editor.assets).isEmpty, "示例预检")
    let baseline = editor.state
    let game = editor.project.pages[3]
    let stage = root.appendingPathComponent("演出.stageshow")
    let single = root.appendingPathComponent("游戏.stagegame")
    editor.selectPage(game.id)
    try editor.exportGame(to: single)
    editor.duplicatePage()
    try expect(editor.project.pages.count == 6 && editor.pageID != game.id && editor.page.game == game.game, "复制游戏保留内容与独立页编号")
    try expect(editor.page.layers.first?.id != game.layers.first?.id, "副本使用独立图层编号")
    guard var edited = editor.page.game else { throw StudioError.invalid("游戏副本丢失") }
    edited.flight.duration = 0.95; editor.updateGame(edited)
    try expect(editor.project.pages[3].game != editor.page.game, "修改副本不串改原游戏")
    editor.undo(); editor.undo()
    try expect(editor.project == baseline.project && !editor.dirty, "撤销恢复打开工程")
    editor.redo(); editor.undo()
    let prior = editor.pageID
    try editor.importGame(from: single)
    try expect(editor.pageID != prior && editor.page.game == game.game, "独立游戏按副本插入")
    let selectedGame = editor.pageID
    let incoming = editor.page
    editor.movePage(selectedGame, to: editor.project.acts[0].scenes[0].id, before: baseline.pageID)
    try expect(editor.project.pages.first == incoming && editor.pageID == selectedGame, "跨幕拖排保留稳定编号和选择")
    editor.reorderPage(selectedGame, delta: 1)
    try expect(editor.pageIndex == 1, "按顺序移动")
    editor.addLayer(StageLayer(kind: .text, name: "提示", text: "一起合奏"))
    let layer = editor.layer!
    var moved = layer.transform
    for x in 0...20 { moved.x = Double(x) * 12 + 500; editor.changePose(layer.id, pose: moved, final: false) }
    editor.changePose(layer.id, pose: moved, final: true)
    editor.undo(); try expect(editor.layer?.transform == layer.transform, "拖动一次撤销而非逐帧")
    editor.redo(); try expect(editor.layer?.transform == moved, "拖动可重做")
    editor.toggleKeyframe(layer.id); editor.playhead = 2
    var end = moved; end.x += 120; end.rotation = 45
    editor.changePose(layer.id, pose: end)
    try expect(editor.layer?.keyframes.count == 2, "已启用关键帧自动记录姿态")
    try expect(editor.layer?.pose(at: 1).x == moved.x + 60, "时间轴插值")
    var lock = editor.layer!; lock.locked = true; editor.updateLayer(lock)
    editor.removeLayer(layer.id); editor.changePose(layer.id, pose: layer.transform)
    try expect(editor.layer == lock, "锁定图层不可移除或拖动")
    let image = StudioResources.artwork("finale")
    editor.assignGameAsset(slot: "pot", kind: .image, source: image)
    try expect(editor.page.game?.images["pot"] != nil, "替换游戏素材")
    guard let music = editor.page.musicLayer else { throw StudioError.invalid("主伴奏不存在") }
    let oldSettings = editor.page.game!.settings
    try editor.replaceFile(layer: music.id, with: StudioResources.music, rebuild: false)
    try expect(editor.page.game!.settings == oldSettings, "换曲保留谱面")
    try editor.replaceFile(layer: music.id, with: StudioResources.music, rebuild: true)
    try expect(editor.page.game!.settings != oldSettings, "换曲重建谱面")
    let saved = editor.project.pruned()
    try editor.save(to: stage)
    try expect(!editor.dirty && editor.project == saved, "保存移除无引用的依赖")
    try editor.open(single)
    try expect(editor.project.kind == .game && editor.page.game == game.game && !editor.canStructure, "独立编辑游戏")
    let layerCount = editor.page.layers.count
    editor.addLayer(StageLayer(kind: .text, name: "游戏标题", text: "一起拍"))
    try editor.save(to: single); try editor.open(single)
    try expect(editor.page.layers.count == layerCount + 1, "独立游戏修改后可保存重开")
    try editor.open(stage)
    try expect(editor.project == saved, "两幕含改谱改图工程保存重开等价")
    editor.selectPage(selectedGame); let choice = editor.state
    editor.silent = true; editor.startPlayback(.page)
    try expect(editor.player != nil, "游戏整页试玩")
    editor.endPlayback(); try expect(editor.state == choice, "退出试玩返回原选区")
    editor.startPlayback(.local)
    try expect((editor.player?.time ?? 0) > 0, "局部试玩直接进入预备")
    editor.endPlayback()
    let order = editor.project.pages.map(\.id)
    editor.addScene(newAct: true); editor.addScene(newAct: false)
    try expect(editor.project.acts.count == 3 && editor.project.pages.count == order.count + 2, "新增幕场")
    editor.undo(); editor.undo()
    try expect(editor.project.pages.map(\.id) == order, "撤销新增幕场")
    let unsupported = GameDocument(typeID: "future.module", templateID: "abstract", settings: .object(["extra": .array([.number(1234), .null, .bool(true)])]))
    editor.updatePage { $0.game = unsupported }
    try editor.save(to: stage)
    try editor.open(stage)
    try expect(editor.project.pages[1].game == unsupported, "未识别类型可重开，保留原始游戏字段")
    try expect(!PlaybackPlan.concerns(in: editor.project, assets: editor.assets).isEmpty, "演出前对未知类型给出警告")
}
