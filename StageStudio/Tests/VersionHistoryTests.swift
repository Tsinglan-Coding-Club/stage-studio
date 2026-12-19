import Foundation

@MainActor
func runVersionHistoryTests() throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("VersionHistory-" + UUID().uuidString)
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: folder) }
    try checkVersionLibrary(in: folder)
    try checkVersionEditor(in: folder)
}

private func versionMustFail(_ message: String, _ operation: () throws -> Void) throws {
    var failed = false
    do { try operation() } catch { failed = true }
    try expect(failed, message)
}

private func checkVersionLibrary(in folder: URL) throws {
    let fm = FileManager.default
    let root = folder.appendingPathComponent("版本库")
    let source = folder.appendingPathComponent("原始素材.svg")
    let bytes = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><circle cx="8" cy="8" r="7"/></svg>"#.utf8)
    try bytes.write(to: source)
    let store = try PackageStore()
    let image = try store.ingest(source)
    try fm.removeItem(at: source)
    var first = StageProject()
    first.title = "第一稿"
    first.acts[0].scenes[0].pages[0].layers = [StageLayer(kind: .image, name: "圆", assetID: image.id)]
    first.assets = [image]
    let library = try ProjectVersions(for: first, root: root)
    try expect(try library.catalog().versions.isEmpty && !fm.fileExists(atPath: root.path), "仅查阅空的版本库不会写入磁盘")
    let jan = Date(timeIntervalSince1970: 1_800_000_000)
    let initial = try library.create(first, assets: store, named: "  第一幕 / 联排  ", now: jan)
    try expect(initial.name == "第一幕 / 联排" && initial.created == jan && initial.pageCount == 1, "保留版本名、日期和页面数")
    try expect(initial.byteCount > bytes.count && !initial.isSafetyCopy, "手动版本记录文稿和素材大小")
    try expect(library.packageURL(for: initial).pathExtension == "stageshow", "演出版本是可独立读取的演出包")
    let initialMedia = library.packageURL(for: initial).appendingPathComponent(image.path)
    try expect(try Data(contentsOf: initialMedia) == bytes, "原始素材移走后仍能创建完整版本")
    try versionMustFail("拒绝空白名称") { _ = try library.create(first, assets: store, named: "   \n") }
    try versionMustFail("拒绝过长名称") { _ = try library.rename(initial, to: String(repeating: "字", count: 101)) }
    var changed = first
    changed.title = "第二稿"
    changed.acts[0].scenes[0].pages[0].notes = "提示"
    let added = StagePage(name: "新增页")
    changed.acts[0].scenes[0].pages.append(added)
    let another = try library.create(changed, assets: store, named: initial.name, now: jan.addingTimeInterval(10))
    try expect(try library.catalog().versions == [another, initial], "同名存点独立存在，按新到旧排序")
    let renamed = try library.rename(another, to: "第一次带妆")
    try expect(renamed.id == another.id && renamed.created == another.created && renamed.pageCount == 2, "重命名不改变内容或创建日期")
    try versionMustFail("过期索引不能删除重命名后的版本") { try library.trash(another, protecting: nil) { _ in } }
    let opened = try library.open(renamed)
    try expect(opened.project == changed && opened.store !== store, "版本预览使用独立工作池")
    let changes = ProjectVersionChanges(current: changed, version: first)
    try expect(changes.edited == first.pages && changes.removed == [added] && changes.added.isEmpty, "恢复差异以当前草稿为起点")
    try expect(!changes.reordered && changes.changedSettings, "仅删除页面不会误判所有剩余页面移动")
    var swapped = changed
    swapped.acts[0].scenes[0].pages.reverse()
    let reorder = ProjectVersionChanges(current: changed, version: swapped)
    try expect(reorder.reordered && reorder.edited.isEmpty && !reorder.changedSettings, "相对顺序变化与内容变化分开统计")

    let original = folder.appendingPathComponent("主文稿.stageshow")
    try store.save(changed, to: original)
    let exported = folder.appendingPathComponent("另存版本.stageshow")
    try library.export(initial, to: exported, protecting: original)
    var copy = try PackageStore().open(exported)
    try expect(copy.id != first.id && copy.pages == first.pages, "另存版本副本拥有新的工程编号和原始内容")
    try expect(try ProjectVersions(for: copy, root: root).catalog().versions.isEmpty, "版本副本不与原文稿共用历史")
    copy.id = first.id
    try expect(copy == first && (try Data(contentsOf: exported.appendingPathComponent(image.path))) == bytes, "另存版本连同真实素材完整往返")
    try versionMustFail("另存不得覆盖当前工程") { try library.export(initial, to: original, protecting: original) }
    try versionMustFail("另存不得嵌入当前工程") {
        try library.export(initial, to: original.appendingPathComponent("新.stageshow"), protecting: original)
    }
    try versionMustFail("另存不得覆盖任何版本") {
        try library.export(initial, to: library.packageURL(for: renamed), protecting: original)
    }
    try expect(try PackageStore().open(original) == changed, "导出和拒绝覆盖均不改变主文稿")
    var other = first
    other.id = UUID()
    let otherLibrary = try ProjectVersions(for: other, root: root)
    try expect(try otherLibrary.catalog().versions.isEmpty, "不同工程的同名存点隔离")
    try expect(try otherLibrary.otherDocuments().versions == [renamed, initial], "关闭未命名文稿后可从其他文稿只读查找先前存点")
    let detached = try otherLibrary.open(initial, fromOtherDocument: true)
    try expect(detached.project == first && initial.projectTitle == first.title, "其他文稿的存点能看标题并在独立工作池预览")
    let rescued = folder.appendingPathComponent("找回未命名文稿.stageshow")
    try otherLibrary.export(initial, to: rescued, protecting: nil, fromOtherDocument: true)
    let rescuedCopy = try PackageStore().open(rescued)
    try expect(rescuedCopy.id != first.id && rescuedCopy.pages == first.pages, "跨文稿找回只能另存独立副本")
    try versionMustFail("从别的文稿查阅时依然保护来源工程") {
        try otherLibrary.export(initial, to: original, protecting: nil, fromOtherDocument: true)
    }
    try versionMustFail("禁止跨工程恢复") { _ = try library.prepareRestore(initial, current: other, assets: store) }
    try versionMustFail("禁止用另一个工程的版本库打开选中版本") { _ = try otherLibrary.open(initial) }
    try versionMustFail("禁止用另一个工程的版本库删除选中版本") { try otherLibrary.trash(initial, protecting: nil) { _ in } }
    var game = first
    game.kind = .game
    game.acts[0].scenes[0].pages[0].game = GameDocument(typeID: "unknown-test", templateID: "scene",
        settings: .object(["opaque": .string("x")]), images: ["slot": image.id])
    game.acts[0].scenes[0].pages[0].layers = [StageLayer(kind: .game, name: "独立游戏")]
    let games = try ProjectVersions(for: game, root: root)
    let gameVersion = try games.create(game, assets: store, named: "独立游戏")
    try expect(games.packageURL(for: gameVersion).pathExtension == "stagegame" && (try games.open(gameVersion).project) == game,
               "独立游戏使用独立包并保留未知模块数据")
    try expect(try games.catalog().versions == [gameVersion] && library.catalog().versions.count == 2, "相同编号的不同文稿类型不会混入列表")
    try expect(try library.otherDocuments().versions == [gameVersion], "其他文稿列表排除当前文稿并标明独立游戏")
    try versionMustFail("不能把独立游戏恢复到演出文稿") { _ = try library.prepareRestore(gameVersion, current: first, assets: store) }
    let gameCopy = folder.appendingPathComponent("游戏副本.stagegame")
    try games.export(gameVersion, to: gameCopy, protecting: nil)
    try expect(try PackageStore().open(gameCopy).kind == .game, "独立游戏版本可以另存为独立游戏包")
    let badStore = try PackageStore()
    try versionMustFail("工作池缺失素材时无法创建存点") { _ = try library.create(first, assets: badStore, named: "破损") }
    try versionMustFail("无法保护当前草稿时不允许恢复") { _ = try library.prepareRestore(initial, current: changed, assets: badStore) }
    try expect(try library.catalog().versions == [renamed, initial], "失败不留下半成品记录")
    try fm.removeItem(at: initialMedia)
    try versionMustFail("版本包素材缺失时拒绝恢复") { _ = try library.prepareRestore(initial, current: changed, assets: store) }
    try versionMustFail("损坏存点不能另存") { try library.export(initial, to: exported, protecting: original) }
    try expect(try library.open(renamed).project == changed, "单个版本素材损坏不会损及其他版本")
    try bytes.write(to: initialMedia)
    try expect(try library.open(initial).project == first, "素材补回且校验正确后可重新读取")
    let versionManifest = library.packageURL(for: initial).appendingPathComponent("manifest.json")
    try OpaqueGameJSON.encode(other).write(to: versionManifest)
    try versionMustFail("同名版本包替换成其他有效文稿也会被校验码识别") { _ = try library.open(initial) }
    let index = library.packageURL(for: initial).deletingLastPathComponent().appendingPathComponent("version.json")
    try Data("bad".utf8).write(to: index)
    let readable = try library.catalog()
    try expect(readable.unreadable == 1 && readable.versions == [renamed], "损坏索引单独报告，不遮蔽其余版本")
    try expect(fm.fileExists(atPath: index.path), "不自行删除损坏的版本")
    let linked = folder.appendingPathComponent("版本库链接")
    try fm.createSymbolicLink(at: linked, withDestinationURL: root)
    try versionMustFail("拒绝透过符号链接操作版本库") { _ = try ProjectVersions(for: changed, root: linked) }
    let sandboxTrash = folder.appendingPathComponent("模拟废纸篓")
    try versionMustFail("不移动当前正在编辑的版本包") {
        try library.trash(renamed, protecting: library.packageURL(for: renamed)) { _ in }
    }
    try versionMustFail("废纸篓失败时不回退为永久删除") {
        try library.trash(renamed, protecting: original) { _ in throw StudioError.invalid("模拟失败") }
    }
    try expect(try library.open(renamed).project == changed, "移动失败时整个版本仍可使用")
    try library.trash(renamed, protecting: original) { try fm.moveItem(at: $0, to: sandboxTrash) }
    try expect(try library.catalog().versions.isEmpty && fm.fileExists(atPath: sandboxTrash.appendingPathComponent("version.json").path),
               "只移动选定的版本和索引，不写入真实废纸篓")
    try expect(try games.open(gameVersion).project == game && PackageStore().open(original) == changed, "删除一个版本不影响其他文稿和主文件")
}

