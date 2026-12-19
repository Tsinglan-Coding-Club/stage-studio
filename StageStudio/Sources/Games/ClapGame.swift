import AppKit
import SwiftUI

/// 仅缓存当前编辑器示意的谱面和事件。时间、图层、图片与声音不进入缓存。
struct ClapPreview {
    let config: RhythmConfig
    let dense: Bool
    var snapshot: RhythmSnapshot
}

private final class ClapPreviewCache {
    struct Key: Equatable {
        let settings: JSONValue
        let template: String
        let state: String
        let event: String?
        let player: Int
    }
    private let lock = NSLock()
    private var entry: (Key, ClapPreview)?
    func value(_ key: Key, make: () -> ClapPreview?) -> ClapPreview? {
        lock.lock(); defer { lock.unlock() }
        if let entry, entry.0 == key { return entry.1 }
        guard let preview = make() else { return nil }
        entry = (key,preview)
        return preview
    }
}

struct ClapGameModule: GameModule {
    private let cache = ClapPreviewCache()
    static let typeID = "org.stage.clap-rhythm.v1"
    let id = ClapGameModule.typeID
    var name: String { L("拍掌节奏", "Clap Rhythm") }
    var searchKeywords: String { "拍掌节奏 Clap Rhythm" }
    var inputHelp: String { L("Joy-Con 或键盘 J / K / L，空格也可供玩家 A 使用。", "Use Joy-Con or J / K / L. Player A can also use Space.") }
    let defaultPageNotes = "听到伴奏首拍后，用手柄或 J / K / L 启动。R 从头重播。"
    var editorTitle: String { L("谱面与玩法", "Score & Rules") }
    let icon = "music.quarternote.3"
    let requiresMusic = true
    let supportsFlight = true
    let pressSound: String? = "press"
    let templates = [
        GameTemplate(id:"plain", name:"纯节奏谱", detail:"无装饰 · 从空白样式开始", musicFile:"rhythm-hotpot.wav",
                     englishName:"Rhythm Only", englishDetail:"Start with a plain score", offersVisuals: true, musicDisplayName: "rhythm-practice.wav"),
        GameTemplate(id:"relay", name:"分声部接力", detail:"第 1、9、17 小节加入 · 24 小节", musicFile:"rhythm-hotpot.wav",
                     englishName:"Part Relay", englishDetail:"Enter at bars 1, 9 and 17 · 24 bars", musicDisplayName: "rhythm-practice.wav"),
        GameTemplate(id:"hotpot", name:"节奏火锅", detail:"三人分谱 · 24 小节 · 140 BPM", musicFile:"rhythm-hotpot.wav",
                     englishName:"Hot Pot Rhythm", englishDetail:"3 parts · 24 bars · 140 BPM", offersVisuals: true)
    ]
    let states = [GameSlot(id:"waiting",name:"等待",englishName:"Waiting"), .init(id:"preparing",name:"预备",englishName:"Count-In"),
                  .init(id:"playing",name:"游戏中",englishName:"Playing"), .init(id:"success",name:"成功",englishName:"Success"),
                  .init(id:"failure",name:"失败",englishName:"Failure"), .init(id:"result",name:"结算",englishName:"Outcome")]
    let events = [GameSlot(id:"press",name:"有效拍掌",englishName:"Clap Input"), .init(id:"start",name:"开局",englishName:"Round Start"),
                  .init(id:"preparationHit",name:"预备命中",englishName:"Count-In Hit"), .init(id:"hit",name:"拍掌命中",englishName:"Hit"),
                  .init(id:"miss",name:"漏拍",englishName:"Miss"), .init(id:"extra",name:"错拍或多拍",englishName:"Wrong or Extra Clap"), .init(id:"unison",name:"三人合拍",englishName:"Trio Unison"),
                  .init(id:"out",name:"出局",englishName:"Eliminated"), .init(id:"completed",name:"完成",englishName:"Completed"), .init(id:"unstarted",name:"未能开局",englishName:"No Start")]
    func builtInImageURL(_ slot: String) -> URL? {
        EnsembleTemplate.artwork(slot).map(StudioResources.artwork)
    }
    func triggerLead(_ action: GameAction, in visuals: GameVisuals, player: Int) -> Double {
        let flights = visuals.actions.filter { $0.motion == .flight && $0.event == "hit" && $0.enabled }
        return HotpotRenderer.triggerLead(action, flights: flights, player: player, combo: .max) ?? 0
    }
    var slots: [GameSlot] { EnsembleTemplate.make(count:3).objects.map { GameSlot(id:$0.id,name:$0.name) } }
    var metrics: [GameSlot] {
        var result = [GameSlot(id:"teamAccuracy",name:"全队正确率",englishName:"Team Accuracy")]
        for (i, name) in ["A","B","C"].enumerated() {
            for (key, label, english) in [("combo","连击","Combo"),("hits","命中数","Hits"),
                                           ("mistakes","错误拍数","Beats with Errors"),("score","得分","Score"),
                                           ("accuracy","正确率","Accuracy")] {
                result.append(GameSlot(id:"\(key).\(i)",name:name+" · "+label,englishName:name+" · "+english))
            }
        }
        return result
    }
    func defaultVisuals(for game: GameDocument) -> GameVisuals {
        let count = (try? game.settings.read(RhythmConfig.self).playerCount) ?? 3
        return EnsembleTemplate.make(count:count,neutral:game.templateID == "plain")
    }
    func makeDocument(template: String) throws -> GameDocument {
        guard templates.contains(where: { $0.id == template }) else { throw StudioError.invalid(L("找不到拍掌模板。", "Clap Rhythm template not found.")) }
        let config = EnsembleTemplate.makeScore(relay:template == "relay")
        return GameDocument(typeID:id,templateID:template,settings:try .storing(config),
                            visuals:EnsembleTemplate.make(count:config.playerCount,neutral:template != "hotpot"),typeVersion:version)
    }

