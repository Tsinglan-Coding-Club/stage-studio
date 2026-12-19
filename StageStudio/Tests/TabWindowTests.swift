import AppKit
import SwiftUI

/// 不将窗口置前，不用系统音量、真实设备或用户的文稿、最近列表及工作区设置。
@MainActor func runTabWindowTests() throws {
    let lang = StudioLanguage.current, look = NSApp.appearance
    defer { StudioLanguage.current = lang; NSApp.appearance = look }
    for english in [false, true] {
        StudioLanguage.current = english ? .english : .chinese
        NSApp.appearance = NSAppearance(named: .aqua)
        try tabWindowPass(english)
    }
}

@MainActor private func tabWindowPass(_ english: Bool) throws {
    let out = URL(fileURLWithPath: "tmp/studio/v14/window-" + (english ? "en" : "zh"))
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let editor = try EditorStore.blank()
    try editor.newSparksShow(english: english)
    let pages = editor.project.pages
    editor.silent = true
    editor.selectPage(pages[3].id)
    let tabs = StudioTabs(editor)
    tabs.askAboutDraft = { _ in true }
    tabs.askAboutDocument = { _ in false }
    let size = CGSize(width: 1360, height: 812)
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless,
                          backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let view = NSHostingView(rootView: StudioWindow(tabs: tabs))
    window.contentView = view
    window.setContentSize(size)
    tabs.window = window
    defer { window.contentView = nil; window.close(); tabs.shutdown() }

    func settle(_ seconds: Double = 0.12) {
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
        view.layoutSubtreeIfNeeded()
    }
    func snapshot(_ name: String, _ seconds: Double = 0.14) throws {
        settle(seconds)
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw StudioError.invalid("读取离屏窗口失败") }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { throw StudioError.invalid("生成窗口快照失败") }
        try png.write(to: out.appendingPathComponent(name + ".png"))
        try expect(png.count > 16_000 && !window.isVisible, "标签页离屏绘制有效 · " + name)
    }
    func click(_ x: CGFloat, _ y: CGFloat) throws {
        let p = CGPoint(x: x, y: y)
        let point = view.convert(p, to: nil)
        guard let target = view.hitTest(view.convert(p, to: view.superview)) else { throw StudioError.invalid("找不到标签页点击位置") }
        func mouse(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        if target is NSControl {
            NSApp.postEvent(mouse(.leftMouseUp), atStart: true)
            target.mouseDown(with: mouse(.leftMouseDown))
        } else {
            target.mouseDown(with: mouse(.leftMouseDown))
            target.mouseUp(with: mouse(.leftMouseUp))
        }
        settle()
    }

    try snapshot("editor")
    guard let second = try tabs.newDocument(example: true, english: english) else { throw StudioError.invalid("第二份演出未打开") }
    second.selectPage(second.project.pages[3].id)
    second.openGameTool()
    settle(0.24)
    guard let secondScore = tabs.activeTool else { throw StudioError.invalid("第二份演出没有谱面标签") }
    try expect(!secondScore.dirty && secondScore.editor.toolIsActive && second.activeSheet == nil, "新开乐谱不误报未存修改")
    try click(75, 19)
    try expect(tabs.document === editor && tabs.activeTool == nil && !secondScore.editor.toolIsActive,
               "实际点击第一个标签图标旁边的留白切换到相应文稿")
    editor.openGameTool()
    guard let ownScore = tabs.activeTool else { throw StudioError.invalid("第一份演出没有乐谱标签") }
    try snapshot("score", 1.2)
    _ = editor.setInterfaceTheme(.dark, defaults: nil)
    try snapshot("score-dark", 0.25)
    _ = editor.setInterfaceTheme(.light, defaults: nil)
    settle(0.25)
    try expect(ownScore !== secondScore && tabs.tools.count == 2 && !ownScore.dirty && editor.activeSheet == nil,
               "两个乐谱标签可属于不同文稿且均没有弹窗")
    try expect(StudioTutorials.current(in: tabs.focused) == .score, "拍掌分谱首屏直接指向输入教程")
    try click(166, 119)
    try expect(StudioTutorials.current(in: tabs.focused) == .notation, "工具内手动选择旋律后显示对应教程")
    tabs.activate(editor.documentID)
    tabs.activate(ownScore.id)
    settle()
    try expect(StudioTutorials.current(in: tabs.focused) == .notation, "直接切回标签保留上次手动选择的工作区")
    tabs.activate(editor.documentID)
    editor.openGameTool(0)
    settle()
    try expect(tabs.activeTool === ownScore && StudioTutorials.current(in: tabs.focused) == .score &&
               secondScore.scoreTopic == .score, "再次调用分谱入口定位原草稿，其他乐谱标签不受影响")
    let before = editor.project
    window.setContentSize(CGSize(width: 1080, height: 640))
    try snapshot("score-compact")
    tabs.activate(editor.documentID)
    settle()
    editor.openGameTool(1)
    try snapshot("melody-compact")
    try expect(tabs.activeTool === ownScore && ownScore.editor.scoreTool == 1, "重复打开跳转至原草稿的旋律工具")
    window.setContentSize(size)
    try snapshot("melody")
    tabs.activate(editor.documentID)
    editor.openGameTool(2)
    try snapshot("entry")
    tabs.activate(editor.documentID)
    editor.openGameTool(3)
    try snapshot("parts")
    tabs.activate(editor.documentID)
    settle()
    editor.selectPage(pages[1].id)
    editor.openCaptionTracks()
    let subtitles = tabs.activeTool!
    try snapshot("captions")
    tabs.activate(editor.documentID)
    ProductionTool.mixer.perform(in: editor)
    let mixer = tabs.activeTool!
    try snapshot("mixer")
    tabs.activate(editor.documentID)
    guard let moving = editor.page.layers.first(where: { $0.keyframes.contains { $0.path != nil } }) else {
        throw StudioError.invalid("缺少示例路径")
    }
    editor.selectLayer(moving.id)
    ProductionTool.motionPath.perform(in: editor)
    let path = tabs.activeTool!
    try snapshot("path")
    try expect(tabs.tools.count == 5 && tabs.tools.filter { $0.editor.toolIsActive }.count == 1 &&
               tabs.activeTool?.kind == .path && editor.project == before, "五个常驻工具只允许一个接收操作")
    try expect(tabs.ids.count == 7 && tabs.ids.first == editor.documentID && tabs.ids.last == secondScore.id, "工具标签紧跟所属文稿")
    tabs.activate(secondScore.id)
    try snapshot("tab-switch")
    NotificationCenter.default.post(name: .studioSubmitTool, object: secondScore.editor)
    settle(0.22)
    try expect(tabs.document === second && tabs.activeTool == nil && tabs.tools.count == 4 && tabs.tools.contains(where: { $0 === ownScore }),
               "真实应用通知只提交前台乐谱，不碰后台草稿")
    for tab in [subtitles, mixer, path] {
        tabs.activate(tab.id)
        settle()
        NotificationCenter.default.post(name: .studioSubmitTool, object: tab.editor)
        settle()
        try expect(tabs.activeTool == nil && !tabs.tools.contains(where: { $0 === tab }),
                   "活动工具可以提交并关闭 · " + tab.kind.title)
    }
    try expect(editor.project == before, "未修改的工具应用不会改变文档")
    tabs.activate(ownScore.id)
    settle()
    try expect(!ownScore.dirty && tabs.tools.count == 1, "多轮切换保留原谱且没有初始误报")
    tabs.activate(editor.documentID)
    editor.selectPage(pages[3].id)
    editor.openGameTool()
    settle()
    let prior = editor.project
    NotificationCenter.default.post(name: .studioSubmitTool, object: secondScore.editor)
    settle()
    try expect(tabs.activeTool === ownScore, "其他写谱工具的迟到消息不会提交当前草稿")
    try click(42, 218)
    try click(english ? 204 : 222, 218)
    settle()
    try snapshot("score-input", 0.55)
    func key(_ letter: String, code: UInt16) throws {
        for type in [NSEvent.EventType.keyDown,.keyUp] {
            guard let event = NSEvent.keyEvent(with:type, location:.zero, modifierFlags:[],
                    timestamp:ProcessInfo.processInfo.systemUptime, windowNumber:window.windowNumber,
                    context:nil, characters:letter,charactersIgnoringModifiers:letter,isARepeat:false,keyCode:code)
            else { throw StudioError.invalid("无法生成写谱键盘事件") }
            window.sendEvent(event)
        }
        settle(0.10)
    }
    try key("c", code:8)
    try key("g", code:5)
    try snapshot("score-notes", 1.35)
    // 点进网格与波形，对照同一分谱的起音和鼠标输入位置。
    try click(1302, 273)
    try snapshot("score-grid")
    try expect(StudioTutorials.current(in: tabs.focused) == .grid, "节奏网格有独立教程")
    try click(1292, 119)
    try snapshot("score-range")
    try expect(StudioTutorials.current(in: tabs.focused) == .practice, "选区展开时直接打开选段练习")
    try expect(ownScore.dirty && editor.project == prior, "工具栏选八分音符后键盘连续写入两音，源文稿未变")
    _ = editor.setInterfaceTheme(.dark, defaults:nil)
    settle(0.18)
    try expect(StudioTheme.current == .dark && window.appearance == nil && tabs.activeTool === ownScore && ownScore.dirty,
               "写谱标签保留草稿、跟随应用深色而不覆盖窗口")
    _ = editor.setInterfaceTheme(.system, defaults:nil)
    settle()
    try expect(StudioTheme.current == .system && tabs.activeTool === ownScore, "从写谱切到跟随系统")
    _ = editor.setInterfaceTheme(.light, defaults:nil)
    settle()
    tabs.activate(second.documentID)
    settle()
    tabs.activate(ownScore.id)
    settle()
    try expect(ownScore.dirty && editor.project == prior, "离开写谱、切回时保留输入")
    NotificationCenter.default.post(name:.studioSubmitTool, object:ownScore.editor)
    settle()
    let stored = try editor.page.game!.settings.read(RhythmConfig.self).players[0].phrase[0]
    try expect(stored.count == 6 && stored.prefix(2).map(\.denominator) == [8,8] &&
               stored.prefix(2).map(\.midiPitch) == [60,67] && stored.prefix(2).allSatisfy(\.pitched),
               "本小节首拍拆为八分 C 与 G，按音高显示五线谱")
    try expect(tabs.activeTool == nil && stored.reduce(0){$0+$1.beats} == 4, "应用没有超拍或误改其他文稿")
    editor.undo()
    try expect(editor.project == prior, "一次撤销还原应用前的拍掌分谱")
    editor.selectPage(pages[0].id)
    editor.updatePage { $0.notes += " " }
    try snapshot("documents")
    _ = editor.setInterfaceTheme(.dark, defaults: nil)
    try snapshot("dark")
    _ = editor.setInterfaceTheme(.light, defaults: nil)
    editor.startRehearsal()
    settle(0.35)
    try expect(editor.player?.mode == .show && !tabs.canNavigate && window.appearance == nil, "真实标签窗口放映无窗口级深色覆盖")
    editor.endPlayback()
    try snapshot("after-show")
    try expect(window.appearance == nil && StudioTheme.current == .light && tabs.selectedID == editor.documentID &&
               tabs.documents.count == 2 && editor.dirty, "退出后保留浅色设置、文稿和前台标签")
    try expect(!window.isVisible && tabs.canNavigate, "离屏联调未显示在用户桌面")
}
