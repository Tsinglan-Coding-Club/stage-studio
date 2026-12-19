import SwiftUI

extension EditorStore {
    func requestFindReplace() {
        guard canOpenEditorTool else { return }
        finishDirectEditing()
        stopSimulation()
        activeSheet = .findReplace
    }

    @discardableResult
    func replaceShowText(_ matches: [ShowTextSearch.Match], with replacement: String,
                         document: UUID) -> ShowTextSearch.Report {
        guard activeSheet == .findReplace, player == nil, document == documentID, !matches.isEmpty else {
            return .init(stale: matches.count)
        }
        var report = ShowTextSearch.Report()
        editDocument(L("替换文字", "Replace Text")) { project in
            report = ShowTextSearch.replace(matches, with: replacement, in: &project)
        }
        let count = report.replaced
        if count > 0 {
            showInfo(L("已替换 \(count) 处文字，可用面板下方的“撤销”恢复。", "Replaced \(count) \(count == 1 ? "match" : "matches"). Use Undo at the bottom of this panel to revert."))
        }
        return report
    }

    /// 定位沿用正常的页面和图层选择流程，隐藏、锁定状态保持不变。
    @discardableResult
    func revealShowText(_ match: ShowTextSearch.Match, document: UUID) -> Bool {
        let target = match.id.target
        guard activeSheet == .findReplace, player == nil, document == documentID,
              let location = project.locate(target.pageID) else { return false }
        let slide = project[location]
        var layer: StageLayer?
        var time = 0.0
        var tab = InspectorTab.page
        switch target.field {
        case .layer(let id):
            guard let item = slide.layers.first(where: { $0.id == id && $0.kind == .text }) else { return false }
            layer = item; time = item.start
            tab = item.hidden || item.locked ? .layers : .object
        case .masterLayer(let id):
            guard slide.masterOptions?.layers != false,
                  project.master(for: slide)?.layers.contains(where: { $0.id == id }) == true else { return false }
        case .subtitle(let id):
            guard let line = slide.subtitleTrack?.items.first(where: { $0.id == id }) else { return false }
            time = line.start
        case .cue(let id):
            guard let cue = slide.stageCues?.first(where: { $0.id == id }) else { return false }
            time = cue.time
        case .outcome(let result):
            guard slide.game?.policies[result.rawValue] != nil else { return false }
            tab = .game
        case .notes: showNotes = true
        case .name: break
        }
        showPageBrowser = false
        selectPage(target.pageID)
        if let layer { selectLayer(layer.id) }
        playhead = time
        showInspector = true
        inspector = tab
        activeSheet = nil
        return true
    }
}

private extension ShowTextSearch.Scope {
    var label: String {
        switch self {
        case .all: return L("全部文字", "All Text")
        case .text: return L("文字框", "Text Boxes")
        case .pageNames: return L("页名", "Slide Names")
        case .notes: return L("备注", "Notes")
        case .subtitles: return L("字幕", "Subtitles")
        case .cues: return L("舞台提示", "Stage Cues")
        case .outcomes: return L("结算文字", "Outcome Messages")
        }
    }
}

private extension ShowTextSearch.Match {
    var fieldName: String {
        switch id.target.field {
        case .name: return L("页名", "Slide Name")
        case .notes: return L("备注", "Notes")
        case .layer: return detail.isEmpty ? L("文字框", "Text Box") : L("文字框 · ", "Text Box · ") + detail
        case .masterLayer: return L("母版 · ", "Master · ") + detail
        case .subtitle: return L("字幕 ", "Subtitle ") + detail
        case .cue: return L("舞台提示 ", "Stage Cue ") + detail
        case .outcome(let result): return L("结算 · ", "Outcome · ") + result.title
        }
    }
}

