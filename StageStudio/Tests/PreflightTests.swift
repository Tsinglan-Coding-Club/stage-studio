import Foundation

@MainActor func runPreflightTests() throws {
    let editor = try EditorStore.example()
    let project = editor.project
    let index = project.locate(project.pages.first { $0.game != nil }!.id)!
    let gamePage = project[index]
    var devices = DeviceSnapshot(topology: .init(displays: [1: "control", 2: "audience"], control: 1), audioName: "测试声卡")
    devices.assignments.reconcile((0..<3).map { InputDeviceDescriptor(id: UInt32($0 + 1), name: "手柄 \($0)", identity: nil) })
    for player in 0..<3 { _ = devices.assignments.assign(UInt32(player + 1), to: player) }
    func check(_ document: StageProject) -> PreflightReport {
        PreflightReport.inspect(document, assets: editor.assets, devices: devices)
    }
    let clean = check(project)
    try expect(clean.checked && clean.issues.isEmpty && clean.inputs[gamePage.id] == 3, "正常示例无重复或虚假提醒")
    try expect(clean.locations[gamePage.id]?.contains(project.acts[index.act].name) == true, "预检包含幕、场景和页码")
    try checkEntryTransitions(gamePage, assets: project.assets, inspect: check)
    devices.assignments.reconcile(Array(devices.assignments.devices.prefix(2)))
    let missing = clean.deviceIssues(devices)
    try expect(missing.count == 1 && missing[0].pageID == gamePage.id && missing[0].message.contains("C"), "断开玩家 C 只定位启用该玩家的游戏页")
    devices.assignments.takeKeyboard(2)
    devices.silent = true
    devices.topology.mirrored = true
    let warnings = check(project)
    try expect(warnings.errors.isEmpty && warnings.issues.count == 3, "键盘接管、静音和镜像均为可处理提醒")
    try expect(warnings.issues.allSatisfy { $0.target == .devices }, "设备提醒直达设备设置")
    devices.audioName = nil
    devices.silent = false
    devices.topology.mirrored = false
    devices.selection = 1
    try expect(devices.screenWarning != nil && check(project).issues.contains { $0.message.contains("音频输出") }, "操作屏不可兼做扩展观众屏，未知音频路由不显示就绪")
    var changed = project
    changed[index].name = project.pages[0].name
    changed[index].game?.typeVersion = 999
    let future = check(changed)
    try expect(future.errors.count == 1 && future.errors[0].pageID == gamePage.id && future.errors[0].message.contains("版本"), "重名页按 UUID 定位未来版本")
    changed[index].game?.typeID = "missing.test"
    try expect(check(changed).errors.count == 1, "未安装类型只报告一次")
    changed = project
    changed[index].game?.policies["failure"] = Settlement(action: .jump, destination: UUID())
    changed[index].game?.policies["success"] = Settlement(timing: .musicMarker, action: .next, markerTrackID: UUID())
    let branches = check(changed)
    try expect(branches.errors.isEmpty && branches.issues.filter { $0.target == .settlement }.count == 2, "跳转页和音乐标记失效分别提示，仍允许人工控制")
    changed = project
    let interlude = project.locate(project.pages[2].id)!
    changed[index].game?.policies["success"] = Settlement(timing: .immediate, action: .jump, destination: project[interlude].id)
    try expect(check(changed).documentIssues.isEmpty, "人工翻页提供循环出口")
    changed[interlude].advance = .time
    try expect(check(changed).documentIssues.filter { $0.message.contains("循环") }.count == 1, "经定时普通页返回的自动跳转环只在跳转源提示一次")
    changed = project
    changed[index].game?.sounds["press"] = UUID()
    try expect(check(changed).errors.first?.pageID == gamePage.id, "未登记的游戏素材保留所属页编号")
    changed = project
    var config = try gamePage.game!.settings.read(RhythmConfig.self)
    config.players[0].phrase[0] = Array(repeating: RhythmNote(denominator: 32), count: config.beatsPerBar * 8)
    changed[index].game?.settings = try .storing(config)
    let density = check(changed)
    try expect(density.errors.isEmpty && density.documentIssues.contains { $0.pageID == gamePage.id && $0.message.contains("第 1 小节") }, "密谱定位玩家和小节，仅作排练提醒")
    changed = project
    let track = gamePage.musicLayer!
    var ordinary = StagePage(layers: [track])
    ordinary.advance = .musicEnd
    ordinary.layers[0].loop = true
    ordinary.layers[0].loopCount = 2
    changed[index] = ordinary
    try expect(check(changed).documentIssues.isEmpty, "指定次数的循环可到达曲终")
    changed[index].layers[0].loopCount = 0
    try expect(check(changed).documentIssues.count == 1, "无限循环须提示手动放行")
    changed[index].layers[0].loopEnd = 86_399
    try expect(check(changed).errors.count == 1, "实际播放无法建立的循环区间阻断演出")
    changed = project
    let bad = StudioAsset(id: UUID(), name: "缺失音效.wav", path: "missing.wav", sha256: String(repeating: "0", count: 64))
    changed.assets.append(bad)
    changed[index].game?.policies["success"] = Settlement(resultSoundID: bad.id)
    try expect(check(changed).errors.count == 1, "结果音效也会在进页时预载")
    changed = project
    changed.backupAssetID = bad.id
    changed.assets.append(bad)
    let fallback = check(changed)
    try expect(fallback.errors.isEmpty && fallback.documentIssues.first?.message.contains("黑场") == true, "备用图不可读时黑场兜底")
    if let url = editor.assets.url(track.assetID!) {
        try FileManager.default.removeItem(at: url)
        let lost = check(project)
        try expect(lost.errors.count == 1 && lost.errors.first?.pageID == gamePage.id, "缓存时长不能掩盖工作池素材丢失")
    } else { throw StudioError.invalid("测试伴奏未入库") }
}

