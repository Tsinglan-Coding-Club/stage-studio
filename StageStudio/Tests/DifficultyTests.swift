import Foundation

@MainActor func runDifficultyTests() throws {
    let language = StudioLanguage.current
    defer { StudioLanguage.current = language }
    StudioLanguage.current = .chinese
    try checkDifficultyScores()
    try checkDifficultyPackages()
}

private func checkDifficultyScores() throws {
    let module = ClapGameModule()
    var game = try module.makeDocument(template: "relay")
    let q = RhythmNote(), e = RhythmNote(denominator: 8)
    let tie = RhythmNote(midiPitch: 66, tieToNext: true, pitched: true)
    let held = RhythmNote(midiPitch: 66, pitched: true)
    let rest = RhythmNote(isRest: true)
    var config = RhythmConfig()
    config.bpm = 114
    config.firstBeat = 0.3
    config.offsetMS = 40
    config.beatsPerBar = 3
    config.bars = 8
    config.windowMS = 93
    config.inputOffsetMS = -14
    config.maxMistakes = 20
    config.pointsPerHit = 27
    config.pointsPerMistake = 5
    config.minimumAccuracy = 0.63
    config.tempoPoints = [.init(beat: 0, bpm: 114, rampToNext: true), .init(beat: 12, bpm: 121)]
    config.waveformAnchors = [.init(beat: .init(numerator: 1), time: 0.8)]
    config.rehearsal = .init(startBeat: .init(numerator: 3), endBeat: .init(numerator: 9))
    config.melody = [.init(beat: .init(numerator: 1), duration: .init(numerator: 1), midiPitch: 67)]
    config.players = [
        .init(phrase: [[q,e,e,tie],[held,rest,q]], repeatCount: 2, nextPhrase: [[e,e,q,rest]]),
        .init(joinBar: 3, phraseSourcePlayer: 0),
        .init(joinBar: 5, phrase: [[rest,q,q]])
    ]
    try config.materializePhraseLinks()
    guard case var .object(fields) = try JSONValue.storing(config),
          case var .array(parts) = fields["players"], case var .object(part) = parts[0] else {
        throw StudioError.invalid("生成难度测试分谱失败")
    }
    fields["futureSetting"] = .string("keep")
    part["privateNotation"] = .number(8)
    parts[0] = .object(part)
    fields["players"] = .array(parts)
    game.settings = .object(fields)
    let page = StagePage(name: "拍掌页", layers: [StageLayer(kind: .game, name: "游戏")], game: game)
    var draft = try DifficultyDraft(page: page, duration: 60)
    let original = draft.activeID
    try expect(page.difficultyCount == 1 && page.difficultySet == nil && page.supportsDifficulties, "旧谱面无需迁移")
    try expect(try draft.result() == page, "打开后直接完成不写入元数据")
    try expect((try? draft.removeActive()) == nil, "禁止删除唯一分谱")
    try expect((try? draft.rename("  ")) == nil && (try? draft.select(UUID())) == nil, "空白名称和未知编号被拒绝")
    try draft.rename("  My Take  ")
    try draft.add(.duplicate)
    try expect(draft.active.config == config && draft.versions.first?.name == "My Take", "副本及去空格重命名")
    try expect((try? draft.rename("my take")) == nil, "名称不区分大小写，不能覆盖同名版本")
    try expect(try draft.result().game?.settings == game.settings, "复制精确保留未识别字段")
    try draft.rename("入门")
    try draft.select(original)
    try draft.add(.beginner)
    let beginner = draft.activeID
    let easy = try draft.result()
    let easyScore = try easy.game!.settings.read(RhythmConfig.self)
    try expect(easy.difficultyName == "入门 2" && easy.difficultyCount == 3, "已有自定义入门版保持原名，生成版本另起名称")
    try expect(easyScore.windowMS == 140 && easyScore.maxMistakes == 0 && easyScore.minimumAccuracy == 0, "入门版放宽判定")
    try expect(easyScore.players[0].phrase[0].count == 3 && easyScore.players[0].phrase[1][0].isRest,
               "入门按三拍生成，延音线后半段不产生起音")
    try expect(easyScore.players[1].phrase == easyScore.players[0].phrase && easyScore.players[1].phraseSourcePlayer == 0 &&
               easyScore.players.map(\.joinBar) == [1,3,5] && easyScore.players[0].nextPhrase == [[q,q,rest]],
               "入门保留共享乐句、接续和入场")
    try expect(easy.difficultySet?.versions.filter({ $0.fields == nil }).map(\.id) == [beginner], "只有当前版本读取实时设置")
    let offline = easy.difficultySet!.versions.first { $0.id == original }!.fields!
    try expect(offline["players"] == fields["players"] && offline["bpm"] == nil && offline["cueLanguage"] == nil &&
               offline["tempoPoints"] == nil && offline["waveformAnchors"] == nil, "非当前版本不存曲目校准与观众语言")
    try draft.select(original)
    try draft.add(.challenge)
    let hard = try draft.result()
    let hardScore = try hard.game!.settings.read(RhythmConfig.self)
    try expect(hardScore.windowMS == 75 && hardScore.maxMistakes == 8 && hardScore.minimumAccuracy == 0.85, "挑战版收紧规则")
    try expect(hardScore.players[0].phrase == [[e,e,e,e,tie],[held,rest,e,e]], "无延音线长音平分，原有延音线及休止不变")
    let engine = try RhythmEngine(config: hardScore, duration: 60)
    engine.press(player: 0, at: engine.tempoMap.firstBeat)
    try expect(engine.snapshot.formalStart != nil && engine.snapshot.players.count == 3, "挑战谱可启动真实引擎")
    var linked = config, tiePage = page
    linked.playerCount = 1
    linked.players = [.init(phrase: [[q,q,tie]], repeatPhrase: false, nextPhrase: [[held,q,rest]])]
    tiePage.game?.settings = try .storing(linked)
    var tieDraft = try DifficultyDraft(page: tiePage, duration: 60)
    let tieSource = tieDraft.activeID
    try tieDraft.add(.beginner)
    try expect(tieDraft.active.config?.players[0].nextPhrase == [[rest,q,rest]], "入门版接续乐句不把延音改成起音")
    try tieDraft.select(tieSource)
    try tieDraft.add(.challenge)
    try expect(tieDraft.active.config?.players[0].nextPhrase == [[held,e,e,rest]], "挑战版不拆分上一乐句延到接续乐句的音")
    linked.players = [.init(phrase: [[held,q,tie]])]
    tiePage.game?.settings = try .storing(linked)
    tieDraft = try DifficultyDraft(page: tiePage, duration: 60)
    try tieDraft.add(.beginner)
    try expect(tieDraft.active.config?.players == linked.players && tieDraft.active.config?.windowMS == 140,
               "跨循环接点延音保持原分谱，仅调整判定规则")
    try draft.add(.blank)
    try expect(draft.active.config?.players.allSatisfy { $0.phrase == [[rest,rest,rest]] && $0.phraseSourcePlayer == nil } == true &&
               draft.active.config?.melody.isEmpty == true, "新建空白版本不会借用原旋律或共享其他分谱")
    try draft.removeActive()
    try expect(draft.activeID == original && draft.versions.count == 4, "删除后返回原启用版本")
    try expect(try draft.result().game == game, "多次切换、生成、删除不改写用户原始数据")
    var changed = easy
    guard case var .object(edited) = easy.game!.settings else { throw StudioError.invalid("入门版缺少设置") }
    edited["firstBeat"] = .number(1)
    edited["tempoPoints"] = .array([])
    edited["bpm"] = .number(123)
    edited["cueLanguage"] = .string("en")
    edited["windowMS"] = .number(181)
    edited["bars"] = .number(6)
    edited["inputOffsetMS"] = .number(32)
    edited["players"] = try .storing([RhythmPlayerConfig(phrase: [[rest,q,rest]])])
    edited["playerCount"] = .number(1)
    edited["melody"] = .array([])
    changed.game?.settings = .object(edited)
    changed.game?.visuals = EnsembleTemplate.adapted(game.visuals!, from: 3, to: 1)
    var restored = try DifficultyDraft(page: changed, duration: 60)
    try restored.select(original)
    let returned = try restored.result()
    let returnedConfig = try returned.game!.settings.read(RhythmConfig.self)
    try expect(returnedConfig.players == config.players && returnedConfig.inputOffsetMS == -14 &&
               returnedConfig.melody == config.melody && returnedConfig.playerCount == 3, "恢复原版分谱、人数、旋律和补偿")
    try expect(returnedConfig.firstBeat == 1 && returnedConfig.tempoPoints.isEmpty &&
               returnedConfig.bpm == 123 && returnedConfig.cueLanguage == .english, "切回时沿用最新曲目校准与观众语言")
    guard case let .object(recovered) = returned.game!.settings else { throw StudioError.invalid("回切原版失败") }
    try expect(recovered["players"] == fields["players"] && recovered["futureSetting"] == .string("keep"), "保留旧分谱的私有记谱数据")
    var back = try DifficultyDraft(page: returned, duration: 60)
    try back.select(beginner)
    try expect(try back.result().game?.settings == changed.game?.settings, "普通编辑器对当前设置的修改在往返后精确保留")
    let warnings = changed.difficultyWarnings(duration: 4)
    try expect(warnings.contains { $0.contains("My Take") } && !warnings.contains { $0.contains("入门 2") }, "换短曲只按名称预警休眠难度，当前版本仍由播放计划校验")
    try expect(changed.difficultyWarnings(duration: 60).isEmpty, "足长曲目没有多余提醒")
    var future = changed
    future.game?.typeVersion = module.version + 1
    try expect(!future.supportsDifficulties && (try? DifficultyDraft(page: future, duration: 60)) == nil, "较新游戏版本不强行解析")
    future.game?.typeVersion = 1
    future.game?.typeID = "missing.game"
    try expect(!future.supportsDifficulties && future.difficultyWarnings(duration: 60).isEmpty, "未知类型不强转为拍掌")
    var broken = changed
    broken.difficultySet?.versions[0].fields?["playerCount"] = .number(99)
    var recovery = try DifficultyDraft(page: broken, duration: 60)
    try recovery.select(original)
    try expect(recovery.active.config == nil && (try? recovery.result()) == nil, "无效备用版本不能覆盖当前设置")
    try recovery.removeActive()
    try expect(try recovery.result().game == changed.game, "可明确删除受损备用版本")
    var duplicateIDs = changed
    duplicateIDs.difficultySet?.versions[0].id = beginner
    try expect((try? DifficultyDraft(page: duplicateIDs, duration: 60)) == nil, "拒绝含冲突编号的元数据")
    StudioLanguage.current = .english
    var localized = try DifficultyDraft(page: page, duration: 60)
    try localized.add(.challenge)
    try expect(localized.active.name == "Challenge" && changed.difficultyName == "入门 2", "界面语言只影响新名称")
}

