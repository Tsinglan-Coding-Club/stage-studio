import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension EditorStore {
    /// 后台准备完成后，再核对窗口、文稿与草稿。即使用户重新打开了同一路径，迟到的结果也不再适用。
    @MainActor
    func applyVersionRestore(_ prepared: PreparedVersionRestore, document: UUID) throws {
        let replacement = prepared.replacement
        guard documentID == document, activeSheet == .versionHistory, player == nil,
              inlineText == nil, activeCrop == nil, activeGestureID == nil,
              assets.store === prepared.currentStore, project == prepared.current,
              replacement.id == project.id, replacement.kind == project.kind, let first = replacement.pages.first else {
            throw StudioError.invalid(L("编辑中的文稿已改变，未应用此版本。请关闭面板后重试。",
                                        "The document changed. The version was not applied. Close this panel and try again."))
        }
        let focus = replacement.locate(pageID) == nil ? first.id : pageID
        stopSimulation()
        leaveGame()
        showPageBrowser = false
        browserSelection = nil
        animationBrush = nil
        captionCueID = nil
        assets.prime(replacement)
        let name = prepared.version.name
        edit(L("恢复版本“\(name)”", "Restore “\(name)”")) {
            $0.project = replacement
            $0.pageID = focus
            $0.layerID = nil
        }
        assets.clearPreviewFrames()
        selectPage(focus)
        if !dirty { markVersionRestored() }
        showInfo(L("已恢复“\(name)”。原草稿已存为版本，按 ⌘Z 可撤销。", "Restored “\(name)”. The previous draft is in Version History. Press ⌘Z to undo."))
    }
}

private struct VersionPreview {
    let version: ProjectVersion
    let project: StageProject
    let pages: [StagePage]
    let assets: StudioAssets
    let changes: ProjectVersionChanges?
}

/// 逐一读取。选择改变时，尚在排队的旧请求会直接跳过，不同时生成多份大型媒体副本。
private actor VersionPreviewReader {
    func load(_ item: ProjectVersion, from library: ProjectVersions, comparing current: StageProject?) throws
        -> (ProjectVersionContents, ProjectVersionChanges?) {
        try Task.checkCancellation()
        let loaded = try library.open(item, fromOtherDocument: current == nil)
        try Task.checkCancellation()
        return (loaded, current.map { ProjectVersionChanges(current: $0, version: loaded.project) })
    }
}

private enum VersionPrompt {
    case restore(ProjectVersion), trash(ProjectVersion), rename(ProjectVersion), failure(String)
    var title: String {
        switch self {
        case .restore(let item): return L("恢复“\(item.name)”？", "Restore “\(item.name)”?")
        case .trash(let item): return L("将“\(item.name)”移至废纸篓？", "Move “\(item.name)” to the Trash?")
        case .rename: return L("重命名版本", "Rename Version")
        case .failure: return L("无法完成版本操作", "Couldn’t Complete Version Operation")
        }
    }
    var explanation: String {
        switch self {
        case .restore:
            return L("\(StudioProduct.name) 会先将当前草稿和素材保存为一个版本，再恢复所选内容。你可以按 ⌘Z 撤销。再次保存前，磁盘上的文稿保持不变。",
                     "\(StudioProduct.name) will save the current draft and assets as a version before restoring. Press ⌘Z to undo. The document on disk stays unchanged until you save.")
        case .trash:
            return L("此版本及专属素材将一起移至废纸篓。当前文稿和其他版本保持不变。",
                     "This version and its media will move to the Trash together. The open document and other versions will stay intact.")
        case .rename: return L("此名称只在本机版本记录中显示。", "The name appears only in this Mac’s version history.")
        case .failure(let message): return message
        }
    }
}

@MainActor
struct VersionHistorySheet: View {
    @ObservedObject var model: EditorStore
    @Environment(\.dismiss) private var dismiss
    @State private var document: UUID
    @State private var library: ProjectVersions?
    @State private var catalog = ProjectVersionCatalog()
    @State private var otherDocuments = false
    @State private var query = ""
    @State private var reader = VersionPreviewReader()
    @State private var selected: UUID?
    @State private var preview: VersionPreview?
    @State private var previewError: String?
    @State private var generation = UUID()
    @State private var slide = 0
    @State private var compare = false
    @State private var draftName = ""
    @State private var revisedName = ""
    @State private var prompt: VersionPrompt?
    @State private var operation: String?
    @State private var status = ""
    @State private var loadError: String?
    private let root: URL?

