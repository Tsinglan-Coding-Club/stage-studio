import Foundation

@MainActor
func runToolRecoveryTests() throws {
    let fm = FileManager.default
    let temporary = fm.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent("ToolRecoveryTests-" + UUID().uuidString)
    try fm.createDirectory(at: temporary, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: temporary) }
    let root = temporary.appendingPathComponent("恢复")
    let store = try PackageStore()
    var project = StageProject()
    project.title = "源工程"
    let sibling = StagePage()
    project.acts[0].scenes[0].pages.append(sibling)
    let original = temporary.appendingPathComponent("源工程.stageshow")
    try store.save(project, to: original)
    let manifest = try Data(contentsOf: original.appendingPathComponent("manifest.json"))
    let owner = try EditorStore(project: project, assets: StudioAssets(store: store), url: original)
    let source = owner.page
    var draft = source
    draft.notes = "尚未解析的分谱：?! 保留原文"
    let recovery = try ToolRecovery(owner: owner, source: source, kind: .score, root: root, debounceInterval: 60)
    recovery.update(draft)
    try recovery.flush()
    try expect(try RecoveryStore.available(root: root).isEmpty, "活跃工具恢复会话受文件锁保护")
    // 模拟进程终止后锁释放；保留副本，不执行应用或保存。
    try recovery.close(keepBackup: true)
    let candidates = try RecoveryStore.available(root: root)
    try expect(candidates.count == 1, "模拟异常退出后工具草稿可独立枚举")
    let restored = try PackageStore().open(candidates[0].packageURL)
    try expect(restored.pages[0] == draft && restored.pages[1] == sibling, "恢复副本定点替换一页并保留完整工程")
    try expect(restored.title.contains(StudioToolKind.score.title), "恢复标题注明工具名称")
    try expect(owner.project == project && !owner.dirty, "未应用草稿不修改源文稿或脏状态")
    try expect(try Data(contentsOf: original.appendingPathComponent("manifest.json")) == manifest, "草稿恢复绝不写回源工程")
    try RecoveryStore.discard(candidates[0])

    for kind in StudioToolKind.allCases {
        let session = try ToolRecovery(owner: owner, source: source, kind: kind, root: root, debounceInterval: 60)
        session.update(draft)
        try session.flush()
        session.update(source)
        try session.flush()
        try session.close(keepBackup: true)
        try expect(try RecoveryStore.available(root: root).isEmpty, "撤销到初始值清除当前工具备份")
    }
    let cleared = try ToolRecovery(owner: owner, source: source, kind: .captions, root: root, debounceInterval: 60)
    cleared.update(draft)
    cleared.clear()
    try cleared.close(keepBackup: true)
    try expect(try RecoveryStore.available(root: root).isEmpty, "清除取消尚未落盘的草稿")
    let discarded = try ToolRecovery(owner: owner, source: source, kind: .mixer, root: root, debounceInterval: 60)
    discarded.update(draft)
    try discarded.close(keepBackup: false)
    discarded.update(draft)
    try discarded.flush()
    try expect(try RecoveryStore.available(root: root).isEmpty, "显式关闭丢弃后迟到更新不能复活备份")

    let invalid = try ToolRecovery(owner: owner, source: source, kind: .path, root: root, debounceInterval: 60)
    invalid.update(draft)
    try invalid.flush()
    var broken = draft
    broken.transitionDuration = -1
    invalid.update(broken)
    try invalid.close(keepBackup: true)
    let validCandidates = try RecoveryStore.available(root: root)
    try expect(validCandidates.count == 1, "非法草稿保留最后有效恢复点")
    let valid = try PackageStore().open(validCandidates[0].packageURL)
    try expect(valid.pages[0] == draft, "非法值不覆盖有效草稿")
    try RecoveryStore.discard(validCandidates[0])
    try expect(try Data(contentsOf: original.appendingPathComponent("manifest.json")) == manifest, "清理与校验失败也不修改源工程")
}
