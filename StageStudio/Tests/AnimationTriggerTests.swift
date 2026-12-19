import Foundation

@MainActor func runAnimationTriggerTests() throws {
    try checkAnimationClock()
    try checkAnimationSignals()
    try checkAnimationMusic()
    try checkAnimationWorkflow()
}

private func checkAnimationClock() throws {
    var title = StageLayer(kind: .text, name: "Title", text: "Title", start: 8, duration: 2, entrance: .fade)
    let oldData = try JSONEncoder().encode(title)
    let old = try JSONDecoder().decode(StageLayer.self, from: oldData)
    try expect(old.animationTrigger == nil && old.beatMotion == nil, "没有新字段的图层保留时间轴行为")
    title.animationTrigger = AnimationTrigger(kind: .manual, step: 4, delay: 0.5)
    var another = StageLayer(kind: .image, name: "Logo")
    another.animationTrigger = AnimationTrigger(kind: .manual, step: 4)
    var final = StageLayer(kind: .game, name: "Game")
    final.animationTrigger = AnimationTrigger(kind: .manual, step: 12)
    let cue = StageCue(time: 3, text: "Go", leadTime: 2, kind: .cast)
    var timed = StageLayer(kind: .text, name: "Cue")
    timed.animationTrigger = AnimationTrigger(kind: .stageCue, cueID: cue.id, delay: 0.25)
    var hidden = StageLayer(kind: .text, name: "Hidden", hidden: true)
    hidden.animationTrigger = AnimationTrigger(kind: .manual, step: 1)
    let page = StagePage(layers: [title, another, final, timed, hidden, old], stageCues: [cue])
    let copy = page.copied()
    try expect(copy.stageCues?.first?.id != cue.id && copy.stageCues?.first?.id == copy.layers[3].animationTrigger?.cueID,
               "复制页面后触发器绑定副本的舞台提示")
    var state = AnimationTriggerState()
    state.reset(for: page)
    let waiting = state.rendered(page, at: 2)
    try expect(waiting.layers.prefix(4).allSatisfy(\.hidden) && waiting.layers[5] == old, "未触发的图层不提前出现，旧图层不变")
    try expect(state.nextStep(on: page) == 4 && state.advance(on: page, at: 2), "跳过隐藏层，动作编号无需连续")
    let first = state.rendered(page, at: 2.75)
    try expect(first.layers[0].start == 2.5 && first.layers[1].start == 2 && first.layers[2].hidden, "同一组共享触发秒数，独立延迟")
    let opacity = first.layers[0].playbackPose(at: 2.75).opacity
    try expect(opacity > 0 && opacity < 1 && title.start == 8, "入场按触发后的局部时间播放，不覆写原始起点")
    try expect(state.rendered(page, at: 2.75) == first && state.nextStep(on: page) == 12, "两个输出读取相同一帧不消耗动作")
    try expect(state.rendered(page, at: 3.5).layers[3].start == 3.25, "提示采用正式预定时刻，不使用提前提醒")
    try expect(state.advance(on: page, at: 4) && !state.advance(on: page, at: 5), "全部动作完成后不会循环或翻页")
    state.reset(for: copy)
    try expect(!state.advance(on: page, at: 6) && state.nextStep(on: copy) == 4, "旧页面指令不影响下一页")
    state.reset(for: page)
    try expect(state.rendered(page, at: 5).layers[0].hidden, "重播重新等待人工动作")
    var lost = page
    lost.stageCues = nil
    try expect(!timed.animationTrigger!.compatible(with: lost) && timed.animationTriggerWarning(on: lost) != nil,
               "移除提示后警告且不改绑其他提示")
    try expect(!AnimationTrigger(kind: .manual, step: 0).valid && !AnimationTrigger(kind: .stageCue).valid
               && !AnimationTrigger(kind: .music, musicTime: .nan).valid && !BeatMotion(strength: 1.1).valid,
               "阻止无效触发器、时间和力度")
}