    /// 只应用显式选择的外观模板；分谱、规则与自建对象保留。
    func applyingVisualTemplate(_ template: String, to game: GameDocument) throws -> GameDocument {
        guard templates.contains(where: { $0.id == template && $0.offersVisuals }) else {
            throw StudioError.invalid(L("找不到页面模板。", "Slide template not found."))
        }
        let count = try game.settings.read(RhythmConfig.self).playerCount
        let current = game.resolvedVisuals(self)
        let custom = current.objects.filter(\.custom)
        let ids = Set(custom.map(\.id))
        var design = EnsembleTemplate.make(count:count, neutral:template == "plain")
        design.objects += custom
        design.actions += current.actions.filter { ids.contains($0.target) }
        design.bindings += current.bindings.filter { ids.contains($0.target) }
        guard design.valid else {
            throw StudioError.invalid(L("图层或动作数已达上限，请先移除不需要的对象。", "Layer or action limit reached. Remove unused objects first."))
        }
        design.pitchedStaff = current.pitchedStaff
        if StudioLanguage.isEnglish { design = ExampleShow.englishBuiltInObjects(design) }
        var result = game
        result.visuals = design
        result.images = game.images.filter { ids.contains($0.key) }
        result.templateImages = game.templateImages?.filter { ids.contains($0.key) }
        result.hiddenSlots = game.hiddenSlots.intersection(ids)
        return result
    }

