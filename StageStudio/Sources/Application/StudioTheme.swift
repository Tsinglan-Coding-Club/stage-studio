import AppKit
import SwiftUI

/// 外观只属于本机。系统模式让 AppKit 继承当前外观，不缓存一次性的深浅判断。
enum StudioTheme: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: Self { self }
    var title: String {
        switch self {
        case .system: return L("跟随系统", "System")
        case .light: return L("浅色", "Light")
        case .dark: return L("深色", "Dark")
        }
    }
    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    static let preferenceKey = "Muxu.InterfaceTheme"
    static func preferred(defaults: UserDefaults) -> Self {
        defaults.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .system
    }

    /// 使用显式外观识别选项。effectiveAppearance 是解析后的显示结果，会丢失“跟随系统”。
    // AppKit 菜单委托仍使用 Swift 5 的同步回调，调用点均在主线程。
    @preconcurrency @MainActor static var current: Self {
        guard let appearance = NSApp?.appearance else { return .system }
        return appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
    }

    @MainActor static func restore(defaults: UserDefaults = .standard) {
        NSApp?.appearance = preferred(defaults: defaults).appearance
    }
}

/// AppKit 的解析外观显式桥接到 SwiftUI；演出控制台的深色只在其视图子树内覆盖。
/// 观察 effectiveAppearance 才能在「跟随系统」时响应 macOS 的实时变化。
@MainActor final class StudioThemeObserver: ObservableObject {
    @Published private(set) var colorScheme: ColorScheme
    private var effectiveObservation: NSKeyValueObservation?
    private var explicitObservation: NSKeyValueObservation?

    init(application: NSApplication? = nil) {
        let application = application ?? NSApplication.shared
        colorScheme = Self.scheme(for: application.effectiveAppearance)
        effectiveObservation = application.observe(\.effectiveAppearance, options: [.new]) { [weak self, weak application] _, _ in
            // AppKit 在主线程同步发出 KVO；不要把同步外观更新推迟到另一项主执行器任务。
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    guard let application else { return }
                    self?.refresh(application)
                }
            } else {
                Task { @MainActor [weak self, weak application] in
                    guard let application else { return }
                    self?.refresh(application)
                }
            }
        }
        // 即使两种设置解析为同一颜色，仍刷新主题选择器（例如深色→跟随深色系统）。
        explicitObservation = application.observe(\.appearance, options: [.new]) { [weak self, weak application] _, _ in
            // AppKit 在主线程同步发出 KVO；不要把同步外观更新推迟到另一项主执行器任务。
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    guard let application else { return }
                    self?.refresh(application)
                }
            } else {
                Task { @MainActor [weak self, weak application] in
                    guard let application else { return }
                    self?.refresh(application)
                }
            }
        }
    }

    private func refresh(_ application: NSApplication) {
        colorScheme = Self.scheme(for: application.effectiveAppearance)
    }

    static func scheme(for appearance: NSAppearance) -> ColorScheme {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
    }
}

extension EditorStore {
    /// 不替换根视图、重建编辑控件或写入文稿。AppKit 将外观变化传给原生控件与 SwiftUI。
    @preconcurrency @MainActor @discardableResult
    func setInterfaceTheme(_ theme: StudioTheme, defaults: UserDefaults? = .standard) -> Bool {
        guard player?.mode != .show else { return false }
        defaults?.set(theme.rawValue, forKey: StudioTheme.preferenceKey)
        guard StudioTheme.current != theme else { return true }
        NSApp?.appearance = theme.appearance
        objectWillChange.send()
        return true
    }
}

struct StudioThemePicker: View {
    @ObservedObject var model: EditorStore

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "circle.lefthalf.filled").foregroundStyle(StudioStyle.muted).accessibilityHidden(true)
            Picker(L("界面主题", "Appearance"), selection: Binding(
                get: { StudioTheme.current },
                set: { _ = model.setInterfaceTheme($0) }
            )) {
                ForEach(StudioTheme.allCases) { theme in Text(theme.title).tag(theme) }
            }.pickerStyle(.segmented).labelsHidden().frame(width: 210)
        }
        .disabled(model.player?.mode == .show)
        .help(L("跟随 macOS 外观，或单独设置本机界面。舞台与观众屏颜色保持不变。",
                "Follow macOS or choose an appearance for this Mac. Stage and audience colors stay unchanged."))
    }
}