@MainActor private func checkEntryTransitions(_ sample: StagePage, assets: [StudioAsset],
                                              inspect: (StageProject) -> PreflightReport) throws {
    let language = StudioLanguage.current
    defer { StudioLanguage.current = language }
    func issues(_ pages: [StagePage]) -> [PreflightIssue] {
        let scene = StageScene(pages: pages)
        return inspect(StageProject(acts: [ShowAct(scenes: [scene])], assets: assets)).documentIssues
    }
    let cover = StagePage(), finale = StagePage()
    var timed = StagePage(transition: .wipe, transitionDuration: 2, advance: .time, advanceAt: 1)
    try expect(issues([timed, finale]).isEmpty && issues([cover, timed]).isEmpty, "首张没有入场转场，末张没有可自动进入的下一页")
    let early = issues([cover, timed, finale])
    try expect(early.count == 1 && early[0].pageID == timed.id && early[0].target == .page && !early[0].blocking,
               "普通页定时翻页截断入场转场只作定位提醒")
    timed.advanceAt = timed.transitionDuration
    try expect(issues([cover, timed, finale]).isEmpty, "翻页恰好等于转场结束时间不提醒")

    // 由真实引擎给出期望边界，以免预检退回固定 BPM 或忽略首拍微调。
    let config = RhythmConfig(playerCount: 1, bars: 2, bpm: 120, firstBeat: 1, beatsPerBar: 3, offsetMS: 250,
                              players: [.init(phrase: [Array(repeating: RhythmNote(), count: 3)])],
                              tempoPoints: [.init(beat: 0, bpm: 120, rampToNext: true), .init(beat: 3, bpm: 180)])
    let engine = try RhythmEngine(config: config, duration: 30)
    engine.press(player: 0, at: engine.tempoMap.firstBeat)
    guard let prep = engine.snapshot.preparationStart, let formal = engine.snapshot.formalStart,
          let track = sample.musicLayer, let source = sample.game else { throw StudioError.invalid("缺少转场测试用的拍掌时钟或伴奏") }
    let game = GameDocument(typeID: source.typeID, templateID: source.templateID, settings: try .storing(config))
    let layer = StageLayer(kind: .game, name: "拍掌")
    var round = StagePage(layers: [layer, track], game: game, transition: .dissolve, transitionDuration: prep)
    try expect(issues([cover, round]).isEmpty, "最早预备拍前已完成的转场不提醒")
    round.transitionDuration = prep + 0.01
    let warning = issues([cover, round])
    try expect(warning.count == 1 && warning[0].message.contains("预备拍") && !warning[0].blocking &&
               warning[0].target == .page && warning[0].pageID == round.id, "转场遮住变速三拍子的预备拍，提醒定位到游戏页")
    round.transitionDuration = formal + 0.01
    try expect(issues([cover, round]).first?.message.contains("正式演奏") == true, "转场延续到正式演奏时明确提示")
    try expect(issues([round, finale]).isEmpty, "从首张游戏开始时不使用入场转场")
    var delayed = config
    delayed.players[0].joinBar = 2
    round.game?.settings = try .storing(delayed)
    try expect(issues([cover, round]).first?.message.contains("预备拍") == true, "全员延后加入，首个正式小节尚未演奏")
    delayed.simultaneousStart = true
    round.game?.settings = try .storing(delayed)
    try expect(issues([cover, round]).first?.message.contains("正式演奏") == true, "同时加入覆盖分谱中的延后加入设置")
    round.layers[0].hidden = true
    let hidden = issues([cover, round])
    try expect(hidden.count == 1 && hidden[0].message.contains("隐藏"), "隐藏图层已有专门提醒，不重复警告转场")
    round.layers[0].hidden = false
    round.transition = .cut
    try expect(issues([cover, round]).isEmpty, "直接切换忽略旧工程保留的转场时长")
    round.transition = .curtain
    round.transitionDuration = 0.8
    round.game?.policies[GameResult.unstarted.rawValue] = Settlement(startupTimeout: 0.5)
    try expect(issues([cover, round]).first?.message.contains("超时") == true, "等候开局可能被转场完全遮住")
    StudioLanguage.current = .english
    try expect(issues([cover, round]).first?.message.contains("timeout") == true, "英文预检提示开局超时")
    let instant = try StarGameModule().makeDocument(template: "constellation")
    var stars = StagePage(layers: [layer], game: instant, transition: .dip, transitionDuration: 1)
    let immediate = issues([cover, stars])
    try expect(immediate.count == 1 && !immediate[0].blocking && immediate[0].message.contains("input immediately"),
               "进页即可输入的无音乐游戏提醒首个反馈可能被遮住")
    stars.transitionDuration = 0
    try expect(issues([cover, stars]).isEmpty, "无音乐游戏零时长不提醒")
}
