import AppKit
import Combine
import QuartzCore

@MainActor func runProgramMonitorTests() throws {
    let editor = try EditorStore.example()
    let red = StagePage(name: "第一场", background: "#EF0000")
    var title = StageLayer(kind: .text, name: "提示", text: "开始")
    title.animationTrigger = AnimationTrigger(kind: .manual, step: 1)
    let green = StagePage(name: "第二场", background: "#00DF00", layers: [title], transition: .dissolve,
                          transitionDuration: 2)
    var show = editor.project
    show.acts = [ShowAct(scenes: [StageScene(pages: [red, green])])]
    let clock = ProgramTestClock()
    let run = try ShowPlayer(project: show, assets: editor.assets, start: red.id, mode: .show,
                             silent: true, automated: false, factory: { SilentTransport(clock: { clock.now }) },
                             clock: { clock.now })
    editor.player = run
    defer { run.stop(); editor.player = nil }
    var state: ProgramComparison { ProgramComparison(model: editor, player: run) }
    func rgb(_ frame: RenderFrame) throws -> [CGFloat] {
        guard let bitmap = StageRenderer.image(frame, width: 320).representations.first as? NSBitmapImageRep,
              let color = bitmap.colorAt(x: 80, y: 20)?.usingColorSpace(.deviceRGB) else {
            throw StudioError.invalid("无法取监看像素")
        }
        return [color.redComponent, color.greenComponent, color.blueComponent]
    }
    try expect(state.source == .local && !state.diverged, "本机排练相同时可合并监看")
    run.toggleBlackout()
    try expect(state.diverged && state.kind == .blackout, "紧急遮幕始终并列显示")
    try expect(try rgb(run.frame()) == [0,0,0] && rgb(run.currentSlideFrame())[0] > 0.8, "黑场和底下舞台可同时读出")
    clock.now += 1; run.next(); clock.now += 0.5; run.tick()
    try expect(run.index == 1 && state.kind == .blackout && run.transitionProgress == 0.25, "遮幕下继续翻页与转场")
    try expect(try rgb(run.currentSlideFrame())[1] > 0.8 && rgb(run.frame())[1] == 0,
               "中央画面始终是当前页，切页后不会残留旧页或幕布")
    run.toggleBlackout()
    let mixed = try rgb(run.frame())
    try expect(state.diverged && state.kind == .transition && mixed[0] > 0.5 && mixed[1] < 0.4, "撤幕时保留尚未完成的混合画面")
    run.toggleBackup()
    try expect(state.diverged && state.kind == .backup && run.currentSlideFrame().page.id == green.id, "备用画面与当前页并列")
    run.toggleBlackout()
    try expect(state.kind == .blackout, "遮幕覆盖备用输出")
    run.toggleBlackout(); run.toggleBackup()
    clock.now += 2; run.tick()
    try expect(!state.diverged && state.kind == .slide, "转场结束后恢复自动合并")
    editor.outputLocked = true
    try expect(state.source == .disconnected && state.kind == nil && state.diverged, "失联时不可冒充已出画")
    editor.outputIsExternal = true
    try expect(state.source == .protected && state.kind == .backup && state.diverged, "重连待恢复状态保留保护画面")
    editor.outputLocked = false; editor.outputIsExternal = false

    let surface = AudienceSurface(frame: NSRect(x: 0, y: 0, width: 320, height: 100))
    let monitor = run.outputMeter
    var callbacks = [(Bool) -> Void]()
    surface.testUploadResult = { callbacks.append($0) }
    func finish(_ success: Bool = true) throws {
        try expect(callbacks.count == 1, "只有一帧在途")
        callbacks.removeFirst()(success)
    }
    monitor.attach(surface)
    try expect(state.source == .surface && state.diverged && state.pending && state.kind == nil, "已连接但尚无画面")
    run.onFrame = { frame in surface.present(frame, stretch: true) }
    surface.present(run.frame(), stretch: true)
    try expect(monitor.pendingSince != nil && state.pending && monitor.image == nil, "上传前不声称已更新")
    try finish()
    try expect(!state.pending && !state.diverged && monitor.uploads == 1 && monitor.image != nil, "收到提交回执后恢复本页监看")
    run.toggleBackup()
    try finish()
    let backupUploads = monitor.uploads
    let backupRasters = surface.rasterizationCount
    for _ in 0..<120 { clock.now += 1.0 / 60; run.tick() }
    try expect(state.kind == .backup && state.diverged && !state.pending && callbacks.isEmpty,
               "静态备用图连续两秒保持同步，不重复上传")
    try expect(backupUploads == monitor.uploads && backupRasters == surface.rasterizationCount,
               "备用画面只合成一次，底下的当前页继续播放")
    run.toggleBackup()
    try finish()
    let liveUploads = monitor.uploads
    let originalTime = run.time
    clock.now += 0.2
    run.tick()
    try expect(run.time > originalTime && monitor.uploads == liveUploads && !state.diverged, "未变的静帧复用且仍有最新时间回执")
    let posted = monitor.image
    run.advanceAnimation()
    try expect(run.nextAnimationStep == nil && state.pending && state.diverged && monitor.image === posted,
               "手动动画立即区分同页同一时刻的不同内容")
    run.toggleBlackout()
    try expect(state.kind == .blackout && monitor.image == nil && !state.pending && surface.testCoverVisible, "上传期间遮幕立即生效")
    run.toggleBlackout()
    try expect(state.kind == .blackout && state.pending && state.diverged, "恢复回执之前如实保留黑场")
    try finish()
    try expect(state.kind == .blackout && state.pending && callbacks.count == 1, "迟到的旧上传不能提早撤幕")
    try finish()
    try expect(!state.diverged && !surface.testCoverVisible && monitor.image != nil, "新帧上传后恢复实况")
    var changed = run.frame()
    changed.page.background = "#0022FF"
    surface.present(changed, stretch: true)
    try expect(ProgramComparison(model: editor, player: run, now: CACurrentMediaTime() + 0.2).pending, "卡在单帧上传时显示等待状态")
    clock.now += 0.25; run.tick()
    try finish()
    try expect(state.diverged && state.pending && monitor.stamp?.kind == .slide, "旧帧回执后同页落后超过 100 ms 继续并列")
    try finish()
    try expect(!state.pending && !state.diverged, "追帧后恢复同步")
    run.togglePause()
    surface.present(changed, stretch: true)
    let last = monitor.image
    try finish(false)
    try expect(state.failed && state.diverged && state.pending && monitor.image === last,
               "暂停时上传失败仍显示最后一帧并警告")
    for _ in 0..<2 {
        let limit = Date().addingTimeInterval(1)
        while callbacks.isEmpty && Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        try finish(false)
    }
    RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    try expect(callbacks.isEmpty && monitor.failedUploads == 3 && state.failed, "静帧失败最多再试两次，不形成忙循环")
    surface.present(run.frame(), stretch: true)
    try finish()
    try expect(!state.failed && !state.pending && monitor.failedUploads == 3, "成功后解除未确认状态并保留累计记录")
    surface.present(changed, stretch: true)
    let replacement = AudienceSurface(frame: surface.frame)
    monitor.attach(replacement)
    try finish()
    try expect(state.pending && monitor.image == nil && monitor.stamp == nil, "已撤销窗口的回调不能污染新图像")
    monitor.detach(); run.onFrame = nil
    try expect(state.source == .local && !state.pending, "关闭输出后回到明确标注的本地预览")
    try checkStoppedPreview(editor: editor, run: run, clock: clock)
    try checkProgramSamples()
    try checkProgramOutcomes(editor, clock)
}

