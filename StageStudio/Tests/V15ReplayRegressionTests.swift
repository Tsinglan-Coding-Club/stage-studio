import Foundation

@MainActor func runV15ReplayRegressionTests() throws {
    let editor = try EditorStore.example()
    let page = editor.project.pages[3]
    let config = try page.game!.settings.read(RhythmConfig.self)
    let simulation = try RhythmEngine(config: config, duration: 101)
    let start = max(0.40, simulation.tempoMap.firstBeat + 0.03)
    simulation.press(player: 0, at: start)
    let first = simulation.snapshot.players[0].targets.first { $0.requiresAttack }!.time
    var now = 100.0
    let transport = SilentTransport(clock: { now })
    let player = try ShowPlayer(project: editor.project, assets: editor.assets, start: page.id,
                                mode: .show, silent: true, automated: false,
                                factory: { transport }, clock: { now })
    defer { player.stop() }
    now = 100 + start; player.press(player: 0, hostTime: now)
    now += 0.06; player.tick()
    now = 100 + first + 0.02; player.press(player: 0, hostTime: now)
    now += 0.06; player.tick()
    let hits = player.log!.judgments.filter { $0.kind == "hit" && $0.player == 0 }
    try expect(hits.count == 1, "真实信号只记录一次命中，不再从展示文字重复解析")
    try expect(hits.first?.bar == 1 && hits.first?.trackBar == 3, "首个命中区分正式谱面第1小节和原曲第3小节")
    try expect(abs((hits.first?.errorMS ?? 999) - 20) < 0.001, "保留结构化信号中的完整误差")

    var cfg = RhythmConfig()
    cfg.bpm = 120; cfg.firstBeat = 0; cfg.playerCount = 1; cfg.bars = 3
    cfg.players = [RhythmPlayerConfig()]; cfg.maxMistakes = 0
    let engine = try RhythmEngine(config: cfg, duration: 30)
    let session = ClapSession(engine: engine, style: HotpotStyle())
    session.press(player: 0, at: 0.2)
    _ = session.drainSignals()
    let formal = engine.snapshot.formalStart!
    session.press(player: 0, at: formal - 0.02)
    let early = session.drainSignals().first { $0.name == "hit" }
    try expect(early?.bar == 1 && abs((early?.errorMS ?? 0) + 20) < 0.001,
               "提前命中正式段首音仍属于谱面第1小节")
    session.advance(to: formal + 2.3)
    let misses = session.drainSignals().filter { $0.name == "miss" }
    try expect(misses.contains { $0.bar == 1 } && misses.contains { $0.bar == 2 }, "漏拍按目标起音归入谱面小节")
    session.press(player: 0, at: formal + 2.50)
    session.press(player: 0, at: formal + 2.58)
    let extra = session.drainSignals().first { $0.name == "extra" }
    try expect(extra?.bar == 2 && extra?.errorMS == nil, "非命中输入按正式段位置记录且不伪造误差")

    var dense = cfg
    dense.players = [RhythmPlayerConfig(phrase: [Array(repeating: RhythmNote(), count: 3) + Array(repeating: RhythmNote(denominator: 64), count: 16)])]
    let denseEngine = try RhythmEngine(config: dense, duration: 30)
    let denseSession = ClapSession(engine: denseEngine, style: HotpotStyle())
    denseSession.press(player: 0, at: 0.2)
    _ = denseSession.drainSignals()
    let denseFormal = denseEngine.snapshot.formalStart!
    denseSession.advance(to: denseFormal + 2.08)
    let crossing = denseSession.drainSignals().last { $0.name == "miss" }
    try expect((crossing?.time ?? 0) > denseFormal + 2 && crossing?.bar == 1,
               "跨到下一小节才结算的漏拍仍归属前一小节")

    let tabs = StudioTabs(editor)
    editor.activeSheet = .postShowSummary
    editor.openReplayScore(pageIndex: 3, bar: 1, player: 0)
    try expect(tabs.activeTool == nil && editor.activeSheet == nil, "在关闭复盘面板后再打开分谱工具")
    editor.finishStudioSheet()
    let focus = tabs.activeTool?.editor.scoreReviewTarget
    try expect(editor.pageID == page.id && focus?.player == 0 && focus?.position(in: config)?.sourceBar == 0,
               "复盘点击能定位到目标页面、玩家和实际分谱首小节")
    cfg.players[0].joinBar = 2
    cfg.players[0].phrase = [[RhythmNote(denominator: 1)]]
    cfg.players[0].repeatPhrase = true
    cfg.players[0].repeatCount = 0
    cfg.simultaneousStart = false
    let loop = ScoreReviewTarget(player: 0, bar: 3)
    try expect(loop.position(in: cfg)?.sourceBar == 0, "复盘定位按加入小节和循环映射回原分谱")

    let log = PerformanceLog(project: editor.project, silent: true, start: 0)
    var reordered = editor.project
    reordered.acts.reverse()
    let resolved = log.currentPageIndex(for: 3, in: reordered)
    try expect(resolved.map { reordered.pages[$0].id } == page.id, "复盘按稳定页面ID解析重排后的页面")
    log.record("游戏事件", detail: "A  拍掌命中  +12.0 ms", at: 4, page: 3, time: first)
    try expect(log.judgments.first?.bar == nil && log.judgments.first?.trackBar == 3,
               "旧文字记录无法确定正式起点时不把原曲小节冒充谱面小节")
    log.recordJudgment(player: 2, kind: "miss", errorMS: nil, bar: 2, at: 5, page: 3, time: 5)
    log.recordJudgment(player: 1, kind: "extra", errorMS: nil, bar: 2, at: 6, page: 0, time: 6)
    let locations = PostShowAnalytics.problemLocations(log.judgments)
    try expect(locations.count == 2 && Set(locations.map(\.page)) == Set([0, 3]), "同号问题小节保留页面及玩家归属")
    let filtered = PostShowAnalytics.analyze(log, pageFilter: 3, playerFilter: 2)
    try expect(PostShowAnalytics.problemLocations(filtered.samples) == [.init(page: 3, bar: 2, player: 2)],
               "问题跳转遵守页面及玩家筛选")
}
