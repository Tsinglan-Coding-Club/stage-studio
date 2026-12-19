import AppKit
import SwiftUI

@MainActor func runDocumentTabTests() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let startup = try EditorStore.blank()
    startup.welcome = .startup
    startup.silent = true
    let tabs = StudioTabs(startup)
    tabs.askAboutDraft = { _ in false }
    tabs.askAboutDocument = { _ in false }
    defer { tabs.shutdown() }
    let showURL = root.appendingPathComponent("show.stageshow")
    let duplicateURL = root.appendingPathComponent("copy.stageshow")
    let gameURL = root.appendingPathComponent("game.stagegame")
    guard let a = try tabs.newDocument(example: true) else { throw StudioError.invalid("未打开示例") }
    try expect(tabs.documents.count == 1 && tabs.document === a && startup.tabs == nil, "首次创建替换欢迎占位，不留下空白标签")
    let original = a.project
    let game = original.pages[3]
    a.selectPage(game.id)
    try a.save(to: showURL)
    try a.exportGame(to: gameURL)
    try fm.copyItem(at: showURL, to: duplicateURL)
    a.renameProject("待保存")
    a.zoom = 1.3
    let selection = a.state
    let prior = a.undoTitle
    try expect(a.dirty && a.fileURL == showURL && a.silent, "文稿独立修改和排练选项")
    guard let b = try tabs.open(gameURL, allowRepair: false) else { throw StudioError.invalid("未打开独立游戏") }
    try expect(tabs.documents.count == 2 && tabs.focused === b && b.project.kind == .game && !b.dirty, "演出与独立游戏同时存在")
    try expect(a.assets !== b.assets && a.assets.store !== b.assets.store && a.recentProjects === b.recentProjects, "独立素材池，共用最近列表")
    b.renameProject("文稿 B")
    let restored = try tabs.open(showURL)
    try expect(restored === a && a.state == selection && a.zoom == 1.3 && a.undoTitle == prior && a.dirty, "重复打开不会重读覆盖未存盘版本")
    try expect(b.dirty && b.project.title == "文稿 B", "原游戏也保留编辑")
    a.undo()
    try expect(a.project == original && b.project.title == "文稿 B", "撤销严格属于一个标签")
    a.redo()
    try expect(a.state == selection && b.undoTitle != nil, "重做与另一个标签隔离")
    guard let clone = try tabs.open(duplicateURL, allowRepair: false) else { throw StudioError.invalid("另存副本未打开") }
    try expect(clone !== a && clone.project.id == a.project.id && clone.documentID != a.documentID && tabs.documents.count == 3,
               "项目 UUID 相同而路径不同仍然是两个文稿")
    var blocked = 0
    do { try clone.save(to: showURL) } catch { blocked += 1 }
    do { try clone.exportGame(to: gameURL) } catch { blocked += 1 }
    do { try tabs.protect(showURL.appendingPathComponent("inner.stageshow")) } catch { blocked += 1 }
    do { try tabs.protect(root) } catch { blocked += 1 }
    try expect(blocked == 4 && (try PackageStore().open(showURL)).title == original.title, "阻止另存、导出及嵌套写入其他标签的包")
    try expect(!tabs.openFiles([root.appendingPathComponent("missing.stageshow")]) && clone.issue != nil && tabs.documents.count == 3,
               "打开失败不改变已有标签或内容")
    clone.issue = nil
    clone.welcome = .returning
    clone.openFromWelcome(showURL)
    try expect(tabs.document === a && clone.welcome == nil && a.project.title == "待保存", "欢迎页激活已有文稿，保留未存稿")
    tabs.close(clone.documentID)
    try expect(tabs.documents.count == 2 && tabs.document === a, "后台关闭未编辑工程保留当前选中")
    tabs.cycle(1)
    try expect(tabs.document === b, "向后切换")
    tabs.cycle(1)
    try expect(tabs.document === a, "末尾下一个回到首文稿")
    a.activeSheet = .preferences
    tabs.activate(b.documentID)
    try expect(tabs.document === a && !tabs.canNavigate, "模态设备设置期间不切换文稿")
    a.activeSheet = nil
    a.startPlayback(.page)
    try expect(a.player != nil && !tabs.canNavigate, "预览持有窗口与设备")
    tabs.activate(b.documentID)
    tabs.close(a.documentID)
    try expect(tabs.focused === a && tabs.documents.count == 2, "播放中不允许切走、关闭标签")
    a.endPlayback()
    a.selectPage(original.pages[0].id)
    a.copySelection()
    tabs.activate(b.documentID)
    tabs.activate(a.documentID)
    guard let c = try tabs.newDocument() else { throw StudioError.invalid("新标签失败") }
    c.pasteSelection()
    try expect(c.project.pages.count == 2 && c.page.id != original.pages[0].id && !c.project.assets.isEmpty, "可从另一个文稿复制整页及素材")
    let portable = root.appendingPathComponent("paste.stageshow")
    try c.save(to: portable)
    try expect(try PackageStore().open(portable) == c.project, "跨文稿复制的页面可以独立重开")
    tabs.close(c.documentID)
    tabs.activate(a.documentID)
    a.selectPage(game.id)
    a.openGameTool(0)
    guard let score = tabs.activeTool else { throw StudioError.invalid("没有创建乐谱标签") }
    try expect(score.kind == .score && score.editor !== a && score.editor.activeSheet == .gameEditor && a.activeSheet == nil,
               "独立写谱草稿不占用文稿弹窗")
    let originalConfig = try game.game!.settings.read(RhythmConfig.self)
    let badText = "2? 保留输入"
    let recovery = try StudioToolTab.recoveryPage(game, config: originalConfig, player: 0, text: badText, nextText: "bogus-2")
    try expect(recovery.notes.contains(badText) && recovery.notes.contains("bogus-2") && recovery.notes.hasPrefix(game.notes),
               "无法解析的主乐句和接续文字完整保留在恢复副本，原有备注也在")
    let typed = try StudioToolTab.recoveryPage(game, config: originalConfig, player: 0, text: "2 2", nextText: "4 4 4 4")
    let typedSettings = try typed.game!.settings.read(RhythmConfig.self)
    try expect(typedSettings.players[0].phrase[0].count == 2 && typedSettings.players[0].nextPhrase[0].count == 4 &&
               typed.notes == game.notes, "可解析的文字分谱直接回写恢复稿")
    let backupRoot = root.appendingPathComponent("tool-backups")
    let checkpoint = try ToolRecovery(owner: a, source: game, kind: .score, root: backupRoot, debounceInterval: 0.01)
    score.recovery = checkpoint
    score.markDirty(true)
    score.checkpointScore(originalConfig, player: 0, text: badText, nextText: "bogus-2")
    tabs.activate(b.documentID)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.34))
    try checkpoint.flush()
    try checkpoint.close(keepBackup: true)
    let offers = try RecoveryStore.available(root: backupRoot)
    try expect(offers.count == 1 && offers[0].originalURL?.path == showURL.path, "离开草稿后仍提交待写的恢复点")
    let protected = try EditorRecovery.load(offers[0]).0
    try expect(protected.pages[3].notes == recovery.notes && protected.pages.count == original.pages.count && a.state == selection,
               "模拟重开恢复媒体和未提交分谱，原稿未变")
    try RecoveryStore.discard(offers[0])
    try expect(!score.editor.toolIsActive && tabs.activeTool == nil && tabs.hasUnsavedContent == b.dirty, "工具离开后失去焦点与输入")
    tabs.activate(a.documentID)
    a.openGameTool(1)
    try expect(tabs.activeTool === score && score.editor.scoreTool == 1 && tabs.tools.count == 1, "同一页重复进入不会创建或丢弃草稿")
    tabs.close(score.id)
    try expect(tabs.activeTool === score && score.dirty, "拒绝丢弃后仍在草稿页")
    tabs.activate(a.documentID)
    a.selectPage(original.pages[2].id)
    a.updatePage { $0.notes = "其他页的注释" }
    let beforeCommit = a.project
    let notesPageID = a.pageID
    var edited = game.game!
    var first = try edited.settings.read(RhythmConfig.self)
    first.windowMS += 1
    edited.settings = try .storing(first)
    score.gameToApply = edited
    tabs.activate(score.id)
    tabs.apply(score)
    try expect(tabs.tools.isEmpty && tabs.document === a && a.pageID == notesPageID, "从其他页返回原工具，应用不改变当前画布选择")
    try expect(try a.project.pages[3].game!.settings.read(RhythmConfig.self).windowMS == first.windowMS &&
               a.page.notes == "其他页的注释", "修改只进入最初目标页，保留其他页和文稿")
    a.undo()
    try expect(a.project == beforeCommit, "工具提交在原文稿只占一个撤销步骤")
    a.redo()
    a.selectPage(game.id)
    a.openGameTool()
    let conflict = tabs.activeTool!
    conflict.markDirty(true)
    tabs.activate(a.documentID)
    a.updatePage { $0.game!.settings = game.game!.settings }
    let conflictingOwner = a.project
    tabs.activate(conflict.id)
    first.windowMS += 2
    edited.settings = try .storing(first)
    conflict.gameToApply = edited
    tabs.apply(conflict)
    try expect(tabs.activeTool === conflict && conflict.editor.issue != nil && conflict.copyPage != nil &&
               a.project == conflictingOwner, "相同目标已有更新时保留草稿，严禁覆盖")
    conflict.editor.issue = nil
    tabs.copyDraft(conflict)
    let independent = tabs.document
    try expect(independent !== a && independent.dirty && independent.fileURL == nil && independent.assets !== a.assets &&
               independent.page.id == game.id && a.project == conflictingOwner, "冲突草稿可独立成新文稿")
    let recoveredURL = root.appendingPathComponent("conflict.stageshow")
    try independent.save(to: recoveredURL)
    try expect(try PackageStore().open(recoveredURL).pages[3].game!.settings.read(RhythmConfig.self).windowMS == first.windowMS,
               "冲突草稿副本存盘保留修改与媒体")
    tabs.close(independent.documentID)
    tabs.activate(a.documentID)
    try verifyProductionTabs(tabs, a, b)
    tabs.activate(a.documentID)
    a.renameProject("先拒绝，再取消")
    var order: [UUID] = []
    tabs.askAboutDocument = {
        order.append($0.documentID)
        if $0 === a { $0.discardOnReplacement = $0.documentID; return true }
        return false
    }
    try expect(!tabs.confirmAll() && order == [a.documentID,b.documentID] && a.discardOnReplacement == nil &&
               a.dirty && b.dirty && tabs.documents.count == 2, "退出在第二份取消，第一份也未被丢弃")
    tabs.askAboutDocument = { $0.discardOnReplacement = $0.documentID; return true }
    tabs.close(a.documentID)
    tabs.close(b.documentID)
    try expect(tabs.documents.count == 1 && tabs.document.welcome == .startup && !tabs.document.dirty && tabs.tools.isEmpty,
               "关闭最后文稿回欢迎页")
}

