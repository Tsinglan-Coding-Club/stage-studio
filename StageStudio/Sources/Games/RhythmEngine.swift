import Foundation

final class RhythmEngine {
    let config: RhythmConfig
    let duration: Double
    let tempoMap: RhythmTempoMap
    private let resolvedPlayers: [RhythmPlayerConfig]
    private(set) var snapshot = RhythmSnapshot()
    // 仅用于宿主消费事件。清空旧轮次或裁短记录时序号仍然单调递增。
    private(set) var emittedCount = 0
    private var formalBeat: Double = 0
    private var endBeat: Double = 0
    private var mistakeBeats: [Set<Int>] = []
    private var lastInputs: [Double] = []
    private var preparationHits: Set<String> = []
    private var attackIndexes: [[Int]] = []
    private var restIndexes: [[Int]] = []
    private var settlementCursors: [Int] = []
    private var pendingAttacks: [Int] = []
    private let epsilon = 1e-8
    private var excerptSeed: RhythmSnapshot?
    private var rate = 1.0
    private var windowSeconds: Double { config.windowMS * rate / 1000 }
    private var offsetSeconds: Double { config.inputOffsetMS * rate / 1000 }
    init(config: RhythmConfig, duration: Double) throws {
        guard (1...3).contains(config.playerCount), (0...4096).contains(config.bars), config.players.count <= 3, config.tempoPoints.count <= 4096, (1...32).contains(config.beatsPerBar), (0...1_000_000).contains(config.maxMistakes), duration.isFinite, (0.001...86400).contains(duration), config.minimumAccuracy.isFinite, (0...1).contains(config.minimumAccuracy), (0...1_000_000_000).contains(config.pointsPerHit), (0...1_000_000_000).contains(config.pointsPerMistake), config.windowMS.isFinite, (0...60000).contains(config.windowMS), config.inputOffsetMS.isFinite, abs(config.inputOffsetMS) <= 60000, config.offsetMS.isFinite, abs(config.offsetMS) <= 86400000 else { throw RhythmError.invalid("游戏参数无效") }
        self.config = config; self.duration = duration
        try config.validatePhraseLinks()
        resolvedPlayers = try (0..<max(config.playerCount,config.players.count)).map { try config.resolvedPlayer(at:$0) }
        tempoMap = try RhythmTempoMap(bpm: config.bpm, firstBeat: config.firstBeat + config.offsetMS/1000, points: config.tempoPoints)
        guard config.firstBeat.isFinite, config.firstBeat >= 0, tempoMap.firstBeat < duration else { throw RhythmError.invalid("音轨必须包含首拍") }
        guard config.melody.count <= 4096, config.waveformAnchors.count <= 4096 else { throw RhythmError.invalid("旋律或定位点过多") }
        for note in config.melody {
            try note.beat.validate(); try note.duration.validate()
            guard note.duration.value > 0, note.beat.value+note.duration.value <= 1_000_000, (0...127).contains(note.midiPitch), (0...127).contains(note.velocity) else { throw RhythmError.invalid("旋律音符无效") }
        }
        var previousAnchor: RhythmWaveformAnchor?
        for anchor in config.waveformAnchors {
            try anchor.beat.validate()
            guard anchor.time.isFinite, (0...duration).contains(anchor.time), previousAnchor.map({ anchor.beat.value > $0.beat.value && anchor.time > $0.time }) ?? true else { throw RhythmError.invalid("波形定位点须单调递增") }
            previousAnchor = anchor
        }
        if let rehearsal = config.rehearsal {
            let plan = try RhythmRehearsalPlan(config:rehearsal,tempoMap:tempoMap)
            guard plan.endTime <= duration+epsilon else { throw RhythmError.invalid("排练选段超出音乐结尾") }
        }
        for p in resolvedPlayers {
            guard (1...4096).contains(p.joinBar), p.phrase.count <= 4096, p.nextPhrase.count <= 4096 else { throw RhythmError.invalid("加入小节须从1开始") }
            guard (p.phrase+p.nextPhrase).allSatisfy({$0.count <= 512}), (p.phrase+p.nextPhrase).reduce(0, {$0+$1.count}) <= 262144 else { throw RhythmError.invalid("谱面音符过多") }
            for sequence in [p.phrase,p.nextPhrase] {
            var previous: RhythmNote?
            for bar in sequence {
                guard !bar.isEmpty, bar.count <= 512 else { throw RhythmError.invalid("空谱面小节") }
                for n in bar {
                    guard [1,2,4,8,16,32,64].contains(n.denominator), (0...3).contains(n.dots), (0...127).contains(n.midiPitch), (0...127).contains(n.velocity), !(n.isRest && n.tieToNext) else { throw RhythmError.invalid("音符无效") }
                    if let prior = previous, prior.tieToNext, (n.isRest || prior.midiPitch != n.midiPitch) { throw RhythmError.invalid("延音线音高须相同") }
                    previous = n
                }
                guard abs(bar.reduce(0) {$0+$1.beats}-Double(config.beatsPerBar)) < 1e-8 else { throw RhythmError.invalid("小节时值未填满") }
            }
            }
            _ = try p.expandedPhrase(bars:0,beatsPerBar:config.beatsPerBar)

        }
        reset()
    }
    private func playerConfig(_ i: Int) -> RhythmPlayerConfig {
        var p = resolvedPlayers[i]
        if config.simultaneousStart { p.joinBar = 1 }
        return p
    }
    private func unableToStart(_ time: Double) -> Bool {
        snapshot.rejection = "insufficient_music"
        if snapshot.phase != .unstarted { snapshot.phase = .unstarted; emit(.unstarted,nil,time) }
        return false
    }
    func reset() {
        excerptSeed = nil; rate = 1
        snapshot = RhythmSnapshot(tempoMap: tempoMap, players: Array(repeating: RhythmPlayerSnapshot(), count: config.playerCount))
        attackIndexes = Array(repeating: [], count: config.playerCount); restIndexes = attackIndexes
        settlementCursors = Array(repeating: 0, count: config.playerCount); pendingAttacks = settlementCursors
        mistakeBeats = Array(repeating: [], count: config.playerCount); lastInputs = Array(repeating: -.infinity, count: config.playerCount); preparationHits = []
    }
    private func emit(_ kind: RhythmEventKind, _ player: Int?, _ time: Double, _ id: Int? = nil, _ error: Double? = nil) {
        if snapshot.events.count >= 100_000 { snapshot.events.removeFirst(10_000) }
        snapshot.events.append(RhythmEvent(kind: kind, player: player, time: time, targetID: id, errorMS: error,
                                           comboAtEvent: player.map { snapshot.players[$0].combo }))
        emittedCount += 1
    }
    private func start(_ time: Double, player: Int) -> Bool {
        let corrected = time-config.inputOffsetMS/1000
        guard corrected < duration else { return unableToStart(time) }
        guard corrected >= tempoMap.firstBeat-config.windowMS/1000-epsilon else { snapshot.rejection = "before_chart"; return false }
        let b = max(0, tempoMap.beat(atTime: corrected)), meter = Double(config.beatsPerBar)
        let bar = floor((b+epsilon)/meter)
        let attribution = bar + (b-bar*meter >= meter-1-epsilon ? 1 : 0)
        let prep = (attribution+1)*meter
        let formal = prep+meter
        let available = Int(floor((tempoMap.beat(atTime: duration)-formal+epsilon)/meter))
        let bars = config.bars == 0 ? available : config.bars
        guard bars > 0, bars <= 4096, available >= bars, (0..<config.playerCount).allSatisfy({ playerConfig($0).joinBar <= bars }) else { return unableToStart(time) }
        // Preflight allocation before changing a previously completed round.
        var sequences: [[[RhythmNote]]] = []
        for i in 0..<config.playerCount {
            let p = playerConfig(i), count = bars-p.joinBar+1
            let worst = (p.phrase+p.nextPhrase).map(\.count).max() ?? config.beatsPerBar
            guard count <= 262144 / max(1,worst) else { snapshot.rejection = "chart_too_large"; return false }
            do {
                let sequence = try p.expandedPhrase(bars:count,beatsPerBar:config.beatsPerBar)
                var previous: RhythmNote?
                for note in sequence.flatMap({$0}) {
                    if let prior = previous, prior.tieToNext, (note.isRest || prior.midiPitch != note.midiPitch) { throw RhythmError.invalid("复用接点的延音线音高须相同") }
                    previous = note
                }
                // A loop cut by the round end ends its sustained voice naturally.
                sequences.append(sequence)
            } catch { snapshot.rejection = "invalid_phrase"; return false }
        }
        reset(); formalBeat = formal; endBeat = formal+Double(bars)*meter
        snapshot.time = time; snapshot.preparationStart = tempoMap.time(atBeat: prep); snapshot.formalStart = tempoMap.time(atBeat: formal); snapshot.endTime = tempoMap.time(atBeat: endBeat)
        for i in snapshot.players.indices {
            install(sequences[i], for:i, join:formal+Double(playerConfig(i).joinBar-1)*meter)
        }
        lastInputs[player] = time
        emit(.press, player, time)
        emit(.start, nil, time); updatePhase(); return true
    }
    /// 整局和选段共用分谱展开后的目标构建。选段左缘保留已经响起的持续音和休止，
    /// 只有起点属于 [A,B) 的实际起音进入判定索引。
    private func install(_ bars: [[RhythmNote]], for i: Int, join: Double,
                         selection: Range<Double>? = nil, incomingTie: Bool = false) {
        snapshot.players[i].joinTime = tempoMap.time(atBeat:join)
        let lower = selection?.lowerBound ?? join, upper = selection?.upperBound ?? endBeat
        var previousTied = incomingTie
        for (local, notes) in bars.enumerated() {
            var beat = join+Double(local*config.beatsPerBar)
            for note in notes {
                let end = beat+note.beats
                if beat >= upper { return }
                if end > lower {
                    let target = RhythmTarget(id:snapshot.players[i].targets.count,
                                              time:tempoMap.time(atBeat:max(beat,lower)),
                                              endTime:tempoMap.time(atBeat:min(end,upper)),
                                              beat:beat, note:note,
                                              requiresAttack:beat >= lower && !note.isRest && !previousTied)
                    snapshot.players[i].targets.append(target)
                    if target.requiresAttack { attackIndexes[i].append(target.id); pendingAttacks[i] += 1 }
                    if note.isRest { restIndexes[i].append(target.id) }
                }
                previousTied = note.tieToNext
                beat = end
            }
        }
    }

