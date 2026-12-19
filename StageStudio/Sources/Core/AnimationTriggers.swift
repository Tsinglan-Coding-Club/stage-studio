import Foundation

/// 非时间轴模式只替换这一页放映时的起点。原图层的 start、关键帧和退场均保留。
struct AnimationTrigger: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case timeline, manual, music, clap, gameEvent, stageCue
        var title: String {
            switch self {
            case .timeline: return L("按时间轴", "Timeline")
            case .manual: return L("操作员单击", "Operator Click")
            case .music: return L("音乐时间点", "Music Position")
            case .clap: return L("拍掌输入", "Clap Input")
            case .gameEvent: return L("游戏事件", "Game Event")
            case .stageCue: return L("舞台提示", "Stage Cue")
            }
        }
        var repeats: Bool { self == .clap || self == .gameEvent || self == .music }
    }
    enum Retrigger: String, Codable, CaseIterable {
        case once, restart, afterFinish
        var title: String {
            switch self {
            case .once: return L("仅触发一次", "Once")
            case .restart: return L("每次重新开始", "Restart Each Time")
            case .afterFinish: return L("结束后才可重播", "After Playback Ends")
            }
        }
    }
    var kind = Kind.timeline
    var step = 1
    var musicTime = 0.0
    var cueID: UUID?
    var event = "hit"
    var player: Int?
    var delay = 0.0
    var retrigger = Retrigger.once

    var valid: Bool {
        (1...9999).contains(step) && (0...86_400).contains(musicTime) && (0...86_400).contains(delay)
            && (player.map { (0...2).contains($0) } ?? true) && event.utf8.count <= 256
            && (kind != .gameEvent || !event.isEmpty) && (kind != .stageCue || cueID != nil)
    }

    func compatible(with page: StagePage) -> Bool {
        guard valid else { return false }
        switch kind {
        case .timeline, .manual: return true
        case .music: return page.musicLayer != nil
        case .stageCue: return page.stageCues?.contains { $0.id == cueID } == true
        case .clap, .gameEvent:
            guard let game = page.game, let module = GameRegistry.standard.module(game.typeID) else { return false }
            if let player, game.typeID == ClapGameModule().id {
                if kind == .gameEvent, ["unison", "unstarted", "start"].contains(event) { return false }
                if case let .object(settings) = game.settings,
                   case let .number(count) = settings["playerCount"], Decimal(player) >= count { return false }
            }
            if kind == .clap { return module.events.contains { $0.id == "press" } }
            return module.events.contains { $0.id == event }
        }
    }
}

/// 取样值只存在于当前输出帧。几何缩放在绘图上下文里完成，保留原文字换行和字距。
private struct BeatSample: Equatable {
    var scale = 1.0
    var y = 0.0
    var rotation = 0.0
    var opacity = 1.0

    func applying(to pose: StageTransform, scaleGeometry: Bool) -> StageTransform {
        var result = pose
        result.y += y
        result.rotation += rotation
        result.opacity *= opacity
        if scaleGeometry {
            result.width *= scale
            result.height *= scale
        }
        return result
    }
}

struct BeatMotion: Codable, Equatable {
    enum Effect: String, Codable, CaseIterable {
        case scale, bounce, sway, opacity
        var title: String {
            switch self {
            case .scale: return L("缩放", "Pulse")
            case .bounce: return L("跳动", "Bounce")
            case .sway: return L("摇摆", "Sway")
            case .opacity: return L("透明度", "Opacity")
            }
        }
    }
    enum Interval: String, Codable, CaseIterable {
        case downbeat, twoBeats, beat, eighth, triplet, sixteenth
        var title: String {
            switch self {
            case .downbeat: return L("每小节重拍", "Downbeats")
            case .twoBeats: return L("每两拍", "Every Two Beats")
            case .beat: return L("每拍", "Every Beat")
            case .eighth: return L("八分音符", "Eighth Notes")
            case .triplet: return L("三连音", "Triplets")
            case .sixteenth: return L("十六分音符", "Sixteenth Notes")
            }
        }
        func beats(_ meter: Int) -> Double {
            switch self {
            case .downbeat: return Double(meter)
            case .twoBeats: return 2
            case .beat: return 1
            case .eighth: return 0.5
            case .triplet: return 1.0 / 3
            case .sixteenth: return 0.25
            }
        }
    }

    var effect = Effect.scale
    var strength = 0.3
    var interval = Interval.beat
    var accent = false
    var followTrack = true
    var bpm = 120.0
    var firstBeat = 0.0
    var beatsPerBar = 4

