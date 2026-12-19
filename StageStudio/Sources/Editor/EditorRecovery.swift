import AppKit
import Foundation
import Darwin

/// 编辑器与恢复存储的窄接口。调用方只在显式保存成功后确认备份；
/// 自动恢复从不调用 EditorStore.save，也从不写回记录中的原工程路径。
final class EditorRecovery {
    let root: URL?
    private weak var editor: EditorStore?
    private let queue = DispatchQueue(label: "studio.editor-recovery", qos: .utility)
    private let debounceInterval: TimeInterval
    // The following fields belong exclusively to queue after initialization.
    private var session: RecoveryStore?
    private var documentID: UUID
    private var sourceCandidate: RecoveryCandidate?
    private var sourceLease: RecoveryLease?
    private var closed = false
    private var lastDirty = false

    init(editor: EditorStore, root: URL? = nil, debounceInterval: TimeInterval = 0.8) throws {
        self.editor = editor
        self.root = root
        self.debounceInterval = debounceInterval
        self.documentID = editor.documentID
        self.lastDirty = editor.dirty
        let session = try RecoveryStore(root: root, debounceInterval: debounceInterval)
        self.session = session
        session.onError = { [weak editor] message in editor?.issue = message }
        if editor.dirty { changed() }
    }

    /// Hook: the final line of EditorStore.refreshDirty(), after publishing dirty.
    /// All data are captured on the UI thread; rotation and media I/O stay off it.
    func changed() {
        guard let editor else { return }
        let id = editor.documentID
        let project = editor.project
        let assets = editor.assets.store
        let url = editor.fileURL
        let dirty = editor.dirty
        queue.async { [self] in
            guard !closed else { return }
            do {
                if documentID != id || session == nil {
                    try session?.close(keepBackup: lastDirty)
                    session = nil
                    let next = try RecoveryStore(root: root, debounceInterval: debounceInterval)
                    next.onError = { [weak editor = self.editor] message in editor?.issue = message }
                    sourceLease = nil
                    session = next; documentID = id; sourceCandidate = nil
                }
                lastDirty = dirty
                // A clean state may be an undo to the baseline. Keep recovery of
                // that exact state if this session has prior edits; never treat
                // undo or document replacement as explicit save acknowledgment.
                if dirty || scheduledDocument == id {
                    session?.schedule(project, assets: assets, originalURL: url)
                    scheduledDocument = id
                }
            } catch { report(error) }
        }
    }
    private var scheduledDocument: UUID?

    /// Hook: AFTER save(to:) has completed successfully (never in defer).
    func didSave() { acknowledgeCurrentDocument() }
    /// Hook: only after the user explicitly chooses to discard changes.
    func discardChanges() { acknowledgeCurrentDocument() }

    private func acknowledgeCurrentDocument() {
        guard let id = editor?.documentID else { return }
        queue.async { [self] in
            guard !closed, documentID == id else { return }
            session?.acknowledgeSaved()
            scheduledDocument = nil
            lastDirty = false
            sourceLease = nil
            if let candidate = sourceCandidate {
                do { try RecoveryStore.discard(candidate); sourceCandidate = nil }
                catch { report(error) } // explicit save remains successful
            }
        }
    }

    /// Call after installing a recovered value into the existing editor. Its
    /// original backup remains intact until explicit save/discard succeeds.
    func adopted(_ candidate: RecoveryCandidate) {
        guard let id = editor?.documentID else { return }
        queue.async { [self] in
            guard !closed, documentID == id else { return }
            do { sourceLease = try RecoveryLease(candidate) } catch { report(error) }
            sourceCandidate = candidate
        }
        changed()
    }

    /// Tests/controlled shutdown only. Normal edits never wait for the disk.
    func flush() throws { try queue.sync { try session?.flush() } }
    func close(keepBackup: Bool = true) throws {
        try queue.sync {
            guard !closed else { return }
            closed = true
            defer { sourceLease = nil }
            try session?.close(keepBackup: keepBackup && lastDirty)
        }
    }

