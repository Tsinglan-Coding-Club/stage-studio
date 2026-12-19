import Combine
import Foundation

enum WelcomeMode { case startup, returning }

/// 路径是最近工程的身份。另存副本可能沿用文稿 UUID，同名文件也可能在不同目录。
struct RecentProject: Codable, Identifiable, Equatable {
    let path: String
    let title: String
    let lastOpened: Date?
    var isPinned: Bool

    var id: String { path }
    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    var isGame: Bool { url.pathExtension.lowercased() == "stagegame" }
    var displayPath: String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    init?(_ url: URL, title: String = "", lastOpened: Date? = nil, isPinned: Bool = false) {
        guard url.isFileURL, ["", "localhost"].contains(url.host?.lowercased() ?? ""),
              ["stageshow", "stagegame"].contains(url.pathExtension.lowercased()) else { return nil }
        let path = url.standardized.path
        guard path.hasPrefix("/"), !path.contains("\0") else { return nil }
        self.path = path
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = title.isEmpty ? url.deletingPathExtension().lastPathComponent : title
        self.lastOpened = lastOpened
        self.isPinned = isPinned
    }

    func matches(_ query: String) -> Bool {
        let terms = query.split(whereSeparator: \.isWhitespace)
        if terms.isEmpty { return true }
        let kind = isGame ? "独立游戏 standalone game" : "演出工程 show"
        let text = [title, displayPath, path, kind].joined(separator: " ")
        return terms.allSatisfy {
            text.range(of: String($0), options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil
        }
    }
}

/// 编辑器在成功安装或保存文稿后登记。命令行检查和默认测试实例只保留内存记录。
final class RecentProjects: ObservableObject {
    private static let listKey = "Muxu.RecentProjects.v1"
    private static let launchKey = "Muxu.ShowWelcomeOnLaunch"
    static let historyLimit = 24
    private let defaults: UserDefaults?
    @Published private(set) var entries: [RecentProject]
    @Published var showsOnLaunch: Bool {
        didSet { defaults?.set(showsOnLaunch, forKey: Self.launchKey) }
    }

    init(defaults: UserDefaults? = nil, legacyURLs: [URL] = []) {
        self.defaults = defaults
        showsOnLaunch = defaults?.object(forKey: Self.launchKey) as? Bool ?? true
        if let data = defaults?.data(forKey: Self.listKey) {
            let saved = (try? JSONDecoder().decode([RecentProject].self, from: data)) ?? []
            entries = Self.ordered(saved.compactMap { item in
                guard item.path.hasPrefix("/"), !item.path.contains("\0") else { return nil }
                return RecentProject(item.url, title: item.title, lastOpened: item.lastOpened, isPinned: item.isPinned)
            })
        } else {
            // 旧版仅登记到系统最近文稿。只迁移一次，以免移除的项目在下次启动时重现。
            entries = Self.ordered(legacyURLs.compactMap { RecentProject($0) })
            persist()
        }
    }

    func record(_ url: URL, title: String, at date: Date = Date()) {
        guard var item = RecentProject(url, title: title, lastOpened: date) else { return }
        item.isPinned = entries.first { $0.id == item.id }?.isPinned ?? false
        update([item] + entries.filter { $0.id != item.id })
    }

    func togglePin(_ item: RecentProject) {
        guard let index = entries.firstIndex(where: { $0.id == item.id }) else { return }
        var copy = entries
        copy[index].isPinned.toggle()
        update(copy)
    }

    func remove(_ item: RecentProject) { update(entries.filter { $0.id != item.id }) }
    func clearUnpinned() { update(entries.filter(\.isPinned)) }

    /// 打开面板取消、读取失败或只得到未命名修复副本时，不迁移旧记录。
    /// 调用方须先按普通打开流程成功登记目标，合并时保留任一端的置顶状态。
    func finishRelocation(_ previous: RecentProject, opened url: URL) {
        guard let next = RecentProject(url), previous.id != next.id, previous.isGame == next.isGame,
              let target = entries.firstIndex(where: { $0.id == next.id }),
              let source = entries.first(where: { $0.id == previous.id }) else { return }
        var copy = entries
        copy[target].isPinned = copy[target].isPinned || source.isPinned
        update(copy.filter { $0.id != previous.id })
    }

    private static func ordered(_ items: [RecentProject]) -> [RecentProject] {
        var seen = Set<String>()
        let sorted = items.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            // 初次迁移时没有可靠的打开日期。保持系统提供的先后顺序。
            return (lhs.lastOpened ?? .distantPast) > (rhs.lastOpened ?? .distantPast)
        }.filter { seen.insert($0.id).inserted }
        let pinned = sorted.prefix(while: \.isPinned).count
        return Array(sorted.prefix(pinned + historyLimit))
    }

    private func update(_ items: [RecentProject]) {
        let next = Self.ordered(items)
        guard next != entries else { return }
        entries = next
        persist()
    }

    private func persist() {
        guard let defaults, let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: Self.listKey)
    }
}
