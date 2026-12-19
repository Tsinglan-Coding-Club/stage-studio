import AppKit

extension StageLayer {
    /// 锁定、隐藏和音频图层仍可从列表单独检查，不能被画布批量改动。
    var canJoinLayerSelection: Bool { !locked && !hidden && !kind.isAudio }

    mutating func offsetLayerAndFrames(dx: Double, dy: Double) {
        let poses = [transform] + keyframes.map(\.transform)
        guard poses.allSatisfy({ abs($0.x + dx) <= 1_000_000 && abs($0.y + dy) <= 1_000_000 }) else { return }
        transform.x += dx
        transform.y += dy
        for i in keyframes.indices {
            keyframes[i].transform.x += dx
            keyframes[i].transform.y += dy
        }
    }
}

extension EditSnapshot {
    mutating func normalizeLayerSelection() {
        guard !additionalLayerIDs.isEmpty else { return }
        guard let primary = layerID, let loc = project.locate(pageID) else {
            additionalLayerIDs.removeAll()
            return
        }
        let eligible = project[loc].layers.filter {
            $0.canJoinLayerSelection && ($0.id == primary || additionalLayerIDs.contains($0.id))
        }.map(\.id)
        let retained = eligible.contains(primary) ? primary : eligible.last
        layerID = retained
        additionalLayerIDs = Set(eligible.filter { $0 != retained })
    }
}

struct MultiLayerClipboard {
    let layers: [StageLayer]
    let primary: UUID?
    let media: [StudioAsset]
    let source: PackageStore
}

enum MultiLayerArrangement: CaseIterable, Hashable {
    case left, horizontalCenter, right, top, verticalCenter, bottom
    case horizontalSpacing, verticalSpacing, horizontalCenters, verticalCenters

    var title: String {
        switch self {
        case .left: return L("左对齐", "Align Left")
        case .horizontalCenter: return L("水平居中", "Center Horizontally")
        case .right: return L("右对齐", "Align Right")
        case .top: return L("顶对齐", "Align Top")
        case .verticalCenter: return L("垂直居中", "Center Vertically")
        case .bottom: return L("底对齐", "Align Bottom")
        case .horizontalSpacing: return L("横向等间距", "Space Horizontally")
        case .verticalSpacing: return L("纵向等间距", "Space Vertically")
        case .horizontalCenters: return L("横向均分中心", "Distribute Horizontal Centers")
        case .verticalCenters: return L("纵向均分中心", "Distribute Vertical Centers")
        }
    }
    var minimumCount: Int {
        switch self {
        case .horizontalSpacing, .verticalSpacing, .horizontalCenters, .verticalCenters: return 3
        default: return 2
        }
    }
}

/// 一次手势始终相对鼠标按下时的整组选区计算。这样来回缩放不会积累误差，
/// 返回起点时也能精确恢复样式引用、各个关键帧及运动路径。
struct MultiLayerLayout {
    let pageID: UUID
    let time: Double
    let layers: [StageLayer]
    let ids: Set<UUID>
    let poses: [UUID: StageTransform]
    private let legacyImageSizes: [UUID: CGSize]
    let box: StageTransform
    // 兼容检查器接口；旋转对象现在也由作者通过 Shift 选择是否等比。
    let requiresProportionalScale: Bool

    init?(page: StagePage, ids: Set<UUID>, time: Double, image: (UUID) -> NSImage? = { _ in nil }) {
        let items = page.layers.filter { ids.contains($0.id) && $0.canJoinLayerSelection }
        guard items.count > 1, items.count == ids.count else { return nil }
        self.pageID = page.id
        self.time = time
        self.layers = items
        self.ids = ids
        var poses: [UUID: StageTransform] = [:]
        var sizes: [UUID: CGSize] = [:]
        var bounds = CGRect.null
        for item in items {
            let size = item.legacyImageSize(image)
            sizes[item.id] = size
            let pose = item.imageSelectionPose(item.pose(at: time, includeMotion: false), size: size)
            poses[item.id] = pose
            bounds = bounds.union(CanvasGeometry.extent(pose))
        }
        self.poses = poses
        self.legacyImageSizes = sizes
        self.requiresProportionalScale = false
        self.box = StageTransform(x: bounds.midX, y: bounds.midY, width: bounds.width, height: bounds.height)
    }

    /// 分离轴测试同时检查框选矩形和图层的局部坐标轴，不误选旋转对象空角。
    static func intersects(_ area: CGRect, pose: StageTransform) -> Bool {
        guard area.width > 0, area.height > 0, area.intersects(CanvasGeometry.extent(pose)) else { return false }
        let p = CanvasGeometry.local(CGPoint(x: area.midX, y: area.midY), in: pose)
        let angle = pose.rotation * .pi / 180
        let c = abs(cos(angle)), s = abs(sin(angle))
        let w = Double(area.width), h = Double(area.height)
        return 2 * abs(Double(p.x)) <= pose.width + w * c + h * s
            && 2 * abs(Double(p.y)) <= pose.height + w * s + h * c
    }

