import AppKit
import SwiftUI

@MainActor func runStudioProductionTests() throws {
    let lang = StudioLanguage.current
    defer { StudioLanguage.current = lang }
    let fm = FileManager.default
    let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("Showtools-" + UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    for english in [false, true] {
        StudioLanguage.current = english ? .english : .chinese
        let editor = try EditorStore.blank()
        editor.welcome = .startup
        editor.silent = true
        try expect(!editor.canOpenEditorTool, "欢迎页不允许隐藏编辑或放映")
        editor.startRehearsal()
        try expect(editor.player == nil && editor.activeSheet == nil, "欢迎页放映入口关闭")
        try editor.newSparksShow(english: english)
        let original = editor.project
        let pages = original.pages
        try expect(pages.count == 5 && original.acts.count == 2 && editor.welcome == nil, "从欢迎页载入两幕五页创作示例")
        try expect(!editor.dirty && editor.fileURL == nil && editor.undoTitle == nil, "示例是未命名的独立副本")
        try expect(pages[0].musicLayer?.assetID == pages[1].musicLayer?.assetID && pages[0].musicLayer?.id != pages[1].musicLayer?.id,
                   "续播同曲但每页独立编号")
        try expect(original.design?.masters.count == 1 && original.design?.textStyles.count == 2 &&
                   pages.filter { $0.masterID != nil }.count == 4, "四页共享母版与两种文字样式")
        try expect(pages[1].transition == .magicMove && pages[1].subtitleTrack?.items.count == 3 && pages[1].stageCues?.count == 2, "字幕、提示和神奇移动")
        try expect(pages[1].layers.filter { $0.kind.isAudio }.count == 3 && pages[1].layers.contains { $0.keyframes.last?.path != nil }, "曲线路径与多轨")
        try expect(pages[2].layers.contains { $0.beatMotion?.accent == true } && pages[2].musicLayer?.musicBPM == 140, "节拍跟随主轨")
        try expect(pages[3].difficultyCount == 3 && pages[3].difficultyWarnings(duration: 101).isEmpty, "游戏含三版有效分谱")
        try expect(ClapGameModule().cueLanguage(in: pages[3].game!) == (english ? .english : .chinese), "示例的观众语言独立")
        try expect(PlaybackPlan.concerns(in: original, assets: editor.assets).isEmpty, "示例可以播放")
        editor.refreshPreflight()
        try expect(editor.preflight.errors.isEmpty, "示例预检没有阻断项")
        let dest = root.appendingPathComponent(original.title + ".stageshow")
        try editor.save(to: dest)
        try expect(editor.project == original && editor.recentProjects.entries.first?.title == original.title, "保存不丢母版专用素材并进入最近项目")
        try editor.open(dest)
        try expect(editor.project == original && editor.fileURL == dest, "全部新字段跨包保存重开")
        try verifySparksRun(editor)
        try verifyProductionTools(editor)
        try verifyShowClipboard(editor, folder: root)
        let oldDocument = editor.documentID
        let independent = root.appendingPathComponent(original.title + ".stagegame")
        editor.selectPage(pages[3].id)
        try editor.exportGame(to: independent)
        try editor.open(independent)
        try expect(editor.documentID != oldDocument && editor.page.difficultyCount == 3, "独立游戏保留全部难度版本")
        try expect(editor.project.design == nil && editor.page.subtitleTrack == nil && editor.page.stageCues == nil, "独立游戏不泄露演出设置")
        try expect(ProductionTool.difficulties.unavailable(in: editor) == nil && ProductionTool.captions.unavailable(in: editor) != nil, "独立游戏可以管理难度，不能编辑全剧字幕")
    }
}

@MainActor private func verifySparksRun(_ model: EditorStore) throws {
    var tick = 195.0
    let show = model.project
    let player = try ShowPlayer(project: show, assets: model.assets, start: show.pages[0].id,
                                 mode: .show, silent: true, automated: false,
                                 factory: { SilentTransport(clock: {tick}) }, clock: {tick})
    defer { player.stop() }
    let cue = show.pages[0].layers.first { $0.animationTrigger?.kind == .manual }!.id
    func hidden() -> Bool { player.currentSlideFrame().page.layers.first { $0.id == cue }?.hidden ?? true }
    try expect(player.nextAnimationStep == 1 && hidden(), "问句等候手动触发")
    tick += 2.5; player.tick(); player.advanceAnimation()
    try expect(!hidden() && player.nextAnimationStep == nil && player.index == 0, "N 只触发本页动画")
    tick += 5.5; player.tick(); player.next()
    tick += 0.65; player.tick()
    try expect(player.index == 1 && player.frame().magicMove != nil && player.programKind() == .transition, "跨页配对并插值")
    tick += 3; player.tick()
    let reveal = player.currentSlideFrame().page
    try expect(reveal.subtitleTrack?.active(at: player.time).count == 1 && reveal.stageCueStatus(at: player.time).current?.kind == .cast,
               "同刻字幕和演员提示各自出现")
    let trigger = show.pages[1].layers.first { $0.animationTrigger?.kind == .stageCue }!.id
    try expect(reveal.layers.contains { $0.id == trigger && !$0.hidden }, "提示触发的星光按时显示")
    tick += 5.6; player.tick(); player.next()
    tick += 0.4; player.tick()
    let beat = player.currentSlideFrame().page.layers.first { $0.magicKey == "brass" }!
    try expect(beat.beatRenderScale > 1.01 && player.page.layers.first { $0.id == beat.id }?.beatRenderScale == 1, "首拍驱动只改变输出，保留原对象")
    tick += 8.8; player.tick(); player.next()
    try expect(player.playerCount == 3 && player.page.difficultyCount == 3 && player.error == nil, "使用当前难度进入三人互动")
    tick += 0.82; player.press(player: 0, hostTime: tick); player.tick()
    tick += 4; player.tick(); player.toggleBlackout()
    try expect(player.frame().blackout && !player.currentSlideFrame().blackout && player.currentSlideFrame().drawGame != nil, "互动期间可同时监看黑场与游戏")
    player.next()
    try expect(player.index == 4 && player.programKind() == .blackout && player.currentSlideFrame().page.id == show.pages[4].id, "遮幕切入尾声")
    player.toggleBlackout()
    tick += 3; player.tick()
    try expect(player.programKind() == .slide && player.frame().page.masterID == nil && player.frame().page.layers.first?.locked == true, "恢复后显示带母版的尾声")
}

@MainActor private func verifyProductionTools(_ model: EditorStore) throws {
    let saved = model.project
    let pages = saved.pages
    let index = StudioCommandIndex(model)
    for tool in ProductionTool.allCases {
        try expect(index.commands.contains { $0.id == "production." + tool.id }, "检索覆盖 \(tool.id)")
        try expect(NSImage(systemSymbolName: tool.label.icon, accessibilityDescription: nil) != nil, "系统图标存在 \(tool.label.icon)")
    }
    let last = pages[0].layers.last { $0.kind == .text }!
    model.selectLayer(last.id)
    ProductionTool.welcome.perform(in: model)
    try expect(model.welcome == .returning && model.layerID == last.id, "返回欢迎页不卸载当前文稿")
    model.resumeFromWelcome()
    try expect(model.pageID == pages[0].id && model.welcome == nil, "恢复原选区")
    let stage = StudioCommandIndex(model)
    let open = stage.commands.first { $0.id == "production.motionPath" }!
    let pair = Set(pages[0].layers.filter { $0.kind == .text }.map(\.id))
    model.selectLayers(pair, primary: last.id)
    stage.perform(open, in: model)
    try expect(model.activeSheet == nil, "增加选区后不执行迟到的单选命令")
    model.selectPage(pages[1].id)
    model.selectLayer(pages[1].layers.first { !$0.keyframes.isEmpty }!.id)
    for (tool, desired) in [(ProductionTool.masters, EditorSheet.masters), (.captions,.captions), (.mixer,.mixer),
                              (.motionPath,.motionPath), (.animationTrigger,.animationTrigger), (.motionPresets,.motionPresets),
                              (.findReplace,.findReplace), (.versionHistory,.versionHistory), (.workspaceLayouts,.workspaceLayouts)] {
        tool.perform(in: model)
        try expect(model.activeSheet == desired, "正常打开\(tool.title)")
        model.activeSheet = nil; model.finishStudioSheet()
    }
    model.selectPage(pages[2].id)
    ProductionTool.beatAnalysis.perform(in: model)
    guard let target = SlideBeatTarget(model) else { throw StudioError.invalid("找不到分析目标") }
    try expect(model.activeSheet == .beatAnalysis && target.apply(to: model, bpm: 140.002, first: 0.401), "普通页采用分析的 BPM 和首拍")
    try expect(model.page.musicLayer?.musicBPM == 140.002 && model.page.musicLayer?.musicFirstBeat == 0.401, "分析写入当前音乐")
    try expect(!target.apply(to: model, bpm: 74, first: 0), "迟到的分析结果不覆盖后续修改")
    model.activeSheet = nil; model.undo()
    try expect(model.project == saved, "采用分析可以一次撤销")
    model.selectPage(pages[3].id)
    ProductionTool.difficulties.perform(in: model)
    try expect(model.activeSheet == .difficulties, "游戏页打开难度")
    model.activeSheet = nil
    ProductionTool.beatAnalysis.perform(in: model)
    try expect(model.activeSheet == .gameEditor && model.scoreTool == ScoreEditor.beatAnalysisTool, "游戏从写谱工具采用节拍，不另立时间轴")
    model.activeSheet = nil
}

@MainActor private func verifyShowClipboard(_ model: EditorStore, folder: URL) throws {
    let pages = model.project.pages
    model.selectPage(pages[3].id)
    model.updatePage {
        $0.game?.policies[GameResult.success.rawValue] = Settlement(action: .jump, destination: pages[4].id)
        $0.game?.policies[GameResult.failure.rawValue] = Settlement(action: .retry, exhaustedAction: .jump, exhaustedDestination: pages[2].id)
        $0.game?.policies[GameResult.aborted.rawValue] = Settlement(action: .jump, destination: pages[3].id)
    }
    model.selectLayer(nil)
    let current = model.project
    model.copySelection(); model.pasteSelection()
    try expect(model.project.pages.count == 6 && model.page.id != pages[3].id, "粘贴页面产生新副本")
    let policies = model.page.game?.policies
    try expect(policies?[GameResult.success.rawValue]?.destination == pages[4].id, "同剧粘贴保留外部跳转")
    try expect(policies?[GameResult.failure.rawValue]?.exhaustedDestination == pages[2].id, "同剧粘贴保留重试用尽跳转")
    try expect(policies?[GameResult.aborted.rawValue]?.destination == model.page.id, "自跳指向新副本")
    let target = folder.appendingPathComponent("Copy-" + model.project.title + ".stageshow")
    try model.save(to: target)
    try expect(try PackageStore().open(target) == model.project, "跳转与难度副本保存重开")
    model.undo()
    try expect(model.project == current, "一次撤销粘贴")
    model.undo()
    try expect(model.project.pages == pages, "撤销临时结算配置")
    model.selectPage(pages[1].id)
    model.copySelection(); model.pasteSelection()
    let pasted = model.page
    let newCue = pasted.stageCues!.first!.id
    try expect(newCue != pages[1].stageCues!.first!.id && pasted.layers.contains { $0.animationTrigger?.cueID == newCue },
               "复制舞台提示时重接所有触发器")
    try expect(pasted.masterID == pages[1].masterID && pasted.subtitleTrack?.items.first?.id != pages[1].subtitleTrack?.items.first?.id,
               "复制页仍引用同一母版，字幕分别可改")
    model.undo()
}

@MainActor func checkRelease12(at base: URL) throws {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    for name in ["主音归来.stageshow", "The Return of the Tonic.stageshow", "节奏火锅.stagegame", "Hot Pot Rhythm.stagegame"] {
        let source = base.appendingPathComponent(name)
        let manifest = source.appendingPathComponent("manifest.json")
        let before = try Data(contentsOf: manifest)
        let editor = try EditorStore.blank()
        try editor.open(source)
        let old = editor.project
        try expect(old.design == nil && old.pages.allSatisfy { $0.subtitleTrack == nil && $0.difficultySet == nil },
                   "1.2 文稿不自动写入本版专有字段")
        try expect(PlaybackPlan.concerns(in: old, assets: editor.assets).isEmpty, "1.2 可放映 \(name)")
        if old.kind == .show {
            editor.updatePage {
                $0.stageCues = [.init(time: 1, text: "Standby")]
                $0.subtitleTrack = .init(items: [.init(text: "Encore")])
                $0.transition = .magicMove
            }
        } else {
            var draft = try DifficultyDraft(page: editor.page, duration: editor.assets.musicDuration(on: editor.page))
            try draft.add(.beginner)
            let updated = try draft.result()
            editor.updatePage { $0 = updated }
        }
        let copy = root.appendingPathComponent(name)
        try editor.save(to: copy)
        try expect(try PackageStore().open(copy) == editor.project, "1.2 样本加入 1.3 功能并保存重开 \(name)")
        editor.undo()
        try expect(editor.project == old, "撤销回到 1.2 原样")
        try expect(try Data(contentsOf: manifest) == before, "1.2 原包未改变")
    }
}