@MainActor private func verifyProductionTabs(_ tabs: StudioTabs, _ a: EditorStore, _ b: EditorStore) throws {
    a.selectPage(a.project.pages[0].id)
    a.openCaptionTracks()
    guard let captions = tabs.activeTool else { throw StudioError.invalid("字幕标签未打开") }
    var caption = CaptionDraft(model: captions.editor)
    caption.appendSubtitle()
    try caption.apply(to: captions.editor)
    captions.markDirty(true)
    tabs.activate(a.documentID)
    a.updatePage { $0.notes = "后写的备注" }
    ProductionTool.mixer.perform(in: a)
    guard let mixer = tabs.activeTool, mixer.kind == .mixer else { throw StudioError.invalid("混音台未打开") }
    var mix = MixerEdit(mixer.editor)
    mix.draft.perform(.master(0.6))
    try expect(mix.apply(to: mixer.editor), "混音草稿有效")
    tabs.apply(mixer)
    try expect(a.page.mixVolume == 0.6 && a.page.notes == "后写的备注" && !captions.editor.toolIsActive, "混音只合并本页音轨")
    tabs.activate(captions.id)
    tabs.apply(captions)
    try expect(a.page.subtitleTrack == caption.track && a.page.mixVolume == 0.6 && a.page.notes == "后写的备注", "字幕仅合并轨道")
    guard let layer = a.page.layers.first(where: { MotionPathSheet.canEdit($0) }) else { throw StudioError.invalid("缺少路径样本") }
    a.selectLayer(layer.id)
    ProductionTool.motionPath.perform(in: a)
    guard let path = tabs.activeTool, let edit = MotionPathEdit(model: path.editor) else { throw StudioError.invalid("路径标签未打开") }
    var motion = edit.initial
    motion.appendMove()
    try expect(edit.apply(motion, to: path.editor), "路径草稿记录")
    tabs.apply(path)
    try expect(a.layer?.keyframes == motion.layer.keyframes, "运动路径落入原层")
    a.openCaptionTracks()
    guard let second = tabs.activeTool else { throw StudioError.invalid("再次打开字幕失败") }
    second.markDirty(true)
    tabs.activate(b.documentID)
    tabs.close(a.documentID)
    try expect(tabs.activeTool === second && tabs.documents.count == 2, "关闭后台文稿优先保留未应用的草稿")
    tabs.askAboutDraft = { _ in true }
    tabs.close(second.id)
    try expect(tabs.document === a && tabs.tools.isEmpty, "确认放弃草稿不会关闭文稿")
}
