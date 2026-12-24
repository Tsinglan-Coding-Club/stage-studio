import AppKit
import Combine
import SwiftUI

/// 一个窗口共享设备和系统菜单。工程、素材池、选区、撤销栈与恢复副本都归各自文稿。
final class StudioTabs: ObservableObject {
    private(set) var documents: [EditorStore]
    private(set) var tools: [StudioToolTab] = []
    private(set) var selectedID: UUID
    weak var window: NSWindow?
    weak var agentCoordinator: AgentCollaborationCoordinator?
    var configure: ((EditorStore) -> Void)?
    var activated: (() -> Void)?
    var titleChanged: (() -> Void)?
    var onDocumentOpened: ((URL) -> Void)?
    var askAboutDraft: (StudioToolTab) -> Bool = StudioTabs.confirmDiscard
    var askAboutDocument: (EditorStore) -> Bool = { $0.askBeforeReplacing() }
    private var switching = false
    private var confirming = false
    private var pendingSave: (id: UUID, asCopy: Bool)?

    var activeTool: StudioToolTab? { tools.first { $0.id == selectedID } }
    var document: EditorStore {
        activeTool?.owner ?? documents.first(where: { $0.documentID == selectedID }) ?? documents[0]
    }
    var focused: EditorStore { activeTool?.editor ?? document }
    var ids: [UUID] {
        documents.flatMap { doc in [doc.documentID] + tools.filter { $0.owner === doc }.map(\.id) }
    }
    var canNavigate: Bool {
        let doc = document
        return !switching && !confirming && focused.player == nil && focused.issue == nil &&
            doc.player == nil && doc.activeSheet == nil && doc.libraryMode == nil && doc.silentShowStart == nil &&
            doc.activeGestureID == nil && !doc.hasComposition(in: window?.firstResponder) &&
            NSApp?.modalWindow == nil && window?.attachedSheet == nil
    }
    var hasUnsavedContent: Bool { document.dirty || tools.contains { $0.owner === document && $0.dirty } }

    init(_ initial: EditorStore) {
        documents = [initial]
        selectedID = initial.documentID
        initial.tabs = self
    }
    func title(for model: EditorStore) -> String {
        let name = model.fileURL?.deletingPathExtension().lastPathComponent ?? model.project.title
        let matches = documents.filter { ($0.fileURL?.deletingPathExtension().lastPathComponent ?? $0.project.title) == name }
        if matches.count > 1, let index = matches.firstIndex(where: { $0 === model }) {
            return name + " · \(index + 1)"
        }
        return name
    }
    func changed() {
        objectWillChange.send()
        titleChanged?()
    }
    private func prepareToLeave() {
        document.finishDirectEditing()
        document.finishGesture()
        window?.makeFirstResponder(nil)
        document.stopSimulation()
        document.timelineAudition.stop()
        activeTool?.editor.toolIsActive = false
    }

