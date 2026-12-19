import SwiftUI
import AppKit

/// 只读取作者的目录；不迁移、清理或覆盖已有模板。
struct SlideTemplateCatalog {
    var directory = StudioProduct.Folder.templates.url(
        in: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    )
    struct Entry: Identifiable {
        var id: URL { url }
        let url: URL
        let name: String
        let page: StagePage?
        let preview: NSImage?
        let diagnosis: String?
    }
    func entries() throws -> [Entry] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "stagegame" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .map { url in
                let name = url.deletingPathExtension().lastPathComponent
                do {
                    let store = try PackageStore()
                    let project = try store.open(url)
                    guard project.kind == .game, let page = project.pages.first, let game = page.game else {
                        throw StudioError.invalid(L("文件中没有独立游戏页。", "This file doesn’t contain a standalone game."))
                    }
                    _ = try GameRegistry.standard.require(game.typeID)
                    let assets = StudioAssets(store: store)
                    assets.prime(project)
                    let concerns = PlaybackPlan.concerns(in: project, assets: assets)
                    return Entry(url: url, name: name, page: page,
                                 preview: StageRenderer.image(assets.editFrame(page), width: 640),
                                 diagnosis: concerns.isEmpty ? nil : concerns.joined(separator: "\n"))
                } catch { return Entry(url: url, name: name, page: nil, preview: nil, diagnosis: error.localizedDescription) }
            }
    }
    func save(model: EditorStore, name: String) throws -> URL {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", name.count <= 100,
              !name.contains("/"), !name.contains(":"), !name.contains("\\"),
              name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
            throw StudioError.invalid(L("请输入 1–100 字的模板名称，不含斜线、冒号或控制字符。", "Use 1–100 characters. Avoid slashes, colons and control characters."))
        }
        guard model.page.game != nil else { throw StudioError.invalid(L("请选择游戏页再存为模板。", "Select a game slide to save as a template.")) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appendingPathComponent(name).appendingPathExtension("stagegame")
        guard !FileManager.default.fileExists(atPath: target.path) else { throw StudioError.invalid(L("已有同名模板，请使用其他名称。", "A template with this name already exists. Choose a different name.")) }
        try model.exportGame(to: target)
        return target
    }
}

extension EditorStore {
    func saveAsTemplate(onSaved: ((URL) -> Void)? = nil) {
        guard page.game != nil else { issue = L("请选择游戏页再存为模板。", "Select a game slide to save as a template."); return }
        finishDirectEditing()
        let alert = NSAlert()
        alert.messageText = L("存为我的模板", "Save as My Template")
        alert.informativeText = L("保存游戏内资源与可移植设置，之后可从页面库重复插入。", "Save the game’s assets and portable settings for reuse in the Slide Library.")
        alert.addButton(withTitle: L("保存模板", "Save Template")); alert.addButton(withTitle: L("取消", "Cancel")).keyEquivalent = "\u{1b}"
        let input = NSTextField(string: page.name)
        input.frame = NSRect(x: 0, y: 0, width: 340, height: 24)
        input.placeholderString = L("模板名称", "Template Name")
        input.setAccessibilityLabel(L("模板名称", "Template Name"))
        do { alert.accessoryView = try ExportInventory(model:self).accessory(nameField:input) }
        catch { issue = error.localizedDescription; return }
        alert.window.initialFirstResponder = input
        let sourceDocument = documentID, sourcePage = page
        func save(_ response: NSApplication.ModalResponse) {
            guard response == .alertFirstButtonReturn, self.player == nil,
                  self.documentID == sourceDocument, self.page == sourcePage else { return }
            self.report {
                let url = try SlideTemplateCatalog().save(model: self, name: input.stringValue)
                self.showInfo(L("已保存模板：", "Saved template · ") + url.deletingPathExtension().lastPathComponent)
                onSaved?(url)
            }
        }
        if let window = NSApp.keyWindow { alert.beginSheetModal(for: window, completionHandler: save) }
        else { save(alert.runModal()) }
    }
}

