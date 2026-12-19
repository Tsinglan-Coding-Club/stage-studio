import AppKit
import Foundation

@MainActor func runV15WorkspaceTests() throws {
    // UX-01: StudioToolTab title separator & StudioTabs management
    let doc1 = try makeWorkspaceTestStore(title: "Show One", pageCount: 3)
    let doc2 = try makeWorkspaceTestStore(title: "Show Two", pageCount: 2)
    let doc3 = try makeWorkspaceTestStore(title: "Show Three", pageCount: 2)
    let tabs = StudioTabs(doc1)
    tabs.askAboutDraft = { _ in true }
    tabs.askAboutDocument = { _ in true }
    tabs.add(doc2)
    tabs.add(doc3)
    try expect(tabs.documents.count == 3, "新增三个文稿标签")

    tabs.reorderDocument(from: doc3.documentID, before: doc1.documentID)
    try expect(tabs.documents.map(\.documentID) == [doc3.documentID, doc1.documentID, doc2.documentID],
               "reorderDocument 可将第三份文稿拖到最前")
    tabs.reorderDocument(from: doc3.documentID, before: doc2.documentID)
    try expect(tabs.documents.map(\.documentID) == [doc1.documentID, doc3.documentID, doc2.documentID],
               "reorderDocument 可向后重排文稿顺序")

    tabs.activate(doc1.documentID)
    let tool = try StudioToolTab(owner: doc1, kind: .captions, workspace: 0)
    try expect(tool.title.contains(" · "), "StudioToolTab 标题使用 ' · ' 分隔符")
    try expect(tool.title == "01 · " + StudioToolKind.captions.title, "工具标签标题格式为 01 · 工具名")

    try tabs.edit(.captions, in: doc1)
    try expect(tabs.tools.count == 1 && tabs.activeTool != nil, "打开工具标签")
    tabs.activeTool?.markDirty(false)
    tabs.closeAppliedTools(for: doc1)
    try expect(tabs.tools.isEmpty && tabs.activeTool == nil, "closeAppliedTools 关闭已应用且无未存改动的工具标签")

    try tabs.edit(.captions, in: doc1)
    tabs.activeTool?.markDirty(true)
    tabs.closeAppliedTools(for: doc1)
    try expect(tabs.tools.count == 1, "closeAppliedTools 保留仍有未存草稿的工具标签")
    tabs.activeTool?.markDirty(false)
    tabs.closeAppliedTools(for: doc1)
    try expect(tabs.tools.isEmpty, "标为干净后可关闭工具标签")

    tabs.closeOtherDocuments(keeping: doc1)
    try expect(tabs.documents.count == 1 && tabs.documents[0] === doc1, "closeOtherDocuments 仅保留指定文稿")

    // UX-02: Navigator multi-select, move, duplicate, delete
    let navStore = try makeWorkspaceTestStore(title: "Nav Test", pageCount: 4)
    let p0 = navStore.project.pages[0].id
    let p1 = navStore.project.pages[1].id
    let p2 = navStore.project.pages[2].id
    let p3 = navStore.project.pages[3].id
    let sceneID = navStore.project.acts[0].scenes[0].id

    navStore.selectPage(p0)
    navStore.selectNavigatorPage(p2, modifiers: .shift)
    try expect(navStore.navigatorSelection == Set([p0, p1, p2]), "Shift 点击连续多选第 1–3 页")

    navStore.selectNavigatorPage(p3, modifiers: .command)
    try expect(navStore.navigatorSelection == Set([p0, p1, p2, p3]), "Command 点击追加选中第 4 页")
    navStore.selectNavigatorPage(p1, modifiers: .command)
    try expect(navStore.navigatorSelection == Set([p0, p2, p3]), "Command 再次点击取消选中第 2 页")

    navStore.movePages(Set([p2, p3]), to: sceneID, before: p0)
    try expect(navStore.project.pages.map(\.id) == [p2, p3, p0, p1], "movePages 批量移动页面并保持相对顺序")

    navStore.selectPage(p2)
    navStore.selectNavigatorPage(p3, modifiers: .shift)
    navStore.duplicateSelectedNavigatorPages()
    try expect(navStore.project.pages.count == 6, "duplicateSelectedNavigatorPages 批量复制所选 2 页")
    try expect(navStore.navigatorSelection.count == 2, "复制后选中新生成的 2 个副本")

    navStore.deleteSelectedNavigatorPages()
    try expect(navStore.project.pages.count == 4, "deleteSelectedNavigatorPages 批量删除所选 2 页")
    try expect(navStore.navigatorSelection.count == 1, "删除后恢复单页选择")

    let insertion = try makeWorkspaceTestStore(title: "Insert", pageCount: 1)
    let original = insertion.pageID
    insertion.selectPage(original)
    let inserted = StagePage(name: "New")
    insertion.appendPage(inserted)
    try expect(insertion.navigatorSelection == [inserted.id], "插入页成为导航器唯一选区")
    insertion.deleteSelectedNavigatorPages()
    try expect(insertion.project.pages.map(\.id) == [original], "导航器删除刚插入的页面，保留上一页")
    insertion.undo()
    try expect(insertion.pageID == inserted.id && insertion.navigatorSelection == [inserted.id], "撤销删除恢复新页选区")
    insertion.undo()
    try expect(insertion.pageID == original && insertion.navigatorSelection == [original], "撤销插入恢复原选区")
    insertion.redo()
    insertion.duplicateSelectedNavigatorPages()
    try expect(insertion.page.name.hasPrefix("New") && insertion.project.pages.count == 3, "重做后导航器复制新页")
    insertion.addScene(newAct: true)
    try expect(insertion.navigatorSelection == [insertion.pageID], "新幕场景与导航器选区同步")
    insertion.selectNavigatorPage(original, modifiers: .command)
    let multi = insertion.navigatorSelection
    insertion.appendPage(StagePage(name: "Another"))
    insertion.undo()
    try expect(insertion.navigatorSelection == multi && multi.count == 2, "撤销插入恢复显式多选")
    insertion.selectNavigatorPage(original, modifiers: .command)
    try expect(insertion.navigatorSelection == [insertion.pageID] && insertion.pageID != original,
               "取消多选中的当前页时，画布跟随剩余选区")

    // UX-03: StageGuideSettings persistence & originalAspectSize
    let suiteName = "StageStudio.Tests.Guides.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    var guides = StageGuideSettings()
    try expect(!guides.hasAny, "默认参考线设置 hasAny 为 false")
    guides.safeArea10 = true
    guides.ruleOfThirds = true
    guides.centerCrosshair = true
    guides.splitLayout = .leftThird
    guides.edgeMask = StageEdgeMask(enabled: true, left: 40, right: 5, top: -3, bottom: 10)
    try expect(guides.hasAny, "启用任意参考线后 hasAny 为 true")
    guides.save(to: defaults)
    let loadedGuides = StageGuideSettings.load(from: defaults)
    try expect(loadedGuides.safeArea10 && loadedGuides.ruleOfThirds && loadedGuides.centerCrosshair, "参考线开关往返持久化")
    try expect(loadedGuides.splitLayout == .leftThird, "同屏分区辅助线往返持久化")
    try expect(loadedGuides.edgeMask.left == 25 && loadedGuides.edgeMask.top == 0 && loadedGuides.edgeMask.right == 5 && loadedGuides.edgeMask.bottom == 10,
               "边缘遮挡百分比自动钳制到 0...25")

    // originalAspectSize with synthetic cropped image asset
    let imgStore = try makeWorkspaceTestStore(title: "Aspect Test", pageCount: 1)
    let tempImg = FileManager.default.temporaryDirectory.appendingPathComponent("v15-aspect-\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: tempImg) }
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 200,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 1600, bitsPerPixel: 32),
          let png = rep.representation(using: .png, properties: [:]) else {
        throw StudioError.invalid("无法生成测试 PNG")
    }
    try png.write(to: tempImg)
    let asset = try imgStore.assets.importFile(tempImg, as: .image)
    var imgLayer = StageLayer(kind: .image, name: "Ratio", assetID: asset.id, transform: StageTransform(x: 100, y: 100, width: 200, height: 200))
    imgLayer.crop = .init(left: 0.25, top: 0.1, right: 0.25, bottom: 0.1)
    imgStore.updatePage("add image") { $0.layers.append(imgLayer) }
    let aspect = imgStore.originalAspectSize(for: imgLayer)
    try expect(aspect != nil && abs((aspect!.width / aspect!.height) - (200.0 / 160.0)) < 0.01,
               "originalAspectSize 保留裁切后的原始像素比例")

    // UX-04: LayerGroup Codable, v1.4 JSON compatibility, group/ungroup, copied() remap, orphan cleanup
    var groupLayerA = StageLayer(kind: .text, name: "A")
    let groupLayerB = StageLayer(kind: .text, name: "B")
    let sampleGroup = LayerGroup(name: "前景组", collapsed: true)
    groupLayerA.groupID = sampleGroup.id
    let groupedPage = StagePage(name: "Grouped", layers: [groupLayerA, groupLayerB], layerGroups: [sampleGroup])
    let encodedPage = try JSONEncoder().encode(groupedPage)
    let decodedPage = try JSONDecoder().decode(StagePage.self, from: encodedPage)
    try expect(decodedPage.layerGroups == [sampleGroup] && decodedPage.layers[0].groupID == sampleGroup.id,
               "LayerGroup 与 Layer.groupID Codable 往返一致")

    // v1.4 JSON without layerGroups / groupID
    var rawDict = try JSONSerialization.jsonObject(with: encodedPage) as! [String: Any]
    rawDict.removeValue(forKey: "layerGroups")
    if var rawLayers = rawDict["layers"] as? [[String: Any]] {
        for i in rawLayers.indices { rawLayers[i].removeValue(forKey: "groupID") }
        rawDict["layers"] = rawLayers
    }
    let legacyData = try JSONSerialization.data(withJSONObject: rawDict)
    let legacyPage = try JSONDecoder().decode(StagePage.self, from: legacyData)
    try expect(legacyPage.layerGroups == nil && legacyPage.layers.allSatisfy { $0.groupID == nil },
               "v1.4 缺少 layerGroups/groupID 字段时仍可兼容解码")

    // copied() remaps group IDs cleanly
    let copiedPage = groupedPage.copied()
    let oldGID = sampleGroup.id
    let newGID = copiedPage.layerGroups?.first?.id
    try expect(newGID != nil && newGID != oldGID && copiedPage.layers[0].groupID == newGID,
               "StagePage.copied() 重映射编组 ID 且保持成员关联")

    // groupSelectedLayers / ungroupSelectedLayers / orphan cleanup on removeLayer
    let grpStore = try makeWorkspaceTestStore(title: "Group Ops", pageCount: 1)
    let l1 = StageLayer(kind: .text, name: "One")
    let l2 = StageLayer(kind: .text, name: "Two")
    grpStore.updatePage("add layers") { $0.layers = [l1, l2] }
    grpStore.selectLayer(l1.id)
    grpStore.groupSelectedLayers()
    try expect(grpStore.page.layerGroups?.count == 1, "groupSelectedLayers 创建新编组")
    let createdGID = grpStore.page.layerGroups![0].id
    try expect(grpStore.page.layers[0].groupID == createdGID && grpStore.page.layers[1].groupID == nil,
               "仅选中图层被纳入编组")
    grpStore.removeLayer(l1.id)
    try expect(grpStore.page.layerGroups == nil, "removeLayer 删除编组最后一个成员后自动清理空编组")

    grpStore.updatePage("restore") { $0.layers = [l1, l2] }
    grpStore.selectLayer(l1.id)
    grpStore.groupSelectedLayers()
    try expect(grpStore.page.layerGroups?.count == 1, "再次创建编组")
    grpStore.ungroupSelectedLayers()
    try expect(grpStore.page.layerGroups == nil && grpStore.page.layers.allSatisfy { $0.groupID == nil },
               "ungroupSelectedLayers 解散编组并清除 groupID")

    // UX-05: continueAcrossPages preflight warning & clean pass
    let wavURL = FileManager.default.temporaryDirectory.appendingPathComponent("v15-music-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: wavURL) }
    try makeSilentWAV(at: wavURL, duration: 1.0)
    let musicStore = try makeWorkspaceTestStore(title: "Continue Test", pageCount: 2)
    let musicAsset = try musicStore.assets.importFile(wavURL, as: .music)
    var continuedLayer = StageLayer(kind: .music, name: "BGM", assetID: musicAsset.id)
    continuedLayer.continueAcrossPages = true
    musicStore.edit("setup mismatch") { s in
        s.project.assets.append(musicAsset)
        s.project.acts[0].scenes[0].pages[1].layers = [continuedLayer]
    }
    let mismatchReport = PreflightReport.inspect(musicStore)
    try expect(mismatchReport.issues.contains { $0.message.contains("续播") || $0.message.lowercased().contains("continuation") },
               "上一页无同源音乐时 continueAcrossPages 触发预检警告")

    let firstMusic = StageLayer(kind: .music, name: "BGM", assetID: musicAsset.id)
    musicStore.edit("setup match") { s in
        s.project.acts[0].scenes[0].pages[0].layers = [firstMusic]
    }
    let matchedReport = PreflightReport.inspect(musicStore)
    try expect(!matchedReport.issues.contains { $0.message.contains("续播") || $0.message.lowercased().contains("continuation") },
               "上一页存在同源音乐时 continueAcrossPages 不再告警")

    // UX-06: TimelineBeatGrid.lines & nearestSnap
    var beatMusic = StageLayer(kind: .music, name: "120 BPM", start: 1.0)
    beatMusic.musicBPM = 120.0
    beatMusic.musicFirstBeat = 0.0
    let beatPage = StagePage(name: "Beat Page", layers: [beatMusic])
    let lines = TimelineBeatGrid.lines(for: beatPage, visibleStart: 1.0, visibleEnd: 3.1)
    // 120 BPM => 0.5s/beat: 1.0 (bar 1 beat 1), 1.5, 2.0, 2.5, 3.0 (bar 2 beat 1)
    try expect(lines.count == 5, "120 BPM 在 [1.0, 3.1] 区间产生 5 条拍点线")
    try expect(lines[0].isBarLine && lines[0].bar == 1 && abs(lines[0].time - 1.0) < 0.001, "首拍线在 pageTime=1.0s")
    try expect(lines[4].isBarLine && lines[4].bar == 2 && abs(lines[4].time - 3.0) < 0.001, "第 2 小节线在 pageTime=3.0s")

    let snapped = TimelineBeatGrid.nearestSnap(to: 1.47, in: beatPage, durations: [:], threshold: 0.08)
    try expect(snapped != nil && abs(snapped! - 1.5) < 0.001, "nearestSnap 吸附到最近拍点 1.5s")
    let missed = TimelineBeatGrid.nearestSnap(to: 1.25, in: beatPage, durations: [:], threshold: 0.05)
    try expect(missed == nil, "超过吸附阈值时 nearestSnap 返回 nil")
}

@MainActor private func makeWorkspaceTestStore(title: String, pageCount: Int) throws -> EditorStore {
    let pages = (1...max(1, pageCount)).map { StagePage(name: "Slide \($0)") }
    let scene = StageScene(name: "Scene 1", pages: pages)
    let act = ShowAct(name: "Act 1", scenes: [scene])
    let project = StageProject(title: title, acts: [act])
    return try EditorStore(project: project, assets: StudioAssets(store: PackageStore()))
}

private func makeSilentWAV(at url: URL, duration: Double, sampleRate: Int = 44100) throws {
    let frames = max(1, Int(duration * Double(sampleRate)))
    let dataSize = frames * 2
    var bytes = Data()
    func appendASCII(_ s: String) { bytes.append(contentsOf: s.utf8) }
    func appendU32(_ v: UInt32) { var le = v.littleEndian; withUnsafeBytes(of: &le) { bytes.append(contentsOf: $0) } }
    func appendU16(_ v: UInt16) { var le = v.littleEndian; withUnsafeBytes(of: &le) { bytes.append(contentsOf: $0) } }
    appendASCII("RIFF"); appendU32(UInt32(36 + dataSize)); appendASCII("WAVE")
    appendASCII("fmt "); appendU32(16); appendU16(1); appendU16(1)
    appendU32(UInt32(sampleRate)); appendU32(UInt32(sampleRate * 2)); appendU16(2); appendU16(16)
    appendASCII("data"); appendU32(UInt32(dataSize))
    bytes.append(Data(count: dataSize))
    try bytes.write(to: url, options: .atomic)
}
