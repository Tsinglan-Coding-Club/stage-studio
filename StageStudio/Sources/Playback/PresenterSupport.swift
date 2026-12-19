import SwiftUI

// 演讲者窗口的主题与工程、游戏模板和编辑器外观相互独立。
enum PresenterStyle {
    static let backdrop = Color(hex: "#131416")
    static let surface = Color(hex: "#1D1F22")
    static let rail = Color(hex: "#191A1D")
    static let toolbar = Color(hex: "#25272A")
    static let line = Color.white.opacity(0.14)
    static let secondary = Color(hex: "#BEC1C8")
    static let blue = Color(hex: "#5AAAFF")
    static let live = Color(hex: "#60DA91")
    static let caution = Color(hex: "#FFC467")
    static let alert = Color(hex: "#FF827F")
    static var rule: some View { Rectangle().fill(line).frame(height: 1) }
    static var divider: some View { Rectangle().fill(line).frame(width: 1) }
}

/// 先分配固定的操作、输入和备注高度，才将其余空间交给 32:10 的监视画面。
struct PresenterLayout {
    let width: CGFloat, height: CGFloat
    var compact: Bool { height < 750 || width < 1200 }
    var wide: Bool { width >= 1650 && height >= 900 }
    var margin: CGFloat { compact ? 16 : wide ? 28 : 22 }
    var top: CGFloat { compact ? 48 : wide ? 62 : 56 }
    var controls: CGFloat { compact ? 62 : wide ? 80 : 70 }
    var status: CGFloat { compact ? 32 : wide ? 40 : 35 }
    var devices: CGFloat { compact ? 76 : wide ? 100 : 88 }
    var bodyHeight: CGFloat { max(0, height - top - controls - status - devices - 4) }
    var railWidth: CGFloat { min(302, max(200, floor(width * 0.186))) }
    var rightWidth: CGFloat { min(474, max(261, floor(width * 0.25))) }
    var centerWidth: CGFloat { max(0, width - railWidth - rightWidth - 2) }
    var innerWidth: CGFloat { max(0, centerWidth - 2 * margin) }
    var caption: CGFloat { compact ? 45 : wide ? 66 : 56 }
    var music: CGFloat { compact ? 62 : wide ? 86 : 74 }
    var noteHeader: CGFloat { compact ? 39 : wide ? 54 : 46 }
    var pictureHeight: CGFloat {
        // 为默认字号的三行备注留出空间，长文仍可滚动。
        let noteReserve: CGFloat = 98
        return max(0, min(innerWidth / 3.2, bodyHeight - caption - music - noteHeader - margin - noteReserve))
    }
    var notesHeight: CGFloat { bodyHeight - caption - pictureHeight - music - noteHeader - margin - 1 }
    var nextHeight: CGFloat { min((rightWidth - 2 * margin) / 3.2, bodyHeight * 0.195) }
    var showThumbnails: Bool { railWidth >= (StudioLanguage.isEnglish ? 270 : 235) }
    var textSize: CGFloat { compact ? 13 : wide ? 15 : 14 }
    var smallSize: CGFloat { compact ? 12 : wide ? 14 : 13 }
    var row: CGFloat { compact ? 43 : wide ? 64 : 53 }
    var commandSize: CGFloat { compact ? 35 : wide ? 45 : 40 }
    var condensedCommands: Bool { StudioLanguage.isEnglish && width < 1360 }
    var commandInset: CGFloat { condensedCommands ? 8 : compact ? 10 : wide ? 20 : 14 }
}

