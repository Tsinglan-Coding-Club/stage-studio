import AppKit

/// 使用离屏 NSWindow、真实 TextKit/撤销管理器及 NSTextInputClient 协议；不读取剪贴板或用户文稿。
func runInlineTextTests() throws {
    _ = NSApplication.shared
    let editor = try EditorStore.blank()
    var layer = StageLayer(kind: .text, name: "文字", transform: StageTransform(x: 900, y: 400, width: 720, height: 250, rotation: 27), text: "主音😀归来\n舞台", fontSize: 60, bold: false)
    layer.textDetails = TextDetails(anchor: .middle, autoHeight: false)
    editor.addLayer(layer)
    editor.editText(layer.id, selectAll: true)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { editor.finishInlineText(); window.close() }
    let root = InlineTextTestRoot(frame: NSRect(x: 0, y: 0, width: 1400, height: 900))
    window.contentView = root
    let host = SlideTextHost(model: editor, item: layer)
    root.addSubview(host)
    host.position(item: layer, pose: layer.transform, scale: 0.65, origin: CGPoint(x: 60, y: 80))
    let input = host.input
    editor.inlineView = input
    input.focus(editor.inlineText!, pose: layer.transform)
    try expect(window.firstResponder === input, "原生文本编辑器取得 first responder")
    try expect(input.selectedRange() == NSRange(location: 0, length: layer.text.utf16.count), "选中全部文字按 UTF-16 包含表情")
    let corner = CanvasGeometry.world(CGPoint(x: -360, y: -125), in: layer.transform)
    let actualCorner = host.convert(CGPoint.zero, to: root)
    try expect(hypot(actualCorner.x-(60+corner.x*0.65), actualCorner.y-(80+corner.y*0.65)) < 0.01, "旋转缩放文本框原点保持舞台位置")
    let testPoint = CGPoint(x: 200, y: 80)
    let screenPoint = host.convert(testPoint, to: root)
    let expectedOffset = CanvasGeometry.rotate(CGPoint(x: testPoint.x*0.65, y: testPoint.y*0.65), degrees: layer.transform.rotation)
    try expect(hypot(screenPoint.x-actualCorner.x-expectedOffset.x, screenPoint.y-actualCorner.y-expectedOffset.y) < 0.01, "旋转缩放方向与舞台渲染一致")

    input.insertText("排练😀\n第二行", replacementRange: input.selectedRange())
    try expect(editor.layer?.text == "排练😀\n第二行", "原生输入即时持久到模型")
    input.breakUndoCoalescing()
    input.undoManager?.undo()
    try expect(input.string == layer.text && editor.layer?.text == layer.text, "原生输入撤销同时还原模型")
    input.undoManager?.redo()
    try expect(editor.layer?.text == "排练😀\n第二行", "原生输入重做同时更新模型")
    input.setSelectedRange(NSRange(location: 0, length: 2))
    input.apply { $0.bold = true; $0.color = "#65D9CC"; $0.tracking = 3 }
    try expect(input.selectedRange() == NSRange(location: 0, length: 2), "右侧字符格式操作保留范围")
    let formatted = StageTextLayout.format(input.textStorage!.attributes(at: 0, effectiveRange: nil), fallback: layer.characterFormat)
    try expect(formatted.bold && formatted.color == "#65D9CC" && formatted.tracking == 3, "只格式化选中字符")
    input.breakUndoCoalescing()
    input.undoManager?.undo()
    let undone = StageTextLayout.format(input.textStorage!.attributes(at: 0, effectiveRange: nil), fallback: layer.characterFormat)
    try expect(!undone.bold && undone.color == "#FFFFFF", "原生字符样式撤销还原字体与颜色")
    input.undoManager?.redo()
    input.setSelectedRange(NSRange(location: input.string.utf16.count, length: 0))
    input.apply { $0.italic = true }
    input.insertText("尾", replacementRange: input.selectedRange())
    try expect(StageTextLayout.format(input.textStorage!.attributes(at: input.string.utf16.count-1, effectiveRange: nil), fallback: layer.characterFormat).italic, "空选区样式作用于后续输入")

    // 模拟中文输入法预编辑：候选内容不能提前写入文稿，提交后保留最终汉字。
    let beforeMarked = editor.layer!.text
    input.setSelectedRange(NSRange(location: input.string.utf16.count, length: 0))
    input.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    try expect(input.hasMarkedText() && editor.layer?.text == beforeMarked, "输入法预编辑不写入文稿")
    var external = editor.layer!
    external.alignment = .right
    input.sync(external, width: 720, height: 250)
    try expect(input.hasMarkedText() && input.string.hasSuffix("zhong"), "属性同步不覆盖输入法预编辑")
    input.insertText("中", replacementRange: input.markedRange())
    try expect(!input.hasMarkedText() && editor.layer?.text == beforeMarked+"中", "输入法选词一次提交最终汉字")

    func key(_ code: UInt16, _ chars: String, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                         characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
    }
    input.setSelectedRange(NSRange(location: input.string.utf16.count, length: 0))
    input.keyDown(with: key(36, "\r"))
    try expect(input.string.hasSuffix("\n") && editor.inlineText != nil, "Return 换行并继续编辑")
    let finalText = input.string
    let delegate = StudioApplication(editor)
    let menu = delegate.makeMenuBar()
    guard let preview = menu.item(withTitle:"演出")?.submenu?.item(withTitle:"预览本页") else {
        throw StudioError.invalid("未注册预览快捷键")
    }
    try expect(!delegate.validateMenuItem(preview) && preview.keyEquivalent == "\r", "真实菜单在画布编辑期间把 ⌘Return 让给文本系统")
    input.keyDown(with: key(36, "\r", flags: .command))
    try expect(editor.inlineText == nil && editor.layer?.text == finalText && window.firstResponder !== input, "Command Return 提交并移交焦点")
    try expect(delegate.validateMenuItem(preview) && editor.player == nil, "文字提交后才重新允许菜单预览")
    editor.undo()
    try expect(editor.layer?.text == layer.text, "完整文字编辑会话只占一次文稿撤销")
    editor.redo()
    try expect(editor.layer?.text == finalText, "文稿重做还原完整会话")

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("inline-text-tests-"+UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("文字.stageshow")
    try editor.save(to: file)
    let reopened = try EditorStore.blank(); try reopened.open(file)
    try expect(reopened.page.layers == editor.page.layers, "工程包保存重开保留混合格式、UTF-16 文本和旋转位置")
    let restored = StageTextLayout.attributed(reopened.page.layers[0])
    try expect(restored.string == finalText && reopened.page.layers[0].textDetails?.valid(for: finalText) != false, "持久化字符范围有效")
    // 新会话用旋转舞台坐标定位插入点；本机按键命令不依赖系统剪贴板。
    reopened.editText(layer.id, point: CGPoint(x: layer.transform.x, y: layer.transform.y))
    let second = SlideTextHost(model: reopened, item: reopened.layer!)
    root.addSubview(second)
    second.position(item: reopened.layer!, pose: reopened.layer!.transform, scale: 1.25, origin: CGPoint(x: 25, y: 30))
    reopened.inlineView = second.input
    second.input.focus(reopened.inlineText!, pose: reopened.layer!.transform)
    try expect(window.firstResponder === second.input && second.input.selectedRange().length == 0, "旋转画布点选文字定位插入点")
    second.input.setSelectedRange(NSRange(location: 0, length: 2))
    let beforeBold = StageTextLayout.format(second.input.textStorage!.attributes(at: 0, effectiveRange: nil), fallback: layer.characterFormat).bold
    second.input.keyDown(with: key(11, "b", flags: .command))
    try expect(StageTextLayout.format(second.input.textStorage!.attributes(at: 0, effectiveRange: nil), fallback: layer.characterFormat).bold != beforeBold,
               "Command B 通过原生按键路由格式化选区")
    second.input.setSelectedRange(NSRange(location: second.input.string.utf16.count, length: 0))
    second.input.setMarkedText("候选", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    let markedPreview = second.input.string
    reopened.finishInlineText()
    try expect(reopened.layer?.text == markedPreview && !second.input.hasMarkedText(), "外部保存或切页结束编辑时提交尚未确认的原生候选")
    try expect(window.firstResponder !== second.input, "结束输入法编辑移交 first responder")

    var normal = layer.characterFormat
    normal.italic = false
    var zeroOblique = StageTextLayout.attributes(normal, layer: layer)
    zeroOblique[.obliqueness] = 0.0
    try expect(!StageTextLayout.format(zeroOblique, fallback: normal).italic, "零倾斜度不误判为斜体")

}

private final class InlineTextTestRoot: NSView { override var isFlipped: Bool { true }; override var acceptsFirstResponder: Bool { true } }
