import Foundation

@MainActor func runAgentGameOpsTests() throws {
    let store = try PackageStore()
    let assets = StudioAssets(store: store)
    let base = StageProject(title: "AI 游戏测试")
    let policy = AgentMediaPolicy()

    // 1. Insert Hot Pot Rhythm game slide via edit_stage
    let inserted = try AgentStageOps.apply(
        ops: [
            .object([
                "op": .string("add_slide"),
                "tempID": .string("@game"),
                "name": .string("互动拍掌"),
                "gameTemplate": .string("hotpot")
            ])
        ],
        summary: "Insert game slide", dryRun: false,
        project: base, assets: assets, currentPageID: nil, mediaPolicy: policy
    )
    _ = try inserted.assetSession.mergeInto(store)
    var project = inserted.afterProject
    let gameSlideID = UUID(uuidString: inserted.createdIDs["@game"]!)!

    // Inject an unknown JSON field in game.settings to verify scorePatch preserves it.
    if let loc = project.locate(gameSlideID), var game = project[loc].game, case var .object(dict) = game.settings {
        dict["customAgentMarker"] = .string("preserve-me")
        game.settings = .object(dict)
        project[loc].game = game
    }

    // 2. edit_game_design: custom object with SVG, action, value binding, settlement policy, difficulty creation
    let badgeSVG = ##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><circle cx="50" cy="50" r="44" fill="#5BD6FF"/></svg>"##
    let designOutcome = try AgentGameOps.applyGameDesign(
        slideRef: .string(gameSlideID.uuidString),
        ops: [
            .object([
                "op": .string("upsert_game_object"),
                "id": .string("ai.glow"),
                "name": .string("AI 光环"),
                "svg": .string(badgeSVG),
                "pose": .object(["x": .int(2200), "y": .int(200), "width": .int(160), "height": .int(160)])
            ]),
            .object([
                "op": .string("upsert_game_action"),
                "event": .string("hit"),
                "target": .string("ai.glow"),
                "motion": .string("pulse"),
                "duration": .double(0.25)
            ]),
            .object([
                "op": .string("upsert_value_binding"),
                "metric": .string("teamAccuracy"),
                "target": .string("ai.glow"),
                "property": .string("opacity"),
                "sourceMin": .double(0), "sourceMax": .double(1),
                "lower": .double(0.2), "upper": .double(1.0)
            ]),
            .object([
                "op": .string("set_settlement_policy"),
                "result": .string("success"),
                "message": .string("全场齐拍成功！"),
                "timing": .string("manual"),
                "action": .string("hold")
            ]),
            .object([
                "op": .string("manage_difficulty"),
                "action": .string("create"),
                "preset": .string("beginner"),
                "name": .string("简单版")
            ])
        ],
        summary: "Edit game design", dryRun: false,
        project: project, assets: assets, currentPageID: gameSlideID
    )
    _ = try designOutcome.assetSession.mergeInto(store)
    project = designOutcome.afterProject
    let gameAfterDesign = project.pages.first { $0.id == gameSlideID }!
    try expect(gameAfterDesign.game?.visuals?.object("ai.glow") != nil, "自定义游戏对象应写入")
    try expect(gameAfterDesign.game?.images["ai.glow"] != nil, "SVG 槽位图片应入池绑定")
    try expect(gameAfterDesign.game?.policies["success"]?.message == "全场齐拍成功！", "结算策略应更新")
    try expect(gameAfterDesign.difficultySet?.versions.count == 2, "难度版本应新增")

    // 3. edit_rhythm_score: ScoreToken phrase, player count adaptation, MIDI export/inspect, unknown key preservation
    let midiURL = FileManager.default.temporaryDirectory.appendingPathComponent("agent-test-\(UUID().uuidString).mid")
    defer { try? FileManager.default.removeItem(at: midiURL) }

    let (scoreOutcome, extra) = try AgentGameOps.applyRhythmScore(
        slideRef: .string(gameSlideID.uuidString),
        args: [
            "playerCount": .int(2),
            "bpm": .double(128),
            "bars": .int(8),
            "players": .array([
                .object(["player": .int(0), "phraseText": .string("4 8 8 4 r4 | 2 4 4")]),
                .object(["player": .int(1), "joinBar": .int(2), "phraseText": .string("r4 4 8 8 4")])
            ]),
            "exportMIDIPath": .string(midiURL.path)
        ],
        summary: "Compose rhythm score", dryRun: false,
        project: project, assets: assets, currentPageID: gameSlideID, mediaPolicy: policy
    )
    project = scoreOutcome.afterProject
    let gamePage = project.pages.first { $0.id == gameSlideID }!
    let settingsDict = gamePage.game?.settings.objectValue ?? [:]
    try expect(settingsDict["customAgentMarker"]?.stringValue == "preserve-me", "scorePatch 必须保留未知扩展字段")
    let cfg = try gamePage.game!.settings.read(RhythmConfig.self)
    try expect(cfg.playerCount == 2 && cfg.bpm == 128 && cfg.bars == 8, "节奏参数应更新")
    try expect(cfg.players[0].phrase.count == 2 && cfg.players[1].joinBar == 2, "ScoreToken 分谱与加入小节应正确写入")
    try expect(extra.objectValue?.string("exportedMIDIPath") == midiURL.path && FileManager.default.fileExists(atPath: midiURL.path), "应导出有效 MIDI 文件")

    // Inspect exported MIDI through edit_rhythm_score
    let (_, midiInfo) = try AgentGameOps.applyRhythmScore(
        slideRef: .string(gameSlideID.uuidString),
        args: ["inspectMIDIPath": .string(midiURL.path)],
        summary: "Inspect MIDI", dryRun: true,
        project: project, assets: assets, currentPageID: gameSlideID, mediaPolicy: policy
    )
    try expect((midiInfo.objectValue?.array("tracks")?.count ?? 0) >= 1, "应能回读导出的 MIDI 轨道")

    // 4. get_game_detail returns ScoreToken text cleanly
    let detail = try AgentInspection.getGameDetail(project: project, pageID: gameSlideID, assets: assets)
    let players = detail.objectValue?.object("rhythmScore")?.array("players") ?? []
    try expect(players.count == 2 && (players[0].objectValue?.string("phraseText")?.contains("|") == true), "get_game_detail 应以 ScoreToken 文本返回分谱")
}
