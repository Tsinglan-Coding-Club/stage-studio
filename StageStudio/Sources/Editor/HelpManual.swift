import AppKit
import SwiftUI

struct HelpChapter: Identifiable {
    var id: String { title }
    let title: String
    let paragraphs: [String]

    func matches(_ keyword: String) -> Bool {
        !passages(matching: keyword).isEmpty
    }

    /// 标题匹配时保留整章，否则只显示包含检索词的操作步骤。
    func passages(matching keyword: String) -> [String] {
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty || title.localizedCaseInsensitiveContains(query) { return paragraphs }
        return paragraphs.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    static func load() -> [HelpChapter] {
        let file = L("操作指南.md", "User Guide.md")
        let root = StudioResources.root
        let urls = [root, root.deletingLastPathComponent()].map { $0.appendingPathComponent(file) }
        guard let raw = urls.lazy.compactMap({ try? String(contentsOf: $0, encoding: .utf8) }).first else { return [] }
        return raw.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n## ").dropFirst().compactMap { section in
                let lines = section.components(separatedBy: .newlines).filter { !$0.isEmpty }
                guard let title = lines.first, lines.count > 1 else { return nil }
                return HelpChapter(title: title, paragraphs: Array(lines.dropFirst()))
            }
    }
}

struct HelpManual: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searching: Bool
    @State private var query = ""
    @State private var choice: String?
    private let chapters = HelpChapter.load()
    private var keyword: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let filtered = chapters.filter { $0.matches(keyword) }
        let chapter = filtered.first { $0.id == choice } ?? filtered.first
        VStack(spacing: 0) {
            header
            Line()
            shortcuts(count: filtered.count)
            Line()
            HStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(filtered) { item in
                            chapterButton(item, active: item.id == chapter?.id)
                        }
                    }.padding(10)
                }.frame(width: 226).background(StudioStyle.panel)
                Line(vertical: true)
                ScrollView {
                    if let chapter {
                        article(chapter)
                    } else {
                        emptyResults
                    }
                }.frame(maxWidth: .infinity)
                    .id([chapter?.id ?? "", keyword])
            }
        }.studioSheetSize(width: 840, height: 626)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "book").font(.title2).foregroundStyle(StudioStyle.accent)
            Text(StudioProduct.guideTitle).font(.system(size: 17, weight: .semibold))
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                Text(version).foregroundStyle(StudioStyle.muted)
            }
            Spacer()
            HStack(spacing: 4) {
                GlyphButton(icon: "magnifyingglass", hint: L("搜索指南  ⌘F", "Search Guide  ⌘F"), size: 22) {
                    searching = true
                }.keyboardShortcut("f", modifiers: .command)
                TextField(L("搜索指南", "Search guide"), text: $query)
                    .textFieldStyle(.plain).focused($searching)
                if !query.isEmpty {
                    GlyphButton(icon: "xmark.circle.fill", hint: L("清除搜索", "Clear Search"), size: 22) {
                        query = ""
                        searching = true
                    }
                }
            }.padding(.horizontal, 6).frame(width: 238, height: 30)
                .background(StudioStyle.surface, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(searching ? StudioStyle.accent : StudioStyle.line))
            Button { MainActor.assumeIsolated { StudioTutorials.open() } } label: {
                Label(L("教程网站", "Tutorials"), systemImage: "safari").fixedSize()
            }.buttonStyle(StudioButtonStyle())
            Button(L("完成", "Done")) { dismiss() }
                .buttonStyle(StudioButtonStyle(primary: true)).keyboardShortcut(.cancelAction)
        }.padding(.horizontal, 18).frame(height: 56).background(StudioStyle.panel)
    }

    private func shortcuts(count: Int) -> some View {
        HStack(spacing: 8) {
            Text(L("快速查找", "Quick Find")).font(.callout.weight(.medium))
            quickFind(L("命令", "Commands"), term: "⇧⌘P")
            quickFind(L("转场", "Transitions"))
            quickFind(L("重连", "Reconnect"), preferConsole: true)
            quickFind(L("遮幕", "Blackout"), preferConsole: true)
            quickFind(L("重播", "Replay"), preferConsole: true)
            Spacer()
            Text(L("共 \(count) 章", count == 1 ? "1 chapter" : "\(count) chapters"))
                .font(.callout).monospacedDigit().foregroundStyle(StudioStyle.muted)
        }.padding(.horizontal, 18).frame(height: 44)
    }

    private func quickFind(_ label: String, term: String? = nil, preferConsole: Bool = false) -> some View {
        let search = term ?? label
        let topic = preferConsole ? L("控制台", "Console") : label
        return Button(label) {
            query = search
            choice = chapters.first { $0.title.localizedCaseInsensitiveContains(topic) && $0.matches(search) }?.id
        }.buttonStyle(StudioButtonStyle(compact: true))
            .help(L("搜索“\(search)”", "Search for “\(search)”"))
    }

    private func chapterButton(_ chapter: HelpChapter, active: Bool) -> some View {
        Button { choice = chapter.id } label: {
            Text(chapter.title).font(.system(size: 13, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? StudioStyle.accent : StudioStyle.white)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(active ? StudioStyle.accent.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).studioRowHover().studioPointer(.pointingHand)
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func article(_ chapter: HelpChapter) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(chapter.title).font(.system(size: 21, weight: .semibold)).accessibilityAddTraits(.isHeader)
            if !keyword.isEmpty {
                Button(L("查看完整章节", "Show Full Chapter")) {
                    choice = chapter.id
                    query = ""
                }.buttonStyle(.link)
            }
            ForEach(Array(chapter.passages(matching: keyword).enumerated()), id: \.offset) { _, paragraph in
                passage(paragraph)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
    }

    /// 两份离线手册都以行首粗体标出操作主题，其余内容保留行内 Markdown。
    private func passage(_ paragraph: String) -> some View {
        let heading = paragraph.hasPrefix("**") ? paragraph.dropFirst(2).range(of: "**") : nil
        let body = heading.map { String(paragraph[$0.upperBound...]).trimmingCharacters(in: .whitespaces) } ?? paragraph
        let text = (try? AttributedString(markdown: body, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(body)
        return VStack(alignment: .leading, spacing: 5) {
            if let heading {
                Text(String(paragraph.dropFirst(2)[..<heading.lowerBound]))
                    .font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
            }
            Text(text).font(.system(size: 14)).lineSpacing(4)
        }.fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }

    private var emptyResults: some View {
        VStack(spacing: 12) {
            Image(systemName: chapters.isEmpty ? "book.closed" : "magnifyingglass")
                .font(.largeTitle).foregroundStyle(StudioStyle.muted)
            if chapters.isEmpty {
                Text(L("未找到操作指南。请检查应用内的手册文件。", "Guide unavailable. Check the manual files in the app bundle."))
            } else {
                Text(L("没有匹配的章节，请尝试更短的关键词。", "No matching chapters. Try a shorter search."))
                Button(L("显示所有章节", "Show All Chapters")) { query = "" }.buttonStyle(StudioButtonStyle())
            }
        }.multilineTextAlignment(.center).padding(36).frame(maxWidth: .infinity)
    }
}
