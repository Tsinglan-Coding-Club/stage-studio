import AppKit
import AVFoundation

@MainActor func runResourceBrowserTests() throws {
    let fm = FileManager.default
    let scratch = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("ResourceBrowser-" + UUID().uuidString)
    try fm.createDirectory(at: scratch, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: scratch) }
    let editor = try EditorStore.blank()
    let original = editor.project
    let image = scratch.appendingPathComponent("夜色.svg")
    try fm.copyItem(at: StudioResources.artwork("overture"), to: image)
    let before = try Data(contentsOf: image)
    let broken = scratch.appendingPathComponent("损坏.wav")
    try Data("broken".utf8).write(to: broken)

    func tone(_ name: String, _ frames: AVAudioFrameCount) throws -> URL {
        let url = scratch.appendingPathComponent(name + ".wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let samples = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        samples.frameLength = frames
        for i in 0..<Int(frames) { samples.floatChannelData![0][i] = 0 }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: samples)
        return url
    }
    let first = try tone("长音", 48000), second = try tone("短音", 12000)
    let batch = try ResourceImport.read([image, broken, image, StudioResources.artwork("prologue"), first, second],
                                        into: editor.assets.store, existing: [])
    try expect(batch.records.count == 4 && batch.failures.count == 1 && batch.reused == 1, "批量导入隔离坏音频，内容相同只登记一次")
    let a = batch.records[0], b = batch.records[1], x = batch.records[2], y = batch.records[3]
    try expect(a.resourceKind == .image && x.resourceKind == .audio, "按媒体类型分类")
    editor.addLibraryResources(batch.records)
    try expect(editor.project.pruned().assets == batch.records && editor.page.layers.isEmpty, "独立入库不改变页面")
    editor.undo()
    try expect(editor.project == original, "整批入库一次撤销")
    editor.redo()
    let saved = scratch.appendingPathComponent("素材.stageshow")
    try editor.save(to: saved)
    let reloaded = try EditorStore.blank()
    try reloaded.open(saved)
    try expect(reloaded.project == editor.project && reloaded.assets.image(a.id) != nil, "未使用的素材随包保存并重开")
    let exported = scratch.appendingPathComponent("导出原图.svg")
    try reloaded.exportResource(a, to: exported)
    let exportedBytes = try Data(contentsOf: exported)
    try expect(exportedBytes == before && !reloaded.dirty, "导出原始 SVG 字节且不改变文档")
    var overwriteRefused = false
    do { try reloaded.exportResource(b, to: image) } catch { overwriteRefused = true }
    try expect(overwriteRefused, "拒绝覆盖已有文件")
    var packageRefused = false
    do { try reloaded.exportResource(b, to: saved.appendingPathComponent("污染.svg")) } catch { packageRefused = true }
    try expect(packageRefused, "拒绝写入工程包内部")
    try editor.insertResource(a, as: .image)
    let imageLayer = editor.page.layers[0]
    try expect(editor.layerID == imageLayer.id && imageLayer.assetID == a.id, "插入并选中原素材")
    try editor.insertResource(x, as: .sound)
    try expect(editor.layer?.kind == .sound && editor.layer?.assetID == x.id, "同一音频可作为音效插入")
    editor.undo()
    let action = GameAction(event: "hit", target: "sample", motion: .frames)
    let object = GameObject(id: "sample", name: "帧序列", pose: .full, frames: [a.id, a.id])
    let module = ClapGameModule()
    var game = try module.makeDocument(template: module.templates[0].id)
    game.visuals = GameVisuals(objects: [object], actions: [action])
    game.images["sample"] = a.id
    game.sounds["hit"] = x.id
    game.policies["failure"] = Settlement(screen: .picture, pictureID: a.id, audio: .switchMusic, musicID: x.id, resultSoundID: x.id)
    let page = StagePage(name: "互动", layers: [.init(kind: .game, name: "互动")], game: game)
    let snapshot = TrackReplacementRecord(title: "原伴奏", before: [page], after: [page])
    editor.editDocument("建立引用") {
        $0.acts[0].scenes[0].pages.append(page)
        $0.trackReplacementHistory = [snapshot]; $0.backupAssetID = a.id
    }
    let baseline = editor.project
    let index = AssetReferences(baseline)
    try expect(index[a.id].count == 8 && index[x.id].count == 5, "普通图层、游戏图层、帧、音效、结算、备用画面和历史均有记录")
    try expect(Set(index[a.id].map(\.id)).count == 8, "同图重复出现的引用有独立地址")
    try expect(index[a.id].filter { !$0.editable }.count == 2, "换曲快照只读")
    let frame = index[a.id].first { $0.id.site == .frame("sample", 1) }!
    try expect(frame.effects.first?.contains("播放帧序列") == true, "列出受影响动作")
    editor.locateResource(frame, action: action)
    try expect(editor.pageID == page.id && editor.gameObjectID == object.id && editor.gameActionID == action.id && editor.gameTab == 1, "定位到指定对象和动作")
    try editor.applyResourceToObject(b, objectID: object.id)
    try expect(editor.page.game?.images[object.id] == b.id && editor.page.game?.visuals?.objects[0].frames == [a.id, a.id], "替换所选游戏对象的图片不会重写帧序列")
    editor.undo()
    try expect(editor.project == baseline, "替换对象后撤销保留全部绑定")
    editor.locateResource(index[a.id].first { $0.id.site == .policy("failure", .picture) }!)
    try expect(editor.pageID == page.id && editor.resourceResult == .failure, "定位到引用素材的结算分支")
    editor.locateResource(index[a.id].first { $0.id.site == .layer(imageLayer.id) }!)
    try expect(editor.layerID == imageLayer.id && !editor.editingGame, "定位回普通页图层")
    func rejects(_ work: () throws -> StageProject) -> Bool {
        do { _ = try work(); return false } catch { return true }
    }
    try expect(rejects { try baseline.removingResources([a.id]) }, "在用素材不得删除")
    try expect(rejects { try baseline.replacingResource(a.id, with: x.id, at: [frame.id], duration: 1) }, "拒绝媒体类型不匹配")
    try expect(rejects { try baseline.replacingResource(a.id, with: b.id, at: Set(index[a.id].map(\.id)), duration: nil) }, "历史被勾选则整笔拒绝")
    let next = try baseline.replacingResource(a.id, with: b.id, at: [frame.id], duration: nil)
    try expect(next.pages[1].game?.visuals?.objects.first?.frames == [a.id, b.id] && next.pages[0] == baseline.pages[0], "只改第二帧")
    try expect(rejects { try next.replacingResource(a.id, with: b.id, at: [frame.id], duration: nil) }, "过期引用不得重写")
    let all = try baseline.replacingResource(a.id, with: b.id, at: Set(index[a.id].filter(\.editable).map(\.id)), duration: nil)
    try expect(all.backupAssetID == b.id && all.pages.allSatisfy { !$0.assetIDs.contains(a.id) }, "指定引用全部替换")
    try expect(all.trackReplacementHistory == [snapshot] && rejects { try all.removingResources([a.id]) }, "仅历史引用仍保护旧文件")
    try expect(Set(baseline.unusedResources.map(\.id)) == [b.id, y.id] && !all.unusedResources.contains(a), "批量清理排除历史引用")
    try expect(rejects { try baseline.removingResources([b.id, x.id]) }, "任一引用变化则整批拒绝")
    let clean = try baseline.removingResources([b.id, y.id])
    editor.editDocument("批量清理") { $0 = clean }
    try expect(editor.project.unusedResources.isEmpty && editor.project.assets.count == 2, "只清理未用素材")
    editor.undo()
    try expect(editor.project == baseline, "批量清理一次撤销")
    editor.editDocument("替换素材引用") { $0 = all }
    editor.undo()
    try expect(editor.project == baseline, "跨页替换只占一步撤销")
    let audio = try baseline.replacingResource(x.id, with: y.id, at: Set(index[x.id].filter(\.editable).map(\.id)), duration: 0.25)
    try expect(audio.pages[1].game?.sounds["hit"] == y.id && audio.pages[1].game?.policies["failure"]?.musicID == y.id
               && audio.pages[1].game?.policies["failure"]?.resultSoundID == y.id, "事件音和两种结算音独立重定向")
    var locked = baseline
    locked.acts[0].scenes[0].pages[0].layers[0].locked = true
    try expect(rejects { try locked.replacingResource(a.id, with: b.id, at: [.init(page: locked.pages[0].id, site: .layer(imageLayer.id))], duration: nil) }, "锁定后重新检查")
    var timed = baseline
    let music = StageLayer(kind: .music, name: "背景音乐", assetID: x.id)
    timed.acts[0].scenes[0].pages[0].layers.append(music)
    timed.acts[0].scenes[0].pages[0].advance = .musicPosition
    timed.acts[0].scenes[0].pages[0].advanceAt = 0.75
    try expect(rejects { try timed.replacingResource(x.id, with: y.id, at: [.init(page: timed.pages[0].id, site: .layer(music.id))], duration: 0.25) }, "保护隐式主音轨翻页标记")
    let deleted = try baseline.removingResources([b.id])
    editor.editDocument("删除素材") { $0 = deleted }
    try expect(!editor.project.referencedAssets.contains(b.id) && !editor.project.assets.contains(b), "安全移除未用素材")
    editor.undo()
    try expect(editor.project == baseline && editor.assets.image(b.id) != nil, "删除后撤销可取回文件")
    let after = try Data(contentsOf: image)
    try expect(before == after, "用户原始文件始终未被改写")
}
