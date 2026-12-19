import Foundation

/// 格式刷只保留动画数据。位置与转角按差值、尺寸和不透明度按比例迁移。
struct LayerAnimationStyle: Codable, Equatable {
    let origin: StageTransform
    var entrance: Motion
    var exit: Motion
    var motionDuration: Double
    var duration: Double
    var frames: [LayerKeyframe]
    var trigger: AnimationTrigger?
    var beat: BeatMotion?

    init(_ layer: StageLayer) {
        origin = layer.transform
        entrance = layer.entrance
        exit = layer.exit
        motionDuration = layer.motionDuration
        duration = layer.duration
        frames = layer.keyframes
        trigger = layer.animationTrigger
        beat = layer.beatMotion
    }

    var valid: Bool {
        origin.valid && (0...86400).contains(duration) && (0...86400).contains(motionDuration)
            && (trigger?.valid ?? true) && (beat?.valid ?? true)
            && frames.allSatisfy { (0...86400).contains($0.time) && $0.transform.valid && $0.motionValid }
    }

    var options: AnimationParts {
        AnimationParts(trigger: trigger != nil, beat: beat != nil)
    }

    private func relocated(_ pose: StageTransform, to target: StageTransform) -> StageTransform {
        func position(_ original: Double, _ source: Double, _ destination: Double) -> Double {
            max(-1_000_000, min(1_000_000, original + (destination - source)))
        }
        func dimension(_ original: Double, _ source: Double, _ destination: Double) -> Double {
            max(1, min(51200, original * (destination / source)))
        }
        // 全透明起点没有可用的比例，改用透明度增量。
        let opacity: Double
        if origin.opacity == 0 { opacity = target.opacity + pose.opacity }
        else if pose.opacity == 0 || target.opacity == 0 { opacity = 0 }
        else { opacity = pose.opacity * (target.opacity / origin.opacity) }
        return StageTransform(x: position(pose.x, origin.x, target.x),
                              y: position(pose.y, origin.y, target.y),
                              width: dimension(pose.width, origin.width, target.width),
                              height: dimension(pose.height, origin.height, target.height),
                              rotation: position(pose.rotation, origin.rotation, target.rotation),
                              opacity: max(0, min(1, opacity)))
    }

    /// 控制杆是相对段起点、终点的设计坐标偏移量，平移时不改变。无差异时保留目标帧编号。
    func applyVisuals(to layer: inout StageLayer, parts: AnimationParts, preview: Bool = false) {
        if parts.entrance { layer.entrance = entrance }
        if parts.exit { layer.exit = exit }
        if (parts.entrance && parts.exit) || (parts.entrance && entrance != .none) || (parts.exit && exit != .none) {
            layer.motionDuration = motionDuration
        }
        if parts.duration { layer.duration = duration }
        if parts.frames {
            let old = layer.keyframes
            let mapped = frames.enumerated().map { i, frame -> LayerKeyframe in
                var moved = frame
                moved.transform = relocated(frame.transform, to: layer.transform)
                if old.indices.contains(i) { moved.id = old[i].id }
                return moved
            }
            if mapped != old {
                layer.keyframes = preview ? mapped : mapped.map { item in
                    var copy = item
                    copy.id = UUID()
                    return copy
                }
            }
        }
    }
}

struct AnimationParts: Equatable {
    var entrance = true
    var exit = true
    var duration = true
    var frames = true
    var trigger = false
    var beat = false
    var isEmpty: Bool { !entrance && !exit && !duration && !frames && !trigger && !beat }
}

struct AnimationBrush: Equatable {
    let document: UUID
    let sourceName: String
    let style: LayerAnimationStyle
    let parts: AnimationParts
}

extension StageLayer {
    var acceptsAnimationBrush: Bool {
        !locked && (kind == .text || kind == .image || kind == .video)
    }
    var hasBrushAnimation: Bool {
        entrance != .none || exit != .none || !keyframes.isEmpty || animationTrigger != nil || beatMotion != nil
    }
}

/// 同一份快照供预览数量与确认写入使用。每页只复制一次，选区、画布及播放头均不变。
struct AnimationBatch {
    struct Group: Identifiable {
        let location: PageLocation
        let page: StagePage
        let number: Int
        let section: String
        var id: UUID { page.id }
    }
    struct Changes {
        fileprivate var pages: [(PageLocation, StagePage)] = []
        fileprivate(set) var count = 0
        fileprivate(set) var incompatible = 0
        fileprivate(set) var clipped = 0
        fileprivate(set) var pageCount = 0
    }
    let document: UUID
    let pageID: UUID
    let groups: [Group]
    let initialIDs: Set<UUID>
    private let project: StageProject