    fileprivate var sample = BeatSample()
    private enum CodingKeys: CodingKey { case effect, strength, interval, accent, followTrack, bpm, firstBeat, beatsPerBar }

    init(effect: Effect = .scale, strength: Double = 0.3, interval: Interval = .beat, accent: Bool = false,
         followTrack: Bool = true, bpm: Double = 120, firstBeat: Double = 0, beatsPerBar: Int = 4) {
        self.effect = effect
        self.strength = strength
        self.interval = interval
        self.accent = accent
        self.followTrack = followTrack
        self.bpm = bpm
        self.firstBeat = firstBeat
        self.beatsPerBar = beatsPerBar
    }

    var valid: Bool {
        (0...1).contains(strength) && (1...1000).contains(bpm) && (0...86_400).contains(firstBeat)
            && (1...32).contains(beatsPerBar)
    }

    /// 直接由原曲拍位取样，支持变速与反复定位。首拍前保持设计姿态。
    fileprivate func sampled(beat: Double, beatsPerBar meter: Int) -> BeatSample {
        guard beat.isFinite, beat >= -1e-9, beat <= 1_000_000_000,
              (1...32).contains(meter), valid, strength > 0 else { return BeatSample() }
        let span = interval.beats(meter)
        let cycles = max(0, beat) / span
        let index = floor(cycles + 1e-9)
        let phase = max(0, cycles - index)
        func amplitude(_ i: Double) -> Double {
            let bar = i * span / Double(meter)
            return !accent || abs(bar - bar.rounded()) < 1e-7 ? strength : strength * 0.48
        }
        let weight = amplitude(index)
        let pulse = weight * pow(1 - phase, 3)
        var value = BeatSample()
        switch effect {
        case .scale: value.scale = 1 + 0.32 * pulse
        case .bounce: value.y = -124 * pulse
        case .sway:
            // 在相邻两个倾角之间平滑摆动，改变重拍力度也不会在小节边界跳变。
            let mix = (1 - cos(.pi * phase)) / 2
            let side = index.truncatingRemainder(dividingBy: 2) == 0 ? 1.0 : -1.0
            value.rotation = side * 18 * (weight * (1 - mix) - amplitude(index + 1) * mix)
        case .opacity: value.opacity = 1 - 0.90 * pulse
        }
        return value
    }

    func applied(to pose: StageTransform, beat: Double, beatsPerBar: Int) -> StageTransform {
        sampled(beat: beat, beatsPerBar: beatsPerBar).applying(to: pose, scaleGeometry: true)
    }
}

extension StageLayer {
    var supportsAnimationTriggers: Bool { kind == .text || kind == .image || kind == .game }

    var beatRenderScale: Double { beatMotion?.sample.scale ?? 1 }

    func playbackPose(at time: Double, includeMotion: Bool = true) -> StageTransform {
        let base = pose(at: time, includeMotion: includeMotion)
        guard includeMotion, let sample = beatMotion?.sample else { return base }
        return sample.applying(to: base, scaleGeometry: false)
    }

    func animationTriggerWarning(on page: StagePage, musicDuration: Double? = nil) -> String? {
        guard !hidden, supportsAnimationTriggers else { return nil }
        let title = "“\(name)” · "
        if let trigger = animationTrigger, !trigger.compatible(with: page) {
            switch trigger.kind {
            case .stageCue: return title + L("触发用的舞台提示已移除，请重新选择。", "The stage cue is missing. Choose another cue.")
            case .clap, .gameEvent: return title + L("请检查本页的游戏事件与玩家。", "Check the game event and player for this slide.")
            case .music: return title + L("音乐触发器需要可用的主轨。", "The music trigger needs a visible main track.")
            default: return title + L("请检查动画触发器。", "Check the animation trigger.")
            }
        }
        if let trigger = animationTrigger, trigger.kind == .music, let track = page.musicLayer {
            if trigger.musicTime < track.trimStart {
                return title + L("音乐时间点早于主轨入点。", "The trigger is before the main track’s in point.")
            }
            if let musicDuration, trigger.musicTime > musicDuration {
                return title + L("音乐时间点超过主轨文件结尾。", "The trigger is past the end of the main track.")
            }
            if track.duration > 0, trigger.musicTime > track.trimStart + track.duration {
                return title + L("主轨将在到达该时间点前停止。", "The main track stops before reaching this trigger.")
            }
        }
        if beatMotion != nil, page.musicLayer == nil {
            return title + L("音乐驱动动画需要可用的主轨。", "Beat motion needs a visible main track.")
        }
        if let trigger = animationTrigger, trigger.kind.repeats, trigger.retrigger == .afterFinish, duration == 0 {
            return title + L("图层持续到离页，结束后重播不会再次触发。", "This layer lasts until the slide ends. It can’t replay after finishing.")
        }
        return nil
    }
}

