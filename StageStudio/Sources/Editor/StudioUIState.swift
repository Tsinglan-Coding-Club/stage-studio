import AppKit
import SwiftUI

/// 不进入工程、撤销历史或演出快照的临时界面状态。
final class StudioUIState {
    var languageChanged: (() -> Void)?
    var selectedSlides = Set<UUID>()
    private var deferred: (document: UUID, page: UUID, action: () -> Void)?
    func schedule(for model: EditorStore, _ action: @escaping () -> Void) {
        deferred = (model.documentID, model.pageID, action)
    }
    func finish(in model: EditorStore) {
        let queued = deferred
        deferred = nil
        selectedSlides.removeAll()
        guard let queued, queued.document == model.documentID, queued.page == model.pageID,
              model.player == nil, model.activeSheet == nil, model.libraryMode == nil,
              model.issue == nil else { return }
        queued.action()
    }
}

extension EditorStore {
    // 画布有自己的 TextKit 编辑器。检查器、搜索框等使用窗口共享的 field editor。
    func hasComposition(in responder: NSResponder?) -> Bool {
        inlineView?.hasMarkedText() == true || (responder as? NSTextView)?.hasMarkedText() == true
    }
    var canSwitchLanguage: Bool {
        guard player == nil, libraryMode == nil, activeSheet == nil || activeSheet == .preferences,
              activeGestureID == nil, issue == nil, silentShowStart == nil else { return false }
        return !hasComposition(in: NSApp?.keyWindow?.firstResponder)
    }

    /// 语言菜单只在编辑时可用。保留演出稿和使用者选区，避免在中文输入法选字时销毁输入控件。
    @discardableResult func setInterfaceLanguage(_ language: StudioLanguage,
                                                 defaults: UserDefaults? = .standard) -> Bool {
        guard canSwitchLanguage else { return false }
        guard language != StudioLanguage.current else { return true }
        StudioLanguage.current = language
        defaults?.set(language.rawValue, forKey: StudioLanguage.preferenceKey)
        refreshDocumentLanguage()
        studioUI.languageChanged?()
        objectWillChange.send()
        return true
    }

    var canOpenEditorTool: Bool {
        welcome == nil && player == nil && activeSheet == nil && libraryMode == nil && issue == nil &&
        activeGestureID == nil && silentShowStart == nil && !hasComposition(in: NSApp?.keyWindow?.firstResponder)
    }
    func requestCommands() {
        guard canOpenEditorTool else { return }
        finishDirectEditing()
        stopSimulation()
        activeSheet = .commands
    }
    func performAfterCommands(_ action: @escaping () -> Void) {
        guard activeSheet == .commands else { return }
        studioUI.schedule(for: self, action)
        activeSheet = nil
    }

    func requestTransitionGallery() {
        guard canOpenEditorTool, canStructure, !editingGame, let selected = currentCommandPage else { return }
        finishDirectEditing()
        if selected.id != pageID { selectPage(selected.id) }
        activeSheet = .transitionGallery
    }

    var canBatchTransitions: Bool {
        guard canStructure, !editingGame, project.pages.count > 1 else { return false }
        if !showPageBrowser { return true }
        guard let selected = browserSelection, selected.count > 1 else { return false }
        return selected.isSubset(of: Set(project.pages.map(\.id)))
    }
    func requestTransitionBatch(targets: Set<UUID> = []) {
        guard canBatchTransitions, activeGestureID == nil, issue == nil,
              player == nil, libraryMode == nil else { return }
        if activeSheet == .transitionGallery {
            studioUI.schedule(for: self) { [weak self] in self?.requestTransitionBatch(targets: targets) }
            activeSheet = nil
            return
        }
        guard canOpenEditorTool else { return }
        finishDirectEditing()
        let ids = targets.isEmpty && showPageBrowser ? browserSelection ?? [] : targets
        let valid = ids.intersection(project.pages.map(\.id))
        // 失效的明确选区不能回退为“本场景”或“全剧”。
        guard ids.isEmpty || (valid == ids && !valid.subtracting([pageID]).isEmpty) else { return }
        studioUI.selectedSlides = valid
        activeSheet = .transitionBatch
    }

    func finishStudioSheet() {
        sheetDidClose()
        studioUI.finish(in: self)
    }
}

struct StudioLanguagePicker: View {
    @ObservedObject var model: EditorStore
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "globe").foregroundStyle(StudioStyle.muted)
            Picker(L("界面语言", "Interface Language"), selection: Binding(
                get: { StudioLanguage.current },
                set: { _ = model.setInterfaceLanguage($0) }
            )) {
                ForEach(StudioLanguage.allCases) { lang in Text(verbatim: lang.nativeName).tag(lang) }
            }.pickerStyle(.segmented).labelsHidden().frame(width: 172)
        }
        .disabled(!model.canSwitchLanguage)
        .help(L("只改变本机界面语言，保留原有的演出内容。", "Change this Mac’s interface language. Show content stays as written."))
    }
}
