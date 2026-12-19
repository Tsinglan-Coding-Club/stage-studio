import Foundation

struct RhythmNote: Codable, Equatable {
    var denominator: Int = 4
    var dots: Int = 0
    var isRest: Bool = false
    var midiPitch: Int = 60
    var tieToNext: Bool = false
    var velocity: Int = 88
    var pitched: Bool = false
    var duration: RhythmFraction { RhythmFraction(numerator:beats.isFinite ? Int((beats*128).rounded()) : 0,denominator:128) }
    var beats: Double {
        guard [1,2,4,8,16,32,64].contains(denominator), (0...3).contains(dots) else { return 0 }
        return 4 / Double(denominator) * (2 - pow(0.5, Double(dots)))
    }
}
struct RhythmPlayerConfig: Codable, Equatable {
    var joinBar: Int = 1
    var phrase: [[RhythmNote]] = []
    var repeatPhrase: Bool = true
    var repeatStartBar: Int = 1
    var repeatEndBar: Int = 0
    var repeatCount: Int = 0
    var nextPhrase: [[RhythmNote]] = []
    var phraseSourcePlayer: Int? = nil
}
struct RhythmTempoPoint: Codable, Equatable {
    var position: RhythmFraction
    var bpm: Double
    var rampToNext: Bool = false
    var beat: Double {
        get { position.value }
        set { position = RhythmFraction.approximating(newValue) }
    }
    init(beat: Double, bpm: Double, rampToNext: Bool = false) {
        self.position = RhythmFraction.approximating(beat); self.bpm = bpm; self.rampToNext = rampToNext
    }
    init(position: RhythmFraction, bpm: Double, rampToNext: Bool = false) {
        self.position = position; self.bpm = bpm; self.rampToNext = rampToNext
    }
    private enum CodingKeys: String, CodingKey { case beat, position, bpm, rampToNext }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy:CodingKeys.self)
        if let rational = try c.decodeIfPresent(RhythmFraction.self,forKey:.position) { position = rational }
        else { position = RhythmFraction.approximating(try c.decode(Double.self,forKey:.beat)) }
        bpm = try c.decode(Double.self,forKey:.bpm); rampToNext = try c.decodeIfPresent(Bool.self,forKey:.rampToNext) ?? false
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy:CodingKeys.self)
        try c.encode(position,forKey:.position); try c.encode(beat,forKey:.beat)
        try c.encode(bpm,forKey:.bpm); try c.encode(rampToNext,forKey:.rampToNext)
    }
}
enum RhythmVictoryRule: String, Codable, CaseIterable { case allPlayers, anyPlayer }
struct RhythmConfig: Codable, Equatable {
    var playerCount: Int = 3
    var bars: Int = 4
    var windowMS: Double = 100
    var inputOffsetMS: Double = 0
    var bpm: Double = 90
    var firstBeat: Double = 4
    var beatsPerBar: Int = 4
    var offsetMS: Double = 0
    var maxMistakes: Int = 3
    var players: [RhythmPlayerConfig] = []
    var tempoPoints: [RhythmTempoPoint] = []
    var victoryRule: RhythmVictoryRule = .anyPlayer
    var minimumAccuracy: Double = 0
    var pointsPerHit: Int = 100
    var pointsPerMistake: Int = 0
    var melody: [RhythmMelodyNote] = []
    var simultaneousStart: Bool = false
    var rehearsal: RhythmRehearsalConfig? = nil
    var waveformAnchors: [RhythmWaveformAnchor] = []
    var cueLanguage: StageCueLanguage? = nil
}
enum RhythmError: Error { case invalid(String) }
struct RhythmTempoMap {
    let points: [RhythmTempoPoint]
    let firstBeat: Double
    private let startTimes: [Double]
    private let slopes: [Double]
    init(bpm: Double, firstBeat: Double, points: [RhythmTempoPoint] = []) throws {
        guard bpm.isFinite, (1...600).contains(bpm), firstBeat.isFinite, (0...86400).contains(firstBeat), points.count <= 4096 else { throw RhythmError.invalid("速度或首拍无效") }
        var all = points
        if all.isEmpty || all[0].beat > 0 { all.insert(RhythmTempoPoint(beat: 0, bpm: bpm), at: 0) }
        guard all.first?.beat == 0 else { throw RhythmError.invalid("变速图须从零拍开始") }
        for i in all.indices {
            guard all[i].beat.isFinite, (0...1_000_000).contains(all[i].beat), all[i].bpm.isFinite, (1...600).contains(all[i].bpm), i == 0 || all[i].beat-all[i-1].beat >= 0.000001 else { throw RhythmError.invalid("变速点须递增且速度在1–600之间") }
        }
        // 只在建图时积分一次。读谱、判定和排练定位共享这些分段边界。
        var times = [firstBeat], rates = Array(repeating: 0.0, count: all.count)
        for i in all.indices.dropLast() {
            let point = all[i], next = all[i+1], length = next.beat-point.beat
            let slope = point.rampToNext ? (next.bpm-point.bpm)/length : 0
            if abs(slope) > 1e-12 { rates[i] = slope }
            let duration = Self.seconds(length, bpm: point.bpm, slope: rates[i])
            times.append(times[i]+duration)
        }
        self.points = all; self.firstBeat = firstBeat
        self.startTimes = times; self.slopes = rates
    }
    private static func seconds(_ distance: Double, bpm: Double, slope: Double) -> Double {
        slope == 0 ? 60 * distance / bpm : 60 / slope * log1p(slope * distance / bpm)
    }
    private func segment(_ value: Double, starts: (Int) -> Double) -> Int {
        var low = 0, high = points.count
        while low+1 < high {
            let middle = (low+high)/2
            if starts(middle) <= value { low = middle } else { high = middle }
        }
        return low
    }
    func time(atBeat beat: Double) -> Double {
        guard beat.isFinite, abs(beat) <= 1_000_000_000 else { return .nan }
        if beat < 0 { return firstBeat + beat * 60 / points[0].bpm }
        let i = segment(beat) { points[$0].beat }
        return startTimes[i] + Self.seconds(beat-points[i].beat, bpm: points[i].bpm, slope: slopes[i])
    }
    func beat(atTime time: Double) -> Double {
        guard time.isFinite, abs(time) <= 1_000_000_000 else { return .nan }
        if time < firstBeat { return (time-firstBeat)*points[0].bpm/60 }
        let i = segment(time) { startTimes[$0] }
        let remaining = time-startTimes[i], slope = slopes[i], point = points[i]
        if slope != 0 { return point.beat + point.bpm * expm1(remaining*slope/60)/slope }
        return point.beat + remaining*point.bpm/60
    }
}
enum RhythmPhase: String, Codable { case waiting, leadIn, preparing, playing, completed, failed, unstarted }
enum RhythmOutcome: String, Codable { case waiting, playing, success, failure }
/// 仅整数显示会把 99.6% 误报为满分。两个端点只用于确实全中或无一命中的演奏。
func rhythmPercent(_ ratio: Double?) -> String {
    guard let ratio, ratio.isFinite else { return "—" }
    if ratio <= 0 { return "0%" }
    if ratio >= 1 { return "100%" }
    return "\(max(1,min(99,Int((100*ratio).rounded()))))%"
}
enum RhythmTargetState: String, Codable { case pending, hit, miss }
enum RhythmEventKind: String, Codable { case press, start, preparationHit, hit, unison, miss, extra, out, completed, rejected, unstarted }
struct RhythmTarget: Equatable {
    var id: Int
    var time: Double
    var endTime: Double
    var beat: Double
    var note: RhythmNote
    var state: RhythmTargetState = .pending
    var requiresAttack: Bool = true
    var hitTime: Double?
    var beatPosition: RhythmFraction { RhythmFraction(numerator:Int((beat*128).rounded()),denominator:128) }
}
struct RhythmEvent {
    var kind: RhythmEventKind
    var player: Int?
    var time: Double
    var targetID: Int? = nil
    var errorMS: Double? = nil
    var comboAtEvent: Int? = nil
}
struct RhythmPlayerSnapshot {
    var targets: [RhythmTarget] = []
    var hits = 0, misses = 0, mistakes = 0, combo = 0
    var accuracy: Double? { hits + mistakes > 0 ? Double(hits)/Double(hits+mistakes) : nil }
    var score: Int = 0
    var outcome: RhythmOutcome = .waiting
    var joinTime: Double? = nil
}
struct RhythmSnapshot {
    var tempoMap: RhythmTempoMap?
    var time: Double = 0
    var phase: RhythmPhase = .waiting
    var preparationStart: Double? = nil
    var formalStart: Double? = nil
    var endTime: Double? = nil
    var countdown: Int? = nil
    var players: [RhythmPlayerSnapshot] = []
    var events: [RhythmEvent] = []
    var rejection: String? = nil
    var teamAccuracy: Double? {
        let hits = players.reduce(0) {$0+$1.hits}, mistakes = players.reduce(0) {$0+$1.mistakes}
        return hits+mistakes > 0 ? Double(hits)/Double(hits+mistakes) : nil
    }
}

