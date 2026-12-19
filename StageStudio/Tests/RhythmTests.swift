import Foundation

func runRhythmTests() throws {
    func base() -> RhythmConfig { var c = RhythmConfig(); c.playerCount = 1; c.bpm = 60; c.firstBeat = 0; c.bars = 2; c.maxMistakes = 0; return c }
    var c = base()
    let map = try RhythmTempoMap(bpm:60,firstBeat:2,points:[.init(beat:0,bpm:60,rampToNext:true),.init(beat:8,bpm:120),.init(beat:16,bpm:90)])
    for beat in stride(from:-2.0,through:40,by:0.125) { try expect(abs(map.beat(atTime:map.time(atBeat:beat))-beat)<1e-8,"tempo inverse \(beat)") }
    try expect(abs(map.time(atBeat:8)-(2+8*log(2)))<1e-8,"ramp integral")
    let e = try RhythmEngine(config:c,duration:60)
    e.press(player:0,at:0)
    try expect(e.snapshot.preparationStart == 4 && e.snapshot.formalStart == 8,"full preparation")
    e.advance(to:4); try expect(e.snapshot.countdown == 4,"countdown")
    e.press(player:0,at:4); try expect(e.snapshot.players[0].hits == 0,"preparation unscored")
    e.advance(to:8); e.press(player:0,at:8)
    try expect(e.snapshot.players[0].hits == 1,"formal hit")
    e.press(player:0,at:8.01); e.press(player:0,at:8.02)
    try expect(e.snapshot.players[0].mistakes == 1,"one error per quarter beat")
    try expect(e.snapshot.players[0].accuracy == 0.5,"accuracy uses error beats")
    e.advance(to:9.2); let mistakes = e.snapshot.players[0].mistakes
    e.press(player:0,at:9.21)
    try expect(e.snapshot.players[0].mistakes == mistakes,"late missed target no double penalty")
    e.advance(to:16.2); try expect(e.snapshot.phase == .completed,"completion music independent")
    e.press(player:0,at:17); try expect(e.snapshot.formalStart == 24,"retry restarts full flow")
    let lastBeat = try RhythmEngine(config:c,duration:60); lastBeat.press(player:0,at:3)
    try expect(lastBeat.snapshot.formalStart == 12,"last beat joins next bar")
    let short = try RhythmEngine(config:c,duration:12); short.press(player:0,at:0)
    try expect(short.snapshot.rejection == "insufficient_music","reject truncated round")
    c.bars = 0
    let automatic = try RhythmEngine(config:c,duration:19.9); automatic.press(player:0,at:0)
    try expect(automatic.snapshot.endTime == 16,"auto complete bars only")
    c = base(); c.playerCount = 2; c.players = [.init(),.init(joinBar:2)]
    let multi = try RhythmEngine(config:c,duration:60); multi.press(player:0,at:0); multi.advance(to:9.2)
    try expect(multi.snapshot.players[1].mistakes == 0,"staged player exempt before join")
    try expect(multi.snapshot.players[1].targets.first?.time == 12,"staged phrase begins at first local bar")
    c.maxMistakes = 1
    let out = try RhythmEngine(config:c,duration:60); out.press(player:0,at:0); out.advance(to:8.2)
    try expect(out.snapshot.players[0].outcome == .failure && out.snapshot.players[1].outcome != .failure,"individual out")
    let frozen = out.snapshot.players[0].misses; out.advance(to:10)
    try expect(out.snapshot.players[0].misses == frozen,"freeze out player")
    c = base(); c.players = [.init(phrase:[[.init(denominator:8),.init(denominator:8),.init(denominator:2,dots:1)]])]; c.windowMS = 300
    let nearest = try RhythmEngine(config:c,duration:60); nearest.press(player:0,at:0); nearest.press(player:0,at:8.25)
    try expect(nearest.snapshot.players[0].targets[0].state == .hit,"equidistant picks earlier")
    nearest.press(player:0,at:8.26)
    try expect(nearest.snapshot.players[0].targets[1].state == .hit,"nearest can choose later")
    c.players = [.init(phrase:[[.init(denominator:2,isRest:true),.init(denominator:2)]])]
    let rest = try RhythmEngine(config:c,duration:60); rest.press(player:0,at:0); rest.press(player:0,at:8.5)
    try expect(rest.snapshot.players[0].targets[0].state == .miss,"rest input marks rest red")
    let silent = try RhythmEngine(config:c,duration:60); silent.press(player:0,at:0); silent.advance(to:10.4)
    try expect(silent.snapshot.players[0].targets[0].state == .hit && silent.snapshot.players[0].hits == 0,"rest success excluded from hit count")
    c.players = [.init(phrase:[[.init(denominator:2,midiPitch:64,tieToNext:true),.init(denominator:2,midiPitch:64)]])]
    let tied = try RhythmEngine(config:c,duration:60); tied.press(player:0,at:0)
    try expect(!tied.snapshot.players[0].targets[1].requiresAttack,"tie continuation no attack")
    tied.press(player:0,at:8); try expect(tied.snapshot.players[0].hits == 1,"pitch not judged")
    c = base(); c.inputOffsetMS = 100
    let offset = try RhythmEngine(config:c,duration:60); offset.press(player:0,at:0.1); offset.advance(to:8.19); offset.press(player:0,at:8.2)
    try expect(offset.snapshot.players[0].hits == 1,"positive input delay inclusive boundary")
    offset.advance(to:10); offset.press(player:0,at:8.5)
    try expect(offset.snapshot.rejection == "stale_input","stale rejection")
    c = base(); c.pointsPerHit = 20; c.pointsPerMistake = 5; c.minimumAccuracy = 1
    let scoring = try RhythmEngine(config:c,duration:60); scoring.press(player:0,at:0); scoring.press(player:0,at:8); scoring.press(player:0,at:8.01)
    try expect(scoring.snapshot.players[0].score == 15,"configurable scoring")
    scoring.advance(to:17); try expect(scoring.snapshot.phase == .failed,"minimum accuracy victory")
    let encoded = try JSONEncoder().encode(c); let decoded = try JSONDecoder().decode(RhythmConfig.self,from:encoded); try expect(decoded == c,"config codable")
    let tempo = RhythmTempoCalibrator()
    let irregular = RhythmTempoCalibrator()
    for t in [0.0,0.15,2.15] { try irregular.add(t) }
    let estimate = irregular.estimate()
    try expect(!estimate.ready && estimate.averageBPM == nil && estimate.used == 0 && estimate.rejected == 2,
               "采样只有两个不相容间隔时安全拒绝，不读取空分位数")
    for i in 0..<16 { try tempo.add(0.215+Double(i)*60/105) }
    try expect(tempo.estimate().ready && abs(tempo.estimate().averageBPM!-105)<1e-8,"independent tempo")
    let accepted = try tempo.add(0); try expect(!accepted,"backward calibration rejects")
    let phase = try RhythmBeatCalibrator(bpm:90,baseStartSeconds:4,inputOffsetMS:50)
    for i in 0..<16 { try phase.add(4+Double(i)*2/3+0.160+Double(i%3-1)*0.005) }
    try expect(phase.estimate().ready && abs(phase.estimate().offsetMS-110)<3,"separate phase input offset")
    let boundary = try RhythmBeatCalibrator(bpm:90,baseStartSeconds:4)
    for i in 0..<20 { try boundary.add(4+Double(i)*2/3+0.332+(i%2 == 0 ? -0.004 : 0.004)) }
    try expect(!boundary.estimate().ready && abs(boundary.estimate().offsetMS)>310,"circular boundary")
    let robust = RhythmTempoCalibrator()
    var times = (0..<20).filter {$0 != 4}.map {Double($0)*0.5}; times.append(6.7)
    for t in times.sorted() { try robust.add(t) }
    try expect(robust.estimate().ready && robust.estimate().used == 17,"tempo outliers")
    for i in 20..<120 { try robust.add(Double(i)*0.5) }
    try expect(robust.estimate().count == 64,"bounded calibration")
    c = base(); c.bpm = 600; c.windowMS = 150
    let wide = try RhythmEngine(config:c,duration:60); wide.press(player:0,at:0); wide.press(player:0,at:0.7)
    try expect(wide.snapshot.players[0].hits == 0 && wide.snapshot.events.last?.kind == .preparationHit,"wide window keeps final prep")
    wide.press(player:0,at:0.8); try expect(wide.snapshot.players[0].hits == 1,"formal boundary priority")
    c = base(); c.beatsPerBar = 3
    let triple = try RhythmEngine(config:c,duration:60); triple.press(player:0,at:2)
    try expect(triple.snapshot.formalStart == 9,"three beat last beat attribution")
    c = base(); c.playerCount = 2; c.victoryRule = .anyPlayer; c.maxMistakes = 1
    let any = try RhythmEngine(config:c,duration:60); any.press(player:0,at:0)
    for t in 8...15 { any.press(player:1,at:Double(t)); any.advance(to:Double(t)+0.2) }
    any.advance(to:16.2)
    try expect(any.snapshot.phase == .completed && any.snapshot.players[0].outcome == .failure,"any-player victory waits for everyone")
    c = base(); c.players = [.init(phrase:[[.init(denominator:1)],[.init(denominator:2),.init(denominator:2)]],repeatPhrase:false)]; c.bars = 4
    let phrase = try RhythmEngine(config:c,duration:60); phrase.press(player:0,at:0)
    try expect(phrase.snapshot.players[0].targets.count == 3,"non-repeating phrase stops creating targets")
    c.players = [.init(phrase:[[.init(denominator:4)]])]
    do { _ = try RhythmEngine(config:c,duration:60); try expect(false,"reject incomplete bar") } catch RhythmError.invalid { }

    // Malformed authoring data must fail before allocation or integer conversion.
    func rejects(_ config: RhythmConfig, duration: Double = 60) throws {
        do { _ = try RhythmEngine(config:config,duration:duration); try expect(false,"malicious config accepted") } catch RhythmError.invalid { }
    }
    for extreme in [Double.nan, Double.infinity, Double.greatestFiniteMagnitude] {
        var bad = base(); bad.bpm = extreme; try rejects(bad)
        bad = base(); bad.inputOffsetMS = extreme; try rejects(bad)
        try rejects(base(),duration:extreme)
        do { _ = try phase.add(extreme); try expect(false,"extreme calibration time") } catch RhythmError.invalid { }
    }
    var bad = base(); bad.bars = Int.max; try rejects(bad)
    bad = base(); bad.pointsPerHit = Int.max; try rejects(bad)
    bad = base(); bad.players = Array(repeating:RhythmPlayerConfig(),count:4); try rejects(bad)
    bad = base(); bad.tempoPoints = [.init(beat:0,bpm:60,rampToNext:true),.init(beat:Double.leastNonzeroMagnitude,bpm:120)]; try rejects(bad)
    for json in ["{\"players\":[{},{},{},{}]}", "{\"bars\":9223372036854775807}", "{\"players\":[{\"phrase\":[[{\"denominator\":0,\"dots\":0,\"isRest\":false,\"midiPitch\":60,\"tieToNext\":false}]]}]}"] {
        do { _ = try JSONDecoder().decode(RhythmConfig.self,from:Data(json.utf8)); try expect(false,"corrupt JSON config accepted") } catch is DecodingError { } catch RhythmError.invalid { }
    }
    c = base(); c.players = [.init(phrase:[[.init(denominator:1)]])]
    let lateWhole = try RhythmEngine(config:c,duration:60); lateWhole.press(player:0,at:0); lateWhole.advance(to:8.2)
    lateWhole.press(player:0,at:8.3); try expect(lateWhole.snapshot.players[0].mistakes == 1,"miss late same bucket immune")
    lateWhole.press(player:0,at:9.3); try expect(lateWhole.snapshot.players[0].mistakes == 2,"late whole note next bucket extra")
    lateWhole.press(player:0,at:9.4); try expect(lateWhole.snapshot.players[0].mistakes == 2,"late extras same bucket dedup")
    c = base(); c.windowMS = 600; c.players = [.init(phrase:[[.init(denominator:8),.init(denominator:8),.init(denominator:2,dots:1)]])]
    let noRetarget = try RhythmEngine(config:c,duration:60); noRetarget.press(player:0,at:0); noRetarget.press(player:0,at:8); noRetarget.press(player:0,at:8.1)
    try expect(noRetarget.snapshot.players[0].hits == 1 && noRetarget.snapshot.players[0].targets[1].state == .pending,"nearest hit never retargets")
    let transient = try RhythmEngine(config:base(),duration:60); transient.advance(to:2); transient.press(player:0,at:0)
    try expect(transient.snapshot.rejection == "stale_input","set stale rejection")
    transient.press(player:0,at:2); try expect(transient.snapshot.rejection == nil,"valid action clears stale rejection")
    let complete = try RhythmEngine(config:base(),duration:60); complete.press(player:0,at:0)
    for t in 8...15 { complete.press(player:0,at:Double(t)) }
    complete.advance(to:16.2); let savedScore = complete.snapshot.players[0].score, savedEvents = complete.snapshot.events.count
    complete.advance(to:30)
    try expect(complete.snapshot.players[0].score == savedScore && complete.snapshot.events.count == savedEvents && complete.snapshot.events.contains(where:{$0.kind == .hit}),"completed effects and score preserved")

    // v1.1 acceptance examples, independent expected values.
    let stepped = try RhythmTempoMap(bpm:120,firstBeat:0.4,points:[.init(beat:0,bpm:120),.init(beat:32,bpm:150)])
    for (bar, expected) in [(8,14.4),(9,16.4),(10,18.0)] {
        try expect(abs(stepped.time(atBeat:Double(bar-1)*4)-expected)<1e-9,"v1.1 step tempo bar \(bar)")
    }
    let rehearsal = RhythmRehearsalConfig(startBeat:.init(numerator:28),endBeat:.init(numerator:36),preparationBeats:0,repeatCount:100,playbackRate:0.75)
    let plan = try RhythmRehearsalPlan(config:rehearsal,tempoMap:stepped)
    try expect(abs(plan.playingSeconds-4.8)<1e-9,"v1.1 3.6 seconds becomes 4.8")
    for pass in 0..<100 {
        let position = plan.position(at:Double(pass)*4.8)
        try expect(position.pass == pass+1 && abs((position.songTime ?? -1)-14.4)<1e-8,"100 loops no timing drift")
    }
    try expect(plan.position(at:480).stage == .finished,"finite rehearsal completes")
    var guidance = base(); guidance.bars = 24; guidance.maxMistakes = 0
    guidance.players = [.init(phrase:[[.init(),.init(denominator:8),.init(denominator:8),.init(isRest:true),.init()]])]
    let education = try RhythmEngine(config:guidance,duration:200); education.press(player:0,at:0)
    try expect(education.snapshot.players[0].targets.prefix(5).filter(\.requiresAttack).map(\.time) == [8,9,9.5,11],"v1.1 education four attacks and third beat rest")
    for joins in [[1,1,1],[1,9,17],[5,1,5]] {
        var staged = base(); staged.playerCount = 3; staged.bars = 17; staged.players = joins.map {RhythmPlayerConfig(joinBar:$0)}
        let trial = try RhythmEngine(config:staged,duration:200); trial.press(player:2,at:0)
        for p in 0..<3 { try expect(trial.snapshot.players[p].targets.first?.beat == Double(8+(joins[p]-1)*4),"formal3 + join offsets original3/11/19") }
    }
    var future = base(); future.playerCount = 2; future.bars = 4; future.maxMistakes = 1; future.players = [.init(),.init(joinBar:4)]
    let waiting = try RhythmEngine(config:future,duration:60); waiting.press(player:0,at:0); waiting.advance(to:8.2)
    try expect(waiting.snapshot.players[0].outcome == .failure && ![RhythmPhase.completed,.failed].contains(waiting.snapshot.phase),"party waits for future player after early knockout")
    waiting.press(player:1,at:19.99); try expect(waiting.snapshot.players[1].hits == 0 && waiting.snapshot.players[1].mistakes == 0,"prejoin input fully exempt")
    waiting.press(player:1,at:20); try expect(waiting.snapshot.players[1].hits == 1,"join first target")
    let late = try RhythmEngine(config:future,duration:25); late.press(player:0,at:5)
    try expect(late.snapshot.phase == .unstarted && late.snapshot.events.filter({$0.kind == .unstarted}).count == 1,"late arrival has unstarted result")
    let never = try RhythmEngine(config:base(),duration:60); never.advance(to:60); never.advance(to:61)
    try expect(never.snapshot.phase == .unstarted && never.snapshot.events.filter({$0.kind == .unstarted}).count == 1,"EOF unstarted exactly once")
    var savedEntries = future; savedEntries.simultaneousStart = true
    let simultaneous = try RhythmEngine(config:savedEntries,duration:60); simultaneous.press(player:0,at:0)
    try expect(simultaneous.snapshot.players[1].joinTime == 8 && savedEntries.players[1].joinBar == 4,"simultaneous preserves custom joins")
    let loop = RhythmPlayerConfig(phrase:[[.init(denominator:1,midiPitch:60)],[.init(denominator:1,midiPitch:61)],[.init(denominator:1,midiPitch:62)],[.init(denominator:1,midiPitch:63)]],repeatStartBar:2,repeatEndBar:3,repeatCount:2,nextPhrase:[[.init(denominator:1,midiPitch:64)]])
    let expanded = try loop.expandedPhrase(bars:8,beatsPerBar:4)
    try expect(expanded.compactMap(\.first).map(\.midiPitch) == [60,61,62,61,62,63,64],"intro finite range suffix next phrase")
    var melody = base()
    melody.melody = [.init(beat:.init(numerator:0),duration:.init(numerator:1),midiPitch:60,tieToNext:true),.init(beat:.init(numerator:0),duration:.init(numerator:1),midiPitch:64),.init(beat:.init(numerator:1),duration:.init(numerator:1),midiPitch:60),.init(beat:.init(numerator:2),duration:.init(numerator:1),midiPitch:67)]
    try expect(melody.melodyAttackOnsets.map(\.value) == [0,2],"melody chords once and tied continuation silent")
    let melodicTrial = try RhythmEngine(config:melody,duration:60); melodicTrial.press(player:0,at:0)
    try expect(melodicTrial.snapshot.players[0].targets.count == 8,"melody edits never implicitly alter clap score")
    try melody.copyMelodyOnsets(to:0,from:.init(numerator:0),through:.init(numerator:4))
    let copied = try RhythmEngine(config:melody,duration:60); copied.press(player:0,at:0)
    try expect(copied.snapshot.players[0].targets.filter(\.requiresAttack).map(\.time) == [8,10,12,14],"explicit melody copy only changes clap onsets")
    let legacy = try JSONDecoder().decode(RhythmConfig.self,from:Data("{\"playerCount\":1,\"players\":[{\"phrase\":[[{\"denominator\":1}]]}]}".utf8))
    try expect(legacy.players[0].phrase[0][0].velocity == 88 && !legacy.players[0].phrase[0][0].pitched && legacy.victoryRule == .allPlayers,"legacy missing note metadata and victory migration")
    let v11 = try JSONDecoder().decode(RhythmConfig.self,from:JSONEncoder().encode(melody))
    try expect(v11 == melody,"v1.1 melody and repetition roundtrip")

    var allRest = base(); allRest.players = [.init(phrase:[[.init(denominator:1,isRest:true)]])]
    let pureRest = try RhythmEngine(config:allRest,duration:60); pureRest.press(player:0,at:0); pureRest.press(player:0,at:9)
    try expect(pureRest.snapshot.players[0].mistakes == 1 && pureRest.snapshot.players[0].targets[0].state == .miss,"pure-rest strike counts error")
    let quietRest = try RhythmEngine(config:allRest,duration:60); quietRest.press(player:0,at:0); quietRest.advance(to:16.2)
    try expect(quietRest.snapshot.phase == .completed && quietRest.snapshot.players[0].hits == 0,"pure-rest silence succeeds without inflating hits")
    var pythonMatch = base(); pythonMatch.players = [.init(phrase:[[.init(),.init(denominator:8),.init(denominator:8),.init(isRest:true),.init()]])]
    let deterministic = try RhythmEngine(config:pythonMatch,duration:200); deterministic.press(player:0,at:0)
    for t in [8.0,9,9.5,11,12,13,13.5,15] { deterministic.press(player:0,at:t) }; deterministic.advance(to:16.2)
    try expect(deterministic.snapshot.players[0].hits == 8 && deterministic.snapshot.players[0].misses == 0 && deterministic.snapshot.players[0].mistakes == 0 && deterministic.snapshot.players[0].accuracy == 1,"read-only Python deterministic baseline matches Swift")
    try expect(future.replacementConcerns(duration:12).contains(where:{$0.contains("玩家 2")}),"replacement identifies late player")

    let rationalPoint = RhythmTempoPoint(position:.init(numerator:1,denominator:3),bpm:135)
    let pointCopy = try JSONDecoder().decode(RhythmTempoPoint.self,from:JSONEncoder().encode(rationalPoint))
    try expect(pointCopy.position == RhythmFraction(numerator:1,denominator:3),"tempo rational beat roundtrip")
    var differentPitch = melody
    differentPitch.melody[0].midiPitch = 72; differentPitch.players[0].phrase[0][0].midiPitch = 40; differentPitch.players[0].phrase[0][0].velocity = 12
    let pitchOnly = try RhythmEngine(config:differentPitch,duration:60); pitchOnly.press(player:0,at:0)
    try expect(pitchOnly.snapshot.players[0].targets.map(\.time) == copied.snapshot.players[0].targets.map(\.time),"pitch and velocity never change clap timing")

    var relayConfig = base(); relayConfig.playerCount = 3; relayConfig.bars = 23
    let fullRest = [RhythmNote(denominator:1,isRest:true)]
    var relayPhrases = Array(repeating:Array(repeating:fullRest,count:23),count:3)
    relayPhrases[0][20] = [.init(),.init(denominator:8),.init(denominator:8),.init(isRest:true),.init()]
    relayPhrases[0][21] = [.init(),.init(isRest:true),.init(isRest:true),.init()]
    relayPhrases[1][21] = [.init(isRest:true),.init(),.init(isRest:true),.init()]
    relayPhrases[2][21] = [.init(isRest:true),.init(isRest:true),.init(),.init()]
    relayPhrases[1][22] = [.init(isRest:true),.init(),.init(),.init(isRest:true)]
    relayConfig.players = relayPhrases.map {RhythmPlayerConfig(phrase:$0,repeatPhrase:false)}
    let relay = try RhythmEngine(config:relayConfig,duration:200); relay.press(player:0,at:0)
    for time in [88.0,89,89.5,91,92] { relay.press(player:0,at:time) }
    relay.press(player:1,at:93); relay.press(player:2,at:94)
    for p in 0..<3 { relay.press(player:p,at:95) }
    relay.advance(to:97.2); relay.press(player:1,at:98); relay.advance(to:100.2)
    let relayHits = relay.snapshot.events.filter {$0.kind == .hit}
    try expect(relayHits.filter {$0.time == 92}.map(\.player) == [0] && relayHits.filter {$0.time == 93}.map(\.player) == [1] && relayHits.filter {$0.time == 94}.map(\.player) == [2] && relayHits.filter {$0.time == 95}.count == 3,"v1.1 bar22 A B C then all")
    try expect(relay.snapshot.players[1].misses == 1 && relayHits.contains(where:{$0.player == 1 && $0.time == 98}) && !relayHits.contains(where:{$0.player == 1 && $0.time == 97}),"bar23 B miss has no hit; next attack recovers")

    let selectedTempo = RhythmTempoCalibrator(); try selectedTempo.selectInterval(start:10,end:20)
    let outside = try selectedTempo.add(9); try expect(!outside,"tempo estimation ignores outside chosen interval")
    for i in 0..<16 { try selectedTempo.add(10+Double(i)*0.5) }
    try expect(selectedTempo.estimate().ready && selectedTempo.estimate().averageBPM == 120,"selected interval tempo")

    // A/B ranges are audio selections, so an introduction before musical beat
    // zero is legal while negative audio playback remains forbidden.
    let introMap = try RhythmTempoMap(bpm:120,firstBeat:4)
    let introSelection = RhythmRehearsalConfig(startBeat:.init(numerator:-8),endBeat:.init(numerator:12),preparationBeats:4,repeatCount:2)
    let introPlan = try RhythmRehearsalPlan(config:introSelection,tempoMap:introMap)
    try expect(introPlan.startTime == 0 && introPlan.endTime == 10 && introPlan.playingSeconds == 10,"A/B can span introduction 0 through10 seconds")
    try expect(introPlan.position(at:0).stage == .preparation && introPlan.position(at:0).songTime == nil,"intro pre-roll is silent rather than negative media time")
    let introStart = introPlan.position(at:introPlan.preparationSeconds)
    try expect(introStart.stage == .playing && introStart.songTime == 0,"intro starts at audio zero after pre-roll")
    let onlyIntro = try RhythmRehearsalPlan(config:.init(startBeat:.init(numerator:-8),endBeat:.init(numerator:-4),preparationBeats:0),tempoMap:introMap)
    try expect(onlyIntro.startTime == 0 && onlyIntro.endTime == 2,"both A/B beats may be negative inside introduction")
    var introDocument = RhythmConfig(); introDocument.bpm = 120; introDocument.firstBeat = 4; introDocument.rehearsal = introSelection
    let introRoundtrip = try JSONDecoder().decode(RhythmConfig.self,from:JSONEncoder().encode(introDocument))
    try expect(introRoundtrip.rehearsal == introSelection,"negative rehearsal beats survive config save and reopen")
    do {
        _ = try RhythmRehearsalPlan(config:.init(startBeat:.init(numerator:-9),endBeat:.init(numerator:0)),tempoMap:introMap)
        try expect(false,"negative audio start must be rejected")
    } catch RhythmError.invalid { }
    let ninetyIntro = try RhythmTempoMap(bpm:90,firstBeat:4)
    let ninetySelection = try RhythmRehearsalPlan(config:.init(startBeat:.init(numerator:-6),endBeat:.init(numerator:9),preparationBeats:0),tempoMap:ninetyIntro)
    try expect(abs(ninetySelection.startTime)<1e-9 && abs(ninetySelection.endTime-10)<1e-9,"default90BPM introduction selection maps0to10")

}
