import AppKit

struct CanvasTextRequest: Equatable {
    let id: UUID
    let point: CGPoint?
    let selectAll: Bool
}
struct TextSelection: Equatable {
    var id: UUID
    var range: NSRange
    var format: CharacterFormat
}

/// 画布嵌入原生文本系统。坐标缩放交给父视图，中文输入法、换行和字距始终按原始舞台尺寸排版。
final class SlideTextHost: NSView {
    let input: SlideTextView
    override var isFlipped: Bool { true }
    init(model: EditorStore, item: StageLayer) {
        input = SlideTextView(model: model, item: item)
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(input)
    }
    required init?(coder: NSCoder) { nil }
    func position(item: StageLayer, pose: StageTransform, scale: CGFloat, origin: CGPoint) {
        let corner = CanvasGeometry.world(CGPoint(x: -pose.width/2, y: -pose.height/2), in: pose)
        // frameRotation 的正向随父视图翻转。原点是旋转后的文本框左上角。
        frameRotation = 0
        frame = NSRect(x: origin.x + corner.x*scale, y: origin.y + corner.y*scale,
                       width: pose.width*scale, height: pose.height*scale)
        bounds = NSRect(x: 0, y: 0, width: pose.width, height: pose.height)
        frameRotation = pose.rotation
        input.sync(item, width: pose.width, height: pose.height)
        alphaValue = max(0.3, pose.opacity)
    }
}

