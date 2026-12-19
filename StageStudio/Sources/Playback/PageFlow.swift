import Foundation

enum PageDecision: Equatable {
    case next, retry, retryRound, jump(UUID), hold, endShow
}
struct PageOutcome: Equatable {
    var result: GameResult
    var policy: Settlement
    var position: Double
}

/// 按页新建，不安装延时回调。所有定时、音乐和结果触发在一次 tick 中仲裁。
struct PageFlow {
    let page: StagePage
    let sourceDuration: Double?
    private(set) var outcome: PageOutcome?
    private(set) var consumed = false
    var manualOverride = false {
        didSet { if manualOverride { automaticCancelled = true; clapCancelled = true; suppressedDeadlinePassed = false } }
    }
    private(set) var automaticCancelled = false
    private var clapReady = false
    private var clapCancelled = false
    private var suppressedDeadlinePassed = false
    private var permanentlyExpired = false
    private var waitingOnClapAfterHold = false
    let independent: Bool
    private(set) var lastTime = 0.0
    init(page: StagePage, sourceDuration: Double?, independent: Bool = false) {
        self.page = page
        self.sourceDuration = sourceDuration
        self.independent = independent
    }
    private var musicCue: MediaCue? {
        guard let layer = page.musicLayer else { return nil }
        return MediaCue(id: layer.id, url: URL(fileURLWithPath: "/"), kind: .music, start: layer.start,
                        duration: layer.duration, loop: layer.loop, trimStart: layer.trimStart,
                        loopStart: layer.loopStart, loopEnd: layer.loopEnd, loopCount: layer.loopCount)
    }
    var musicEnd: Double? {
        guard let cue = musicCue, let length = sourceDuration else { return nil }
        return cue.start + MediaTimeline.length(cue: cue, sourceDuration: length)
    }
    func musicTime(at elapsed: Double) -> Double? {
        guard let cue = musicCue, let length = sourceDuration else { return nil }
        return MediaTimeline.sourcePosition(cue: cue, sourceDuration: length, elapsed: elapsed)
    }
    func policy(for result: GameResult) -> Settlement {
        page.game?.policies[result.rawValue] ?? (independent ? .independentDefault : .liveDefault)
    }
    var acceptsResultClap: Bool {
        guard let outcome, (!consumed || waitingOnClapAfterHold), !clapCancelled, !manualOverride else { return false }
        return outcome.policy.timing == .nextClap || outcome.policy.action == .waitForClap || outcome.policy.allowClapRestart
    }
    mutating func receiveResultClap() {
        if acceptsResultClap {
            clapReady = true
            if waitingOnClapAfterHold { consumed = false; waitingOnClapAfterHold = false }
        }
    }
    var plannedDecision: PageDecision? {
        if waitingOnClapAfterHold { return .retryRound }
        guard !consumed else { return nil }
        if let outcome { return resultDecision(outcome.policy) }
        return page.advance == .manual || page.advance == .gameResult ? nil : .next
    }
    private func deadlinePassed(at time: Double, musicEnded: Bool?, musicPosition: Double?) -> Bool {
        let ended = musicEnded ?? (time >= (musicEnd ?? .infinity))
        if let outcome {
            if outcome.policy.action == .waitForClap || outcome.policy.timing == .nextClap { return false }
            switch outcome.policy.timing {
            case .manual, .nextClap: return false
            case .immediate: return true
            case .delay: return time + 1e-8 >= outcome.position + outcome.policy.delay
            case .musicEnd: return ended
            case .musicMarker: return (musicPosition ?? musicTime(at: time) ?? -.infinity) + 1e-8 >= outcome.policy.markerTime
            }
        }
        switch page.advance {
        case .manual, .gameResult: return false
        case .time: return time + 1e-8 >= page.advanceAt
        case .musicEnd: return ended
        case .musicPosition:
            if let musicPosition { return musicPosition + 1e-8 >= page.advanceAt }
            guard let layer = page.musicLayer else { return false }
            return time >= layer.start + max(0, page.advanceAt - layer.trimStart)
        }
    }
    /// 恢复只重装未来条件；接管期间已经到期的动作永久取消，直到离页或重开。
    mutating func resumeAutomatic(at time: Double, musicEnded: Bool? = nil, musicPosition: Double? = nil) {
        guard !manualOverride else { return }
        permanentlyExpired = permanentlyExpired || suppressedDeadlinePassed || deadlinePassed(at: time, musicEnded: musicEnded, musicPosition: musicPosition)
        automaticCancelled = permanentlyExpired
        clapCancelled = false; clapReady = false
    }
    @discardableResult mutating func settle(_ result: GameResult, at time: Double) -> Bool {
        guard page.game != nil, outcome == nil, !consumed else { return false }
        outcome = PageOutcome(result: result, policy: policy(for: result), position: time)
        return true
    }
    private func resultDecision(_ policy: Settlement) -> PageDecision {
        switch policy.action {
        case .inherit: return page.advance == .gameResult ? .next : .hold
        case .hold: return .hold
        case .next: return .next
        case .retry: return .retry
        case .retryRound, .waitForClap: return .retryRound
        case .endShow: return .endShow
        case .jump: return policy.destination.map(PageDecision.jump) ?? .hold
        }
    }
    mutating func tick(at time: Double, forceResult: Bool = false, musicEnded: Bool? = nil, musicPosition: Double? = nil) -> PageDecision? {
        guard !consumed, time.isFinite, time >= lastTime else { return nil }
        lastTime = time
        if manualOverride && deadlinePassed(at: time, musicEnded: musicEnded, musicPosition: musicPosition) { suppressedDeadlinePassed = true }
        guard forceResult || (!manualOverride && (!automaticCancelled || (clapReady && outcome?.policy.allowClapRestart == true))) else { return nil }
        let ended = musicEnded ?? (time >= (musicEnd ?? .infinity))
        let decision: PageDecision
        if let outcome, outcome.policy.action != .inherit || page.advance == .gameResult {
            if !forceResult {
                if clapReady && outcome.policy.allowClapRestart {
                    consumed = true; return .retryRound
                }
                if outcome.policy.action == .waitForClap && !clapReady { return nil }
                switch outcome.policy.timing {
                case .immediate: break
                case .delay: guard time + 1e-8 >= outcome.position + outcome.policy.delay else { return nil }
                case .musicEnd: guard ended else { return nil }
                case .manual: guard outcome.policy.action == .waitForClap && clapReady else { return nil }
                case .nextClap: guard clapReady else { return nil }
                case .musicMarker: guard (musicPosition ?? musicTime(at: time) ?? -.infinity) + 1e-8 >= outcome.policy.markerTime else { return nil }
                }
            }
            decision = resultDecision(outcome.policy)
        } else {
            switch page.advance {
            case .manual, .gameResult: return nil
            case .time: guard time >= page.advanceAt else { return nil }
            case .musicPosition:
                if let musicPosition { guard musicPosition + 1e-8 >= page.advanceAt else { return nil } }
                else {
                    guard let layer = page.musicLayer, sourceDuration != nil,
                          time >= layer.start + max(0, page.advanceAt - layer.trimStart) else { return nil }
                }
            case .musicEnd: guard ended else { return nil }
            }
            decision = .next
        }
        consumed = true
        if decision == .hold, outcome?.policy.allowClapRestart == true { waitingOnClapAfterHold = true }
        return decision
    }
}