private func checkAnimationSignals() throws {
    var clap = StageLayer(kind: .image, name: "Clap", duration: 1)
    clap.animationTrigger = AnimationTrigger(kind: .clap, player: 1, delay: 0.2, retrigger: .afterFinish)
    var hit = StageLayer(kind: .text, name: "Hit")
    hit.animationTrigger = AnimationTrigger(kind: .gameEvent, event: "hit", retrigger: .restart)
    var once = StageLayer(kind: .text, name: "Once")
    once.animationTrigger = AnimationTrigger(kind: .clap)
    var manual = StageLayer(kind: .text, name: "Manual")
    manual.animationTrigger = AnimationTrigger(kind: .manual)
    let page = StagePage(layers: [clap, hit, once, manual], game: try ClapGameModule().makeDocument(template: "plain"))
    try expect(clap.animationTrigger!.compatible(with: page) && hit.animationTrigger!.compatible(with: page), "拍掌输入和命中事件均可独立绑定")
    var state = AnimationTriggerState()
    state.reset(for: page)
    state.advance(on: page, at: 0)
    state.receive(GameSignal(name: "press", time: 1, player: 0), on: page, at: 1.02)
    var frame = state.rendered(page, at: 1.02)
    try expect(frame.layers[0].hidden && frame.layers[1].hidden && frame.layers[2].start == 1, "玩家过滤与拍掌事件不等于命中")
    state.receive(GameSignal(name: "press", time: 2, player: 1), on: page, at: 2.01)
    state.receive(GameSignal(name: "press", time: 2.5, player: 1), on: page, at: 2.51)
    frame = state.rendered(page, at: 2.6)
    try expect(frame.layers[0].start == 2.2 && frame.layers[2].start == 1, "播放未结束时不重播，仅一次的图层保留首次事件")
    state.receive(GameSignal(name: "press", time: 3.3, player: 1), on: page, at: 3.31)
    state.receive(GameSignal(name: "hit", time: 3.3, player: 1), on: page, at: 3.31)
    state.receive(GameSignal(name: "hit", time: 3.4, player: 0), on: page, at: 3.41)
    state.receive(GameSignal(name: "hit", time: 2.8, player: 2), on: page, at: 3.45)
    frame = state.rendered(page, at: 3.6)
    try expect(frame.layers[0].start == 3.5 && frame.layers[1].start == 3.4, "延迟和时长计入重播，乱序旧事件不会倒退动画")
    state.resetRound(on: page)
    frame = state.rendered(page, at: 4)
    try expect(frame.layers.prefix(3).allSatisfy(\.hidden) && !frame.layers[3].hidden, "重试只重装游戏事件，保留人工动作")
}

private func checkAnimationMusic() throws {
    let track = StageLayer(kind: .music, name: "Track", start: 2, trimStart: 1, loop: true,
                           loopStart: 2, loopEnd: 4, musicFirstBeat: 1.5, musicBPM: 120)
    var pulse = StageLayer(kind: .text, name: "Pulse")
    pulse.beatMotion = BeatMotion(effect: .scale, strength: 0.5)
    var timed = StageLayer(kind: .image, name: "Onset")
    timed.animationTrigger = AnimationTrigger(kind: .music, musicTime: 2, retrigger: .restart)
    var tail = StageLayer(kind: .text, name: "End")
    tail.animationTrigger = AnimationTrigger(kind: .music, musicTime: 3.95)
    let page = StagePage(layers: [track, pulse, timed, tail])
    let decoded = try JSONDecoder().decode(StagePage.self, from: JSONEncoder().encode(page))
    try expect(decoded == page && decoded.layers[1].beatMotion?.strength == 0.5, "触发配置和动作随页面保存")
    var state = AnimationTriggerState()
    state.reset(for: page, musicDuration: 6)
    state.update(page: page, time: 0, musicTime: nil)
    try expect(state.rendered(page, at: 0).layers[1].beatRenderScale == 1, "未播放主轨时不跳动")
    state.update(page: page, time: 2, musicTime: 1)
    try expect(state.rendered(page, at: 2).layers[1].beatRenderScale == 1, "首拍前静止")
    state.update(page: page, time: 2.5, musicTime: 1.5)
    let frozen = state.rendered(page, at: 2.5)
    try expect(frozen.layers[1].beatRenderScale > 1.15 && frozen.layers[1].fontSize == pulse.fontSize, "原曲首拍几何缩放，不重排文字")
    state.update(page: page, time: 2.5, musicTime: 2.1)
    try expect(state.rendered(page, at: 2.5) == frozen, "页时间冻结时不重复采样或越点")
    state.update(page: page, time: 3.2, musicTime: 2.2)
    try expect(abs(state.rendered(page, at: 3.2).layers[2].start - 3) < 1e-8, "掉帧越过音乐标记仍按原曲时刻启动")
    state.update(page: page, time: 4.9, musicTime: 3.9)
    state.update(page: page, time: 5.1, musicTime: 2.1)
    let wrap = state.rendered(page, at: 5.1)
    try expect(abs(wrap.layers[2].start - 5) < 1e-8 && abs(wrap.layers[3].start - 4.95) < 1e-8, "循环回绕同时处理上一圈结尾和下一圈起点")
    state.update(page: page, time: 7.1, musicTime: 2.1)
    try expect(abs(state.rendered(page, at: 7.1).layers[2].start - 7) < 1e-8, "跨越整圈后位置相同仍会重播")
    state.update(page: page, time: 13.4, musicTime: 2.4)
    try expect(abs(state.rendered(page, at: 13.4).layers[2].start - 13) < 1e-8, "短循环掉帧跨越多圈时使用最后一次越点")
    state.update(page: page, time: 13.5, musicTime: nil, musicEndedAt: 2.5)
    try expect(state.rendered(page, at: 13.5).layers[1].beatRenderScale == 1, "音乐结束后恢复原姿态")
    state.reset(for: page)
    state.update(page: page, time: 0, musicTime: 3.1)
    try expect(state.rendered(page, at: 0).layers[2].hidden, "续播不补发新页入场之前的标记")
    var ordinary = page
    ordinary.layers[0].loop = false
    let late = AnimationTriggerState.preview(ordinary, at: 20, musicDuration: 6)
    try expect(abs(late.layers[2].start - 3) < 1e-6 && late.layers[1].beatRenderScale == 1, "曲终后定位保留已触发的图层，停止节拍运动")
    try expect(tail.animationTriggerWarning(on: ordinary, musicDuration: 3.5) != nil, "预检标记超出原曲的触发时刻")
    var onInPoint = timed
    onInPoint.animationTrigger?.musicTime = 1
    let intro = StagePage(layers: [track, onInPoint])
    state.reset(for: intro)
    state.update(page: intro, time: 2, musicTime: 1.0001)
    try expect(!state.rendered(intro, at: 2).layers[1].hidden, "页时钟与主轨读数轻微相差时不会漏掉入点事件")
    let base = StageTransform()
    let accent = BeatMotion(effect: .bounce, strength: 0.8, interval: .eighth, accent: true)
    let down = accent.applied(to: base, beat: 0, beatsPerBar: 3)
    let off = accent.applied(to: base, beat: 0.5, beatsPerBar: 3)
    try expect(down.y < off.y && off.y < base.y && accent.applied(to: base, beat: 3, beatsPerBar: 3) == down,
               "八分细分与三拍子主拍力度")
    let sway = BeatMotion(effect: .sway)
    try expect(sway.applied(to: base, beat: 0, beatsPerBar: 4).rotation == -sway.applied(to: base, beat: 1, beatsPerBar: 4).rotation,
               "摇摆左右交替")
    let fade = BeatMotion(effect: .opacity, strength: 1, interval: .triplet)
    try expect(fade.applied(to: base, beat: 1.0 / 3, beatsPerBar: 4).opacity < 0.11
               && fade.applied(to: base, beat: -1, beatsPerBar: 4) == base, "三连音透明度和首拍保护")
    var game = try ClapGameModule().makeDocument(template: "plain")
    var config = try game.settings.read(RhythmConfig.self)
    config.firstBeat = 0.4
    config.offsetMS = 20
    config.tempoPoints = [RhythmTempoPoint(beat: 0, bpm: 120, rampToNext: true), RhythmTempoPoint(beat: 8, bpm: 150)]
    game.settings = try .storing(config)
    let grid = AnimationBeatGrid(page: StagePage(layers: [track], game: game))
    let map = try RhythmTempoMap(bpm: 120, firstBeat: 0.42, points: config.tempoPoints)
    let beat = grid.position(for: fade, at: map.time(atBeat: 9.25))
    try expect(abs(beat.beat - 9.25) < 1e-8 && beat.meter == config.beatsPerBar, "游戏采用实际变速图和全局偏移，不重复计算首拍")
    config.playerCount = 1
    game.settings = try .storing(config)
    let removed = AnimationTrigger(kind: .clap, player: 1)
    try expect(!removed.compatible(with: StagePage(game: game)), "减少人数后能发现原来的玩家触发器失效")
}

