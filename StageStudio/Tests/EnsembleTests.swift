import AppKit

func runEnsembleTests() throws {
    let module = ClapGameModule()
    let context = GameContext(musicDuration:101, image:{ _ in nil })
    let game = try module.makeDocument(template:"hotpot")
    let config = try game.settings.read(RhythmConfig.self)
    let engine = try RhythmEngine(config:config,duration:101)
    engine.press(player:2,at:config.firstBeat)
    try expect(engine.snapshot.events.map(\.kind) == [.press,.start] && engine.snapshot.events.first?.player == 2,
               "实际开局保留启动者的一次短亮，启动不切菜")
    try expect(engine.snapshot.teamAccuracy == nil, "开局未产生正式成绩")
    let map = engine.tempoMap
    let formal = map.beat(atTime:engine.snapshot.formalStart!)
    let bar22 = formal + 84
    let bar23 = formal + 88
    // 使用可插入的模板原谱，按演奏顺序输入整轮，故意漏掉第 23 小节 B 的第二拍。
    var schedule: [(time: Double, player: Int)] = []
    for (i,player) in engine.snapshot.players.enumerated() {
        for note in player.targets where note.requiresAttack {
            if i == 1 && note.beat == bar23+1 { continue }
            let offset = note.beat == bar22+3 ? [-0.04,0.0,0.05][i] : 0.0
            schedule.append((note.time+offset,i))
        }
    }
    schedule.sort { $0.time < $1.time }
    let runtime = try module.run(game,context:context,local:false).runtime
    runtime.press(player:2,at:config.firstBeat)
    try expect(runtime.drainSignals().map(\.name) == ["press","start"], "宿主只收到一次开局拍掌和一次开局信号")
    for input in schedule {
        engine.advance(to:input.time); engine.press(player:input.player,at:input.time)
        runtime.advance(to:input.time); runtime.press(player:input.player,at:input.time)
    }
    let end = engine.snapshot.endTime!+0.2
    engine.advance(to:end); runtime.advance(to:end)
    let events = engine.snapshot.events
    func hits(_ beat: Double) -> [Int] {
        events.compactMap { e -> Int? in
            guard e.kind == .hit, let player = e.player, let index = e.targetID,
                  engine.snapshot.players[player].targets[index].beat == beat else { return nil }
            return player
        }.sorted()
    }
    try expect(hits(bar22) == [0] && hits(bar22+1) == [1] && hits(bar22+2) == [2] && hits(bar22+3) == [0,1,2],
               "第 22 小节从 A、B、C 接奏到三人合拍")
    try expect(hits(bar23+1) == [0] && hits(bar23+2).contains(1) && engine.snapshot.players.map(\.misses) == [0,1,0],
               "第 23 小节 B 漏拍停刀，下一次命中恢复，C 的持续音不重复切")
    let unison = events.filter { $0.kind == .unison }
    let inBar = unison.filter { $0.time >= map.time(atBeat:bar22) && $0.time < map.time(atBeat:bar23) }
    try expect(inBar.count == 1 && inBar[0].player == nil && abs(inBar[0].time-map.time(atBeat:bar22+3)-0.05)<1e-7,
               "合拍按同一目标而非输入时间相等判断，发在最后一人命中时")
    let sounds = runtime.drainSignals().filter { $0.name == "unison" }
    try expect(sounds.map(\.time) == unison.map(\.time) && runtime.drainSignals().isEmpty,
               "每个合拍只交付宿主一次，重复读取不补响")
    try expect(engine.snapshot.players.reduce(0) { $0+$1.hits } == schedule.count && engine.snapshot.phase == .completed,
               "合拍不额外计分，漏拍不阻塞整轮结束")
    runtime.press(player:1,at:end+0.1)
    try expect(runtime.drainSignals().map(\.name) == ["press","start"],"重开无需再拍一次，不沿用旧轮事件游标")

    var dense = config
    dense.bars = 1
    dense.players = Array(repeating:RhythmPlayerConfig(phrase:[Array(repeating:RhythmNote(denominator:64),count:64)]),count:3)
    let rush = try RhythmEngine(config:dense,duration:60)
    rush.press(player:0,at:dense.firstBeat)
    let targets = rush.snapshot.players[0].targets
    for note in targets {
        rush.advance(to:note.time)
        for player in [2,0,1] { rush.press(player:player,at:note.time) }
    }
    try expect(rush.snapshot.players.allSatisfy { $0.hits == 64 && $0.combo == 64 && $0.mistakes == 0 },
               "模拟六十四分音符时每个起音独立命中")
    try expect(rush.snapshot.events.filter { $0.kind == .unison }.count == 64,"同一拍内的多次共同起音也各发一次合拍")
    rush.press(player:1,at:targets.last!.time+0.001)
    try expect(rush.snapshot.events.last?.kind == .extra && rush.snapshot.events.filter { $0.kind == .unison }.count == 64,
               "同一目标重复拍掌不再次触发合拍")
    try expect(StaffDensity.inspect(dense).map(\.bar) == [1,1,1],"密谱预检逐行定位小节")

    let base = module.preview(game,context:context,event:nil,time:0)!
    let demo = base.snapshot
    try expect(demo.events.filter { $0.kind == .unison }.count == 1 && demo.players.map(\.combo) == [8,12,6],
               "模板静帧为三人齐切")
    let a = module.preview(game,context:context,event:"hit",time:0.09)!
    let b = module.preview(game,context:context,event:"hit",time:0.29)!
    try expect(a.snapshot.events.map(\.player) == [0] && abs(b.snapshot.time-a.snapshot.time-0.2)<1e-7,
               "模拟单人命中只切本行，重复取样不累加时间")
    var modified = game
    modified.settings = try .storing(dense)
    try expect(module.preview(modified,context:context,event:"hit",time:0.09)?.dense == true,"改谱后缓存失效并扩谱")
    let restored = module.preview(game,context:context,event:nil,time:0)!
    try expect(restored.snapshot.time == demo.time && restored.snapshot.events.map(\.kind) == demo.events.map(\.kind) && !restored.dense,
               "停止模拟后恢复原谱静帧与动作")
    // 实际离屏渲染，验证换图层不复用上一次图片，旧文档缺少 visuals 也能恢复模板。
    func pixels(_ document: GameDocument, event: String? = nil) -> Data {
        let page = StagePage(layers:[StageLayer(kind:.game,name:"合奏",transform:.full)],game:document)
        var frame = RenderFrame(page:page)
        frame.drawGame = module.illustration(document, context:context, event:event, time:0.09)
        let bitmap = StageRenderer.makeBitmap(size:CGSize(width:1280,height:400))
        StageRenderer.render(frame,into:bitmap,stretch:true)
        return Data(bytes:bitmap.bitmapData!,count:bitmap.bytesPerRow*bitmap.pixelsHigh)
    }
    let original = pixels(game)
    var legacy = game
    legacy.visuals = nil
    try expect(pixels(legacy) == original && pixels(game,event:"hit") != original,
               "旧版无图层模板恢复三人示意，模拟单人后画面发生变化")
    var hidden = game
    hidden.hiddenSlots.insert("broth")
    try expect(pixels(hidden) != original && pixels(game) == original, "同一谱面隐藏与恢复图层，像素恢复且无模拟残留")
    var pair = EnsembleTemplate.make(count:2)
    pair.objects[pair.objects.firstIndex { $0.id == "board.1" }!].pose.y += 17
    let one = EnsembleTemplate.adapted(pair,from:2,to:1)
    let saved = try JSONEncoder().encode(one)
    let reopened = try JSONDecoder().decode(GameVisuals.self,from:saved)
    let trio = EnsembleTemplate.adapted(reopened,from:1,to:3)
    let standard = EnsembleTemplate.make(count:3)
    try expect(trio.object("marker.1")?.pose == standard.object("marker.1")?.pose &&
               trio.object("board.1")!.pose.y == standard.object("board.1")!.pose.y+17,
               "二人切单人、保存重开再切三人，B 标记对齐且保留砧板偏移")
    let pairAgain = EnsembleTemplate.adapted(EnsembleTemplate.adapted(trio,from:3,to:1),from:1,to:2)
    try expect(pairAgain.object("marker.1")?.pose == pair.object("marker.1")?.pose &&
               pairAgain.object("board.1")?.pose == pair.object("board.1")?.pose && pairAgain.valid,
               "三人切单人再切双人没有图层漂移或动作重复")
    let points = (0..<4096).map { i in RhythmTempoPoint(beat:Double(i),bpm:i.isMultiple(of:2) ? 120 : 150,rampToNext:true) }
    let tempo = try RhythmTempoMap(bpm:120,firstBeat:0.4,points:points)
    for beat in [-0.5,0,0.125,1,1.5,2,512.3,4094.5,4095,4100] {
        try expect(abs(tempo.beat(atTime:tempo.time(atBeat:beat))-beat) < 1e-8,"变速段双向定位 \(beat)")
    }
}
