import AppKit
import Combine

enum ShowMode { case page, local, show }

/// 只拥有演出快照。控制台和观众屏读取同一帧，排练退出不会写回编辑器选区。
final class ShowPlayer: ObservableObject {
    let project: StageProject
    let pages: [StagePage]
    let assets: StudioAssets
    let mode: ShowMode
    let silent: Bool
    let preferredAudioUID: String?
    let log: PerformanceLog?
    private var syncBaseline=0
    func logRoute(_ detail:String, output:Bool) {
        log?.change(detail,routing:output,at:clock(),page:index,time:time)
    }
    func record(_ category:String,_ detail:String="") {
        log?.record(category,detail:detail,at:clock(),page:index,time:time)
    }
    private func closePageLog() {
        guard log != nil else {return}
        log?.resetInterval()
        if let deck=transport as? MediaDeck {
            record("音频重排","本页 \(max(0,deck.scheduleResyncCount-syncBaseline)) 次")
        }
    }
    let localInputOffsetMS: Double
    private func context(_ page: StagePage) -> GameContext {
        var context = assets.gameContext(page)
        context.localInputOffsetMS = localInputOffsetMS
        return context
    }
    let objectWillChange = ObservableObjectPublisher()
    private(set) var index: Int
    private(set) var time = 0.0
    private(set) var paused = false {
        // 停下后不会再推送下一帧。暂停、选段结束和媒体中断都必须单独确认最后一帧。
        didSet { if paused && !oldValue { programRevision &+= 1 } }
    }
    private(set) var awaitingMedia = false
    private var recoveringMedia = false
    private(set) var blackout = false
    private(set) var blackoutFadeDuration = 0.0
    private(set) var backupVisible = false
    private(set) var error: String?
    private(set) var flow: PageFlow
    private(set) var status = L("准备就绪", "Ready")
    private(set) var lastSignal = ""
    private(set) var generation = 0
    private(set) var programRevision = 0
    private(set) var presentation: GamePresentation?
    private(set) var stopped = false
    private var runtime: GameRuntime?
    private(set) var excerpt: GameExcerpt?
    private var resultImage: NSImage?
    // 备用图和结算定格复用一组对象标识。图片本身的身份仍由输出缓存核对。
    private let snapshotPage = StagePage(name: "Snapshot", layers: [
        StageLayer(kind: .image, name: "Still", assetID: UUID(), transform: .full)
    ])
    private var backupImage: NSImage?
    var hasBackupImage: Bool { backupImage != nil }
    private var roundStartPosition = 0.0
    private var automaticRetries = 0
    private var handlingAutomatic = false
    private var resultClapHost = -Double.infinity
    var onEndShow: (() -> Void)?
    private var plan: PlaybackPlan?
    private var transport: PlaybackTransport?
    private var visualizerFilters: [UUID: VisualizerSpectrumFilter] = [:]
    private var externalReceivers: [String: ExternalFrameLease] = [:]
    private var previous: NSImage?
    private var previousScene: MagicMoveSnapshot?
    private var animationState = AnimationTriggerState()
    let liveMixer = LiveMixerSession()
    let outputMeter = ProgramMonitor()
    let statistics = ShowStatistics()
    private var nextStageCue = 0
    var pageMixVolume: Double = 1 {
        didSet { transport?.masterVolume = effectiveVolume; objectWillChange.send() }
    }
    private var effectiveVolume: Double {
        guard pageMixVolume.isFinite, volume.isFinite else { return 0 }
        return min(1, max(0, volume)) * min(1, max(0, pageMixVolume))
    }
    var mixerChannels: [MixerChannel] { transport?.mixerChannels ?? [] }
    func setChannelMix(for cueID: UUID, volume: Double, mix: ChannelMix) {
        guard !stopped, !inChange, volume.isFinite, mix.pan.isFinite else { return }
        transport?.setChannelMix(for: cueID, volume: min(1, max(0, volume)), mix: mix)
        objectWillChange.send()
    }
    var nextAnimationStep: Int? { animationState.nextStep(on: page) }
    var canAdvanceAnimation: Bool {
        !paused && !awaitingMedia && !stopped && !inChange && !mediaRecoveryRequired && nextAnimationStep != nil
    }
    func advanceAnimation() {
        guard canAdvanceAnimation, let step = nextAnimationStep,
              animationState.advance(on: page, at: time) else { return }
        programRevision &+= 1
        record("手动动画", "第 \(step) 步")
        publish()
    }
    private func refreshAnimationState() {
        let position = animationState.needsMusicTime ? page.musicLayer.flatMap { transport?.position(for: $0.id) } : nil
        let end = animationState.needsMusicTime && hasMusicEnded() == true ? musicTime : nil
        animationState.update(page: page, time: time, musicTime: position, musicEndedAt: end)
        if let cues = page.stageCues {
            while nextStageCue < cues.count && cues[nextStageCue].time <= time {
                record("舞台提示", cues[nextStageCue].text)
                nextStageCue += 1
            }
        }
    }
    private var timer: Timer?
    private var startPosition = 0.0
    private var loopIndex = 0
    private var inChange = false
    private var lastNavigation = -Double.infinity
    private var lastRefresh = -Double.infinity
    private var scheduledPage: (Int, PlaybackTransport)?
    private var warmGeneration = 0
    private var warming = false
    private(set) var warmupWarning: String?
    private let makeTransport: () -> PlaybackTransport
    private let automated: Bool
    private let clock: () -> Double
    private var inputs = PlaybackInputQueue()
    var onFrame: ((RenderFrame) -> Void)?
    var volume: Double = 1 {
        didSet { transport?.masterVolume = effectiveVolume; objectWillChange.send() }
    }
    var page: StagePage { pages[index] }
    var nextPage: StagePage? { pages.indices.contains(index+1) ? pages[index+1] : nil }
    var latency: Double { transport?.outputLatency ?? 0 }
    var musicStatus: PlaybackMusicStatus? {
        let current = transport?.musicStatus(for: nil)
        guard var reading = current?.switched == true ? current : page.musicLayer.flatMap({ transport?.musicStatus(for: $0.id) }) ?? current else { return nil }
        if reading.switched, let asset = project.assets.first(where: { assets.url($0.id) == reading.url }) { reading.title = asset.name }
        return reading
    }
    func trackStatus(for id: UUID) -> PlaybackMusicStatus? { transport?.musicStatus(for: id) }
    var mediaRecoveryRequired: Bool { error != nil || transport?.lastError != nil }
    var musicTime: Double? { musicStatus?.position ?? flow.musicTime(at: time) }
    var musicLength: Double? { musicStatus?.duration ?? flow.sourceDuration }
    var automaticRetriesRemaining: Int? {
        guard let outcome = flow.outcome, let decision = flow.plannedDecision,
              outcome.policy.timing != .manual, outcome.policy.timing != .nextClap,
              outcome.policy.action != .waitForClap, isRetry(decision) else { return nil }
        return max(0, outcome.policy.retryLimit - automaticRetries)
    }
    var pendingDecision: PageDecision? {
        if flow.manualOverride { return nil }
        if flow.automaticCancelled { return flow.acceptsResultClap ? .retryRound : nil }
        guard let decision = flow.plannedDecision else { return nil }
        let automatic = flow.outcome?.policy.timing != .manual && flow.outcome?.policy.timing != .nextClap && flow.outcome?.policy.action != .waitForClap
        return resolve(decision, automatic: automatic)
    }
    var canReceive: Bool { !excerptEnded && !paused && !awaitingMedia && transport?.isPlaying == true && !stopped && !inChange && !mediaRecoveryRequired && (flow.outcome == nil || flow.acceptsResultClap) }
    var canAbortRound: Bool { page.game != nil && flow.outcome == nil && canReceive }
    var canRetryRound: Bool {
        page.game != nil && !stopped && !inChange && !awaitingMedia && !mediaRecoveryRequired && musicStatus?.switched != true
    }
    var excerptEnded: Bool { excerpt?.elapsedAtEnd.map { time >= $0 } ?? false }
    var playerCount: Int { runtime?.playerCount ?? 0 }
    var canAdvance: Bool { nextPage != nil }
    var canBack: Bool { index > 0 }
    var transitionProgress: Double {
        previous == nil || page.transitionDuration <= 0 ? 1 : min(1, max(0, (time - startPosition) / page.transitionDuration))
    }

