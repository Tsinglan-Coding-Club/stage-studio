import Foundation

/// Musical positions remain rational in saved authoring data. Seconds are derived.
struct RhythmFraction: Codable, Equatable, Hashable {
    var numerator: Int
    var denominator: Int = 1
    init(numerator: Int, denominator: Int = 1) {
        self.numerator = numerator; self.denominator = denominator
        if abs(Double(numerator)) <= 1_000_000_000, (1...65536).contains(denominator) {
            var a = abs(numerator), b = denominator
            while b != 0 { let remainder = a % b; a = b; b = remainder }
            self.numerator /= max(1,a); self.denominator /= max(1,a)
        }
    }
    static func approximating(_ value: Double) -> RhythmFraction {
        guard value.isFinite, abs(value) <= 1_000_000 else { return .init(numerator:0,denominator:0) }
        let sign = value < 0 ? -1 : 1
        var x = abs(value), p0 = 0, q0 = 1, p1 = 1, q1 = 0
        for _ in 0..<64 {
            guard x.isFinite, x < 1_000_000_001 else { break }
            let a = Int(floor(x)), p = a*p1+p0, q = a*q1+q0
            if p > 1_000_000_000 || q > 65536 { break }
            p0 = p1; q0 = q1; p1 = p; q1 = q
            if abs(Double(p)/Double(q)-abs(value)) <= 1e-12 { break }
            let fraction = x-Double(a)
            if fraction < 1e-14 { break }; x = 1/fraction
        }
        return .init(numerator:sign*p1,denominator:max(1,q1))
    }
    var value: Double { Double(numerator)/Double(denominator) }
    func validate(nonnegative: Bool = true) throws {
        guard abs(Double(numerator)) <= 1_000_000_000, (1...65536).contains(denominator), value.isFinite, abs(value) <= 1_000_000, !nonnegative || numerator >= 0 else { throw RhythmError.invalid("音乐拍位分数无效") }
    }
    private enum CodingKeys: String, CodingKey { case numerator, denominator }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy:CodingKeys.self)
        self.init(numerator:try c.decode(Int.self,forKey:.numerator),denominator:try c.decodeIfPresent(Int.self,forKey:.denominator) ?? 1)
        try validate(nonnegative:false)
    }
}
struct RhythmMelodyNote: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var beat: RhythmFraction
    var duration: RhythmFraction
    var midiPitch: Int
    var velocity: Int = 88
    var tieToNext: Bool = false
    private enum CodingKeys: String, CodingKey { case id, beat, duration, midiPitch, velocity, tieToNext }
    init(id: UUID = UUID(), beat: RhythmFraction, duration: RhythmFraction, midiPitch: Int, velocity: Int = 88, tieToNext: Bool = false) {
        self.id = id; self.beat = beat; self.duration = duration; self.midiPitch = midiPitch; self.velocity = velocity; self.tieToNext = tieToNext
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy:CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self,forKey:.id) ?? UUID()
        beat = try c.decode(RhythmFraction.self,forKey:.beat); duration = try c.decode(RhythmFraction.self,forKey:.duration)
        midiPitch = try c.decode(Int.self,forKey:.midiPitch); velocity = try c.decodeIfPresent(Int.self,forKey:.velocity) ?? 88; tieToNext = try c.decodeIfPresent(Bool.self,forKey:.tieToNext) ?? false
    }
}
struct RhythmWaveformAnchor: Codable, Equatable {
    var beat: RhythmFraction
    var time: Double
}
struct RhythmRehearsalConfig: Codable, Equatable {
    var startBeat: RhythmFraction
    var endBeat: RhythmFraction
    var preparationBeats: Int = 4
    var gapSeconds: Double = 0
    var repeatCount: Int = 1
    var playbackRate: Double = 1
    var formalStartBar: Int? = nil
}
enum RhythmRehearsalStage { case preparation, playing, gap, finished }
struct RhythmRehearsalPosition {
    var pass: Int
    var songTime: Double?
    var stage: RhythmRehearsalStage
    var countdown: Int?
}
/// Host resets voices, input queue, and local trial engine whenever pass changes.
/// Absolute elapsed time determines pass; repeated addition cannot accumulate drift.
struct RhythmRehearsalPlan {
    let config: RhythmRehearsalConfig
    let tempoMap: RhythmTempoMap
    let startTime: Double, endTime: Double, preparationSeconds: Double, playingSeconds: Double, cycleSeconds: Double
    init(config: RhythmRehearsalConfig, tempoMap: RhythmTempoMap) throws {
        try config.startBeat.validate(nonnegative:false); try config.endBeat.validate(nonnegative:false)
        guard config.endBeat.value > config.startBeat.value, (0...128).contains(config.preparationBeats), config.gapSeconds.isFinite, (0...3600).contains(config.gapSeconds), (0...100000).contains(config.repeatCount), config.playbackRate.isFinite, (0.25...2).contains(config.playbackRate) else { throw RhythmError.invalid("排练循环参数无效") }
        guard config.formalStartBar.map({(1...4096).contains($0)}) ?? true else{throw RhythmError.invalid("正式段模拟起点须为1至4096小节")}
        self.config = config; self.tempoMap = tempoMap
        let mappedStart = tempoMap.time(atBeat:config.startBeat.value)
        let mappedEnd = tempoMap.time(atBeat:config.endBeat.value)
        guard mappedStart.isFinite, mappedEnd.isFinite, mappedStart >= -1e-9, mappedEnd > mappedStart else { throw RhythmError.invalid("排练选段必须位于原曲零秒之后") }
        // Negative musical beats are valid inside the recorded introduction.
        // The silent preparation may precede zero; actual media playback may not.
        startTime = max(0,mappedStart); endTime = mappedEnd
        playingSeconds = (endTime-startTime)/config.playbackRate
        preparationSeconds = (startTime-tempoMap.time(atBeat:config.startBeat.value-Double(config.preparationBeats)))/config.playbackRate
        cycleSeconds = preparationSeconds+playingSeconds+config.gapSeconds
        guard cycleSeconds.isFinite, cycleSeconds >= 0.000001 else { throw RhythmError.invalid("排练循环过短") }
    }
    func position(at elapsed: Double) -> RhythmRehearsalPosition {
        guard elapsed.isFinite, (0...1_000_000_000).contains(elapsed) else { return .init(pass:0,songTime:nil,stage:.finished,countdown:nil) }
        let index = floor(elapsed/cycleSeconds+1e-10)
        if config.repeatCount > 0 && index >= Double(config.repeatCount) { return .init(pass:config.repeatCount,songTime:endTime,stage:.finished,countdown:nil) }
        let pass = Int(index)+1, local = max(0,elapsed-index*cycleSeconds)
        if local < preparationSeconds {
            let t = startTime-(preparationSeconds-local)*config.playbackRate
            return .init(pass:pass,songTime:nil,stage:.preparation,countdown:max(1,Int(ceil(config.startBeat.value-tempoMap.beat(atTime:t)-1e-9))))
        }
        if local < preparationSeconds+playingSeconds { return .init(pass:pass,songTime:startTime+(local-preparationSeconds)*config.playbackRate,stage:.playing,countdown:nil) }
        return .init(pass:pass,songTime:nil,stage:.gap,countdown:nil)
    }
}
extension RhythmConfig {
    /// Read musical onsets once per chord. Incoming ties do not generate attacks.
    var melodyAttackOnsets: [RhythmFraction] {
        let sorted = melody.sorted { $0.beat.value == $1.beat.value ? $0.midiPitch < $1.midiPitch : $0.beat.value < $1.beat.value }
        var incoming: [Int: Double] = [:], results: [RhythmFraction] = []
        for note in sorted {
            let tied = incoming[note.midiPitch].map {abs($0-note.beat.value)<1e-9} ?? false
            if !tied, results.last?.value != note.beat.value { results.append(note.beat) }
            incoming[note.midiPitch] = note.tieToNext ? note.beat.value+note.duration.value : nil
        }
        return results
    }
    mutating func copyMelodyOnsets(to player: Int, from startBeat: RhythmFraction, through endBeat: RhythmFraction) throws {
        try startBeat.validate(); try endBeat.validate()
        let start = startBeat.value, end = endBeat.value, meter = Double(beatsPerBar)
        guard (0..<playerCount).contains(player), (1...32).contains(beatsPerBar), end > start, end-start <= 4096*meter, abs(start/meter-(start/meter).rounded())<1e-9, abs(end/meter-(end/meter).rounded())<1e-9 else { throw RhythmError.invalid("复制起音须选择完整小节") }
        let onsets = melodyAttackOnsets.map(\.value).filter {$0 >= start && $0 < end}
        guard onsets.allSatisfy({abs($0*128-($0*128).rounded())<1e-8}) else { throw RhythmError.invalid("起音无法用当前常规音符与附点表示") }
        let candidates = [1,2,4,8,16,32,64].flatMap { denominator in (0...3).map { RhythmNote(denominator:denominator,dots:$0) } }.sorted {$0.beats > $1.beats}
        var phrase: [[RhythmNote]] = [], onsetIndex = 0, active = false
        for bar in 0..<Int((end-start)/meter) {
            var notes: [RhythmNote] = [], at = start+Double(bar)*meter
            let barEnd = at+meter
            while at < barEnd-1e-9 {
                if onsetIndex < onsets.count, abs(onsets[onsetIndex]-at)<1e-9 { active = true; onsetIndex += 1 }
                let boundary = min(barEnd,onsetIndex < onsets.count ? onsets[onsetIndex] : end)
                let remaining = boundary-at
                guard var note = candidates.first(where:{$0.beats <= remaining+1e-9}) else { throw RhythmError.invalid("谱面间隔无法表示") }
                note.isRest = !active; note.pitched = false
                note.tieToNext = active && (at+note.beats < boundary-1e-9 || boundary == barEnd && boundary < end && !(onsetIndex < onsets.count && abs(onsets[onsetIndex]-boundary)<1e-9))
                notes.append(note); at += note.beats
            }
            phrase.append(notes)
        }
        while players.count <= player { players.append(RhythmPlayerConfig()) }
        try setPhrase(phrase,for:player)
        players[player].repeatStartBar = 1; players[player].repeatEndBar = 0
    }
}

