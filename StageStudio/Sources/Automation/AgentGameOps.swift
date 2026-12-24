import Foundation

/// Transactional game visuals, settlement policies, difficulty versions, and Clap Rhythm score editor.
enum AgentGameOps {

    // MARK: - Game Design (Visuals, Actions, Bindings, Policies, Difficulties)

    static func applyGameDesign(
        slideRef: JSONValue?,
        ops: [JSONValue],
        summary: String,
        dryRun: Bool,
        project sourceProject: StageProject,
        assets sourceAssets: StudioAssets,
        currentPageID: UUID?
    ) throws -> AgentTransactionOutcome {
        guard !ops.isEmpty else { throw AgentError.invalid("ops array cannot be empty.") }
        var project = sourceProject
        let session = try AgentAssetSession(base: sourceAssets)
        let resolver = AgentTargetResolver()
        let pageID = try resolver.resolveSlideID(slideRef, in: project, currentPageID: currentPageID)
        guard let loc = project.locate(pageID) else { throw AgentError.notFound("Slide not found.") }
        guard project[loc].game != nil else {
            throw AgentError.invalid(L("目标页面不是游戏页。", "Target slide is not a game slide."))
        }
        var warnings: [String] = []

        for (stepIndex, rawOp) in ops.enumerated() {
            guard let op = rawOp.objectValue, let type = op.string("op") else {
                throw AgentError.invalid("Op #\(stepIndex + 1) missing 'op'.")
            }
            var page = project[loc]
            guard var game = page.game else { throw AgentError.validation("Game removed unexpectedly.") }
            let module = GameRegistry.standard.module(game.typeID)

            switch type {
            case "apply_visual_template":
                guard let clap = module as? ClapGameModule else {
                    throw AgentError.validation(L("仅拍掌节奏游戏支持切换外观模板。", "Visual templates apply to Clap Rhythm games."))
                }
                let templateID = op.string("templateID") ?? "plain"
                game = try clap.applyingVisualTemplate(templateID, to: game)
                for obj in game.resolvedVisuals(clap).objects {
                    if let source = clap.builtInImageURL(obj.id), game.templateImages?[obj.id] == nil {
                        let asset = try session.ingestLocalFile(source, kind: .image, into: &project)
                        if game.templateImages == nil { game.templateImages = [:] }
                        game.templateImages?[obj.id] = asset.id
                    }
                }
                page.game = game

            case "upsert_game_object":
                guard let id = op.string("id"), !id.isEmpty else { throw AgentError.invalid("object id required") }
                var visuals = module.map { game.resolvedVisuals($0) } ?? (game.visuals ?? GameVisuals())
                var object: GameObject
                if let existing = visuals.object(id) {
                    object = existing
                } else {
                    let pose = AgentStageOps.parseTransform(op["pose"] ?? op["transform"],
                                                            default: StageTransform(x: 1280, y: 400, width: 320, height: 200))
                    object = GameObject(id: id, name: op.string("name") ?? id, pose: pose, custom: true)
                }
                if let name = op.string("name") { object.name = name }
                if let p = op["pose"] ?? op["transform"] { object.pose = AgentStageOps.parseTransform(p, default: object.pose) }
                if let fx = op.bool("flipX") { object.flipX = fx }
                if let fy = op.bool("flipY") { object.flipY = fy }
                if let locked = op.bool("locked") { object.locked = locked }
                if let ax = op.double("anchorX") { object.anchorX = max(0, min(1, ax)) }
                if let ay = op.double("anchorY") { object.anchorY = max(0, min(1, ay)) }
                if let player = op.int("player") { object.player = max(0, min(31, player)) }
                if let states = op.array("states") {
                    object.states = Set(states.compactMap(\.stringValue))
                }
                if let svg = op.string("svg") {
                    let asset = try session.ingestSVG(svg, name: "slot-\(id)", into: &project)
                    game.images[id] = asset.id
                }
                if let idx = visuals.objects.firstIndex(where: { $0.id == id }) {
                    visuals.objects[idx] = object
                } else {
                    visuals.objects.append(object)
                }
                guard visuals.valid else { throw AgentError.validation("Invalid game object or visuals limit exceeded.") }
                game.visuals = visuals
                page.game = game

            case "delete_game_object":
                guard let id = op.string("id") else { throw AgentError.invalid("id required") }
                var visuals = module.map { game.resolvedVisuals($0) } ?? (game.visuals ?? GameVisuals())
                visuals.remove(id)
                game.visuals = visuals
                game.images.removeValue(forKey: id)
                game.hiddenSlots.remove(id)
                page.game = game

            case "set_slot_svg":
                guard let slot = op.string("slot"), !slot.isEmpty else { throw AgentError.invalid("slot required") }
                if let svg = op.string("svg") {
                    let asset = try session.ingestSVG(svg, name: "slot-\(slot)", into: &project)
                    game.images[slot] = asset.id
                } else if op.bool("restoreDefault") == true {
                    game.images.removeValue(forKey: slot)
                } else {
                    throw AgentError.invalid("Provide 'svg' or 'restoreDefault: true'.")
                }
                page.game = game

            case "set_slot_visibility":
                guard let slot = op.string("slot") else { throw AgentError.invalid("slot required") }
                if op.bool("hidden") == true { game.hiddenSlots.insert(slot) }
                else { game.hiddenSlots.remove(slot) }
                page.game = game

            case "upsert_game_action":
                var visuals = module.map { game.resolvedVisuals($0) } ?? (game.visuals ?? GameVisuals())
                let existingIdx = op.uuid("id").flatMap { id in visuals.actions.firstIndex(where: { $0.id == id }) }
                var action: GameAction
                if let idx = existingIdx {
                    action = visuals.actions[idx]
                } else {
                    guard let event = op.string("event"),
                          let target = op.string("target"),
                          let motionRaw = op.string("motion"),
                          let motion = GameMotion(rawValue: motionRaw) else {
                        throw AgentError.invalid("upsert_game_action requires event, target, and valid motion.")
                    }
                    action = GameAction(event: event, target: target, motion: motion)
                }
                if let event = op.string("event") { action.event = event }
                if let target = op.string("target") { action.target = target }
                if let m = op.string("motion"), let motion = GameMotion(rawValue: m) { action.motion = motion }
                if let p = op.int("player") { action.player = p }
                if let en = op.bool("enabled") { action.enabled = en }
                if let d = op.double("delay") { action.delay = max(0, min(60, d)) }
                if let dur = op.double("duration") { action.duration = max(0.01, min(60, dur)) }
                if let c = op.string("curve"), let curve = GameCurve(rawValue: c) { action.curve = curve }
                if let amt = op.double("amount") { action.amount = max(0, min(10, amt)) }
                if let dx = op.double("dx") { action.dx = dx }
                if let dy = op.double("dy") { action.dy = dy }
                if let angle = op.double("angle") { action.angle = angle }
                if let minCombo = op.int("minCombo") { action.minCombo = max(0, minCombo) }
                if let idx = existingIdx { visuals.actions[idx] = action } else { visuals.actions.append(action) }
                guard visuals.valid else { throw AgentError.validation("Invalid game action or target object missing.") }
                game.visuals = visuals
                page.game = game

            case "delete_game_action":
                guard let id = op.uuid("id") else { throw AgentError.invalid("action UUID id required") }
                var visuals = module.map { game.resolvedVisuals($0) } ?? (game.visuals ?? GameVisuals())
                visuals.actions.removeAll { $0.id == id }
                game.visuals = visuals
                page.game = game

            case "upsert_value_binding":
                var visuals = module.map { game.resolvedVisuals($0) } ?? (game.visuals ?? GameVisuals())
                let existingIdx = op.uuid("id").flatMap { id in visuals.bindings.firstIndex(where: { $0.id == id }) }
                var binding: GameValueBinding
                if let idx = existingIdx {
                    binding = visuals.bindings[idx]
                } else {
                    guard let metric = op.string("metric"),
                          let target = op.string("target"),
                          let propRaw = op.string("property"),
                          let prop = VisualProperty(rawValue: propRaw) else {
                        throw AgentError.invalid("upsert_value_binding requires metric, target, and valid property.")
                    }
                    binding = GameValueBinding(metric: metric, target: target, property: prop)
                }
                if let metric = op.string("metric") { binding.metric = metric }
                if let target = op.string("target") { binding.target = target }
                if let prop = op.string("property"), let p = VisualProperty(rawValue: prop) { binding.property = p }
                if let smin = op.double("sourceMin") { binding.sourceMin = smin }
                if let smax = op.double("sourceMax") { binding.sourceMax = smax }
                if let low = op.double("lower") { binding.lower = low }
                if let high = op.double("upper") { binding.upper = high }
                if let en = op.bool("enabled") { binding.enabled = en }
                if let idx = existingIdx { visuals.bindings[idx] = binding } else { visuals.bindings.append(binding) }
                guard visuals.valid else { throw AgentError.validation("Invalid value binding (ensure sourceMax > sourceMin and target exists).") }
                game.visuals = visuals
                page.game = game

            case "delete_value_binding":
                guard let id = op.uuid("id") else { throw AgentError.invalid("binding UUID id required") }
                var visuals = module.map { game.resolvedVisuals($0) } ?? (game.visuals ?? GameVisuals())
                visuals.bindings.removeAll { $0.id == id }
                game.visuals = visuals
                page.game = game

            case "set_settlement_policy":
                guard let resRaw = op.string("result"), let res = GameResult(rawValue: resRaw) else {
                    throw AgentError.invalid("result must be success, failure, unstarted, or aborted.")
                }
                var policy = game.policies[res.rawValue] ?? .liveDefault
                if let screen = op.string("screen"), let s = ResultScreen(rawValue: screen) { policy.screen = s }
                if let message = op.string("message") { policy.message = message }
                if let audio = op.string("audio"), let a = ResultAudio(rawValue: audio) { policy.audio = a }
                if let timing = op.string("timing"), let t = ResultTiming(rawValue: timing) { policy.timing = t }
                if let delay = op.double("delay") { policy.delay = max(0, min(86400, delay)) }
                if let action = op.string("action"), let a = ResultAction(rawValue: action) { policy.action = a }
                if let dest = op["destination"] {
                    if case .null = dest { policy.destination = nil }
                    else { policy.destination = try resolver.resolveSlideID(dest, in: project, currentPageID: currentPageID) }
                }
                if let fade = op.double("fadeDuration") { policy.fadeDuration = max(0, fade) }
                if let restart = op.bool("allowClapRestart") { policy.allowClapRestart = restart }
                if let limit = op.int("retryLimit") { policy.retryLimit = max(0, min(100, limit)) }
                if let exAct = op.string("exhaustedAction"), let a = ResultAction(rawValue: exAct) { policy.exhaustedAction = a }
                game.policies[res.rawValue] = policy
                page.game = game

            case "set_effect_volume":
                if let vol = op.double("volume") {
                    game.effectVolume = max(0, min(1, vol))
                    page.game = game
                }

            case "manage_difficulty":
                guard page.supportsDifficulties else {
                    throw AgentError.validation(L("当前游戏不支持难度版本。", "This game does not support difficulty versions."))
                }
                var draft = try DifficultyDraft(page: page, duration: session.musicDuration(on: page))
                let action = op.string("action") ?? "create"
                switch action {
                case "create":
                    let preset = op.string("preset") ?? "duplicate"
                    let creation: DifficultyDraft.Creation
                    switch preset {
                    case "blank": creation = .blank
                    case "beginner": creation = .beginner
                    case "challenge": creation = .challenge
                    default: creation = .duplicate
                    }
                    try draft.add(creation)
                    if let name = op.string("name") { try draft.rename(name) }
                case "switch":
                    if let id = op.uuid("id") {
                        try draft.select(id)
                    } else if let name = op.string("name"),
                              let found = draft.versions.first(where: { $0.name == name }) {
                        try draft.select(found.id)
                    } else {
                        throw AgentError.notFound("Difficulty version not found.")
                    }
                case "rename":
                    guard let name = op.string("name") else { throw AgentError.invalid("name required") }
                    try draft.rename(name)
                case "delete":
                    try draft.removeActive()
                default:
                    throw AgentError.invalid("Unknown manage_difficulty action: \(action)")
                }
                page = try draft.result()

            default:
                throw AgentError.invalid("Unknown edit_game_design op: \(type)")
            }

            project[loc] = page
        }

        try project.validateStructure()
        if let game = project[loc].game, let module = GameRegistry.standard.module(game.typeID) {
            do { try module.validation(game, duration: session.musicDuration(on: project[loc])) }
            catch { warnings.append(error.localizedDescription) }
        }
        let changes = ProjectVersionChanges(current: sourceProject, version: project)
        return AgentTransactionOutcome(
            summary: summary.isEmpty ? L("AI 游戏设计修改（\(ops.count) 步）", "AI game design edit (\(ops.count) ops)") : summary,
            dryRun: dryRun,
            beforeProject: sourceProject,
            afterProject: project,
            assetSession: session,
            createdIDs: [:],
            warnings: warnings,
            touchedPageIDs: [pageID],
            changes: changes
        )
    }