@MainActor
private func checkVersionEditor(in folder: URL) throws {
    let fm = FileManager.default
    let history = folder.appendingPathComponent("窗口隔离版本库")
    let original = folder.appendingPathComponent("原文件.stageshow")
    let working = try PackageStore()
    var current = StageProject()
    current.title = "已保存的演出"
    try working.save(current, to: original)
    let editor = try EditorStore(project: current, assets: StudioAssets(store: working), url: original)
    editor.activeSheet = .versionHistory
    let document = editor.documentID
    let library = try ProjectVersions(for: current, root: history)
    let baseline = try library.create(current, assets: working, named: "已保存状态")
    try expect(!editor.dirty && editor.fileURL == original, "创建版本不会将干净文稿标为已修改")
    let oldAsset = folder.appendingPathComponent("旧版使用的图片.svg")
    let data = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8"><rect width="8" height="8"/></svg>"#.utf8)
    try data.write(to: oldAsset)
    let previous = try PackageStore()
    let media = try previous.ingest(oldAsset)
    var old = current
    old.title = "较早版本"
    old.assets = [media]
    old.acts[0].scenes[0].pages = [StagePage(name: "旧页", layers: [StageLayer(kind: .image, name: "旧图", assetID: media.id)])]
    let target = try library.create(old, assets: previous, named: "带图")
    try fm.removeItem(at: oldAsset)
    editor.renameProject("排练途中未保存的改动")
    let draftBytes = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="9" height="9"><rect width="9" height="9" fill="blue"/></svg>"#.utf8)
    try draftBytes.write(to: oldAsset)
    let draftAsset = try working.ingest(oldAsset)
    try fm.removeItem(at: oldAsset)
    editor.updatePage(media: [draftAsset]) {
        $0.layers.append(StageLayer(kind: .image, name: "尚未保存的新图", assetID: draftAsset.id))
    }
    let draft = editor.project
    try expect(editor.dirty && working.url(for: media.id) == nil, "当前草稿和尚未导入的历史素材互相独立")
    let prepared = try library.prepareRestore(target, current: draft, assets: working)
    try expect(prepared.safetyCopy.isSafetyCopy && (try library.open(prepared.safetyCopy).project) == draft, "恢复前保存完整的未保存草稿")
    let protectedMedia = library.packageURL(for: prepared.safetyCopy).appendingPathComponent(draftAsset.path)
    try expect(try Data(contentsOf: protectedMedia) == draftBytes, "刚导入且未保存过的新素材也能随保护版本独立找回")
    try expect(editor.project == draft && editor.dirty && editor.fileURL == original, "准备阶段没有更改文稿或保存状态")
    try versionMustFail("过期窗口回调不能套用到另一个文稿") { try editor.applyVersionRestore(prepared, document: UUID()) }
    editor.activeSheet = nil
    try versionMustFail("面板关闭后不接受迟到的恢复结果") { try editor.applyVersionRestore(prepared, document: document) }
    editor.activeSheet = .versionHistory
    editor.updatePage { $0.notes = "晚到的编辑" }
    try versionMustFail("恢复准备时新增的编辑不能被覆盖") { try editor.applyVersionRestore(prepared, document: document) }
    try expect(editor.page.notes == "晚到的编辑", "拒绝恢复时保留最新编辑")
    editor.undo()
    try editor.applyVersionRestore(prepared, document: document)
    try expect(editor.project == old && editor.pageID == old.pages[0].id && editor.layerID == nil, "原选页不存在时安全选择第一页并清理对象选区")
    try expect(editor.fileURL == original && editor.documentID == document && editor.dirty, "恢复保留文稿关联并标为未保存")
    try expect(try PackageStore().open(original) == current, "恢复不能自动改写磁盘上的原工程")
    let trash = folder.appendingPathComponent("模拟移走旧版本")
    try library.trash(target, protecting: original) { try fm.moveItem(at: $0, to: trash) }
    try fm.removeItem(at: trash)
    try expect(try Data(contentsOf: working.url(for: media.id)!) == data, "移走历史包后恢复的媒体仍在独立工作池内")
    editor.undo()
    try expect(editor.project == draft && editor.dirty, "一次撤销完整恢复原来未保存的草稿")
    editor.redo()
    try expect(editor.project == old, "一次重做包含新导入的历史素材")
    try editor.save(to: original)
    try expect(!editor.dirty && (try PackageStore().open(original)) == old, "显式保存后主文件才更新，包含来自历史的素材")
    let saved = try library.create(editor.project, assets: working, named: "刚保存的状态")
    editor.renameProject("稍后的未保存编辑")
    let restoreSaved = try library.prepareRestore(saved, current: editor.project, assets: working)
    try editor.applyVersionRestore(restoreSaved, document: document)
    try expect(editor.dirty && editor.project == old, "恢复内容恰好等于上次显式保存的状态时仍标脏")
    let external = try PackageStore()
    var concurrent = try external.open(original)
    concurrent.title = "外部修改"
    try external.save(concurrent, to: original)
    let again = try library.prepareRestore(baseline, current: editor.project, assets: working)
    try editor.applyVersionRestore(again, document: document)
    try versionMustFail("恢复和存点不会重置原工程的外部修改检查") { try editor.save(to: original) }
    try expect(try PackageStore().open(original) == concurrent && editor.dirty && editor.project == current, "冲突后保留磁盘上的并发改动和编辑中的恢复结果")
    let untitled = try EditorStore.blank()
    untitled.activeSheet = .versionHistory
    let separate = try ProjectVersions(for: untitled.project, root: history)
    let unnamed = try separate.create(untitled.project, assets: untitled.assets.store, named: "未命名文稿")
    untitled.renameProject("未保存的标题")
    let unsaved = try separate.prepareRestore(unnamed, current: untitled.project, assets: untitled.assets.store)
    try untitled.applyVersionRestore(unsaved, document: untitled.documentID)
    try expect(untitled.fileURL == nil && untitled.dirty, "从未保存过的工程恢复后继续保持未命名状态")
}
