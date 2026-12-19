#if STUDIO_TEST
import AppKit
#endif

/// 模拟屏幕清单、回调世代和操作顺序。绝不查询、重排或接管真实桌面。
func runDisplayRoutingTests() throws {
    let single = DisplayTopology(displays: [1: "control"], control: 1)
    let pair = DisplayTopology(displays: [1: "control", 2: "audience"], control: 1)
    let alternative = DisplayTopology(displays: [1: "control", 3: "other"], control: 1)
    let triple = DisplayTopology(displays: [1: "control", 2: "audience", 3: "other"], control: 1)
    let recycled = DisplayTopology(displays: [1: "control", 2: "replacement"], control: 1)
    var mirror = pair; mirror.mirrored = true
    var hiddenMirror = single; hiddenMirror.mirrored = true
    var stale = pair; stale.verified = false
    var unknown = pair; unknown.control = nil
    var moved = pair; moved.control = 2
    var changed = pair; changed.revision = 1

    func held(_ state: DisplayRouting) -> Bool { state.route.locked && !state.route.external }
    var route = DisplayRouting(single, selection: nil, rehearsal: false)
    try expect(route.route == .preview(1), "单屏默认只允许本机预览")
    route.refresh(single, selection: nil, event: .reconnect)
    try expect(route.route == .preview(1), "无外屏时重复检测不锁死本机预览")
    route.refresh(pair, selection: nil)
    try expect(held(route), "新增屏幕不能自动接收单屏预览")
    route.refresh(pair, selection: nil, event: .reconnect)
    try expect(route.route == .standby(2), "新接屏幕须先给备用")
    route.refresh(pair, selection: nil, event: .restore)
    try expect(route.route == .live(2), "人工恢复唯一指定屏")

    route = DisplayRouting(pair, selection: 2, rehearsal: true)
    try expect(route.route == .preview(1), "排练忽略已保存的外屏选择")
    route.refresh(single, selection: 2, event: .reconnect)
    try expect(route.route == .preview(1), "只有操作屏时不会因旧选择丢失排练入口")
    route.refresh(triple, selection: 3)
    try expect(route.route == .preview(1), "排练选屏不自动对外")
    route.refresh(triple, selection: 3, event: .reconnect)
    try expect(route.route == .standby(3), "排练明确连接后也先给备用")
    try expect(held(DisplayRouting(triple, selection: nil, rehearsal: false)), "多个候选屏不能按枚举顺序选择")
    try expect(held(DisplayRouting(pair, selection: 1, rehearsal: false)), "操作屏不能作为正式输出")
    try expect(held(DisplayRouting(pair, selection: 3, rehearsal: false)), "指定屏失联不允许回退")
    try expect(held(DisplayRouting(hiddenMirror, selection: nil, rehearsal: true)), "镜像副屏被系统隐藏时仍禁用全屏预览")

    route = DisplayRouting(pair, selection: nil, rehearsal: false)
    try expect(route.route == .live(2), "初始唯一独立屏")
    route.refresh(pair, selection: nil)
    try expect(route.route == .live(2), "仅改画幅不影响实况")
    route.refresh(alternative, selection: nil)
    try expect(held(route), "原屏断开不能改送新屏")
    route.refresh(alternative, selection: nil, event: .reconnect)
    try expect(held(route), "自动重连仍保留原始屏幕编号")
    route.refresh(recycled, selection: nil)
    try expect(held(route), "编号复用需验证设备身份")
    route.refresh(pair, selection: nil, event: .restore)
    try expect(route.route == .standby(2), "原屏回归恰逢恢复命令时只给备用")
    route.refresh(changed, selection: nil, event: .restore)
    try expect(route.route == .standby(2), "同一编号和 UUID 短暂重排后恢复许可失效")
    route.refresh(changed, selection: nil, event: .restore)
    try expect(route.route == .live(2), "稳定后另一次人工操作可恢复")
    route.refresh(triple, selection: 3)
    try expect(held(route), "改选其他屏不沿用旧屏实况")
    route.refresh(triple, selection: 3, event: .restore)
    try expect(held(route), "切屏不可绕过重新连接")
    route.refresh(triple, selection: 3, event: .reconnect)
    try expect(route.route == .standby(3), "改选后重连只给新屏备用")
    route.rejectWindow()
    route.refresh(triple, selection: 3, event: .restore)
    try expect(held(route), "窗口位置不符时必须重新连接")

    for bad in [single, mirror, hiddenMirror, stale, unknown, moved, alternative, recycled] {
        for action in [DisplayRouting.Event.refresh, .restore, .reconnect] {
            var candidate = DisplayRouting(pair, selection: nil, rehearsal: false)
            candidate.refresh(bad, selection: nil, event: action)
            try expect(held(candidate), "非独立、未核实、消失或被替换的屏不得承接输出")
            candidate.refresh(pair, selection: nil)
            try expect(candidate.route == .standby(2), "原屏重新连接先锁存备用")
            candidate.refresh(pair, selection: nil)
            try expect(candidate.route == .standby(2), "重复通知不能解除锁存")
            candidate.refresh(bad, selection: nil, event: .restore)
            try expect(held(candidate), "第二次断线与恢复并发仍要撤下观众窗")
        }
    }
    #if STUDIO_TEST
    try verifyStandbyFrame()
    #endif
}

#if STUDIO_TEST
/// 只用静音时钟和离屏位图。备用图不经过实况回调，不受主动遮幕状态影响。
private func verifyStandbyFrame() throws {
    var time = 10.0
    let assets = try StudioAssets(store: PackageStore())
    var project = StageProject()
    let transport = SilentTransport(clock: { time })
    func session() throws -> ShowPlayer {
        try ShowPlayer(project: project, assets: assets, start: project.pages[0].id,
                       mode: .show, silent: true, automated: false, factory: { transport }, clock: { time })
    }
    let bitmap = StageRenderer.makeBitmap(size: CGSize(width: 320, height: 180))
    func center(_ frame: RenderFrame) -> NSColor? {
        StageRenderer.render(frame, into: bitmap, stretch: true)
        return bitmap.colorAt(x: 160, y: 90)?.usingColorSpace(.deviceRGB)
    }
    let unconfigured = try session()
    let black = center(unconfigured.backupFrame())
    try expect(black?.redComponent == 0 && black?.greenComponent == 0 && black?.blueComponent == 0 &&
               black?.alphaComponent == 1, "未指定备用图时输出不透明黑场")
    unconfigured.stop()

    let backup = try assets.importFile(StudioResources.artwork("overture"), as: .image)
    project.backupAssetID = backup.id
    project.assets = [backup]
    let player = try session()
    defer { player.stop() }
    time += 3
    player.tick()
    player.toggleBlackout()
    let frame = player.backupFrame()
    let source = frame.page.layers.first?.assetID.flatMap(frame.image)
    try expect(!frame.blackout && source != nil && source === assets.preparedImage(backup.id) && source?.size == assets.image(backup.id)?.size, "恢复图取自已加载的指定图片")
    let visible = center(frame).map { $0.redComponent + $0.greenComponent + $0.blueComponent > 0 }
    try expect(visible == true, "备用图片已绘制到信号位图")
    try expect(player.blackout && !player.backupVisible && transport.isPlaying && !player.paused && player.time == 3,
               "取得备用图不改变遮幕状态、播放位置或播放状态")
    player.togglePause()
    time += 3
    player.tick()
    try expect(player.paused && player.time == 3 && !player.backupFrame().blackout, "暂停时仍可取备用图且不推进播放")
}
#endif