    // MARK: - Rhythm Score & MIDI Editing

    static func applyRhythmScore(
        slideRef: JSONValue?,
        args: [String: JSONValue],
        summary: String,
        dryRun: Bool,
        project sourceProject: StageProject,
        assets sourceAssets: StudioAssets,
        currentPageID: UUID?,
        mediaPolicy: AgentMediaPolicy
    ) throws -> (outcome: AgentTransactionOutcome, extra: JSONValue) {
        var project = sourceProject
        let session = try AgentAssetSession(base: sourceAssets)
        let resolver = AgentTargetResolver()
        let pageID = try resolver.resolveSlideID(slideRef, in: project, currentPageID: currentPageID)
        guard let loc = project.locate(pageID) else { throw AgentError.notFound("Slide not found.") }
        var page = project[loc]
        guard var game = page.game, game.typeID == ClapGameModule.typeID else {
            throw AgentError.invalid(L("目标页面不是拍掌节奏游戏。", "Target slide is not a Clap Rhythm game."))
        }

        // Read-only MIDI inspection shortcut
        if let inspectPath = args.string("inspectMIDIPath") {
            let url = try mediaPolicy.validateReadableFile(inspectPath)
            let midi = try MIDIScoreIO.read(Data(contentsOf: url))
            let info: JSONValue = .object([
                "ticksPerQuarter": .int(midi.ticksPerQuarter),
                "meter": .string("\(midi.numerator)/\(midi.denominator)"),
                "initialBPM": .double(midi.initialBPM),
                "tempoChanges": .int(midi.tempos.count),
                "tracks": .array(midi.tracks.map { t in
                    .object([
                        "id": .int(t.id),
                        "name": .string(t.name),
                        "noteCount": .int(t.notes.count),
                        "pitchRange": .string(t.pitchRange)
                    ])
                })
            ])
            let outcome = AgentTransactionOutcome(
                summary: "Inspect MIDI", dryRun: true, beforeProject: sourceProject, afterProject: sourceProject,
                assetSession: session, createdIDs: [:], warnings: [], touchedPageIDs: [],
                changes: ProjectVersionChanges(current: sourceProject, version: sourceProject)
            )
            return (outcome, info)
        }

        let original = try game.settings.read(RhythmConfig.self)
        var config = original
        var warnings: [String] = []
        var extraInfo: [String: JSONValue] = [:]

        // Global rules
        if let pc = args.int("playerCount") { config.playerCount = max(1, min(3, pc)) }
        if let bars = args.int("bars") { config.bars = max(0, min(4096, bars)) }
        if let bpm = args.double("bpm") { config.bpm = max(1, min(600, bpm)) }
        if let meter = args.int("beatsPerBar") { config.beatsPerBar = max(1, min(32, meter)) }
        if let first = args.double("firstBeat") { config.firstBeat = max(0, min(86400, first)) }
        if let offset = args.double("offsetMS") { config.offsetMS = offset }
        if let win = args.double("windowMS") { config.windowMS = max(10, min(500, win)) }
        if let inputOff = args.double("inputOffsetMS") { config.inputOffsetMS = inputOff }
        if let maxM = args.int("maxMistakes") { config.maxMistakes = max(0, min(9999, maxM)) }
        if let vr = args.string("victoryRule"), let rule = RhythmVictoryRule(rawValue: vr) { config.victoryRule = rule }
        if let minAcc = args.double("minimumAccuracy") { config.minimumAccuracy = max(0, min(1, minAcc)) }
        if let ph = args.int("pointsPerHit") { config.pointsPerHit = ph }
        if let pm = args.int("pointsPerMistake") { config.pointsPerMistake = pm }
        if let sim = args.bool("simultaneousStart") { config.simultaneousStart = sim }
        if let lang = args.string("cueLanguage"), let cl = StageCueLanguage(rawValue: lang) { config.cueLanguage = cl }

        // Tempo map
        if let tempoPoints = args.array("tempoPoints") {
            config.tempoPoints = try tempoPoints.map { raw in
                guard let obj = raw.objectValue,
                      let beat = obj.double("beat"),
                      let bpm = obj.double("bpm") else {
                    throw AgentError.invalid("Each tempoPoint requires beat and bpm.")
                }
                return RhythmTempoPoint(beat: max(0, beat), bpm: max(1, min(600, bpm)),
                                        rampToNext: obj.bool("rampToNext") ?? false)
            }.sorted { $0.beat < $1.beat }
        }

        // Melody notes
        if let melody = args.array("melody") {
            config.melody = try melody.map { raw in
                guard let obj = raw.objectValue,
                      let beat = obj.double("beat"),
                      let dur = obj.double("duration"),
                      let pitch = obj.int("midiPitch") else {
                    throw AgentError.invalid("Each melody note requires beat, duration, and midiPitch.")
                }
                return RhythmMelodyNote(
                    beat: RhythmFraction.approximating(max(0, beat)),
                    duration: RhythmFraction.approximating(max(1.0 / 64.0, dur)),
                    midiPitch: max(0, min(127, pitch)),
                    velocity: max(1, min(127, obj.int("velocity") ?? 88)),
                    tieToNext: obj.bool("tieToNext") ?? false
                )
            }
        }

        // Per-player edits via native ScoreToken
        while config.players.count < config.playerCount {
            config.players.append(RhythmPlayerConfig())
        }
        if let playerEdits = args.array("players") {
            for raw in playerEdits {
                guard let obj = raw.objectValue, let idx = obj.int("player"), (0...2).contains(idx) else {
                    throw AgentError.invalid("Each player entry requires player index 0, 1, or 2.")
                }
                while config.players.count <= idx { config.players.append(RhythmPlayerConfig()) }
                if let join = obj.int("joinBar") { config.players[idx].joinBar = max(1, min(4096, join)) }
                if let rep = obj.bool("repeatPhrase") { config.players[idx].repeatPhrase = rep }
                if let rs = obj.int("repeatStartBar") { config.players[idx].repeatStartBar = max(1, min(4096, rs)) }
                if let re = obj.int("repeatEndBar") { config.players[idx].repeatEndBar = max(0, min(4096, re)) }
                if let rc = obj.int("repeatCount") { config.players[idx].repeatCount = max(0, min(4096, rc)) }
                if let src = obj["phraseSourcePlayer"] {
                    if case .null = src { config.players[idx].phraseSourcePlayer = nil }
                    else if let s = src.intValue, (0...2).contains(s), s != idx {
                        config.players[idx].phraseSourcePlayer = s
                    }
                }
                if let phraseText = obj.string("phraseText") {
                    let parsed = try ScoreToken.parse(phraseText)
                    guard !parsed.isEmpty, parsed.allSatisfy({ !$0.isEmpty }) else {
                        throw AgentError.validation(L("玩家 \(idx) 主乐句不能为空。", "Player \(idx) phrase cannot be empty."))
                    }
                    try config.setPhrase(parsed, for: idx)
                }
                if let nextText = obj.string("nextPhraseText") {
                    let trimmed = nextText.trimmingCharacters(in: .whitespacesAndNewlines)
                    config.players[idx].nextPhrase = trimmed.isEmpty ? [] : try ScoreToken.parse(trimmed)
                }
            }
        }

        // Copy melody onsets into a player part
        if let copyObj = args.object("copyMelodyOnsets") {
            let playerIdx = copyObj.int("player") ?? 0
            let startBar = max(1, copyObj.int("startBar") ?? 1)
            let endBar = max(startBar, copyObj.int("endBar") ?? max(1, config.bars))
            let startBeat = RhythmFraction(numerator: (startBar - 1) * config.beatsPerBar, denominator: 1)
            let endBeat = RhythmFraction(numerator: endBar * config.beatsPerBar, denominator: 1)
            try config.copyMelodyOnsets(to: playerIdx, from: startBeat, through: endBeat)
        }

        // Import MIDI
        if let importObj = args.object("importMIDI"), let rawPath = importObj.string("path") {
            let url = try mediaPolicy.validateReadableFile(rawPath)
            let midi = try MIDIScoreIO.read(Data(contentsOf: url))
            if importObj.bool("importTempo") ?? true {
                config.bpm = max(1, min(600, midi.initialBPM))
                config.tempoPoints = midi.tempoPoints(firstBeat: config.firstBeat)
            }
            if importObj.bool("importMeter") ?? false {
                config.beatsPerBar = max(1, min(32, midi.numerator))
            }
            if let melodyTrack = importObj.int("melodyTrackIndex"),
               let track = midi.tracks.first(where: { $0.id == melodyTrack }) {
                config.melody = midi.melodyNotes(from: track)
            }
            if let clapMappings = importObj.array("clapTracks") {
                for mapRaw in clapMappings {
                    guard let m = mapRaw.objectValue,
                          let trackIdx = m.int("trackIndex"),
                          let playerIdx = m.int("player"), (0...2).contains(playerIdx),
                          let track = midi.tracks.first(where: { $0.id == trackIdx }) else { continue }
                    let grid = m.int("gridDenominator") ?? 16
                    let bars = midi.clapBars(from: track, meter: config.beatsPerBar, gridDenominator: grid)
                    while config.players.count <= playerIdx { config.players.append(RhythmPlayerConfig()) }
                    try config.setPhrase(bars, for: playerIdx)
                }
            }
        }

        // Export MIDI (pure read-side write to requested absolute path)
        if let exportPath = args.string("exportMIDIPath") {
            let trimmed = exportPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("/"), trimmed.lowercased().hasSuffix(".mid") else {
                throw AgentError.invalid("exportMIDIPath must be an absolute path ending with .mid")
            }
            let targetURL = URL(fileURLWithPath: trimmed).standardizedFileURL
            try PackageStore.safeComponents(targetURL)
            let midiData = MIDIScoreIO.write(config: config)
            if !dryRun {
                try midiData.write(to: targetURL, options: .atomic)
            }
            extraInfo["exportedMIDIPath"] = .string(targetURL.path)
            extraInfo["exportedMIDIBytes"] = .int(midiData.count)
        }

        // Patch raw JSON preserving unknown fields
        let oldKnown = try JSONValue.storing(original)
        let newKnown = try JSONValue.storing(config)
        game.settings = StudioToolTab.scorePatch(raw: game.settings, from: oldKnown, to: newKnown)
        if original.playerCount != config.playerCount {
            game.visuals = EnsembleTemplate.adapted(game.resolvedVisuals(ClapGameModule()),
                                                    from: original.playerCount, to: config.playerCount)
        }
        page.game = game
        project[loc] = page
        try project.validateStructure()

        // Run music duration & rhythm engine validation (non-fatal warning so author can adjust music next)
        do {
            try ClapGameModule().validation(game, duration: session.musicDuration(on: page))
        } catch {
            warnings.append(error.localizedDescription)
        }

        let changes = ProjectVersionChanges(current: sourceProject, version: project)
        let outcome = AgentTransactionOutcome(
            summary: summary.isEmpty ? L("AI 编辑拍掌乐谱", "AI edit rhythm score") : summary,
            dryRun: dryRun,
            beforeProject: sourceProject,
            afterProject: project,
            assetSession: session,
            createdIDs: [:],
            warnings: warnings,
            touchedPageIDs: [pageID],
            changes: changes
        )
        return (outcome, .object(extraInfo))
    }
}
