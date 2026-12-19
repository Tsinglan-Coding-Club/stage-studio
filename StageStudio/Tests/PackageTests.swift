import Foundation

func runPackageTests() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("PackageTests-" + UUID().uuidString)
    try fm.createDirectory(at: base, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: base) }
    func rejects(_ message: String, _ body: () throws -> Void) throws {
        var rejected = false
        do { try body() } catch { rejected = true }
        try expect(rejected, message)
    }
    let source = base.appendingPathComponent("声音.wav")
    let bytes = Data([0, 1, 2, 3, 255])
    try bytes.write(to: source)
    let store = try PackageStore()
    let asset = try store.ingest(source)
    try expect(store.url(for: asset.id)?.pathExtension == "wav", "导入工作副本保留文件扩展名")
    let child = base.appendingPathComponent("原图 文件夹🌙")
    try fm.createDirectory(at:child,withIntermediateDirectories:false)
    let alias = base.appendingPathComponent("跳转")
    try fm.createSymbolicLink(at:alias,withDestinationURL:child)
    try bytes.write(to:child.appendingPathComponent("片段.wav"))
    try rejects("拒绝从中间目录符号链接穿透到真实素材") { _ = try store.ingest(alias.appendingPathComponent("片段.wav")) }
    try rejects("本地路径检查拒绝远端 URL") { try PackageStore.safeComponents(URL(string:"https://example.invalid/show")!) }
    try PackageStore.safeComponents(child.appendingPathComponent("未创建.stageshow"))
    try fm.removeItem(at: source)
    var project = StageProject()
    project.assets = [asset]
    let destination = base.appendingPathComponent("演出.stageshow")
    try store.save(project, to: destination)
    let opened = try PackageStore()
    let decoded = try opened.open(destination)
    try expect(opened.url(for: asset.id)?.pathExtension == "wav", "打开工作副本保留扩展名")
    try expect(decoded == project, "工程清单往返保持一致")
    try expect(tryData(opened.url(for: asset.id)) == bytes, "导入后删除原素材仍可保存并读取")
    project.title = "第二版"
    try opened.save(project, to: destination)
    let second = try PackageStore().open(destination)
    try expect(second.title == "第二版", "原子覆盖保存")
    try rejects("并发旧副本不得覆盖新保存") { try store.save(decoded, to: destination) }
    let exportCopy = base.appendingPathComponent("导出副本.stageshow")
    try opened.export(project, to: exportCopy)
    try Data([1, 2]).write(to: destination.appendingPathComponent(".DS_Store"))
    try opened.save(project, to: destination)
    try Data("external change".utf8).write(to: destination.appendingPathComponent("manifest.json"))
    try rejects("导出保留原工程的修改冲突检测") { try opened.save(project, to: destination) }
    try fm.removeItem(at: destination)
    try expect(tryData(opened.url(for: asset.id)) == bytes, "打开后的素材不依赖原工程路径")
    let exported = base.appendingPathComponent("迁移.stageshow")
    try opened.save(project, to: exported)
    let arbitrary = base.appendingPathComponent("普通目录.stageshow")
    try fm.createDirectory(at: arbitrary, withIntermediateDirectories: false)
    try bytes.write(to: arbitrary.appendingPathComponent("保留"))
    try rejects("不得替换任意目录") { try opened.save(project, to: arbitrary) }
    try expect(fm.fileExists(atPath: arbitrary.appendingPathComponent("保留").path), "失败不删除用户文件")
    let linked = base.appendingPathComponent("链接.stageshow")
    try fm.createSymbolicLink(at: linked, withDestinationURL: exported)
    try rejects("拒绝工程符号链接") { _ = try store.open(linked) }
    try rejects("拒绝保存到符号链接") { try store.save(project, to: linked) }
    let manifest = exported.appendingPathComponent("manifest.json")
    var invalid = project
    invalid.assets[0].path = "Media/../../outside"
    try JSONEncoder().encode(invalid).write(to: manifest)
    try rejects("拒绝素材路径越界") { _ = try store.open(exported) }
    invalid = project
    var duplicatePath = asset
    duplicatePath.id = UUID()
    invalid.assets.append(duplicatePath)
    try JSONEncoder().encode(invalid).write(to: manifest)
    try rejects("拒绝不同编号重复素材路径") { _ = try store.open(exported) }
    invalid = project; invalid.assets.append(asset)
    try JSONEncoder().encode(invalid).write(to: manifest)
    try rejects("拒绝重复素材编号") { _ = try store.open(exported) }
    try JSONEncoder().encode(project).write(to: manifest)
    let media = exported.appendingPathComponent(asset.path)
    try fm.removeItem(at: media)
    try fm.createSymbolicLink(at: media, withDestinationURL: manifest)
    try rejects("拒绝素材符号链接") { _ = try store.open(exported) }
    try fm.removeItem(at: media)
    try bytes.write(to: media)
    try Data([9]).write(to: media)
    try rejects("拒绝损坏素材") { _ = try store.open(exported) }
    try fm.removeItem(at: media)
    try rejects("拒绝缺失素材") { _ = try store.open(exported) }
    try Data("{ malformed".utf8).write(to: manifest)
    try rejects("拒绝损坏清单") { _ = try store.open(exported) }
    let imported = try PackageStore()
    let merged = try imported.mergeAssets(from: opened, assets: [asset])
    try expect(merged.count == 1 && merged[0].id == asset.id, "无冲突导入保留编号")
    var collision = asset
    collision.name = "另一份素材"
    let conflicts = try imported.mergeAssets(from: opened, assets: [collision])
    try expect(conflicts[0].id != asset.id, "冲突导入分配新编号")
    try expect(tryData(imported.url(for: conflicts[0].id)) == bytes, "冲突导入保留完整素材")
    let importDestination = base.appendingPathComponent("导入目标.stageshow")
    var importProject = StageProject()
    importProject.assets = merged
    try imported.save(importProject, to: importDestination)
    _ = try imported.mergeAssets(from: opened, assets: [collision])
    try imported.save(importProject, to: importDestination)
    try expect(fm.fileExists(atPath: importDestination.path), "导入素材不改变正常保存目标及修改戳")
    var game = StageProject()
    game.kind = .game
    game.acts[0].scenes[0].pages[0].game = GameDocument(typeID: "unknown-test", templateID: "custom", settings: .object(["preserved": .string("data")]))
    game.acts[0].scenes[0].pages[0].layers = [StageLayer(kind: .game, name: "游戏")]
    let gameURL = base.appendingPathComponent("独立.stagegame")
    try store.save(game, to: gameURL)
    let reopenedGame = try PackageStore().open(gameURL)
    try expect(reopenedGame == game, "独立游戏文件往返")
    try rejects("扩展名与工程类型须一致") { try store.save(game, to: base.appendingPathComponent("错误.stageshow")) }
    var badHash = project
    badHash.assets[0].sha256 = String(repeating: "a", count: 64)
    try rejects("保存前校验素材完整性") { try opened.save(badHash, to: base.appendingPathComponent("坏素材.stageshow")) }
    try expect(!fm.fileExists(atPath: base.appendingPathComponent("坏素材.stageshow").path), "失败保存不留下半个工程")
    let afterImport = base.appendingPathComponent("导入后.stageshow")
    try opened.save(project, to: afterImport)
    let final = try PackageStore().open(afterImport)
    try expect(final == project, "导出后仍可独立打开")
    try runOpaqueGameTests(in: base)
}

private func tryData(_ url: URL?) -> Data? {
    guard let url else { return nil }
    return try? Data(contentsOf: url)
}
