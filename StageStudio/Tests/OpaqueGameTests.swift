import Foundation

func runOpaqueGameTests(in base: URL) throws {
    let store = try PackageStore()
    func makeAsset(_ name: String) throws -> StudioAsset {
        let source = base.appendingPathComponent(name)
        try Data(name.utf8).write(to: source)
        return try store.ingest(source)
    }
    let nested = try makeAsset("轨迹.bin"), keyed = try makeAsset("帧.bin"), declared = try makeAsset("字库.bin")
    let future = try makeAsset("扩展.bin"), unrelated = try makeAsset("剧情.bin")
    let privateAssets = [nested, keyed, declared, future]
    let referenceIDs = Set(privateAssets.map(\.id))
    let noteID = UUID().uuidString
    let digits = "12345678901234567890123456789012345678901234567890123"
    let almostOne = "1." + String(repeating: "0", count: 50) + "1"
    let text = "说明 \"1e-200\" 与 " + unrelated.id.uuidString
    let config = JSONValue.object([
        "轨迹": .array([.string(nested.id.uuidString.lowercased()), .object([keyed.id.uuidString: .bool(true)])]),
        "音符": .string(noteID), "说明": .string(text),
        "0": .array([.string("BIG"), .string("SMALL"), .string("TINY"), .string("ROUND"), .null, .bool(false)])
    ])
    let game = GameDocument(typeID: "demo.disabled", templateID: "独立", settings: config,
                            typeVersion: 37, assetDependencies: [declared.id])
    let page = StagePage(name: "外部游戏", layers: [.init(kind: .game, name: "外部")], game: game)
    var project = StageProject(assets: privateAssets + [unrelated])
    project.acts[0].scenes[0].pages = [page, StagePage()]
    let show = base.appendingPathComponent("未安装.stageshow")
    try store.save(project, to: show)

    // 由外部类型产生的数字与新增字段，不能先经过本机 Decimal 或 JSONSerialization。
    let manifest = show.appendingPathComponent("manifest.json")
    let original = String(decoding: try Data(contentsOf: manifest), as: UTF8.self)
        .replacingOccurrences(of: "\"BIG\"", with: digits)
        .replacingOccurrences(of: "\"SMALL\"", with: "0." + digits)
        .replacingOccurrences(of: "\"TINY\"", with: "1e-200")
        .replacingOccurrences(of: "\"ROUND\"", with: almostOne)
        .replacingOccurrences(of: "\"settings\"", with: "\"专属\":{\"素材\":\"\(future.id.uuidString)\",\"值\":1e600},\"settings\"")
    try Data(original.utf8).write(to: manifest)
    let reopened = try PackageStore()
    var loaded = try reopened.open(show)
    let first = loaded.pages[0]
    guard case .object(let fields) = first.game?.settings, case .array(let numbers) = fields["0"] else {
        throw StudioError.invalid("未恢复专属数组")
    }
    try expect(numbers == [.verbatimNumber(digits), .verbatimNumber("0." + digits), .verbatimNumber("1e-200"),
                           .verbatimNumber(almostOne), .null, .bool(false)], "大数、小数、极小指数、空值和布尔值不互相转换")
    try expect(try numbers[2].read(Double.self) == 1e-200, "重新安装后可按类型原来的数字格式读取")
    try expect(first.game?.dataVersion == 37 && first.game?.typeID == game.typeID, "未安装类型保留类型编号和版本")
    try expect(loaded.assetIDs(for: first) == referenceIDs && loaded.unusedResources == [unrelated], "只有登记过的完整 UUID 和显式依赖视为私有素材")
    try expect(loaded.pruned().assets == privateAssets, "清理保留旧版私有配置、扩展字段和声明的依赖")
    let index = AssetReferences(loaded)
    try expect(privateAssets.allSatisfy { index[$0.id].count == 1 && !index[$0.id][0].editable && index[$0.id][0].id.page == first.id }, "私有依赖可定位、不可盲目替换")
    var refused = false
    do { _ = try loaded.removingResources([nested.id]) } catch { refused = true }
    try expect(refused, "禁止移除配置内引用的素材")
    var broken = loaded
    broken.assets.removeAll { $0.id == declared.id }
    refused = false
    do { try broken.validateStructure() } catch { refused = true }
    try expect(refused, "显式依赖缺失应阻止保存")
    var history = loaded
    history.acts[0].scenes[0].pages = [StagePage()]
    history.trackReplacementHistory = [.init(title: "原稿", before: [first], after: [])]
    try expect(history.pruned().assets == privateAssets && !AssetReferences(history)[nested.id].isEmpty, "仅换曲历史中的私有依赖也保留")

    let copy = first.copied()
    loaded.acts[0].scenes[0].pages.removeFirst()
    loaded.acts.append(.init(name: "第二幕", scenes: [.init(pages: [first, copy])]))
    loaded = loaded.pruned()
    try reopened.save(loaded, to: show)
    let saved = try PackageStore().open(show)
    try expect(saved == loaded && saved.pages[1].game == first.game && saved.pages[2].game == first.game
               && copy.id != first.id, "跨幕移动和复制后可无损存回")
    let template = try saved.standalone(page: copy)
    try expect(template.assets == privateAssets && template.pages[0].game == first.game, "独立模板包含全部私有依赖，不捎带无关素材")
    let file = base.appendingPathComponent("禁用.stagegame")
    try reopened.export(template, to: file)
    let raw = String(decoding: try Data(contentsOf: file.appendingPathComponent("manifest.json")), as: UTF8.self)
    for token in [digits + ",", "0." + digits + ",", "1e-200,", almostOne + ",", "1e600"] {
        try expect(raw.contains(token), "导出保留原始数字 " + token)
    }
    try expect(raw.contains("\"专属\"") && !raw.contains("\"extraFields\""), "未知扩展字段按原层级存回")
    let source = try PackageStore()
    let imported = try source.open(file)
    let destination = try PackageStore()
    var occupied = imported.assets
    for i in occupied.indices { occupied[i].name = "同编号的另一份素材" }
    _ = try destination.mergeAssets(from: source, assets: occupied)
    let merged = try destination.mergeAssets(from: source, assets: imported.assets)
    let map = Dictionary(uniqueKeysWithValues: zip(imported.assets, merged).map { ($0.id, $1.id) })
    let inserted = imported.pages[0].copied(remapping: map, standalone: true)
    var target = StageProject(assets: merged)
    target.acts[0].scenes[0].pages = [inserted]
    try expect(target.referencedAssets == Set(merged.map(\.id)) && target.referencedAssets.isDisjoint(with: referenceIDs), "冲突导入同步修改配置键、嵌套值、显式依赖和扩展字段")
    let newConfig = String(decoding: try OpaqueGameJSON.encode(inserted.game!.settings), as: UTF8.self)
    try expect(newConfig.contains(noteID) && newConfig.contains(unrelated.id.uuidString)
               && newConfig.contains(map[nested.id]!.uuidString.lowercased()), "改号不触碰谱音编号或说明文字")
    try expect(imported == template, "冲突导入后不串改独立模板")
    var invalid = target
    invalid.acts[0].scenes[0].pages[0].game?.settings = .verbatimNumber("1,2")
    refused = false
    do { _ = try OpaqueGameJSON.encode(invalid) } catch { refused = true }
    try expect(refused, "原样写入只接受单个合法 JSON 数字")

    let root = base.appendingPathComponent("私有数据恢复")
    let recovery = try RecoveryStore(root: root, debounceInterval: 60)
    recovery.schedule(target, assets: destination, originalURL: nil)
    try recovery.close()
    guard let candidate = try RecoveryStore.available(root: root).first else { throw StudioError.invalid("缺少恢复副本") }
    let recovered = try PackageStore()
    let restored = try recovered.open(candidate.packageURL)
    try expect(restored == target, "自动恢复保留改号后的私有素材和数值精度")
    for asset in merged {
        let data = try Data(contentsOf: recovered.url(for: asset.id)!)
        try expect(data == Data(asset.name.utf8), "恢复素材字节与原稿一致")
    }
}