    func resized(handle: CGPoint, delta: CGPoint, proportional: Bool) -> StageTransform {
        var sx = 1 + Double(delta.x * handle.x) / box.width
        var sy = 1 + Double(delta.y * handle.y) / box.height
        let keepRatio = proportional
        if keepRatio {
            let factor = abs(sx - 1) >= abs(sy - 1) ? sx : sy
            sx = factor
            sy = factor
        }
        var minX = 0.0, minY = 0.0, maxX = Double.infinity, maxY = Double.infinity
        for item in layers {
            for raw in [item.transform] + item.keyframes.map(\.transform) {
                let t = item.imageSelectionPose(raw, size: legacyImageSizes[item.id])
                minX = max(minX, 1 / t.width)
                minY = max(minY, 1 / t.height)
                maxX = min(maxX, 51200 / t.width)
                maxY = min(maxY, 51200 / t.height)
            }
        }
        if keepRatio {
            sx = max(minX, minY, min(maxX, maxY, sx))
            sy = sx
        } else {
            sx = min(maxX, max(minX, sx))
            sy = min(maxY, max(minY, sy))
        }
        let w = box.width * sx, h = box.height * sy
        return StageTransform(x: box.x + Double(handle.x) * (w - box.width) / 2,
                              y: box.y + Double(handle.y) * (h - box.height) / 2, width: w, height: h)
    }

    func transformedPose(_ pose: StageTransform, to target: StageTransform) -> StageTransform {
        let sx = target.width / box.width, sy = target.height / box.height
        var result = pose
        result.x = sx == 1 ? pose.x + (target.x - box.x) : target.x + (pose.x - box.x) * sx
        result.y = sy == 1 ? pose.y + (target.y - box.y) : target.y + (pose.y - box.y) * sy
        // 模型不支持斜切：保持每层角度，独立改变局部宽高。
        result.width = max(1, min(51200, pose.width * sx))
        result.height = max(1, min(51200, pose.height * sy))
        return result
    }

    func transformed(to target: StageTransform) -> [StageLayer]? {
        guard target.width > 0, target.height > 0, target.width.isFinite, target.height.isFinite else { return nil }
        if target == box { return layers }
        let sx = target.width / box.width, sy = target.height / box.height
        let textScale = min(sx, sy)
        var output = layers
        for index in output.indices {
            var item = output[index]
            if item.kind == .image && (sx != 1 || sy != 1) { item.beginImageStretch(size: legacyImageSizes[item.id]) }
            item.transform = transformedPose(item.transform, to: target)
            guard item.transform.valid else { return nil }
            for i in item.keyframes.indices {
                var frame = item.keyframes[i]
                frame.transform = transformedPose(frame.transform, to: target)
                guard frame.transform.valid else { return nil }
                if sx != 1 || sy != 1 { frame.path = frame.path?.scaled(x: sx, y: sy) }
                guard frame.motionValid else { return nil }
                item.keyframes[i] = frame
            }
            if item.kind == .text, textScale != 1 {
                // 字形不拉伸。分别改变两轴时按较小倍率缩放字体，避免缩窄后文字越界。
                func font(_ value: Double) -> Double { max(1, min(4096, value * textScale)) }
                func tracking(_ value: Double) -> Double { max(-512, min(512, value * textScale)) }
                item.fontSize = font(item.fontSize)
                if var details = item.textDetails {
                    details.tracking = tracking(details.tracking)
                    for i in details.spans.indices {
                        var format = details.spans[i].format
                        format.fontSize = font(format.fontSize)
                        format.tracking = tracking(format.tracking)
                        details.spans[i].format = format
                    }
                    item.textDetails = details
                }
                item.textStyleID = nil
            }
            output[index] = item
        }
        return output
    }