private final class ProgramTestClock { var now = 100.0 }

/// 不靠下一次放映时钟来刷新已暂停的监看。用两个不同色块代表相邻提交帧。
@MainActor private func checkStoppedPreview(editor: EditorStore, run: ShowPlayer, clock: ProgramTestClock) throws {
    if run.paused { run.togglePause() }
    let meter = run.outputMeter
    let surface = AudienceSurface(frame: NSRect(x: 0, y: 0, width: 64, height: 20))
    meter.attach(surface)
    defer { meter.detach() }
    var state: ProgramComparison { ProgramComparison(model: editor, player: run) }
    func raster(_ color: String) -> NSBitmapImageRep {
        let target = StageRenderer.makeBitmap(size: surface.bounds.size)
        StageRenderer.render(RenderFrame(page: StagePage(background: color)), into: target, stretch: true)
        return target
    }
    let before = run.frame()
    let started = CACurrentMediaTime()
    meter.commit(surface, frame: before, bitmap: raster("#FF0000"), now: started)
    let first = meter.image
    clock.now += 0.01
    run.togglePause()
    let paused = run.frame()
    let wasWaiting = state.pending && state.diverged
    meter.commit(surface, frame: paused, bitmap: raster("#0044FF"), now: started + 0.010)
    let lastBlue = (meter.image?.representations.first as? NSBitmapImageRep)?
        .colorAt(x: 5, y: 5)?.usingColorSpace(.deviceRGB)?.blueComponent ?? 0
    try expect(wasWaiting && !state.pending && first !== meter.image && lastBlue > 0.96,
               "相隔 10 ms 按暂停也要等待并采集暂停帧，不能停在上一张缩略图")

    var noticed = 0, restored = false
    let observer = meter.objectWillChange.sink { _ in
        if state.pending && state.diverged { noticed += 1 }
        else if noticed > 0 && !state.pending { restored = true }
    }
    defer { observer.cancel() }
    let start = CACurrentMediaTime()
    meter.began(surface, at: start)
    let deadline = Date().addingTimeInterval(1)
    while noticed == 0 && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.005))
    }
    try expect(noticed == 1 && state.pending && CACurrentMediaTime() - start >= ProgramMonitor.tolerance,
               "暂停中最后一次上传超时，无需翻页、鼠标操作或新一帧也能通知控制台")
    meter.commit(surface, frame: paused, bitmap: raster("#0044FF"))
    try expect(restored && !state.pending && !state.diverged, "同一暂停帧恢复提交后能自动收起警告")
    meter.began(surface, at: CACurrentMediaTime())
    meter.detach()
    let count = noticed
    RunLoop.main.run(until: Date().addingTimeInterval(ProgramMonitor.tolerance + 0.025))
    try expect(noticed == count && !state.pending && state.source == .local, "旧窗口的计时回调不能在断开后重报等待")
}

