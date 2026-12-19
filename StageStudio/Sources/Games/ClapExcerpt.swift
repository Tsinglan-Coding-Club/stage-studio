import AppKit

/// 选区时钟只负责寻址和回绕。起音、休止、出局、合拍和计分仍然全部由 RhythmEngine 处理。
final class ClapExcerptRuntime: GameRuntime {
    let excerpt: GameExcerpt
    private let plan: RhythmRehearsalPlan
    private let session: ClapSession
    private var elapsed = 0.0
    private(set) var pass = 1
    private(set) var stage: RhythmRehearsalStage = .preparation
    var snapshot: RhythmSnapshot { session.engine.snapshot }
    var playerCount: Int { session.playerCount }

    init(config: RhythmConfig, duration: Double, style: HotpotStyle) throws {
        guard let selection = config.rehearsal else { throw RhythmError.invalid(L("尚未设置 A/B 排练选段", "Set the A/B rehearsal range first.")) }
        let engine = try RhythmEngine(config:config,duration:duration)
        let plan = try RhythmRehearsalPlan(config:selection,tempoMap:engine.tempoMap)
        try engine.prepareExcerpt(plan,formalStartBar:selection.formalStartBar ?? 3)
        self.plan = plan
        self.excerpt = GameExcerpt(startTime:plan.startTime,endTime:plan.endTime,
                                   preparationSeconds:plan.preparationSeconds,playingSeconds:plan.playingSeconds,
                                   cycleSeconds:plan.cycleSeconds,rate:selection.playbackRate,repeatCount:selection.repeatCount)
        self.session = ClapSession(engine:engine,style:style)
        advance(to:0)
    }

    private var passStart: Double { Double(pass-1)*excerpt.cycleSeconds }

    func advance(to seconds: Double) {
        guard seconds.isFinite, seconds >= elapsed, seconds <= 1_000_000_000, stage != .finished else { return }
        elapsed = seconds
        var position = plan.position(at:seconds)
        if let end = excerpt.elapsedAtEnd, seconds >= end {
            position = RhythmRehearsalPosition(pass:excerpt.repeatCount,songTime:excerpt.endTime,stage:.finished,countdown:nil)
        }
        if pass != position.pass {
            // 即使一次刷新跨过多遍，也只建立当前一遍，不补发中间各遍的漏拍声。
            pass = position.pass
            session.engine.rewindExcerpt()
        }
        // 先算绝对边界，再比较，避免第 N 遍的 A 点在减去周期后落回预备的最后一帧。
        let ready = passStart + excerpt.preparationSeconds
        if position.stage != .finished {
            // 主机单调时间减去播放器起点会损失小数精度。只在纳秒内吸附边界，
            // 避免 A 点的有效拍掌因落在预备末尾而被吞掉；B 点仍是开区间。
            if seconds + 1e-9 >= ready + excerpt.playingSeconds {
                position.stage = .gap
            } else if seconds + 1e-9 >= ready {
                position.stage = .playing
                position.songTime = excerpt.startTime + max(0,seconds-ready)*excerpt.rate
            }
        }
        stage = position.stage
        switch stage {
        case .preparation:
            let source = excerpt.startTime - (ready-seconds)*excerpt.rate
            session.engine.countInExcerpt(at:source,countdown:position.countdown ?? 1)
        case .playing:
            if let song = position.songTime { session.advance(to:song) }
        case .gap, .finished:
            // B 是半开区间的右边界。结清窗口内仍待判的末音，保留本遍成绩。
            session.advance(to:excerpt.endTime)
        }
    }

    func press(player: Int, at seconds: Double) {
        guard seconds.isFinite, seconds >= elapsed, seconds <= 1_000_000_000,
              (0..<playerCount).contains(player), stage != .finished else { return }
        if seconds > elapsed { advance(to:seconds) }
        guard stage == .playing, !snapshot.players[player].targets.isEmpty else { return }
        session.press(player:player,at:snapshot.time)
    }

    func drainSignals() -> [GameSignal] {
        let signals = session.drainSignals()
        guard stage == .playing else { return [] }
        return signals.map { signal in
            var value = signal
            value.time = passStart + excerpt.preparationSeconds + (signal.time-excerpt.startTime)/excerpt.rate
            return value
        }
    }

    var presentation: GamePresentation {
        var view = session.presentation
        // 试玩结束由选段时钟负责，绝不执行整剧结算策略。
        view.result = nil
        view.waitingForStart = false
        let audienceIteration = excerpt.repeatCount == 0 ? "第 \(pass) 遍" : "第 \(pass) / \(excerpt.repeatCount) 遍"
        let englishPass = excerpt.repeatCount == 0 ? "Pass \(pass)" : "Pass \(pass) / \(excerpt.repeatCount)"
        let iteration = L(audienceIteration, englishPass)
        switch stage {
        case .preparation: view.status = L("\(iteration) · 预备 \(snapshot.countdown ?? 0)", "\(iteration) · Count-in \(snapshot.countdown ?? 0)")
        case .playing: view.status = L("\(iteration) · 选段试玩", "\(iteration) · Playtest")
        case .gap: view.status = L("\(iteration) · 间隔", "\(iteration) · Gap")
        case .finished: view.status = L("\(iteration) · 选段完成", "\(iteration) · Complete")
        }
        let current = plan.tempoMap.beat(atTime:snapshot.time)
        let original = Int(floor((current+1e-8)/Double(session.engine.config.beatsPerBar)))+1
        let local = original-(plan.config.formalStartBar ?? 3)+1
        view.positionLabel = original < 1 ? L("前奏", "Intro") : (local < 1 ? L("原曲第 \(original) 小节", "Track bar \(original)") : L("正式段第 \(local) 小节 · 原曲第 \(original) 小节", "Round bar \(local) · Track bar \(original)"))
        for i in snapshot.players.indices where snapshot.players[i].targets.isEmpty {
            view.playerStatuses[i] = L("选段内无分谱", "No part in selection")
        }
        let finished = stage == .finished
        let gap = stage == .gap
        if finished || gap || excerpt.rate != 1 {
            var config = session.engine.config
            // 画面按原曲秒定位红叉。校准值和判定窗口仍以真实毫秒为单位。
            config.inputOffsetMS *= excerpt.rate
            config.windowMS *= excerpt.rate
            let frame = snapshot, style = session.style, scores = view.audienceScore
            view.draw = { c in
                HotpotRenderer.draw(in:c,config:config,snapshot:frame,style:style)
                guard finished || gap else { return }
                c.saveGState(); defer { c.restoreGState() }
                c.setFillColor(NSColor.black.withAlphaComponent(0.66).cgColor)
                c.fill(CGRect(x:0,y:256,width:2560,height:288))
                let cue = finished ? config.cues.text("选段完成", "Excerpt complete")
                    : config.cues.text("\(audienceIteration)结束", "\(englishPass) complete")
                GameTypography.center(cue,y:277,size:78,color:.white)
                GameTypography.center(scores,y:408,size:50,color:StageRenderer.color("#FFD191"))
            }
        }
        return view
    }
}