    init(_ model: EditorStore) {
        document = model.documentID
        project = model.project
        pageID = model.pageID
        initialIDs = Set(model.page.layers.filter(\.acceptsAnimationBrush).map(\.id)).intersection(model.selectedLayerIDs)
        var list = [Group]()
        var number = 0
        for (ai, act) in project.acts.enumerated() {
            for (si, scene) in act.scenes.enumerated() {
                for (pi, page) in scene.pages.enumerated() {
                    number += 1
                    guard page.layers.contains(where: { !$0.kind.isAudio && $0.kind != .game }) else { continue }
                    list.append(Group(location: PageLocation(act: ai, scene: si, page: pi), page: page,
                                      number: number, section: act.name + "  /  " + scene.name))
                }
            }
        }
        groups = list
    }

    func changes(_ style: LayerAnimationStyle, parts: AnimationParts, ids: Set<UUID>, preview: Bool = true) -> Changes {
        var result = Changes()
        guard !ids.isEmpty, !parts.isEmpty, style.valid else { return result }
        for group in groups {
            guard group.page.layers.contains(where: { ids.contains($0.id) }) else { continue }
            var page = group.page
            let before = result.count
            let canTrigger = !parts.trigger || (style.trigger?.compatible(with: group.page) ?? true)
            let canSync = !parts.beat || style.beat == nil || group.page.musicLayer != nil
            for (i, original) in group.page.layers.enumerated() where ids.contains(original.id) && original.acceptsAnimationBrush {
                var copy = original
                style.applyVisuals(to: &copy, parts: parts, preview: preview)
                let triggerOK = original.supportsAnimationTriggers && canTrigger
                let beatOK = original.supportsAnimationTriggers && canSync
                if parts.trigger && triggerOK { copy.animationTrigger = style.trigger }
                if parts.beat && beatOK { copy.beatMotion = style.beat }
                if (parts.trigger && !triggerOK && (style.trigger != nil || original.animationTrigger != nil)) ||
                    (parts.beat && !beatOK && (style.beat != nil || original.beatMotion != nil)) {
                    result.incompatible += 1
                }
                guard copy != original else { continue }
                if (copy.duration == 0 && copy.exit != .none) ||
                    (copy.duration > 0 && copy.keyframes.contains(where: { $0.time > copy.duration })) {
                    result.clipped += 1
                }
                if !preview { page.layers[i] = copy }
                result.count += 1
            }
            if result.count > before {
                result.pageCount += 1
                if !preview { result.pages.append((group.location, page)) }
            }
        }
        return result
    }

    func current(in model: EditorStore) -> Bool {
        model.documentID == document && model.pageID == pageID && model.canOpenAnimationPresets &&
            model.project == project && model.activeGestureID == nil
    }

    @discardableResult
    func apply(to model: EditorStore, style: LayerAnimationStyle, parts: AnimationParts, ids: Set<UUID>,
               fromSheet: Bool = true) -> Int {
        guard current(in: model), fromSheet ? model.activeSheet == .motionPresets : model.canOpenEditorTool else { return 0 }
        let updates = changes(style, parts: parts, ids: ids, preview: false)
        let count = updates.count
        let skipped = updates.incompatible
        guard count > 0 else {
            if !fromSheet {
                model.showInfo(skipped > 0
                    ? L("目标不支持所选触发或节拍设置。", "These layers don’t support the selected trigger or beat settings.")
                    : L("所选图层已使用相同的动画。", "These layers already use this animation."))
            }
            return 0
        }
        model.editDocument(fromSheet ? L("应用动画预设", "Apply Animation Preset") : L("粘贴动画", "Paste Animation")) { show in
            for (location, page) in updates.pages { show[location] = page }
        }
        let clipped = updates.clipped
        model.showInfo(L("已更新 \(count) 个图层的动画，⌘Z 可一次撤销。",
                         "Updated animation on \(count) \(count == 1 ? "layer" : "layers"). Undo with ⌘Z.") +
            (skipped > 0 ? L(" 已跳过 \(skipped) 层不支持的触发或节拍属性。",
                             " Skipped unsupported trigger or beat properties on \(skipped) layers.") : "") +
            (clipped > 0 ? L(" 请检查 \(clipped) 层的结束时间。", " Check end times on \(clipped) layers.") : ""))
        return count
    }
}

