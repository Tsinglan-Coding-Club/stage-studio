import AVFoundation
import Foundation

func runTrackReplacementTests() throws {
    try checkReplacementDraft()
    try checkVerifiedReplacement()
    var layer = StageLayer(kind: .music, name: "伴奏", assetID: UUID())
    var page = StagePage(name: "第二幕 / 返场", layers: [layer])
    let other = page.copied()
    var project = StageProject(acts: [ShowAct(scenes: [StageScene(pages: [page, other])])])
    try expect(TrackReplacementPlan.pages(in: project, pageID: page.id, layerID: layer.id, shared: false).count == 1, "默认仅当前引用")
    try expect(TrackReplacementPlan.pages(in: project, pageID: page.id, layerID: layer.id, shared: true).count == 2, "显式同步其他引用")
    layer.trimStart = 12
    try expect(TrackReplacementPlan.conflicts(page: page, layer: layer, duration: 10).contains { $0.contains("入点") }, "短曲明确报告页面入点")
    layer.trimStart = 0; layer.loop = true; layer.loopStart = 5; layer.loopEnd = 11
    try expect(TrackReplacementPlan.conflicts(page: page, layer: layer, duration: 10).contains { $0.contains("循环") }, "循环曲尾校验")
    page.advance = .musicPosition; page.advanceTrackID = layer.id; page.advanceAt = 20
    try expect(TrackReplacementPlan.conflicts(page: page, layer: layer, duration: 10).contains { $0.contains("翻页") }, "翻页标记曲尾校验")
    let record = TrackReplacementRecord(title: "新版", before: [page], after: [other])
    try expect(record.canRevert(in: project), "原样页面允许恢复")
    project.acts[0].scenes[0].pages[1].name = "已编辑"
    try expect(!record.canRevert(in: project), "不覆盖替换后的其他编辑")
    try expect(record.referencedAssets.contains(layer.assetID!), "历史保留原曲素材")
    let decoded = try JSONDecoder().decode(TrackReplacementRecord.self, from: JSONEncoder().encode(record))
    try expect(decoded == record, "历史可保存重开")
    let editor = try EditorStore.blank()
    editor.addLayer(StageLayer(kind: .music, name: "事务测试"))
    let unchanged = editor.project
    var changedPage = editor.page
    changedPage.layers[0].musicFirstBeat = 0.4
    let transaction = TrackReplacementRecord(title: "事务", before: [editor.page], after: [changedPage])
    editor.editDocument("替换音乐") { project in
        project[project.locate(changedPage.id)!] = changedPage
        project.trackReplacementHistory = [transaction]
    }
    try expect(editor.project != unchanged && editor.undoTitle == "替换音乐", "替换和历史同一次事务")
    editor.undo()
    try expect(editor.project == unchanged, "一次撤销完整恢复引用、首拍和历史")
    let bad = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
    try Data("broken".utf8).write(to: bad)
    defer { try? FileManager.default.removeItem(at: bad) }
    do { _ = try TrackReplacementCandidate.read(bad); throw StudioError.invalid("损坏音频意外解码") }
    catch { try expect((try? TrackReplacementCandidate.read(bad)) == nil, "损坏音频拒绝产生候选") }
}

