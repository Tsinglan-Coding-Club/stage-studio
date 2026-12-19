import AppKit

/// 真实 ShowPlayer 和舞台合成器。只替换输入时钟和媒体传输，没有前台窗口或音频输出。
@MainActor func runTransitionPlaybackTests() throws {
    let editor = try EditorStore.example()
    let red = StagePage(name: "开场", background: "#FF0000")
    let green = StagePage(name: "间奏", background: "#00FF00", transition: .dissolve, transitionDuration: 2)
    let blue = StagePage(name: "尾声", background: "#0000FF", transition: .wipe, transitionDuration: 1,
                         transitionDirection: .right, transitionEasing: .easeInOut)
    var now = 100.0
    func player(_ pages: [StagePage]) throws -> ShowPlayer {
        var show = editor.project
        show.acts = [ShowAct(scenes: [StageScene(pages: pages)])]
        return try ShowPlayer(project: show, assets: editor.assets, start: pages[0].id, mode: .show,
                              silent: true, automated: false,
                              factory: { SilentTransport(clock: { now }) }, clock: { now })
    }
    func rgb(_ frame: RenderFrame, x: Int = 128, y: Int = 40) throws -> [CGFloat] {
        let image = StageRenderer.image(frame, width: 256)
        guard let rep = image.representations.first as? NSBitmapImageRep,
              let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
            throw StudioError.invalid("转场抽样失败。")
        }
        return [color.redComponent, color.greenComponent, color.blueComponent]
    }
    func equal(_ a: [CGFloat], _ b: [CGFloat]) -> Bool {
        zip(a,b).allSatisfy { abs($0 - $1) < 0.03 }
    }
    do {
        let run = try player([red, green, blue])
        defer { run.stop() }
        try expect(run.frame().previous == nil, "首张直接开始，不凭空创建前一张")
        now += 1; run.next(); now += 0.5; run.tick()
        let mixed = try rgb(run.frame())
        try expect(equal(mixed,[0.75,0.25,0]), "叠化四分之一位置")
        run.toggleBlackout(); run.togglePause()
        now += 2; run.tick()
        try expect(run.paused && run.transitionProgress == 0.25, "暂停锁住跨页进度")
        try expect(try equal(rgb(run.frame()),[0,0,0]) && equal(rgb(run.frame(curtain: false)), mixed),
                   "遮幕不污染后台的混合画面")
        run.togglePause(); now += 0.5; run.tick()
        try expect(run.transitionProgress == 0.5 && run.frame().blackout, "继续播放后遮幕下的转场仍推进")
        let mid = try rgb(run.frame(curtain: false))
        run.next(); run.toggleBlackout()
        try expect(run.index == 2 && run.transitionProgress == 0, "连续切换从新一页的零时间开始")
        try expect(try equal(rgb(run.frame()),mid), "连续切换继承上一个合成帧，避免回跳和黑场")
        now += 0.5; run.tick()
        try expect(try equal(rgb(run.frame(),x:32),[0,0,1]) && equal(rgb(run.frame(),x:224),mid), "向右擦入遵从实际播放方向")
        now += 0.6; run.tick()
        try expect(try run.frame().previous == nil && equal(rgb(run.frame()),[0,0,1]), "收尾释放旧页并显示完整新页")
    }
    for outcome in [GameResult.aborted, .unstarted] {
        var game = editor.project.pages[3]
        game.transition = outcome == .aborted ? .dip : .wipe
        game.transitionDuration = 10
        game.transitionEasing = .linear
        game.game?.policies[outcome.rawValue] = Settlement(screen: .lastFrame, timing: .manual, action: .hold,
                                                           startupTimeout: outcome == .unstarted ? 0.2 : 0)
        let run = try player([red, game])
        defer { run.stop() }
        now += 1; run.next(); now += outcome == .aborted ? 5 : 0.5; run.tick()
        // 按原生分辨率单独渲染结算时刻的游戏，避免低分辨率重新排字造成采样偏差。
        var reference = RenderFrame(page: game, time: run.time)
        reference.drawGame = run.presentation?.draw
        reference.image = { editor.assets.preparedImage($0) }
        let baseline = StageRenderer.image(reference, width: 2560)
        if outcome == .aborted { run.abort() }
        try expect(run.flow.outcome?.result == outcome, "入场尚未结束时发生结算 \(outcome)")
        try expect(run.frame().previous != nil, "冻结游戏内容后入场仍可按原时钟完成")
        now += 12; run.tick()
        let held = run.frame()
        try expect(held.previous == nil && run.index == 1, "手动停留不留前页快照")
        let visible = StageRenderer.image(held, width: 2560)
        guard let a = baseline.representations.first as? NSBitmapImageRep,
              let b = visible.representations.first as? NSBitmapImageRep else {
            throw StudioError.invalid("无法读取结算时刻的舞台画面。")
        }
        func sample(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> [CGFloat] {
            let c = rep.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
            return [c.redComponent, c.greenComponent, c.blueComponent]
        }
        var differences = 0
        for x in stride(from: 13, to: 2560, by: 73) {
            for y in stride(from: 14, to: 800, by: 47) {
                if !equal(sample(a,x,y),sample(b,x,y)) { differences += 1 }
            }
        }
        try expect(differences == 0, "停留画面应与原生游戏帧相同 \(outcome)，不同色采样点 \(differences)")
    }
}
