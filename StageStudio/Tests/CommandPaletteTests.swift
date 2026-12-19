import AppKit
import SwiftUI

@MainActor func runCommandPaletteTests() throws {
    let original = StudioLanguage.current
    defer { StudioLanguage.current = original }
    let model = try EditorStore.blank()
    let first = model.pageID
    model.renameGroup(model.project.acts[0].id, name: "月下")
    model.renameGroup(model.project.acts[0].scenes[0].id, name: "深夜食堂")
    model.appendPage(StagePage(name: "Velvet Curtain"))
    let second = model.pageID
    let originalState = model.state

    for lang in StudioLanguage.allCases {
        StudioLanguage.current = lang
        let index = StudioCommandIndex(model)
        try expect(Set(index.commands.map(\.id)).count == index.commands.count, "命令和页面标识不重复")
        try expect(index.matches("转场").first?.id == "transitions" && index.matches("TRANSITION").first?.id == "transitions",
                   "始终允许交叉搜索中英文标题")
        try expect(index.matches("英文示例").first?.id == "sampleEnglish" && index.matches("主音归来").first?.id == "sample",
                   "命令面板可单独打开两套示例，独立于界面语言")
        try expect(index.matches("转场").first?.title == L("转场库…", "Transitions…"), "结果标题随当前语言呈现")
        try expect(index.matches("预检").first?.id == "preflight" && index.matches("batch 转场").first?.id == "batch",
                   "中文别名和中英文分词搜索")
        for (query, command) in [("⌘S", "save"), ("cmd+shift+s", "saveAs"), ("⇧⌘Ｓ", "saveAs"),
                                 ("option command t", "transitions"), ("cmd+enter", "preview"), ("⌘,", "devices")] {
            try expect(index.matches(query).map(\.id) == [command], "快捷键只返回精确匹配的命令 \(query)")
        }
        try expect(index.matches("⌥⌘↩").isEmpty && index.matches("⇧⌘↩").isEmpty && index.matches("删除").isEmpty,
                   "不暴露正式放映和删除操作")
        for query in ["02", "第 2 页", "#2", "slide 2", "VELVET", "深夜 curtain", "月下 Velvet"] {
            try expect(index.matches(query).first?.id == second.uuidString, "按页码、幕、场景、页面名定位 \(query)")
        }
        try expect(index.matches("   ").count == index.commands.count && index.matches("00003").isEmpty, "空白搜索与越界页码")
        try expect(index.matches("⌘V").first?.unavailable != nil && index.matches("图层动画").first?.unavailable != nil,
                   "没有可粘贴内容或未选择图层时说明原因")
        var search = StudioCommandSearch(model)
        search.filter("zzzzz-no-match")
        search.move(-1)
        try expect(search.current == nil, "空列表允许方向键操作")
        search.filter("转场")
        search.move(-1)
        try expect(search.current?.id == "batch", "向上回绕到最后一条匹配的可用项")
        search.move(1)
        try expect(search.current?.id == "transitions", "向下回到第一项")
        search.filter("⌘V")
        search.move(1)
        try expect(search.current?.unavailable != nil, "全禁用时方向键不切到其他命令")
        try expect(model.state == originalState && model.player == nil, "搜索、切换和预选均不改稿、不播放")
    }

    try verifyPaletteKeyboard(model, cancel: true)
    try verifyPaletteKeyboard(model, cancel: false)

    func run(_ query: String, in editor: EditorStore) throws {
        let index = StudioCommandIndex(editor)
        guard let command = index.matches(query).first else { throw StudioError.invalid("无法找到命令 \(query)") }
        index.perform(command, in: editor)
    }
    model.showPageBrowser = true
    try run("1", in: model)
    try expect(model.pageID == first && !model.showPageBrowser, "跳页退出浏览器")
    model.insertText()
    model.requestCommands()
    try expect(model.activeSheet == .commands && model.inlineText == nil, "打开面板先提交画布文字")
    let deferred = StudioCommandIndex(model)
    guard let destination = deferred.matches("2").first else { throw StudioError.invalid("没有第二页") }
    model.performAfterCommands { deferred.perform(destination, in: model) }
    try expect(model.pageID == first && model.activeSheet == nil, "关闭命令面板前不切页")
    model.finishStudioSheet()
    try expect(model.pageID == second, "关闭后切换页面")
    let previous = StudioCommandIndex(model)
    guard let duplicate = previous.matches("⌘D").first else { throw StudioError.invalid("缺少制作副本") }
    model.selectPage(first)
    previous.perform(duplicate, in: model)
    try expect(model.project.pages.count == 2, "失效的命令不会作用于新页面")
    model.selectLayer(model.page.layers.first?.id)
    try run("⌘D", in: model)
    try expect(model.page.layers.count == 2 && model.project.pages.count == 2, "制作副本尊重图层选择")
    try run("edit text", in: model)
    try expect(model.inlineText?.id == model.layerID && model.inlineText != nil, "编辑文字作用于当前选择")
    model.finishDirectEditing()
    model.updatePage { $0.layers[1].locked = true }
    try expect(StudioCommandIndex(model).matches("编辑所选文字").first?.unavailable != nil, "锁定的文字不允许原位编辑")
    try run("⌥⌘T", in: model)
    try expect(model.activeSheet == .transitionGallery, "快捷键结果打开转场库")
    model.activeSheet = nil
    try run("批量转场", in: model)
    try expect(model.activeSheet == .transitionBatch, "批量转场打开确认面板")
    model.activeSheet = nil
    model.finishStudioSheet()

    let game = try ClapGameModule().makeDocument(template: "plain")
    let gamePage = StagePage(name: "练习", layers: [.init(kind: .game, name: "节奏")], game: game)
    model.appendPage(gamePage)
    let project = try model.project.standalone(page: gamePage)
    let standalone = try EditorStore(project: project, assets: model.assets)
    let solo = StudioCommandIndex(standalone)
    try expect(solo.matches("⌥⌘T").first?.unavailable != nil && solo.matches("⇧⌘G").first?.unavailable != nil &&
               solo.matches("⌘D").first?.unavailable != nil && solo.matches("1").isEmpty,
               "独立游戏不提供页面跳转、转场、页面复制或新增游戏页")
    try run("编辑游戏", in: standalone)
    try expect(standalone.editingGame && StudioCommandIndex(standalone).matches("⇧⌘T").first?.unavailable != nil,
               "进入游戏工作区后不再允许插入画布文字")
    try run("加入小节", in: standalone)
    try expect(standalone.activeSheet == .gameEditor && standalone.scoreTool == 2, "拍掌页能直接设置加入小节")
    standalone.activeSheet = nil
    standalone.leaveGame()
    standalone.updatePage { $0.layers[0].locked = true }
    try run("编辑游戏", in: standalone)
    try expect(!standalone.editingGame && StudioCommandIndex(standalone).matches("分谱").first?.unavailable != nil,
               "锁定的游戏图层不可通过搜索绕过限制")
}