extension RhythmPlayerConfig {
    /// Repeat counts include the first pass. Intro, finite loop, suffix, next
    /// phrase each retain their order; zero count fills the remaining round.
    func expandedPhrase(bars: Int, beatsPerBar: Int) throws -> [[RhythmNote]] {
        guard (0...4096).contains(bars), (1...32).contains(beatsPerBar), (1...4096).contains(repeatStartBar), (0...4096).contains(repeatEndBar), (0...4096).contains(repeatCount), phrase.count <= 4096, nextPhrase.count <= 4096 else { throw RhythmError.invalid("乐句复用参数无效") }
        guard (phrase+nextPhrase).allSatisfy({!$0.isEmpty && $0.count <= 512}), (phrase+nextPhrase).reduce(0,{$0+$1.count}) <= 262144 else { throw RhythmError.invalid("乐句音符数量无效") }
        if phrase.isEmpty { return Array(repeating:Array(repeating:RhythmNote(),count:beatsPerBar),count:bars) }
        let end = repeatEndBar == 0 ? phrase.count : repeatEndBar
        guard repeatStartBar <= end, end <= phrase.count else { throw RhythmError.invalid("复用范围超出乐句") }
        var result: [[RhythmNote]] = []
        func append(_ source: ArraySlice<[RhythmNote]>) {
            let remaining = bars-result.count
            if remaining > 0 { result.append(contentsOf:source.prefix(remaining)) }
        }
        if !repeatPhrase { append(phrase[...]) }
        else {
            append(phrase.prefix(repeatStartBar-1))
            let loop = phrase[(repeatStartBar-1)..<end]
            let count = repeatCount == 0 ? bars : repeatCount
            for _ in 0..<count {
                if result.count >= bars { break }; append(loop)
            }
            if repeatCount > 0 { append(phrase.suffix(from:end)) }
        }
        if !repeatPhrase || repeatCount > 0 { append(nextPhrase[...]) }
        return result
    }
}