    /// 对齐参考当前播放头的可见几何。移动整条路径，保持关键帧之间的位置差。
    func arranged(_ operation: MultiLayerArrangement) -> [StageLayer] {
        guard layers.count >= operation.minimumCount else { return layers }
        let extents = layers.map { CanvasGeometry.extent(poses[$0.id]!) }
        var result = layers
        if operation.minimumCount == 2 {
            for i in result.indices {
                let rect = extents[i]
                var dx = 0.0, dy = 0.0
                switch operation {
                case .left: dx = box.rect.minX - rect.minX
                case .horizontalCenter: dx = box.x - rect.midX
                case .right: dx = box.rect.maxX - rect.maxX
                case .top: dy = box.rect.minY - rect.minY
                case .verticalCenter: dy = box.y - rect.midY
                case .bottom: dy = box.rect.maxY - rect.maxY
                default: break
                }
                result[i].offsetLayerAndFrames(dx: dx, dy: dy)
            }
            return result
        }
        let horizontal = operation == .horizontalSpacing || operation == .horizontalCenters
        let centers = operation == .horizontalCenters || operation == .verticalCenters
        func center(_ i: Int) -> Double { horizontal ? extents[i].midX : extents[i].midY }
        func length(_ i: Int) -> Double { horizontal ? extents[i].width : extents[i].height }
        // 相同中心按图层顺序稳定排序，首尾对象固定。
        let order = result.indices.sorted { center($0) == center($1) ? $0 < $1 : center($0) < center($1) }
        let first = order[0], last = order[order.count - 1]
        let interior = order.dropFirst().dropLast()
        let occupied = centers ? 0 : (length(first) + length(last)) / 2 + interior.reduce(0.0) { $0 + length($1) }
        let gap = (center(last) - center(first) - occupied) / Double(order.count - 1)
        var cursor = center(first) + (centers ? 0 : length(first) / 2)
        for i in interior {
            let half = centers ? 0 : length(i) / 2
            let target = cursor + gap + half
            let delta = target - center(i)
            result[i].offsetLayerAndFrames(dx: horizontal ? delta : 0, dy: horizontal ? 0 : delta)
            cursor = target + half
        }
        return result
    }
}

extension EditorStore {
    var selectedLayerIDs: Set<UUID> {
        guard let layerID else { return [] }
        return state.additionalLayerIDs.union([layerID])
    }
    var hasMultipleLayers: Bool { layerID != nil && !state.additionalLayerIDs.isEmpty }
    var selectionLayout: MultiLayerLayout? {
        guard hasMultipleLayers, !editingGame else { return nil }
        return MultiLayerLayout(page: page, ids: selectedLayerIDs, time: playhead, image: assets.image)
    }

    func selectLayers(_ ids: Set<UUID>, primary: UUID? = nil, reveal: Bool = true) {
        guard player == nil, !editingGame else { return }
        finishDirectEditing()
        finishGesture()
        let eligible = page.layers.filter { ids.contains($0.id) && $0.canJoinLayerSelection }.map(\.id)
        let main = primary.flatMap { eligible.contains($0) ? $0 : nil } ?? eligible.last
        var next = state
        next.layerID = main
        next.additionalLayerIDs = Set(eligible.filter { $0 != main })
        if next != state { state = next }
        if reveal { inspector = main == nil ? .page : .object }
    }

    func toggleLayerSelection(_ id: UUID, reveal: Bool = true) {
        guard page.layers.contains(where: { $0.id == id && $0.canJoinLayerSelection }) else { return }
        var ids = selectedLayerIDs
        let adding = ids.remove(id) == nil
        if adding { ids.insert(id) }
        selectLayers(ids, primary: adding ? id : layerID, reveal: reveal)
    }

    func selectLayerRow(_ id: UUID, reveal: Bool = false, modifiers: NSEvent.ModifierFlags = NSEvent.modifierFlags) {
        if !modifiers.intersection([.shift, .command]).isEmpty { toggleLayerSelection(id, reveal: reveal) }
        else { selectLayer(id, reveal: reveal) }
    }

    func selectAllLayers() {
        let ids = Set(page.layers.filter(\.canJoinLayerSelection).map(\.id))
        selectLayers(ids, primary: layerID)
    }

    private func replaceSelectedLayers(_ layers: [StageLayer], title: @autoclosure @escaping () -> String,
                                       final: Bool = true, key: String? = nil) {
        guard let loc = project.locate(pageID), !editingGame, player == nil else { return }
        let replacements = Dictionary(uniqueKeysWithValues: layers.map { ($0.id, $0) })
        edit(title(), key: key, final: final) { snapshot in
            snapshot.project[loc].layers = snapshot.project[loc].layers.map { layer in
                guard layer.canJoinLayerSelection else { return layer }
                return replacements[layer.id] ?? layer
            }
        }
    }

    @discardableResult
    func transformSelectedLayers(_ initial: MultiLayerLayout, to target: StageTransform,
                                 final: Bool, key: String? = nil) -> Bool {
        guard player == nil, !editingGame, pageID == initial.pageID, playhead == initial.time,
              initial.ids == selectedLayerIDs, let changed = initial.transformed(to: target) else { return false }
        replaceSelectedLayers(changed, title: L("变换所选对象", "Transform Selection"), final: final, key: key)
        return true
    }

    func moveSelectedLayers(dx: Double, dy: Double) {
        guard let group = selectionLayout else { return }
        var target = group.box
        target.x += dx
        target.y += dy
        transformSelectedLayers(group, to: target, final: true)
    }