/// 游戏的速度图每次进页只解析一次，和判定使用同一首拍、全局偏移及渐变段。
struct AnimationBeatGrid {
    var tempoMap: RhythmTempoMap?
    var gameMeter: Int?
    var gamePlayerCount: Int?
    var trackBPM: Double?
    var trackFirstBeat: Double?

    init(page: StagePage) {
        trackBPM = page.musicLayer?.musicBPM
        trackFirstBeat = page.musicLayer?.musicFirstBeat
        guard let game = page.game, game.typeID == ClapGameModule().id, case let .object(settings) = game.settings else { return }
        // 预览拖动无需往返编码全部旋律和玩家分谱。仍由原有解码器处理缺省值及速度图校验。
        let keys: Set<String> = ["bpm", "firstBeat", "offsetMS", "tempoPoints", "beatsPerBar", "playerCount"]
        let timing = JSONValue.object(settings.filter { keys.contains($0.key) })
        guard let config = try? timing.read(RhythmConfig.self) else { return }
        gameMeter = config.beatsPerBar
        gamePlayerCount = config.playerCount
        tempoMap = try? RhythmTempoMap(bpm: config.bpm, firstBeat: config.firstBeat + config.offsetMS / 1000,
                                       points: config.tempoPoints)
    }

    func position(for motion: BeatMotion, at sourceTime: Double) -> (beat: Double, meter: Int) {
        if let tempoMap, let meter = gameMeter {
            return (tempoMap.beat(atTime: sourceTime), meter)
        }
        let bpm = motion.followTrack ? trackBPM ?? motion.bpm : motion.bpm
        let first = motion.followTrack ? trackFirstBeat ?? motion.firstBeat : motion.firstBeat
        return ((sourceTime - first) * bpm / 60, motion.beatsPerBar)
    }
}

/// 唯一写入点在 ShowPlayer 的页时钟、游戏信号和操作员指令。两个窗口反复取帧不消费事件。
struct AnimationTriggerState {
    private var pageID: UUID?
    private var active: [Int] = []
    private var starts: [UUID: Double] = [:]
    private var byEvent: [String: [Int]] = [:]
    private var byStep: [Int: [Int]] = [:]
    private var markers: [Int] = []
    private var lastPageTime: Double?
    private var previousPosition: Double?
    private var livePosition: Double?
    private var trackEnded = false
    private var duration: Double?
    private var grid: AnimationBeatGrid?
    private(set) var needsMusicTime = false

    mutating func reset(for page: StagePage, musicDuration: Double? = nil) {
        self = Self()
        pageID = page.id
        duration = musicDuration
        var cueTimes: [UUID: Double]?
        var usesBeat = false
        for i in page.layers.indices {
            let layer = page.layers[i]
            guard !layer.hidden, layer.supportsAnimationTriggers else { continue }
            let trigger = layer.animationTrigger ?? AnimationTrigger()
            guard layer.beatMotion != nil || trigger.kind != .timeline else { continue }
            active.append(i)
            if layer.beatMotion != nil { usesBeat = true }
            guard trigger.valid else { continue }
            switch trigger.kind {
            case .timeline: break
            case .manual: byStep[trigger.step, default: []].append(i)
            case .music: markers.append(i)
            case .clap: byEvent["press", default: []].append(i)
            case .gameEvent: byEvent[trigger.event, default: []].append(i)
            case .stageCue:
                if cueTimes == nil {
                    cueTimes = Dictionary((page.stageCues ?? []).map { ($0.id, $0.time) }, uniquingKeysWith: { a, _ in a })
                }
                if let id = trigger.cueID, let time = cueTimes?[id] { starts[layer.id] = time }
            }
        }
        needsMusicTime = page.musicLayer != nil && (usesBeat || !markers.isEmpty)
        if usesBeat, needsMusicTime { grid = AnimationBeatGrid(page: page) }
    }

    /// 本轮重试保留主轨和操作员已执行的动作，只重装游戏事件。
    mutating func resetRound(on page: StagePage) {
        guard page.id == pageID else { return }
        for indices in byEvent.values {
            for i in indices where page.layers.indices.contains(i) { starts[page.layers[i].id] = nil }
        }
    }

