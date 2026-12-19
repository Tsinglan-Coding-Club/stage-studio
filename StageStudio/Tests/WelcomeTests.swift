import Foundation

/// 每次使用独立的偏好域，不登记系统的最近文稿，也不读写应用的真实偏好。
@MainActor func checkRecentProjectHistory() throws {
    let suite = "org.muxu.tests.welcome." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let first = URL(fileURLWithPath: "/演出/A/夏夜.stageshow", isDirectory: true)
    let other = URL(fileURLWithPath: "/演出/B/夏夜.stageshow", isDirectory: true)
    let game = URL(fileURLWithPath: "/演出/节奏.stagegame", isDirectory: true)
    let wrong = URL(fileURLWithPath: "/演出/备忘录.txt", isDirectory: false)
    let space = RecentProjects(defaults: prefs, legacyURLs: [other, first, game, first, wrong])
    try expect(space.showsOnLaunch && space.entries.map(\.path) == [other.path, first.path, game.path],
               "默认显示欢迎页，首次导入保留系统顺序和同名工程，忽略重复及无关文件")
    try expect(space.entries.first?.title == "夏夜" && space.entries.allSatisfy { $0.lastOpened == nil },
               "旧记录用文件名，保留未知日期")
    try expect(RecentProject(URL(string: "https://example.invalid/a.stageshow")!) == nil &&
               RecentProject(URL(string: "file://server/a.stagegame")!) == nil,
               "只接受本地演出与独立游戏包")
    let epoch = Date(timeIntervalSince1970: 1000)
    space.record(first, title: "  Café 序曲  ", at: epoch)
    space.record(other, title: "第二场", at: epoch + 1)
    space.record(wrong, title: "忽略")
    try expect(space.entries.count == 3 && space.entries.map(\.path) == [other.path, first.path, game.path],
               "重复登记更新最近时间与标题，保留不同目录中的同名工程")
    let saved = space.entries[1]
    try expect(saved.title == "Café 序曲" && saved.matches("  cafe 序曲  /A/  ") &&
               saved.matches("夏夜.stageshow") && !saved.matches("节奏") && saved.matches("  "),
               "查询按名称、文件名或路径匹配多词，大小写和变音不敏感")
    try expect(space.entries.last?.matches("game 独立") == true && !saved.matches("独立游戏"),
               "中英文均能检索独立游戏")
    space.togglePin(saved)
    space.record(game, title: "拍手", at: epoch + 2)
    try expect(space.entries.first?.path == first.path && space.entries.first?.isPinned == true &&
               space.entries[1].path == game.path, "置顶组优先，其余按最近时间排列")
    space.record(URL(fileURLWithPath: "/演出/A/占位/../夏夜.stageshow", isDirectory: true),
                 title: "修订版", at: epoch + 3)
    try expect(space.entries.count == 3 && space.entries.first?.isPinned == true &&
               space.entries.first?.title == "修订版", "同一路径合并更新并保留置顶")
    space.showsOnLaunch = false
    let copy = RecentProjects(defaults: UserDefaults(suiteName: suite)!, legacyURLs: [wrong])
    try expect(!copy.showsOnLaunch && copy.entries == space.entries, "重建最近工程后保留本机偏好、时间及置顶")
    let original = copy.entries
    copy.finishRelocation(saved, opened: game)
    copy.finishRelocation(saved, opened: URL(fileURLWithPath: "/演出/未打开.stageshow", isDirectory: true))
    try expect(copy.entries == original, "不同文稿类型或目标尚未成功打开时保留原记录")
    copy.record(other, title: "已移动", at: epoch + 4)
    copy.finishRelocation(saved, opened: other)
    try expect(copy.entries.count == 2 && copy.entries.first?.title == "已移动" &&
               copy.entries.first?.isPinned == true && copy.entries.first?.path == other.path,
               "重定位合并目标记录并保留置顶，采用真正打开的标题")
    copy.clearUnpinned()
    try expect(copy.entries.map(\.path) == [other.path], "批量清理保留置顶")
    copy.remove(copy.entries[0])
    try expect(RecentProjects(defaults: prefs, legacyURLs: [first, other, game]).entries.isEmpty,
               "移除后重新启动不会反复迁入旧的系统文稿")

    let memory = RecentProjects()
    memory.record(first, title: "长驻", at: epoch)
    memory.togglePin(memory.entries[0])
    for index in 1...(RecentProjects.historyLimit + 5) {
        memory.record(URL(fileURLWithPath: "/记录/第\(index)场.stageshow", isDirectory: true),
                      title: String(index), at: epoch + Double(index))
    }
    try expect(memory.entries.count == RecentProjects.historyLimit + 1 &&
               memory.entries.first?.title == "长驻" && memory.entries.last?.title == "6",
               "普通历史数量有上限，置顶不被挤掉")
    memory.togglePin(memory.entries[0])
    try expect(memory.entries.count == RecentProjects.historyLimit && !memory.entries.contains(where: \.isPinned),
               "取消置顶后恢复历史上限")
    try expect(RecentProjects().entries.isEmpty && RecentProjects().showsOnLaunch, "默认内存实例相互隔离")
}

