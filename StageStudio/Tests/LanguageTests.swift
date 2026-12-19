import AppKit

@MainActor func runStudioLanguageTests() throws {
    let original = StudioLanguage.current
    defer { StudioLanguage.current = original }
    StudioLanguage.current = .chinese
    let suite = "org.muxu.tests.lang." + UUID().uuidString
    let settings = UserDefaults(suiteName: suite)!
    defer { settings.removePersistentDomain(forName: suite) }
    func requested(_ args: [String] = []) -> StudioLanguage {
        StudioLanguage.preferred(defaults: settings, arguments: args)
    }
    try expect(requested() == .chinese && requested(["--lang"]) == .chinese, "首次运行与缺失参数安全回退")
    settings.set("missing", forKey: StudioLanguage.preferenceKey)
    try expect(requested() == .chinese, "无法识别的偏好回到中文")
    settings.set("en", forKey: StudioLanguage.preferenceKey)
    try expect(requested() == .english && requested(["--lang","ZH-hans"]) == .chinese && requested() == .english,
               "命令行临时覆盖不修改偏好")
    try expect(requested(["--lang","?"]) == .english, "无效启动选项不清空偏好")
    let editor = try EditorStore.example()
    editor.selectPage(editor.project.pages[1].id)
    editor.selectLayer(editor.page.layers[2].id)
    let state = editor.state
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let show = root.appendingPathComponent("原稿.stageshow"), second = root.appendingPathComponent("重存.stageshow")
    try editor.save(to: show)
    var updates = 0
    editor.studioUI.languageChanged = { updates += 1 }
    try expect(editor.setInterfaceLanguage(.english, defaults: settings) && requested() == .english,
               "切换英文并写入隔离偏好")
    try expect(updates == 1 && editor.state == state && !editor.dirty && editor.undoTitle == nil &&
               editor.layer?.text == "琴声从哪里来？", "切换不改现有内容、选区、撤销栈或保存状态")
    try expect(editor.setInterfaceLanguage(.english, defaults: settings) && updates == 1, "重复选择同一语言不重建菜单")
    try editor.save(to: second)
    let firstBytes = try Data(contentsOf: show.appendingPathComponent("manifest.json"))
    try expect(try firstBytes == Data(contentsOf: second.appendingPathComponent("manifest.json")),
               "中文保存后换英文另存的文稿清单逐字节相同")
    try expect(try PackageStore().open(second) == state.project, "中文工程在英文模式重开完全一致")
    let historyBefore = editor.state
    editor.updatePage(L("测试修订","Test Revision")) { $0.notes = "写给排练员的提示 · Do not translate" }
    let changed = editor.state
    try expect(editor.undoTitle == "Test Revision" && editor.dirty, "英文操作标题")
    try expect(editor.setInterfaceLanguage(.chinese, defaults: settings) && requested() == .chinese &&
               editor.state == changed && editor.undoTitle == "测试修订", "保持未存编辑并翻译撤销标题")
    editor.undo()
    try expect(editor.state == historyBefore && !editor.dirty && editor.redoTitle == "测试修订", "原有撤销仍有效")
    editor.activeSheet = .transitionGallery
    try expect(!editor.setInterfaceLanguage(.english, defaults: settings) && !StudioLanguage.isEnglish &&
               requested() == .chinese, "编辑面板打开时不能跨语言替换控件")
    editor.activeSheet = .preferences
    try expect(editor.setInterfaceLanguage(.english, defaults: settings) && editor.redoTitle == "Test Revision",
               "设备面板可切语言，重做标题同步更新")
    editor.activeSheet = nil
    editor.redo(); try expect(editor.state == changed, "切换后可重做")
    editor.undo()
    var pose = editor.layer!.transform; pose.x += 48
    editor.changePose(editor.layer!.id, pose: pose, final: false)
    try expect(!editor.canSwitchLanguage && !editor.canOpenEditorTool, "连续拖动中不能重建操作界面")
    editor.cancelCanvasGesture(editor.activeGestureID!)
    try expect(editor.state == historyBefore && !editor.dirty, "按手势编号撤回拖动后回到保存点")
    let input = NSTextView(frame: .init(x: 0, y: 0, width: 200, height: 24))
    input.setMarkedText("pin", selectedRange: .init(location: 3, length: 0),
                        replacementRange: .init(location: NSNotFound, length: 0))
    try expect(editor.hasComposition(in: input) && !editor.hasComposition(in: nil), "检查器和系统文本框的输入法候选也受保护")
    input.unmarkText()
    try expect(!editor.hasComposition(in: input), "组合文字结束后恢复")
    let fresh = try EditorStore.blank()
    try expect(fresh.project.title == "Untitled Show" && fresh.page.name == "Blank Slide" &&
               fresh.actScene?.0.name == "Act 1" && fresh.actScene?.1.name == "Scene 1", "英文模式新建文稿完整")
    fresh.insertText(); fresh.finishDirectEditing()
    try expect(fresh.layer?.text == "Text", "新文字占位内容使用英文")
    fresh.duplicateSelection()
    try expect(fresh.layer?.name == "Text Copy" && fresh.layer?.text == "Text", "图层副本保留内容")
    fresh.duplicatePage()
    try expect(fresh.page.name == "Blank Slide Copy", "页面副本随创建时语言命名")
    for shape in StudioShape.allCases {
        try expect(StudioShape.matchesFile(shape.rawValue + ".svg", term: shape.englishName.lowercased()) &&
                   StudioShape.matchesFile(shape.englishName + ".svg", term: shape.rawValue), "图形名称可双向搜索 \(shape)")
    }
    try expect(!StudioShape.matchesFile("My Star.svg", term: "星形"), "不猜测或改写自定义名称")
    let gameID = editor.project.pages[3].id
    editor.selectPage(gameID)
    let source = editor.state
    let module = ClapGameModule()
    try expect(editor.page.game.map(module.cueLanguage) == .chinese, "旧游戏不因英文工作区而改变观众语言")
    editor.setAudienceLanguage(.english, on: UUID())
    try expect(editor.state == source, "过期页面回调不切换当前游戏")
    editor.setAudienceLanguage(.english, on: gameID)
    var expected = source.project
    let location = expected.locate(gameID)!
    guard case var .object(map) = expected[location].game!.settings else { throw StudioError.invalid("拍掌设置缺失") }
    map["cueLanguage"] = .string("en")
    expected[location].game?.settings = .object(map)
    try expect(editor.project == expected && editor.dirty, "独立变更观众提示只修改一个文稿字段")
    try expect(editor.setInterfaceLanguage(.chinese, defaults: settings) &&
               editor.page.game.map(module.cueLanguage) == .english, "中文控制台可配英文观众提示")
    try expect(try editor.page.game?.settings.read(RhythmConfig.self).cues == .english, "运行时读回英文提示")
    let game = root.appendingPathComponent("节目.stagegame")
    try editor.exportGame(to: game)
    try expect(try PackageStore().open(game).pages.first?.game.map(module.cueLanguage) == .english,
               "单独导出的游戏保留观众语言")
    editor.undo()
    try expect(editor.state == source && !editor.dirty, "一次撤销恢复旧版游戏")
    editor.redo(); editor.setAudienceLanguage(.chinese, on: gameID)
    try expect(editor.state == source, "改回默认提示移除字段，不改写其他设置")
    editor.updatePage { page in
        for i in page.layers.indices where page.layers[i].kind == .game { page.layers[i].locked = true }
    }
    let locked = editor.state
    editor.setAudienceLanguage(.english, on: gameID)
    try expect(editor.state == locked, "锁定游戏不能通过语言控件改变文稿")
    let active = try ShowPlayer(project: state.project, assets: editor.assets, start: gameID, mode: .page,
                                silent: true, automated: false)
    editor.player = active
    try expect(!editor.setInterfaceLanguage(.english, defaults: settings) && !editor.canOpenEditorTool,
               "播放过程中禁止切语言或打开命令")
    active.stop(); editor.player = nil
}