struct FindReplaceSheet: View {
    private typealias Match = ShowTextSearch.Match
    private enum Area: CaseIterable {
        case show, act, scene, page, selected
        var label: String {
            switch self {
            case .show: return L("整个工程", "Entire Show")
            case .act: return L("当前幕", "Current Act")
            case .scene: return L("当前场景", "Current Scene")
            case .page: return L("当前页", "Current Slide")
            case .selected: return L("浏览器选中页", "Selected Slides")
            }
        }
    }
    private struct Options: Hashable {
        var query = ""
        var matchCase = false
        var scope = ShowTextSearch.Scope.all
        var area = Area.show
    }
    private struct Request {
        let matches: [Match]
        let replacement: String
    }

    @ObservedObject var model: EditorStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searching: Bool
    @State private var document: UUID
    @State private var options = Options()
    @State private var replacement = ""
    @State private var matches = [Match]()
    @State private var generation = UUID()
    @State private var scanning = false
    @State private var selected = Set<Match.ID>()
    @State private var editable = 0
    @State private var pending: Request?
    @State private var report: ShowTextSearch.Report?
    @State private var undoSnapshot: StageProject?
    @State private var browserPages: Set<UUID>

    init(model: EditorStore) {
        self.model = model
        _document = State(initialValue: model.documentID)
        _browserPages = State(initialValue: model.showPageBrowser ? model.browserSelection ?? [] : [])
    }

    private var currentDocument: Bool { document == model.documentID && model.activeSheet == .findReplace && model.player == nil }
    private var areaIDs: Set<UUID>? {
        let reference = browserPages.count == 1 ? browserPages.first ?? model.pageID : model.pageID
        guard let location = model.project.locate(reference) else { return [] }
        let act = model.project.acts[location.act]
        switch options.area {
        case .show: return nil
        case .act: return Set(act.scenes.flatMap(\.pages).map(\.id))
        case .scene: return Set(act.scenes[location.scene].pages.map(\.id))
        case .page: return [reference]
        case .selected: return browserPages
        }
    }
    private func refresh() {
        selected.removeAll()
        report = nil
        matches = []
        editable = 0
        scanning = currentDocument && !options.query.isEmpty
        generation = UUID()
    }
    @MainActor private func search() async {
        guard scanning else { return }
        let token = generation
        do { try await Task.sleep(nanoseconds: 120_000_000) } catch { return }
        guard currentDocument, token == generation else { return }
        let hits = await ShowTextSearch.search(in: model.project, query: options.query, matchCase: options.matchCase,
                                               scope: options.scope, pageIDs: areaIDs)
        guard !Task.isCancelled, currentDocument, token == generation else { return }
        matches = hits
        editable = hits.lazy.filter { !$0.locked }.count
        scanning = false
    }
    private func request(_ all: Bool) {
        guard currentDocument, !options.query.isEmpty, pending == nil else { return }
        let hits = matches.filter { !$0.locked && (all || selected.contains($0.id)) }
        guard !hits.isEmpty else { return }
        let action = Request(matches: hits, replacement: replacement)
        if all || replacement.isEmpty { pending = action }
        else { apply(action) }
    }
    private func apply(_ request: Request) {
        let outcome = model.replaceShowText(request.matches, with: request.replacement, document: document)
        if outcome.replaced > 0 { undoSnapshot = model.project }
        refresh()
        report = outcome
    }
    private var canUndo: Bool {
        guard currentDocument, let undoSnapshot else { return false }
        return model.undoTitle == L("替换文字", "Replace Text") && undoSnapshot == model.project
    }
    private func undo() {
        guard canUndo else { return }
        model.undo()
        undoSnapshot = nil
        refresh()
    }
    private var status: String {
        guard currentDocument else { return L("工程已切换，请重新打开查找面板。", "The document changed. Reopen Find and Replace.") }
        if let report {
            var parts = [L("已替换 \(report.replaced) 处", "Replaced \(report.replaced)")]
            if report.unchanged > 0 { parts.append(L("\(report.unchanged) 处相同", "\(report.unchanged) unchanged")) }
            if report.locked > 0 { parts.append(L("\(report.locked) 处已锁定，已跳过", "\(report.locked) locked and skipped")) }
            if report.stale > 0 { parts.append(L("\(report.stale) 处原文已变，已跳过", "\(report.stale) skipped after edits")) }
            if report.invalid > 0 { parts.append(L("\(report.invalid) 处不符合文字格式或长度限制，已跳过", "\(report.invalid) skipped due to format or length limits")) }
            return parts.joined(separator: " · ")
        }
        return replacement.isEmpty
            ? L("替换栏留空会删除匹配文字。", "An empty replacement deletes the matched text.")
            : L("每次替换可一次撤销。", "Undo each batch in one step.")
    }

