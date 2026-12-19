import AppKit
import SwiftUI

/// 离屏真实 SwiftUI 窗口；经 hitTest 分发鼠标，不调用 accessibilityPerformPress。
@MainActor func runHitAreaTests() throws {
    let language = StudioLanguage.current
    StudioLanguage.current = .chinese
    defer { StudioLanguage.current = language }
    let model = try EditorStore.blank()
    model.silent = true
    let size = CGSize(width: 1050, height: 760)
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless,
                          backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let root = NSHostingView(rootView: AnyView(SlideLibrary(model: model, startInGames: false)
        .frame(width: size.width, height: size.height)))
    window.contentView = root
    defer { window.contentView = nil; window.close() }
    func settle() { root.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.12)); root.layoutSubtreeIfNeeded() }
    func click(_ p: CGPoint, allowEmpty: Bool = false) throws {
        let point = root.convert(p, to: nil)
        guard let target = root.hitTest(root.convert(p, to: root.superview)) else {
            if allowEmpty { return }
            throw StudioError.invalid("热区未命中视图 · \(p)")
        }
        let native = target is NSControl
        if native {
            let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            NSApp.postEvent(up, atStart: true)
        }
        for type in native ? [NSEvent.EventType.leftMouseDown] : [.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            if type == .leftMouseDown { target.mouseDown(with: event) } else { target.mouseUp(with: event) }
        }
        settle()
    }
    settle()
    if let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
        root.cacheDisplay(in: root.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]), let path = ProcessInfo.processInfo.environment["HIT_AREA_SNAPSHOT"] { try data.write(to: URL(fileURLWithPath: path)) }
    }
    settle()
    // 首次选项为“空白”；点击另一卡片的 padding 后，真正插入该卡片。
    try click(CGPoint(x: 1018, y: 200))
    try click(CGPoint(x: 982, y: 722))
    try expect(model.page.name == L("标题", "Title"), "卡片空白边缘点击可选择并插入标题页，实际：\(model.page.name)，页数\(model.project.pages.count)")
    // 与页面库四个入口使用同一真实控件；导入动作替换为计数，避免打开文件面板。
    for (name, icon) in [(L("普通布局", "Layouts"), "rectangle.3.group"), (L("游戏", "Games"), "gamecontroller"),
                         (L("我的模板", "My Templates"), "folder"), (L("从文件导入…", "Import File…"), "square.and.arrow.down")] {
        var clicks = 0
        root.rootView = AnyView(SlideLibrarySidebarButton(title: name, icon: icon) { clicks += 1 }.frame(width: 154, height: 44).frame(width: size.width, height: size.height, alignment: .topLeading))
        settle()
        for point in [CGPoint(x: 2, y: 22), CGPoint(x: 19, y: 22),
                      CGPoint(x: 152, y: 22), CGPoint(x: 77, y: 2)] {
            let before = clicks
            try click(point)
            try expect(clicks == before + 1, "侧栏图标和空白边缘每次仅触发一次：" + name)
        }
    }
    // 换曲面板里的虚线框有两档高度。替换文件面板动作，直接检查边缘、中央以及框外空白。
    for english in [false, true] {
        StudioLanguage.current = english ? .english : .chinese
        for height: CGFloat in [65, 91] {
            var calls = 0
            let target = TrackFileChoice(height: height) { calls += 1 }
            root.rootView = AnyView(target.frame(width: 620, height: height)
                .frame(width: size.width, height: size.height, alignment: .topLeading))
            settle()
            for point in [CGPoint(x: 6, y: 6), CGPoint(x: 614, y: 6),
                          CGPoint(x: 6, y: height-6), CGPoint(x: 614, y: height-6),
                          CGPoint(x: 310, y: height/2)] {
                let before = calls
                try click(point)
                try expect(calls == before + 1, "换曲文件选择区点击一次仅打开一次 · \(point)")
            }
            try click(CGPoint(x: 650, y: height/2), allowEmpty: true)
            try expect(calls == 5, "换曲虚线框外不触发选择文件")
        }
    }
    try expect(!window.isVisible, "回归窗口始终隐藏，不接管前台")
}