struct PlaybackPlan {
    let page: StagePage
    var cues: [MediaCue] = []
    var eventSounds: [String: URL] = [:]
    var pressURL: URL?
    var musicDuration: Double?
    var gameModule: GameModule?
    init(page: StagePage, assets: StudioAssets, local: Bool = false) throws {
        self.page = page
        if let game = page.game {
            let module = try GameRegistry.standard.require(game.typeID)
            guard game.dataVersion <= module.version else {
                throw StudioError.invalid(L("游戏类型「\(game.typeID)」数据版本 \(game.dataVersion) 高于已安装版本 \(module.version)。原始数据已保留，请升级类型后再演出。", "Game type “\(game.typeID)” uses data version \(game.dataVersion). The installed version is \(module.version). Your data is intact. Update this game type before presenting."))
            }
            gameModule = module
        }
        for layer in page.layers where !layer.hidden {
            if layer.kind == .text || layer.kind == .game { continue }
            guard let id = layer.assetID, let path = assets.url(id) else {
                throw StudioError.invalid(L("未找到“\(layer.name)”的素材。", "Can’t find the asset for “\(layer.name)”."))
            }
            if layer.kind == .image {
                guard assets.image(id) != nil else { throw StudioError.invalid(L("无法显示“\(layer.name)”。", "Can’t display “\(layer.name)”.")) }
                continue
            }
            guard let length = assets.duration(id), length > layer.trimStart else {
                throw StudioError.invalid(L("“\(layer.name)”不可播放或入点超出素材长度。", "“\(layer.name)” can’t play, or its in point is past the end of the asset."))
            }
            if layer.id == page.musicLayer?.id {
                musicDuration = length
                if gameModule?.requiresMusic == true, layer.loop, layer.loopStart != nil || layer.loopEnd != nil {
                    throw StudioError.invalid(L("计分游戏的主伴奏不能循环局部音频，请使用谱面乐句循环或普通页音乐循环。", "A scored game can’t loop part of its backing track. Loop a score phrase or use a music loop on a standard slide."))
                }
                if gameModule?.requiresMusic == true, layer.start != 0 || layer.trimStart != 0 || layer.duration != 0 {
                    throw StudioError.invalid(L("游戏主伴奏须从 0 开始并保留全长。", "The game’s backing track must start at 0 and play in full."))
                }
            }
            let kind: MediaKind = layer.kind == .video ? .video : layer.kind == .music ? .music : .sound
            cues.append(MediaCue(id: layer.id, url: path, kind: kind, start: layer.start, duration: layer.duration,
                                 volume: layer.volume, fadeIn: layer.fadeIn, fadeOut: layer.fadeOut,
                                 loop: layer.loop, trimStart: layer.trimStart, loopStart: layer.loopStart, loopEnd: layer.loopEnd, loopCount: layer.loopCount, title: layer.name, mix: layer.mix ?? ChannelMix()))
        }
        if let game = page.game, let module = gameModule {
            try module.validation(game, duration: musicDuration, local:local)
            for (name, id) in game.sounds {
                guard let url = assets.url(id) else { throw StudioError.invalid(L("找不到事件音效。", "An event sound is missing.")) }
                if name == module.pressSound { pressURL = url } else { eventSounds[name] = url }
            }
            for id in game.allImageIDs where assets.image(id) == nil { throw StudioError.invalid(L("游戏图片无法读取。", "A game image can’t be read.")) }
            for policy in game.policies.values {
                if policy.screen == .picture {
                    guard let id = policy.pictureID, assets.image(id) != nil else { throw StudioError.invalid(L("结算备用图片无法读取。", "The backup image for this outcome can’t be read.")) }
                }
                if policy.audio == .switchMusic, policy.musicID.flatMap(assets.url) == nil { throw StudioError.invalid(L("未指定可播放的结算音乐。", "Choose a playable track for outcome music.")) }
            }
        }
    }
    static func concerns(in project: StageProject, assets: StudioAssets) -> [String] {
        var messages: [String] = []
        inspect(in: project, assets: assets) { page, message, _ in
            messages.append((page.map { L("「\($0.name)」", "“\($0.name)” · ") } ?? "") + message)
        }
        return messages
    }

