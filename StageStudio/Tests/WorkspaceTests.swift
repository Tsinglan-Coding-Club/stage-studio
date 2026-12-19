import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor func runWorkspaceTests() throws {
    for size in [CGSize(width: 1080, height: 640), CGSize(width: 1100, height: 680),
                 CGSize(width: 1280, height: 770), CGSize(width: 1440, height: 880), CGSize(width: 1680, height: 980)] {
        let layout = EditorLayout(size: size)
        let available = size.width - layout.navigatorWidth - layout.inspectorWidth - 2
        try expect(available >= 600 && layout.trackHeight(nil) <= layout.maxTrackHeight, "编辑区在 \(size) 保留舞台空间")
        try expect(layout.trackHeight(10000) == layout.maxTrackHeight && layout.trackHeight(8) == 122, "时间轴拖动限制在可用范围内")
        for zoom in [0.5, 1, 1.4, 3] {
            let viewport = StageViewport(size: CGSize(width: available, height: 275), zoom: zoom, margin: 18)
            let point = viewport.designPoint(CGPoint(x: viewport.width * 0.375, y: viewport.height * 0.75))
            try expect(abs(point.x - 960) < 1e-8 && abs(point.y - 600) < 1e-8, "落点按真实舞台坐标换算，不受面板与缩放影响")
            try expect(abs(viewport.width / viewport.height - 3.2) < 1e-8, "编辑画布固定 32∶10")
        }
    }
    try expect(StageViewport.zoomLevel(0.01) == 0.5 && StageViewport.zoomLevel(4.4) == 3, "缩放上下限")
    try expect(StageViewport.zoomLevel(0.999999) == 1, "缩放回适合窗口不残留浮点误差")

    let editor = try EditorStore.blank()
    let size = CGSize(width: 1100, height: 680)
    let view = NSHostingView(rootView: StudioRoot(model: editor).frame(width: size.width, height: size.height))
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .titled, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    defer { editor.finishDirectEditing(); window.contentView = nil; window.close() }
    func settle() {
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        view.layoutSubtreeIfNeeded()
    }
    func stage(in parent: NSView) -> StageCanvasView? {
        if let canvas = parent as? StageCanvasView, canvas.canvas.interactive { return canvas }
        return parent.subviews.lazy.compactMap { stage(in: $0) }.first
    }
    settle()
    guard let initial = stage(in: view) else { throw StudioError.invalid("编辑区没有安装可操作的舞台画布。") }
    let width = initial.bounds.width
    try expect(width > 560 && width < 650, "小窗口完整保留导航、检查器和画布")
    editor.insertText()
    settle()
    guard let input = editor.inlineView else { throw StudioError.invalid("插入文字没有打开画布编辑器。") }
    // 隐藏窗口没有系统显示轮询。先绘制 NSHostingView，再等待画布异步交接焦点。
    if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: rep) }
    let deadline = Date().addingTimeInterval(1)
    while window.firstResponder !== input && Date() < deadline { settle() }
    try expect(window.firstResponder === input && input.isDescendant(of: initial), "插入后焦点直接进入舞台中的 NSTextView")
    input.insertText("灯光渐暗，第一幕开始。", replacementRange: input.selectedRange())
    editor.showNavigator = false
    editor.showInspector = false
    editor.showNotes = false
    editor.showTimeline = false
    settle()
    try expect((stage(in: view)?.bounds.width ?? 0) > width + 340, "收起面板让出舞台宽度")
    try expect(editor.inlineView === input && editor.layer?.text == "灯光渐暗，第一幕开始。", "收起面板不中断内联编辑或丢失文字")
    editor.showPageBrowser = true
    settle()
    try expect(editor.inlineText == nil && stage(in: view) == nil, "进入浏览器前提交文字并释放舞台")
    editor.showPageBrowser = false
    settle()
    try expect(editor.layer?.text == "灯光渐暗，第一幕开始。" && stage(in: view) != nil, "回到同页保留选中的文字图层")
    editor.undo()
    try expect(editor.page.layers.isEmpty, "插入并编辑文字只产生一次文稿撤销")
    editor.redo()
    try expect(editor.layer?.text == "灯光渐暗，第一幕开始。", "重做恢复已提交的画布文字")

    let source = editor.pageID
    let files = [StudioResources.artwork("prologue"), StudioResources.artwork("overture")]
    let providers = files.enumerated().map { index, file in
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { completion in
            // 让第二个提供方先完成，确认图层顺序仍与拖入顺序一致。
            DispatchQueue.main.asyncAfter(deadline: .now() + (index == 0 ? 0.05 : 0)) {
                completion(file.dataRepresentation, nil)
            }
            return nil
        }
        return provider
    }
    let dropPoint = CGPoint(x: 1910, y: 210)
    try expect(StageFileDrop.accept(providers, at: dropPoint, model: editor), "接收多个文件提供方")
    editor.appendPage(StagePage(name: "另一个场景"))
    let afterDrop = Date().addingTimeInterval(3)
    while editor.project.pages.first?.layers.count != 3 && Date() < afterDrop { settle() }
    let inserted = editor.project.pages.first(where: { $0.id == source })?.layers.filter { $0.kind == .image } ?? []
    try expect(inserted.count == 2 && editor.page.layers.isEmpty, "异步拖入完成后只改原页面")
    let names = inserted.compactMap { layer in editor.project.assets.first { $0.id == layer.assetID }?.name }
    try expect(names == files.map(\.lastPathComponent), "提供方回调乱序时保留原始文件顺序")
    try expect(inserted.allSatisfy { $0.transform.x == dropPoint.x && $0.transform.y == dropPoint.y }, "多文件使用画布实际落点")
    try verifyTimelineGestures()
}