extension EditorStore {
    var canOpenAnimationPresets: Bool { canStructure && !editingGame && !showPageBrowser }
    var isAnimationBrushActive: Bool { animationBrush?.document == documentID }
    var canCopyAnimation: Bool {
        guard canOpenAnimationPresets, selectedLayerIDs.count == 1, let layer,
              selectedLayerIDs.contains(layer.id) else { return false }
        return layer.acceptsAnimationBrush && layer.hasBrushAnimation
    }
    var canPasteAnimation: Bool {
        canOpenAnimationPresets && isAnimationBrushActive &&
            page.layers.contains { selectedLayerIDs.contains($0.id) && $0.acceptsAnimationBrush }
    }

    func openAnimationPresets() {
        guard canOpenAnimationPresets, canOpenEditorTool else { return }
        finishDirectEditing()
        activeSheet = .motionPresets
    }

    func copyAnimation() {
        guard canOpenEditorTool, canCopyAnimation else { return }
        finishDirectEditing()
        guard canCopyAnimation, let layer else { return }
        let style = LayerAnimationStyle(layer)
        loadAnimationBrush(name: layer.name, style: style, parts: style.options)
    }

    func loadAnimationBrush(name: String, style: LayerAnimationStyle, parts: AnimationParts) {
        guard canOpenAnimationPresets, style.valid, !parts.isEmpty else { return }
        animationBrush = AnimationBrush(document: documentID, sourceName: name, style: style, parts: parts)
        showInfo(L("已复制「\(name)」的动画。可跨页选择图层并粘贴，或结束格式刷。",
                   "Copied animation from “\(name)”. Select layers on any slide and paste, or end the brush."))
    }

    func pasteAnimation() {
        guard canOpenEditorTool, canPasteAnimation else { return }
        finishDirectEditing()
        guard canPasteAnimation, let brush = animationBrush else { return }
        let plan = AnimationBatch(self)
        plan.apply(to: self, style: brush.style, parts: brush.parts, ids: plan.initialIDs, fromSheet: false)
    }

    func cancelAnimationBrush() {
        guard animationBrush != nil else { return }
        animationBrush = nil
        showInfo(L("已结束动画格式刷。", "Animation brush cleared."))
    }
}

/// 本机预设独立于演出与撤销历史，测试可提供内存存储。
protocol AnimationPresetStorage {
    func data(forKey key: String) -> Data?
    func set(_ value: Any?, forKey key: String)
}
extension UserDefaults: AnimationPresetStorage {}

struct NamedAnimationPreset: Codable, Equatable, Identifiable {
    let id: UUID
    let name: String
    let style: LayerAnimationStyle
}

struct AnimationPresetLibrary {
    private static let key = "Muxu.AnimationPresets.v1"
    private let storage: AnimationPresetStorage
    private var original: Data?
    private(set) var entries = [NamedAnimationPreset]()
    private(set) var unreadable = false

    init(storage: AnimationPresetStorage = UserDefaults.standard) {
        self.storage = storage
        original = storage.data(forKey: Self.key)
        guard let data = original else { return }
        guard let decoded = try? JSONDecoder().decode([NamedAnimationPreset].self, from: data),
              decoded.allSatisfy({ !$0.name.isEmpty && $0.style.valid }),
              Set(decoded.map(\.id)).count == decoded.count else {
            unreadable = true
            return
        }
        entries = decoded
    }

    private mutating func write(_ next: [NamedAnimationPreset]) throws {
        guard !unreadable, original == storage.data(forKey: Self.key) else {
            throw StudioError.invalid(L("本机动画预设已变更或无法读取。请重新打开预设库。", "Local presets have changed or can’t be read. Reopen the library."))
        }
        let data = try JSONEncoder().encode(next)
        storage.set(data, forKey: Self.key)
        guard data == storage.data(forKey: Self.key) else {
            throw StudioError.invalid(L("本机预设保存失败。", "Couldn’t save presets on this Mac."))
        }
        entries = next
        original = data
    }

    mutating func save(_ name: String, style: LayerAnimationStyle) throws -> NamedAnimationPreset {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 80, !title.contains(where: \.isNewline), style.valid else {
            throw StudioError.invalid(L("请使用 1–80 个字符为有效动画命名。", "Name a valid animation using 1–80 characters."))
        }
        guard !entries.contains(where: { $0.name.localizedCaseInsensitiveCompare(title) == .orderedSame }) else {
            throw StudioError.invalid(L("已有同名预设，请换一个名称。", "A preset already has this name. Choose another name."))
        }
        let item = NamedAnimationPreset(id: UUID(), name: title, style: style)
        try write([item] + entries)
        return item
    }

    mutating func delete(_ id: UUID) throws {
        guard entries.contains(where: { $0.id == id }) else { return }
        try write(entries.filter { $0.id != id })
    }
}