    private func report(_ error: Error) {
        DispatchQueue.main.async { [weak editor] in
            editor?.issue = L("恢复副本未能更新：\(error.localizedDescription)", "Couldn’t update the recovery copy: \(error.localizedDescription)")
        }
    }

    static func candidates(root: URL? = nil, completion: @escaping (Result<[RecoveryCandidate], Error>) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let result = Result { try RecoveryStore.available(root: root) }
            DispatchQueue.main.async { completion(result) }
        }
    }
    static func load(_ candidate: RecoveryCandidate) throws -> (StageProject, StudioAssets) {
        let lease = try RecoveryLease(candidate)
        defer { withExtendedLifetime(lease) {} }
        let store = try PackageStore()
        let project = try store.open(candidate.packageURL)
        return (project, StudioAssets(store: store))
    }
    static func discard(_ candidate: RecoveryCandidate) throws { try RecoveryStore.discard(candidate) }
    /// Keeping for later deliberately changes no file, timestamp or preference.
    static func keepForLater(_ candidate: RecoveryCandidate) {}

    /// AppDelegate supplies the adoption callback so recovery uses its existing
    /// window and existing unsaved-change guard. Never invoked automatically by
    /// tests, construction or a property observer.
    static func presentRecovery(in window: NSWindow? = nil, root: URL? = nil, showEmpty: Bool = false,
        adopt: @escaping (StageProject, StudioAssets, RecoveryCandidate) throws -> Void) {
        candidates(root: root) { result in
            switch result {
            case .failure(let error): showError(error, in: window)
            case .success(let items):
                guard !items.isEmpty else {
                    if showEmpty {
                        let alert = NSAlert()
                        alert.messageText = L("没有可恢复的副本", "No Recovery Copies")
                        alert.informativeText = L("目前没有上次中断留下的可恢复编辑。正在使用的编辑窗口不会列入此列表。", "There are no edits to recover from a previous session. Copies in use by open windows are excluded.")
                        alert.addButton(withTitle: L("好", "OK"))
                        respond(alert, in: window) { _ in }
                    }
                    return
                }
                present(items, in: window, root: root, adopt: adopt)
            }
        }
    }

    private static func present(_ items: [RecoveryCandidate], in window: NSWindow?, root: URL?,
        adopt: @escaping (StageProject, StudioAssets, RecoveryCandidate) throws -> Void) {
        let date = DateFormatter()
        if StudioLanguage.isEnglish { date.locale = Locale(identifier: "en_US") }
        date.dateStyle = .medium; date.timeStyle = .short
        let choices = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 450, height: 28))
        choices.addItems(withTitles: items.map { $0.title + L("　·　", "  ·  ") + date.string(from: $0.date) })
        let details = NSTextField(wrappingLabelWithString: "")
        details.frame = NSRect(x: 0, y: 0, width: 450, height: 52)
        func describe(_ candidate: RecoveryCandidate) {
            details.stringValue = candidate.originalURL.map { L("原工程：\($0.lastPathComponent)\n恢复将打开独立副本，不覆盖原文件。", "Original: \($0.lastPathComponent)\nRecovery opens a separate copy and keeps the original intact.") }
                ?? L("未命名工程\n恢复将打开独立副本，请另存为正式工程。", "Untitled document\nRecovery opens a separate copy. Save it as a new document.")
        }
        describe(items[0])
        let target = RecoveryChoiceTarget { describe(items[max(0, choices.indexOfSelectedItem)]) }
        choices.target = target; choices.action = #selector(RecoveryChoiceTarget.changed)
        let accessory = NSStackView(views: [choices, details])
        accessory.orientation = .vertical; accessory.alignment = .leading; accessory.spacing = 8
        accessory.frame = NSRect(x: 0, y: 0, width: 450, height: 88)
        let alert = NSAlert()
        alert.messageText = L("发现未保存的恢复副本", "Recover Unsaved Changes?")
        alert.informativeText = L("可恢复上次中断时的编辑，或保留副本稍后处理。恢复副本包含当时所需的素材。", "Recover your edits from the previous session or keep the copy for later. The copy includes the assets used at the time.")
        alert.accessoryView = accessory
        alert.addButton(withTitle: L("恢复副本", "Recover Copy"))
        alert.addButton(withTitle: L("稍后处理", "Later"))
        alert.addButton(withTitle: L("删除副本…", "Delete Copy…"))
        respond(alert, in: window) { response in
            _ = target // keep selection action alive throughout a sheet
            let candidate = items[max(0, choices.indexOfSelectedItem)]
            switch response {
            case .alertFirstButtonReturn:
                // Package copying/validation can involve a large video.
                DispatchQueue.global(qos: .utility).async {
                    let loaded = Result { try load(candidate) }
                    DispatchQueue.main.async {
                        do {
                            let (project, assets) = try loaded.get()
                            try adopt(project, assets, candidate)
                        } catch { showError(error, in: window) }
                    }
                }
            case .alertThirdButtonReturn:
                let confirm = NSAlert()
                confirm.alertStyle = .warning
                confirm.messageText = L("删除“\(candidate.title)”的恢复副本？", "Delete the recovery copy of “\(candidate.title)”?")
                confirm.informativeText = L("此操作仅删除所选恢复副本及其素材，无法撤销。原工程和其他恢复副本会保留。", "This permanently deletes the selected copy and its assets. The original document and other recovery copies will be kept.")
                confirm.addButton(withTitle: L("保留副本", "Keep Copy"))
                confirm.addButton(withTitle: L("删除恢复副本", "Delete Recovery Copy"))
                respond(confirm, in: window) { choice in
                    guard choice == .alertSecondButtonReturn else { return }
                    DispatchQueue.global(qos: .utility).async {
                        do { try discard(candidate) }
                        catch { DispatchQueue.main.async { showError(error, in: window) } }
                    }
                }
            default: keepForLater(candidate)
            }
        }
    }
    private static func respond(_ alert: NSAlert, in window: NSWindow?, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window { alert.beginSheetModal(for: window, completionHandler: completion) }
        else { completion(alert.runModal()) }
    }
    private static func showError(_ error: Error, in window: NSWindow?) {
        let alert = NSAlert(); alert.alertStyle = .warning
        alert.messageText = L("恢复副本暂时无法处理", "Can’t Access Recovery Copy")
        alert.informativeText = L("\(error.localizedDescription)\n原工程未被修改。", "\(error.localizedDescription)\nThe original document is unchanged.")
        alert.addButton(withTitle: L("好", "OK"))
        respond(alert, in: window) { _ in }
    }
}

