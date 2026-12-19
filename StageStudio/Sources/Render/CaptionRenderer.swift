import AppKit

/// 字幕在页面所有内容之上合成，仍受整页转场、遮幕和输出画幅补偿影响。
/// 此处只接受观众字幕，不读取操作员提示或备注。
extension StageRenderer {
    static func drawSubtitles(_ track: SubtitleTrack, at time: Double, in c: CGContext) {
        let active = track.active(at: time)
        guard !active.isEmpty else { return }
        let text = active.map(\.text).joined(separator: "\n")
        guard !text.isEmpty else { return }
        let style = track.style
        let layout = SubtitleLayout.cached(text, style: style)
        let margin = max(0, min(240, style.margin))
        let scale = min(1, (nativeRect.height - 2 * margin) / layout.size.height)
        let half = layout.size.height * scale / 2
        let y: CGFloat
        switch style.position {
        case .top: y = nativeRect.minY + margin + half
        case .center: y = nativeRect.midY
        case .bottom: y = nativeRect.maxY - margin - half
        }
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: nativeRect.midX, y: y)
        c.scaleBy(x: scale, y: scale)
        let rect = CGRect(x: -layout.size.width / 2, y: -layout.size.height / 2,
                          width: layout.size.width, height: layout.size.height)
        if style.backgroundOpacity > 0 {
            c.setFillColor(color(style.background).withAlphaComponent(min(1, style.backgroundOpacity)).cgColor)
            c.addPath(CGPath(roundedRect: rect, cornerWidth: 14, cornerHeight: 14, transform: nil))
            c.fillPath()
        }
        layout.string.draw(with: layout.textRect, options: SubtitleLayout.options)
    }
}

/// 多帧复用同一组排版结果，缓存键只包含影响字形和换行的内容。
private final class SubtitleLayout {
    static let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
    private static let layouts: NSCache<NSString, SubtitleLayout> = {
        let cache = NSCache<NSString, SubtitleLayout>()
        cache.countLimit = 64
        cache.totalCostLimit = 1_048_576
        return cache
    }()
    let string: NSAttributedString
    let size: CGSize
    let textRect: CGRect
    static func cached(_ text: String, style: SubtitleStyle) -> SubtitleLayout {
        let key = "\(style.fontSize):\(style.bold):\(style.color):\(text)" as NSString
        if let cached = layouts.object(forKey: key) { return cached }
        let result = SubtitleLayout(text, style: style)
        layouts.setObject(result, forKey: key, cost: text.utf8.count)
        return result
    }
    private init(_ text: String, style: SubtitleStyle) {
        let maxWidth = StageRenderer.nativeRect.width * 0.88
        let font = NSFont.systemFont(ofSize: min(150, max(16, style.fontSize)), weight: style.bold ? .bold : .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: StageRenderer.color(style.color), .paragraphStyle: paragraph
        ]
        let bounds = (text as NSString).boundingRect(with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                                                    options: Self.options, attributes: attributes)
        let width = ceil(min(maxWidth, max(1, bounds.width)))
        let height = ceil(max(1, bounds.height)) + 2
        size = CGSize(width: width + 52, height: height + 22)
        // 使用测量时的整段宽度绘制，短行居中，避免舍入使行尾另起一行。
        textRect = CGRect(x: -maxWidth / 2, y: -height / 2, width: maxWidth, height: height)
        paragraph.alignment = .center
        attributes[.paragraphStyle] = paragraph
        string = NSAttributedString(string: text, attributes: attributes)
    }
}