    func describe(_ game: GameDocument) -> String {
        guard let c = try? game.settings.read(RhythmConfig.self) else { return L("配置需要修复", "Check the game settings.") }
        let bars = c.bars == 0 ? L("全曲", "Full track") : L("\(c.bars) 小节", c.bars == 1 ? "1 bar" : "\(c.bars) bars")
        let players = L("\(c.playerCount) 人", c.playerCount == 1 ? "1 player" : "\(c.playerCount) players")
        return "\(players) · \(String(format: "%g", c.bpm)) BPM · \(c.beatsPerBar)/4 · \(bars)"
    }
    func validation(_ game: GameDocument, duration: Double?) throws {
        guard let duration else { throw StudioError.invalid(L("请选择一条可播放的伴奏。", "Choose a playable backing track.")) }
        let config = try game.settings.read(RhythmConfig.self)
        let trial = try RhythmEngine(config: config, duration: duration)
        let map = trial.tempoMap
        let bars = max(1, config.bars, config.simultaneousStart ? 1 : config.players.prefix(config.playerCount).map(\.joinBar).max() ?? 1)
        let required = map.time(atBeat: (2 + Double(bars)) * Double(config.beatsPerBar))
        guard config.bars == 0 || config.simultaneousStart || !config.players.prefix(config.playerCount).contains(where: { $0.joinBar > config.bars }) else {
            throw StudioError.invalid(L("有玩家的加入小节晚于正式段结束。", "A player is set to enter after the round ends."))
        }
        guard required <= duration + 1e-7 else {
            throw StudioError.invalid(String(format: L("音乐仅 %.2f 秒，最早开局也需要 %.2f 秒。请缩短正式段或更换伴奏。", "The track lasts %.2f s. Even the earliest start needs %.2f s. Shorten the round or change the track."), duration, required))
        }
    }
    func replacingMusic(_ game: GameDocument, rebuild: Bool) throws -> GameDocument {
        guard rebuild else { return game }
        var copy = game
        var config = try game.settings.read(RhythmConfig.self)
        config.players = (0..<3).map { index in
            let join = config.players.indices.contains(index) ? config.players[index].joinBar : 1
            return RhythmPlayerConfig(joinBar: join, phrase: [Array(repeating: RhythmNote(isRest: true), count: config.beatsPerBar)])
        }
        config.melody = []; config.waveformAnchors = []; config.rehearsal = nil
        config.tempoPoints = []; config.firstBeat = 0; config.offsetMS = 0
        copy.settings = try .storing(config)
        return copy
    }
    private func style(_ game: GameDocument, _ context: GameContext, config: RhythmConfig, dense: Bool) -> HotpotStyle {
        let v = game.visuals ?? EnsembleTemplate.make(count: config.playerCount, neutral: game.templateID == "plain")
        if !v.neutral { EnsembleArt.warm() }
        let frames = v.references.reduce(into:[UUID:NSImage]()) { $0[$1] = context.image($1) }
        return HotpotStyle(images: game.images.compactMapValues { context.image($0) },
                    originals: (game.templateImages ?? [:]).compactMapValues { context.image($0) }, hidden: game.hiddenSlots,
                    flightControl: .init(x: game.flight.controlX, y: game.flight.controlY),
                    flightDuration: game.flight.duration, strength: game.flight.strength, visuals: v, frames:frames, dense:dense)
    }
    func validation(_ game: GameDocument, duration: Double?, local: Bool) throws {
        if local, let duration {
            let config = try game.settings.read(RhythmConfig.self)
            if config.rehearsal != nil {
                _ = try RhythmEngine(config:config, duration:duration)
                return
            }
        }
        try validation(game, duration:duration)
    }
    func run(_ game: GameDocument, context: GameContext, local: Bool) throws -> GameRun {
        try validation(game, duration:context.musicDuration, local:local)
        var config = try game.settings.read(RhythmConfig.self)
        config.inputOffsetMS += context.localInputOffsetMS
        if local, config.rehearsal != nil, let duration = context.musicDuration {
            let look = style(game,context,config:config,dense: !StaffDensity.inspect(config).isEmpty)
            let trial = try ClapExcerptRuntime(config:config,duration:duration,style:look)
            return GameRun(runtime:trial,startTime:0,excerpt:trial.excerpt)
        }
        let engine = try RhythmEngine(config: config, duration: context.musicDuration ?? 0)
        var start = 0.0
        if local {
            engine.press(player: 0, at: max(0, engine.tempoMap.firstBeat + config.inputOffsetMS / 1000))
            guard let prep = engine.snapshot.preparationStart else { throw StudioError.invalid(L("选段不足以预备，请检查输入补偿与音乐长度。", "The selection is too short for the count-in. Check the input offset and track length.")) }
            start = prep
            engine.advance(to: prep)
        }
        let look = style(game, context, config: config, dense: !StaffDensity.inspect(config).isEmpty)
        return GameRun(runtime: ClapSession(engine: engine, style: look), startTime: start)
    }
    func restart(_ game: GameDocument, context: GameContext, at seconds: Double) throws -> GameRun {
        let run = try self.run(game, context: context, local: false)
        run.runtime.advance(to: seconds)
        return GameRun(runtime: run.runtime, startTime: seconds)
    }
    func illustration(_ game: GameDocument, context: GameContext, event: String?, time: Double) -> GameDrawing {
        guard let frame = preview(game, context:context, event:event, time:time) else { return { _ in } }
        var look = style(game,context,config:frame.config,dense:frame.dense)
        look.state = context.previewState
        return { HotpotRenderer.draw(in:$0,config:frame.config,snapshot:frame.snapshot,style:look) }
    }

