import AppKit

@MainActor func runPresenterTests() throws {
    // 检查最小窗口、常见笔记本、跨断点和窄长/宽矮窗口。备注与控制不共用剩余高度。
    for (w, h) in [(1080,640), (1100,700), (1199,749), (1200,750), (1366,768), (1440,900), (1920,1080), (1920,640)] {
        let l = PresenterLayout(width: CGFloat(w), height: CGFloat(h))
        try expect(abs(l.centerWidth + l.railWidth + l.rightWidth + 2 - l.width) < 0.001, "控制台列宽含分隔线 \(w)×\(h)")
        try expect(l.notesHeight >= 58 && l.pictureHeight > 140 && 3.2 * l.pictureHeight <= l.innerWidth + 0.01,
                   "控制台保留备注、整幅监视及操作条 \(w)×\(h)")
    }
    var timer = PresenterTimer()
    timer.update(paused: false, now: 2)
    timer.update(paused: true, now: 7)
    try expect(timer.read(at: 91) == 5, "暂停冻结演出用时")
    timer.update(paused: false, now: 93)
    try expect(timer.read(at: 96) == 8, "继续放映不计入暂停时长")
    timer.reset(paused: true, now: 110)
    try expect(timer.read(at: 111) == 0 && PresenterTimer.text(3631) == "01:00:31", "计时器单独归零与小时格式")
    var attached = PresenterTimer()
    attached.attach(elapsed: 4, paused: false, now: 25)
    attached.attach(elapsed: 0, paused: false, now: 29)
    try expect(attached.read(at: 30) == 9, "首次显示前已播放的时间计入放映用时，重显不归零")

    func state(locked: Bool = false, external: Bool = true, dark: Bool = false, backup: Bool = false, image: Bool = true) -> PresenterOutput {
        .resolve(locked: locked, external: external, fullscreen: external, preview: false,
                 blackout: dark, backup: backup, hasBackup: image)
    }
    try expect(state(locked: true, external: false, dark: true, backup: true) == .disconnected, "故障状态高于遮幕和备用")
    try expect(!state(locked: true, external: false).canRestore && state(locked: true).canRestore, "先重新指定输出，再允许恢复")
    try expect(state(dark: true, backup: true) == .curtain, "遮幕覆盖主动备用")
    try expect(state(backup: true, image: false) == .fallbackBlack, "无备用图时如实显示黑场")
    try expect(state(external: false) == .single && state() == .live, "只有实际投送才标为实况")

    var assignments = ControllerAssignments()
    assignments.reconcile([InputDeviceDescriptor(id: 7, name: "手柄 B", identity: nil)])
    assignments.assign(7, to: 1)
    assignments.reconcile([])
    let off = PresenterDeviceState.read(1, assignments: assignments)
    try expect(off.disconnected && !off.keyboard && !off.label.contains("键盘"), "未接管前不误报键盘在线")
    assignments.takeKeyboard(1)
    let on = PresenterDeviceState.read(1, assignments: assignments)
    try expect(on.keyboard && !on.disconnected && on.label.contains("K"), "B 接管后显示实际备用键")
    assignments.claiming = 1
    try expect(PresenterDeviceState.read(1, assignments: assignments).claiming, "正在认领时直接提示松开后再按")

    let pages = [StagePage(name: "当前"), StagePage(name: "顺序下一页"), StagePage(name: "跳转目标")]
    try expect(PresenterCue.action(.jump(pages[2].id), pages: pages, current: 0).contains("03  跳转目标"), "分支和顺序翻页分开")
    try expect(PresenterCue.action(.endShow, pages: pages, current: 0) == "结束放映", "结束演出不误报自动下一页")
    var flow = PageFlow(page: StagePage(advance: .time, advanceAt: 10), sourceDuration: nil)
    flow.manualOverride = true
    try expect(PresenterCue.condition(flow, at: 9) == "手动接管中", "接管期间不显示自动倒数")
    flow.manualOverride = false
    flow.resumeAutomatic(at: 15)
    try expect(PresenterCue.condition(flow, at: 20).contains("已取消"), "过期动作不再显示零秒倒数")

    let jump = Settlement(timing: .delay, delay: 3, action: .jump, destination: pages[2].id)
    try expect(PresenterCue.rule(jump, pages: pages, index: 0) == "3 秒后 · 跳至 03", "延时分支同时显示时机和目的页")
    try expect(PresenterCue.rule(.liveDefault, pages: pages, index: 0).contains("手动翻页"), "正式预设明确等待人工翻页")
    let editor = try EditorStore.example()
    let project = editor.project
    let deck = SilentTransport(clock: { 42 })
    let show = try ShowPlayer(project: project, assets: editor.assets, start: project.pages[0].id,
                              mode: .show, silent: true, automated: false, factory: { deck })
    defer { show.stop() }
    let next = project.pages[1]
    let preview = show.assets.nextFrame(next)
    try expect(preview.size.width > 0 && abs(preview.size.width / preview.size.height - 3.2) < 0.001, "静音首帧保留原生舞台比例")
    try expect(preview === show.assets.nextFrame(next), "相同快照复用静音首帧")
    try expect(show.index == 0 && show.time == 0 && deck.loggedEffects.isEmpty && editor.project == project,
               "读取下一页不切换当前页、不发声、不修改工程")
}