@MainActor private func checkDifficultyPackages() throws {
    let editor = try EditorStore.blank()
    let module = ClapGameModule()
    try editor.addGame(module, module.templates[1])
    let baseline = editor.project
    let page = editor.page
    let duration = editor.assets.musicDuration(on: page)
    var draft = try DifficultyDraft(page: page, duration: duration)
    let original = draft.activeID
    try draft.rename("Night")
    try draft.add(.beginner)
    try draft.rename("Matinee")
    try expect((try? draft.apply(to: editor, documentID: editor.documentID)) == nil && editor.project == baseline, "过期面板不能提交")
    editor.activeSheet = .difficulties
    try expect((try? draft.apply(to: editor, documentID: UUID())) == nil, "拒绝跨文稿提交")
    try draft.apply(to: editor, documentID: editor.documentID)
    let saved = editor.project
    try expect(saved != baseline && editor.page.difficultyName == "Matinee" &&
               editor.undoTitle == "Manage Game Difficulties", "整组难度编辑一次提交")
    try expect((try? draft.apply(to: editor, documentID: editor.documentID)) == nil, "旧面板不能重复提交")
    editor.activeSheet = nil
    editor.undo()
    try expect(editor.project == baseline, "一步撤销包含启用版本和全部分谱")
    editor.redo()
    try expect(editor.project == saved, "一次重做恢复启用版本和全部分谱")
    editor.updatePage { item in
        for i in item.layers.indices where item.layers[i].kind == .game { item.layers[i].locked = true }
    }
    let locked = try DifficultyDraft(page: editor.page, duration: duration)
    editor.activeSheet = .difficulties
    try expect((try? locked.apply(to: editor, documentID: editor.documentID)) == nil, "锁定图层拒绝难度修改")
    editor.activeSheet = nil
    editor.undo()
    let versioned = editor.page
    let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let show = folder.appendingPathComponent("难度.stageshow")
    let file = folder.appendingPathComponent("难度.stagegame")
    try editor.assets.store.save(editor.project, to: show)
    try editor.exportGame(to: file)
    try expect(try PackageStore().open(show) == saved, "整剧工程包重开无损")
    let standalone = try PackageStore().open(file)
    try expect(standalone.pages[0].difficultySet == versioned.difficultySet &&
               standalone.pages[0].game?.settings == versioned.game?.settings, "独立游戏带走所有难度")
    try editor.importGame(from: file)
    try expect(editor.page.id != page.id && editor.page.difficultySet == versioned.difficultySet, "重新插入游戏副本保留版本")
    var imported = try DifficultyDraft(page: editor.page, duration: duration)
    try imported.select(original)
    editor.activeSheet = .difficulties
    try imported.apply(to: editor, documentID: editor.documentID)
    editor.activeSheet = nil
    try expect(editor.page.difficultyName == "Night" && editor.page.game?.settings == page.game?.settings &&
               editor.project.pages.contains(versioned), "切换副本不改原游戏")
    let local = try module.run(editor.page.game!, context: editor.assets.gameContext(editor.page), local: false)
    let session = local.runtime as? ClapSession
    try expect(session?.engine.config.windowMS == 100 && session?.engine.config.players.map(\.joinBar) == [1,9,17],
               "放映运行时直接采用已切换的规则和入场")
    let selected = editor.page.musicLayer!
    var replacement = TrackReplacementDraft(page: editor.page, layer: selected)
    replacement.mode = .rebuild
    replacement.firstBeat = 0.75
    let revised = try replacement.revised(editor.page, selected: selected, assetID: selected.assetID)
    var after = try DifficultyDraft(page: revised, duration: duration)
    try after.select(draft.activeID)
    let other = try after.result().game!.settings.read(RhythmConfig.self)
    try expect(other.firstBeat == 0.75 && other.players.contains(where: { $0.phrase.joined().contains { !$0.isRest } }),
               "换曲重写当前分谱时保留其他版本并使用新首拍")

    let preserved = try checkDifficultyTrackFields(editor.page)
    var away = try DifficultyDraft(page: preserved, duration: duration)
    let markedID = away.activeID
    try away.select(draft.activeID)
    let playing = try away.result()
    editor.updatePage { $0 = playing }
    let replacementShow = folder.appendingPathComponent("保留谱面.stageshow")
    try editor.assets.store.export(editor.project, to: replacementShow)
    let reopened = try PackageStore().open(replacementShow)
    try expect(reopened == editor.project, "保留谱面换曲后，含未启用版本的整剧重开无损")
    let template = try SlideTemplateCatalog(directory: folder).save(model: editor, name: "换曲后的模板")
    try editor.importGame(from: template)
    var copied = try DifficultyDraft(page: editor.page, duration: duration)
    try copied.select(markedID)
    let back = try copied.result()
    try expect(back.game?.settings == preserved.game?.settings && back.difficultySet == preserved.difficultySet,
               "换曲后切换难度、存模板、重新插入并切回，未识别的玩家和音符字段仍在")
}

