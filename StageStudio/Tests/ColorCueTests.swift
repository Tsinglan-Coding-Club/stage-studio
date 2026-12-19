import AppKit

private func cuePixel(_ frame: RenderFrame) throws -> NSColor {
    let bitmap = StageRenderer.makeBitmap(size: CGSize(width: 320, height: 100))
    StageRenderer.render(frame, into: bitmap, stretch: false)
    guard let color = bitmap.colorAt(x: 160, y: 50)?.usingColorSpace(.sRGB) else {
        throw StudioError.invalid("无法读取色块中央像素。")
    }
    return color
}

@MainActor private func previewColorCue(_ editor: EditorStore) throws {
    let before = editor.state
    let idle = try cuePixel(editor.assets.editFrame(editor.page))
    let simulated = try cuePixel(editor.assets.editFrame(editor.page, event: "lit"))
    try expect(idle.greenComponent < 0.5 && simulated.greenComponent > 0.75 && simulated.redComponent < 0.35,
               "事件预览把灰色块点成编辑后的薄荷色")

    var now = 100.0
    let deck = SilentTransport(clock: { now })
    let player = try ShowPlayer(project: editor.project, assets: editor.assets, start: editor.pageID,
                                mode: .page, silent: true, automated: false, factory: { deck }, clock: { now })
    defer { player.stop() }
    try expect(try cuePixel(player.frame()) == idle && player.flow.outcome == nil, "模拟事件不带进试玩")
    player.togglePause()
    now += 1
    player.press(player: 0, hostTime: now)
    player.togglePause()
    now += 0.1
    player.tick()
    try expect(player.flow.outcome == nil, "暂停中的输入不会在恢复后补发")
    player.press(player: 0, hostTime: now)
    now += 0.1
    player.tick()
    let outcome = player.flow.outcome
    try expect(outcome?.result == .success && player.lastSignal.contains("点亮"), "按一次点亮并完成")
    try expect(try cuePixel(player.frame()) == simulated, "运行和编辑器事件预览呈现相同的颜色")
    player.press(player: 0, hostTime: now)
    now += 0.1
    player.tick()
    try expect(player.flow.outcome == outcome && deck.loggedEffects.isEmpty, "停留策略下第二次按键不再结算或发声")
    let generation = player.generation
    player.retryRound()
    player.press(player: 0, hostTime: now - 0.05)
    now += 0.1
    player.tick()
    try expect(player.generation != generation && player.flow.outcome == nil, "重试拒绝上一轮迟到输入")
    try expect(try cuePixel(player.frame()) == idle && editor.state == before, "重试还原画面，试玩不写回草稿")
}

@MainActor func runColorCueTests() throws {
    let registry = GameRegistry.standard
    defer { GameRegistry.standard = registry }
    let module = try registry.require("demo.color-cue")
    guard let template = module.templates.first else { throw StudioError.invalid("点亮色块缺少模板。") }
    try expect(!module.availableToAuthors && !module.requiresMusic && template.musicFile == nil, "只供测试的无伴奏类型")
    let editor = try EditorStore.blank()
    editor.silent = true
    try editor.addGame(module, template)
    guard var original = editor.page.game else { throw StudioError.invalid("点亮色块未插入。") }
    let first = editor.pageID
    try expect(editor.page.musicLayer == nil && original.dataVersion == 1, "插入模板无需音乐与谱面")

    // 模拟类型私有资源和未来的额外字段，确认宿主无需认识其含义也能完整搬运。
    let source = StudioResources.artwork("finale")
    let asset = try editor.assets.store.ingest(source)
    original.assetDependencies = [asset.id]
    original.extraFields["privateData"] = .array([.null, .bool(true), .object(["texture": .string(asset.id.uuidString)])])
    original.policies[GameResult.success.rawValue] = Settlement(screen: .stage, timing: .manual, action: .hold)
    editor.updateGame(original, media: [asset])
    editor.duplicatePage()
    let second = editor.pageID
    try expect(second != first && editor.page.game == original, "新页编号独立且配置一致")
    _ = try editor.gameEditor()
    let context = GameEditorContext(music: nil, apply: { editor.updateGame($0) })
    ColorCueModule.Tone.mint.applying(to: original, context: context)
    guard let edited = editor.page.game else { throw StudioError.invalid("色块副本丢失。") }
    try expect(module.describe(edited) == "薄荷" && editor.project.pages.first { $0.id == first }?.game == original,
               "编辑面板提交颜色仅影响副本")
    editor.undo()
    try expect(editor.page.game == original, "更改颜色可撤销")
    editor.redo()
    try expect(editor.page.game == edited, "重做恢复颜色")
    try previewColorCue(editor)

    let run = try module.run(edited, context: editor.assets.gameContext(editor.page), local: false)
    run.runtime.press(player: 1, at: 0)
    run.runtime.press(player: 0, at: -1)
    try expect(run.runtime.presentation.result == nil && run.runtime.drainSignals().isEmpty, "忽略非参与者与过早输入")
    run.runtime.press(player: 0, at: 1)
    run.runtime.press(player: 0, at: 2)
    try expect(run.runtime.drainSignals() == [GameSignal(name: "lit", time: 1, player: 0)], "保留第一次按下的玩家和时间")
    run.runtime.press(player: 0, at: 3)
    try expect(run.runtime.drainSignals().isEmpty && run.runtime.presentation.result == .success, "事件只消费一次，结果可重复读取")

    let fm = FileManager.default
    let dir = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let show = dir.appendingPathComponent("测试.stageshow")
    let single = dir.appendingPathComponent("色块.stagegame")
    try editor.save(to: show)
    let saved = editor.project
    GameRegistry.standard = GameRegistry(modules: registry.modules.filter { $0.id != module.id })
    try editor.open(show)
    editor.selectPage(second)
    try expect(editor.gameModule == nil && editor.project == saved, "卸下类型后原始工程仍可打开")
    let report = PreflightReport.inspect(editor.project, assets: editor.assets, devices: DeviceSnapshot())
    try expect(Set(report.errors.compactMap(\.pageID)) == [first, second] && report.errors.allSatisfy { $0.message.contains(module.id) },
               "缺失类型准确定位两页和类型编号")
    try editor.exportGame(to: single)
    editor.duplicatePage()
    let third = editor.pageID
    editor.reorderPage(third, delta: -1)
    try expect(editor.project.pages.firstIndex { $0.id == third } == 2 && editor.page.game == edited, "缺失类型仍可复制与重排")
    editor.undo()
    editor.undo()
    try expect(editor.project == saved, "无类型时撤销重排与复制，工程内容不变")
    try editor.save(to: show)
    try editor.open(single)
    try expect(editor.page.game == edited && editor.project.assets == [asset], "无类型时独立导出仍携带专属设置与素材")
    try editor.save(to: single)

    GameRegistry.standard = registry
    try editor.open(show)
    editor.selectPage(second)
    try expect(editor.project == saved && editor.gameModule?.id == module.id, "重新注册后原工程无损恢复")
    guard let url = editor.assets.url(asset.id) else { throw StudioError.invalid("专属素材丢失。") }
    try expect(try Data(contentsOf: url) == Data(contentsOf: source), "私有素材逐字节一致")
    try expect(PreflightReport.inspect(editor.project, assets: editor.assets, devices: DeviceSnapshot()).errors.isEmpty,
               "重新注册后预检通过")
    try editor.importGame(from: single)
    try expect(editor.page.game == edited && editor.pageID != second, "缺失时存回的独立游戏可重新插入")
    try previewColorCue(editor)
}