    /// 预检、命令行与模板库共用同一份校验。保留页面编号，重名页也能精确定位。
    enum ConcernKind { case error, warning, branch }
    static func inspect(in project: StageProject, assets: StudioAssets,
                        onPlan: (PlaybackPlan) -> Void = { _ in },
                        report: (StagePage?, String, ConcernKind) -> Void) {
        let ids = Set(project.pages.map(\.id))
        do { try project.validateStructure() }
        catch {
            // 未登记的依赖也要保留页号，不能靠可能重名的页面标题反查。
            let registered = Set(project.assets.map(\.id))
            let missing = project.pages.filter { !project.assetIDs(for: $0).isSubset(of: registered) }
            if missing.isEmpty { report(nil, error.localizedDescription, .error) }
            for page in missing { report(page, L("有素材未登记，请重新指定素材。", "An asset is missing from the library. Relink it."), .error) }
            return
        }
        for stored in project.pages {
            let page = project.resolvedPage(stored)
            func warn(_ issue: String) { report(page, issue, .warning) }
            func branch(_ issue: String) { report(page, issue, .branch) }
            do {
                let plan = try PlaybackPlan(page: page, assets: assets)
                onPlan(plan)
                for cue in plan.cues {
                    guard let layer = page.layers.first(where: { $0.id == cue.id }),
                          let length = layer.assetID.flatMap(assets.duration) else { continue }
                    let span = MediaPlaybackPlan(cue: cue, sourceDuration: length)
                    if span.lower < cue.trimStart || span.upper <= span.lower || (cue.loop && span.upper > length) {
                        report(page, L("“\(layer.name)”循环范围无效，请核对入点与素材时长。", "Invalid loop range for “\(layer.name)”. Check the in point and asset duration."), .error)
                    }
                }
            } catch { report(page, error.localizedDescription, .error) }
            if [.musicPosition, .musicEnd].contains(page.advance), page.musicLayer == nil { warn(L("未绑定音乐，无法自动翻页。", "Link a music track to advance automatically.")) }
            if let layer = page.musicLayer, let duration = layer.assetID.flatMap(assets.duration) {
                if page.advance == .musicPosition && !markerReachable(page.advanceAt, layer: layer, duration: duration) {
                    warn(L("指定音乐位置超出可播放范围。", "The music position is outside the playback range."))
                }
                if page.advance == .musicEnd && layer.loop && layer.duration == 0 && layer.loopCount == 0 {
                    warn(L("音乐会无限循环，请手动放行或限定时长。", "The music loops indefinitely. Exit the loop manually or set a duration."))
                }
            }
            if page.advance == .gameResult && page.game == nil { warn(L("此页没有可触发翻页的游戏。", "This slide has no game to trigger automatic advance.")) }
            if page.game != nil && page.layers.first(where: { $0.kind == .game })?.hidden == true {
                warn(L("游戏画面已隐藏，输入与音乐仍会运行。", "The game is hidden. Input and music remain active."))
            }
            for result in GameResult.allCases {
                guard let policy = page.game?.policy(for: result) else { continue }
                let title = result.title
                let retry = [.retry, .retryRound, .waitForClap].contains(policy.action)
                    || (policy.action == .jump && policy.destination == page.id) || policy.allowClapRestart
                if policy.action == .jump, policy.destination.map({ ids.contains($0) }) != true { branch(L("\(title)后跳转目标不存在。", "\(title) · The jump target is missing.")) }
                if policy.audio == .switchMusic && ([ResultAction.retryRound, .waitForClap].contains(policy.action) || policy.allowClapRestart) {
                    branch(L("\(title)切换结算音乐后无法保持原曲重开本轮，请改为整页重播。", "\(title) · Switching music prevents a retry on the original track. Use Replay Slide."))
                }
                if retry && policy.timing != .manual && policy.retryLimit == 0 {
                    branch(L("\(title)自动重试次数为零，将直接执行用尽后的动作。", "\(title) · Automatic retries are set to zero. The fallback action will run immediately."))
                }
                if retry && policy.exhaustedAction == .jump {
                    if policy.exhaustedDestination.map({ ids.contains($0) }) != true { branch(L("\(title)重试用尽后的跳转目标不存在。", "\(title) · The jump target after the last retry is missing.")) }
                    else if policy.exhaustedDestination == page.id { branch(L("\(title)重试用尽后不能再次跳回本页，演出将停留等待人工操作。", "\(title) · After the last retry, the show can’t jump back to this slide. It will wait for the operator.")) }
                }
                guard [.musicMarker, .musicEnd].contains(policy.timing) else { continue }
                if [.stop, .fade, .switchMusic].contains(policy.audio) {
                    branch(L("\(title)后原曲将停止、淡出或切换，请改用停留时间或操作员指令。", "\(title) · The original track will stop, fade out or change. Use a delay or a manual cue."))
                } else if policy.timing == .musicMarker {
                    let track = policy.markerTrackID.map { id in page.layers.first { $0.id == id && $0.kind == .music && !$0.hidden } } ?? page.musicLayer
                    guard let track else { branch(L("\(title)等待的音乐标记没有可用音轨。", "\(title) · The music marker has no available track.")); continue }
                    if let length = track.assetID.flatMap(assets.duration), !markerReachable(policy.markerTime, layer: track, duration: length, release: policy.audio == .naturalEnd) {
                        branch(L("\(title)等待的音乐标记超出可播放范围。", "\(title) · The music marker is outside the playback range."))
                    }
                } else if page.musicLayer == nil || (page.musicLayer?.loop == true && page.musicLayer?.duration == 0 && page.musicLayer?.loopCount == 0 && policy.audio != .naturalEnd) {
                    branch(L("\(title)后没有可达的音乐结束点。", "\(title) · Playback can’t reach the end of the music."))
                }
            }
        }
        // 自动跳转还可能经普通页的定时翻页返回。只从有跳转的游戏页查环，手动停留会截断路径。
        let pages = project.pages
        var edges: [UUID: Set<UUID>] = [:]
        var jumps = Set<UUID>()
        for (index, page) in pages.enumerated() {
            let next = pages.indices.contains(index + 1) ? pages[index + 1].id : nil
            if let next, page.advance == .time || ([.musicEnd, .musicPosition].contains(page.advance) && page.musicLayer != nil) {
                edges[page.id, default: []].insert(next)
            }
            for policy in page.game?.policies.values ?? Dictionary<String, Settlement>().values
                where ![ResultTiming.manual, .nextClap].contains(policy.timing) {
                if policy.action == .jump, let target = policy.destination, target != page.id, ids.contains(target) {
                    edges[page.id, default: []].insert(target)
                    jumps.insert(page.id)
                }
                if let next, policy.action == .next || (policy.action == .inherit && page.advance == .gameResult) {
                    edges[page.id, default: []].insert(next)
                }
            }
        }
        for page in pages where jumps.contains(page.id) {
            var pending = Array(edges[page.id] ?? []), visited = Set<UUID>()
            while let id = pending.popLast() {
                if id == page.id { report(page, L("自动结算跳转构成循环，请确认人工退出条件。", "Automatic outcome jumps form a loop. Check how the operator can exit it."), .branch); break }
                if visited.insert(id).inserted { pending.append(contentsOf: edges[id] ?? []) }
            }
        }
    }

    private static func markerReachable(_ time: Double, layer: StageLayer, duration: Double, release: Bool = false) -> Bool {
        guard time >= layer.trimStart && time <= duration else { return false }
        var elapsed = time - layer.trimStart
        if layer.loop && !release && time > (layer.loopEnd ?? duration) {
            guard layer.loopCount > 0 else { return false }
            elapsed += Double(layer.loopCount - 1) * ((layer.loopEnd ?? duration) - (layer.loopStart ?? layer.trimStart))
        }
        return layer.duration == 0 || elapsed <= layer.duration
    }
}