    func preview(_ game: GameDocument, context: GameContext, event: String?, time: Double) -> ClapPreview? {
        let key = ClapPreviewCache.Key(settings:game.settings,template:game.templateID,state:context.previewState ?? "",
                                       event:event,player:context.selectedPlayer)
        guard var frame = cache.value(key, make: { makePreview(key) }) else { return nil }
        if event != nil {
            frame.snapshot.time += time.isFinite ? max(0,time) : 0
            if frame.snapshot.phase == .preparing, let map = frame.snapshot.tempoMap,
               let formal = frame.snapshot.formalStart, frame.snapshot.time < formal {
                frame.snapshot.countdown = max(1,Int(ceil(map.beat(atTime:formal)-map.beat(atTime:frame.snapshot.time)-1e-8)))
            }
        }
        return frame
    }

    private func makePreview(_ key: ClapPreviewCache.Key) -> ClapPreview? {
        guard var config = try? key.settings.read(RhythmConfig.self) else { return nil }
        let event = key.event, desired = key.state
        // 编辑模式只取样本轮可见的一段。编辑器的成绩、漏拍和动作不会进入播放会话。
        let count = config.playerCount
        config.bars = max(1, min(128, config.bars == 0 ? 24 : config.bars))
        config.maxMistakes = 0; config.inputOffsetMS = 0
        for i in config.players.indices { config.players[i].joinBar = min(config.bars, config.players[i].joinBar) }
        guard let engine = try? RhythmEngine(config:config,duration:86400) else { return nil }
        let map = engine.tempoMap
        engine.press(player:0,at:map.firstBeat)
        var sample = engine.snapshot
        let meter = config.beatsPerBar
        let demo = meter == 4 && config.bars >= 24 && key.template != "plain"
        let selected = max(0,min(count-1,key.player))
        let formal = map.beat(atTime:sample.formalStart ?? 0)
        var targetBeat = formal + (demo ? 81 : 0)
        if key.template == "relay", event == nil, desired.isEmpty,
           let nextJoin = sample.players.compactMap(\.joinTime).map({ map.beat(atTime:$0) }).filter({ $0 > formal + 0.001 }).min() {
            // 用真实分谱中第二组入场前的最后一拍区分两张模板。
            targetBeat = max(formal, nextJoin - 1)
        }
        // 编辑过的分谱中，第 21 小节不一定还有共同起音。模拟合拍时找实际交集。
        if event == "unison", count == 3 {
            var shared = Set(sample.players[0].targets.lazy.filter(\.requiresAttack).map(\.beat))
            for player in sample.players.dropFirst() {
                shared.formIntersection(player.targets.lazy.filter(\.requiresAttack).map(\.beat))
            }
            targetBeat = shared.filter { $0 >= targetBeat-1e-7 }.min() ?? shared.min() ?? targetBeat
        }
        let positions = sample.players.map { p in p.targets.firstIndex { $0.requiresAttack && $0.beat >= targetBeat-1e-7 } ?? p.targets.firstIndex(where:\.requiresAttack) }
        var target = map.time(atBeat:targetBeat)
        if let index = positions[selected], event != nil { target = sample.players[selected].targets[index].time }
        sample.time = target + (event == nil && demo ? 0.089 : 0)
        sample.phase = .playing
        sample.events.removeAll(keepingCapacity:true)
        var onsets = 0
        for i in sample.players.indices {
            let active = (sample.players[i].joinTime ?? target) <= sample.time
            sample.players[i].outcome = active ? .playing : .waiting
            if demo && active {
                sample.players[i].hits = [8,12,6][i]; sample.players[i].mistakes = [2,3,1][i]
                sample.players[i].combo = sample.players[i].hits
            }
            let displayHit = (event == nil && demo) || event == "unison" || (i == selected && event == "hit")
            let hitIndex = positions[i]
            for j in sample.players[i].targets.indices {
                let note = sample.players[i].targets[j]
                guard note.requiresAttack else { continue }
                if demo && note.time < target-0.001 {
                    sample.players[i].targets[j].state = .hit
                    if event == nil && target-note.time < 0.4 {
                        sample.events.append(.init(kind:.hit,player:i,time:note.time,targetID:j))
                    }
                }
                if hitIndex == j && abs(note.time-target)<0.001 {
                    if displayHit {
                        sample.players[i].targets[j].state = .hit
                        sample.events.append(.init(kind:.hit,player:i,time:target,targetID:j))
                        onsets += 1
                        if !demo { sample.players[i].hits = 1; sample.players[i].combo = 1 }
                    } else if i == selected && event == "miss" {
                        sample.players[i].targets[j].state = .miss
                        sample.players[i].mistakes += 1; sample.players[i].combo = 0
                    }
                }
            }
        }
        if onsets == 3 { sample.events.append(.init(kind:.unison,player:nil,time:target)) }
        sample.events.sort { $0.time < $1.time }
        if desired == "waiting" && event == nil {
            sample = RhythmSnapshot(tempoMap:map, time:map.firstBeat, players:Array(repeating:RhythmPlayerSnapshot(),count:count))
        } else if desired == "preparing" && event == nil || event == "start" || event == "preparationHit" {
            target = sample.preparationStart ?? 0; sample.time = target
            sample.phase = .preparing; sample.countdown = meter
            sample.events.removeAll()
            for i in sample.players.indices {
                sample.players[i].combo = 0; sample.players[i].hits = 0; sample.players[i].mistakes = 0
                for j in sample.players[i].targets.indices { sample.players[i].targets[j].state = .pending }
            }
        } else if event == "completed" || ["success","result"].contains(desired) { sample.phase = .completed }
        else if desired == "failure" { sample.phase = .failed }
        if let event, let kind = RhythmEventKind(rawValue:event), kind != .hit, kind != .unison {
            sample.events.append(.init(kind:kind,player:selected,time:target,targetID:positions[selected]))
            if kind == .out { sample.players[selected].outcome = .failure }
            if kind == .unstarted { sample.phase = .unstarted }
        }
        if !desired.isEmpty && event == nil { sample.events.removeAll() }
        return ClapPreview(config:config,dense:!StaffDensity.inspect(config).isEmpty,snapshot:sample)
    }

