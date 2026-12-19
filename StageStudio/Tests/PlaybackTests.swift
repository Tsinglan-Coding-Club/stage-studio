import Foundation

func runPlaybackTests() throws {
    var queue = PlaybackInputQueue()
    queue.reset(at: 0)
    try expect(queue.enqueue(player: 1, hostTime: 10.02, elapsed: 0.02), "接收较新事件")
    try expect(queue.enqueue(player: 0, hostTime: 10.01, elapsed: 0.01), "水位之前允许乱序到达")
    try expect(queue.drain(through: 0.015).map(\.player) == [0], "主机时间排序且保留未来事件")
    try expect(!queue.enqueue(player: 0, hostTime: 10.01, elapsed: 0.01), "结清水位拒绝延迟输入")
    try expect(queue.drain(through: 0.02).map(\.player) == [1], "事件仅派发一次")
    queue.reset(at: 2)
    try expect(queue.drain(through: 2).isEmpty, "重置清空上一轮事件")
    var p = StagePage()
    let id = UUID()
    p.layers = [StageLayer(kind: .music, name: "配乐", assetID: id, start: 3, trimStart: 1)]
    var flow = PageFlow(page: p, sourceDuration: 10)
    try expect(flow.tick(at: 100) == nil, "默认手动翻页")
    p.advance = .time; p.advanceAt = 3
    flow = PageFlow(page: p, sourceDuration: 10)
    try expect(flow.tick(at: 2.99) == nil, "时间未到")
    try expect(flow.tick(at: 3) == .next && flow.tick(at: 3) == nil, "只有一次自动转场")
    p.advance = .musicPosition
    flow = PageFlow(page: p, sourceDuration: 10)
    try expect(flow.tick(at: 4.99) == nil && flow.tick(at: 5) == .next, "音乐位置包含延后开始与裁切")
    p.advance = .musicEnd
    flow = PageFlow(page: p, sourceDuration: 10)
    try expect(flow.tick(at: 11.99) == nil && flow.tick(at: 12) == .next, "音乐结束触发")
    p.layers[0].loop = true
    flow = PageFlow(page: p, sourceDuration: 10)
    try expect(flow.tick(at: 999) == nil && flow.musicTime(at: 13) == 2, "无限等候循环")
    p.layers[0].duration = 22
    flow = PageFlow(page: p, sourceDuration: 10)
    try expect(flow.tick(at: 25) == .next, "有界音乐循环结束")
    p.game = try StarGameModule().makeDocument(template: "constellation")
    p.advance = .gameResult
    for result in GameResult.allCases {
        p.game?.policies[result.rawValue] = Settlement(screen: .black, audio: .stop, timing: .delay, delay: 2, action: .jump, destination: id)
        flow = PageFlow(page: p, sourceDuration: 10)
        try expect(flow.settle(result, at: 3) && !flow.settle(.success, at: 4), "结算互斥 \(result)")
        flow.manualOverride = true
        try expect(flow.tick(at: 6) == nil, "手动接管取消自动推进 \(result)")
        try expect(flow.tick(at: 6, forceResult: true) == .jump(id) && flow.tick(at: 7) == nil, "人工执行结算 \(result)")
    }
    let editor = try EditorStore.example()
    var project = editor.project
    let gameLocation = project.locate(project.pages[3].id)!
    project[gameLocation].game?.policies[GameResult.success.rawValue] = Settlement(timing: .delay, delay: 3, action: .next)
    project[gameLocation].game?.policies[GameResult.failure.rawValue] = Settlement(timing: .delay, delay: 3, action: .next)
    let pages = project.pages
    var now = 100.0
    var latest = SilentTransport()
    func factory() -> PlaybackTransport {
        latest = SilentTransport(clock: { now })
        return latest
    }
    let session = try ShowPlayer(project: project, assets: editor.assets, start: pages[0].id, mode: .show, silent: true, automated: false, factory: factory, clock: { now })
    now += 12; session.tick()
    try expect(session.time == 12 && session.index == 0, "页时钟独立于帧率")
    session.togglePause(); now += 5; session.tick()
    try expect(session.time == 12 && session.paused, "暂停不推进")
    session.toggleBlackout(); try expect(session.frame().blackout && !session.frame(curtain: false).blackout, "遮幕不清空当前画面")
    session.togglePause(); session.next()
    try expect(session.index == 1 && session.time == 0 && session.blackout && session.frame().previous != nil, "转场保留遮幕且从零开始")
    session.toggleBlackout(); now += 2; session.tick()
    try expect(session.frame().previous == nil, "转场完成释放旧帧")
    session.jump(pages[3].id)
    try expect(session.time == 0 && session.presentation?.status == "等待拍掌", "进游戏从零播放")
    let initial = latest
    session.press(player: 0, hostTime: now - 1)
    try expect(initial.loggedEffects.isEmpty, "拒绝旧页输入")
    now += 0.6; session.press(player: 0, hostTime: now); session.tick()
    try expect(initial.loggedEffects == ["press"], "游戏输入一次即响应，启动不计分")
    session.togglePause(); session.press(player: 0, hostTime: now); now += 2; session.tick()
    try expect(initial.loggedEffects.count == 1, "暂停输入不发声")
    session.togglePause(); now += 10; session.tick()
    session.retry(); try expect(!initial.isPlaying && session.time == 0, "重试取消旧时钟和音效")
    session.abort()
    try expect(session.flow.outcome?.result == .aborted, "人工中止独立策略")
    now += 5; session.tick()
    try expect(session.index == 3, "中止后人工接管")
    session.retry(); now += 102; session.tick()
    try expect(session.flow.outcome?.result == .unstarted, "未开局完整曲尾")
    session.retry(); now += 0.7; session.press(player: 1, hostTime: now); session.tick()
    now += 24; session.tick()
    try expect(session.flow.outcome?.result == .failure, "无正式输入时失败")
    now += 3.1; session.tick()
    try expect(session.index == 4, "结算后自动返回剧情")
    now += 0.001; session.back(); let gameStart = now
    let config = try pages[3].game!.settings.read(RhythmConfig.self)
    let model = try RhythmEngine(config: config, duration: 101)
    model.press(player: 0, at: 0.6)
    now = gameStart + 0.6; session.press(player: 0, hostTime: now); session.tick()
    var planned: [(Double, Int)] = []
    for (pi, player) in model.snapshot.players.enumerated() {
        for target in player.targets where target.requiresAttack { planned.append((target.time, pi)) }
    }
    for (t, person) in planned.sorted(by: { $0.0 < $1.0 }) {
        now = gameStart + t; session.press(player: person, hostTime: now); session.tick()
    }
    now = gameStart + model.snapshot.endTime! + 0.25; session.tick()
    try expect(session.flow.outcome?.result == .success, "三人独立分谱完整音乐时钟成功")
    session.toggleManual(); now += 4; session.tick()
    try expect(session.index == 3, "自动翻页可随时接管")
    session.next(); session.stop(); now += 10; session.tick()
    try expect(session.stopped && !latest.isPlaying && session.index == 4, "退出后旧任务不执行")
    let star = StarGameModule()
    let (starPage, _) = try ExampleShow.makeGame(star, template: star.templates[0], assets: editor.assets)
    let starProject = StageProject(acts: [ShowAct(scenes: [StageScene(pages: [starPage])])])
    let independent = try ShowPlayer(project: starProject, assets: editor.assets, start: starPage.id, mode: .page, silent: true, automated: false, factory: factory, clock: { now })
    for _ in 0..<5 { now += 0.25; independent.press(player: 0, hostTime: now); independent.tick() }
    now += 0.25; independent.tick()
    try expect(independent.flow.outcome?.result == .success && latest.loggedEffects.isEmpty, "无音乐游戏不依赖火锅、伴奏或拍掌音")
    independent.stop()

    let queued = try ShowPlayer(project: project, assets: editor.assets, start: pages[3].id,
                                mode: .page, silent: true, automated: false, factory: factory, clock: { now })
    let queuedDeck = latest
    now += 0.6
    queued.press(player: 0, hostTime: now)
    try expect(queuedDeck.loggedEffects == ["press"], "排队判定之前立即播放拍掌声")
    queued.togglePause()
    try expect(queued.presentation?.status != "等待拍掌", "暂停前结清已接收输入")
    now += 1
    queued.togglePause()
    queued.press(player: 0, hostTime: now - 0.5)
    try expect(queuedDeck.loggedEffects.count == 1, "暂停区间事件恢复后仍拒绝")
    now += 0.1; queued.tick()
    queued.press(player: 0, hostTime: now - 0.05)
    try expect(queuedDeck.loggedEffects.count == 1, "已结清水位之前输入不发假响应音")
    now += 0.01; queued.press(player: 0, hostTime: now)
    queued.retry()
    let retriedDeck = latest
    now += 0.1; queued.tick()
    try expect(queued.presentation?.status == "等待拍掌" && retriedDeck.loggedEffects.isEmpty,
               "重试丢弃尚未派发的旧轮事件")
    retriedDeck.lastError = "测试断连"
    queued.tick()
    try expect(queued.paused && queued.error != nil, "媒体故障暂停输入")
    queued.press(player: 0, hostTime: now)
    try expect(retriedDeck.loggedEffects.isEmpty, "故障时拍掌静默")
    queued.recover(); retriedDeck.lastError = nil
    now += 0.1; queued.tick()
    try expect(!queued.paused && queued.error == nil, "恢复重建输入边界")
    queued.stop()

    var loopPage = pages[3]
    let musicIndex = loopPage.layers.firstIndex { $0.kind == .music }!
    loopPage.layers[musicIndex].loop = true
    var loopProject = project
    loopProject.acts = [ShowAct(scenes: [StageScene(pages: [loopPage])])]
    let looping = try ShowPlayer(project: loopProject, assets: editor.assets, start: loopPage.id,
                                mode: .page, silent: true, automated: false, factory: factory, clock: { now })
    let loopStart = now
    let duration = looping.musicLength!
    now = loopStart + duration + 0.005; looping.tick()
    looping.press(player: 0, hostTime: loopStart + duration - 0.005)
    try expect(latest.loggedEffects == ["press"], "循环边界以内尚未结清的尾部输入可接收")
    now += 0.04; looping.tick()
    try expect(looping.flow.outcome == nil && looping.presentation?.status == "等待拍掌",
               "按水位结清尾部再建立新循环，不误结算未开局")
    looping.press(player: 0, hostTime: loopStart + duration - 0.005)
    try expect(latest.loggedEffects.count == 1, "跨循环旧输入不进入新一轮")
    try expect(looping.musicStatus?.looping == true && looping.musicStatus?.remaining.isInfinite == true,
               "无限循环的真实读数显示循环状态与无限剩余")
    looping.stop()
    loopPage.layers[musicIndex].loopCount = 1
    loopProject.acts = [ShowAct(scenes: [StageScene(pages: [loopPage])])]
    let finiteLoop = try ShowPlayer(project: loopProject, assets: editor.assets, start: loopPage.id,
                                   mode: .page, silent: true, automated: false, factory: factory, clock: { now })
    now += duration + 0.03; finiteLoop.tick()
    try expect(finiteLoop.flow.outcome?.result == .unstarted, "有限循环自然结束后结算未开局，不建立无声新一圈")
    finiteLoop.stop()

    var autoPages = [StagePage(), StagePage(), StagePage()]
    for i in autoPages.indices { autoPages[i].advance = .time; autoPages[i].advanceAt = 0 }
    let autoProject = StageProject(acts: [ShowAct(scenes: [StageScene(pages: autoPages)])])
    let transitions = try ShowPlayer(project: autoProject, assets: editor.assets, start: autoPages[0].id,
                                     mode: .show, silent: true, automated: false, factory: factory, clock: { now })
    transitions.next(); transitions.tick()
    try expect(transitions.index == 1, "同一主机时刻人工切页后自动计时不再切页")
    now += 0.01; transitions.tick()
    try expect(transitions.index == 2, "下一主机时刻新页自动策略恢复")
    transitions.back()
    try expect(transitions.index == 2, "同一主机时刻自动切页后不接受第二次转场")
    now += 0.01; transitions.back()
    try expect(transitions.index == 1, "下一时刻仍可人工恢复上一页")
    transitions.stop()
    try runExpandedPlaybackPolicyTests(editor: editor)
}


