import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 仅用于编辑器的控件。舞台内容按文档颜色绘制，放映控制台使用 PresenterStyle。
enum StudioStyle {
    /// 在每个视图实际绘制时解析，随系统即时改变。避免在首次访问静态属性时固定颜色。
    static func adaptiveNSColor(_ light: String, _ dark: String,
                                contrast: (light: String, dark: String)? = nil) -> NSColor {
        let day = StageRenderer.color(light), night = StageRenderer.color(dark)
        let strong = contrast.map { (StageRenderer.color($0.light), StageRenderer.color($0.dark)) }
        return NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua,
                                                .accessibilityHighContrastDarkAqua]) {
            case .accessibilityHighContrastAqua: return strong?.0 ?? day
            case .accessibilityHighContrastDarkAqua: return strong?.1 ?? night
            case .darkAqua: return night
            default: return day
            }
        }
    }
    static func adaptive(_ light: String, _ dark: String) -> Color {
        Color(nsColor: adaptiveNSColor(light, dark))
    }

    static let nsBase = adaptiveNSColor("#E8ECF1", "#171A20")
    static let nsSurface = adaptiveNSColor("#FFFFFF", "#2B2F36")
    static let nsPanel = adaptiveNSColor("#F4F6F9", "#22262D")
    static let nsField = adaptiveNSColor("#F0F2F5", "#343942")
    static let nsMuted = adaptiveNSColor("#495769", "#C6CFDC", contrast: ("#263445", "#F0F4FA"))
    static let nsFaint = adaptiveNSColor("#556375", "#ADB9CA", contrast: ("#394758", "#DCE4EE"))
    static let nsLine = adaptiveNSColor("#D9DEE5", "#4D535F", contrast: ("#78828F", "#96A1B0"))
    static let nsAccent = adaptiveNSColor("#215BCC", "#9CC5FF", contrast: ("#1147AA", "#C7E0FF"))
    static let nsAmber = adaptiveNSColor("#8E4D08", "#FFC17C")
    static let nsDanger = adaptiveNSColor("#B32F34", "#FF9C9F")
    static let nsTeal = adaptiveNSColor("#166E70", "#7BD6D3")
    // 深色下强调文字用亮蓝，与白字搭配的实心按钮仍用较深的底色。
    static let nsActionFill = adaptiveNSColor("#215BCC", "#2D63C8")
    static let nsWarningFill = adaptiveNSColor("#8E4D08", "#995512")
    static let base = Color(nsColor: nsBase)
    static let surface = Color(nsColor: nsSurface)
    static let panel = Color(nsColor: nsPanel)
    static let field = Color(nsColor: nsField)
    static let muted = Color(nsColor: nsMuted)
    static let faint = Color(nsColor: nsFaint)
    static let line = Color(nsColor: nsLine)
    static let accent = Color(nsColor: nsAccent)
    static let amber = Color(nsColor: nsAmber)
    static let danger = Color(nsColor: nsDanger)
    static let teal = Color(nsColor: nsTeal)
    static let actionFill = Color(nsColor: nsActionFill)
    static let warningFill = Color(nsColor: nsWarningFill)
    // 兼容已有检查器的正文颜色，跟随系统高对比度与外观。
    static let white = Color(nsColor: .labelColor)
}
extension Color {
    init(hex: String) { self.init(nsColor: StageRenderer.color(hex)) }
    var studioHex: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#FFFFFF" }
        return String(format: "#%02X%02X%02X", Int((c.redComponent*255).rounded()), Int((c.greenComponent*255).rounded()), Int((c.blueComponent*255).rounded()))
    }
}
func studioTime(_ seconds: Double) -> String {
    guard seconds.isFinite else { return "∞" }
    let centis = Int(min(99999999, max(0, seconds * 100)).rounded(.down))
    return String(format: "%02d:%02d.%02d", centis/6000, (centis/100)%60, centis%100)
}
struct Line: View {
    var vertical = false
    var body: some View {
        Rectangle().fill(StudioStyle.line).frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}
struct StudioButtonStyle: ButtonStyle {
    var primary = false
    var destructive = false
    var compact = false
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 5 : 6, style: .continuous)
        configuration.label.font(.system(size: compact ? 12 : 13, weight: primary ? .semibold : .medium))
            .lineLimit(1).padding(.horizontal, compact ? 10 : 14).frame(height: compact ? 26 : 31)
            .foregroundStyle(primary ? Color.white : destructive ? StudioStyle.danger : StudioStyle.white)
            .background(primary ? StudioStyle.actionFill : StudioStyle.surface, in: shape)
            .overlay(shape.strokeBorder(primary ? Color.clear : StudioStyle.line))
            .overlay(shape.fill((primary ? Color.black : Color.primary)
                .opacity(configuration.isPressed ? 0.13 : (enabled && hovered ? 0.065 : 0))))
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.42)
            .onHover { hovered = $0 }
            .studioPointer(.pointingHand)
    }
}
struct GlyphButton: View {
    var icon: String
    var hint: String
    var active = false
    var size: CGFloat = 26
    var action: () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium))
                .frame(width: size, height: size).contentShape(Rectangle())
                .foregroundStyle(active ? StudioStyle.accent : (enabled && hovered ? StudioStyle.white : StudioStyle.muted))
                .background(active ? StudioStyle.accent.opacity(enabled && hovered ? 0.16 : 0.10) : Color.primary.opacity(enabled && hovered ? 0.075 : 0),
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }.buttonStyle(.plain).help(hint).accessibilityLabel(hint).opacity(enabled ? 1 : 0.38)
            .onHover { hovered = $0 }
            .studioPointer(.pointingHand)
    }
}
/// 选择状态留在原视图，悬停只加一层淡色背景，避免鼠标经过时移动布局。
private struct StudioRowHover: ViewModifier {
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    let radius: CGFloat
    func body(content: Content) -> some View {
        content.overlay {
            if hovered && enabled {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(StudioStyle.accent.opacity(0.055))
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }.onHover { hovered = $0 }
    }
}
extension View {
    func studioRowHover(radius: CGFloat = 6) -> some View {
        modifier(StudioRowHover(radius: radius))
    }
    /// 在独立游戏、锁定图层等不可重排的情形下不创建拖放会话。
    @ViewBuilder func studioDragSource(_ allowed: Bool, provider: @escaping () -> NSItemProvider) -> some View {
        if allowed { onDrag(provider) } else { self }
    }
    func studioReorderTarget(_ type: UTType, highlighted: Binding<Bool>, accepts: @escaping () -> Bool,
                             perform: @escaping () -> Bool) -> some View {
        onDrop(of: [type], delegate: StudioReorderDrop(highlighted: highlighted, accepts: accepts, perform: perform))
    }
}
/// 应用内排序是移动，不应在 Finder 风格的拖影上显示复制加号。
private struct StudioReorderDrop: DropDelegate {
    @Binding var highlighted: Bool
    let accepts: () -> Bool
    let perform: () -> Bool
    func dropEntered(info: DropInfo) { highlighted = accepts() }
    func dropExited(info: DropInfo) { highlighted = false }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: accepts() ? .move : .forbidden) }
    func performDrop(info: DropInfo) -> Bool {
        highlighted = false
        return accepts() && perform()
    }
}
struct InspectorBlock<Content: View>: View {
    let title: String
    let content: Content
    init(_ title: String, @ViewBuilder _ content: () -> Content) {
        self.title = title; self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(StudioStyle.white)
            content
        }.padding(.horizontal, 16).padding(.vertical, 15)
            .frame(maxWidth: .infinity, alignment: .leading).overlay(alignment: .bottom) { Line() }
    }
}
struct NumericBox: View {
    var label: String
    @Binding var value: Double
    var range: ClosedRange<Double> = -1_000_000...1_000_000
    var suffix = ""
    var digits = 2
    @FocusState private var editing: Bool
    var body: some View {
        HStack(spacing: 5) {
            if !label.isEmpty { Text(label).font(.system(size: 11.5, weight: .medium)).foregroundStyle(StudioStyle.muted).fixedSize() }
            TextField("", value: Binding(get: { value }, set: { if $0.isFinite { value = min(range.upperBound, max(range.lowerBound, $0)) } }),
                      format: .number.precision(.fractionLength(0...digits)).grouping(.never))
                .textFieldStyle(.plain).font(.system(size: 12.5)).monospacedDigit().multilineTextAlignment(.trailing)
                .accessibilityLabel(label).focused($editing)
            if !suffix.isEmpty { Text(suffix).font(.caption).foregroundStyle(StudioStyle.faint).fixedSize() }
        }.padding(.horizontal, 8).frame(height: 28)
            .background(StudioStyle.surface, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(editing ? StudioStyle.accent : StudioStyle.line, lineWidth: editing ? 1.5 : 1))
    }
}
struct PropertyRow<Content: View>: View {
    let label: String
    let content: Content
    init(_ label: String, @ViewBuilder content: () -> Content) { self.label = label; self.content = content() }
    var body: some View {
        HStack(spacing: 10) {
            Text(label).font(.system(size: 12.5)).foregroundStyle(StudioStyle.muted).lineLimit(1)
            Spacer(minLength: 1)
            content
        }
    }
}
struct FieldStyle: TextFieldStyle {
    @FocusState private var editing: Bool
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.textFieldStyle(.plain).font(.system(size: 12.5)).focused($editing)
            .padding(.horizontal, 9).frame(height: 30)
            .background(StudioStyle.surface, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(editing ? StudioStyle.accent : StudioStyle.line, lineWidth: editing ? 1.5 : 1))
    }
}
struct SectionHeader: View {
    var name: String
    var icon: String
    var body: some View {
        Label(name, systemImage: icon).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
    }
}
extension View {
    func studioText() -> some View { font(.system(size: 11.5)).foregroundStyle(StudioStyle.muted).fixedSize(horizontal: false, vertical: true) }
    func studioPanel() -> some View { background(StudioStyle.surface).tint(StudioStyle.accent) }
}

extension Binding where Value == Double {
    /// 让文稿保留固定小数精度。原生分档滑块会为每一档创建刻度，长音轨不能按毫秒生成刻度。
    func roundedForSlider(_ scale: Double) -> Binding<Double> {
        Binding(get: { self.wrappedValue }, set: { self.wrappedValue = ($0 * scale).rounded() / scale })
    }
}