@MainActor private func inspectRecentForTest(_ item: RecentProject) throws -> WelcomePreview {
    final class Snapshot: @unchecked Sendable {
        private let lock = NSLock()
        private var value: WelcomePreview?
        var result: WelcomePreview? { lock.withLock { value } }
        func finish(_ preview: WelcomePreview) { lock.withLock { value = preview } }
    }
    let snapshot = Snapshot()
    let task = Task.detached { snapshot.finish(await WelcomePreviewReader.shared.inspect(item)) }
    defer { task.cancel() }
    let deadline = Date(timeIntervalSinceNow: 5)
    while snapshot.result == nil && Date() < deadline {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
    }
    guard let result = snapshot.result else { throw StudioError.invalid("最近工程预览超时") }
    return result
}

@MainActor func runWelcomeTests() throws {
    try checkRecentProjectHistory()
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("测试.stageshow", isDirectory: true)
    let moved = root.appendingPathComponent("改名.stageshow", isDirectory: true)
    let editor = try EditorStore.blank()
    editor.welcome = .startup
    editor.resumeFromWelcome()
    try expect(editor.welcome == .startup && editor.recentProjects.entries.isEmpty,
               "启动页不会把底稿当作已有工程")
    try editor.newDocument()
    try expect(editor.welcome == nil && editor.recentProjects.entries.isEmpty, "新建文稿进入编辑器，未保存时不登记路径")
    let cover = try editor.assets.store.ingest(StudioResources.artwork("overture"))
    editor.addLayer(StageLayer(kind: .image, name: "封面", assetID: cover.id, transform: .full), media: [cover])
    editor.renameProject("音乐会")
    try editor.save(to: file)
    let initial = editor.recentProjects.entries
    try expect(initial.count == 1 && initial[0].path == file.path && initial[0].title == "音乐会",
               "成功保存后登记真实文稿标题与路径")
    let thumbnail = try inspectRecentForTest(initial[0])
    try expect(!thumbnail.unavailable && thumbnail.art?.width == 240 && thumbnail.art?.height == 75,
               "从刚保存的文稿中异步读出随包封面静图")
    editor.renameProject("未存标题")
    let before = editor.state, document = editor.documentID, undo = editor.undoTitle
    editor.welcome = .returning
    editor.activeSheet = .help
    editor.resumeFromWelcome()
    try expect(editor.welcome == .returning, "操作指南打开时不能切走工作区")
    editor.activeSheet = nil
    editor.openFromWelcome(file)
    try expect(editor.welcome == nil && editor.state == before && editor.documentID == document &&
               editor.dirty && editor.undoTitle == undo, "选择已打开的文稿直接返回，不重读或丢失未保存内容")
    editor.undo()
    try expect(editor.project.title == "音乐会" && !editor.dirty, "返回编辑后撤销和保存基线有效")
    editor.welcome = .returning
    try FileManager.default.moveItem(at: file, to: moved)
    try expect(try inspectRecentForTest(initial[0]).unavailable, "文件移走后能复查位置，不沿用缓存封面")
    let failedOpen = Result { try editor.open(file) }
    let failedSave = Result { try editor.save(to: root.appendingPathComponent("错误.stagegame")) }
    if case .success = failedOpen { throw StudioError.invalid("缺失的工程不应打开") }
    if case .success = failedSave { throw StudioError.invalid("错误类型的工程不应保存") }
    try expect(editor.recentProjects.entries == initial && editor.welcome == .returning && editor.documentID == document,
               "文件丢失或保存失败时保留欢迎页、当前文稿与历史")
    try editor.open(moved)
    editor.recentProjects.finishRelocation(initial[0], opened: moved)
    try expect(editor.welcome == nil && editor.recentProjects.entries.map(\.path) == [moved.path],
               "正常读取改名后的工程才会替换旧记录")
    editor.recentProjects.remove(editor.recentProjects.entries[0])
    try expect(FileManager.default.fileExists(atPath: moved.path) && editor.fileURL == moved,
               "从历史移除不删除磁盘文件，也不修改当前文稿位置")
    editor.welcome = .returning
    try editor.installRecovered(editor.project, assets: editor.assets)
    try expect(editor.welcome == nil && editor.dirty && editor.fileURL == nil && editor.recentProjects.entries.isEmpty,
               "恢复为未命名副本，不把恢复池路径写进历史")
}