private func checkReplacementDraft() throws {
    let asset = UUID()
    let selected = StageLayer(kind: .music, name: "伴奏", assetID: asset)
    let effect = StageLayer(kind: .sound, name: "音效", assetID: asset)
    var game = try ClapGameModule().makeDocument(template: "relay")
    game.policies["success"] = Settlement(timing: .musicMarker, markerTime: 100)
    let page = StagePage(name: "原页", layers: [selected, effect], game: game)
    var shared = selected.copied()
    shared.loop = true; shared.loopStart = 8; shared.loopEnd = 48
    shared.musicFirstBeat = 3.2
    let second = StagePage(name: "续播", layers: [shared], advance: .musicPosition, advanceAt: 65)
    let sounds = StagePage(name: "提示音", layers: [effect.copied()])
    let project = StageProject(acts: [ShowAct(scenes: [StageScene(pages: [page, second, sounds])])])
    let pages = TrackReplacementPlan.pages(in: project, pageID: page.id, layerID: selected.id, shared: true)
    try expect(pages == [page, second], "共享换曲只列出音乐引用，不误改同源音效")
    var draft = TrackReplacementDraft(page: page, layer: selected)
    draft.shared = true; draft.firstBeat = 0.85
    let newID = UUID()
    let after = try draft.revised(page, selected: selected, assetID: newID)
    try expect(after.layers[0].assetID == newID && after.layers[1] == effect, "同页只更新选定的音乐引用")
    let config = try after.game!.settings.read(RhythmConfig.self)
    let before = try game.settings.read(RhythmConfig.self)
    try expect(config.firstBeat == 0.85 && config.players == before.players && config.tempoPoints == before.tempoPoints, "同曲换版本保留分谱、入场与变速点")
    let other = try draft.revised(second, selected: selected, assetID: newID)
    shared.assetID = newID
    try expect(other.layers == [shared], "共享换曲保留副本自身首拍、循环及音轨属性")
    let issues = draft.issues(pages: pages, selected: selected, duration: 30)
    try expect(issues.contains { $0.pageID == second.id && $0.layerID == shared.id && $0.message.contains("翻页") }, "未指定翻页轨时按页面默认音乐检查，附定位编号")
    try expect(issues.contains { $0.pageID == page.id && $0.message.contains("结算") }, "保留结算标记并明确越界")
    try expect(issues.contains { $0.pageID == page.id && $0.message.contains("17") }, "短曲定位第 17 小节加入的玩家")
    try expect(issues.contains { $0.pageID == second.id && $0.message.contains("循环") }, "共享音轨独立检查循环")
    var locked = second
    locked.layers[0].locked = true
    try expect(draft.issues(pages: [locked], selected: selected, duration: 120).contains { $0.message.contains("锁定") }, "共享替换不能绕过锁定")
    draft.mode = .rebuild; draft.tempo?.points = []; draft.tempo?.bpm = 120
    draft.tempo?.points = [RhythmTempoPoint(beat: 32, bpm: 150)]
    draft.firstBeat = 0.4
    try expect(draft.tempo?.capacity(duration: 18, firstBeat: 0.4, rebuilding: true) == 7, "容量按速度图积分，扣除启动及预备小节")
    let fresh = try draft.revised(page, selected: selected, assetID: newID)
    let blank = try fresh.game!.settings.read(RhythmConfig.self)
    try expect(blank.players.flatMap(\.phrase).joined().allSatisfy(\.isRest) && blank.players.map(\.joinBar) == before.players.map(\.joinBar), "重写清空谱面并保留加入小节")
    try expect(blank.bpm == 120 && blank.tempoPoints == draft.tempo?.points && blank.firstBeat == 0.4, "应用草稿的速度图与首拍")
    var trimmed = selected
    trimmed.trimStart = 3
    var loop = TrackReplacementDraft(page: page, layer: trimmed)
    loop.loop = true
    try expect(loop.loopStart == 3 && loop.loopEnd == nil, "默认循环在入点和真实曲尾之间")
    loop.loopStart = 2
    try expect(loop.issues(pages: [StagePage(layers: [trimmed])], selected: trimmed, duration: 12).contains { $0.message.contains("入点") }, "入点前的循环不可应用")
}

private func checkVerifiedReplacement() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("钢琴.wav")
    func write(_ level: Float) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1)!
        let audio = try AVAudioFile(forWriting: file, settings: format.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8000)!
        buffer.frameLength = 8000
        for i in 0..<8000 { buffer.floatChannelData![0][i] = i < 4000 ? 0 : level }
        try audio.write(from: buffer)
    }
    try write(0.5)
    let track = try TrackReplacementCandidate.read(file)
    try expect(track.duration == 1 && track.peaks.first == 0 && track.peaks.last == 0.5, "从解码采样生成波形和时长")
    let store = try PackageStore()
    let original = try track.copyVerified(to: store)
    try write(-0.5)
    let reversed = try TrackReplacementCandidate.read(file)
    try expect(reversed.peaks == track.peaks && reversed.sha256 != track.sha256, "反相音频的时长和波峰相同但内容不同")
    try expect((try? track.copyVerified(to: store)) == nil, "源文件在预览后被替换时禁止提交")
    let updated = try reversed.copyVerified(to: store)
    try FileManager.default.removeItem(at: file)
    let old = StagePage(layers: [StageLayer(kind: .music, name: "伴奏", assetID: original.id)])
    var new = old
    new.layers[0].assetID = updated.id
    new.layers[0].musicFirstBeat = 0.25
    let history = TrackReplacementRecord(title: updated.name, before: [old], after: [new])
    let project = StageProject(acts: [ShowAct(scenes: [StageScene(pages: [new])])], assets: [original, updated], trackReplacementHistory: [history])
    let package = folder.appendingPathComponent("换曲.stageshow")
    try store.save(project, to: package)
    let moved = try PackageStore()
    let opened = try moved.open(package)
    try expect(opened.trackReplacementHistory?.first?.canRevert(in: opened) == true, "离线重开后可恢复原版本与首拍")
    let restored = try TrackReplacementCandidate.read(moved.url(for: original.id)!)
    try expect(restored.sha256 == track.sha256 && moved.url(for: updated.id) != nil, "两版素材独立于外部源文件")
}