// Limit decoded collections while reading, rather than allocating arbitrary arrays
// and discovering their size only when a runtime is created.
private struct RhythmBoundedArray<Element: Decodable>: Decodable {
    let values: [Element]
    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        let limit = Element.self == RhythmPlayerConfig.self ? 3 : Element.self == RhythmNote.self ? 512 : 4096
        guard (container.count ?? 0) <= limit else { throw RhythmError.invalid("谱面集合过大") }
        var result: [Element] = []
        while !container.isAtEnd {
            guard result.count < limit else { throw RhythmError.invalid("谱面集合过大") }
            result.append(try container.decode(Element.self))
        }
        values = result
    }
}
extension RhythmPlayerConfig {
    private enum CodingKeys: String, CodingKey { case joinBar, phrase, repeatPhrase, repeatStartBar, repeatEndBar, repeatCount, nextPhrase, phraseSourcePlayer }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        joinBar = try c.decodeIfPresent(Int.self, forKey: .joinBar) ?? 1
        repeatPhrase = try c.decodeIfPresent(Bool.self, forKey: .repeatPhrase) ?? true
        repeatStartBar = try c.decodeIfPresent(Int.self,forKey:.repeatStartBar) ?? 1
        repeatEndBar = try c.decodeIfPresent(Int.self,forKey:.repeatEndBar) ?? 0
        repeatCount = try c.decodeIfPresent(Int.self,forKey:.repeatCount) ?? 0
        phraseSourcePlayer = try c.decodeIfPresent(Int.self,forKey:.phraseSourcePlayer)
        nextPhrase = []
        if c.contains(.nextPhrase), !(try c.decodeNil(forKey:.nextPhrase)) {
            var next = try c.nestedUnkeyedContainer(forKey:.nextPhrase)
            var count = 0
            guard (next.count ?? 0) <= 4096 else { throw RhythmError.invalid("接续乐句过长") }
            while !next.isAtEnd {
                guard nextPhrase.count < 4096 else { throw RhythmError.invalid("接续乐句过长") }
                let notes = try next.decode(RhythmBoundedArray<RhythmNote>.self).values
                count += notes.count
                guard count <= 262144 else { throw RhythmError.invalid("接续乐句音符过多") }
                nextPhrase.append(notes)
            }
        }
        phrase = []
        if c.contains(.phrase), !(try c.decodeNil(forKey:.phrase)) {
            var bars = try c.nestedUnkeyedContainer(forKey:.phrase)
            guard (bars.count ?? 0) <= 4096 else { throw RhythmError.invalid("谱面小节过多") }
            var total = 0
            while !bars.isAtEnd {
                guard phrase.count < 4096 else { throw RhythmError.invalid("谱面小节过多") }
                let notes = try bars.decode(RhythmBoundedArray<RhythmNote>.self).values
                total += notes.count
                guard total <= 262144 else { throw RhythmError.invalid("谱面音符过多") }
                phrase.append(notes)
            }
        }
    }
}
extension RhythmConfig {
    private enum CodingKeys: String, CodingKey {
        case playerCount, bars, windowMS, inputOffsetMS, bpm, firstBeat, beatsPerBar, offsetMS, maxMistakes, players, tempoPoints, victoryRule, minimumAccuracy, pointsPerHit, pointsPerMistake, melody, simultaneousStart, rehearsal, waveformAnchors, cueLanguage
    }
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        playerCount = try c.decodeIfPresent(Int.self,forKey:.playerCount) ?? playerCount
        bars = try c.decodeIfPresent(Int.self,forKey:.bars) ?? bars
        windowMS = try c.decodeIfPresent(Double.self,forKey:.windowMS) ?? windowMS
        inputOffsetMS = try c.decodeIfPresent(Double.self,forKey:.inputOffsetMS) ?? inputOffsetMS
        bpm = try c.decodeIfPresent(Double.self,forKey:.bpm) ?? bpm
        firstBeat = try c.decodeIfPresent(Double.self,forKey:.firstBeat) ?? firstBeat
        beatsPerBar = try c.decodeIfPresent(Int.self,forKey:.beatsPerBar) ?? beatsPerBar
        offsetMS = try c.decodeIfPresent(Double.self,forKey:.offsetMS) ?? offsetMS
        maxMistakes = try c.decodeIfPresent(Int.self,forKey:.maxMistakes) ?? maxMistakes
        victoryRule = try c.decodeIfPresent(RhythmVictoryRule.self,forKey:.victoryRule) ?? .allPlayers
        minimumAccuracy = try c.decodeIfPresent(Double.self,forKey:.minimumAccuracy) ?? minimumAccuracy
        pointsPerHit = try c.decodeIfPresent(Int.self,forKey:.pointsPerHit) ?? pointsPerHit
        pointsPerMistake = try c.decodeIfPresent(Int.self,forKey:.pointsPerMistake) ?? pointsPerMistake
        players = try c.decodeIfPresent(RhythmBoundedArray<RhythmPlayerConfig>.self,forKey:.players)?.values ?? []
        tempoPoints = try c.decodeIfPresent(RhythmBoundedArray<RhythmTempoPoint>.self,forKey:.tempoPoints)?.values ?? []
        melody = try c.decodeIfPresent(RhythmBoundedArray<RhythmMelodyNote>.self,forKey:.melody)?.values ?? []
        simultaneousStart = try c.decodeIfPresent(Bool.self,forKey:.simultaneousStart) ?? false
        rehearsal = try c.decodeIfPresent(RhythmRehearsalConfig.self,forKey:.rehearsal)
        cueLanguage = try c.decodeIfPresent(StageCueLanguage.self, forKey: .cueLanguage)
        waveformAnchors = try c.decodeIfPresent(RhythmBoundedArray<RhythmWaveformAnchor>.self,forKey:.waveformAnchors)?.values ?? []
        guard players.count <= 3 else { throw RhythmError.invalid("最多三名玩家") }
        try materializePhraseLinks()
        // A decode-only caller receives the same validation as an engine caller.
        _ = try RhythmEngine(config:self,duration:86400)
    }
}

// Legacy rhythm-only notes omitted pitch/velocity metadata.
extension RhythmNote {
    private enum CodingKeys: String, CodingKey { case denominator, dots, isRest, midiPitch, tieToNext, velocity, pitched }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy:CodingKeys.self)
        denominator = try c.decodeIfPresent(Int.self,forKey:.denominator) ?? 4
        dots = try c.decodeIfPresent(Int.self,forKey:.dots) ?? 0
        isRest = try c.decodeIfPresent(Bool.self,forKey:.isRest) ?? false
        midiPitch = try c.decodeIfPresent(Int.self,forKey:.midiPitch) ?? 60
        tieToNext = try c.decodeIfPresent(Bool.self,forKey:.tieToNext) ?? false
        velocity = try c.decodeIfPresent(Int.self,forKey:.velocity) ?? 88
        pitched = try c.decodeIfPresent(Bool.self,forKey:.pitched) ?? false
    }
}