    func nextStep(on page: StagePage) -> Int? {
        guard page.id == pageID else { return nil }
        return byStep.keys.min()
    }

    @discardableResult mutating func advance(on page: StagePage, at time: Double) -> Bool {
        guard time.isFinite, time >= 0, let step = nextStep(on: page),
              let indices = byStep.removeValue(forKey: step) else { return false }
        for i in indices where page.layers.indices.contains(i) { starts[page.layers[i].id] = time }
        return true
    }

    private mutating func fire(_ layer: StageLayer, trigger: AnimationTrigger, at time: Double) {
        guard time.isFinite, time >= 0 else { return }
        if let prior = starts[layer.id] {
            guard time > prior + 1e-9 else { return }
            switch trigger.retrigger {
            case .once: return
            case .restart: break
            case .afterFinish:
                guard layer.duration > 0, time + 1e-9 >= prior + trigger.delay + layer.duration else { return }
            }
        }
        starts[layer.id] = time
    }

    mutating func receive(_ signal: GameSignal, on page: StagePage, at time: Double) {
        guard page.id == pageID, let indices = byEvent[signal.name],
              time.isFinite, time >= 0, signal.time.isFinite, signal.time >= 0 else { return }
        // 普通游戏与选段信号已在页面时基内。整曲循环的运行时则按圈内秒数报告。
        var stamp = signal.time
        if let duration, duration > 0, page.musicLayer?.loop == true, stamp < duration, time >= duration {
            stamp += max(0, floor((time - stamp + 1e-8) / duration)) * duration
        }
        guard stamp <= time + 1e-6 else { return }
        for i in indices where page.layers.indices.contains(i) {
            let layer = page.layers[i]
            guard let trigger = layer.animationTrigger, trigger.player == nil || trigger.player == signal.player else { continue }
            fire(layer, trigger: trigger, at: min(time, stamp))
        }
    }

    /// 一次取样可能跨越多圈，也可能正好回到同一位置。按圈长算出第一个和最后一个越点，
    /// 避免在很短的循环中逐圈补发。只有实际两个读数和原速播放吻合时才走此路径。
    private mutating func loopCrossings(for layer: StageLayer, trigger: AnimationTrigger, from old: Double,
                                        to position: Double, lower: Double, upper: Double,
                                        elapsed: Double, at time: Double) -> Bool {
        let marker = trigger.musicTime
        let span = upper - lower
        guard span > 0, marker >= lower, marker < upper, old < upper, position >= lower, position < upper else { return false }
        let missing = elapsed - (position - old)
        let wraps = (missing / span).rounded()
        guard wraps >= 1, abs(missing - wraps * span) <= min(0.004, span / 4) else { return false }
        let crossings = wraps + (position >= marker ? 1 : 0) - (old >= marker ? 1 : 0)
        guard crossings >= 1 else { return true }
        let last = time - (position >= marker ? position - marker : position - marker + span)
        let first = last - (crossings - 1) * span
        switch trigger.retrigger {
        case .once: fire(layer, trigger: trigger, at: max(0, first))
        case .restart: fire(layer, trigger: trigger, at: max(0, last))
        case .afterFinish:
            let length = trigger.delay + layer.duration
            guard layer.duration > 0 else {
                if starts[layer.id] == nil { fire(layer, trigger: trigger, at: max(0, first)) }
                return true
            }
            let ready = starts[layer.id].map { $0 + length } ?? first
            let origin = first + max(0, ceil((ready - first - 1e-9) / span)) * span
            let stride = max(1, ceil((length - 1e-9) / span)) * span
            if origin <= last + 1e-8 {
                let count = max(0, floor((last - origin + 1e-8) / stride))
                fire(layer, trigger: trigger, at: min(time, origin + count * stride))
            }
        }
        return true
    }