extension RhythmConfig {
    /// Draft diagnostics for replacement media. Actual start validates remaining
    /// music again because the operator may trigger later than this earliest case.
    func replacementConcerns(duration: Double) -> [String] {
        guard duration.isFinite, duration > 0 else { return [L("音乐时长无效", "Invalid track duration.")] }
        var concerns: [String] = []
        let map: RhythmTempoMap
        do { map = try RhythmTempoMap(bpm:bpm,firstBeat:firstBeat+offsetMS/1000,points:tempoPoints) }
        catch { return [L("首拍或速度图无效", "Check the first beat and tempo map.")] }
        if map.firstBeat >= duration { concerns.append(L("首拍超出音乐结尾", "The first beat falls outside the track.")) }
        if let last = waveformAnchors.last, last.time > duration { concerns.append(L("波形定位点超出音乐结尾", "A waveform marker falls past the end of the track.")) }
        if let rehearsal, map.time(atBeat:rehearsal.endBeat.value) > duration { concerns.append(L("排练选段结尾超出音乐", "The rehearsal range ends after the track.")) }
        guard (1...32).contains(beatsPerBar), (0...4096).contains(bars), duration <= 86400 else { return concerns+[L("拍号、局长或时长超出范围", "The meter, round length or track duration is out of range.")] }
        let formalBeat = Double(beatsPerBar)*2
        let available = Int(max(0,floor((map.beat(atTime:duration)-formalBeat+1e-8)/Double(max(1,beatsPerBar)))))
        let length = bars == 0 ? available : bars
        if length < 1 || length > available { concerns.append(L("音乐不足以容纳完整预备及正式 \(length) 小节", "The track is too short for a full count-in and a \(max(1, length))-bar round.")) }
        for i in 0..<max(0,min(3,playerCount)) {
            let join = simultaneousStart ? 1 : (i < players.count ? players[i].joinBar : 1)
            if join < 1 || join > length { concerns.append(L("玩家 \(i+1) 加入小节 \(join) 超出正式局长 \(length)", "Player \(i+1) enters at bar \(join), outside the \(length)-bar round.")) }
            else if map.time(atBeat:formalBeat+Double(join)*Double(beatsPerBar)) > duration+1e-8 { concerns.append(L("玩家 \(i+1) 第 \(join) 小节加入后不足一个完整小节", "Less than one full bar remains after Player \(i+1) enters at bar \(join).")) }
        }
        return concerns
    }
}


