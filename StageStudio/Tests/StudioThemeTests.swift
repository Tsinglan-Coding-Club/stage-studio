import AppKit
import SwiftUI

@MainActor func runStudioThemeTests() throws {
    let originalAppearance = NSApp.appearance
    let originalLanguage = StudioLanguage.current
    let domain = "org.muxu.tests.theme." + UUID().uuidString
    let settings = UserDefaults(suiteName: domain)!
    defer {
        NSApp.appearance = originalAppearance
        StudioLanguage.current = originalLanguage
        settings.removePersistentDomain(forName: domain)
    }

    try expect(StudioTheme.preferred(defaults: settings) == .system, "首次启动跟随系统外观")
    settings.set("unknown", forKey: StudioTheme.preferenceKey)
    StudioTheme.restore(defaults: settings)
    try expect(StudioTheme.current == .system && NSApp.appearance == nil &&
               StudioTheme.system.colorScheme == nil, "无法识别的偏好不会锁定任何深浅模式")
    StudioLanguage.current = .chinese
    try expect(StudioTheme.allCases.map(\.title) == ["跟随系统", "浅色", "深色"], "中文主题选择")
    StudioLanguage.current = .english
    try expect(StudioTheme.allCases.map(\.title) == ["System", "Light", "Dark"], "英文主题选择")

    let model = try EditorStore.blank()
    let untouched = model.state
    model.updatePage("Theme test") {
        $0.background = "#174276"
        $0.layers = [StageLayer(kind: .text, name: "标题", transform: .full, text: "Stage Studio",
                                color: "#FFE3B7", fontSize: 108)]
    }
    let edited = model.state
    model.activeSheet = .preferences
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 280, height: 60),
                          styleMask: .borderless, backing: .buffered, defer: false)
    let picker = NSHostingView(rootView: StudioThemePicker(model: model).studioPanel())
    window.isReleasedWhenClosed = false
    window.contentView = picker
    defer { window.contentView = nil; window.close() }

    let palette = [StudioStyle.nsMuted, StudioStyle.nsFaint, StudioStyle.nsAccent,
                   StudioStyle.nsAmber, StudioStyle.nsDanger, StudioStyle.nsTeal]
    let backgrounds = [StudioStyle.nsBase, StudioStyle.nsPanel, StudioStyle.nsField, StudioStyle.nsSurface]
    var stagePixels: [Data] = []
    var panelHex: [String] = []
    for option in [StudioTheme.light, .dark] {
        try expect(model.setInterfaceTheme(option, defaults: settings) && StudioTheme.current == option &&
                   StudioTheme.preferred(defaults: settings) == option, "立即切换并保存本机外观")
        guard let appearance = option.appearance else { throw StudioError.invalid("缺少明确的界面外观") }
        picker.layoutSubtreeIfNeeded()
        try expect(picker.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == appearance.name,
                   "已有窗口的原生控件即时继承新的外观")
        var minRatio = Double.infinity
        appearance.performAsCurrentDrawingAppearance {
            panelHex.append(StudioStyle.panel.studioHex)
            for background in backgrounds {
                for ink in palette { minRatio = min(minRatio, themeContrast(ink, background)) }
            }
            for fill in [StudioStyle.nsActionFill, StudioStyle.nsWarningFill] {
                minRatio = min(minRatio, themeContrast(.white, fill))
            }
            let bitmap = StageRenderer.makeBitmap(size: CGSize(width: 320, height: 100))
            StageRenderer.render(RenderFrame(page: model.page), into: bitmap, stretch: false)
            if let bytes = bitmap.bitmapData {
                stagePixels.append(Data(bytes: bytes, count: bitmap.bytesPerRow * bitmap.pixelsHigh))
            }
        }
        try expect(minRatio.isFinite && minRatio >= 4.5, "正文、辅助文字与按钮对比度 \(minRatio)")
        try expect(model.state == edited && model.dirty && model.undoTitle == "Theme test" &&
                   model.activeSheet == .preferences, "切换外观保留未保存的编辑、撤销与当前面板")
        NSApp.appearance = nil
        StudioTheme.restore(defaults: settings)
        try expect(StudioTheme.current == option, "在下一次启动时恢复所选的明确外观")
    }
    try expect(panelHex[0] != panelHex[1], "同一个 SwiftUI 语义色能分别解析为深色与浅色")
    try expect(stagePixels.count == 2 && stagePixels[0] == stagePixels[1], "舞台文字和底色像素完全一致")
    try expect(model.setInterfaceTheme(.system, defaults: settings) && NSApp.appearance == nil &&
               StudioTheme.preferred(defaults: settings) == .system, "改回跟随系统后移除应用的外观覆盖")
    // 不显示、不置前窗口：直接经过真实 StudioRoot 的演出分支及返回分支。
    let observer = StudioThemeObserver()
    let rootModel = try EditorStore.blank()
    let rootWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700),
                              styleMask: .borderless, backing: .buffered, defer: false)
    rootWindow.isReleasedWhenClosed = false
    rootWindow.contentView = NSHostingView(rootView: StudioRoot(model: rootModel))
    defer { rootWindow.contentView = nil; rootWindow.close() }
    func settleTheme() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
        rootWindow.contentView?.layoutSubtreeIfNeeded()
    }
    for option in [StudioTheme.light, .dark, .system, .light] {
        _ = rootModel.setInterfaceTheme(option, defaults: settings)
        settleTheme()
        let expected = StudioThemeObserver.scheme(for: NSApp.effectiveAppearance)
        try expect(observer.colorScheme == expected, "AppKit 外观观察者同步 SwiftUI")
        rootModel.player = try ShowPlayer(project: rootModel.project, assets: rootModel.assets,
                                         start: rootModel.pageID, mode: .show, silent: true, automated: false)
        settleTheme()
        try expect(rootWindow.appearance == nil, "演出控制台不覆盖宿主窗口的 AppKit 外观")
        try expect(!rootModel.setInterfaceTheme(.dark, defaults: settings), "正式演出时阻止主题操作")
        rootModel.endPlayback()
        settleTheme()
        try expect(rootWindow.appearance == nil && observer.colorScheme == expected && StudioTheme.current == option,
                   "退出演出还原原有主题，窗口继续继承应用外观")
    }
    // 不改系统偏好：在进程内模拟 AppKit 的有效外观变化，验证 KVO 桥接。
    NSApp.appearance = NSAppearance(named: .darkAqua)
    try expect(observer.colorScheme == .dark, "主线程 AppKit 深色变化同步完成，无需等待主执行器任务")
    settleTheme()
    try expect(observer.colorScheme == .dark, "外部 AppKit 深色变化同步 SwiftUI")
    NSApp.appearance = NSAppearance(named: .aqua)
    try expect(observer.colorScheme == .light, "主线程 AppKit 浅色变化同步完成，无需等待主执行器任务")
    settleTheme()
    try expect(observer.colorScheme == .light, "外部 AppKit 浅色变化同步 SwiftUI")
    _ = rootModel.setInterfaceTheme(.system, defaults: settings)
    settleTheme()
    try expect(NSApp.appearance == nil && observer.colorScheme == StudioThemeObserver.scheme(for: NSApp.effectiveAppearance),
               "跟随系统保留 nil 覆盖并读取实际外观")
    model.activeSheet = nil
    model.undo()
    try expect(model.state == untouched && !model.dirty && model.redoTitle == "Theme test",
               "主题切换不会创建文稿撤销步骤")
}

private func themeContrast(_ first: NSColor, _ second: NSColor) -> Double {
    func luminance(_ color: NSColor) -> Double? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
            + 0.0722 * linear(rgb.blueComponent)
    }
    guard let a = luminance(first), let b = luminance(second) else { return 0 }
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)
}