    mutating func update(page: StagePage, time: Double, musicTime: Double?, musicEndedAt: Double? = nil) {
        guard time.isFinite, time >= 0 else { return }
        if pageID == nil { reset(for: page) }
        guard page.id == pageID, needsMusicTime, lastPageTime.map({ time > $0 }) ?? true else { return }
        let previousTime = lastPageTime
        lastPageTime = time
        livePosition = musicTime.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        guard livePosition != nil || !trackEnded else { return }
        trackEnded = livePosition == nil && musicEndedAt != nil
        let old = previousPosition
        previousPosition = livePosition ?? musicEndedAt
        guard !markers.isEmpty, let position = previousPosition, position.isFinite, position >= 0,
              let track = page.musicLayer else { return }
        // 掉帧时按两个实际采样点之间的比例恢复精确越点时刻。回绕只看跨过的两个区间。
        let elapsed = max(0, time - (previousTime ?? track.start))
        let lower = track.loopStart ?? track.trimStart
        let upper = track.loopEnd ?? duration
        for i in markers where page.layers.indices.contains(i) {
            let layer = page.layers[i]
            guard let trigger = layer.animationTrigger else { continue }
            let marker = trigger.musicTime
            guard marker >= track.trimStart else { continue }
            var stamp: Double?
            if let old {
                if track.loop, let upper, loopCrossings(for: layer, trigger: trigger, from: old, to: position,
                                                       lower: lower, upper: upper, elapsed: elapsed, at: time) { continue }
                if position >= old {
                    if old < marker, marker <= position {
                        stamp = time - elapsed * (position - marker) / (position - old)
                    }
                } else {
                    // 重启时 0 或循环区间起点也会触发。区间终点按半开区间处理。
                    if let upper, old < marker, marker < upper, track.loop {
                        let distance = upper - old + max(0, position - lower)
                        if distance > 0 {
                            stamp = time - elapsed * (distance - (marker - old)) / distance
                        }
                    }
                    if marker >= lower, marker <= position {
                        let newStamp = time - min(elapsed, position - marker)
                        if stamp == nil || trigger.retrigger != .once { stamp = newStamp }
                    }
                }
            } else if marker <= position, marker + 0.002 >= position - elapsed {
                // 续播进入一页不补发已过期的标记。正常从中间预览则还原对应的局部时间。
                // 媒体和页面时钟在两次独立的读取中可能相差少许，避免漏掉恰好位于入点的标记。
                stamp = max(0, time - (position - marker))
            }
            if let stamp { fire(layer, trigger: trigger, at: max(0, stamp)) }
        }
    }

    func rendered(_ page: StagePage, at time: Double) -> StagePage {
        guard page.id == pageID, !active.isEmpty else { return page }
        var result = page
        for i in active where page.layers.indices.contains(i) {
            var layer = page.layers[i]
            if let trigger = layer.animationTrigger, trigger.kind != .timeline {
                guard let start = starts[layer.id], start <= time else {
                    result.layers[i].hidden = true
                    continue
                }
                layer.start = start + trigger.delay
            }
            if var motion = layer.beatMotion, let grid, let livePosition {
                let position = grid.position(for: motion, at: livePosition)
                motion.sample = motion.sampled(beat: position.beat, beatsPerBar: position.meter)
                layer.beatMotion = motion
            }
            result.layers[i] = layer
        }
        return result
    }

    static func preview(_ page: StagePage, at time: Double, musicDuration: Double? = nil) -> StagePage {
        var state = Self()
        state.reset(for: page, musicDuration: musicDuration)
        state.updatePreview(page: page, time: time, musicDuration: musicDuration)
        return state.rendered(page, at: time)
    }

    /// 拖动预览时可能一次越过整段音乐，补上真实入点和结束时刻，避免把动画推迟到拖动落点。
    mutating func updatePreview(page: StagePage, time: Double, musicDuration: Double?) {
        guard needsMusicTime, let music = page.musicLayer, time >= music.start else { return }
        if lastPageTime == nil {
            update(page: page, time: music.start, musicTime: music.trimStart)
        }
        if let musicDuration {
            let flow = PageFlow(page: page, sourceDuration: musicDuration)
            if let end = flow.musicEnd, time >= end {
                let position = flow.musicTime(at: max(0, end - 1e-7)).map { min(musicDuration, $0 + 1e-7) }
                update(page: page, time: end, musicTime: nil, musicEndedAt: position)
                return
            }
        } else if music.duration > 0, time >= music.start + music.duration {
            update(page: page, time: music.start + music.duration, musicTime: nil, musicEndedAt: music.trimStart + music.duration)
            return
        }
        let source = Self.previewPosition(on: page, at: time, musicDuration: musicDuration)
        update(page: page, time: time, musicTime: source)
    }

    static func previewPosition(on page: StagePage, at time: Double, musicDuration: Double?) -> Double? {
        guard let music = page.musicLayer, time >= music.start else { return nil }
        if let musicDuration {
            return PageFlow(page: page, sourceDuration: musicDuration).musicTime(at: time)
        }
        let offset = time - music.start
        guard music.duration <= 0 || offset < music.duration else { return nil }
        return music.trimStart + offset
    }
}