    /// 与谱面编辑器的试听时间轴一致。原曲第 M 小节是正式段第 1 小节，
    /// 不受 A 点、启动拍掌或演出局长影响。只为选段内的分谱建立判定索引。
    func prepareExcerpt(_ plan: RhythmRehearsalPlan, formalStartBar: Int) throws {
        guard (1...4096).contains(formalStartBar), plan.endTime <= duration+epsilon else {
            throw RhythmError.invalid("选段或分谱起点超出范围")
        }
        reset()
        rate = plan.config.playbackRate
        let meter = Double(config.beatsPerBar)
        formalBeat = Double(formalStartBar-1)*meter
        endBeat = plan.config.endBeat.value
        let selection = plan.config.startBeat.value..<endBeat
        snapshot.formalStart = tempoMap.time(atBeat:formalBeat)
        snapshot.time = plan.startTime
        snapshot.endTime = plan.endTime
        for i in snapshot.players.indices {
            let player = playerConfig(i)
            let join = formalBeat+Double(player.joinBar-1)*meter
            let count = min(4096,max(0,Int(ceil((endBeat-join)/meter))))
            let first = min(count,max(0,Int(floor((selection.lowerBound-join)/meter))))
            let bars = try player.expandedPhrase(bars:count,beatsPerBar:config.beatsPerBar)
            let start = min(first,bars.count)
            let selected = bars.dropFirst(start)
            guard selected.reduce(0, { $0 + $1.count }) <= 262144 else { throw RhythmError.invalid("排练选段音符过多") }
            let prior = start > 0 ? bars[start-1].last : nil
            var previous = prior
            for bar in selected {
                if let last = previous, last.tieToNext, let next = bar.first, next.isRest || next.midiPitch != last.midiPitch {
                    throw RhythmError.invalid("复用接点的延音线音高须相同")
                }
                previous = bar.last
            }
            install(Array(selected),for:i,join:join+Double(start)*meter,selection:selection,incomingTie:prior?.tieToNext == true)
            snapshot.players[i].joinTime = tempoMap.time(atBeat:join)
        }
        excerptSeed = snapshot
        advance(to:plan.startTime)
    }

