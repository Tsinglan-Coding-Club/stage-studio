import Foundation
import Darwin

func runRecoveryTests() throws {
    let fm = FileManager.default
    let temporary = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("RecoveryTests-" + UUID().uuidString)
    try fm.createDirectory(at: temporary, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: temporary) }
    let root = temporary.appendingPathComponent("恢复")
    let media = temporary.appendingPathComponent("测试.wav")
    let bytes = Data(repeating: 37, count: 128 * 1024)
    try bytes.write(to: media)
    var pool: PackageStore? = try PackageStore()
    let asset = try pool!.ingest(media)
    var project = StageProject()
    project.title = "未命名排练的编辑"
    project.assets = [asset]
    let recovery = try RecoveryStore(root: root, debounceInterval: 60)
    recovery.schedule(project, assets: pool!, originalURL: nil)
    try recovery.flush()
    try expect(tryCandidates(root).isEmpty, "使用中的恢复会话不出现在恢复列表")
    project.title = "最后一次修改"
    recovery.schedule(project, assets: pool!, originalURL: nil)
    try recovery.flush()
    try recovery.close()
    var candidates = try RecoveryStore.available(root: root)
    try expect(candidates.count == 1, "关闭后可以恢复未命名工程")
    try expect(candidates.first?.originalURL == nil, "未命名恢复不假造原文件位置")
    let recovered = try PackageStore()
    let value = try recovered.open(candidates[0].packageURL)
    try expect(value == project, "恢复最后编辑内容")
    pool = nil
    try fm.removeItem(at: media)
    let independent = try PackageStore()
    let independentProject = try independent.open(candidates[0].packageURL)
    let independentBytes = try Data(contentsOf: independent.url(for: independentProject.assets[0].id)!)
    try expect(independentBytes == bytes, "源文件与原工作池释放后恢复仍有独立素材")
    let session = candidates[0].packageURL.deletingLastPathComponent()
    let cached = try fm.contentsOfDirectory(at: session.appendingPathComponent("Assets"), includingPropertiesForKeys: nil)
    try expect(cached.count == 1, "多次编辑只缓存一份大型素材")
    let cacheAttributes = try fm.attributesOfItem(atPath: cached[0].path)
    try expect((cacheAttributes[.referenceCount] as? NSNumber)?.intValue ?? 0 >= 2, "恢复快照用硬链接复用自己的不可变媒体")
    // Simulate an interrupted write that never advanced the head.
    let unfinished = session.appendingPathComponent(UUID().uuidString + ".stageshow")
    try fm.createDirectory(at: unfinished, withIntermediateDirectories: false)
    try Data("broken".utf8).write(to: unfinished.appendingPathComponent("manifest.json"))
    candidates = try RecoveryStore.available(root: root)
    try expect(candidates.count == 1 && candidates[0].title == project.title, "未提交的半写入快照不覆盖有效恢复版本")
    // Corrupt the newest committed package; the previous complete version survives.
    try Data("broken".utf8).write(to: candidates[0].packageURL.appendingPathComponent("manifest.json"))
    let fallback = try RecoveryStore.available(root: root)
    try expect(fallback.count == 1 && fallback[0].title == "未命名排练的编辑", "最新快照损坏时退回上一完整版本")
    recovery.schedule(project, assets: independent, originalURL: nil)
    try recovery.flush()
    try expect(tryCandidates(root).first?.title == "未命名排练的编辑", "关闭后的迟到事件不会重写恢复副本")

    let original = temporary.appendingPathComponent("原工程.stageshow")
    try independent.save(project, to: original)
    let originalManifest = try Data(contentsOf: original.appendingPathComponent("manifest.json"))
    let active = try RecoveryStore(root: root, debounceInterval: 60)
    active.schedule(project, assets: independent, originalURL: original)
    try active.flush()
    // Another session cannot make the live session available or erase its backup.
    let other = try RecoveryStore(root: root, debounceInterval: 60)
    try expect(tryCandidates(root).count == 1, "同时打开的所有会话均按各自文件锁保护")
    active.acknowledgeSaved()
    try active.flush()
    active.schedule(project, assets: independent, originalURL: original)
    active.acknowledgeSaved()
    try active.close()
    try expect(tryCandidates(root).count == 1, "明确保存确认使排队的旧编辑失效且清除自己的备份")
    other.schedule(project, assets: independent, originalURL: original)
    try other.flush()
    try other.close(keepBackup: false)
    other.schedule(project, assets: independent, originalURL: original)
    try other.flush()
    try expect(tryCandidates(root).count == 1, "明确丢弃后迟到事件不会复活备份")
    let after = try Data(contentsOf: original.appendingPathComponent("manifest.json"))
    try expect(after == originalManifest, "恢复、确认、关闭均未写回原工程")

    let savedSession = try RecoveryStore(root: root, debounceInterval: 60)
    savedSession.schedule(project, assets: independent, originalURL: original)
    try savedSession.close()
    let withOriginal = try RecoveryStore.available(root: root)
    try expect(withOriginal.count == 2, "同时会话分别保存备份")
    try expect(withOriginal.first?.originalURL?.path == original.path, "已命名工程保留原路径仅供说明")
    try RecoveryStore.discard(withOriginal[0])
    try expect(tryCandidates(root).count == 1, "明确丢弃仅移除选中的恢复会话")
    try expect(fm.fileExists(atPath: original.path), "丢弃恢复副本不删除原文件")
    try RecoveryStore.discard(fallback[0])
    try expect(tryCandidates(root).isEmpty, "选定恢复副本可明确丢弃")

    let failureSession = try RecoveryStore(root: root, debounceInterval: 0.01)
    failureSession.schedule(project, assets: independent, originalURL: original)
    try failureSession.flush()
    var brokenProject = project
    brokenProject.assets[0].id = UUID()
    brokenProject.assets[0].sha256 = String(repeating: "b", count: 64)
    failureSession.schedule(brokenProject, assets: independent, originalURL: original)
    var failed = false
    do { try failureSession.close() } catch { failed = true }
    try expect(failed, "缺少素材时报告恢复写入失败")
    Thread.sleep(forTimeInterval: 0.04)
    let preserved = try RecoveryStore.available(root: root)
    try expect(preserved.count == 1 && preserved[0].title == project.title, "写入失败及迟到队列事件保留上一完整备份")
    let lockURL = preserved[0].packageURL.deletingLastPathComponent().appendingPathComponent("active.lock")
    let fd = Darwin.open(lockURL.path, O_RDWR)
    guard fd >= 0 else { throw StudioError.invalid("测试无法锁定恢复会话。") }
    flock(fd, LOCK_EX)
    try expect(tryCandidates(root).isEmpty, "候选会话重新被占用时不会误判为过期")
    var refused = false
    do { try RecoveryStore.discard(preserved[0]) } catch { refused = true }
    flock(fd, LOCK_UN); Darwin.close(fd)
    try expect(refused, "拒绝删除仍在使用中的已选恢复副本")
    try RecoveryStore.discard(preserved[0])

    let late = try RecoveryStore(root: root, debounceInterval: 0.01)
    late.schedule(project, assets: independent, originalURL: nil)
    late.acknowledgeSaved()
    try late.close()
    Thread.sleep(forTimeInterval: 0.04)
    try expect(tryCandidates(root).isEmpty, "真正执行的迟到延时回调不会重建已确认的备份")

    let malformed = root.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: malformed, withIntermediateDirectories: false)
    try Data("bad".utf8).write(to: malformed.appendingPathComponent("head.json"))
    try expect(tryCandidates(root).isEmpty, "损坏或外来会话不能成为恢复候选")
    try expect(fm.fileExists(atPath: malformed.path), "损坏或外来会话保留原样，不自动清理")
}

private func tryCandidates(_ root: URL) -> [RecoveryCandidate] {
    (try? RecoveryStore.available(root: root)) ?? []
}
