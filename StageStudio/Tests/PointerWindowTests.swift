import AppKit
import SwiftUI

/// 将示例页装进完整编辑器，用实际视图树的 hitTest 分发事件，避免只验证坐标函数。
@MainActor func runPointerWindowTests() throws {
    let out = URL(fileURLWithPath: "tmp/studio/screens", isDirectory: true)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let editor = try EditorStore.example()
    editor.silent = true
    editor.selectPage(editor.project.pages[1].id)
    guard let title = editor.page.layers.first(where: { $0.text == "琴声从哪里来？" }) else {
        throw StudioError.invalid("找不到示例页主标题。")
    }
    let pose = title.transform, size = CGSize(width: 1440, height: 865)
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless,
                          backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let root = NSHostingView(rootView: StudioRoot(model: editor).frame(width: size.width, height: size.height))
    window.contentView = root
    window.makeKeyAndOrderFront(nil)
    defer {
        editor.finishInlineText(cancel: true)
        window.contentView = nil
        window.close()
    }
    func settle(_ delay: TimeInterval = 0.055) {
        root.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(delay))
        root.layoutSubtreeIfNeeded()
    }
    func findCanvas(_ view: NSView) -> StageCanvasView? {
        if let canvas = view as? StageCanvasView, canvas.canvas.interactive { return canvas }
        return view.subviews.lazy.compactMap { findCanvas($0) }.first
    }
    settle(0.12)
    guard let canvas = findCanvas(root) else { throw StudioError.invalid("在完整窗口里找不到编辑画布。") }
    let before = editor.state, beforeInfo = editor.info
    let scale = canvas.bounds.width/2560
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        let p = CanvasGeometry.world(CGPoint(x: x, y: y), in: pose)
        return CGPoint(x: p.x*scale, y: p.y*scale)
    }
    func event(_ type: NSEvent.EventType, _ p: CGPoint, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: canvas.convert(p, to: nil), modifierFlags: flags,
                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                          context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    }
    func recipient(_ p: CGPoint) -> NSView? {
        root.hitTest(canvas.convert(p, to: root.superview))
    }
    func hover(_ p: CGPoint, _ expected: StudioPointer) throws {
        canvas.cursorUpdate(with: event(.mouseMoved, p))
        canvas.mouseMoved(with: event(.mouseMoved, p))
        try expect(canvas.displayedPointer == expected, "完整编辑器的指针应为 \(expected)，实际 \(String(describing: canvas.displayedPointer))")
    }
    let text = point(-pose.width/2+240, -10)
    let padding = point(pose.width/2-80, -10)
    let edge = point(pose.width*0.29, -pose.height/2+1.5/scale)
    let corner = point(pose.width/2, -pose.height/2)
    let grip = point(pose.width/2, 0)
    let rotation = point(0, -pose.height/2-24/scale)
    try expect(recipient(text) === canvas, "未选中文字位置确实由画布接收，非透明遮罩")
    try hover(text, .text)
    let entryHint = canvas.toolTip
    try expect(entryHint?.contains("插入点") == true && editor.state == before && editor.inlineText == nil,
               "悬停只显示提示，不改变选择和文稿")
    let snapshots = ProcessInfo.processInfo.environment["STUDIO_POINTER_PREVIEWS"] == "1"
    func snapshot(_ name: String, _ location: CGPoint) throws {
        guard snapshots, let cursor = canvas.displayedPointer?.cursor,
              let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds) else { return }
        canvas.cacheDisplay(in: canvas.bounds, to: rep)
        let source = NSImage(size: canvas.bounds.size); source.addRepresentation(rep)
        let preview = NSImage(size: canvas.bounds.size)
        preview.lockFocusFlipped(true)
        source.draw(in: canvas.bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        // 离屏窗口没有系统鼠标。叠加该位置实时解析的 NSCursor 图像，放大以便阅读。
        let zoom: CGFloat = 1.5
        let area = CGRect(x: location.x-cursor.hotSpot.x*zoom, y: location.y-cursor.hotSpot.y*zoom,
                          width: cursor.image.size.width*zoom, height: cursor.image.size.height*zoom)
        cursor.image.draw(in: area, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        preview.unlockFocus()
        guard let data = preview.tiffRepresentation, let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
        else { throw StudioError.invalid("无法生成鼠标操作示意。") }
        try png.write(to: out.appendingPathComponent("hover-"+name+".png"))
    }
    try snapshot("text", text)
    guard let receiver = recipient(text) as? StageCanvasView else { throw StudioError.invalid("画布被遮挡") }
    receiver.mouseDown(with: event(.leftMouseDown, text))
    receiver.mouseUp(with: event(.leftMouseUp, text))
    // The native text view is installed from a SwiftUI update. Wait for the
    // responder handoff itself so optimized builds do not race a fixed delay.
    let editDeadline = Date().addingTimeInterval(0.8)
    while Date() < editDeadline {
        settle(0.02)
        if let input = editor.inlineView, window.firstResponder === input { break }
    }
    guard let input = editor.inlineView else { throw StudioError.invalid("在示例标题上单击未进入编辑。") }
    if window.firstResponder !== input { _ = window.makeFirstResponder(input) }
    try expect(window.firstResponder === input && editor.layerID == title.id && input.selectedRange().length == 0,
               "完整 SwiftUI 窗口中点按一次可在原位编辑标题")
    try expect(recipient(text) === input && recipient(padding) === input, "输入中的文字和空白可用原生文本视图拖选")
    try expect(recipient(edge) === canvas && recipient(grip) === canvas && recipient(corner) === canvas,
               "嵌入文字及外层安全区不会截断手柄和窄边")
    try hover(edge, .move)
    try snapshot("move", edge)
    try hover(grip, .resizeHorizontal)
    try snapshot("width", grip)
    try hover(corner, .resizeNESW)
    try snapshot("corner", corner)
    try hover(rotation, .rotate)
    try snapshot("rotate", rotation)
    let range = input.selectedRange()
    input.cursorUpdate(with: event(.mouseMoved, text))
    try expect(canvas.displayedPointer == .text && input.selectedRange() == range && window.firstResponder === input,
               "经过手柄回到原生内区后继续选字，插入点不跳动")
    guard let resize = recipient(grip) as? StageCanvasView else { throw StudioError.invalid("原生子视图挡住宽度手柄") }
    resize.mouseDown(with: event(.leftMouseDown, grip))
    let end = CGPoint(x: grip.x+27, y: grip.y)
    resize.mouseDragged(with: event(.leftMouseDragged, end))
    settle()
    try expect(editor.pointerHint.text?.contains("宽") == true && editor.info == beforeInfo, "拖动状态栏显示即时宽高且不覆盖文稿提示")
    resize.mouseUp(with: event(.leftMouseUp, end))
    settle()
    try expect(editor.layer!.transform.width > pose.width+80 && editor.inlineText == nil,
               "原生文字编辑中可直接拉伸，放开后提交尺寸")
    editor.undo(); settle()
    try expect(editor.layer == title && editor.inlineText == nil, "手柄调整可一步撤销并保留原文")
    try hover(rotation, .rotate)
    canvas.mouseExited(with: event(.mouseMoved, .init(x: -1, y: -1)))
    settle()
    try expect(canvas.displayedPointer == nil && editor.pointerHint.text == nil && editor.info.contains("已撤销"),
               "离开画布还原原有操作记录")
    try expect(editor.project == before.project, "检查结束后文稿未改变")
}
