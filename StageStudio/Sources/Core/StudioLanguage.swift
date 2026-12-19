import Foundation

/// 本机界面语言。独立于文稿和系统语言，后台只读取当前快照，不询问 UserDefaults。
enum StudioLanguage: String, CaseIterable, Identifiable {
    case chinese = "zh-Hans"
    case english = "en"
    var id: Self { self }
    var nativeName: String { self == .english ? "English" : "简体中文" }
    var locale: Locale { Locale(identifier: self == .english ? "en_US" : "zh_CN") }
    static let preferenceKey = "Muxu.InterfaceLanguage"
    private static let lock = NSLock()
    private static var selection: StudioLanguage = .chinese
    static var current: StudioLanguage {
        get { lock.withLock { selection } }
        set { lock.withLock { selection = newValue } }
    }
    static var isEnglish: Bool { current == .english }

    /// 开发机和演出机可用 --lang en / --lang zh 暂时覆盖，不写回偏好。
    static func preferred(defaults: UserDefaults, arguments: [String]) -> StudioLanguage {
        if let index = arguments.firstIndex(of: "--lang"), arguments.indices.contains(index + 1) {
            switch arguments[index + 1].lowercased() {
            case "en", "en-us", "english": return .english
            case "zh", "zh-cn", "zh-hans": return .chinese
            default: break
            }
        }
        return defaults.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .chinese
    }
}

@inline(__always)
func L(_ chinese: String, _ english: @autoclosure () -> String) -> String {
    StudioLanguage.isEnglish ? english() : chinese
}