    init(project: StageProject, assets: StudioAssets, start: UUID, mode: ShowMode, silent: Bool = false,
         time: Double = 0, localInputOffsetMS: Double = 0, preferredAudioUID: String? = nil, initialVolume: Double = 1, automated: Bool = true, factory: (() -> PlaybackTransport)? = nil,
         clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) throws {
        try project.validateStructure()
        self.project = project; self.assets = assets; self.pages = project.pages.map { project.resolvedPage($0) }
        self.localInputOffsetMS = localInputOffsetMS
        self.preferredAudioUID = preferredAudioUID
        self.mode = mode; self.silent = silent; self.automated = automated; self.clock = clock
        self.volume = initialVolume.isFinite ? max(0,min(1,initialVolume)):0
        log = mode == .show ? PerformanceLog(project:project,silent:silent,start:clock()):nil
        let audioUID = preferredAudioUID
        self.makeTransport = factory ?? { silent ? SilentTransport() as PlaybackTransport : MediaDeck(outputEnabled: true, preferredOutputUID: audioUID) as PlaybackTransport }
        guard let position = project.pages.firstIndex(where: { $0.id == start }) else { throw StudioError.invalid(L("起始页已移除。", "The starting slide has been removed.")) }
        self.index = position
        self.flow = PageFlow(page: pages[position], sourceDuration: nil, independent: mode != .show)
        self.backupImage = project.backupAssetID.flatMap(assets.preparedImage)
        try enter(position, at: mode == .page ? time : 0)
        if automated {
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }
    deinit { timer?.invalidate(); transport?.stop() }

    private func prepare(_ player: PlaybackTransport, for plan: PlaybackPlan) throws {
        player.masterVolume = effectiveVolume
        try player.prepare(cues: plan.cues, clapURL: plan.pressURL, eventSounds: plan.eventSounds)
        try prepareResults(player, for: plan.page)
    }

    private func prepareResults(_ player: PlaybackTransport, for page: StagePage) throws {
        for policy in page.game?.policies.values ?? Dictionary<String, Settlement>().values {
            if let id = policy.musicID {
                guard let url = assets.url(id) else { throw StudioError.invalid(L("结算音乐缺失。", "Outcome music is missing.")) }
                try player.preloadMusic(url: url)
            }
            if let id = policy.resultSoundID {
                guard let url = assets.url(id) else { throw StudioError.invalid(L("结算音效缺失。", "The outcome sound is missing.")) }
                try player.preloadResult(url: url)
            }
        }
    }
    /// 仅预热即将使用的一页。令牌过期的结果直接释放，不会恢复旧页的声音。
    private func warmNext() {
        warmGeneration += 1
        scheduledPage = nil
        warmupWarning = nil
        guard !warming, automated, mode == .show, let nextPage else { return }
        let plan: PlaybackPlan
        do { plan = try PlaybackPlan(page:nextPage,assets:assets) }
        catch { warmupWarning = L("下一页无法预载 · ", "Can’t preload the next slide · ") + error.localizedDescription; return }
        assets.warmImages(nextPage)
        _ = assets.nextFrame(nextPage)
        guard !plan.cues.isEmpty || plan.pressURL != nil || !plan.eventSounds.isEmpty || nextPage.game != nil else { return }
        warming = true
        let token = warmGeneration, nextIndex = index + 1
        let resultMusic = plan.page.game?.policies.values.compactMap { $0.musicID.flatMap(assets.url) } ?? []
        let resultSounds = plan.page.game?.policies.values.compactMap { $0.resultSoundID.flatMap(assets.url) } ?? []
        let deck = makeTransport()
        deck.masterVolume = volume
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try deck.prepare(cues: plan.cues, clapURL: plan.pressURL, eventSounds: plan.eventSounds)
                for url in resultMusic { try deck.preloadMusic(url: url) }
                for url in resultSounds { try deck.preloadResult(url: url) }
            }
            catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.warming = false
                    if self.warmGeneration != token && !self.stopped { self.warmNext() }
                    else if !self.stopped {
                        self.warmupWarning = L("下一页预载失败 · ", "Next slide preload failed · ") + error.localizedDescription
                        self.objectWillChange.send()
                    }
                }
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.warming = false
                guard !self.stopped else { return }
                guard self.warmGeneration == token else { self.warmNext(); return }
                self.scheduledPage = (nextIndex, deck)
            }
        }
    }

    private func enter(_ target: Int, at requestedTime: Double = 0) throws {
        guard pages.indices.contains(target), !inChange, !stopped else { return }
        inChange = true
        defer { inChange = false; objectWillChange.send() }
        let dest = pages[target]
        let retainedOverride = generation > 0 && target == index && flow.manualOverride
        if generation>0 {closePageLog()}
        awaitingMedia = false; recoveringMedia = false
        let continuing = target == index + 1 && dest.game == nil && page.game == nil && dest.musicLayer?.continueAcrossPages == true
            && dest.musicLayer?.assetID != nil && dest.musicLayer?.assetID == page.musicLayer?.assetID
        let retained = continuing ? transport : nil
        let last = transport != nil && dest.transition != .cut && dest.transitionDuration > 0
            ? frame(curtain: false) : nil
        let move = dest.transition == .magicMove
            ? last.flatMap { MagicMoveSnapshot(previous: $0, destination: dest) } : nil
        let frozen = (move?.previous ?? last).map { StageRenderer.image($0, width: 2560) }
        // 先关闭旧页，失败时保留可恢复的静帧，禁止旧页计时继续驱动跳转。
        if retained == nil { transport?.stop() }; transport = nil; runtime = nil; presentation = nil
        resultImage = nil
        inputs = PlaybackInputQueue()
        generation += 1; index = target; lastSignal = ""; error = nil; status = L("准备中", "Preparing")
        previousScene = move
        statistics.breakSample()
        nextStageCue = 0
        previous = frozen; time = 0; startPosition = 0; loopIndex = 0; paused = false
        record("进入页面", generation == 1 ? "开始放映" : (handlingAutomatic ? "自动推进" : "人工切页或重播"))
        flow = PageFlow(page: dest, sourceDuration: assets.musicDuration(on: dest), independent: mode != .show)
        flow.manualOverride = retainedOverride
        animationState.reset(for: dest, musicDuration: flow.sourceDuration)
        pageMixVolume = dest.mixVolume ?? 1
        excerpt = nil
        let plan = try PlaybackPlan(page: dest, assets: assets,local:mode == .local)
        self.plan = plan
        if mode == .show { assets.warmImages(dest) }
        if let module = plan.gameModule, let game = dest.game {
            let run = try module.run(game, context: context(dest), local: mode == .local)
            startPosition = run.startTime; runtime = run.runtime; excerpt = run.excerpt
            presentation = run.runtime.presentation
        } else { startPosition = max(0, requestedTime) }
        let next: PlaybackTransport
        if let excerpt {
            let excerptDeck = ExcerptTransport(excerpt:excerpt,silent:silent,clock:clock)
            excerptDeck.masterVolume = effectiveVolume
            try excerptDeck.prepare(cues: plan.cues.filter { $0.id == dest.musicLayer?.id },
                                    clapURL:plan.pressURL,eventSounds:plan.eventSounds)
            next = excerptDeck
        } else if let retained {
            next = retained
            if let live = retained as? MediaDeck, let prepared = scheduledPage, prepared.0 == target,
               let warmed = prepared.1 as? MediaDeck {
                try live.adoptPreparedPage(warmed)
            } else {
                try next.prepare(cues: plan.cues, clapURL: plan.pressURL, eventSounds: plan.eventSounds, preservingMusic: true)
                try prepareResults(next, for: dest)
            }
        } else if let prepared = scheduledPage, prepared.0 == target {
            next = prepared.1
        } else {
            next = makeTransport()
            try prepare(next, for: plan)
        }
        next.masterVolume = effectiveVolume
        time = startPosition
        if let cues = dest.stageCues { nextStageCue = cues.firstIndex { $0.time >= startPosition } ?? cues.count }
        inputs.reset(at: startPosition)
        roundStartPosition = startPosition
        resultClapHost = clock()
        transport = next
        if log != nil {syncBaseline=(next as? MediaDeck)?.scheduleResyncCount ?? 0}
        // 静音首帧与矢量图首次解码可能阻塞界面。独立音轨先完成这一步再起钟，
        // 免得第一次进入游戏时首拍已经过去。续播轨保持原来的音乐时间。
        if retained == nil {warmNext()}
        visualizerFilters.removeAll()
        syncExternalReceivers(for: dest)
        if generation == 1, mode == .show, automated {
            assets.warmNearbyImages(pages.dropFirst(index + 2))
        }
        try next.play(from: time, atHostUptime: nil)
        refreshAnimationState()
        updateReadiness(next)
        if retained != nil {warmNext()}
        onFrame?(frame())
    }
    private func updateReadiness(_ deck: PlaybackTransport) {
        awaitingMedia = !deck.isPlaying
        if awaitingMedia {
            status = recoveringMedia ? L("正在重新载入媒体…", "Reloading media…") : L("正在等待媒体就绪…", "Waiting for media…")
        } else if recoveringMedia {
            status = backupVisible ? L("媒体已恢复，备用画面仍显示", "Media restored. Backup still visible.") : L("媒体已恢复播放", "Media playback restored")
            recoveringMedia = false
        } else {
            status = flow.outcome?.result.title ?? presentation?.status ?? L("播放中", "Playing")
        }
    }
    func stop() {
        guard !stopped else { return }
        closePageLog()
        log?.finish(at:clock(),page:index,time:time)
        stopped = true; warmGeneration += 1; scheduledPage = nil
        timer?.invalidate(); timer = nil
        transport?.stop(); transport = nil; runtime = nil
        for receiver in externalReceivers.values { receiver.stop() }
        externalReceivers.removeAll()
        onFrame = nil; previous = nil; previousScene = nil; objectWillChange.send()
    }
    func togglePause() {
        guard !stopped, error == nil, let transport else { return }
        if excerptEnded { replayPage(); return }
        if let reason = transport.lastError { fail(StudioError.invalid(reason)); return }
        do {
            if paused { try transport.resume(); paused = false; updateReadiness(transport) }
            else {
                if !awaitingMedia {
                    time = transport.elapsed
                    refreshAnimationState()
                    commitInputs(through: time)
                }
                transport.pause(); paused = true
            }
            log?.resetInterval(); statistics.breakSample()
            record(paused ? "暂停" : "继续")
            publish()
        } catch { fail(error) }
    }
    func toggleBlackout(soft: Bool = false) {
        blackout.toggle()
        blackoutFadeDuration = soft ? 0.35 : 0
        record(blackout ? (soft ? "柔和遮幕" : "紧急遮幕") : (soft ? "柔和解除遮幕" : "解除遮幕"))
        publish()
    }
    func toggleBackup() { backupVisible.toggle();record(backupVisible ? "使用备用画面":"退出备用画面");publish() }
    func showBackup() { backupVisible = true;record("使用备用画面");publish() }
    func releaseMusicLoop(immediate: Bool = false) {
        do { try transport?.releaseLoop(cueID: page.musicLayer?.id, mode: immediate ? .immediate : .endOfIteration)
            record("循环放行",immediate ? "立即":"本圈结束")
        }
        catch { fail(error) }
    }
    func toggleManual() {
        flow.manualOverride.toggle()
        let logStatus: String
        if !flow.manualOverride {
            flow.resumeAutomatic(at: transport?.elapsed ?? time, musicEnded: hasMusicEnded(), musicPosition: resultMusicPosition())
            logStatus = flow.automaticCancelled ? "过期自动动作已取消" : "未来自动条件已恢复"
            status = L(logStatus, flow.automaticCancelled ? "Expired actions cancelled" : "Upcoming automatic actions restored")
        } else {
            logStatus = "已由操作员接管"
            status = L(logStatus, "Operator in control")
        }
        record(flow.manualOverride ? "手动接管":"恢复自动",logStatus)
        publish()
    }
    func abort() {
        // 确认框弹出后也可能发生暂停、设备故障或结算，执行前重新核对。
        guard canAbortRound else { return }
        finish(.aborted); publish()
    }
    func applyResult() {
        guard let _ = flow.outcome, let decision = flow.tick(at: time, forceResult: true) else { return }
        perform(decision)
    }
    func retry() { navigate(to: index) }
    func replayPage() { retry() }
    /// 保持原曲位置，只重建这一轮；启动拍掌仍由类型消费一次。
    func retryRound() { retryRound(at: nil) }
    private func retryRound(at eventTime: Double?) {
        guard canRetryRound, let module = plan?.gameModule, let game = page.game else { return }
        do {
            if !handlingAutomatic { automaticRetries = 0 }
            time = transport?.elapsed ?? time
            let origin = eventTime ?? time
            let run = try module.restart(game, context: context(page), at: gameSeconds(origin))
            runtime = run.runtime; presentation = run.runtime.presentation
            let retainedOverride = flow.manualOverride
            flow = PageFlow(page: page, sourceDuration: flow.sourceDuration, independent: mode != .show)
            flow.manualOverride = retainedOverride
            programRevision &+= 1
            animationState.resetRound(on: page)
            resultImage = nil; roundStartPosition = origin; resultClapHost = clock()
            if let duration = flow.sourceDuration, page.musicLayer?.loop == true, duration > 0 { loopIndex = Int(origin / duration) }
            transport?.setMusicGain(1, fadeDuration: 0)
            inputs.reset(at: time); generation += 1; error = nil
            record("本轮重试","保留原曲位置")
            status = presentation?.status ?? L("等待开始", "Waiting to start")
            publish()
        } catch { fail(error) }
    }
    func recover() {
        guard !stopped else { return }
        if let transport, transport.lastError != nil {
            do {
                inputs.reset(at: time)
                try transport.recover()
                if let reason = transport.lastError { throw StudioError.invalid(reason) }
                paused = false; error = nil; recoveringMedia = true
                record("恢复媒体"); log?.resetInterval()
                updateReadiness(transport); publish()
            }
            catch { fail(error) }
        } else if error != nil || transport == nil { retry() }
        else if paused { status = L("当前为普通暂停，请使用继续播放", "Playback is paused. Use Resume."); publish() }
        else { publish() }
    }
    func next() { if canAdvance { navigate(to: index + 1) } }
    func back() { if canBack { navigate(to: index - 1) } }
    func jump(_ id: UUID) {
        guard let target = pages.firstIndex(where: { $0.id == id }) else {
            fail(StudioError.invalid(L("跳转目标已删除，请手动选择下一页。", "The jump target was deleted. Select the next slide manually."))); return
        }
        navigate(to: target)
    }
    private func navigate(to target: Int) {
        guard !stopped, !inChange, clock() > lastNavigation else { return }
        if !handlingAutomatic { automaticRetries = 0 }
        do { try enter(target); lastNavigation = clock() }
        catch { fail(error) }
    }
    private func fail(_ reason: Error) {
        inputs.reset(at: time)
        recoveringMedia = false; awaitingMedia = false
        transport?.pause(); paused = true
        error = reason.localizedDescription
        record("播放中断",reason.localizedDescription); log?.resetInterval()
        status = L("播放已暂停", "Playback paused"); publish()
    }
    private func finish(_ result: GameResult) {
        guard flow.settle(result, at: time), let outcome = flow.outcome else { return }
        resultClapHost = clock()
        if outcome.policy.screen == .lastFrame {
            var frozen = frame(curtain: false)
            // “保持最后一帧”只冻结本页，仍在进行的入场转场由外层继续合成。
            // 否则在淡黑中点结算会永久保存黑场，擦除中途则会混入上一页。
            frozen.previous = nil; frozen.magicMove = nil
            frozen.transitionProgress = 1
            frozen.drawGame = presentation?.draw
            resultImage = StageRenderer.image(frozen, width: 2560)
        }
        status = result.title
        record("游戏结果", result.audienceTitle+"  "+(presentation?.audienceScore ?? ""))
        do {
            switch outcome.policy.audio {
            case .keep: break
            case .naturalEnd:
                if page.musicLayer?.loop == true {
                    try transport?.releaseLoop(cueID: page.musicLayer?.id, mode: .endOfIteration)
                }
            case .stop: transport?.setMusicGain(0, fadeDuration: 0)
            case .fade: transport?.setMusicGain(0, fadeDuration: outcome.policy.fadeDuration)
            case .switchMusic:
                guard let id = outcome.policy.musicID, let url = assets.url(id) else { throw StudioError.invalid(L("未指定可播放的结算音乐。", "Choose a playable track for outcome music.")) }
                try transport?.switchMusic(to: url, volume: outcome.policy.musicVolume)
            }
            if let id = outcome.policy.resultSoundID, let url = assets.url(id) {
                try transport?.playResult(url: url, volume: outcome.policy.resultVolume)
            }
        } catch { fail(error) }
    }
    private func isRetry(_ decision: PageDecision) -> Bool {
        decision == .retry || decision == .retryRound || decision == .jump(page.id)
    }
    private func resolve(_ decision: PageDecision, automatic: Bool) -> PageDecision {
        guard automatic, isRetry(decision), let policy = flow.outcome?.policy,
              automaticRetries >= policy.retryLimit else { return decision }
        switch policy.exhaustedAction {
        case .next: return .next
        case .jump: return policy.exhaustedDestination.flatMap { $0 == page.id ? nil : PageDecision.jump($0) } ?? .hold
        case .endShow: return .endShow
        default: return .hold
        }
    }
    private func perform(_ decision: PageDecision, automatic: Bool = false) {
        let selected = resolve(decision, automatic: automatic)
        if automatic, isRetry(decision), selected == decision { automaticRetries += 1 }
        // 独立文件不会执行剧中路径；只保留可审查的动作提示。
        if mode != .show {
            switch selected {
            case .next, .jump, .endShow:
                let action = selected == .next ? L("进入下一页", "Next slide")
                    : PresenterCue.action(selected, pages: pages, current: index)
                status = L("预定动作：", "Planned action · ") + action
                publish()
                return
            default: break
            }
        }
        handlingAutomatic = automatic
        defer { handlingAutomatic = false }
        switch selected {
        case .next where canAdvance: next()
        case .retry: retry()
        case .retryRound: retryRound()
        case .jump(let id): jump(id)
        case .endShow:
            let completion = onEndShow
            stop(); completion?()
        default: status = L("等待人工翻页", "Waiting for manual advance"); publish()
        }
    }
    private func flushSignals() {
        guard let runtime, let game = page.game else { return }
        for signal in runtime.drainSignals() {
            if let player = signal.player, ["hit", "miss", "extra"].contains(signal.name) {
                log?.recordJudgment(player: player, kind: signal.name, errorMS: signal.errorMS,
                                    bar: signal.bar, at: clock(), page: index, time: signal.time)
            }
            animationState.receive(signal, on: page, at: time)
            if signal.name != plan?.gameModule?.pressSound, game.sounds[signal.name] != nil {
                transport?.playEvent(signal.name, volume: game.effectVolume)
            }
            if let event = plan?.gameModule?.events.first(where: { $0.id == signal.name }) {
                let player = signal.player.map { ["A", "B", "C"][max(0, min(2, $0))] + "  " } ?? ""
                let detail = signal.detail.map { "  " + $0 } ?? ""
                lastSignal = player + event.name + detail
                log?.record("游戏事件",detail:player + event.logName + detail,at:clock(),page:index,time:signal.time,parseLegacyJudgment:false)
            }
        }
    }
    func press(player: Int, hostTime: Double) {
        guard canReceive, let runtime, player >= 0, player < runtime.playerCount,
              let game = page.game, let transport,
              let elapsed = transport.elapsed(atHostUptime: hostTime) else { return }
        if flow.outcome != nil {
            guard hostTime.isFinite, hostTime > resultClapHost, elapsed > inputs.watermark,
                  elapsed >= transport.elapsed - 0.250 else { return }
            resultClapHost = hostTime
            log?.input(accepted:true)
            if plan?.gameModule?.pressSound != nil { transport.playClap(volume: game.effectVolume) }
            flow.receiveResultClap()
            let marker = resultMusicPosition()
            if let decision = flow.tick(at: transport.elapsed, musicEnded: hasMusicEnded(), musicPosition: marker) {
                let roundRetry = decision == .retryRound
                if roundRetry { retryRound(at: elapsed) }
                else { perform(decision, automatic: false) }
                if roundRetry, flow.outcome == nil {
                    self.runtime?.press(player: player, at: gameSeconds(elapsed))
                    flushSignals(); presentation = self.runtime?.presentation
                    if let result = presentation?.result { finish(result) }
                    publish()
                }
            }
            return
        }
        guard elapsed.isFinite, elapsed >= transport.elapsed - 0.250, inputs.enqueue(player: player, hostTime: hostTime, elapsed: elapsed) else {
            log?.input(accepted:false);return
        }
        log?.input(accepted:true)
        // 声音立即反馈；判定仅等待一帧左右的乱序余量，已结清的时间不接受补写。
        if plan?.gameModule?.pressSound != nil { transport.playClap(volume: game.effectVolume) }
    }
    private func commitInputs(through frontier: Double) {
        for input in inputs.drain(through: frontier) {
            advanceGame(to: input.elapsed)
            guard !paused, error == nil, flow.outcome == nil else { continue }
            runtime?.press(player: input.player, at: gameSeconds(input.elapsed))
            flushSignals()
        }
        advanceGame(to: frontier)
    }
    private func advanceGame(to elapsed: Double) {
        guard !paused, error == nil, flow.outcome == nil, let module = plan?.gameModule, let game = page.game else { return }
        if excerpt == nil, module.requiresMusic, let duration = flow.sourceDuration, duration > 0, page.musicLayer?.loop == true {
            let cycle = Int(elapsed / duration)
            if cycle > loopIndex {
                runtime?.advance(to: duration + 1)
                flushSignals()
                let last = runtime?.presentation
                if let track = page.musicLayer, transport?.naturalEnd(for: track.id) == true {
                    presentation = last
                    finish(last?.result ?? .unstarted)
                    loopIndex = cycle
                    return
                }
                if let final = last?.result, final != .unstarted { presentation = last; finish(final) }
                else {
                    do { runtime = try module.run(game, context: context(page), local: false).runtime }
                    catch { fail(error); return }
                }
                loopIndex = cycle
            }
        }
        if flow.outcome == nil, let runtime {
            runtime.advance(to: gameSeconds(elapsed))
            flushSignals()
            let snapshot = runtime.presentation
            presentation = snapshot
            status = snapshot.feedback ?? snapshot.status
            if let result = snapshot.result { finish(result) }
            else if snapshot.waitingForStart {
                let timeout = flow.policy(for: .unstarted).startupTimeout
                if timeout > 0 && elapsed >= roundStartPosition + timeout { finish(.unstarted) }
            }
        }
    }
    private func gameSeconds(_ elapsed: Double) -> Double {
        guard excerpt == nil, plan?.gameModule?.requiresMusic == true, let duration = flow.sourceDuration,
              page.musicLayer?.loop == true, duration > 0 else { return elapsed }
        return elapsed.truncatingRemainder(dividingBy: duration)
    }
    private func hasMusicEnded() -> Bool? {
        guard let track = page.musicLayer else { return nil }
        return transport?.naturalEnd(for: track.id)
    }
    private func resultMusicPosition() -> Double? {
        let id = flow.outcome?.policy.markerTrackID ?? page.musicLayer?.id
        return id.flatMap { id in
            if let position = transport?.position(for: id) { return position }
            if transport?.naturalEnd(for: id) == true,
               let layer = page.layers.first(where: { $0.id == id }), let asset = layer.assetID {
                return assets.duration(asset)
            }
            return nil
        }
    }
    func tick() {
        guard !stopped, !paused, !inChange, let transport else { return }
        if let reason = transport.lastError {
            fail(StudioError.invalid(reason)); return
        }
        guard transport.isPlaying else {
            if !awaitingMedia { updateReadiness(transport); publish() }
            return
        }
        if awaitingMedia { updateReadiness(transport); inputs.reset(at: time) }
        let updateTime = clock()
        log?.sample(at: updateTime)
        statistics.tick(updateTime)
        time = min(transport.elapsed,excerpt?.elapsedAtEnd ?? .infinity)
        if previous != nil && transitionProgress >= 1 { previous = nil; previousScene = nil }
        refreshAnimationState()
        commitInputs(through: excerptEnded ? time : max(startPosition, time - PlaybackInputQueue.reorderWindow))
        if excerptEnded { transport.pause(); paused = true; publish(); return }
        if let outcome = flow.outcome, outcome.policy.screen != .lastFrame,
           let runtime, runtime.presentation.result != nil {
            // 类型已结束后仍可推进结果动效；人工中止的活动实例不会继续判分。
            runtime.advance(to: gameSeconds(time))
            flushSignals(); presentation = runtime.presentation
        }
        // 一轮 run loop 只进入一个页面，主动切页会废弃旧的 flow 和它的全部计时。
        if (mode == .show || flow.outcome != nil) && clock() > lastNavigation,
           let decision = flow.tick(at: time, musicEnded: hasMusicEnded(), musicPosition: resultMusicPosition()) {
            perform(decision, automatic: true)
            return
        }
        onFrame?(frame())
        let now = clock()
        if !automated || now - lastRefresh >= 1.0 / 30 {
            lastRefresh = now
            objectWillChange.send()
        }
    }
    private func publish() { onFrame?(frame()); objectWillChange.send() }
    private func syncExternalReceivers(for page: StagePage) {
        var needed = Set<String>()
        for layer in page.layers where !layer.hidden && layer.kind == .visualizer {
            let config = layer.visualizer ?? VisualizerConfig()
            if config.style == .externalFeed && config.externalSource.isValidSocketPath {
                needed.insert(config.externalSource.socketPath.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        for (path, receiver) in externalReceivers where !needed.contains(path) {
            receiver.stop()
            externalReceivers.removeValue(forKey: path)
        }
        for path in needed where externalReceivers[path] == nil {
            do {
                let receiver = try ExternalFrameLease(socketPath: path)
                externalReceivers[path] = receiver
            } catch {
                record("可视化接收器失败", "\(path): \(error.localizedDescription)")
            }
        }
    }
    private func externalFrame(for layerID: UUID) -> CGImage? {
        guard let layer = page.layers.first(where: { $0.id == layerID }), layer.kind == .visualizer else { return nil }
        let config = layer.visualizer ?? VisualizerConfig()
        guard config.style == .externalFeed else { return nil }
        return externalReceivers[config.externalSource.socketPath.trimmingCharacters(in: .whitespacesAndNewlines)]?.latestFrame(idleTimeout: config.externalSource.idleTimeout)
    }
    /// 编辑中的本页内容。与现场共用播放头、视频取帧和游戏快照，不推进第二个实例。
    func currentSlideFrame() -> RenderFrame {
        var result = RenderFrame(page: animationState.rendered(page, at: time), time: time)
        result.image = { [assets] in assets.preparedImage($0) }
        result.video = { [weak transport] id in transport?.videoFrame(for: id) }
        for layer in page.layers where layer.kind == .visualizer && !layer.hidden {
            let config = layer.visualizer ?? VisualizerConfig()
            let raw = transport?.currentAudioSpectrum(for: config.sourceTrackID) ?? .silent()
            var filter = visualizerFilters[layer.id] ?? VisualizerSpectrumFilter()
            result.visualizerSpectra[layer.id] = filter.update(raw, at: result.time, config: config)
            visualizerFilters[layer.id] = filter
        }
        result.visualizerFrame = { [weak self] id in self?.externalFrame(for: id) }
        result.drawGame = presentation?.draw
        return result
    }
    func frame(curtain: Bool = true) -> RenderFrame {
        var result = currentSlideFrame()
        result.previous = previous
        result.magicMove = previousScene
        result.transitionProgress = transitionProgress
        result.blackout = curtain && blackout
        result.blackoutFadeDuration = curtain ? blackoutFadeDuration : 0
        if let outcome = flow.outcome {
            let policy = outcome.policy
            let drawing = result.drawGame
            // 观众画面与放映记录沿用演出原文，不跟随控制台语言。
            let score = presentation?.audienceScore ?? ""
            let language = page.game.flatMap { plan?.gameModule?.cueLanguage(in: $0) } ?? .chinese
            let artwork = policy.pictureID.flatMap(assets.preparedImage)
            if policy.screen == .black { result.blackout = true }
            else if ![ResultScreen.stage, .transition, .lastFrame].contains(policy.screen) {
                result.drawGame = { c in
                    if policy.screen == .picture, let image = artwork {
                        image.draw(in: StageRenderer.nativeRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                        if policy.message.isEmpty { return }
                    } else { drawing?(c) }
                    c.setFillColor(NSColor.black.withAlphaComponent(0.64).cgColor)
                    c.fill(StageRenderer.nativeRect)
                    let message = policy.message.isEmpty ? language.title(for: outcome.result) : policy.message
                    GameTypography.center(message, y: 258, size: 114, color: .white)
                    if policy.screen == .score && outcome.result != .unstarted && outcome.result != .aborted {
                        GameTypography.center(score, y: 454, size: 49, color: StageRenderer.color("#FFD191"))
                    }
                }
            }
        }
        if let outcome = flow.outcome, outcome.policy.screen == .lastFrame, let resultImage {
            result = imageFrame(resultImage)
            if let previous {
                result.page.transition = page.transition
                result.page.transitionDuration = page.transitionDuration
                result.page.transitionDirection = page.transitionDirection
                result.page.transitionEasing = page.transitionEasing
                result.previous = previous
                result.transitionProgress = transitionProgress
            }
            result.blackout = curtain && blackout
            result.blackoutFadeDuration = curtain ? blackoutFadeDuration : 0
        }
        if curtain && backupVisible {
            result = backupFrame()
            if blackout {
                result.blackout = true
                result.blackoutFadeDuration = blackoutFadeDuration
            }
        }
        result.program = ProgramStamp(page: page.id, generation: generation, time: time,
                                      kind: programKind(curtain: curtain), revision: programRevision)
        return result
    }
    func backupFrame() -> RenderFrame {
        if let backupImage { return imageFrame(backupImage) }
        var result = RenderFrame(page: StagePage()); result.blackout = true
        return result
    }
    private func imageFrame(_ image: NSImage) -> RenderFrame {
        let id = snapshotPage.layers[0].assetID
        var frame = RenderFrame(page: snapshotPage)
        frame.image = { target in target == id ? image : nil }
        return frame
    }
}