/// 在当前难度的原始 JSON 内放入旧式速度点、未识别的谱面字段和未填写的默认值。
private func checkDifficultyTrackFields(_ source: StagePage) throws -> StagePage {
    guard let track = source.musicLayer, var game = source.game,
          case var .object(fields) = game.settings,
          case var .array(players) = fields["players"], case var .object(player) = players.first,
          case var .array(phrase) = player["phrase"], case var .array(notes) = phrase.first,
          case var .object(note) = notes.first else { throw StudioError.invalid("换曲测试缺少分谱") }
    note["ornament"] = .object(["group": .string("grace"), "color": .number(7)])
    notes[0] = .object(note)
    phrase[0] = .array(notes)
    player["phrase"] = .array(phrase)
    player["privateNotation"] = .string("round-trip")
    players[0] = .object(player)
    fields["players"] = .array(players)
    fields["customRules"] = .object(["sound": .bool(false)])
    fields.removeValue(forKey: "pointsPerMistake")
    var point: [String: JSONValue] = ["beat": .number(16), "bpm": .number(128), "tag": .string("keep")]
    fields["tempoPoints"] = .array([.object(point)])
    game.settings = .object(fields)
    var page = source
    page.game = game
    var draft = TrackReplacementDraft(page: page, layer: track)
    let unchanged = try draft.revised(page, selected: track, assetID: UUID())
    try expect(unchanged.game == game, "只换同曲文件时不补写旧稿默认值，也不重编码任何分谱或速度点")
    draft.firstBeat = 1.25
    let version = try draft.revised(page, selected: track, assetID: track.assetID)
    fields["firstBeat"] = try .storing(1.25)
    try expect(version.game?.settings == .object(fields) && version.difficultySet == page.difficultySet,
               "同曲换版本仅改首拍，保留完整嵌套设置和未启用难度")
    let direct = try ClapGameModule().settingMusicFirstBeat(game, seconds: 1.25)
    try expect(direct.settings == .object(fields), "无速度图编辑器时，首拍写入也只改对应字段")
    draft.selectMode(.keep)
    draft.tempo?.bpm = 132
    draft.tempo?.offsetMS = -25
    draft.tempo?.points = [.init(beat: 8, bpm: 135), .init(beat: 16, bpm: 122, rampToNext: true)]
    draft.wholeSong = true
    let kept = try draft.revised(page, selected: track, assetID: track.assetID)
    fields["bpm"] = .number(132)
    fields["offsetMS"] = .number(-25)
    point["bpm"] = .number(122)
    point["rampToNext"] = .bool(true)
    fields["tempoPoints"] = .array([try .storing(RhythmTempoPoint(beat: 8, bpm: 135)), .object(point)])
    fields["bars"] = .number(0)
    try expect(kept.game?.settings == .object(fields) && kept.difficultySet == page.difficultySet,
               "换曲保留谱只合并变更字段，同拍位速度点的扩展和旧式记法不丢失")
    let finite = try ClapGameModule().settingMusicWholeSong(kept.game!, enabled: false)
    let config = try game.settings.read(RhythmConfig.self)
    let count = max(1, config.players.map { $0.phrase.count }.max() ?? 1, config.players.map(\.joinBar).max() ?? 1)
    fields["bars"] = .number(Decimal(count))
    try expect(finite.settings == .object(fields), "取消整曲时按分谱及入场还原局长，其他字段保持原值")
    return kept
}
