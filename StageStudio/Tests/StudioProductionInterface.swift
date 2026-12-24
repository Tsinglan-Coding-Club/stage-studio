import AppKit
import SwiftUI

/// 使用真实视图和本地空白偏好，无前台窗口、手柄、投影和扬声器播放。
@MainActor func runStudioProductionInterfaceTests() throws {
    let previousLanguage = StudioLanguage.current
    let appearance = NSApp.appearance
    defer { StudioLanguage.current = previousLanguage; NSApp.appearance = appearance }
    try captureProductionUI(english: false, dark: true)
    try captureProductionUI(english: true, dark: false)
}

@MainActor private func captureProductionUI(english: Bool, dark: Bool) throws {
    let fm = FileManager.default
    let scratch = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: scratch) }
    let variant = english ? "en" : "zh"
    let out = URL(fileURLWithPath: "tmp/studio/production-" + variant, isDirectory: true)
    try fm.createDirectory(at: out, withIntermediateDirectories: true)
    StudioLanguage.current = english ? .english : .chinese
    NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let model = try EditorStore.blank()
    model.silent = true
    model.workspace.connect(to: model, defaults: nil)
    try model.newSparksShow(english: english)
    let original = model.project
    let pages = original.pages

    func render<V: View>(_ subject: V, _ name: String, _ w: Int, _ h: Int,
                         wait: Double = 0.12, override: ColorScheme? = nil) throws {
        let measure = ProcessInfo.processInfo.systemUptime
        try autoreleasepool {
            let size = CGSize(width: w, height: h)
            let scheme = override ?? (dark ? ColorScheme.dark : .light)
            let view = NSHostingView(rootView: subject.frame(width: size.width, height: size.height)
                .background(scheme == .dark ? PresenterStyle.rail : Color.white)
                .environment(\.locale, StudioLanguage.current.locale).preferredColorScheme(scheme))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.contentView = nil; window.close() }
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(wait))
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw StudioError.invalid("无法捕获 " + name) }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else { throw StudioError.invalid("无法生成图像 " + name) }
            try png.write(to: out.appendingPathComponent(name + ".png"))
            try expect(!window.isVisible && rep.pixelsWide >= w && rep.pixelsHigh >= h && png.count > 4500, name + " 窗口离屏绘制")
        }
        if name == "captions" || name == "captions-short" {
            let elapsed = ProcessInfo.processInfo.systemUptime - measure
            print("字幕面板 " + variant + "/" + name + String(format: " · %.3f 秒（含 %.2f 秒等待与 PNG 编码）", elapsed, wait))
        }
    }
    func snap(_ sheet: EditorSheet, _ name: String, _ w: Int, _ h: Int, wait: Double = 0.16) throws {
        model.activeSheet = sheet
        defer { model.activeSheet = nil }
        try render(StudioSheet(model: model, item: sheet).studioPanel(), name, w, h, wait: wait)
    }
    func stage(_ frame: RenderFrame, _ name: String) throws {
        guard let rep = StageRenderer.image(frame, width: 1920).representations.first as? NSBitmapImageRep,
              let png = rep.representation(using: .png, properties: [:]) else { throw StudioError.invalid("舞台渲染失败") }
        try png.write(to: out.appendingPathComponent(name + ".png"))
        try expect(png.count > 12_000, "舞台输出 " + name)
    }
    model.welcome = .startup
    try render(StudioRoot(model: model), "launch", 1080, 640)
    model.welcome = nil
    try model.save(to: scratch.appendingPathComponent(original.title + ".stageshow"))
    model.welcome = .returning
    try render(StudioRoot(model: model), "recent", 1320, 820, wait: 0.32)
    model.resumeFromWelcome()
    try render(StudioRoot(model: model), "editor", 1440, 870)
    try render(StudioRoot(model: model), "compact", 1080, 640)
    try render(StudioRoot(model: model), "alternate", 1280, 768, override: dark ? .light : .dark)
    var layout = model.workspace.snapshot(in: model)
    layout.save(L("编排", "Editing"))
    layout.current.move(.inspector, to: .floating)
    layout.current.move(.notes, to: .left)
    layout.save(L("排练", "Rehearsal"))
    model.workspace.apply(layout, in: model)
    try render(StudioRoot(model: model), "workspace", 1370, 785)
    try snap(.workspaceLayouts, "layouts", 862, 560)
    model.restoreDefaultWorkspace()
    try snap(.findReplace, "find", 880, 565)
    try snap(.masters, "masters", 932, 623)
    do {
        let suiteName = "StageStudio.Screenshot.\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }
        let tempTabs = StudioTabs(model)
        let tempCoordinator = AgentCollaborationCoordinator(tabs: tempTabs, defaults: isolatedDefaults)
        tempTabs.agentCoordinator = tempCoordinator
        defer {
            tempCoordinator.stop()
            tempTabs.agentCoordinator = nil
            model.tabs = nil
        }
        try snap(.agentCollaboration, "ai-mcp", 680, 610, wait: 0.16)
    }
    let versionRoot = scratch.appendingPathComponent("LocalVersions")
    try ProjectVersions(for: original, root: versionRoot).create(original, assets: model.assets.store, named: L("首次合成", "First run"))
    model.activeSheet = .versionHistory
    try render(VersionHistorySheet(model: model, root: versionRoot).studioPanel(), "versions", 886, 590, wait: 0.52)
    model.activeSheet = nil
    model.selectPage(pages[1].id)
    let moving = pages[1].layers.first { !$0.keyframes.isEmpty }!
    model.selectLayers(Set(pages[1].layers.prefix(3).map(\.id)), primary: moving.id)
    model.inspector = .object
    try render(StudioRoot(model: model), "multiple", 1300, 770)
    try snap(.motionPresets, "presets", 918, 606)
    model.selectLayer(moving.id)
    model.inspector = .animation
    try render(StudioRoot(model: model), "animation", 1180, 730)
    try snap(.motionPath, "path", 922, 617)
    try snap(.captions, "captions", 928, 640)
    try snap(.mixer, "mixer", 912, 562)
    if english {
        try snap(.motionPath, "path-short", 922, 370)
        try snap(.captions, "captions-short", 928, 370)
        try snap(.masters, "masters-short", 932, 370)
        try snap(.mixer, "mixer-short", 912, 370)
    }
    model.selectPage(pages[2].id)
    model.selectLayer(pages[2].layers.first!.id)
    try snap(.animationTrigger, "trigger", 914, 621)
    model.selectLayer(pages[2].musicLayer?.id)
    try snap(.beatAnalysis, "beats", 882, 590, wait: 1.7)
    model.selectPage(pages[3].id)
    try snap(.difficulties, "difficulty", 886, 574)
    model.enterGame()
    try render(StudioRoot(model: model), "game", 1290, 786)
    model.leaveGame()
    if dark {
        try snap(.gameEditor, "score", 1170, 700, wait: 0.75)
        try snap(.transitionGallery, "transitions", 860, 460)
    }
    try expect(!model.dirty && model.project == original, "离屏浏览面板未写入草稿")
    model.selectPage(pages[0].id)
    var t = 30.0
    let player = try ShowPlayer(project: original, assets: model.assets, start: original.pages[0].id,
                                 mode: .show, silent: true, automated: false, factory: { SilentTransport(clock: {t}) }, clock: {t})
    model.player = player
    defer { model.endPlayback() }
    func tick(_ duration: Double) {
        let steps = max(1, Int((duration * 60).rounded()))
        let begin = t
        for i in 1...steps {
            t = begin + Double(i) * duration / Double(steps)
            player.tick()
        }
    }
    tick(2.6)
    try render(StudioRoot(model: model), "console-cue", 1080, 640, override: .dark)
    player.advanceAnimation(); tick(1.1)
    try stage(player.frame(), "stage-1")
    tick(4.3); player.next(); tick(0.68)
    try stage(player.frame(), "magic")
    try render(StudioRoot(model: model), "console-transition", 1440, 860, override: .dark)
    tick(3.4)
    try stage(player.frame(), "stage-2")
    player.toggleBlackout()
    try render(StudioRoot(model: model), "console-blackout", 1440, 850, override: .dark)
    try render(StudioRoot(model: model), "console-blackout-small", 1080, 640, override: .dark)
    player.toggleBlackout()
    player.toggleBackup()
    try render(StudioRoot(model: model), "console-backup", 1240, 750, override: .dark)
    player.toggleBackup()
    try render(PerformancePanel(player: player, model: model), "performance", 360, 520, override: .dark)
    var timer = PresenterTimer()
    timer.attach(elapsed: t - 30, paused: true, now: ProcessInfo.processInfo.systemUptime)
    try render(CountdownPanel(player: player, countdown: .constant(ShowCountdown(duration: 300)), timer: timer), "timer", 354, 365, override: .dark)
    var preShow = ShowCountdown()
    preShow.set(seconds: 20, elapsed: 0, clock: .preshow)
    try render(CountdownPanel(player: player, countdown: .constant(preShow), timer: timer), "pre-show", 354, 365, override: .dark)
    try render(LiveMixerPanel(player: player), "live-mixer", 746, 520, override: .dark)
    tick(5.3); player.next(); tick(3.84)
    try stage(player.frame(), "stage-3")
    player.next(); tick(0.8); player.press(player: 0, hostTime: t); tick(3.0)
    try stage(player.frame(), "stage-4")
    player.toggleBlackout()
    try render(StudioRoot(model: model), "game-blackout", 1350, 820, override: .dark)
    player.toggleBlackout()
    player.next(); tick(3.0)
    try stage(player.frame(), "stage-5")
}