private func runExpandedPlaybackPolicyTests(editor: EditorStore) throws {
    let legacy = try JSONDecoder().decode(Settlement.self, from: Data("{\"screen\":\"score\",\"action\":\"retry\"}".utf8))
    try expect(legacy.action == .retry && legacy.retryLimit == 3 && legacy.fadeDuration == 1.25,
               "旧结算文档补全新增字段且整页重播语义不变")
    var policy = Settlement(screen: .picture, audio: .switchMusic, timing: .musicMarker, action: .endShow)
    policy.fadeDuration = 4; policy.markerTime = 9; policy.retryLimit = 2
    let decodedPolicy = try JSONDecoder().decode(Settlement.self, from: JSONEncoder().encode(policy))
    try expect(decodedPolicy == policy,
               "完整结算字段往返保存")
    let module = StarGameModule()
    var (page, _) = try ExampleShow.makeGame(module, template: module.templates[0], assets: editor.assets)
    page.game?.policies = [:]
    var flow = PageFlow(page: page, sourceDuration: nil)
    flow.settle(.success, at: 1)
    try expect(flow.outcome?.policy == .liveDefault && flow.tick(at: 100) == nil,
               "正式演出无覆盖时锁定结果并等待操作员")
    flow = PageFlow(page: page, sourceDuration: nil, independent: true)
    flow.settle(.success, at: 1); flow.receiveResultClap()
    try expect(flow.tick(at: 2) == .retryRound && flow.tick(at: 2) == nil,
               "独立试玩默认下一次拍掌只重开一轮")
    page.game?.policies[GameResult.success.rawValue] = Settlement(timing: .delay, delay: 3, action: .next)
    flow = PageFlow(page: page, sourceDuration: nil)
    flow.settle(.success, at: 10)
    try expect(flow.tick(at: 12.999) == nil && flow.tick(at: 13) == .next, "成功展示三秒才下一页")
    flow = PageFlow(page: page, sourceDuration: nil); flow.settle(.success, at: 10)
    flow.manualOverride = true; flow.manualOverride = false
    try expect(flow.tick(at: 100) == nil && flow.tick(at: 101, forceResult: true) == .next,
               "接管后恢复自动不补执行过期指令，人工执行仍可用")
    flow = PageFlow(page: page, sourceDuration: nil); flow.settle(.success, at: 10)
    flow.manualOverride = true; _ = flow.tick(at: 11)
    flow.manualOverride = false; flow.resumeAutomatic(at: 11)
    try expect(!flow.automaticCancelled && flow.tick(at: 12) == nil && flow.tick(at: 13) == .next,
               "恢复自动时重新武装尚未到期条件")
    flow = PageFlow(page: page, sourceDuration: nil); flow.settle(.success, at: 10)
    flow.manualOverride = true; _ = flow.tick(at: 14)
    flow.manualOverride = false; flow.resumeAutomatic(at: 14)
    try expect(flow.automaticCancelled && flow.tick(at: 15) == nil, "接管期间已到期的条件取消而不补触发")
    flow.manualOverride = true; flow.manualOverride = false; flow.resumeAutomatic(at: 16)
    try expect(flow.automaticCancelled, "反复接管不会恢复已经过期的动作")
    let target = UUID()
    page.game?.policies[GameResult.failure.rawValue] = Settlement(timing: .musicEnd, action: .jump, destination: target)
    flow = PageFlow(page: page, sourceDuration: 20); flow.settle(.failure, at: 1)
    try expect(flow.tick(at: 2, musicEnded: false) == nil && flow.tick(at: 3, musicEnded: true) == .jump(target),
               "指定音乐自然结束才跳转且自然结束事实可保留")
    page.game?.policies[GameResult.success.rawValue] = Settlement(timing: .musicMarker, action: .next, markerTime: 8)
    flow = PageFlow(page: page, sourceDuration: nil); flow.settle(.success, at: 1)
    try expect(flow.tick(at: 2, musicPosition: 7.9) == nil && flow.tick(at: 3, musicPosition: 8) == .next,
               "结果按指定音乐标记执行")
    flow = PageFlow(page: page, sourceDuration: nil); flow.settle(.success, at: 1)
    flow.manualOverride = true; _ = flow.tick(at: 2, musicPosition: 9)
    flow.manualOverride = false; flow.resumeAutomatic(at: 3, musicPosition: 1)
    try expect(flow.automaticCancelled, "接管期间音乐标记已经经过，循环回绕也不补触发")
    page.game?.policies[GameResult.success.rawValue] = Settlement(timing: .nextClap, action: .retryRound)
    flow = PageFlow(page: page, sourceDuration: nil); flow.settle(.success, at: 1)
    flow.manualOverride = true; _ = flow.tick(at: 100)
    flow.manualOverride = false; flow.resumeAutomatic(at: 100)
    flow.receiveResultClap()
    try expect(!flow.automaticCancelled && flow.tick(at: 101) == .retryRound, "下一次拍掌是未来条件，恢复后重新武装")
    page.game?.policies[GameResult.success.rawValue] = Settlement(timing: .immediate, action: .hold, allowClapRestart: true)
    flow = PageFlow(page: page, sourceDuration: nil); flow.settle(.success, at: 1)
    try expect(flow.tick(at: 1) == .hold && flow.acceptsResultClap, "结果停留后可独立允许拍掌再开")
    flow.receiveResultClap()
    try expect(flow.tick(at: 2) == .retryRound, "保留结果后的拍掌只触发重开一次")

    var now = 1000.0
    var latest = SilentTransport(clock: { now })
    func make(_ page: StagePage, mode: ShowMode = .show) throws -> ShowPlayer {
        var project = editor.project
        project.acts = [ShowAct(scenes: [StageScene(pages: [page, StagePage()])])]
        project.backupAssetID = nil  // 单独验证未配置备用图时的黑场分支。
        return try ShowPlayer(project: project, assets: editor.assets, start: page.id, mode: mode,
                              silent: true, automated: false, factory: {
                                  latest = SilentTransport(clock: { now }); return latest
                              }, clock: { now })
    }
    page.game?.policies = [:]
    let live = try make(page)
    now += 1; live.abort(); now += 1; live.tick()
    try expect(live.flow.outcome?.result == .aborted && live.index == 0 && !live.canReceive,
               "现场默认锁定结果，不因拍掌误重开")
    live.toggleBackup()
    try expect(live.backupVisible && live.frame().blackout && !live.frame(curtain: false).blackout,
               "备用画面仅替换观众输出，控制台保持原画面")
    live.toggleBlackout(); live.toggleBackup()
    try expect(live.frame().blackout && !live.frame(curtain: false).blackout, "备用与紧急遮幕互相独立")
    live.stop()

    let independent = try make(page, mode: .page)
    now += 25; independent.abort()
    let originalTime = latest.elapsed
    now += 0.1; independent.press(player: 0, hostTime: now)
    try expect(independent.flow.outcome == nil && independent.time >= originalTime && independent.presentation?.score == "1 ★",
               "独立试玩拍掌保留时钟重开，触发拍仅启动一次且无音乐游戏能重试")
    independent.stop()

    page.game?.policies[GameResult.aborted.rawValue] = Settlement(audio: .fade, timing: .immediate, action: .retry,
                                                                fadeDuration: 2.5, retryLimit: 2, exhaustedAction: .endShow)
    let bounded = try make(page)
    var ended = 0; bounded.onEndShow = { ended += 1 }
    for attempt in 0..<3 {
        now += 0.1; bounded.abort()
        try expect(bounded.automaticRetriesRemaining == max(0, 2-attempt)
                   && bounded.pendingDecision == (attempt < 2 ? .retry : .endShow), "控制台显示重试用尽后的真实分支")
        try expect(latest.musicGains.last?.0 == 0 && latest.musicGains.last?.1 == 2.5, "失败淡出采用配置时长")
        now += 0.1; bounded.tick()
    }
    try expect(bounded.stopped && ended == 1 && bounded.generation == 3, "自动整页重试达到上限后仅结束一次")
    bounded.tick(); try expect(ended == 1, "退出后的时钟不能重复结束演出")

    let audioID = editor.project.pages[3].musicLayer!.assetID!
    page.game?.policies[GameResult.aborted.rawValue] = Settlement(audio: .switchMusic, timing: .manual, action: .hold,
                                                                musicID: audioID, musicVolume: 0.4, resultSoundID: audioID, resultVolume: 0.3)
    let sounding = try make(page)
    sounding.togglePause()
    try expect(!sounding.canAbortRound, "暂停期间不能中止并触发结果声")
    sounding.abort()
    try expect(sounding.flow.outcome == nil && latest.loggedEffects.isEmpty && sounding.paused,
               "即便旧的确认动作在暂停后到达，也不会换曲或播放中止声")
    sounding.togglePause()
    try expect(sounding.canAbortRound, "解除暂停后允许中止本轮")
    sounding.abort()
    try expect(latest.loggedEffects.count == 2 && latest.loggedEffects[0].hasPrefix("music:") && latest.loggedEffects[1].hasPrefix("result:"),
               "结算音乐与独立结果音效各执行一次")
    sounding.tick(); try expect(latest.loggedEffects.count == 2, "后续帧不重播结果音效")
    now += 0.5; sounding.tick()
    let actualMusic = sounding.musicStatus
    try expect(actualMusic?.switched == true && actualMusic?.playing == true
               && abs((actualMusic?.position ?? 0)-0.5) < 1e-8
               && actualMusic?.title == editor.project.assets.first(where: { $0.id == audioID })?.name,
               "结算换曲查询返回真实曲名、位置和播放状态")
    try expect(abs((actualMusic?.gain ?? 0)-0.4) < 1e-8
               && abs((actualMusic?.remaining ?? 0)-((actualMusic?.duration ?? 0)-0.5)) < 1e-8,
               "结算换曲的实际音量、总长和剩余时长可核对")
    sounding.togglePause(); now += 1
    try expect(sounding.musicStatus?.playing == false && sounding.musicStatus?.position == actualMusic?.position,
               "真实音轨读数在暂停时冻结")
    sounding.recover()
    try expect(sounding.paused && !sounding.mediaRecoveryRequired && sounding.status.contains("普通暂停"),
               "恢复媒体按钮不会误解除普通暂停")
    sounding.togglePause()
    latest.lastError = "测试设备中断"
    sounding.togglePause()
    try expect(sounding.mediaRecoveryRequired && sounding.error != nil && sounding.paused,
               "普通暂停按钮遇到媒体故障时明确进入恢复状态")
    sounding.recover()
    try expect(!sounding.mediaRecoveryRequired && !sounding.paused && sounding.status.contains("媒体已恢复"),
               "仅显式媒体恢复清除粘滞故障")
    sounding.stop()

    page.game?.policies[GameResult.aborted.rawValue] = Settlement(timing: .immediate, action: .jump, destination: target)
    let simulated = try make(page, mode: .page)
    simulated.abort(); now += 0.1; simulated.tick()
    try expect(simulated.index == 0 && simulated.error == nil && simulated.status.hasPrefix("预定动作"),
               "独立试玩只显示剧中跳转预定动作，不操作真实演出")
    simulated.stop()

    var musicPage = editor.project.pages[3]
    musicPage.game?.policies = [:]
    musicPage.game?.policies[GameResult.unstarted.rawValue] = Settlement(timing: .manual, action: .hold, startupTimeout: 0.2)
    let timed = try make(musicPage)
    now += 0.3; timed.tick()
    try expect(timed.flow.outcome?.result == .unstarted, "启动超时与正常失败分开结算")
    timed.retry(); now += 5; timed.retryRound()
    let retainedTime = timed.time
    try expect(retainedTime >= 5 && timed.presentation?.waitingForStart == true, "本轮重试保留原曲位置并清空加入状态")
    now += 0.01; timed.press(player: 0, hostTime: now)
    now += 0.03; timed.tick()
    try expect(timed.flow.outcome == nil && timed.presentation?.waitingForStart == false, "本轮重试重新走启动和预备")
    now += 0.01; timed.replayPage()
    try expect(timed.time == 0 && timed.presentation?.waitingForStart == true, "整页重播恢复文件零秒")
    timed.stop()

    musicPage.game?.policies[GameResult.unstarted.rawValue] = Settlement(timing: .immediate, action: .next, startupTimeout: 0.2)
    let overridden = try make(musicPage)
    overridden.toggleManual()
    now += 1
    overridden.retryRound()
    try expect(overridden.flow.manualOverride && overridden.index == 0, "本轮重试保持手动接管")
    now += 0.3
    overridden.tick()
    try expect(overridden.index == 0 && overridden.flow.outcome?.result == .unstarted && overridden.pendingDecision == nil,
               "接管中的新一轮正常结算，不按未开局策略自动切页")
    overridden.toggleManual()
    now += 0.1
    overridden.tick()
    try expect(overridden.index == 0 && overridden.flow.automaticCancelled, "恢复自动不补触发重试期间过期的动作")
    overridden.toggleManual()
    overridden.replayPage()
    try expect(overridden.flow.manualOverride && overridden.time == 0, "同页从头重播也保留手动接管")
    now += 0.3
    overridden.tick()
    try expect(overridden.index == 0, "同页重播后到期的动作仍等待操作员")
    overridden.next()
    try expect(overridden.index == 1 && !overridden.flow.manualOverride, "人工进入另一页后使用新页的独立推进条件")
    overridden.stop()

    musicPage.game?.policies[GameResult.unstarted.rawValue] = Settlement(timing: .manual, action: .hold)
    musicPage.game?.policies[GameResult.unstarted.rawValue]?.startupTimeout = 0
    let late = try make(musicPage)
    now += late.musicLength! - 0.1
    late.press(player: 0, hostTime: now)
    now += 0.03; late.tick()
    try expect(late.flow.outcome?.result == .unstarted, "曲尾余量不足的启动进入未能开局策略")
    late.stop()

    var ordinary = editor.project.pages[3]
    ordinary.game = nil; ordinary.layers.removeAll { $0.kind == .game }
    ordinary.advance = .manual; ordinary.transition = .cut
    var following = ordinary.copied()
    let followingMusic = following.layers.firstIndex { $0.kind == .music }!
    following.layers[followingMusic].continueAcrossPages = true
    following.layers[followingMusic].trimStart = 1
    var continuingProject = editor.project
    continuingProject.acts = [ShowAct(scenes: [StageScene(pages: [ordinary, following])])]
    let continuing = try ShowPlayer(project: continuingProject, assets: editor.assets, start: ordinary.id,
                                   mode: .show, silent: true, automated: false,
                                   factory: { latest = SilentTransport(clock: { now }); return latest }, clock: { now })
    let oldTitle = continuing.project.title
    continuingProject.title = "草稿已改"
    now += 2.5; continuing.tick(); continuing.next()
    try expect(continuing.time == 0 && abs((continuing.musicTime ?? 0)-2.5) < 1e-8,
               "相邻普通页同曲续播保持音乐位置并重置页时钟")
    try expect(continuing.project.title == oldTitle, "锁定演出快照不跟随草稿修改")
    now += 1; continuing.tick()
    try expect(abs((continuing.musicTime ?? 0)-3.5) < 1e-8, "续播之后音乐与新页时钟各自正确")
    continuing.stop()
    let direct = try ShowPlayer(project: continuingProject, assets: editor.assets, start: following.id,
                               mode: .show, silent: true, automated: false,
                               factory: { latest = SilentTransport(clock: { now }); return latest }, clock: { now })
    try expect(direct.time == 0 && direct.musicTime == 1, "直接进入续播页使用保存入点")
    direct.stop()

    musicPage.game?.typeVersion = 999
    do {
        _ = try PlaybackPlan(page: musicPage, assets: editor.assets)
        try expect(false, "较新游戏数据版本不能误演出")
    } catch { try expect(musicPage.game?.dataVersion == 999, "拒绝较新游戏版本同时保留原数据") }

}