enum SlideLayout: String, CaseIterable, Identifiable {
    case blank = "空白", title = "标题", subtitle = "标题与副标题", dialogue = "剧情字幕"
    var id: String { rawValue }
    var englishName: String {
        switch self {
        case .blank: return "Blank"
        case .title: return "Title"
        case .subtitle: return "Title and Subtitle"
        case .dialogue: return "Dialogue Captions"
        }
    }
    var displayName: String { L(rawValue, englishName) }
    func page() -> StagePage {
        var page = StagePage(name: displayName, background: "#122235")
        func text(_ content: String, y: Double, size: Double) -> StageLayer {
            StageLayer(kind: .text, name: content, transform: .init(x: 1280, y: y, width: 2100, height: size * 1.6), text: content, color: "#FFFFFF", fontSize: size)
        }
        switch self {
        case .blank: break
        case .title: page.layers = [text(L("演出标题", "Show Title"), y: 400, size: 160)]
        case .subtitle: page.layers = [text(L("章节标题", "Section Title"), y: 335, size: 136), text(L("在这里写下副标题", "Add a subtitle here"), y: 525, size: 56)]
        case .dialogue: page.layers = [text(L("在这里写下剧情字幕", "Add dialogue here"), y: 680, size: 64)]
        }
        return page
    }
}