    func rewindExcerpt() {
        guard let seed = excerptSeed else { return }
        snapshot = seed
        for i in snapshot.players.indices {
            settlementCursors[i] = 0
            pendingAttacks[i] = attackIndexes[i].count
            mistakeBeats[i].removeAll(keepingCapacity:true)
            lastInputs[i] = -.infinity
        }
    }

    func countInExcerpt(at time: Double, countdown: Int) {
        guard excerptSeed != nil else { return }
        snapshot.time = time
        snapshot.phase = .preparing
        snapshot.countdown = countdown
    }

    private func mistake(_ p: Int, beat: Double, time: Double) {
        let index = min(max(0,Int(floor(beat-formalBeat+epsilon))),max(0,Int(ceil(endBeat-formalBeat))-1))
        guard mistakeBeats[p].insert(index).inserted else { return }
        snapshot.players[p].score -= config.pointsPerMistake
        snapshot.players[p].mistakes += 1; snapshot.players[p].combo = 0
        if config.maxMistakes > 0 && snapshot.players[p].mistakes >= config.maxMistakes {
            snapshot.players[p].outcome = .failure; emit(.out, p, time)
        }
    }
    func press(player p: Int, at time: Double) {
        guard snapshot.players.indices.contains(p), time.isFinite, (0...86460).contains(time) else { return }
        if let seed = excerptSeed {
            let corrected = time-offsetSeconds
            guard corrected >= seed.time-epsilon, corrected < (seed.endTime ?? duration),
                  ![.completed,.failed,.unstarted].contains(snapshot.phase) else { return }
        }
        guard time >= lastInputs[p], time >= snapshot.time-0.250-epsilon else { snapshot.rejection = "stale_input"; emit(.rejected,p,time); return }
        snapshot.rejection = nil
        lastInputs[p] = time
        if (snapshot.phase == .waiting && snapshot.formalStart == nil) || [.completed,.failed,.unstarted].contains(snapshot.phase) {
            if !start(time, player: p) { emit(.press,p,time); emit(.rejected,p,time) }
            return
        }
        emit(.press,p,time)
        let t = time-offsetSeconds, window = windowSeconds
        if let prep = snapshot.preparationStart, let formal = snapshot.formalStart, (t < formal-window-epsilon || (t < formal-epsilon && t <= tempoMap.time(atBeat:formalBeat-1)+window+epsilon)) {
            let beat = tempoMap.beat(atTime: t).rounded()
            let target = tempoMap.time(atBeat: beat)
            if target >= prep-epsilon, target < formal-epsilon, abs(t-target) <= window+epsilon, preparationHits.insert("\(p):\(beat)").inserted { emit(.preparationHit,p,time,nil,(t-target)*1000) }
            return
        }
        guard let join = snapshot.players[p].joinTime, t >= (join > (snapshot.formalStart ?? join)+epsilon ? join : join-window)-epsilon, t < (snapshot.endTime ?? duration)+window, snapshot.players[p].outcome != .failure, snapshot.players[p].outcome != .success else { return }
        settle(player: p, before: t-window-epsilon, now: time)
        guard snapshot.players[p].outcome != .failure else { updatePhase(); return }
        let attacks = attackIndexes[p]
        let insertion = lowerBound(attacks, player: p, time: t)
        var nearest: Int?
        if insertion > 0 { nearest = attacks[insertion-1] }
        if insertion < attacks.count {
            let later = attacks[insertion]
            if nearest == nil || snapshot.players[p].targets[later].time-t < t-snapshot.players[p].targets[nearest!].time-epsilon { nearest = later }
        }
        let rests = restIndexes[p], restInsertion = lowerBound(rests, player:p,time:t+epsilon)
        let activeRest: Int? = restInsertion > 0 && t < snapshot.players[p].targets[rests[restInsertion-1]].endTime ? rests[restInsertion-1] : nil
        if let j = nearest {
            let target = snapshot.players[p].targets[j], error = t-target.time
            if target.state == .miss && activeRest == nil {
                let inputBeat = floor(tempoMap.beat(atTime:t)-formalBeat+epsilon)
                let missedBeat = floor(target.beat-formalBeat+epsilon)
                if inputBeat == missedBeat { return }
            }
            if abs(error) <= window+epsilon && target.state == .pending {
                snapshot.players[p].targets[j].state = .hit; pendingAttacks[p] -= 1; snapshot.players[p].score += config.pointsPerHit; snapshot.players[p].hits += 1; snapshot.players[p].combo += 1
                snapshot.players[p].targets[j].hitTime = time
                emit(.hit,p,time,j,error*1000/rate)
                checkUnison(for: target, player: p, time: time)
                return
            }
        }
        if let j = activeRest { snapshot.players[p].targets[j].state = .miss }
        mistake(p,beat: tempoMap.beat(atTime:t),time:time); emit(.extra,p,time); updatePhase()
    }
    /// 仅在新起音命中时检查其余两份分谱。每个目标只能从 pending 转成 hit 一次，
    /// 因此第三个命中产生唯一的合拍事件，休止、延音、补拍和画面刷新都不会再触发。
    private func checkUnison(for target: RhythmTarget, player: Int, time: Double) {
        guard config.playerCount == 3 else { return }
        var last = time
        for p in snapshot.players.indices where p != player {
            let attacks = attackIndexes[p]
            let position = lowerBound(attacks, player: p, time: target.time)
            guard position < attacks.count else { return }
            let other = snapshot.players[p].targets[attacks[position]]
            guard other.beat == target.beat, let hit = other.hitTime else { return }
            last = max(last, hit)
        }
        emit(.unison, nil, last)
    }
    private func lowerBound(_ indexes: [Int], player: Int, time: Double) -> Int {
        var low = 0, high = indexes.count
        while low < high {
            let mid = low+(high-low)/2
            if snapshot.players[player].targets[indexes[mid]].time < time { low = mid+1 } else { high = mid }
        }
        return low
    }
    private func settle(player p: Int, before: Double, now: Double) {
        while settlementCursors[p] < snapshot.players[p].targets.count {
            if snapshot.players[p].outcome == .failure { break }
            let j = settlementCursors[p], target = snapshot.players[p].targets[j]
            let deadline = target.requiresAttack ? target.time : target.endTime
            if deadline >= before { break }
            settlementCursors[p] += 1
            guard target.state == .pending else { continue }
            if target.requiresAttack {
                snapshot.players[p].targets[j].state = .miss; pendingAttacks[p] -= 1; snapshot.players[p].misses += 1
                emit(.miss,p,min(target.time+windowSeconds,excerptSeed?.endTime ?? .infinity),j); mistake(p,beat:target.beat,time:now)
            } else { snapshot.players[p].targets[j].state = .hit }
        }
    }
    func advance(to time: Double) {
        guard time.isFinite, (0...86460).contains(time), time >= snapshot.time else { return }; snapshot.time = time
        if snapshot.rejection == "stale_input" || snapshot.rejection == "before_chart" { snapshot.rejection = nil }
        guard snapshot.formalStart != nil else {
            if time >= duration && snapshot.phase == .waiting { _ = unableToStart(time) }
            return
        }
        if snapshot.phase == .unstarted { return }
        let closing = excerptSeed != nil && time >= (snapshot.endTime ?? .infinity)
        let allowance = windowSeconds+max(0,offsetSeconds)
        for p in snapshot.players.indices where snapshot.players[p].outcome != .failure && snapshot.players[p].outcome != .success {
            if time >= snapshot.players[p].joinTime ?? .infinity { snapshot.players[p].outcome = .playing }
            if excerptSeed != nil && snapshot.players[p].targets.isEmpty { continue }
            settle(player:p,before:closing ? .infinity : time-allowance-epsilon,now:time)
            if closing || time >= (snapshot.endTime ?? .infinity)+max(0,offsetSeconds), snapshot.players[p].outcome != .failure, pendingAttacks[p] == 0 {
                for j in snapshot.players[p].targets.indices where !snapshot.players[p].targets[j].requiresAttack && snapshot.players[p].targets[j].state == .pending { snapshot.players[p].targets[j].state = .hit }
                snapshot.players[p].outcome = (snapshot.players[p].accuracy ?? 1) >= config.minimumAccuracy ? .success : .failure; emit(snapshot.players[p].outcome == .success ? .completed : .out,p,time)
            }
        }
        updatePhase()
    }
    private func updatePhase() {
        if snapshot.phase == .unstarted { return }
        if excerptSeed != nil {
            snapshot.countdown = nil
            snapshot.phase = snapshot.players.contains(where: { $0.outcome == .playing && !$0.targets.isEmpty }) ? .playing : .waiting
            return
        }
        guard let formal = snapshot.formalStart, let prep = snapshot.preparationStart else { snapshot.phase = .waiting; return }
        if snapshot.players.allSatisfy({$0.outcome == .success || $0.outcome == .failure}) { let won = config.victoryRule == .allPlayers ? snapshot.players.allSatisfy({$0.outcome == .success}) : snapshot.players.contains(where: {$0.outcome == .success}); snapshot.phase = won ? .completed : .failed }
        else if snapshot.time >= formal { snapshot.phase = snapshot.players.contains(where: { snapshot.time >= ($0.joinTime ?? .infinity) && $0.outcome != .failure }) ? .playing : .waiting }
        else if snapshot.time >= prep { snapshot.phase = .preparing }
        else { snapshot.phase = .leadIn }
        snapshot.countdown = snapshot.phase == .preparing ? max(1,Int(ceil(formalBeat-tempoMap.beat(atTime:snapshot.time)-epsilon))) : nil
    }
}
