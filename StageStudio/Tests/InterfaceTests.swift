import AppKit
import SwiftUI

@MainActor func runInterfaceTests() throws { try checkStudioInterface(english: false) }
@MainActor func runEnglishInterfaceTests() throws { try checkStudioInterface(english: true) }

@MainActor private func checkStudioInterface(english: Bool) throws {
    let previous = StudioLanguage.current
    defer { StudioLanguage.current = previous }
    StudioLanguage.current = english ? .english : .chinese
    let out = URL(fileURLWithPath: english ? "tmp/studio/screens-en" : "tmp/studio/screens", isDirectory: true)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    func render<V: View>(_ root: V, _ name: String, _ w: Int = 1440, _ h: Int = 880,
                         interact: ((NSWindow) throws -> Void)? = nil) throws {
        try autoreleasepool {
            let size = CGSize(width: w, height: h)
            let view = NSHostingView(rootView: root.frame(width: size.width, height: size.height).environment(\.locale, StudioLanguage.current.locale).preferredColorScheme(name.hasPrefix("console") ? .dark : .light))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.contentView = nil; window.close() }
            window.appearance = NSAppearance(named: name.hasPrefix("console") ? .darkAqua : .aqua)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            let delay = name=="score-1" || name=="score-0" ? 1.5:0.10
            RunLoop.main.run(until: Date().addingTimeInterval(delay))
            if let interact {
                try interact(window)
                RunLoop.main.run(until: Date().addingTimeInterval(0.06))
                view.layoutSubtreeIfNeeded()
            }
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw StudioError.invalid("无法捕获“\(name)”视图。") }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else { throw StudioError.invalid("渲染“\(name)”失败。") }
            try png.write(to: out.appendingPathComponent(name + ".png"))
            try expect(png.count > 12_000 && rep.pixelsWide >= w && rep.pixelsHigh >= h, "\(name) 尺寸和非空渲染")
        }
    }
    let editor = try EditorStore.example(english: english)
    try render(StudioRoot(model: editor), "editor")
    try render(StudioRoot(model: editor), "compact", 1080, 640)
    editor.selectPage(editor.project.pages[1].id)
    try render(StudioRoot(model: editor), "inspector", 1440, 880)
    try render(StudioSheet(model: editor, item: .transitionGallery).studioPanel(), "transitions", 860, 446)
    try render(StudioSheet(model: editor, item: .transitionGallery).studioPanel(), "transitions-small", 860, 370)
    editor.studioUI.selectedSlides = Set(editor.project.pages.map(\.id))
    try render(StudioSheet(model: editor, item: .transitionBatch).studioPanel(), "batch", 688, 544)
    editor.studioUI.selectedSlides = []
    try render(StudioSheet(model: editor, item: .commands).studioPanel(), "commands", 620, 490)
    try render(StudioSheet(model: editor, item: .shortcuts).studioPanel(), "shortcuts", 660, 600)
    try render(PageBrowser(model: editor), "browser", 1120, 680)
    editor.selectLayer(editor.page.layers[2].id)
    try render(StudioRoot(model: editor), "text", 1280, 770)
    try render(StudioRoot(model: editor), "inline-text", 1440, 865) { window in
        @MainActor func visibleCanvas(_ root: NSView) -> StageCanvasView? {
            if let view = root as? StageCanvasView, view.canvas.interactive { return view }
            for subview in root.subviews { if let canvas = visibleCanvas(subview) { return canvas } }
            return nil
        }
        guard let canvas = visibleCanvas(window.contentView!), let pose = editor.layer?.transform else {
            throw StudioError.invalid("完整窗口中未找到可操作的舞台画布")
        }
        let scale = min(canvas.bounds.width / 2560, canvas.bounds.height / 800)
        let point = NSPoint(x: canvas.bounds.midX + (pose.x - 1280)*scale, y: canvas.bounds.midY + (pose.y - 400)*scale)
        guard let event = NSEvent.mouseEvent(with: .leftMouseDown, location: canvas.convert(point, to: nil),
                                            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 2, pressure: 1) else {
            throw StudioError.invalid("无法生成画布双击事件")
        }
        canvas.mouseDown(with: event)
        // Inline text creation is dispatched through SwiftUI/AppKit. Give the
        // hidden-window test a bounded event-loop wait instead of assuming a
        // fixed delay, which is too short for optimized builds on a busy host.
        let deadline = Date().addingTimeInterval(0.8)
        while Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            if let text = editor.inlineView, window.firstResponder === text { break }
        }
        guard let text = editor.inlineView else { throw StudioError.invalid("双击字幕未进入内联编辑") }
        try expect(window.firstResponder === text && text.isDescendant(of: canvas) && window.attachedSheet == nil,
                   "双击字幕在原画布取得原生焦点，整个窗口没有弹窗")
        let original = text.string as NSString
        let part = original.range(of:english ? "Who" : "琴声")
        try expect(part.location != NSNotFound, "画布读入示例文字")
        text.setSelectedRange(part)
        text.insertText(english ? "What" : "乐声", replacementRange: part)
        try expect(editor.layer?.text == (english ? "What’s playing?" : "乐声从哪里来？") && editor.activeSheet == nil,
                   "选区输入即时同步给当前图层，不跳到其他工具")
        text.setSelectedRange(part)
    }
    editor.finishInlineText(cancel:true)
    try expect(editor.layer?.text == (english ? "Who’s playing?" : "琴声从哪里来？"), "完整窗口放弃编辑保留原文")
    editor.selectPage(editor.project.pages[3].id)
    editor.hub = ControllerHub(defaults:nil)
    editor.silent = true
    try render(StudioRoot(model: editor), "game")
    try render(SlideLibrary(model:editor, startInGames:true), "picker", 1010, 640)
    editor.enterGame()
    try render(StudioRoot(model:editor), "game-workspace", 1480, 890)
    try render(StudioRoot(model:editor), "game-workspace-compact", 1080, 640)
    editor.scrubSimulation(event:"hit",time:0.25)
    try render(StudioRoot(model:editor), "trajectory", 1480, 890)
    editor.leaveGame()
    try render(StudioSheet(model: editor, item: .preferences).studioPanel(), "devices", 832, 540)
    editor.refreshPreflight()
    try render(StudioSheet(model: editor, item: .check).studioPanel(), "check", 748, 510)
    try render(ResourceBrowser(model:editor).studioPanel(), "assets", 1030, 640)
    try expect(HelpChapter.load().count>=10 && HelpChapter.load().contains(where:{$0.matches(english ? "reconnect" : "重连")}),"手册随包离线检索")
    try render(HelpManual().studioPanel(),"guide",840,604)
    if let layer = editor.page.musicLayer {
        try render(TrackReplacementEditor(model:editor, layerID:layer.id).studioPanel(), "music", 1040, 660)
        if let url = layer.assetID.flatMap(editor.assets.url) {
            for index in 0...3 {
                let config = EnsembleTemplate.makeScore(relay:index==2)
                let view = ScoreEditor(config:config,musicURL:url,initialWorkspace:index,tryExcerpt:{_ in},
                                       musicTitle:layer.name,changeMusic:{},onApply:{_ in})
                try render(view.studioPanel(), "score-\(index)",index == 3 ? 940:1180,index == 3 ? 520:752)
            }
        }
    }
    editor.stopSimulation()
    var time = 100.0
    let transport = SilentTransport(clock: { time })
    let player = try ShowPlayer(project: editor.project, assets: editor.assets, start: editor.pageID, mode: .show, silent: true, automated: false, factory: { transport }, clock: {time})
    editor.player = player
    time += 0.8; player.press(player: 0, hostTime: time); player.tick()
    time += 3.0; player.tick()
    try render(StudioRoot(model: editor), "console", 1380, 830)
    try render(StudioRoot(model: editor), "console-compact", 1080, 640)
    // 通过相同分谱喂入可重复的演奏，在第 21 小节检查台上谱面与控制台读数。
    let config = try editor.page.game!.settings.read(RhythmConfig.self)
    let reference = try RhythmEngine(config:config, duration:101)
    reference.press(player:0,at:0.8)
    let beat = reference.tempoMap.beat(atTime:reference.snapshot.formalStart!)
    let capture = reference.tempoMap.time(atBeat: beat + 81.2)
    var presses = [(time: Double, player: Int)]()
    for (i, track) in reference.snapshot.players.enumerated() {
        for (n, target) in track.targets.filter(\.requiresAttack).enumerated() where target.time < capture {
            if n % (6+i) != 3 || target.beat >= beat+76 { presses.append((target.time,i)) }
        }
    }
    for press in presses.sorted(by:{ $0.time < $1.time }) {
        time = 100+press.time
        player.press(player:press.player, hostTime:time)
        player.tick()
    }
    time = 100+capture+PlaybackInputQueue.reorderWindow
    player.tick()
    try expect(player.presentation?.positionLabel?.contains(english ? "Round bar 21" : "第 21 小节") == true && player.flow.outcome == nil,
               "演出中途三人分谱与控制台位置同步")
    try expect(player.log?.rejected == 0 && player.log?.accepted == presses.count+1, "控制台截图逐个发送按时间排序的输入并核对总数")
    try render(StudioRoot(model:editor), "console-playing", 1480, 885)
    editor.endPlayback()
    for (i, page) in editor.project.pages.enumerated() {
        let frame = editor.assets.editFrame(page)
        let image = StageRenderer.image(frame, width: 1920)
        let png = image.representations.compactMap { $0 as? NSBitmapImageRep }.first?.representation(using: .png, properties: [:])
        try png?.write(to: out.appendingPathComponent("page-\(i+1).png"))
        try expect((png?.count ?? 0) > 25_000, "示例舞台帧 \(i+1)")
    }
}
