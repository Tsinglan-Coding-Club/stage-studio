import AppKit

func runSlideLibraryTests() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("SlideLibraryTests-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let catalog = SlideTemplateCatalog(directory: root)
    let initial = try catalog.entries()
    try expect(initial.isEmpty, "未建立模板目录视为空库")
    let editor = try EditorStore.example()
    guard let game = editor.project.pages.first(where: { $0.game != nil }) else { throw StudioError.invalid("示例缺少游戏") }
    editor.selectPage(game.id)
    let original = editor.page
    let url = try catalog.save(model: editor, name: "我的火锅")
    let entries = try catalog.entries()
    try expect(entries.count == 1 && entries[0].preview != nil && entries[0].page != nil, "本地模板可读取并生成真实缩略图")
    var duplicateRejected = false
    do { _ = try catalog.save(model: editor, name: "我的火锅") } catch { duplicateRejected = true }
    try expect(duplicateRejected && FileManager.default.fileExists(atPath: url.path), "拒绝覆盖且保留原文件")
    for name in ["", "../覆盖", "包含/斜线", "..", "含:冒号"] {
        var rejected = false
        do { _ = try catalog.save(model: editor, name: name) } catch { rejected = true }
        try expect(rejected, "拒绝无效模板名称")
    }
    try editor.importGame(from: url)
    let copy = editor.page
    try expect(copy.id != original.id && copy.layers.first?.id != original.layers.first?.id, "插入模板创建独立页面和图层身份")
    try expect(editor.project.pages[editor.pageIndex - 1].id == original.id, "模板插在当前页之后")
    try editor.importGame(from: url)
    try expect(editor.page.id != copy.id && editor.page.layers.first?.id != copy.layers.first?.id, "重复插入仍为独立副本")
    let damaged = root.appendingPathComponent("损坏.stagegame")
    try Data("broken".utf8).write(to: damaged)
    let brokenEntries = try catalog.entries()
    try expect(brokenEntries.count == 2 && brokenEntries.contains(where: { $0.url.lastPathComponent == damaged.lastPathComponent && $0.diagnosis != nil }), "损坏模板保留并显示诊断")
    for layout in SlideLayout.allCases {
        let a = layout.page(), b = layout.page()
        try expect(a.id != b.id && a.game == nil, "布局每次产生独立普通页")
    }
}