    func editor(for game: GameDocument, context: GameEditorContext) throws -> AnyView {
        let config = try game.settings.read(RhythmConfig.self)
        let oldCount = config.playerCount
        func document(_ config: RhythmConfig) -> GameDocument? {
            guard let data = try? JSONValue.storing(config) else { return nil }
            var edited = game; edited.settings = data
            if oldCount != config.playerCount {
                edited.visuals = EnsembleTemplate.adapted(game.resolvedVisuals(self), from:oldCount, to:config.playerCount)
            }
            return edited
        }
        let preview: ((RhythmConfig) -> Void)? = context.tryExcerpt.map { run in
            { latest in if let edited = document(latest) { run(edited) } }
        }
        return AnyView(ScoreEditor(config:config,musicURL:context.music,initialWorkspace:context.tool,localInputOffsetMS:context.localInputOffsetMS,tryExcerpt:preview,musicTitle:context.musicTitle,changeMusic:context.changeMusic,
                                   isActive: context.isActive, submissionID: context.submissionID, scoreReviewTarget: context.scoreReviewTarget, onDirtyChange: context.onDirtyChange, onClose: context.onClose, onRecoveryChange: context.onRecoveryChange) { latest in
            if let edited = document(latest) { context.apply(edited) }
        })
    }
}