    func arrangeSelectedLayers(_ operation: MultiLayerArrangement) {
        guard let group = selectionLayout, group.layers.count >= operation.minimumCount else { return }
        replaceSelectedLayers(group.arranged(operation), title: operation.title)
    }

    func orderSelectedLayers(front: Bool) {
        guard let group = selectionLayout else { return }
        updatePage(front ? L("所选对象置顶", "Bring Selection to Front") : L("所选对象置底", "Send Selection to Back")) { page in
            let others = page.layers.filter { !group.ids.contains($0.id) }
            page.layers = front ? others + group.layers : group.layers + others
        }
    }

    func removeSelectedLayers() {
        guard player == nil, !editingGame, let id = layerID else { return }
        guard hasMultipleLayers else { removeLayer(id); return }
        guard let group = selectionLayout, let loc = project.locate(pageID) else { return }
        let keep = group.layers.first(where: { $0.kind == .game })?.id
        edit(L("删除所选对象", "Delete Selected Objects")) { snapshot in
            snapshot.project[loc].layers.removeAll { group.ids.contains($0.id) && $0.kind != .game && $0.canJoinLayerSelection }
            snapshot.layerID = keep
        }
        normalizeInspector()
        if keep != nil { showInfo(L("已保留本页唯一的游戏图层", "Kept this slide’s only game layer")) }
    }

    func duplicateSelectedLayers() {
        guard let group = selectionLayout, player == nil else { return }
        let items = group.layers.filter { $0.kind != .game }
        insertSelectedCopies(items, primary: layerID, duplicate: true)
        if items.count < group.layers.count { showInfo(L("已制作副本，游戏图层除外", "Duplicated the selection except the game layer")) }
    }

    func copySelectedLayers() {
        guard let group = selectionLayout, player == nil else { return }
        let items = group.layers.filter { $0.kind != .game }
        let ids = Set(items.compactMap(\.assetID))
        copiedLayers = MultiLayerClipboard(layers: items, primary: layerID,
                                           media: project.assets.filter { ids.contains($0.id) }, source: assets.store)
        copiedObject = nil
        copiedPage = nil
        copiedLayer = nil
        let count = items.count
        if count == group.layers.count { showInfo(L("已复制 \(count) 个对象", "Copied \(count) objects")) }
        else { showInfo(L("已复制所选对象，游戏图层除外", "Copied the selection except the game layer")) }
    }

    func pasteCopiedLayers() throws {
        guard player == nil, !editingGame, let clip = copiedLayers else { return }
        let imported = try assets.store.mergeAssets(from: clip.source, assets: clip.media)
        let ids = Dictionary(uniqueKeysWithValues: zip(clip.media, imported).map { ($0.id, $1.id) })
        var items = clip.layers
        var droppedTrigger = false
        for index in items.indices {
            if let id = items[index].assetID {
                guard let newID = ids[id] else { throw StudioError.invalid(L("无法定位所选对象的素材。", "Couldn’t locate a selected object’s asset.")) }
                items[index].assetID = newID
                if items[index].kind.isMedia { _ = assets.duration(newID) }
            }
            if clip.source !== assets.store { items[index].textStyleID = nil }
            else { project.reconcileTextStyle(&items[index]) }
            if items[index].animationTrigger?.compatible(with: page) == false {
                items[index].animationTrigger = nil
                droppedTrigger = true
            }
        }
        insertSelectedCopies(items, primary: clip.primary, duplicate: false, media: imported)
        if droppedTrigger { showInfo(L("已粘贴对象，略过此页不可用的触发器", "Pasted objects without triggers unavailable on this slide")) }
    }

    private func insertSelectedCopies(_ layers: [StageLayer], primary: UUID?, duplicate: Bool, media: [StudioAsset] = []) {
        guard !layers.isEmpty, let loc = project.locate(pageID) else { return }
        let offset = duplicate ? 36.0 : 32.0
        let copies = layers.map { layer -> StageLayer in
            var copy = layer.copied()
            if duplicate { copy.name += L(" 副本", " Copy") }
            copy.offsetLayerAndFrames(dx: offset, dy: offset)
            return copy
        }
        let mainIndex = layers.firstIndex(where: { $0.id == primary }) ?? (copies.count - 1)
        let main = copies[mainIndex].id
        edit(duplicate ? L("制作所选对象副本", "Duplicate Selected Objects") : L("粘贴对象", "Paste Objects")) { snapshot in
            for asset in media where !snapshot.project.assets.contains(where: { $0.id == asset.id }) {
                snapshot.project.assets.append(asset)
            }
            snapshot.project[loc].layers.append(contentsOf: copies)
            snapshot.layerID = main
            snapshot.additionalLayerIDs = Set(copies.map(\.id)).subtracting([main])
        }
        inspector = .object
    }
}
