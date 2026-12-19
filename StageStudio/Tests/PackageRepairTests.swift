import Foundation

@MainActor
func runPackageRepairTests() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("Repair-" + UUID().uuidString)
    try fm.createDirectory(at: base, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: base) }
    func reject(_ reason: String, _ action: () throws -> Void) throws {
        var rejected = false
        do { try action() } catch { rejected = true }
        try expect(rejected, reason)
    }
    func bytes(_ url: URL) -> Data? { try? Data(contentsOf: url) }
    let maker = try PackageStore()
    let music = base.appendingPathComponent("伴奏.wav")
    let photo = base.appendingPathComponent("舞台.png")
    let sound = base.appendingPathComponent("音效.wav")
    let correctMusic = Data(repeating: 41, count: 1_048_600)
    let correctPhoto = Data([2, 4, 6])
    let corrupt = Data([3, 6, 9])
    try correctMusic.write(to: music)
    try correctPhoto.write(to: photo)
    try Data([1, 5]).write(to: sound)
    let a = try maker.ingest(music), b = try maker.ingest(photo), c = try maker.ingest(sound)
    let duplicate = try maker.ingest(music)
    let game = GameDocument(typeID: "missing-module", templateID: "自定义", settings: .object(["私有字段": .array([.null, .bool(true)])]),
                            images: ["背景": b.id], sounds: ["进入": a.id, "离开": c.id, "结束": duplicate.id])
    var project = StageProject(kind: .game, assets: [a, b, c, duplicate])
    project.acts[0].scenes[0].pages[0].game = game
    project.acts[0].scenes[0].pages[0].layers = [StageLayer(kind: .game, name: "外部游戏")]
    let original = base.appendingPathComponent("原件.stagegame")
    try maker.save(project, to: original)
    let manifest = original.appendingPathComponent("manifest.json")
    let firstManifest = try Data(contentsOf: manifest)
    let aFile = original.appendingPathComponent(a.path), bFile = original.appendingPathComponent(b.path)
    let dupFile = original.appendingPathComponent(duplicate.path)
    try fm.removeItem(at: aFile)
    try fm.removeItem(at: dupFile)
    try corrupt.write(to: bFile)
    let store = try PackageStore()
    let issues: PackageRepair
    do {
        _ = try store.open(original)
        throw StudioError.invalid("损坏工程不应直接打开")
    } catch let problem as PackageRepair { issues = problem }
    try expect(issues.issues.map(\.missing) == [true, false, true], "一次定位所有缺失项和损坏项")
    try expect(issues.localizedDescription.contains(a.path) && issues.localizedDescription.contains(b.name), "诊断包含原路径与素材名")
    try expect(store.url(for: c.id) == nil, "失败时不提交完好素材")
    let single = try issues.searching(music)
    try expect(single.remaining.map(\.asset.id) == [b.id], "单文件按内容找回多项同哈希素材")
    try reject("未找齐拒绝交付半个工程") { _ = try store.open(original, repairing: single) }
    let backups = base.appendingPathComponent("备份")
    let nested = backups.appendingPathComponent("第二层")
    try fm.createDirectory(at: nested, withIntermediateDirectories: true)
    try corrupt.write(to: backups.appendingPathComponent(photo.lastPathComponent))
    let link = nested.appendingPathComponent("拷贝.png")
    try fm.createSymbolicLink(at: link, withDestinationURL: photo)
    try reject("单独选择链接不可绕过路径检查") { _ = try single.searching(link) }
    let unresolved = try single.searching(backups)
    try expect(unresolved.remaining.count == 1, "搜索跳过符号链接和同名错文件")
    let renamed = nested.appendingPathComponent("改过名字.dat")
    try correctPhoto.write(to: renamed)
    let cancel = Progress(totalUnitCount: -1)
    cancel.cancel()
    try reject("目录搜索可取消") { _ = try single.searching(backups, progress: cancel) }
    let resolved = try single.searching(backups)
    try expect(resolved.remaining.isEmpty, "递归查找忽略文件名和扩展名")
    try corrupt.write(to: renamed)
    try reject("候选文件在扫描后变动须重验失败") { _ = try store.open(original, repairing: resolved) }
    try expect(store.url(for: a.id) == nil, "候选校验失败不泄漏工作池映射")
    try correctPhoto.write(to: renamed)
    var changed = project
    changed.title = "另一版本"
    try JSONEncoder().encode(changed).write(to: manifest)
    try reject("原工程在修复期间变动时拒绝提交") { _ = try store.open(original, repairing: resolved) }
    try firstManifest.write(to: manifest)
    let restored = try store.open(original, repairing: resolved)
    try expect(restored == project, "未安装玩法的配置、依赖与原编号完整保留")
    try expect(store.url(for: b.id)?.pathExtension == "png", "改名候选沿用包内媒体格式")
    try fm.removeItem(at: backups)
    try fm.removeItem(at: music)
    try reject("阻止覆盖受损原包") { try store.save(restored, to: original) }
    try expect(bytes(manifest) == firstManifest && bytes(bFile) == corrupt && !fm.fileExists(atPath: aFile.path), "修复不回写原件")
    let copy = base.appendingPathComponent("已找回.stagegame")
    try store.save(restored.pruned(), to: copy)
    let loaded = try PackageStore().open(copy)
    try expect(loaded == project && bytes(copy.appendingPathComponent(a.path)) == correctMusic, "脱离候选目录后仍可另存并重开")
    let userFile = copy.appendingPathComponent("需保留.txt")
    try corrupt.write(to: userFile)
    try reject("不得清空含有额外文件的另存目标") { try maker.export(project, to: copy) }
    try expect(bytes(userFile) == corrupt, "额外文件未删除")
    try fm.removeItem(at: userFile)
    try store.save(restored, to: copy)
    let reopened = try PackageRepairSheet.open(copy, into: PackageStore())
    try expect(reopened?.project == project && reopened?.repaired == false, "正常文件不走修复分支")
    let alias = base.appendingPathComponent("已找回.STAGEGAME")
    if fm.fileExists(atPath: alias.path) {
        try reject("导出副本不能用大小写别名覆盖当前原件") { try store.export(restored, to: alias) }
    }

    var show = StageProject(assets: project.assets, backupAssetID: b.id)
    show.trackReplacementHistory = [TrackReplacementRecord(title: "旧伴奏", before: project.pages, after: [])]
    let showURL = base.appendingPathComponent("演出.stageshow")
    try store.save(show, to: showURL)
    try fm.removeItem(at: showURL.appendingPathComponent("Media"))
    let showStore = try PackageStore()
    do {
        _ = try showStore.open(showURL)
        throw StudioError.invalid("整目录缺失应识别为可修复")
    } catch let problem as PackageRepair {
        let found = try problem.searching(copy)
        let repaired = try showStore.open(showURL, repairing: found)
        try expect(repaired == show && repaired.pruned() == show, "从完整游戏包恢复全剧备用画面与换曲历史")
        try expect(!fm.fileExists(atPath: showURL.appendingPathComponent("Media").path), "恢复整个目录仍不改写原包")
    }
    let bad = base.appendingPathComponent("不完整.stageshow")
    var missingHistory = StageProject()
    missingHistory.trackReplacementHistory = [TrackReplacementRecord(title: "旧伴奏", before: project.pages, after: [])]
    try reject("换曲历史依赖不齐拒绝保存") { try store.save(missingHistory, to: bad) }
    try expect(!fm.fileExists(atPath: bad.path), "缺依赖未创建目标")
}