final class ClapSession: GameRuntime {
    let engine: RhythmEngine
    let style: HotpotStyle
    private var consumed = 0
    init(engine: RhythmEngine, style: HotpotStyle) { self.engine = engine; self.style = style }
    var playerCount: Int { engine.config.playerCount }
    func press(player: Int, at seconds: Double) {
        engine.press(player: player, at: seconds)
    }
    func advance(to seconds: Double) { engine.advance(to: seconds) }
    func drainSignals() -> [GameSignal] {
        let events = engine.snapshot.events
        let pending = min(events.count, engine.emittedCount-consumed)
        consumed = engine.emittedCount
        return events.suffix(pending).map { e in
            var bar: Int?
            let targetTime: Double? = e.player.flatMap { player in
                guard engine.snapshot.players.indices.contains(player), let id = e.targetID,
                      engine.snapshot.players[player].targets.indices.contains(id) else { return nil }
                return engine.snapshot.players[player].targets[id].time
            }
            // 命中可早于小节首拍，漏拍在窗口结束后发出；归属以目标起音为准。
            let attributionTime = targetTime ?? e.time
            if let formal = engine.snapshot.formalStart, attributionTime >= formal - 1e-8 {
                let meter = Double(max(1, engine.config.beatsPerBar))
                let beat = engine.tempoMap.beat(atTime: attributionTime)
                let formalBeat = engine.tempoMap.beat(atTime: formal)
                let computed = 1 + Int(floor((beat - formalBeat + 1e-8) / meter))
                bar = engine.config.bars > 0 ? min(engine.config.bars, max(1, computed)) : max(1, computed)
            }
            return GameSignal(name: e.kind.rawValue, time: e.time, player: e.player,
                              detail: e.errorMS.map { String(format: "%+.1f ms", $0) },
                              errorMS: e.errorMS, bar: bar)
        }
    }
    var presentation: GamePresentation {
        let snapshot = engine.snapshot, config = engine.config, style = self.style
        let state: String
        var result: GameResult?
        switch snapshot.phase {
        case .waiting:
            state = snapshot.formalStart == nil ? L("等待拍掌", "Waiting for a clap") : L("等待玩家入场", "Waiting for players")
            if snapshot.time >= engine.duration { result = .unstarted }
        case .leadIn: state = L("等待预备", "Waiting for count-in")
        case .preparing: state = L("预备  \(snapshot.countdown ?? 0)", "Count-in  \(snapshot.countdown ?? 0)")
        case .playing: state = L("正式演奏", "Playing")
        case .completed: state = L("本轮完成", "Round complete"); result = .success
        case .failed: state = L("本轮结束", "Round over"); result = .failure
        case .unstarted: state = L("未能开局", "Round did not start"); result = .unstarted
        }
        func scores(unit: String) -> String {
            snapshot.players.map { item in
                "\(item.score) \(unit)   " + rhythmPercent(item.accuracy)
            }.joined(separator: "     ·     ")
        }
        let originalScore = scores(unit: config.cues.text("分", "pts"))
        let error: String?
        switch snapshot.rejection {
        case "insufficient_music": error = L("余下音乐不足，请从头重试", "Too little music left. Replay the slide.")
        case "before_chart": error = L("首拍尚未到达", "Wait for the first beat.")
        case "stale_input": error = L("已忽略过期输入", "Late input ignored.")
        default: error = nil
        }
        var presentation = GamePresentation(status: state, score: scores(unit: L("分", "pts")),
                                            originalScore: originalScore, feedback: error, result: result) { context in
            HotpotRenderer.draw(in: context, config: config, snapshot: snapshot, style: style)
        }
        let now = engine.tempoMap.beat(atTime: snapshot.time)
        let meter = Double(config.beatsPerBar)
        let original = Int(floor((now + 1e-8)/meter)) + 1
        let position = original < 1 ? L("前奏", "Intro") : L("原曲第 \(original) 小节", "Track bar \(original)")
        if let formal = snapshot.formalStart, snapshot.time >= formal {
            let bar = 1 + Int(floor((now - engine.tempoMap.beat(atTime: formal) + 1e-8)/meter))
            let current = config.bars > 0 ? min(config.bars, bar) : bar
            presentation.positionLabel = L("正式段第 \(current) 小节 · ", "Round bar \(current) · ") + position
        } else { presentation.positionLabel = position }
        presentation.waitingForStart = snapshot.phase == .waiting && snapshot.formalStart == nil
        presentation.playerStatuses = snapshot.players.enumerated().map { index, player in
            let join = !config.simultaneousStart && config.players.indices.contains(index) ? config.players[index].joinBar : 1
            switch player.outcome {
            case .waiting: return L("第 \(join) 小节加入", "Enters at bar \(join)")
            case .playing: return L("已加入 · \(player.combo) 连击", "Playing · \(player.combo)× combo")
            case .success: return L("完成 · \(player.score) 分", "Done · \(player.score) pts")
            case .failure: return L("出局 · \(player.mistakes) 错", "Out · \(player.mistakes) errors")
            }
        }
        return presentation
    }
}