@MainActor private func verifyTimelineGestures() throws {
    let key = LayerKeyframe(time: 2, transform: .init())
    let layer = StageLayer(kind: .text, name: "字幕", start: 3, duration: 8, keyframes: [key])
    var changes: [(StageLayer, Bool)] = []
    var seeks: [Double] = []
    let timeline = LayerTimeline(page: StagePage(layers: [layer]), selection: layer.id, time: 5,
                                 durations: [:], select: { _ in }, seek: { seeks.append($0) },
                                 update: { changes.append(($0, $1)) }, toggleKeyframe: { _ in })
    let size = CGSize(width: 900, height: 250)
    let view = NSHostingView(rootView: timeline.frame(width: size.width, height: size.height))
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    defer { window.contentView = nil; window.close() }
    view.layoutSubtreeIfNeeded()
    func findTimeline(in parent: NSView) -> NSView? {
        if let scroll = parent as? NSScrollView, let doc = scroll.documentView, doc.frame.width > size.width { return doc }
        return parent.subviews.lazy.compactMap { findTimeline(in: $0) }.first
    }
    guard let document = findTimeline(in: view) else { throw StudioError.invalid("无法定位时间轴滚动文档。") }
    func event(_ type: NSEvent.EventType, at seconds: Double, rowY: CGFloat) throws -> NSEvent {
        let x = TimelineEditing.labelWidth + seconds * TimelineEditing.initialScale
        let point = CGPoint(x: x, y: TimelineEditing.rulerHeight + rowY)
        guard let click = NSEvent.mouseEvent(with: type, location: document.convert(point, to: nil), modifierFlags: [],
                                             timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                             eventNumber: 1, clickCount: 1, pressure: 1) else {
            throw StudioError.invalid("无法产生离屏鼠标事件。")
        }
        return click
    }
    document.mouseDown(with: try event(.leftMouseDown, at: 5, rowY: 29))
    document.mouseDragged(with: try event(.leftMouseDragged, at: 5.5, rowY: 29))
    document.mouseUp(with: try event(.leftMouseUp, at: 5.5, rowY: 29))
    try expect(changes.map(\.1) == [false, true], "时间轴手势连续预览后只提交一次")
    try expect(changes.last?.0.keyframes.first?.time == 2.5 && seeks.last == 5.5, "拖动关键帧保留图层入点和播放头的关系")
    document.mouseDown(with: try event(.leftMouseDown, at: 12, rowY: 12))
    document.mouseDragged(with: try event(.leftMouseDragged, at: 12.5, rowY: 12))
    document.mouseUp(with: try event(.leftMouseUp, at: 12.5, rowY: 12))
    try expect(seeks.last == 12.5 && changes.count == 2, "拖动轨道空白只定位播放头，不改图层")

    // 从完整文稿的菜单撤销，随后送入到达较晚的拖动和松手事件。
    let editor = try EditorStore.blank()
    editor.addLayer(layer)
    let connected = LayerTimeline(page: editor.page, selection: layer.id, time: 5, durations: [:],
                                  select: { editor.selectLayer($0) }, seek: { editor.playhead = $0 },
                                  update: { editor.updateLayer($0, final: $1) }, toggleKeyframe: editor.toggleKeyframe,
                                  editor: editor)
    view.rootView = connected.frame(width: size.width, height: size.height)
    view.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    guard let live = findTimeline(in: view) else { throw StudioError.invalid("未找到绑定文稿的时间轴。") }
    func mouse(_ type: NSEvent.EventType, _ seconds: Double) -> NSEvent {
        let p = CGPoint(x: TimelineEditing.labelWidth + seconds * TimelineEditing.initialScale, y: TimelineEditing.rulerHeight+12)
        return NSEvent.mouseEvent(with: type, location: live.convert(p, to: nil), modifierFlags: [],
                                  timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 2,
                                  clickCount: 1, pressure: 1)!
    }
    live.mouseDown(with: mouse(.leftMouseDown, 7))
    live.mouseDragged(with: mouse(.leftMouseDragged, 8))
    try expect(editor.layer?.start == 4 && editor.activeGestureID != nil, "片段开始时间随拖动实时更新")
    editor.undo()
    live.mouseDragged(with: mouse(.leftMouseDragged, 9))
    live.mouseUp(with: mouse(.leftMouseUp, 9))
    try expect(editor.layer == layer && editor.redoTitle != nil, "撤销后的迟到手势不复写片段")
    live.mouseDown(with: mouse(.leftMouseDown, 7))
    live.mouseDragged(with: mouse(.leftMouseDragged, 8))
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
    live.mouseUp(with: mouse(.leftMouseUp, 8))
    try expect(editor.layer == layer && editor.activeGestureID == nil && editor.redoTitle != nil,
               "时间轴失焦撤回预览，保留原有重做链")
}