extension RhythmConfig {
    /// Stable A/B/C slots identify phrase sources. Joining, repeats and suffixes
    /// remain properties of the referencing player, not of the source phrase.
    func phraseOwner(for player:Int)throws->Int {
        guard (0..<3).contains(player) else{throw RhythmError.invalid("玩家编号无效")}
        var current=player;var visited=Set<Int>()
        while players.indices.contains(current),let source=players[current].phraseSourcePlayer {
            guard visited.insert(current).inserted else{throw RhythmError.invalid("共享乐句关联形成循环")}
            guard players.indices.contains(source) else{throw RhythmError.invalid("共享乐句引用了不存在的玩家")}
            current=source
        }
        guard !visited.contains(current) else{throw RhythmError.invalid("共享乐句不能引用自身或形成循环")}
        return current
    }
    func validatePhraseLinks()throws {
        guard players.count<=3 else{throw RhythmError.invalid("最多三名玩家")}
        for player in players.indices {_ = try phraseOwner(for:player)}
    }
    func resolvedPlayer(at player:Int)throws->RhythmPlayerConfig {
        guard (0..<3).contains(player) else{throw RhythmError.invalid("玩家编号无效")}
        guard players.indices.contains(player) else{return RhythmPlayerConfig()}
        var result=players[player];let owner=try phraseOwner(for:player)
        result.phrase=players[owner].phrase
        return result
    }
    func phraseUsers(for player:Int)throws->[Int] {
        let owner=try phraseOwner(for:player)
        return try players.indices.filter {try phraseOwner(for:$0)==owner}
    }
    /// Keep a materialized fallback for older readers, while flattening valid
    /// chains into a clear shared group. No musical content is discarded.
    mutating func materializePhraseLinks()throws {
        try validatePhraseLinks()
        let owners=try players.indices.map {try phraseOwner(for:$0)}
        let phrases=owners.map {players[$0].phrase}
        for player in players.indices {players[player].phrase=phrases[player];players[player].phraseSourcePlayer=owners[player]==player ? nil:owners[player]}
    }
    mutating func setPhrase(_ phrase:[[RhythmNote]],for player:Int)throws {
        guard (0..<3).contains(player) else{throw RhythmError.invalid("玩家编号无效")}
        var next=self
        while next.players.count<=player {next.players.append(RhythmPlayerConfig())}
        try next.materializePhraseLinks()
        let owner=try next.phraseOwner(for:player)
        next.players[owner].phrase=phrase
        try next.materializePhraseLinks();self=next
    }
    mutating func linkPhrase(of player:Int,to source:Int)throws {
        guard players.indices.contains(player),players.indices.contains(source),player != source else{throw RhythmError.invalid("请选择另一位已保存的玩家作为乐句来源")}
        var next=self;try next.materializePhraseLinks()
        let owner=try next.phraseOwner(for:source)
        guard owner != player else{throw RhythmError.invalid("这些玩家已共用同一乐句，不能形成自引用")}
        next.players[player].phraseSourcePlayer=owner
        try next.materializePhraseLinks();self=next
    }
    mutating func unlinkPhrase(of player:Int)throws {
        guard players.indices.contains(player) else{throw RhythmError.invalid("玩家编号无效")}
        var next=self;try next.materializePhraseLinks()
        let owner=try next.phraseOwner(for:player),members=try next.phraseUsers(for:player)
        let content=next.players[owner].phrase
        if owner==player,let replacement=members.first(where:{$0 != player}) {
            next.players[replacement].phraseSourcePlayer=nil;next.players[replacement].phrase=content
            for member in members where member != player && member != replacement {next.players[member].phraseSourcePlayer=replacement}
        }
        next.players[player].phraseSourcePlayer=nil;next.players[player].phrase=content
        try next.materializePhraseLinks();self=next
    }
}