@MainActor private func checkAnimationWorkflow() throws {
    let model = try EditorStore.blank()
    let a = StageLayer(kind: .text, name: "A", text: "A")
    let b = StageLayer(kind: .text, name: "B", text: "B")
    let lock = StageLayer(kind: .text, name: "Lock", locked: true)
    model.updatePage { $0.layers = [a, b, lock] }
    model.activeSheet = .animationTrigger
    var draft = AnimationTriggerDraft(model: model)
    draft.edit(a.id) { trigger, _ in trigger = AnimationTrigger(kind: .manual, step: 2) }
    draft.edit(b.id) { trigger, _ in trigger = AnimationTrigger(kind: .manual, step: 3) }
    draft.edit(lock.id) { trigger, _ in trigger = AnimationTrigger(kind: .manual) }
    try expect(draft.changes.count == 2 && model.page.layers[0].animationTrigger == nil, "预览不写回工程，锁定层不可改")
    try expect(draft.apply(to: model) && !draft.apply(to: model), "一次确认写入，过期草稿不覆盖")
    model.activeSheet = nil
    model.undo()
    try expect(model.page.layers == [a, b, lock], "整页触发器设置可一步撤销")
    model.redo()
    var now = 100.0
    let deck = SilentTransport(clock: { now })
    let run = try ShowPlayer(project: model.project, assets: model.assets, start: model.pageID, mode: .page,
                             silent: true, automated: false, factory: { deck }, clock: { now })
    defer { run.stop() }
    try expect(run.nextAnimationStep == 2 && run.frame().page.layers[0].hidden, "真实放映首帧等待操作员")
    run.togglePause()
    run.advanceAnimation()
    now += 2
    run.tick()
    try expect(run.nextAnimationStep == 2 && run.time == 0, "暂停禁止人工触发")
    run.togglePause()
    now += 1
    run.tick()
    run.advanceAnimation()
    try expect(run.index == 0 && run.nextAnimationStep == 3 && run.frame().page.layers[0].start == 1,
               "操作员动作不改变页码，时间跟随可暂停页时钟")
    run.replayPage()
    try expect(run.nextAnimationStep == 2 && run.frame().page.layers[0].hidden, "整页重播清除手动历史")
}