struct PresenterTimer {
    private var origin: Double?
    private var carried = 0.0
    private var attached = false
    mutating func attach(elapsed: Double, paused: Bool, now: Double) {
        guard !attached else { return }
        attached = true
        carried = elapsed.isFinite ? max(0, elapsed) : 0
        origin = paused ? nil : now
    }
    mutating func update(paused: Bool, now: Double) {
        if paused { carried = read(at: now); origin = nil }
        else if origin == nil { origin = now }
    }
    mutating func reset(paused: Bool, now: Double) {
        carried = 0; origin = paused ? nil : now
    }
    func read(at now: Double) -> Double { carried + (origin.map { max(0, now - $0) } ?? 0) }
    static func text(_ t: Double) -> String {
        let total = Int(min(3599999, max(0, t.isFinite ? t : 0)))
        return String(format: "%02d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
    }
}

struct PresenterCommandStyle: ButtonStyle {
    enum Kind { case standard, accent, emergency, active }
    var layout: PresenterLayout
    var kind: Kind = .standard
    @Environment(\.isEnabled) private var enabled
    private var fill: Color {
        if !enabled { return Color.white.opacity(0.06) }
        switch kind {
        case .standard: return Color(hex: "#414448")
        case .active: return Color(hex: "#66502D")
        case .accent: return Color(hex: "#1069D0")
        case .emergency: return Color(hex: "#B53431")
        }
    }
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        configuration.label
            .font(.system(size: layout.textSize, weight: .medium)).lineLimit(1)
            .padding(.horizontal, layout.commandInset)
            .frame(height: layout.commandSize)
            .foregroundStyle(enabled ? Color.white : PresenterStyle.secondary.opacity(0.55))
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(Color.white.opacity(enabled ? 0.10 : 0.04)))
            .overlay(shape.fill(.black.opacity(configuration.isPressed ? 0.18 : 0)))
            .contentShape(shape)
    }
}

enum PresenterOutput: Equatable {
    case disconnected, protectedOutput, curtain, backup, fallbackBlack, single, preview, live

    static func resolve(locked: Bool, external: Bool, fullscreen: Bool, preview: Bool,
                        blackout: Bool, backup: Bool, hasBackup: Bool) -> Self {
        if locked { return external ? .protectedOutput : .disconnected }
        if blackout { return .curtain }
        if backup { return hasBackup ? .backup : .fallbackBlack }
        if external || fullscreen { return .live }
        return preview ? .preview : .single
    }
    init(_ model: EditorStore, _ player: ShowPlayer) {
        self = Self.resolve(locked: model.outputLocked, external: model.outputIsExternal,
                            fullscreen: model.outputIsFullscreen, preview: model.previewWindow,
                            blackout: player.blackout, backup: player.backupVisible,
                            hasBackup: player.project.backupAssetID.flatMap(player.assets.image) != nil)
    }
    var title: String {
        switch self {
        case .disconnected: return L("输出已锁定", "Output locked")
        case .protectedOutput: return L("备用输出 · 待恢复", "Backup · Restore required")
        case .curtain: return L("已遮幕", "Blackout on")
        case .backup: return L("备用画面", "Backup")
        case .fallbackBlack: return L("黑场备用", "Black screen backup")
        case .single: return L("未对外投送", "No external output")
        case .preview: return L("本机预览", "Local preview")
        case .live: return L("正在投送", "Live output")
        }
    }
    var color: Color {
        switch self {
        case .disconnected, .curtain: return PresenterStyle.alert
        case .protectedOutput, .backup, .fallbackBlack: return PresenterStyle.caution
        case .live: return PresenterStyle.live
        case .single, .preview: return PresenterStyle.secondary
        }
    }
    var canRestore: Bool {
        [.protectedOutput, .curtain, .backup, .fallbackBlack].contains(self)
    }
}

