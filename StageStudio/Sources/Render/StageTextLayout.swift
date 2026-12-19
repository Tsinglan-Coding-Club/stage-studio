import AppKit

/// 编辑框、缩略图、观众输出共用同一组 TextKit 排版参数，单位为舞台设计点。
enum StageTextLayout {
    typealias Attributes = [NSAttributedString.Key: Any]
    private static let originalFace = NSAttributedString.Key("org.muxu.fontFace")
    private static let originalWeight = NSAttributedString.Key("org.muxu.bold")
    private static let originalItalic = NSAttributedString.Key("org.muxu.italic")
    static func font(_ format: CharacterFormat) -> NSFont {
        let size = min(4096, max(1, format.fontSize))
        var font = NSFont(name: format.fontName, size: size) ?? NSFont.systemFont(ofSize: size)
        let manager = NSFontManager.shared
        font = format.bold ? manager.convert(font, toHaveTrait: .boldFontMask) : manager.convert(font, toNotHaveTrait: .boldFontMask)
        // 系统斜体在中文字体替换时会丢失字形倾斜，系统字体统一使用原生 obliqueness。
        font = format.italic && !format.fontName.isEmpty ? manager.convert(font, toHaveTrait: .italicFontMask) : manager.convert(font, toNotHaveTrait: .italicFontMask)
        return font
    }
    static func attributes(_ format: CharacterFormat, layer: StageLayer) -> Attributes {
        let font = font(format)
        let style = NSMutableParagraphStyle()
        switch layer.alignment {
        case .left: style.alignment = .left
        case .center: style.alignment = .center
        case .right: style.alignment = .right
        }
        style.lineBreakMode = .byWordWrapping
        style.lineHeightMultiple = layer.textDetails?.lineHeight ?? 1
        var attributes: Attributes = [
            .font: font, .paragraphStyle: style, .foregroundColor: StageRenderer.color(format.color),
            originalFace: format.fontName as NSString, originalWeight: NSNumber(value: format.bold), originalItalic: NSNumber(value: format.italic)
        ]
        if format.italic && !font.fontDescriptor.symbolicTraits.contains(.italic) { attributes[.obliqueness] = 0.18 }
        if format.bold && !font.fontDescriptor.symbolicTraits.contains(.bold) { attributes[.strokeWidth] = -2.0 }
        if format.underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if format.strikethrough { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if format.tracking != 0 { attributes[.kern] = format.tracking }
        return attributes
    }
    static func format(_ a: Attributes, fallback: CharacterFormat) -> CharacterFormat {
        var style = fallback
        if let font = a[.font] as? NSFont {
            style.fontName = (a[originalFace] as? String) ?? (font.fontName.hasPrefix(".") ? "" : font.fontName)
            if style.fontName.utf8.count > 1024 { style.fontName = "" }
            style.fontSize = min(4096, max(1, font.pointSize))
            style.bold = (a[originalWeight] as? NSNumber)?.boolValue ?? font.fontDescriptor.symbolicTraits.contains(.bold)
            style.italic = (a[originalItalic] as? NSNumber)?.boolValue ?? (font.fontDescriptor.symbolicTraits.contains(.italic) || ((a[.obliqueness] as? NSNumber)?.doubleValue ?? 0) != 0)
        }
        style.underline = ((a[.underlineStyle] as? NSNumber)?.intValue ?? 0) != 0
        style.strikethrough = ((a[.strikethroughStyle] as? NSNumber)?.intValue ?? 0) != 0
        style.tracking = min(512, max(-512, (a[.kern] as? NSNumber)?.doubleValue ?? 0))
        if let color = (a[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB) {
            func channel(_ x: CGFloat) -> Int { Int((min(1, max(0, x)) * 255).rounded()) }
            style.color = String(format: "#%02X%02X%02X", channel(color.redComponent), channel(color.greenComponent), channel(color.blueComponent))
        }
        return style
    }
    static func attributed(_ layer: StageLayer) -> NSAttributedString {
        let text = NSMutableAttributedString(string: layer.text, attributes: attributes(layer.characterFormat, layer: layer))
        if let details = layer.textDetails, details.valid(for: layer.text) {
            for span in details.spans {
                text.setAttributes(attributes(span.format, layer: layer), range: NSRange(location: span.location, length: span.length))
            }
        }
        return text
    }
    static func store(_ value: NSAttributedString, in layer: inout StageLayer) {
        let previous = layer.characterFormat
        let original = layer.text
        layer.text = value.string
        if layer.name == "文字" || layer.name == String(original.prefix(24)) {
            layer.name = layer.text.isEmpty ? "文字" : String(layer.text.prefix(24)).replacingOccurrences(of: "\n", with: " ")
        }
        var spans: [CharacterSpan] = []
        var base: CharacterFormat?
        value.enumerateAttributes(in: NSRange(location: 0, length: value.length), options: []) { attrs, range, _ in
            let current = format(attrs, fallback: previous)
            if base == nil { base = current }
            guard current != base else { return }
            if let last = spans.last, last.format == current, last.location + last.length == range.location {
                spans[spans.count - 1].length += range.length
            } else {
                spans.append(CharacterSpan(location: range.location, length: range.length, format: current))
            }
        }
        if let base { layer.characterFormat = base }
        var details = layer.textDetails ?? TextDetails()
        details.spans = spans
        layer.textDetails = details == TextDetails() ? nil : details
    }
    static func applying(_ edit: (inout CharacterFormat) -> Void, to value: NSAttributedString,
                         range: NSRange, layer: StageLayer) -> NSAttributedString {
        let mutable = NSMutableAttributedString(attributedString: value)
        guard range.location != NSNotFound, range.location <= value.length, range.length <= value.length - range.location else { return mutable }
        value.enumerateAttributes(in: range, options: []) { attrs, part, _ in
            var fmt = format(attrs, fallback: layer.characterFormat)
            edit(&fmt)
            mutable.setAttributes(attributes(fmt, layer: layer), range: part)
        }
        return mutable
    }
    private static func layout(_ layer: StageLayer, width: CGFloat,
                               _ body: (NSLayoutManager, NSTextContainer, CGFloat) -> Void) {
        let text = NSTextStorage(attributedString: attributed(layer))
        let manager = NSLayoutManager()
        let box = NSTextContainer(containerSize: CGSize(width: max(1, width), height: 1_000_000))
        box.lineFragmentPadding = 0; box.lineBreakMode = .byWordWrapping
        manager.usesFontLeading = true; manager.addTextContainer(box)
        text.addLayoutManager(manager); manager.ensureLayout(for: box)
        let h = max(manager.usedRect(for: box).maxY, manager.extraLineFragmentUsedRect.maxY)
        body(manager, box, ceil(h))
    }
    static func height(_ layer: StageLayer, width: CGFloat) -> CGFloat {
        var h: CGFloat = 0
        layout(layer, width: width) { _, _, height in h = height }
        return max(h, ceil(layer.fontSize * 1.15))
    }
    /// 每行实际占用的区域，以文本框左上角为原点。空白边距留给整框移动。
    static func lineRects(_ layer: StageLayer, size: CGSize) -> [CGRect] {
        guard layer.kind == .text, size.width > 0, size.height > 0 else { return [] }
        let bounds = CGRect(origin: .zero, size: size)
        if layer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [bounds] }
        var lines: [CGRect] = []
        layout(layer, width: size.width) { manager, container, height in
            let inset = verticalInset(layer, contentHeight: height, height: size.height)
            manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) { _, used, _, _, _ in
                let line = used.offsetBy(dx: 0, dy: inset).intersection(bounds)
                if !line.isEmpty { lines.append(line) }
            }
        }
        return lines
    }
    static func verticalInset(_ layer: StageLayer, contentHeight: CGFloat, height: CGFloat) -> CGFloat {
        switch layer.textDetails?.anchor ?? .top {
        case .top: return 0
        case .middle: return max(0, (height - contentHeight) / 2)
        case .bottom: return max(0, height - contentHeight)
        }
    }
    static func fitHeight(_ layer: inout StageLayer, force: Bool = false) {
        guard layer.kind == .text, layer.keyframes.isEmpty, force || layer.textDetails?.autoHeight != false else { return }
        let pose = layer.transform
        let h = min(51200, height(layer, width: pose.width) + 1)
        guard force || h > pose.height else { return }
        let anchor: CGFloat
        switch layer.textDetails?.anchor ?? .top {
        case .top: anchor = 0.5
        case .middle: anchor = 0
        case .bottom: anchor = -0.5
        }
        let delta = (h - pose.height) * anchor, angle = pose.rotation * .pi / 180
        layer.transform.x -= sin(angle) * delta
        layer.transform.y += cos(angle) * delta
        layer.transform.height = h
    }
    static func draw(_ layer: StageLayer, in rect: CGRect, context: CGContext) {
        guard !layer.text.isEmpty else { return }
        context.clip(to: rect)
        layout(layer, width: rect.width) { manager, container, height in
            let point = CGPoint(x: rect.minX, y: rect.minY + verticalInset(layer, contentHeight: height, height: rect.height))
            let glyphs = manager.glyphRange(for: container)
            manager.drawBackground(forGlyphRange: glyphs, at: point)
            manager.drawGlyphs(forGlyphRange: glyphs, at: point)
        }
    }
}