/// 隐藏窗口中的真实搜索框。直接交给 AppKit 的文本命令委托，不发系统按键。
@MainActor private func verifyPaletteKeyboard(_ model: EditorStore, cancel: Bool) throws {
    var pending: (() -> Void)?
    let palette = StudioCommandPalette(model: model) { pending = $0 }
    let host = NSHostingView(rootView: palette)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 490),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    defer { window.contentView = nil; window.close() }
    host.layoutSubtreeIfNeeded()
    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) { host.cacheDisplay(in: host.bounds, to: rep) }
    let deadline = Date().addingTimeInterval(1)
    while !(window.firstResponder is NSTextView) && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        host.layoutSubtreeIfNeeded()
    }
    func searchField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap { searchField(in: $0) }.first
    }
    guard let field = searchField(in: host), let input = field.currentEditor() as? NSTextView,
          input === window.firstResponder, let delegate = field.delegate else {
        throw StudioError.invalid("命令面板未把焦点交给搜索框")
    }
    func command(_ selector: Selector) -> Bool {
        delegate.control?(field, textView: input, doCommandBy: selector) == true
    }
    input.setMarkedText("zh", selectedRange: NSRange(location: 2, length: 0),
                        replacementRange: NSRange(location: NSNotFound, length: 0))
    try expect(input.hasMarkedText() && !command(#selector(NSResponder.insertNewline(_:))) &&
               !command(#selector(NSResponder.moveDown(_:))) && !command(#selector(NSResponder.cancelOperation(_:))) &&
               pending == nil, "输入法组合文字期间回车、选字和取消优先交给输入法")
    input.insertText("zzzzz-no-result", replacementRange: input.markedRange())
    try expect(command(#selector(NSResponder.insertNewline(_:))) && pending == nil, "空结果回车保留搜索")
    input.insertText("转场", replacementRange: NSRange(location: 0, length: input.string.utf16.count))
    try expect(command(#selector(NSResponder.moveDown(_:))) && command(#selector(NSResponder.moveUp(_:))),
               "搜索框响应上下方向键")
    let selector = cancel ? #selector(NSResponder.cancelOperation(_:)) : #selector(NSResponder.insertNewline(_:))
    try expect(command(selector) && pending != nil && model.activeSheet == nil, "面板关闭前不叠加工具窗口")
    pending?()
    try expect(model.activeSheet == (cancel ? nil : .transitionGallery), "Esc 只关闭，回车才执行当前命令")
    model.activeSheet = nil
}