enum PresenterCue {
    static func index(_ number: Int) -> String { String(format: "%02d", number) }
    static func name(_ page: StagePage) -> String { page.name.isEmpty ? L("未命名幻灯片", "Untitled Slide") : page.name }
    static func condition(_ page: StagePage) -> String {
        switch page.advance {
        case .manual: return L("手动", "Manual")
        case .time: return L("定时 ", "After ") + studioTime(page.advanceAt)
        case .musicPosition: return L("音乐 ", "Music ") + studioTime(page.advanceAt)
        case .musicEnd: return L("音乐结束", "Music ends")
        case .gameResult: return L("按结果", "Outcome")
        }
    }
    static func action(_ decision: PageDecision?, pages: [StagePage], current: Int) -> String {
        switch decision {
        case .none: return L("等待人工操作", "Waiting for operator")
        case .next: return pages.indices.contains(current + 1) ? L("进入下一页  ", "Next slide  ") + index(current + 2) : L("已到最后一页", "Last slide")
        case .jump(let id):
            guard let i = pages.firstIndex(where: { $0.id == id }) else { return L("跳转目标已失效", "Jump target missing") }
            return L("跳至 ", "Jump to ") + index(i + 1) + "  " + name(pages[i])
        case .hold: return L("停留在本页", "Hold this slide")
        case .retry: return L("整页重播", "Replay Slide")
        case .retryRound: return L("本轮重试", "Retry Round")
        case .endShow: return L("结束放映", "End Show")
        }
    }
    /// 仅供结算前查看已锁定的规则。结算后的实况以播放器仲裁的 pendingDecision 为准。
    static func rule(_ policy: Settlement, pages: [StagePage], index current: Int) -> String {
        let destination: String
        switch policy.action {
        case .hold: return policy.allowClapRestart ? L("停留，可拍掌再开", "Hold · Clap to restart") : L("停留，手动翻页", "Hold · Manual advance")
        case .inherit, .next:
            destination = pages.indices.contains(current + 1) ? L("进入 ", "Slide ") + index(current + 2) : L("已到最后一页", "Last slide")
        case .retry: destination = L("整页重播", "Replay Slide")
        case .retryRound: destination = L("本轮重试", "Retry Round")
        case .jump:
            guard let i = pages.firstIndex(where: { $0.id == policy.destination }) else { return L("跳转目标已失效", "Jump target missing") }
            destination = L("跳至 ", "Jump to ") + index(i + 1)
        case .waitForClap: return L("等待拍掌再开", "Waiting for a clap to restart")
        case .endShow: destination = L("结束放映", "End Show")
        }
        let when: String
        switch policy.timing {
        case .delay: when = String(format: L("%g 秒后", "After %g s"), policy.delay)
        case .manual: when = L("手动", "Manual")
        case .musicEnd: when = L("音乐结束后", "Music ends")
        case .musicMarker: when = studioTime(policy.markerTime)
        case .nextClap: when = L("下次拍掌", "Next clap")
        case .immediate: when = L("立即", "Now")
        }
        return when + " · " + destination
    }
    static func condition(_ flow: PageFlow, at time: Double) -> String {
        if flow.manualOverride { return L("手动接管中", "Manual control") }
        if flow.automaticCancelled { return L("本页自动动作已取消", "Auto action canceled") }
        if flow.consumed { return flow.acceptsResultClap ? L("等待拍掌再开", "Waiting for a clap to restart") : L("等待人工翻页", "Waiting for manual advance") }
        if let outcome = flow.outcome, outcome.policy.action != .inherit || flow.page.advance == .gameResult {
            let policy = outcome.policy
            if policy.action == .waitForClap { return L("等待拍掌再开", "Waiting for a clap to restart") }
            if policy.action == .hold { return flow.acceptsResultClap ? L("可拍掌再开", "Clap to restart") : L("等待人工翻页", "Waiting for manual advance") }
            switch policy.timing {
            case .delay: return String(format: L("%.1f 秒后执行", "Run in %.1f s"), max(0, outcome.position + policy.delay - time))
            case .manual: return L("等待操作员执行", "Waiting for operator")
            case .musicEnd: return L("音乐结束后执行", "Run when music ends")
            case .musicMarker: return L("音乐到达 ", "At music position ") + studioTime(policy.markerTime)
            case .nextClap: return L("等待下一次拍掌", "Waiting for the next clap")
            case .immediate: return L("立即执行", "Run now")
            }
        }
        switch flow.page.advance {
        case .manual: return L("手动翻页", "Manual advance")
        case .time: return String(format: L("%.1f 秒后翻页", "Advance in %.1f s"), max(0, flow.page.advanceAt - time))
        case .musicPosition: return L("音乐到达 ", "At music position ") + studioTime(flow.page.advanceAt)
        case .musicEnd: return L("音乐结束后翻页", "Advance when music ends")
        case .gameResult: return L("按游戏结果推进", "Advance by outcome")
        }
    }
}