    private var header: some View {
        VStack(spacing: 10) {
            HStack {
                Text(L("查找与替换", "Find and Replace")).font(.system(size: 18, weight: .semibold))
                Spacer()
                Picker(L("范围", "Scope"), selection: $options.area) {
                    ForEach(Area.allCases.filter { $0 != .selected || !browserPages.isEmpty }, id: \.self) { area in
                        Text(area.label).tag(area)
                    }
                }.frame(width: 185)
                Picker(L("内容", "Content"), selection: $options.scope) {
                    ForEach(ShowTextSearch.Scope.allCases, id: \.self) { kind in Text(kind.label).tag(kind) }
                }.frame(width: 228)
            }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text(L("查找", "Find"))
                    TextField(L("输入要查找的文字", "Enter text to find"), text: $options.query)
                        .focused($searching).accessibilityLabel(L("查找文字", "Find text"))
                    Toggle(L("区分大小写", "Match Case"), isOn: $options.matchCase).toggleStyle(.checkbox)
                        .help(L("关闭时忽略英文字母大小写。", "Turn off to ignore letter case."))
                }
                GridRow {
                    Text(L("替换为", "Replace with"))
                    TextField(L("留空以删除", "Leave empty to delete"), text: $replacement)
                        .accessibilityLabel(L("替换为", "Replace with"))
                    Button(L("清空", "Clear")) {
                        options.query = ""; replacement = ""; searching = true
                    }.buttonStyle(.link).disabled(options.query.isEmpty && replacement.isEmpty)
                }
            }.textFieldStyle(.roundedBorder)
        }.padding(.horizontal, 22).padding(.vertical, 15)
    }

    private var resultsBar: some View {
        HStack(spacing: 14) {
            Text(L("找到 \(matches.count) 处", "\(matches.count) \(matches.count == 1 ? "match" : "matches")"))
                .fontWeight(.semibold)
            if matches.count > editable {
                Label(L("\(matches.count-editable) 处已锁定", "\(matches.count-editable) locked"), systemImage: "lock.fill")
                    .help(L("可定位锁定图层，替换时自动跳过。", "You can locate locked layers. Replacement skips them."))
            }
            Spacer()
            Text(L("已选 \(selected.count) 处", "\(selected.count) selected"))
            Button(L("全选可替换项", "Select All Editable")) {
                selected = Set(matches.lazy.filter { !$0.locked }.map(\.id))
            }.buttonStyle(.link).disabled(editable == selected.count)
            Button(L("取消选择", "Deselect All")) { selected.removeAll() }.buttonStyle(.link).disabled(selected.isEmpty)
        }.font(.system(size: 12)).foregroundStyle(StudioStyle.muted)
            .padding(.horizontal, 22).frame(height: 36).background(StudioStyle.panel)
    }

    private func row(_ hit: Match) -> some View {
        let excerpt = hit.context
        let checked = Binding(get: { selected.contains(hit.id) }, set: { newValue in
            if newValue { selected.insert(hit.id) } else { selected.remove(hit.id) }
        })
        return HStack(spacing: 10) {
            Toggle(isOn: checked) {
                HStack(spacing: 14) {
                    Text(String(format: "%02d", hit.pageNumber)).monospacedDigit().fontWeight(.semibold)
                        .frame(minWidth: 28).foregroundStyle(StudioStyle.muted)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: (hit.pageName.isEmpty ? L("未命名页面", "Untitled Slide") : hit.pageName) + "   /   " + hit.fieldName)
                            .font(.system(size: 11.5)).foregroundStyle(StudioStyle.muted).lineLimit(1).truncationMode(.middle)
                        (Text(verbatim: excerpt.before) + Text(verbatim: excerpt.match).bold().underline().foregroundColor(StudioStyle.accent)
                         + Text(verbatim: excerpt.after)).lineLimit(2)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.toggleStyle(.checkbox).disabled(hit.locked)
            if hit.locked { Image(systemName: "lock.fill").foregroundStyle(StudioStyle.muted).accessibilityLabel(L("已锁定", "Locked")) }
            Button {
                if !model.revealShowText(hit, document: document) { refresh(); report = .init(stale: 1) }
            } label: { Label(L("定位", "Locate"), systemImage: "arrow.up.right.square") }
                .buttonStyle(StudioButtonStyle(compact: true))
                .help(L("关闭面板并定位到第 \(hit.pageNumber) 页。", "Close this panel and go to slide \(hit.pageNumber)."))
        }.padding(.horizontal, 10).padding(.vertical, 9)
            .background(checked.wrappedValue ? StudioStyle.accent.opacity(0.065) : .clear)
            .studioRowHover(radius: 4)
    }

    @ViewBuilder private var results: some View {
        if scanning {
            ProgressView(L("正在查找…", "Searching…")).controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if matches.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "text.magnifyingglass").font(.system(size: 24))
                Text(options.query.isEmpty ? L("输入文字以查找", "Enter text to search")
                     : L("此范围内没有匹配文字", "No matches in this scope"))
            }.foregroundStyle(StudioStyle.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(matches) { hit in
                        row(hit)
                        Line()
                    }
                }.padding(.horizontal, 12)
            }.id(options)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text(status).font(.system(size: 12)).lineLimit(2).help(status)
                .foregroundStyle(!currentDocument || (report?.invalid ?? 0) + (report?.stale ?? 0) > 0 ? StudioStyle.amber : StudioStyle.muted)
            if canUndo {
                Button(L("撤销", "Undo"), action: undo).buttonStyle(.link)
                    .help(L("撤销刚才的整批替换。", "Undo the last batch of replacements."))
            }
            Spacer(minLength: 2)
            Button(L("完成", "Done")) { dismiss() }.buttonStyle(StudioButtonStyle()).keyboardShortcut(.cancelAction)
            Button(L("替换所选", "Replace Selected")) { request(false) }
                .buttonStyle(StudioButtonStyle(primary: true)).disabled(!currentDocument || selected.isEmpty)
            Button(L("全部替换", "Replace All")) { request(true) }
                .buttonStyle(StudioButtonStyle()).disabled(!currentDocument || editable == 0)
        }.padding(.horizontal, 22).frame(height: 59).background(StudioStyle.panel)
    }

    var body: some View {
        VStack(spacing: 0) {
            header.disabled(!currentDocument)
            Line()
            resultsBar.disabled(!currentDocument)
            Line()
            results.disabled(!currentDocument)
            Line()
            footer
        }.studioSheetSize(width: 880, height: 565)
            .onAppear { searching = true }
            .task(id: generation) { await search() }
            .onChange(of: options) { _, _ in refresh() }
            .onChange(of: replacement) { _, _ in report = nil }
            .onChange(of: model.documentID) { _, _ in refresh() }
            .alert(L("确认替换", "Confirm Replacement"), isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                   presenting: pending) { request in
                Button(L("取消", "Cancel"), role: .cancel) {}
                Button(request.replacement.isEmpty ? L("删除匹配文字", "Delete Matched Text") : L("替换", "Replace"),
                       role: request.replacement.isEmpty ? .destructive : nil) { apply(request) }
            } message: { request in
                let count = request.matches.count
                let pages = Set(request.matches.map { $0.id.target.pageID }).count
                let phrase = "\(count) \(count == 1 ? "match" : "matches") on \(pages) \(pages == 1 ? "slide" : "slides")"
                Text(request.replacement.isEmpty
                     ? L("将删除 \(pages) 页中匹配的 \(count) 处文字。整条字幕和舞台提示不能留空。", "Delete \(phrase)? Subtitles and stage cues cannot be left empty.")
                     : L("将在 \(pages) 页替换 \(count) 处文字。可一次撤销。", "Replace \(phrase)? You can undo this in one step."))
            }
    }
}
