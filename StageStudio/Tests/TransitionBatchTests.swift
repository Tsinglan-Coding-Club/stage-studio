import AppKit

@MainActor func runTransitionBatchTests() throws {
    let old = StudioLanguage.current
    defer { StudioLanguage.current = old }
    let sample = try EditorStore.example()
    let source = StagePage(name: "Source", transition: .wipe, transitionDuration: 1.2,
                           transitionDirection: .down, transitionEasing: .easeOut)
    let other = StagePage(name: "Other", transition: .cut, transitionDuration: 3.1, advance: .time, advanceAt: 6.5)
    let existing = StagePage(name: "Existing", transition: .iris, transitionDuration: 2, transitionDirection: .right)
    let game = sample.project.pages[3]
    let same = StagePage(name: "Same", transition: .wipe, transitionDuration: 1.2,
                         transitionDirection: .down, transitionEasing: .easeOut)
    var show = sample.project
    show.acts = [ShowAct(scenes: [StageScene(pages: [source,other]), StageScene(pages:[existing])]),
                 ShowAct(scenes: [StageScene(pages: [game, same])])]
    let editor = try EditorStore(project: show, assets: sample.assets)
    let original = editor.state
    editor.requestTransitionBatch(targets: [UUID()])
    try expect(editor.activeSheet == nil, "已失效的自选目标不扩展成全剧")
    editor.requestTransitionBatch(targets: [source.id,game.id])
    let plan = TransitionBatchPlan(model: editor)
    try expect(plan.startingScope == .selection && plan.targets(.selection) == [game.id], "自选过滤来源页")
    try expect(plan.targets(.scene) == [other.id], "本场景范围准确")
    try expect(plan.targets(.act) == [other.id,existing.id], "本幕范围准确")
    let all = plan.targets(.show)
    try expect(all == [other.id, existing.id,game.id,same.id], "跨幕范围准确")
    try expect(plan.changes(in: all, preserving: true) == [other.id], "保护既有转场，跳过效果一致的页")
    try expect(plan.changes(in: all, preserving: false) == [other.id,existing.id,game.id], "替换现有转场也排除无差异页")
    try expect(plan.apply(to: editor, ids: all, preserving: false) == 3, "一次只套用三处变化")
    var expected = show
    for id in [other.id,existing.id,game.id] {
        let location = expected.locate(id)!
        expected[location].transition = .wipe
        expected[location].transitionDuration = 1.2
        expected[location].transitionDirection = .down
        expected[location].transitionEasing = .easeOut
    }
    try expect(editor.project == expected && editor.pageID == source.id, "不改变游戏谱、资产、备注、播放规则及翻页时间")
    try expect(plan.apply(to: editor, ids: all, preserving: false) == 0, "旧确认框不能写第二次")
    editor.activeSheet = nil; editor.finishStudioSheet()
    editor.undo()
    try expect(editor.state == original && !editor.dirty && editor.undoTitle == nil, "整批设置仅一步撤销")
    editor.redo(); try expect(editor.project == expected, "一次重做恢复完整转场参数")
    editor.undo()
    editor.requestTransitionBatch()
    let next = TransitionBatchPlan(model: editor)
    editor.selectPage(other.id)
    try expect(next.apply(to: editor, ids: all, preserving: false) == 0 && editor.project == show, "来源页切换后旧确认失效")
    editor.activeSheet = nil; editor.finishStudioSheet()
    editor.selectPage(source.id)
    editor.requestTransitionBatch()
    let stale = TransitionBatchPlan(model: editor)
    editor.editDocument("修订") { $0.acts[1].scenes[0].pages[0].transition = .blinds }
    try expect(stale.apply(to: editor, ids: all, preserving: false) == 0, "确认时目标页转场已变化则放弃")
    editor.activeSheet = nil; editor.finishStudioSheet(); editor.undo()
    var destination = existing
    SlideTransitionStyle(StagePage(transition: .cut)).apply(to: &destination)
    try expect(destination.transition == .cut && destination.transitionDuration == 2 &&
               destination.transitionDirection == .right, "套用直接切换保留休眠时长和方向")
    SlideTransitionStyle(StagePage(transition: .zoom, transitionDuration: 2.1)).apply(to: &destination)
    try expect(destination.transition == .zoom && destination.transitionDuration == 2.1 &&
               destination.transitionDirection == .right, "无方向效果保留目标页原方向")
    let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("新转场.stageshow")
    var twelve = StageProject()
    twelve.acts = [ShowAct(scenes:[StageScene(pages:TransitionKind.allCases.enumerated().map { i, kind in
        StagePage(name: "Slide \(i)", transition: kind, transitionDuration: Double(i+1)/10,
                  transitionDirection: TransitionDirection.allCases[i % 4],
                  transitionEasing: TransitionEasing.allCases[i % 4])
    })])]
    try editor.assets.store.save(twelve, to:file)
    try expect(try PackageStore().open(file) == twelve, "全部转场及曲线方向可在真实文稿中保存重开")

    let browser = try EditorStore(project: show, assets: sample.assets)
    browser.showPageBrowser = true
    browser.silent = true
    let app = StudioApplication(browser)
    func menu(_ command: String, flags: NSEvent.ModifierFlags = [.command]) throws -> NSMenuItem {
        let bar = app.makeMenuBar()
        let matches = bar.items.flatMap { $0.submenu?.items ?? [] }.filter {
            $0.keyEquivalent == command && $0.keyEquivalentModifierMask == flags
        }
        guard matches.count == 1, let item = matches.first else { throw StudioError.invalid("快捷键没有唯一对应的菜单操作。") }
        return item
    }
    for language in StudioLanguage.allCases {
        StudioLanguage.current = language
        browser.browserSelection = [game.id, other.id]
        try expect(browser.currentCommandPage == nil && browser.canBatchTransitions, "浏览器多选只能套用批量转场")
        for (key, flags) in [("\r",NSEvent.ModifierFlags.command),("r",[.command,.option]),("\r",[.command,.option]),("t",[.command,.option])] {
            let item = try menu(key,flags:flags)
            try expect(!app.validateMenuItem(item), "多选时禁用单页快捷操作 \(item.title)")
        }
        let playAll = try menu("\r",flags:[.command,.shift])
        try expect(app.validateMenuItem(playAll), "从头演出不依赖选区")
        let index = StudioCommandIndex(browser)
        try expect(index.matches("⌘↩").first?.unavailable != nil, "多选时命令搜索不会误播旧页")
        browser.startPlayback(.page); browser.startRehearsal()
        try expect(browser.player == nil, "即使绕过菜单也无法从歧义选区启动")
        index.perform(index.matches("批量转场")[0], in: browser)
        let request = TransitionBatchPlan(model: browser)
        try expect(browser.activeSheet == .transitionBatch && request.sourceID == source.id &&
                   request.initialIDs == [game.id,other.id], "菜单和搜索沿用所选目标与原编辑页作为来源")
        browser.activeSheet = nil; browser.finishStudioSheet()
        browser.browserSelection = [other.id]
        let oldIndex = StudioCommandIndex(browser)
        browser.browserSelection = [game.id]
        oldIndex.perform(oldIndex.matches("⌘↩")[0], in: browser)
        try expect(browser.player == nil, "命令搜索退场时选区变化不会误触发")
        let current = StudioCommandIndex(browser)
        let previewItem = try menu("\r")
        try expect(current.matches("⌘↩").first?.detail == game.name && app.validateMenuItem(previewItem),
                   "单选预览明确目标，且菜单可用")
        current.perform(current.matches("⌘↩")[0], in: browser)
        try expect(browser.player?.page.id == game.id && browser.pageID == game.id && browser.player?.mode == .page,
                   "浏览器单选游戏页，从命令搜索真正试玩该页")
        browser.endPlayback()
        browser.browserSelection = [other.id]
        browser.startRehearsal()
        try expect(browser.player?.page.id == other.id && browser.rehearsal, "排练从单选页开始")
        browser.endPlayback()
        browser.browserSelection = [existing.id]
        browser.requestTransitionGallery()
        try expect(browser.activeSheet == .transitionGallery && browser.pageID == existing.id, "单选打开本页转场，不修改旧页")
        browser.activeSheet = nil; browser.finishStudioSheet()
        browser.selectPage(source.id)
    }
    browser.showPageBrowser = false
    try expect(browser.browserSelection == nil && browser.project == show, "关闭浏览器清空临时选区，播放测试不改稿")
}
