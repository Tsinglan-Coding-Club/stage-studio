import Foundation

func runClapExcerptTests() throws {
    func config(_ a: Int, _ b: Int, count: Int = 1) -> RhythmConfig {
        var c = RhythmConfig()
        c.playerCount = 1; c.firstBeat = 0.4; c.bpm = 120
        c.maxMistakes = 0; c.bars = 1
        c.rehearsal = RhythmRehearsalConfig(startBeat:.init(numerator:a),endBeat:.init(numerator:b),
                                           preparationBeats:0,repeatCount:count)
        return c
    }
    func run(_ c: RhythmConfig) throws -> ClapExcerptRuntime {
        try ClapExcerptRuntime(config:c,duration:120,style:HotpotStyle())
    }
    var stepped = config(28,36,count:100)
    stepped.tempoPoints = [.init(beat:32,bpm:150)]
    stepped.rehearsal?.preparationBeats = 2
    stepped.rehearsal?.playbackRate = 0.75
    stepped.rehearsal?.gapSeconds = 0.25
    let trial = try run(stepped), clip = trial.excerpt
    try expect(abs(clip.startTime-14.4)<1e-8 && abs(clip.endTime-18)<1e-8 &&
               abs(clip.playingSeconds-4.8)<1e-8 && abs(clip.preparationSeconds-4/3)<1e-8,
               "第 8 至 10 小节跨变速，保调慢放时间与编辑器一致")
    try expect(trial.snapshot.countdown == 2 && trial.presentation.result == nil,"选段无需启动拍掌，立即预备")
    trial.press(player:0,at:0.1)
    try expect(trial.drainSignals().isEmpty && trial.snapshot.players[0].hits == 0,"预备拍不计入正式成绩")
    for pass in 1...100 {
        let start = Double(pass-1)*clip.cycleSeconds + clip.preparationSeconds
        trial.advance(to:start)
        try expect(trial.pass == pass && trial.stage == .playing && trial.snapshot.players[0].hits == 0 &&
                   trial.snapshot.players[0].mistakes == 0 && trial.snapshot.events.isEmpty,
                   "第 \(pass) 遍回绕清空成绩和旧事件")
        for beat in 0..<8 {
            let at = start + (Double(min(4,beat))*0.5 + Double(max(0,beat-4))*0.4)/clip.rate
            trial.press(player:0,at:at)
        }
        let hitTimes = trial.drainSignals().filter { $0.name == "hit" }.map(\.time)
        try expect(hitTimes.count == 8 && abs(hitTimes[0]-start)<1e-8 &&
                   abs(hitTimes[4]-start-2/clip.rate)<1e-8 && trial.snapshot.players[0].combo == 8,
                   "第 \(pass) 遍命中时钟无累积漂移")
        if pass < 100 {
            trial.press(player:0,at:start+clip.playingSeconds+0.01)
            try expect(trial.stage == .gap && trial.drainSignals().isEmpty && trial.snapshot.players[0].hits == 8,
                       "间隔保持上一遍成绩，不消费拍掌或补响")
        }
    }
    trial.advance(to:clip.elapsedAtEnd!)
    try expect(trial.stage == .finished && trial.presentation.result == nil && trial.presentation.score.contains("800"),
               "末遍结束不再等间隔，不触发整剧结算")
    trial.press(player:0,at:clip.elapsedAtEnd!+1)
    try expect(trial.snapshot.players[0].hits == 8 && trial.drainSignals().isEmpty,"结束后停留，不重开")

    var cropped = config(4,9,count:2)
    cropped.rehearsal?.formalStartBar = 1
    cropped.rehearsal?.gapSeconds = 0.25
    cropped.playerCount = 3
    let q = RhythmNote(), r = RhythmNote(isRest:true), tied = RhythmNote(tieToNext:true)
    cropped.players = [.init(phrase:[[q,q,q,tied],[q,r,q,q]]),.init(joinBar:3),.init(joinBar:4)]
    let partial = try run(cropped)
    try expect(partial.snapshot.players[0].targets.first?.requiresAttack == false &&
               partial.snapshot.players[0].targets.map(\.beat) == [4,5,6,7,8],
               "A 点落在跨小节延音后半，无重复起音，B 点目标排除")
    try expect(partial.snapshot.players[1].targets.map(\.beat) == [8] && partial.snapshot.players[2].targets.isEmpty,
               "独立加入按原曲位置，选段外玩家无目标")
    partial.press(player:1,at:0.1)
    partial.press(player:0,at:0.55)
    partial.press(player:0,at:1)
    partial.press(player:0,at:1.5)
    partial.press(player:0,at:2)
    partial.press(player:1,at:2)
    try expect(partial.snapshot.players.map(\.mistakes) == [1,0,0] &&
               partial.snapshot.players.map(\.hits) == [3,1,0],"休止拍记错，未入场免罚，后加入者从本地首拍开始")
    partial.advance(to:partial.excerpt.cycleSeconds)
    partial.press(player:0,at:partial.excerpt.cycleSeconds-0.6)
    try expect(partial.snapshot.events.isEmpty && partial.snapshot.players[0].combo == 0,"回绕后丢弃迟到的上一轮拍掌和待消费事件")
    var prelude = config(-8,-2)
    prelude.firstBeat = 4
    let intro = try run(prelude)
    intro.press(player:0,at:1)
    intro.advance(to:intro.excerpt.elapsedAtEnd!)
    try expect(intro.stage == .finished && intro.snapshot.players[0].targets.isEmpty &&
               intro.snapshot.teamAccuracy == nil && intro.drainSignals().isEmpty,"纯前奏选段不伪造谱面、得分或事件")
    var calibrated = config(8,10)
    calibrated.inputOffsetMS = 60
    calibrated.rehearsal?.playbackRate = 0.5
    let slow = try run(calibrated)
    slow.press(player:0,at:0.15)
    slow.press(player:0,at:1.17)
    try expect(slow.snapshot.players[0].hits == 1 &&
               slow.drainSignals().first(where:{$0.name == "hit"})?.detail == "+90.0 ms",
               "慢放的判定窗口、输入补偿和偏差按真实毫秒")
    var tail = config(8,9)
    tail.rehearsal?.endBeat = RhythmFraction(numerator:289,denominator:32)
    let end = try run(tail)
    end.advance(to:end.excerpt.elapsedAtEnd!)
    try expect(end.snapshot.players[0].misses == 2 && end.snapshot.players[0].mistakes == 2,
               "B 截短末拍窗口时结清末音，部分四分拍独立去重")
    let endless = try run(config(8,9,count:0))
    endless.advance(to:500.25)
    try expect(endless.pass == 1001 && endless.stage == .playing && endless.presentation.result == nil &&
               endless.snapshot.players[0].misses == 1,"无限回绕跳到目标遍，不积累之前的漏拍")

    var shared = config(8,16)
    shared.playerCount = 2; shared.bars = 2
    shared.players = [.init(phrase:[[q,r,q,r]]), .init(joinBar:2,phrase:[[q,q,q,q]],phraseSourcePlayer:0)]
    let linked = try run(shared)
    let full = try RhythmEngine(config:shared,duration:120)
    full.press(player:1,at:0.4)
    let b = linked.snapshot.players[1].targets
    try expect(b == full.snapshot.players[1].targets && b.filter(\.requiresAttack).map(\.beat) == [12,14],
               "共享乐句沿用来源谱、引用方加入时刻，整局和选段一致")
    shared.players[0].phraseSourcePlayer = 1
    do { _ = try run(shared); try expect(false,"拒绝共享乐句循环引用") }
    catch RhythmError.invalid { }
}