final class SlideTextView: NSTextView, NSTextViewDelegate {
    // NSTextView 的默认整框 I 形热区会覆盖画布手柄。内嵌时由画布处理完整的指针分区，
    // 文字点击、拖选、键盘输入与候选窗口则仍由原生文本系统负责。
    override func resetCursorRects() {
        if !(superview?.superview is StageCanvasView) { super.resetCursorRects() }
    }
    override func cursorUpdate(with event: NSEvent) {
        if let canvas = superview?.superview as? StageCanvasView { canvas.cursorUpdate(with: event) }
        else { super.cursorUpdate(with: event) }
    }
    private weak var model: EditorStore?
    private(set) var item: StageLayer
    private let textUndo = UndoManager()
    private var configuring = false
    private var finalized = false
    private var initializedFocus = false
    private var storageOwner: NSTextStorage?
    override var undoManager: UndoManager? { textUndo }
    init(model: EditorStore, item: StageLayer) {
        self.model = model; self.item = item
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        manager.usesFontLeading = true
        storage.addLayoutManager(manager)
        let container = NSTextContainer(containerSize: .init(width: item.transform.width, height: 1_000_000))
        container.widthTracksTextView = false; container.heightTracksTextView = false
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storageOwner = storage
        super.init(frame: NSRect(origin: .zero, size: item.transform.rect.size), textContainer: container)
        refreshLanguage()
        isEditable = true; isSelectable = true; isRichText = true
        importsGraphics = false; allowsImageEditing = false; allowsUndo = true
        drawsBackground = false
        usesFontPanel = false; usesRuler = false
        isHorizontallyResizable = false; isVerticallyResizable = false
        isAutomaticQuoteSubstitutionEnabled = false; isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false; isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        textContainerInset = .zero
        maxSize = NSSize(width: 51200, height: 1_000_000)
        minSize = .zero
        container.widthTracksTextView = false; container.heightTracksTextView = false
        container.lineFragmentPadding = 0; container.lineBreakMode = .byWordWrapping
        textStorage?.setAttributedString(StageTextLayout.attributed(item))
        typingAttributes = StageTextLayout.attributes(item.characterFormat, layer: item)
        insertionPointColor = StageRenderer.color(item.color)
        // 舞台可以是任意底色，选中浅色标题后也要保持字形可读。
        // 切到检查器时 AppKit 自动换成灰色选区，深色前景在两种状态下都能辨认。
        selectedTextAttributes = [.backgroundColor: NSColor(srgbRed: 0.58, green: 0.78, blue: 1, alpha: 1),
                                  .foregroundColor: NSColor(srgbRed: 0.04, green: 0.10, blue: 0.20, alpha: 1)]
        delegate = self
    }
    required init?(coder: NSCoder) { nil }
    func refreshLanguage() { setAccessibilityLabel(L("编辑幻灯片文字", "Edit slide text")) }
    func focus(_ request: CanvasTextRequest, pose: StageTransform) {
        guard !finalized, !initializedFocus, let window, model?.inlineText?.id == item.id else { return }
        guard window.makeFirstResponder(self) else { return }
        initializedFocus = true
        if request.selectAll { selectAll(nil) }
        else if let p = request.point {
            let point = CanvasGeometry.local(p, in: pose)
            let local = CGPoint(x: point.x + pose.width/2 - frame.minX, y: point.y + pose.height/2 - frame.minY)
            let index = characterIndexForInsertion(at: local)
            setSelectedRange(NSRange(location: min((string as NSString).length, max(0, index)), length: 0))
        } else { setSelectedRange(NSRange(location: (string as NSString).length, length: 0)) }
        publishSelection()
    }
    func sync(_ next: StageLayer, width: CGFloat, height: CGFloat) {
        guard !finalized else { return }
        configuring = true
        defer { configuring = false }
        if next != item, !hasMarkedText() {
            let changed = next.text != item.text || next.alignment != item.alignment
                || next.textDetails != item.textDetails || next.characterFormat != item.characterFormat
            item = next
            if changed {
                let selected = selectedRange(), displayed = StageTextLayout.attributed(next)
                textStorage?.setAttributedString(displayed)
                let start = min(displayed.length, selected.location)
                setSelectedRange(NSRange(location: start, length: min(selected.length, displayed.length-start)))
                if displayed.length == 0 { typingAttributes = StageTextLayout.attributes(next.characterFormat, layer: next) }
            }
        }
        guard let container = textContainer, let layout = layoutManager else { return }
        if container.containerSize.width != width {
            container.containerSize = NSSize(width: width, height: 1_000_000)
        }
        layout.ensureLayout(for: container)
        let used = ceil(max(layout.usedRect(for: container).maxY, layout.extraLineFragmentUsedRect.maxY))
        let inset = StageTextLayout.verticalInset(next, contentHeight: used, height: height)
        let target = CGRect(x: 0, y: inset, width: width, height: max(used + 2, height-inset))
        if frame != target { frame = target }
        needsDisplay = true
    }
    func textDidChange(_ notification: Notification) { changed() }
    func textViewDidChangeSelection(_ notification: Notification) {
        guard !configuring, !finalized, !hasMarkedText() else { return }
        publishSelection()
    }
    private func publishSelection() {
        guard initializedFocus, !configuring, !finalized, let model, model.inlineText?.id == item.id else { return }
        let value = selectedRange()
        let attributes: StageTextLayout.Attributes
        if let storage = textStorage, value.length > 0, value.location < storage.length {
            attributes = storage.attributes(at: value.location, effectiveRange: nil)
        } else { attributes = typingAttributes }
        let formatting = StageTextLayout.format(attributes, fallback: item.characterFormat)
        insertionPointColor = StageRenderer.color(formatting.color)
        let selection = TextSelection(id: item.id, range: value, format: formatting)
        if model.textSelection != selection { model.textSelection = selection }
    }
    private func changed() {
        guard !finalized, !configuring, !hasMarkedText(), let model, let storage = textStorage,
              model.inlineText?.id == item.id, var current = model.layer, current.id == item.id else { return }
        StageTextLayout.store(storage, in: &current)
        StageTextLayout.fitHeight(&current)
        item = current
        model.applyInlineLayer(current)
        publishSelection()
    }
    func apply(_ edit: (inout CharacterFormat) -> Void) {
        guard !finalized, let storage = textStorage, !hasMarkedText() else { return }
        let selection = selectedRange()
        if selection.length == 0 {
            var formatting = StageTextLayout.format(typingAttributes, fallback: item.characterFormat)
            edit(&formatting)
            typingAttributes = StageTextLayout.attributes(formatting, layer: item)
            publishSelection()
            return
        }
        guard shouldChangeText(in: selection, replacementString: nil) else { return }
        let original = storage.attributedSubstring(from: selection)
        let result = StageTextLayout.applying(edit, to: original, range: NSRange(location: 0, length: original.length), layer: item)
        storage.beginEditing()
        result.enumerateAttributes(in: NSRange(location: 0, length: result.length), options: []) { a, r, _ in
            storage.setAttributes(a, range: .init(location: selection.location+r.location, length: r.length))
        }
        storage.endEditing()
        didChangeText()
        setSelectedRange(selection)
        publishSelection()
    }
    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        // AppKit 的显式 replacementRange 路径可能重新继承前一个字符样式。
        // 普通输入携带当前插入点样式，候选文本仍完整交给原生输入法处理。
        if !hasMarkedText(), let plain = insertString as? String {
            super.insertText(NSAttributedString(string: plain, attributes: typingAttributes), replacementRange: replacementRange)
        } else {
            super.insertText(insertString, replacementRange: replacementRange)
        }
    }
    override func paste(_ sender: Any?) {
        // 舞台文本使用设计点。外部网页的字号和附件不应覆盖幻灯片样式。
        pasteAsPlainText(sender)
    }
    override func keyDown(with event: NSEvent) {
        if !hasMarkedText() {
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == 53 || ([36, 76].contains(event.keyCode) && modifiers == .command) {
                endEditing(); return
            }
            if modifiers == .command {
                switch event.keyCode {
                case 11: apply { $0.bold.toggle() }; return
                case 34: apply { $0.italic.toggle() }; return
                case 32: apply { $0.underline.toggle() }; return
                default: break
                }
            }
        }
        super.keyDown(with: event)
    }
    override func cancelOperation(_ sender: Any?) {
        if hasMarkedText() { super.cancelOperation(sender) } else { endEditing() }
    }
    func endEditing() {
        guard !finalized else { return }
        let canvas = superview?.superview
        model?.finishInlineText()
        if let canvas { window?.makeFirstResponder(canvas) }
    }
    func finalize(cancel: Bool) {
        guard !finalized else { return }
        if !cancel {
            if hasMarkedText() { unmarkText() }
            if item.text != string { changed() }
        }
        finalized = true; delegate = nil
        textUndo.removeAllActions()
        if window?.firstResponder === self { window?.makeFirstResponder(superview?.superview) }
    }
}

extension EditorStore {
    var selectionFormat: CharacterFormat {
        if let active = textSelection, active.id == inlineText?.id, active.id == layerID { return active.format }
        return layer?.characterFormat ?? CharacterFormat()
    }
    func applyCharacterFormat(key: String, _ edit: (inout CharacterFormat) -> Void) {
        guard var target = layer, target.kind == .text, !target.locked else { return }
        if let view = inlineView, inlineText?.id == target.id { view.apply(edit); return }
        var format = target.characterFormat
        edit(&format)
        target.characterFormat = format
        if var details = target.textDetails {
            for i in details.spans.indices { edit(&details.spans[i].format) }
            details.spans.removeAll { $0.format == format }
            target.textDetails = details == TextDetails() ? nil : details
        }
        StageTextLayout.fitHeight(&target)
        updateLayer(target, key: "format:" + key)
    }
    func applyParagraph(key: String, _ block: (inout StageLayer) -> Void) {
        guard var target = layer, target.kind == .text, !target.locked else { return }
        block(&target)
        StageTextLayout.fitHeight(&target)
        updateLayer(target, key: "paragraph:" + key)
    }
}
