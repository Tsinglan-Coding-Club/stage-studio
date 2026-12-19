import SwiftUI
import AppKit

/// 操作当前文字选区；未进入文字编辑时作用于整个文本框。
struct TextFormatInspector: View {
    @ObservedObject var model: EditorStore
    private var format: CharacterFormat { model.selectionFormat }
    private var layer: StageLayer? { model.layer }
    private static let families = NSFontManager.shared.availableFontFamilies.sorted { $0.localizedStandardCompare($1) == .orderedAscending }

    private var family: String {
        guard !format.fontName.isEmpty, let font = NSFont(name: format.fontName, size: 12) else { return "" }
        return font.familyName ?? ""
    }
    private var faces: [(name: String, title: String)] {
        guard !family.isEmpty else { return [] }
        return (NSFontManager.shared.availableMembers(ofFontFamily: family) ?? []).compactMap { member in
            guard member.count > 1, let name = member[0] as? String, let title = member[1] as? String else { return nil }
            return (name, title)
        }
    }
    private func character<T>(_ key: WritableKeyPath<CharacterFormat, T>, name: String) -> Binding<T> {
        Binding(get: { model.selectionFormat[keyPath: key] }, set: { value in
            model.applyCharacterFormat(key: name) { $0[keyPath: key] = value }
        })
    }
    private var familyBinding: Binding<String> {
        Binding(get: { family }, set: { selected in
            let members = NSFontManager.shared.availableMembers(ofFontFamily: selected) ?? []
            let regular = members.first { ($0[safe: 1] as? String)?.localizedCaseInsensitiveContains("regular") == true } ?? members.first
            let face = regular?.first as? String ?? ""
            model.applyCharacterFormat(key: "font") { $0.fontName = face }
        })
    }
    private var faceBinding: Binding<String> {
        Binding(get: { format.fontName }, set: { name in
            let traits = NSFont(name: name, size: 12).map { NSFontManager.shared.traits(of: $0) }
            model.applyCharacterFormat(key: "face") { format in
                format.fontName = name
                if let traits {
                    format.bold = traits.contains(.boldFontMask)
                    format.italic = traits.contains(.italicFontMask)
                }
            }
        })
    }
    private var fontSize: Binding<Double> {
        Binding(get: { format.fontSize }, set: { value in
            guard value.isFinite else { return }
            model.applyCharacterFormat(key: "size") { $0.fontSize = max(1, min(4096, value)) }
        })
    }
    private var lineHeight: Binding<Double> {
        Binding(get: { layer?.textDetails?.lineHeight ?? 1 }, set: { value in
            guard value.isFinite else { return }
            model.applyParagraph(key: "lineHeight") { layer in
                var details = layer.textDetails ?? TextDetails()
                details.lineHeight = max(0.5, min(5, value)); layer.textDetails = details
            }
        })
    }
    private var anchor: Binding<TextAnchor> {
        Binding(get: { layer?.textDetails?.anchor ?? .top }, set: { value in
            model.applyParagraph(key: "anchor") { layer in
                var details = layer.textDetails ?? TextDetails(); details.anchor = value; layer.textDetails = details
            }
        })
    }
    private var autoHeight: Binding<Bool> {
        Binding(get: { layer?.textDetails?.autoHeight ?? true }, set: { value in
            model.applyParagraph(key: "autoHeight") { layer in
                var details = layer.textDetails ?? TextDetails(); details.autoHeight = value; layer.textDetails = details
            }
        })
    }
    var body: some View {
        InspectorBlock(L("文字", "Text")) {
            Picker(L("字体", "Font family"), selection: familyBinding) {
                Text(L("系统字体", "System Font")).tag("")
                ForEach(Self.families, id: \.self) { Text($0).tag($0) }
                if !family.isEmpty && !Self.families.contains(family) { Text(family).tag(family) }
            }.labelsHidden().accessibilityLabel(L("字体", "Font family"))
            HStack(spacing: 8) {
                Picker(L("字形", "Typeface"), selection: faceBinding) {
                    if family.isEmpty { Text(L("常规", "Regular")).tag("") }
                    ForEach(faces, id: \.name) { face in Text(face.title).tag(face.name) }
                    if !format.fontName.isEmpty && !faces.contains(where: { $0.name == format.fontName }) {
                        Text(format.fontName).tag(format.fontName)
                    }
                }.labelsHidden().accessibilityLabel(L("字形", "Typeface"))
                HStack(spacing: 2) {
                    TextField(L("字号", "Font size"), value: fontSize, format: .number.precision(.fractionLength(0...1)).grouping(.never))
                        .multilineTextAlignment(.trailing).frame(width: 58).accessibilityLabel(L("字号", "Font size"))
                    Stepper(L("字号", "Font size"), value: fontSize, in: 1...4096, step: 1).labelsHidden()
                }.fixedSize()
            }
            HStack(spacing: 4) {
                formatButton("bold", L("粗体", "Bold"), key: \.bold, name: "bold")
                formatButton("italic", L("斜体", "Italic"), key: \.italic, name: "italic")
                formatButton("underline", L("下划线", "Underline"), key: \.underline, name: "underline")
                formatButton("strikethrough", L("删除线", "Strikethrough"), key: \.strikethrough, name: "strike")
                Spacer(minLength: 4)
                Text(L("颜色", "Color")).foregroundStyle(.secondary)
                ColorPicker(L("文字颜色", "Text color"), selection: Binding(get: { Color(hex: format.color) }, set: { color in
                    model.applyCharacterFormat(key: "color") { $0.color = color.studioHex }
                }), supportsOpacity: false).labelsHidden().accessibilityLabel(L("文字颜色", "Text color"))
            }
            Picker(L("水平对齐", "Horizontal alignment"), selection: Binding(get: { layer?.alignment ?? .center }, set: { value in
                model.applyParagraph(key: "alignment") { $0.alignment = value }
            })) {
                Image(systemName: "text.alignleft").accessibilityLabel(L("左对齐", "Align left")).tag(StageAlignment.left).help(L("左对齐", "Align left"))
                Image(systemName: "text.aligncenter").accessibilityLabel(L("居中", "Center")).tag(StageAlignment.center).help(L("居中", "Center"))
                Image(systemName: "text.alignright").accessibilityLabel(L("右对齐", "Align right")).tag(StageAlignment.right).help(L("右对齐", "Align right"))
            }.pickerStyle(.segmented).labelsHidden().accessibilityLabel(L("水平对齐", "Horizontal alignment"))
            HStack(spacing: 8) {
                NumericBox(label: L("字距", "Tracking"), value: character(\.tracking, name: "tracking"), range: -512...512, digits: 1)
                NumericBox(label: L("行距", "Leading"), value: lineHeight, range: 0.5...5, suffix: L("倍", "×"), digits: 2)
                    .help(L("行距倍数", "Line spacing multiplier"))
            }
            HStack {
                Text(L("垂直对齐", "Vertical alignment")).foregroundStyle(.secondary)
                Spacer()
                Picker(L("垂直对齐", "Vertical alignment"), selection: anchor) {
                    Text(L("顶部", "Top")).tag(TextAnchor.top); Text(L("居中", "Center")).tag(TextAnchor.middle); Text(L("底部", "Bottom")).tag(TextAnchor.bottom)
                }.labelsHidden().frame(width: 110)
            }
            Toggle(L("自动调整文本框高度", "Auto-fit text box height"), isOn: autoHeight).toggleStyle(.checkbox)
                .disabled(layer?.keyframes.isEmpty == false)
            if let layer, !layer.keyframes.isEmpty || layer.textDetails?.autoHeight == false {
                let pose = layer.pose(at:model.playhead,includeMotion:false)
                if StageTextLayout.height(layer,width:pose.width) > pose.height + 0.5 {
                    Label(L("部分文字超出文本框，请增加高度或减小字号。", "Text overflows this box. Increase its height or reduce the font size."), systemImage: "exclamationmark.triangle")
                        .font(.system(size:12)).foregroundStyle(StudioStyle.amber).fixedSize(horizontal:false,vertical:true)
                } else if !layer.keyframes.isEmpty {
                    Text(L("文本框尺寸由关键帧控制。", "Keyframes control the text box size.")).font(.system(size:12)).foregroundStyle(.secondary)
                }
            }
        }
    }
    private func formatButton(_ icon: String, _ title: String, key: WritableKeyPath<CharacterFormat, Bool>, name: String) -> some View {
        Button {
            model.applyCharacterFormat(key: name) { $0[keyPath: key].toggle() }
        } label: {
            Image(systemName: icon).frame(width: 25, height: 23).contentShape(Rectangle())
                .background(format[keyPath: key] ? StudioStyle.accent.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(format[keyPath: key] ? StudioStyle.accent : Color.primary)
        }.buttonStyle(.plain).help(title).accessibilityLabel(title)
            .accessibilityAddTraits(format[keyPath: key] ? .isSelected : [])
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