struct SlideLibrary: View {
    @ObservedObject var model: EditorStore
    let startInGames: Bool
    @State private var category = 0
    @State private var selection = ""
    @State private var local: [SlideTemplateCatalog.Entry] = []
    @State private var catalogIssue: String?
    @State private var diagnostic: String?
    private var modules: [GameModule] { GameRegistry.standard.modules.filter { $0.availableToAuthors } }
    private struct Choice: Identifiable {
        let id: String
        let name: String
        let detail: String
        let image: NSImage?
        let issue: String?
        let keywords: String
    }
    @State private var query = ""
    private var results: [Choice] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? choices : choices.filter {
            $0.name.localizedCaseInsensitiveContains(term) || $0.keywords.localizedCaseInsensitiveContains(term)
        }
    }
    @State private var choices: [Choice] = []
    private var selectedModule: GameModule? {
        guard category != 0 else { return nil }
        if category == 2, let game = local.first(where:{ $0.url.path == selection })?.page?.game {
            return GameRegistry.standard.module(game.typeID)
        }
        return modules.first { selection.hasPrefix($0.id + "/") }
    }
    private func makeChoices() -> [Choice] {
        if category == 0 {
            return SlideLayout.allCases.map { layout in
                Choice(id: layout.id, name: layout.displayName, detail: L("可编辑文字与图层", "Editable text and layers"),
                       image: StageRenderer.image(RenderFrame(page: layout.page(), editing: true), width: 640),
                       issue: nil, keywords: layout.rawValue + " " + layout.englishName)
            }
        }
        if category == 2 {
            return local.map { entry in
                let game = entry.page?.game
                let module = game.flatMap { GameRegistry.standard.module($0.typeID) }
                let template = module?.templates.first { $0.id == game?.templateID }
                let keywords = [module?.searchKeywords, template?.id, template?.searchKeywords].compactMap { $0 }.joined(separator: " ")
                return Choice(id: entry.url.path, name: entry.name, detail: L("本机模板 · 独立副本", "Local template · Independent copy"),
                              image: entry.preview, issue: entry.diagnosis, keywords: keywords)
            }
        }
        return modules.flatMap { module in module.templates.map { template in
            func choice(_ image: NSImage?, _ issue: String?) -> Choice {
                Choice(id: module.id + "/" + template.id, name: template.displayName, detail: template.displayDetail,
                       image: image, issue: issue, keywords: [module.searchKeywords, template.id, template.searchKeywords].joined(separator: " "))
            }
            do {
                let game = try module.makeDocument(template: template.id)
                let page = StagePage(name: template.name, layers: [.init(kind: .game, name: template.name, transform: .full)], game: game)
                let preview = try module.localizeNewSlide(page, template: template)
                let image = StageRenderer.image(model.assets.editFrame(preview), width: 640)
                let missing = template.musicFile.map { !FileManager.default.fileExists(atPath: StudioResources.media("Music/" + $0).path) } ?? false
                return choice(image, missing ? L("缺少内置伴奏，请检查应用资源后重试。", "The bundled backing track is missing. Check the app’s resources and try again.") : nil)
            } catch { return choice(nil, error.localizedDescription) }
        } }
    }
    private var selected: Choice? { results.first { $0.id == selection } }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("选择页面", "Choose a Slide")).font(.system(size: 23, weight: .semibold))
                Spacer()
                Text(L("插入位置 · 第 \(model.pageIndex + 1) 页「\(model.page.name)」之后", "Insert after slide \(model.pageIndex + 1) “\(model.page.name)”")).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(model.page.name).layoutPriority(-1)
                Button { model.libraryMode = nil } label: { Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary).frame(width: 24, height: 24).contentShape(Rectangle()) }.buttonStyle(.plain).help(L("关闭页面库", "Close Slide Library")).accessibilityLabel(L("关闭页面库", "Close Slide Library"))
            }.padding(24)
            Divider()
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(L("页面库", "Slide Library")).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.bottom, 8)
                    nav(L("普通布局", "Layouts"), icon: "rectangle.3.group", value: 0)
                    nav(L("游戏", "Games"), icon: "gamecontroller", value: 1)
                    nav(L("我的模板", "My Templates"), icon: "folder", value: 2)
                    Divider().padding(.vertical, 12)
                    SlideLibrarySidebarButton(title: L("从文件导入…", "Import File…"), icon: "square.and.arrow.down", action: importFile)
                    Spacer()
                    Text(L("舞台尺寸\n2560 × 800 · 32∶10", "Stage Size\n2560 × 800 · 32∶10")).font(.caption).foregroundStyle(.secondary).lineSpacing(5).padding(12)
                }.padding(14).frame(width: 182).background(StudioStyle.panel)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack {
                            Text([L("普通布局", "Layouts"), L("游戏模板", "Game Templates"), L("我的模板", "My Templates")][category]).font(.title3.weight(.semibold))
                            Spacer()
                            Text("\(results.count) / \(choices.count)").monospacedDigit().foregroundStyle(.secondary)
                            searchField
                            if category == 2 { Button(L("刷新", "Refresh"), action: reload) }
                        }
                        if let catalogIssue, category == 2 { Label(catalogIssue, systemImage: "exclamationmark.triangle").foregroundStyle(StudioStyle.amber) }
                        if results.isEmpty && !choices.isEmpty {
                            ContentUnavailableView(L("没有匹配的模板", "No Matching Templates"), systemImage: "magnifyingglass",
                                description: Text(L("请换个关键词或切换分类。", "Try another keyword or category.")))
                        }
                        if category == 2 && local.isEmpty && catalogIssue == nil {
                            VStack(alignment: .leading, spacing: 12) {
                                Label(L("还没有自己的模板", "No Saved Templates"), systemImage: "folder.badge.plus").font(.headline)
                                Text(L("选中游戏页，使用“存为我的模板”保存命名副本；也可以导入 .stagegame 文件。模板保存在本机，可在页面库重复使用。", "Select a game slide and choose “Save as My Template” to keep a named copy on this Mac. You can also import a .stagegame file."))
                                Button(L("存当前游戏为模板…", "Save Current Game as Template…")) {
                                    model.saveAsTemplate { url in query = ""; reload(); selection = url.path }
                                }.disabled(model.page.game == nil)
                            }.foregroundStyle(.secondary).padding(24)
                        }
                        LazyVGrid(columns: [GridItem(.flexible(minimum: 220), spacing: 18), GridItem(.flexible(minimum: 220), spacing: 18)], spacing: 18) {
                            ForEach(results) { item in
                                Button { selection = item.id; diagnostic = nil } label: {
                                    VStack(alignment: .leading, spacing: 12) {
                                        if let image = item.image { Image(nsImage: image).renderingMode(.original).resizable().aspectRatio(3.2, contentMode: .fit) }
                                        else { Rectangle().fill(StudioStyle.field).aspectRatio(3.2, contentMode: .fit).overlay(Image(systemName: "exclamationmark.triangle").foregroundStyle(StudioStyle.amber)) }
                                        HStack { Text(item.name).fontWeight(.medium).lineLimit(2).truncationMode(.middle); Spacer(); if selection == item.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(StudioStyle.accent) } }
                                        Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                        if let issue = item.issue { Label(issue, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(StudioStyle.amber).lineLimit(3) }
                                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                        .background(selection == item.id ? StudioStyle.accent.opacity(0.07) : StudioStyle.surface, in: RoundedRectangle(cornerRadius: 9))
                                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(selection == item.id ? StudioStyle.accent : StudioStyle.line, lineWidth: selection == item.id ? 2 : 1))
                                }.buttonStyle(.plain).studioPointer(.pointingHand).studioRowHover(radius: 9)
                                    .accessibilityAddTraits(selection == item.id ? .isSelected : [])
                                    .help(item.issue ?? L("点按选择「\(item.name)」", "Select “\(item.name)”"))
                            }
                        }
                        if let selected {
                            Divider()
                            Text(selected.name).font(.headline)
                            Text(category == 0 ? L("本页包含   可独立编辑的原生图层", "Each layer can be edited independently.") : L("本页包含   \(selected.detail)", selected.detail)).foregroundStyle(.secondary)
                            if let module = selectedModule {
                                Label(module.inputHelp, systemImage: "keyboard").foregroundStyle(.secondary)
                                Text(module.name + " · " + (module.requiresMusic ? L("伴奏随游戏保存", "Backing track saved with the game") : L("无需伴奏", "No backing track required"))).font(.caption).foregroundStyle(.secondary)
                            }
                            if let issue = selected.issue { Text(issue).foregroundStyle(StudioStyle.amber).textSelection(.enabled) }
                        }
                    }.padding(24)
                }
            }
            Divider()
            HStack {
                if let diagnostic { Label(diagnostic, systemImage: "exclamationmark.triangle").foregroundStyle(StudioStyle.amber).lineLimit(3).help(diagnostic) }
                else { Text(L("插入后创建独立副本，源模板保留。", "Inserts a copy and keeps the original template intact.")).foregroundStyle(.secondary) }
                Spacer()
                Button(L("取消", "Cancel")) { model.libraryMode = nil }.keyboardShortcut(.cancelAction)
                Button(L("插入页面", "Insert Slide"), action: insert).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(StudioStyle.actionFill)
                    .disabled(selected == nil || selected?.issue != nil || !model.canStructure)
            }.padding(20)
        }.studioPanel().foregroundStyle(.primary)
            .onAppear { category = startInGames ? 1 : 0; reload(); selectFirst() }
            .onChange(of: StudioLanguage.isEnglish) { reload() }
            .onChange(of: query) { diagnostic = nil; if selected == nil { selectFirst() } }
            .onChange(of: model.issue) { if let issue = model.issue { diagnostic = issue; model.issue = nil } }
    }
    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            let prompt = [L("搜索布局", "Search layouts"), L("搜索游戏", "Search games"), L("搜索模板", "Search templates")][category]
            TextField(prompt, text: $query).textFieldStyle(.plain)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help(L("清除搜索", "Clear Search")).accessibilityLabel(L("清除搜索", "Clear Search"))
            }
        }.padding(.horizontal, 9).frame(width: 204, height: 28)
            .background(StudioStyle.surface, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(StudioStyle.line))
    }
    private func nav(_ title: String, icon: String, value: Int) -> some View {
        SlideLibrarySidebarButton(title: title, icon: icon, selected: category == value) {
            category = value; query = ""; diagnostic = nil; reload(); selectFirst()
        }
    }
    private func selectFirst() { selection = results.first?.id ?? "" }
    private func reload() {
        if category == 2 {
            do { local = try SlideTemplateCatalog().entries(); catalogIssue = nil }
            catch { local = []; catalogIssue = error.localizedDescription }
        }
        choices = makeChoices()
        if selected == nil { selectFirst() }
    }
    private func insert() {
        do {
            if category == 0, let layout = SlideLayout(rawValue: selection) { model.appendPage(layout.page()) }
            else if category == 2 { try model.importGame(from: URL(fileURLWithPath: selection)) }
            else {
                guard let module = modules.first(where: { selection.hasPrefix($0.id + "/") }),
                      let template = module.templates.first(where: { selection == module.id + "/" + $0.id }) else { return }
                try model.addGame(module, template)
            }
            model.libraryMode = nil
        } catch { diagnostic = error.localizedDescription }
    }
    private func importFile() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.stageGame]; panel.canChooseDirectories = false
        panel.message = L("选择独立游戏 .stagegame，插入到当前页之后。", "Choose a standalone .stagegame file to insert after the current slide.")
        panel.prompt = L("插入", "Insert")
        func complete(_ response: NSApplication.ModalResponse) {
            guard response == .OK, let url = panel.url else { return }
            do { try model.importGame(from: url, allowRepair: true); model.libraryMode = nil }
            catch { diagnostic = error.localizedDescription }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: complete) }
        else { complete(panel.runModal()) }
    }
}

/// contentShape 必须位于 Button 的 label 内，才能让 plain 样式接收图标及留白点击。
struct SlideLibrarySidebarButton: View {
    let title: String
    let icon: String
    var selected = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading).padding(12)
                .foregroundStyle(selected ? StudioStyle.accent : Color.primary)
                .background(selected ? StudioStyle.accent.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).studioPointer(.pointingHand).studioRowHover()
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
