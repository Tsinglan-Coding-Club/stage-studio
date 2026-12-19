import AppKit
import SwiftUI

enum StudioToolKind: CaseIterable {
    case score, captions, mixer, path
    var title: String {
        switch self {
        case .score: return L("节奏与乐谱", "Rhythm & Score")
        case .captions: return L("字幕与舞台提示", "Subtitles & Cues")
        case .mixer: return L("多音轨混音台", "Multitrack Mixer")
        case .path: return L("运动路径与曲线", "Motion Path & Easing")
        }
    }
    var icon: String {
        switch self {
        case .score: return "music.note.list"
        case .captions: return "captions.bubble"
        case .mixer: return "slider.horizontal.3"
        case .path: return "point.topleft.down.curvedto.point.bottomright.up"
        }
    }
    var sheet: EditorSheet {
        switch self {
        case .score: return .gameEditor
        case .captions: return .captions
        case .mixer: return .mixer
        case .path: return .motionPath
        }
    }
}

/// 工具读取打开当时的快照，借用原素材池。选中其他页面、重排或切换文稿都不会改变应用目标。
final class StudioToolTab: Identifiable {
    let id = UUID()
    let owner: EditorStore
    let ownerID: UUID
    let editor: EditorStore
    let kind: StudioToolKind
    let source: StagePage
    let selectedLayer: UUID?
    private(set) var dirty = false
    var scoreTopic: StudioTutorials.Topic?
    var recovery: ToolRecovery?
    private var recoveryWork: DispatchWorkItem?
    var copyPage: StagePage?
    var gameToApply: GameDocument?
    var changeMusic = false
    init(owner: EditorStore, kind: StudioToolKind, workspace: Int) throws {
        self.owner = owner
        self.kind = kind
        ownerID = owner.documentID
        source = owner.page
        selectedLayer = kind == .path ? owner.layerID : nil
        editor = try EditorStore(project: owner.project, assets: owner.assets)
        editor.state = owner.state
        editor.playhead = owner.playhead
        editor.scoreTool = workspace
        editor.captionCueID = owner.captionCueID
        editor.activeSheet = kind.sheet
        editor.toolTab = self
        editor.toolIsActive = false
    }
    var title: String {
        let page = owner.project.pages.firstIndex { $0.id == source.id }
        let index = page.map { String(format: "%02d", $0 + 1) } ?? "–"
        return index + " · " + kind.title
    }
    var detail: String {
        var names = [owner.fileURL?.lastPathComponent ?? owner.project.title, source.name]
        if let selectedLayer, let name = source.layers.first(where: { $0.id == selectedLayer })?.name { names.append(name) }
        if kind == .score, source.difficultySet != nil { names.append(source.difficultyName) }
        return names.joined(separator: "  ›  ")
    }
    func markDirty(_ value: Bool) {
        if value == dirty { return }
        dirty = value
        if !value {
            recoveryWork?.cancel()
            recoveryWork = nil
            recovery?.clear()
        }
        owner.tabs?.changed()
    }
    func checkpoint(_ page: StagePage) {
        markDirty(page != source)
        guard dirty, recovery != nil else { return }
        scheduleRecovery { page }
    }
    private func scheduleRecovery(_ build: @escaping () throws -> StagePage) {
        recoveryWork?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.dirty, let recovery = self.recovery else { return }
            do { recovery.update(try build()) }
            catch { self.editor.issue = error.localizedDescription }
            self.recoveryWork = nil
        }
        recoveryWork = item
        // 连续输入、拖动推子和曲线时，不在每一帧重建整份谱面。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
    }
    func checkpointScore(_ config: RhythmConfig, player: Int, text: String, nextText: String) {
        guard dirty, recovery != nil else { return }
        let page = source
        scheduleRecovery {
            try Self.recoveryPage(page, config: config, player: player, text: text, nextText: nextText)
        }
    }
    static func recoveryPage(_ source: StagePage, config: RhythmConfig, player: Int,
                             text: String, nextText: String) throws -> StagePage {
        var page = source
        guard var game = page.game, config.players.indices.contains(player) else { return page }
        let before = try game.settings.read(RhythmConfig.self)
        var copy = config
        let part = String(UnicodeScalar(65 + player)!)
        func preserve(_ field: String, _ raw: String) {
            if !page.notes.isEmpty { page.notes += "\n\n" }
            page.notes += L("未更新的文字分谱", "Unapplied part text") + " · " + part + " · " + field + "\n" + raw
        }
        do {
            let phrase = try config.resolvedPlayer(at: player).phrase
            let updated = try ScoreToken.preserving(text, existing: phrase)
            if updated != phrase {
                guard !updated.isEmpty, !updated.contains(where: { $0.isEmpty }) else { throw StudioError.invalid("") }
                try copy.setPhrase(updated, for: player)
            }
        } catch { preserve(L("主乐句", "Main phrase"), text) }
        do {
            copy.players[player].nextPhrase = nextText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              ? [] : try ScoreToken.preserving(nextText, existing: config.players[player].nextPhrase)
        } catch { preserve(L("接续乐句", "Next phrase"), nextText) }
        game.settings = try scorePatch(raw: game.settings, from: .storing(before), to: .storing(copy))
        if before.playerCount != copy.playerCount {
            game.visuals = EnsembleTemplate.adapted(source.game!.resolvedVisuals(ClapGameModule()), from: before.playerCount, to: copy.playerCount)
        }
        page.game = game
        return page
    }
    func stopRecovery() {
        recoveryWork?.cancel()
        recoveryWork = nil
        try? recovery?.close(keepBackup: false)
        recovery = nil
    }
    func closeScore() {
        if gameToApply != nil {
            owner.tabs?.apply(self, changeMusic: changeMusic)
            gameToApply = nil
        } else { owner.tabs?.close(id) }
        changeMusic = false
    }
    private var conflict: StudioError {
        .invalid(L("原页面或正在编辑的内容已改变，草稿仍在。请回到工程撤销冲突的修改，或保留草稿并将它应用到独立副本。",
                   "The slide or edited content changed. Your draft is still open. Undo the conflicting change in the show, or apply this draft to a separate copy."))
    }
    /// 只写工具负责的字段。其他标签修改过同一目标时不自动覆盖。
    func merging(into page: StagePage) throws -> StagePage {
        guard page.id == source.id, editor.pageID == source.id else { throw conflict }
        var result = page
        let draft = editor.page
        switch kind {
        case .score:
            guard var game = page.game, let old = source.game, let edited = gameToApply,
                  game.typeID == old.typeID, game.dataVersion == old.dataVersion,
                  edited.typeID == old.typeID, old.typeID == ClapGameModule().id,
                  page.difficultySet?.activeID == source.difficultySet?.activeID,
                  page.musicLayer?.assetID == source.musicLayer?.assetID, page.musicLayer?.id == source.musicLayer?.id,
                  page.layers.contains(where: { $0.kind == .game && !$0.locked }),
                  old.settings == game.settings else { throw conflict }
            let original = try old.settings.read(RhythmConfig.self)
            let next = try edited.settings.read(RhythmConfig.self)
            if original != next {
                let known = try JSONValue.storing(original)
                game.settings = Self.scorePatch(raw: old.settings, from: known, to: edited.settings)
                if original.playerCount != next.playerCount {
                    game.visuals = EnsembleTemplate.adapted(game.resolvedVisuals(ClapGameModule()),
                                                           from: original.playerCount, to: next.playerCount)
                }
                result.game = game
            }
        case .captions:
            guard source.subtitleTrack == page.subtitleTrack, source.stageCues == page.stageCues else { throw conflict }
            result.subtitleTrack = draft.subtitleTrack
            result.stageCues = draft.stageCues
            let validIDs = Set((result.stageCues ?? []).map(\.id))
            for layer in result.layers {
                if let trigger = layer.animationTrigger, trigger.kind == .stageCue,
                   let id = trigger.cueID, !validIDs.contains(id) { throw conflict }
            }
        case .mixer:
            guard MixerSettings(page) == MixerSettings(source),
                  page.layers.filter({ $0.kind.isMedia }).map(\.assetID) ==
                    source.layers.filter({ $0.kind.isMedia }).map(\.assetID) else { throw conflict }
            MixerSettings(draft).write(to: &result)
        case .path:
            guard let id = selectedLayer, let old = source.layers.first(where: { $0.id == id }),
                  let layer = draft.layers.first(where: { $0.id == id }),
                  let index = result.layers.firstIndex(where: { $0.id == id }),
                  result.layers[index] == old, !old.locked else { throw conflict }
            result.layers[index].transform = layer.transform
            result.layers[index].keyframes = layer.keyframes
            result.layers[index].stretchImage = layer.stretchImage
        }
        return result
    }

    /// 比较新旧已知字段，只把变化写回原始 JSON。无关的扩展字段与省略默认值原样保留。
    static func scorePatch(raw: JSONValue, from before: JSONValue, to after: JSONValue) -> JSONValue {
        if before == after { return raw }
        switch (raw, before, after) {
        case (.object(var result), .object(let old), .object(let next)):
            for key in Set(old.keys).union(next.keys) where old[key] != next[key] {
                if let current = result[key], let a = old[key], let b = next[key] {
                    result[key] = scorePatch(raw: current, from: a, to: b)
                } else { result[key] = next[key] }
            }
            return .object(result)
        case (.array(let original), .array(let old), .array(let next)) where original.count == old.count && old.count == next.count:
            return .array(next.indices.map { scorePatch(raw: original[$0], from: old[$0], to: next[$0]) })
        default: return after
        }
    }
    func commit() throws {
        guard owner.documentID == ownerID, owner.player == nil, editor.player == nil,
              let loc = owner.project.locate(source.id) else { throw conflict }
        let current = owner.project[loc]
        let revised = try merging(into: current)
        if revised != current {
            var check = owner.project
            check[loc] = revised
            try check.validateStructure()
            let tool = kind
            owner.edit(tool.title) { $0.project[loc] = revised }
            owner.normalizeInspector()
        }
        if kind == .captions && owner.pageID == source.id { owner.playhead = editor.playhead }
        let name = current.name
        owner.showInfo(L("已应用到“\(name)”，可按 ⌘Z 撤销", "Applied to “\(name)”. Use ⌘Z to undo."))
        if kind == .score, let game = revised.game, let module = GameRegistry.standard.module(game.typeID) {
            do { try module.validation(game, duration: owner.assets.musicDuration(on: revised)) }
            catch { owner.issue = L("草稿已应用。演出前还需处理以下问题。\n", "Changes applied. Before presenting, resolve this issue.\n") + error.localizedDescription }
        }
    }
}

extension Notification.Name {
    static let studioSubmitTool = Notification.Name("StageStudioSubmitTool")
    static let studioNavigateScore = Notification.Name("StageStudioNavigateScore")
}
extension EditorStore {
    func openEditingTool(_ kind: StudioToolKind) {
        if let tabs { report { try tabs.edit(kind, in: self, workspace: scoreTool) } }
        else { activeSheet = kind.sheet }
    }
    func closeEditingTool(_ dismiss: DismissAction, apply: Bool = false) {
        guard let toolTab else { dismiss(); return }
        guard toolIsActive else { return }
        if apply { toolTab.owner.tabs?.apply(toolTab) }
        else { toolTab.owner.tabs?.close(toolTab.id) }
    }
}
extension View {
    @ViewBuilder func studioToolSize(model: EditorStore, width: CGFloat, height: CGFloat) -> some View {
        if model.toolTab == nil { studioSheetSize(width: width, height: height) }
        else { frame(maxWidth: .infinity, maxHeight: .infinity) }
    }
}
