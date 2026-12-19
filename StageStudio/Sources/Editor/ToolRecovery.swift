import Foundation

/// 每个工具持有独立恢复会话；固定打开时的工程与素材池，绝不写回源文稿。
/// 调用方在主线程提交完整页面（包括未解析文字的备注）。
final class ToolRecovery {
    private weak var owner: EditorStore?
    private let baseline: StageProject
    private let source: StagePage
    private let assets: PackageStore
    private let originalURL: URL?
    private let kind: StudioToolKind
    private let session: RecoveryStore
    private var lastPage: StagePage
    private var closed = false

    init(owner: EditorStore, source: StagePage, kind: StudioToolKind,
         root: URL? = nil, debounceInterval: TimeInterval = 0.8) throws {
        guard owner.project.locate(source.id) != nil else {
            throw StudioError.invalid(L("工具草稿的原页面已不存在。", "The source slide for this tool draft no longer exists."))
        }
        self.owner = owner
        baseline = owner.project
        self.source = source
        lastPage = source
        assets = owner.assets.store
        originalURL = owner.fileURL
        self.kind = kind
        session = try RecoveryStore(root: root, debounceInterval: debounceInterval)
        session.onError = { [weak owner] message in owner?.issue = message }
    }

    func update(_ page: StagePage) {
        guard !closed else { return }
        if page == source { clear(); return }
        guard page != lastPage else { return }
        do {
            guard page.id == source.id, let location = baseline.locate(source.id) else {
                throw StudioError.invalid(L("工具草稿的页面编号不匹配。", "The tool draft slide ID does not match."))
            }
            var snapshot = baseline
            snapshot[location] = page
            snapshot.title = baseline.title + " · " + kind.title + L("草稿", " Draft")
            // 失败时不推进恢复代次，保留上次完整且可打开的副本。
            // 未解析的高级分谱原文由调用方放在 notes，不受谱面校验影响。
            try snapshot.validateStructure()
            session.schedule(snapshot, assets: assets, originalURL: originalURL)
            lastPage = page
        } catch {
            DispatchQueue.main.async { [weak owner] in
                owner?.issue = L("工具草稿未能备份，已保留上次有效副本：\(error.localizedDescription)",
                                 "Couldn’t back up the tool draft. The last valid copy was kept: \(error.localizedDescription)")
            }
        }
    }

    /// 明确撤销回工具打开时的初始值，使排队中的旧草稿立即失效。
    func clear() {
        guard !closed else { return }
        lastPage = source
        session.acknowledgeSaved()
    }

    func flush() throws { try session.flush() }

    func close(keepBackup: Bool) throws {
        guard !closed else { return }
        closed = true
        try session.close(keepBackup: keepBackup)
    }
}