    init(model: EditorStore, root: URL? = nil) {
        self.model = model
        _document = State(initialValue: model.documentID)
        self.root = root
    }

    private var visible: [ProjectVersion] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return catalog.versions }
        return catalog.versions.filter { $0.name.localizedStandardContains(term) || ($0.projectTitle ?? "").localizedStandardContains(term) }
    }
    private var choice: ProjectVersion? { visible.first { $0.id == selected } }
    private var ready: Bool {
        choice != nil && preview?.version == choice && model.documentID == document && model.player == nil
    }
    private var allowed: Bool { operation == nil && model.documentID == document && model.player == nil }
    private var canSave: Bool { !otherDocuments && allowed && library != nil && (try? ProjectVersions.checkedName(draftName)) != nil }
    private struct PreviewKey: Equatable {
        let id: UUID?
        let generation: UUID
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Line()
            HStack(spacing: 0) {
                historyList.frame(width: 290)
                Line(vertical: true)
                ScrollView {
                    detail.frame(maxWidth: .infinity, alignment: .leading).padding(20)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Line()
            footer
        }
        .studioSheetSize(width: 886, height: 590)
        .interactiveDismissDisabled(operation != nil)
        .task(id: otherDocuments) {
            selected = nil
            library = nil
            query = ""
            status = ""
            catalog = ProjectVersionCatalog()
            await reload()
        }
        .onChange(of: query) { _, _ in
            if choice == nil { selected = visible.first?.id }
        }
        .onChange(of: model.documentID) { _, id in if id != document { dismiss() } }
        .task(id: PreviewKey(id: selected, generation: generation)) { await loadPreview() }
        .alert(prompt?.title ?? "", isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } }),
               presenting: prompt) { item in
            promptActions(item)
        } message: { item in Text(item.explanation) }
        .accessibilityIdentifier("versionHistory")
    }

    private var header: some View {
        HStack(spacing: 16) {
            Image(systemName: "clock.arrow.circlepath").font(.title2).foregroundStyle(StudioStyle.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(L("版本历史", "Version History")).font(.system(size: 17, weight: .semibold))
                Text(model.project.title).foregroundStyle(StudioStyle.muted).lineLimit(1).truncationMode(.middle)
                    .help(model.project.title)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if otherDocuments {
                Label(L("其他文稿的版本只可预览和另存副本。", "Versions of other documents are available for preview and copying only."),
                      systemImage: "lock").font(.callout).foregroundStyle(StudioStyle.muted)
            } else {
                TextField(L("为当前草稿命名", "Name the current draft"), text: $draftName)
                    .textFieldStyle(.roundedBorder).frame(width: 248)
                    .onSubmit { if canSave { saveVersion() } }
                    .help(L("使用 1 至 100 个字符为当前状态命名。未保存的编辑也会保留。", "Use 1 to 100 characters. Includes all unsaved edits."))
                    .disabled(!allowed)
                Button(L("存为版本", "Save Version"), action: saveVersion)
                    .buttonStyle(StudioButtonStyle(primary: true)).disabled(!canSave)
                    .help(L("在本机保留当前草稿和完整素材，不更改文稿的保存状态。", "Keep this draft and its assets on this Mac without changing the document’s save status."))
            }
        }.padding(.horizontal, 20).frame(height: 74).background(StudioStyle.panel)
    }

    private var historyList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Picker(L("本机版本", "Versions on This Mac"), selection: $otherDocuments) {
                    Text(L("当前文稿", "Current")).tag(false)
                    Text(L("其他文稿", "Other Documents")).tag(true)
                }.pickerStyle(.segmented).labelsHidden().disabled(!allowed)
                GlyphButton(icon: "arrow.clockwise", hint: L("刷新版本记录", "Refresh Versions")) {
                    Task { await reload(selecting: selected) }
                }.disabled(!allowed)
            }.padding(.horizontal, 16).frame(height: 42)
            if catalog.versions.count > 5 || !query.isEmpty {
                TextField(L("查找版本或文稿名称", "Search versions and documents"), text: $query)
                    .textFieldStyle(.roundedBorder).padding(.horizontal, 16).padding(.bottom, 6)
            }
            if catalog.unreadable > 0 {
                Text(L("有 \(catalog.unreadable) 个版本索引无法读取，原文件已保留。",
                       "Unreadable version records: \(catalog.unreadable). Their files have been kept."))
                    .font(.caption).foregroundStyle(StudioStyle.amber).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16).padding(.bottom, 6)
            }
            List(selection: $selected) {
                ForEach(visible) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        if otherDocuments, let title = item.projectTitle {
                            Label(title, systemImage: item.kind == .game ? "gamecontroller" : "rectangle.on.rectangle")
                                .font(.caption).lineLimit(1).truncationMode(.middle)
                        }
                        HStack(spacing: 5) {
                            if item.isSafetyCopy {
                                Image(systemName: "shield.lefthalf.filled").font(.caption)
                                    .accessibilityLabel(L("恢复前自动存点", "Saved before restore"))
                            }
                            Text(item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        }
                        Text(item.created.formatted(Date.FormatStyle(date: .abbreviated, time: .standard)
                            .locale(StudioLanguage.current.locale))).monospacedDigit()
                        Text(slideCountLabel(item.pageCount) + " · " + ByteCountFormatter.string(fromByteCount: item.byteCount, countStyle: .file))
                            .font(.caption)
                    }.font(.system(size: 12))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
                        .contentShape(Rectangle()).tag(item.id).help(item.name)
                }
            }.listStyle(.sidebar).disabled(operation != nil)
                .accessibilityLabel(L("已保存的版本", "Saved Versions"))
        }.background(StudioStyle.panel)
    }

    @ViewBuilder private var detail: some View {
        if let loadError {
            notice("exclamationmark.triangle", L("版本库不可用", "Version Library Unavailable"), loadError)
        } else if let item = choice {
            if let preview, preview.version == item {
                previewDetail(preview)
            } else if let previewError {
                notice("exclamationmark.triangle", L("无法预览这个版本", "Can’t Preview This Version"), previewError)
            } else {
                HStack { ProgressView().controlSize(.small); Text(L("正在核验文稿和素材…", "Verifying the document and its media…")) }
            }
        } else if library == nil {
            ProgressView().controlSize(.small)
        } else if !query.isEmpty && visible.isEmpty {
            Button(L("没有匹配的版本，清除搜索", "No matching versions. Clear search.")) { query = "" }
        } else if catalog.versions.isEmpty && otherDocuments {
            notice("doc.on.doc", L("没有其他文稿的版本", "No Versions of Other Documents"),
                   L("这台 Mac 上其他演出和独立游戏的存点会显示在此处。", "Versions of other shows and standalone games on this Mac will appear here."))
        } else if catalog.versions.isEmpty {
            notice("clock.arrow.circlepath", L("保留一个可随时返回的版本", "Keep a Version to Return To"),
                   L("在上方输入名称，保存当前草稿及其素材。版本保存在这台 Mac 上。换机时，选择某个版本并另存副本。",
                     "Enter a name above to keep the current draft and its media. Versions stay on this Mac. To move one to another Mac, select it and save a copy."))
        } else {
            notice("sidebar.left", L("选择左侧的版本", "Select a Version"), L("选择后可逐页预览并对照当前草稿。", "Preview slides and compare them with the current draft."))
        }
    }

    private func notice(_ icon: String, _ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: icon).font(.title).foregroundStyle(StudioStyle.muted).accessibilityHidden(true)
            Text(title).font(.headline)
            Text(text).foregroundStyle(StudioStyle.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }.padding(10)
    }

    @ViewBuilder private func previewDetail(_ value: VersionPreview) -> some View {
        let index = max(0, min(slide, value.pages.count - 1))
        let page = value.pages[index]
        let current = otherDocuments ? nil : model.project.locate(page.id).map { model.project[$0] }
        let useCurrent = compare && current != nil
        let shown = useCurrent ? (current ?? page) : page
        let project = useCurrent ? model.project : value.project
        let assets = useCurrent ? model.assets : value.assets
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(value.version.name).font(.title3.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(value.project.kind == .show ? L("演出工程", "Show") : L("独立游戏", "Standalone Game"))
                    .font(.caption).foregroundStyle(StudioStyle.muted)
            }
            if !otherDocuments && value.project.title != model.project.title {
                Text(L("版本中的文稿名为“\(value.project.title)”", "Document title in this version: “\(value.project.title)”"))
                    .font(.callout).foregroundStyle(StudioStyle.muted).lineLimit(2).help(value.project.title)
            }
            HStack(spacing: 8) {
                GlyphButton(icon: "chevron.left", hint: L("上一页", "Previous Slide")) { slide = index - 1 }
                    .disabled(index == 0)
                Picker(L("预览页面", "Preview Slide"), selection: $slide) {
                    ForEach(value.pages.indices, id: \.self) { i in
                        Text("\(i + 1)  " + value.pages[i].name).tag(i)
                    }
                }.labelsHidden().frame(maxWidth: .infinity)
                GlyphButton(icon: "chevron.right", hint: L("下一页", "Next Slide")) { slide = index + 1 }
                    .disabled(index + 1 >= value.pages.count)
                if current != nil {
                    Picker(L("对照", "Compare"), selection: $compare) {
                        Text(L("此版本", "Version")).tag(false)
                        Text(L("当前草稿", "Current")).tag(true)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 156)
                } else if !otherDocuments {
                    Text(L("此版本独有", "Only in This Version")).font(.caption).foregroundStyle(StudioStyle.accent)
                }
            }
            Image(nsImage: assets.thumbnail(project.resolvedPage(shown)))
                .resizable().aspectRatio(3.2, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityLabel((useCurrent ? L("当前草稿 · ", "Current draft · ") : L("版本预览 · ", "Version preview · ")) + shown.name)
            HStack {
                Text(shown.name).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(L("\(shown.layers.count) 个图层", "Layers: \(shown.layers.count)"))
            }.font(.caption).foregroundStyle(StudioStyle.muted)
            if !shown.notes.isEmpty {
                Text(shown.notes).font(.callout).lineLimit(3).textSelection(.enabled).help(shown.notes)
            }
            Line()
            if let changes = value.changes {
                changeSummary(changes, same: model.project == value.project)
            } else {
                Text(value.project.title).font(.headline).textSelection(.enabled)
                Text(L("如需继续编辑，请另存副本，然后从“文件”菜单打开副本。",
                       "To continue editing, save a copy and open it from the File menu."))
                    .foregroundStyle(StudioStyle.muted)
            }
        }
    }

    private func changeSummary(_ changes: ProjectVersionChanges, same: Bool) -> some View {
        return VStack(alignment: .leading, spacing: 8) {
            Text(same ? L("与当前草稿相同", "Matches the Current Draft") : L("恢复后将发生的变化", "Changes If Restored")).font(.headline)
            if !same {
                pageChanges(changes.added, label: L("新增", "Added"))
                pageChanges(changes.removed, label: L("移除", "Removed"))
                pageChanges(changes.edited, label: L("修改", "Edited"))
                if changes.reordered { Text(L("页面顺序或所属场景有变化", "Slide order or scene placement will change.")) }
                if changes.changedSettings { Text(L("文稿设置或幕与场景有变化", "Document settings, acts or scenes will change.")) }
                let added = changes.addedAssets, removed = changes.removedAssets, edited = changes.editedAssets
                if added + removed + edited > 0 {
                    Text(L("素材 · 新增 \(added) · 移除 \(removed) · 修改 \(edited)", "Assets · \(added) added · \(removed) removed · \(edited) edited"))
                }
            }
        }.font(.callout).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func pageChanges(_ pages: [StagePage], label: String) -> some View {
        if !pages.isEmpty {
            let names = pages.prefix(5).map(\.name).joined(separator: L("、", ", ")) + (pages.count > 5 ? "…" : "")
            HStack(alignment: .firstTextBaseline) {
                Text(label + " · " + slideCountLabel(pages.count)).fontWeight(.medium)
                Text(names).foregroundStyle(StudioStyle.muted).lineLimit(2)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if !otherDocuments {
                GlyphButton(icon: "trash", hint: L("移至废纸篓…", "Move to Trash…")) {
                    if let choice { prompt = .trash(choice) }
                }.disabled(!allowed || choice == nil)
                GlyphButton(icon: "pencil", hint: L("重命名版本…", "Rename Version…")) {
                    if let choice { revisedName = choice.name; prompt = .rename(choice) }
                }.disabled(!allowed || choice == nil)
            }
            if let operation {
                ProgressView().controlSize(.small)
                Text(operation).lineLimit(1)
            } else if !otherDocuments, !draftName.isEmpty, (try? ProjectVersions.checkedName(draftName)) == nil {
                Text(L("版本名须为 1 至 100 个字符的单行文字。", "Use a single line of 1 to 100 characters."))
                    .foregroundStyle(StudioStyle.danger).lineLimit(2)
            } else {
                let count = visible.count
                let text = status.isEmpty ? L("本机版本 · \(count)", "On This Mac · \(count)") : status
                Text(text).foregroundStyle(StudioStyle.muted).lineLimit(2).help(text)
            }
            Spacer(minLength: 4)
            Button(L("另存副本…", "Save a Copy…"), action: saveCopy)
                .buttonStyle(StudioButtonStyle()).disabled(!allowed || !ready)
                .help(L("保留当前草稿，另存一份拥有独立版本历史的文稿。", "Keep the current draft and create a separate document with its own version history."))
            if !otherDocuments {
                Button(L("恢复此版本…", "Restore Version…")) { if let choice { prompt = .restore(choice) } }
                    .buttonStyle(StudioButtonStyle()).disabled(!allowed || !ready || preview?.project == model.project)
            }
            Button(L("完成", "Done")) { dismiss() }.keyboardShortcut(.cancelAction)
                .buttonStyle(StudioButtonStyle(primary: true)).disabled(operation != nil)
        }.font(.callout).padding(.horizontal, 18).frame(height: 58).background(StudioStyle.panel)
    }

    @ViewBuilder private func promptActions(_ item: VersionPrompt) -> some View {
        switch item {
        case .restore(let version):
            Button(L("恢复版本", "Restore Version")) { restore(version) }
            Button(L("取消", "Cancel"), role: .cancel) {}
        case .trash(let version):
            Button(L("移至废纸篓", "Move to Trash"), role: .destructive) { trash(version) }
            Button(L("取消", "Cancel"), role: .cancel) {}
        case .rename(let version):
            TextField(L("版本名称", "Version Name"), text: $revisedName)
            Button(L("重命名", "Rename")) { rename(version) }
                .disabled((try? ProjectVersions.checkedName(revisedName)) == nil)
            Button(L("取消", "Cancel"), role: .cancel) {}
        case .failure:
            Button(L("好", "OK"), role: .cancel) {}
        }
    }

    private func reload(selecting id: UUID? = nil) async {
        let project = model.project, override = root, other = otherDocuments
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                let store = try ProjectVersions(for: project, root: override)
                return (store, try other ? store.otherDocuments() : store.catalog())
            }.value
            guard document == model.documentID, !Task.isCancelled, other == otherDocuments else { return }
            loadError = nil
            library = result.0
            catalog = result.1
            selected = visible.first { $0.id == id }?.id ?? visible.first?.id
        } catch {
            guard document == model.documentID, !Task.isCancelled, other == otherDocuments else { return }
            library = nil
            catalog = ProjectVersionCatalog()
            selected = nil
            loadError = error.localizedDescription
        }
        generation = UUID()
    }

    private func loadPreview() async {
        preview = nil
        previewError = nil
        compare = false
        guard let library, let item = choice else { return }
        let current = model.project, other = otherDocuments
        do {
            // 方向键快速浏览时，仅为最后停留的选项复制和校验媒体。
            try await Task.sleep(nanoseconds: 120_000_000)
            let (opened, changes) = try await reader.load(item, from: library, comparing: other ? nil : current)
            guard !Task.isCancelled, choice == item, document == model.documentID, other == otherDocuments else { return }
            let pages = opened.project.pages
            slide = other ? 0 : pages.firstIndex { $0.id == model.pageID } ?? 0
            preview = VersionPreview(version: item, project: opened.project, pages: pages,
                                     assets: StudioAssets(store: opened.store),
                                     changes: changes)
        } catch {
            guard !Task.isCancelled, choice == item else { return }
            previewError = error.localizedDescription
        }
    }

    /// 磁盘读写和哈希计算在后台。恢复前再次校验版本及素材，不依赖较早的缩略图缓存。
    private func perform<T>(_ label: String, work: @escaping @Sendable () throws -> T,
                            finish: @escaping (T) async throws -> Void) {
        guard allowed else { return }
        operation = label
        status = ""
        Task {
            defer { operation = nil }
            do {
                let result = try await Task.detached(priority: .userInitiated, operation: work).value
                guard model.documentID == document, model.activeSheet == .versionHistory else { return }
                try await finish(result)
            } catch {
                prompt = .failure(error.localizedDescription)
                await reload(selecting: selected)
            }
        }
    }

    private func saveVersion() {
        guard canSave, let library else { return }
        model.finishDirectEditing()
        let project = model.project, store = model.assets.store, name = draftName
        perform(L("正在保存版本…", "Saving version…")) {
            try library.create(project, assets: store, named: name)
        } finish: { item in
            draftName = ""
            query = ""
            status = L("版本已存到本机", "Version saved on this Mac")
            await reload(selecting: item.id)
        }
    }

    private func restore(_ version: ProjectVersion) {
        guard !otherDocuments, let library, choice == version, ready else { return }
        let project = model.project, store = model.assets.store
        perform(L("正在保护草稿并恢复版本…", "Saving the draft and restoring…")) {
            try library.prepareRestore(version, current: project, assets: store)
        } finish: { prepared in
            try model.applyVersionRestore(prepared, document: document)
            dismiss()
        }
    }

    private func rename(_ version: ProjectVersion) {
        guard !otherDocuments, let library, choice == version else { return }
        let name = revisedName
        perform(L("正在重命名…", "Renaming…")) {
            try library.rename(version, to: name)
        } finish: { item in
            query = ""
            await reload(selecting: item.id)
        }
    }

    private func trash(_ version: ProjectVersion) {
        guard !otherDocuments, let library, choice == version else { return }
        let original = model.fileURL
        perform(L("正在移至废纸篓…", "Moving to Trash…")) {
            try library.trash(version, protecting: original)
        } finish: { _ in
            status = L("版本已移至废纸篓", "Version moved to Trash")
            await reload()
        }
    }

    private func saveCopy() {
        guard let library, let version = choice, ready else { return }
        let panel = NSSavePanel()
        panel.title = L("另存此版本为副本", "Save a Copy of This Version")
        panel.allowedContentTypes = version.kind == .show ? [.stageShow] : [.stageGame]
        panel.canCreateDirectories = true
        panel.treatsFilePackagesAsDirectories = false
        let name = version.name.replacingOccurrences(of: "/", with: "／").replacingOccurrences(of: ":", with: "：")
        panel.nameFieldStringValue = String(name.prefix(50)) + "." + version.kind.fileExtension
        if let url = model.fileURL { panel.directoryURL = url.deletingLastPathComponent() }
        guard panel.runModal() == .OK, let url = panel.url, model.documentID == document else { return }
        do { try model.tabs?.protect(url) }
        catch { status = error.localizedDescription; return }
        let original = model.fileURL, other = otherDocuments
        perform(L("正在另存副本…", "Saving a copy…")) {
            try library.export(version, to: url, protecting: original, fromOtherDocument: other)
        } finish: { _ in
            status = L("已另存为 \(url.lastPathComponent)", "Saved as \(url.lastPathComponent)")
        }
    }
}