private final class RecoveryChoiceTarget: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func changed() { action() }
}

/// Hold the original recovery session active while editing its independent copy.
/// This lease never changes the marker, head, package, or original user document.
private final class RecoveryLease {
    private var fd: Int32 = -1
    init(_ candidate: RecoveryCandidate) throws {
        let directory = candidate.packageURL.deletingLastPathComponent()
        guard directory.lastPathComponent == candidate.id.uuidString else {
            throw StudioError.invalid(L("恢复会话位置不匹配。", "The recovery session location doesn’t match."))
        }
        let path = directory.appendingPathComponent("active.lock")
        var current = URL(fileURLWithPath: "/")
        for part in path.pathComponents.dropFirst() {
            current.appendPathComponent(part)
            if let type = try? FileManager.default.attributesOfItem(atPath: current.path)[.type] as? FileAttributeType,
               type == .typeSymbolicLink, current.path != "/var", current.path != "/tmp" {
                throw StudioError.invalid(L("恢复会话包含符号链接，未打开。", "Can’t open a recovery session that contains a symbolic link."))
            }
        }
        fd = Darwin.open(path.path, O_RDWR | O_NOFOLLOW)
        guard fd >= 0 else { throw StudioError.invalid(L("恢复副本已不可访问，请刷新恢复列表。", "This recovery copy is no longer available. Refresh the list.")) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            Darwin.close(fd); fd = -1
            throw StudioError.invalid(L("此恢复副本已在其他窗口使用，请保留稍后处理。", "Another window is using this recovery copy. Keep it for later."))
        }
    }
    deinit { if fd >= 0 { flock(fd, LOCK_UN); Darwin.close(fd) } }
}