    /// 文件身份按真实路径/文件系统编号判断。另存后项目本身的 UUID 可以相同。
    static func sameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        let a = lhs.standardizedFileURL.resolvingSymlinksInPath()
        let b = rhs.standardizedFileURL.resolvingSymlinksInPath()
        if a.path == b.path { return true }
        let keys: Set<URLResourceKey> = [.fileResourceIdentifierKey]
        guard let x = try? a.resourceValues(forKeys: keys).fileResourceIdentifier,
              let y = try? b.resourceValues(forKeys: keys).fileResourceIdentifier else { return false }
        return x.isEqual(y)
    }
    func existing(_ url: URL) -> EditorStore? {
        documents.first { $0.fileURL.map { Self.sameFile($0, url) } ?? false }
    }
    func protect(_ url: URL, saving model: EditorStore? = nil) throws {
        let target = url.standardizedFileURL.resolvingSymlinksInPath().path
        for other in documents {
            guard let file = other.fileURL else { continue }
            let open = file.standardizedFileURL.resolvingSymlinksInPath().path
            if Self.sameFile(file, url) {
                if model === other { continue }
            } else if !target.hasPrefix(open + "/") && !open.hasPrefix(target + "/") { continue }
            throw StudioError.invalid(L("“\(title(for: other))”已在标签页中打开。请选择另一个保存位置。",
                                        "“\(title(for: other))” is open in a tab. Choose a different location."))
        }
    }

    /// 成功读取和校验后才添加标签，取消修复或打开失败不会触碰原稿。
    @discardableResult func open(_ url: URL, allowRepair: Bool = true) throws -> EditorStore? {
        guard canNavigate else { return nil }
        if let current = existing(url) {
            current.recentProjects.record(url, title: current.project.title)
            activate(current.documentID)
            return current
        }
        let loaded = try EditorStore.blank()
        let before = loaded.documentID
        try loaded.open(url, allowRepair: allowRepair)
        guard before != loaded.documentID else { return nil }
        add(loaded)
        if let opened = loaded.fileURL { onDocumentOpened?(opened) }
        return loaded
    }
    @discardableResult func newDocument(example: Bool = false, english: Bool = StudioLanguage.isEnglish,
                                        sparks: Bool = false) throws -> EditorStore? {
        guard canNavigate else { return nil }
        let created = try example ? EditorStore.example(english: english) : EditorStore.blank()
        if sparks { try created.newSparksShow(english: english) }
        add(created)
        return created
    }
    func recover(_ project: StageProject, assets: StudioAssets, candidate: RecoveryCandidate) throws {
        let copy = try EditorStore(project: project, assets: assets)
        copy.markRecovered()
        add(copy)
        copy.recovery?.adopted(candidate)
    }
    func add(_ new: EditorStore) {
        guard !documents.contains(where: { $0 === new }), focused.player == nil else { return }
        let previous = document
        new.recentProjects = previous.recentProjects
        if let file = new.fileURL { new.recentProjects.record(file, title: new.project.title) }
        new.tabs = self
        configure?(new)
        documents.append(new)
        let replaceWelcome = previous.welcome == .startup && !previous.dirty && previous.fileURL == nil
        select(new.documentID)
        if replaceWelcome {
            documents.removeAll { $0 === previous }
            release(previous)
            changed()
        }
    }
    func activate(_ id: UUID) {
        guard canNavigate, ids.contains(id) else { return }
        select(id)
    }
    func cycle(_ direction: Int) {
        let order = ids
        guard order.count > 1, let index = order.firstIndex(of: selectedID) else { return }
        activate(order[(index + (direction < 0 ? -1 : 1) + order.count) % order.count])
    }
    private func select(_ id: UUID) {
        let previous = document
        if selectedID == id {
            previous.resumeFromWelcome()
            return
        }
        switching = true
        prepareToLeave()
        let old = focused
        previous.resumeFromWelcome()
        selectedID = id
        let current = document
        if current !== previous {
            current.inheritClipboard(from: previous)
            current.syncDeviceSettings(from: previous)
            current.refreshDocumentLanguage()
        }
        if let tool = activeTool {
            tool.editor.syncDeviceSettings(from: current)
            tool.editor.toolIsActive = true
        }
        if old !== focused { old.hub = nil }
        switching = false
        activated?()
        changed()
    }
    func edit(_ kind: StudioToolKind, in owner: EditorStore, workspace: Int = 0) throws {
        guard canNavigate, owner === document, activeTool == nil, owner.welcome == nil else { return }
        owner.finishDirectEditing()
        let key = kind == .path ? owner.layerID : nil
        if let existing = tools.first(where: {
            $0.owner === owner && $0.kind == kind && $0.source.id == owner.pageID && $0.selectedLayer == key
        }) {
            if kind == .score {
                if existing.editor.scoreTool != workspace {
                    existing.editor.scoreTool = workspace
                } else {
                    // 可能已经在工具里手动切换过工作区。重复执行同一入口也要定位，
                    // 直接点标签则原样恢复上次的视图与输入位置。
                    NotificationCenter.default.post(name: .studioNavigateScore, object: existing.editor)
                }
            }
            select(existing.id)
            return
        }
        let tab = try StudioToolTab(owner: owner, kind: kind, workspace: workspace)
        tools.append(tab)
        configure?(tab.editor)
        if kind == .captions { owner.captionCueID = nil }
        select(tab.id)
    }

    /// 应用按钮与 ⌘S 走同一个校验入口。校验未通过时保留原标签及其输入。
    func save(asCopy: Bool = false) {
        guard canNavigate else { return }
        if let tool = activeTool {
            window?.makeFirstResponder(nil)
            pendingSave = (tool.id, asCopy)
            defer { pendingSave = nil }
            NotificationCenter.default.post(name: .studioSubmitTool, object: tool.editor)
        } else { _ = document.requestSave(asCopy: asCopy) }
    }
    func apply(_ tab: StudioToolTab, changeMusic: Bool = false) {
        guard activeTool === tab, tab.editor.player == nil, tab.owner.player == nil else { return }
        do {
            try tab.commit()
            let owner = tab.owner
            let save = pendingSave?.id == tab.id ? pendingSave?.asCopy : nil
            removeTool(tab)
            if changeMusic {
                if owner.pageID != tab.source.id { owner.selectPage(tab.source.id) }
                if let track = owner.page.musicLayer { owner.presentMusicReplacement(track.id) }
                else { owner.insertMedia(.music) }
            } else if let save { _ = owner.requestSave(asCopy: save) }
        } catch {
            tab.copyPage = try? tab.merging(into: tab.source)
            if let loc = tab.editor.project.locate(tab.source.id) {
                tab.editor.state.project[loc] = tab.source
            }
            tab.editor.issue = error.localizedDescription
        }
    }
    func copyDraft(_ tab: StudioToolTab) {
        guard activeTool === tab, let page = tab.copyPage, tab.editor.player == nil,
              let location = tab.editor.project.locate(tab.source.id) else { return }
        tab.editor.report {
            var project = tab.editor.project
            project[location] = page
            project.title += L(" 草稿副本", " Draft Copy")
            project = project.pruned()
            let pool = try PackageStore()
            _ = try pool.mergeAssets(from: tab.editor.assets.store, assets: project.assets)
            let copy = try EditorStore(project: project, assets: StudioAssets(store: pool))
            copy.selectPage(page.id)
            copy.markRecovered()
            copy.showInfo(L("已从工具打开时的工程和草稿新建副本，请另存。", "Made a copy from the original snapshot and your draft. Save it as a new document."))
            add(copy)
            removeTool(tab)
        }
    }
    func close(_ id: UUID) {
        guard canNavigate, ids.contains(id) else { return }
        window?.makeFirstResponder(nil)
        if let tab = tools.first(where: { $0.id == id }) {
            if tab.dirty && !askAboutDraft(tab) { select(tab.id); return }
            removeTool(tab)
            return
        }
        guard let target = documents.first(where: { $0.documentID == id }),
              let index = documents.firstIndex(where: { $0 === target }) else { return }
        if documents.count == 1 && target.welcome == .startup { window?.performClose(nil); return }
        guard confirm([target]) else { return }
        if documents.count == 1 {
            do {
                let blank = try EditorStore.blank()
                blank.welcome = .startup
                add(blank)
            } catch { target.issue = error.localizedDescription; return }
        } else if document === target {
            let next = index + 1 < documents.count ? index + 1 : index - 1
            select(documents[next].documentID)
        }
        for tab in tools where tab.owner === target { tab.stopRecovery() }
        tools.removeAll { $0.owner === target }
        documents.removeAll { $0 === target }
        release(target)
        changed()
    }
    func closeAppliedTools(for owner: EditorStore) {
        guard canNavigate else { return }
        let clean = tools.filter { $0.owner === owner && !$0.dirty }
        guard !clean.isEmpty else { return }
        for tab in clean { removeTool(tab) }
    }
    func closeOtherDocuments(keeping keep: EditorStore) {
        guard canNavigate else { return }
        let others = documents.filter { $0 !== keep }
        guard !others.isEmpty, confirm(others) else { return }
        if document !== keep || activeTool != nil { select(keep.documentID) }
        for target in others {
            for tab in tools where tab.owner === target { tab.stopRecovery() }
            tools.removeAll { $0.owner === target }
            documents.removeAll { $0 === target }
            release(target)
        }
        changed()
    }
    func locateSource(for tab: StudioToolTab) {
        guard canNavigate, documents.contains(where: { $0 === tab.owner }) else { return }
        select(tab.owner.documentID)
        if tab.owner.project.locate(tab.source.id) != nil {
            tab.owner.selectPage(tab.source.id)
            if let layer = tab.selectedLayer, tab.owner.page.layers.contains(where: { $0.id == layer }) {
                tab.owner.selectLayer(layer)
            }
        }
    }
    func applyFromMenu(_ tab: StudioToolTab) {
        guard canNavigate, tools.contains(where: { $0 === tab }) else { return }
        select(tab.id)
        window?.makeFirstResponder(nil)
        NotificationCenter.default.post(name: .studioSubmitTool, object: tab.editor)
    }
    func reorderDocument(from sourceID: UUID, before targetID: UUID) {
        guard canNavigate, sourceID != targetID,
              let from = documents.firstIndex(where: { $0.documentID == sourceID }),
              let dest = documents.firstIndex(where: { $0.documentID == targetID }) else { return }
        let moving = documents.remove(at: from)
        documents.insert(moving, at: from < dest ? dest - 1 : dest)
        changed()
    }
    private func removeTool(_ tab: StudioToolTab) {
        if activeTool === tab { select(tab.owner.documentID) }
        tab.editor.stopSimulation()
        tab.stopRecovery()
        tools.removeAll { $0 === tab }
        changed()
    }
    private static func confirmDiscard(_ tab: StudioToolTab) -> Bool {
        let alert = NSAlert()
        alert.messageText = L("放弃“\(tab.kind.title)”中未应用的修改？", "Discard changes in “\(tab.kind.title)”?")
        alert.informativeText = L("“\(tab.owner.project.title)”的“\(tab.source.name)”还有草稿。选择继续编辑可返回标签页并应用修改。",
                                 "There’s an unapplied draft for “\(tab.source.name)” in “\(tab.owner.project.title)”. Keep editing to review and apply it.")
        alert.addButton(withTitle: L("继续编辑", "Keep Editing"))
        alert.addButton(withTitle: L("放弃草稿", "Discard Draft")).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
    /// 先询问所有文稿。任一步取消，都不销毁之前选择过放弃的草稿及其恢复副本。
    private func confirm(_ targets: [EditorStore]) -> Bool {
        guard !confirming else { return false }
        confirming = true
        defer { confirming = false }
        document.finishDirectEditing()
        window?.makeFirstResponder(nil)
        for owner in targets {
            for tab in tools where tab.owner === owner && tab.dirty {
                if !askAboutDraft(tab) { select(tab.id); return false }
            }
        }
        for owner in targets where owner.dirty {
            if owner !== document || activeTool != nil { select(owner.documentID) }
            if !askAboutDocument(owner) {
                for target in targets { target.discardOnReplacement = nil }
                return false
            }
        }
        return true
    }
    func confirmAll() -> Bool {
        guard canNavigate else { return false }
        return confirm(documents)
    }
    private func release(_ owner: EditorStore) {
        if owner.discardOnReplacement == owner.documentID { owner.recovery?.discardChanges() }
        owner.endPlayback()
        owner.stopSimulation()
        try? owner.recovery?.close()
        owner.hub = nil
        owner.tabs = nil
    }
    func shutdown() {
        for tab in tools { tab.stopRecovery(); tab.editor.stopSimulation(); tab.editor.endPlayback() }
        for owner in documents { release(owner) }
    }
}

extension EditorStore {
    func syncDeviceSettings(from other: EditorStore) {
        silent = other.silent
        preferredAudioUID = other.preferredAudioUID
        stretch = other.stretch
        localCalibration = other.localCalibration
        displayNumber = other.displayNumber
        button = other.button
        controllerNames = other.controllerNames
        controllerStatus = other.controllerStatus
    }
}

extension StudioTabs {
    @discardableResult func openFiles(_ urls: [URL]) -> Bool {
        guard canNavigate else { return false }
        var failed: [String] = []
        var success = false
        for url in urls {
            do { if try open(url) != nil { success = true } }
            catch { failed.append(url.lastPathComponent + " · " + error.localizedDescription) }
        }
        if !failed.isEmpty { focused.issue = failed.joined(separator: "\n") }
        return success
    }
}