@MainActor private func checkProgramOutcomes(_ editor: EditorStore, _ clock: ProgramTestClock) throws {
    for (screen, kind) in [(ResultScreen.lastFrame, ProgramKind.freeze), (.black, .resultBlack), (.score, .score), (.picture, .picture), (.stage, .slide)] {
        var show = editor.project
        let location = show.locate(show.pages[3].id)!
        let image = show.backupAssetID
        show[location].game?.policies[GameResult.aborted.rawValue] = Settlement(screen: screen, pictureID: image,
                                                                                 timing: .manual, action: .hold)
        let run = try ShowPlayer(project: show, assets: editor.assets, start: show.pages[3].id, mode: .show,
                                 silent: true, automated: false, factory: { SilentTransport(clock: { clock.now }) }, clock: { clock.now })
        defer { run.stop() }
        clock.now += 1; run.tick(); run.abort()
        let state = ProgramComparison(model: editor, player: run)
        try expect(run.flow.outcome != nil && state.kind == kind && state.diverged == (kind != .slide), "区分结算输出 \(screen)")
        try expect(run.currentSlideFrame().page.game != nil && !run.currentSlideFrame().blackout, "结算后当前页仍可独立监看")
    }
}

private func checkProgramSamples() throws {
    let stats = ShowStatistics()
    try expect(stats.sample == nil, "无采样时不显示虚构帧率")
    for i in 0...90 { stats.tick(Double(i) / 30) }
    try expect(abs((stats.sample?.hz ?? 0) - 30) < 0.001 && stats.sample?.count == 90 && stats.sample?.slow == 0, "统计按主时钟的区间计算")
    stats.tick(3.08)
    try expect(stats.sample?.slow == 1 && abs((stats.sample?.peak ?? 0) - 80) < 0.001, "记录慢间隔和峰值")
    for i in 1...400 { stats.tick(3.08 + Double(i) / 60) }
    try expect(stats.sample?.slow == 0 && stats.values.count == 240 && (stats.sample?.count ?? 0) <= 301, "五秒滚动窗口与图表上限")
    stats.breakSample(); stats.tick(.nan); stats.tick(50)
    try expect(stats.sample == nil, "暂停与跳页不计慢帧")
    var countdown = ShowCountdown()
    var timer = PresenterTimer()
    timer.attach(elapsed: 3, paused: false, now: 10)
    countdown.set(seconds: 60, elapsed: timer.read(at: 11))
    try expect(countdown.label(at: timer.read(at: 11.1)) == "00:01:00", "不足一秒向上显示")
    timer.update(paused: true, now: 16)
    try expect(countdown.remaining(at: timer.read(at: 400)) == 55, "演出暂停时倒计时不前进")
    timer.update(paused: false, now: 400)
    try expect(countdown.label(at: timer.read(at: 455)) == "00:00:00", "到点显示零")
    try expect(countdown.label(at: timer.read(at: 458)) == "+00:00:03", "到点后标示超时且不触发翻页")
    countdown.resetElapsed(from: timer.read(at: 458)); timer.reset(paused: false, now: 458)
    try expect(countdown.label(at: timer.read(at: 461)) == "+00:00:06", "总计时器归零不清除超时")
    countdown.clear()
    timer.update(paused: true, now: 462)
    countdown.set(seconds: 30, elapsed: timer.read(at: 462), clock: .preshow, now: 462)
    try expect(countdown.remaining(at: timer.read(at: 470), now: 470) == 22, "开演前暂停节目仍能倒数")
    countdown.resetElapsed(from: timer.read(at: 471)); timer.reset(paused: true, now: 471)
    try expect(countdown.remaining(at: 0, now: 477) == 15 && countdown.clock == .preshow, "用时归零不改变开演时刻")
    try expect(countdown.label(at: 0, now: 493) == "+00:00:01", "开演倒数超时不会改变演出状态")
    countdown.set(seconds: 45, elapsed: 0, now: 495)
    try expect(countdown.clock == .show && countdown.remaining(at: 0, now: 540) == 45, "可改回随放映暂停的倒计时")
    countdown.clear()
    countdown.set(seconds: .infinity, elapsed: 0)
    try expect(countdown.remaining(at: 0) == nil, "清除及不合法时长不留计划")
}
