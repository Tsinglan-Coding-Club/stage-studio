import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension Motion {
    var title: String { switch self { case .none: return L("无", "None"); case .fade: return L("淡化", "Fade"); case .rise: return L("上浮", "Rise"); case .slide: return L("横移", "Slide"); case .zoom: return L("缩放", "Zoom") } }
}
extension AdvanceMode {
    var title: String {
        switch self { case .manual: return L("手动", "Manual"); case .time: return L("按页面时长", "After Delay"); case .musicPosition: return L("到达音乐位置", "At Track Time")
        case .musicEnd: return L("音乐结束", "End of Track"); case .gameResult: return L("游戏结算", "Game Outcome") }
    }
}

struct StudioInspector: View {
    @ObservedObject var model: EditorStore
    private var tabs: [InspectorTab] {
        var result: [InspectorTab] = []
        if let layer = model.layer {
            result.append(.object)
            if !layer.kind.isAudio { result.append(.animation) }
        }
        result += [.page, .layers]
        if model.page.game != nil { result.append(.game) }
        return result
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(tabs, id: \.self) { tab in
                    Button {
                        model.inspector = tab
                        if tab == .animation { model.showTimeline = true }
                    } label: {
                        Text(tab.title).font(.system(size: 12, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.92)
                            .foregroundStyle(model.inspector == tab ? StudioStyle.accent : StudioStyle.muted)
                            .frame(maxWidth: .infinity).frame(height: 27).contentShape(Rectangle())
                            .background(model.inspector == tab ? Color(nsColor: .controlBackgroundColor) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(.plain).studioPointer(.pointingHand).help(tab.title)
                }
            }.padding(3).background(StudioStyle.field, in: RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 12).frame(height: 45)
            Line()
            ScrollView {
                VStack(spacing: 0) {
                    switch model.inspector {
                    case .page: PageInspector(model: model)
                    case .layers: LayerList(model: model)
                    case .game: GameInspector(model: model)
                    case .object, .animation:
                        if model.hasMultipleLayers {
                            if model.inspector == .object { MultiSelectionInspector(model: model) }
                            else { AnimationToolsBlock(model: model) }
                        } else if let layer = model.layer { LayerInspector(model: model, id: layer.id).id(layer.id) }
                    }
                }
            }.id(model.inspector.rawValue + model.pageID.uuidString)
        }.font(.system(size: 12)).controlSize(.small).background(StudioStyle.surface)
            .onChange(of: tabs) { _, options in
                if !options.contains(model.inspector) { model.inspector = model.layer == nil ? .page : .object }
            }
    }
}

private struct PageInspector: View {
    @ObservedObject var model: EditorStore
    private var page: StagePage { model.page }
    private var inheritedBackground: String? {
        guard page.masterOptions?.background != false else { return nil }
        return model.project.master(for: page)?.background
    }
    private func bind<T>(_ key: WritableKeyPath<StagePage, T>) -> Binding<T> {
        let id = page.id
        return Binding(get: { model.page[keyPath: key] }, set: { value in
            guard model.pageID == id else { return }
            model.updatePage(key: String(describing: key)) { $0[keyPath: key] = value }
        })
    }
    var body: some View {
        InspectorBlock(L("页面", "Slide")) {
            TextField(L("页面名称", "Slide name"), text: bind(\.name)).textFieldStyle(FieldStyle())
            PropertyRow(L("舞台背景", "Stage Color")) {
                ColorPicker(L("颜色", "Color"), selection: Binding(get: { Color(hex: inheritedBackground ?? page.background) }, set: { bind(\.background).wrappedValue = $0.studioHex }), supportsOpacity: false)
                    .labelsHidden().disabled(inheritedBackground != nil)
                Text(inheritedBackground ?? page.background).monospaced().foregroundStyle(StudioStyle.muted).font(.caption)
            }
            if model.canStructure {
                if let master = model.project.master(for: page) {
                    HStack {
                        Image(systemName: "rectangle.3.group")
                        Text(master.name).lineLimit(1).help(master.name)
                        Spacer(minLength: 2)
                        if inheritedBackground != nil { Text(L("继承底色", "Inherited Fill")).font(.caption).foregroundStyle(StudioStyle.muted) }
                    }
                }
                ProductionToolButton(model: model, tool: .masters).buttonStyle(.link)
            }
            PropertyRow(L("画幅", "Aspect Ratio")) { Text("32∶10").monospacedDigit().foregroundStyle(StudioStyle.white) }
            if let game = page.game {
                Button { model.inspector = .game } label: {
                    Label(model.gameModule?.describe(game) ?? L("未知游戏类型", "Unknown Game Type"), systemImage: "gamecontroller")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(StudioButtonStyle(compact: true))
            }
        }
        if model.canStructure { TransitionInspector(model: model) }
        InspectorBlock(L("翻页", "Advance")) {
            PropertyRow(L("触发方式", "Trigger")) {
                Picker(L("翻页", "Advance"), selection: bind(\.advance)) {
                    ForEach(AdvanceMode.allCases.filter { $0 != .gameResult || page.game != nil }, id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden().frame(width: 141)
            }
            if page.advance == .time || page.advance == .musicPosition {
                NumericBox(label: page.advance == .time ? L("停留时间", "Delay") : L("原曲位置", "Track Time"), value: bind(\.advanceAt), range: 0...86400, suffix: L("秒", "s"))
            }
            if page.advance == .musicEnd || page.advance == .musicPosition {
                Text(page.musicLayer.map { L("依据第一条可播放音乐“\($0.name)”", "Uses the first available music track, “\($0.name)”.") } ?? L("请先添加音乐轨道。", "Add a music track first."))
                    .font(.caption).foregroundStyle(page.musicLayer == nil ? StudioStyle.amber : StudioStyle.muted)
            } else if page.advance == .gameResult {
                Button(L("编辑各结果的结算策略", "Edit Game Outcomes")) { model.inspector = .game }.buttonStyle(.link)
            }
        }
        if model.canStructure {
            InspectorBlock(L("舞台编排", "Stage Tools")) {
                ProductionToolButton(model: model, tool: .captions).buttonStyle(.link)
                if model.page.layers.contains(where: { $0.kind.isMedia }) {
                    ProductionToolButton(model: model, tool: .mixer).buttonStyle(.link)
                }
            }
        }
        if !model.showNotes {
            InspectorBlock(L("演出备注", "Presenter Notes")) {
                TextEditor(text: bind(\.notes)).scrollContentBackground(.hidden)
                    .font(.system(size: 12.5)).lineSpacing(4).frame(minHeight: 78).padding(6)
                    .background(StudioStyle.field, in: RoundedRectangle(cornerRadius: 6))
                Label(L("仅操作员可见", "Visible only to the operator"), systemImage: "eye.slash").studioText()
            }
        }
        if !page.layers.isEmpty {
            InspectorBlock(L("页面内容", "Slide Content")) {
                ForEach(page.layers.reversed()) { layer in
                    Button { model.selectLayerRow(layer.id, reveal: true) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: layer.kind.icon).frame(width: 16).foregroundStyle(StudioStyle.muted)
                            Text(layer.name).lineLimit(1)
                            Spacer()
                            if layer.locked { Image(systemName: "lock.fill").font(.caption).foregroundStyle(StudioStyle.faint) }
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(StudioStyle.faint)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

/// 列表由上至下，文稿由底至顶。计算去掉来源图层后的实际插入位置。
struct LayerInsertion: Equatable {
    let target: UUID
    let above: Bool
    static let rowHeight: CGFloat = 32

    func index(moving source: UUID, in layers: [StageLayer]) -> Int? {
        guard source != target,
              let from = layers.firstIndex(where: { $0.id == source && !$0.locked }),
              let dest = layers.firstIndex(where: { $0.id == target }) else { return nil }
        let beforeRemoval = dest + (above ? 1 : 0)
        let index = beforeRemoval - (from < beforeRemoval ? 1 : 0)
        return from == index ? nil : index
    }
}
private struct LayerRowDrop: DropDelegate {
    let model: EditorStore
    let target: UUID
    @Binding var source: UUID?
    @Binding var indicator: LayerInsertion?

    private func placement(_ info: DropInfo) -> LayerInsertion? {
        guard let source, model.player == nil else { return nil }
        let slot = LayerInsertion(target: target, above: info.location.y < LayerInsertion.rowHeight/2)
        return slot.index(moving: source, in: model.page.layers) == nil ? nil : slot
    }
    func dropEntered(info: DropInfo) { indicator = placement(info) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        let slot = placement(info)
        if slot != indicator { indicator = slot }
        return DropProposal(operation: slot == nil ? .forbidden : .move)
    }
    func dropExited(info: DropInfo) { if indicator?.target == target { indicator = nil } }
    func performDrop(info: DropInfo) -> Bool {
        defer { source = nil; indicator = nil }
        guard let source, let slot = placement(info), let index = slot.index(moving: source, in: model.page.layers) else { return false }
        model.orderLayer(source, to: index)
        return true
    }
}

struct LayerList: View {
    @ObservedObject var model: EditorStore
    @State private var dragging: UUID?
    @State private var renamingLayerID: UUID?
    @State private var renamingGroupID: UUID?
    @State private var renameDraft = ""
    @FocusState private var renameFocused: Bool
    private static let dragType = UTType(exportedAs: "org.muxu.studio.inspector-layer")
    @State private var drop: LayerInsertion?
    private func commitLayerRename(_ layer: StageLayer) {
        let next = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingLayerID = nil
        guard !next.isEmpty, next != layer.name, !layer.locked else { return }
        var copy = layer; copy.name = next; model.updateLayer(copy)
    }
    private func commitGroupRename(_ group: LayerGroup) {
        let next = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingGroupID = nil
        guard !next.isEmpty, next != group.name else { return }
        model.renameLayerGroup(group.id, name: next)
    }
    private func label(_ layer: StageLayer) -> some View {
        let sortable = !layer.locked && model.page.layers.count > 1 && renamingLayerID != layer.id
        return HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal").font(.caption).foregroundStyle(StudioStyle.faint).opacity(sortable ? 1 : 0.2)
            Image(systemName: layer.kind.icon).frame(width: 17).foregroundStyle(layer.kind == .game ? StudioStyle.amber : StudioStyle.accent)
            if renamingLayerID == layer.id {
                TextField("", text: $renameDraft)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(StudioStyle.surface, in: RoundedRectangle(cornerRadius: 3))
                    .focused($renameFocused)
                    .onSubmit { commitLayerRename(layer) }
                    .onExitCommand { renamingLayerID = nil }
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(layer.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(layer.hidden ? StudioStyle.faint : StudioStyle.white)
                    .onTapGesture(count: 2) {
                        guard !layer.locked else { return }
                        renameDraft = layer.name
                        renamingLayerID = layer.id
                        renameFocused = true
                    }
            }
        }.frame(minHeight: 22).contentShape(Rectangle())
            .studioPointer(sortable ? .openHand : .pointingHand)
            .help(layer.name + (layer.locked ? L(" · 已锁定，可选择查看", " · Locked. Select to inspect.") : sortable ? L(" · 选择、双击重命名或拖动排序", " · Select, double-click to rename, or drag to reorder") : L(" · 选择图层", " · Select layer")))
            .studioDragSource(sortable) {
                dragging = layer.id
                return NSItemProvider(item: Data(layer.id.uuidString.utf8) as NSData, typeIdentifier: Self.dragType.identifier)
            }
    }
    private func groupHeader(_ group: LayerGroup, members: [StageLayer]) -> some View {
        let allHidden = !members.isEmpty && members.allSatisfy(\.hidden)
        let allLocked = !members.isEmpty && members.allSatisfy(\.locked)
        return HStack(spacing: 6) {
            Button { model.toggleLayerGroupCollapsed(group.id) } label: {
                Image(systemName: group.collapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9, weight: .bold)).frame(width: 14, height: 22).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(StudioStyle.muted)
            Image(systemName: group.collapsed ? "folder.fill" : "folder").foregroundStyle(StudioStyle.accent).font(.system(size: 11.5))
            if renamingGroupID == group.id {
                TextField("", text: $renameDraft)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(StudioStyle.surface, in: RoundedRectangle(cornerRadius: 3))
                    .focused($renameFocused)
                    .onSubmit { commitGroupRename(group) }
                    .onExitCommand { renamingGroupID = nil }
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(group.name).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onTapGesture(count: 2) {
                        renameDraft = group.name; renamingGroupID = group.id; renameFocused = true
                    }
            }
            Text("\(members.count)").font(.caption2.monospacedDigit()).foregroundStyle(StudioStyle.faint)
            GlyphButton(icon: allHidden ? "eye.slash" : "eye", hint: allHidden ? L("显示整组", "Show group") : L("隐藏整组", "Hide group"), size: 22) {
                model.setLayerGroupHidden(group.id, hidden: !allHidden)
            }
            GlyphButton(icon: allLocked ? "lock.fill" : "lock.open", hint: allLocked ? L("解锁整组", "Unlock group") : L("锁定整组", "Lock group"), active: allLocked, size: 22) {
                model.setLayerGroupLocked(group.id, locked: !allLocked)
            }
        }
        .frame(height: 28).padding(.horizontal, 7)
        .background(StudioStyle.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        .contextMenu {
            Button(L("重命名编组", "Rename Group")) { renameDraft = group.name; renamingGroupID = group.id; renameFocused = true }
            Button(L("解散编组", "Ungroup")) { model.ungroupLayerGroup(group.id) }
        }
    }
    @ViewBuilder private func layerRow(_ layer: StageLayer, indented: Bool = false) -> some View {
        HStack(spacing: 6) {
            label(layer)
            GlyphButton(icon: layer.hidden ? "eye.slash" : "eye", hint: layer.hidden ? L("显示 / 启用", "Show / Enable") : L("隐藏 / 停用", "Hide / Disable"), size: 22) {
                var copy = layer; copy.hidden.toggle(); model.updateLayer(copy)
            }
            GlyphButton(icon: layer.locked ? "lock.fill" : "lock.open", hint: layer.locked ? L("解锁", "Unlock") : L("锁定", "Lock"), active: layer.locked, size: 22) {
                var copy = layer; copy.locked.toggle(); model.updateLayer(copy)
            }
        }.frame(height: LayerInsertion.rowHeight).padding(.leading, indented ? 18 : 7).padding(.trailing, 7)
            .background(model.selectedLayerIDs.contains(layer.id) ? StudioStyle.accent.opacity(0.12) : StudioStyle.field, in: RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: drop?.above == false ? .bottom : .top) {
                if drop?.target == layer.id { Rectangle().fill(StudioStyle.accent).frame(height: 2).allowsHitTesting(false) }
            }
            .contentShape(Rectangle()).studioRowHover().onTapGesture { model.selectLayerRow(layer.id) }
            .onDrop(of: [Self.dragType], delegate: LayerRowDrop(model: model, target: layer.id,
                                                               source: $dragging, indicator: $drop))
            .contextMenu {
                Button(L("编辑属性", "Edit Properties")) { model.selectLayer(layer.id) }
                Button(L("重命名", "Rename")) { renameDraft = layer.name; renamingLayerID = layer.id; renameFocused = true }.disabled(layer.locked)
                if layer.groupID != nil {
                    Button(L("移出编组", "Remove from Group")) { var copy = layer; copy.groupID = nil; model.updateLayer(copy) }.disabled(layer.locked)
                }
                if model.hasMultipleLayers {
                    Button(L("创建图层编组 (⌘G)", "Group Layers (⌘G)")) { model.groupSelectedLayers() }
                }
                Divider()
                Button(L("置于顶层", "Bring to Front")) { model.orderLayer(layer.id, to: model.page.layers.count - 1) }.disabled(layer.locked)
                Button(L("置于底层", "Send to Back")) { model.orderLayer(layer.id, to: 0) }.disabled(layer.locked)
                Button(L("删除图层", "Delete Layer"), role: .destructive) { model.removeLayer(layer.id) }.disabled(layer.locked || layer.kind == .game)
            }
    }
    private enum RowItem: Identifiable {
        case group(LayerGroup, [StageLayer])
        case layer(StageLayer, indented: Bool)
        var id: UUID {
            switch self {
            case .group(let g, _): return g.id
            case .layer(let l, _): return l.id
            }
        }
    }
    private var rowItems: [RowItem] {
        let groups = model.page.layerGroups ?? []
        var emitted = Set<UUID>()
        var result: [RowItem] = []
        for layer in model.page.layers.reversed() {
            if let gid = layer.groupID, let group = groups.first(where: { $0.id == gid }) {
                if emitted.insert(gid).inserted {
                    let members = model.page.layers.filter { $0.groupID == gid }
                    result.append(.group(group, members))
                }
                if !group.collapsed { result.append(.layer(layer, indented: true)) }
            } else {
                result.append(.layer(layer, indented: false))
            }
        }
        return result
    }
    var body: some View {
        InspectorBlock(L("图层顺序", "Layer Order")) {
            if model.page.layers.count > 1 {
                Text(L("按住 ⇧ 或 ⌘ 点选多个对象", "Shift- or Command-click to select multiple objects")).studioText()
            }
            if model.page.layers.isEmpty { Text(L("先在上方插入内容。", "Insert content to add layers.")).studioText() }
            ForEach(rowItems) { item in
                switch item {
                case .group(let group, let members):
                    groupHeader(group, members: members)
                case .layer(let layer, let indented):
                    layerRow(layer, indented: indented)
                }
            }
            if model.hasMultipleLayers {
                HStack {
                    Button(L("编辑选区", "Edit Selection")) { model.inspector = .object }.buttonStyle(StudioButtonStyle(compact: true))
                    GlyphButton(icon: "folder.badge.plus", hint: L("创建图层编组  ⌘G", "Group Layers  ⌘G")) { model.groupSelectedLayers() }
                    Spacer()
                    GlyphButton(icon: "square.3.layers.3d.top.filled", hint: L("置于顶层", "Bring to Front")) { model.orderSelectedLayers(front: true) }
                    GlyphButton(icon: "square.3.layers.3d.bottom.filled", hint: L("移至底层", "Send to Back")) { model.orderSelectedLayers(front: false) }
                    GlyphButton(icon: "trash", hint: L("移除所选普通图层", "Remove Selected Non-Game Layers")) { model.removeSelectedLayers() }
                }
            } else if let layer = model.layer, let index = model.page.layers.firstIndex(where: { $0.id == layer.id }) {
                HStack(spacing: 7) {
                    Button(L("编辑属性", "Edit Properties")) { model.inspector = .object }.buttonStyle(StudioButtonStyle(compact: true))
                    if layer.groupID != nil {
                        GlyphButton(icon: "folder.badge.minus", hint: L("取消图层编组  ⌥⌘G", "Ungroup Layers  ⌥⌘G")) { model.ungroupSelectedLayers() }
                    }
                    Spacer()
                    GlyphButton(icon: "arrow.up", hint: L("上移一层", "Bring Forward")) { model.orderLayer(layer.id, to: index+1) }.disabled(layer.locked || index+1 == model.page.layers.count)
                    GlyphButton(icon: "arrow.down", hint: L("下移一层", "Send Backward")) { model.orderLayer(layer.id, to: index-1) }.disabled(layer.locked || index == 0)
                    GlyphButton(icon: "trash", hint: L("移除图层", "Remove Layer")) { model.removeLayer(layer.id) }.disabled(layer.locked || layer.kind == .game)
                }
            }
        }
        if model.page.game != nil {
            Button { model.enterGame() } label: { Label(L("展开游戏内部图层", "Open Game Layers"), systemImage: "gamecontroller").frame(maxWidth: .infinity) }
                .buttonStyle(StudioButtonStyle()).padding(16)
        }
    }
}

private struct LayerInspector: View {
    @ObservedObject var model: EditorStore
    var id: UUID
    private var layer: StageLayer { model.page.layers.first { $0.id == id } ?? .init(kind: .text, name: "") }
    private var pose: StageTransform { layer.pose(at: model.playhead, includeMotion: false) }
    private var selectionPose: StageTransform {
        layer.imageSelectionPose(pose, size: layer.legacyImageSize(model.assets.image))
    }
    private var primary: Bool { model.gameModule?.requiresMusic == true && model.page.musicLayer?.id == id }
    private func value<T>(_ key: WritableKeyPath<StageLayer, T>) -> Binding<T> {
        Binding(get: { layer[keyPath: key] }, set: { value in
            guard layer.id == id else { return }
            var copy = layer; copy[keyPath: key] = value
            model.updateLayer(copy, key: String(describing: key))
        })
    }
    private func geometry(_ key: WritableKeyPath<StageTransform, Double>) -> Binding<Double> {
        let sizing = key == \StageTransform.width || key == \StageTransform.height
        return Binding(get: { selectionPose[keyPath: key] }, set: { number in
            var next = sizing ? selectionPose : pose
            guard next[keyPath: key] != number else { return }
            if sizing && model.lockAspectRatio && next.width > 0 && next.height > 0 {
                let ratio = next.width / next.height
                if key == \StageTransform.width {
                    next.width = number
                    next.height = max(1, min(51200, number / ratio))
                } else {
                    next.height = number
                    next.width = max(1, min(51200, number * ratio))
                }
            } else {
                next[keyPath: key] = number
            }
            model.changePose(id, pose: next, key: String(describing: key), sizingImage: sizing)
        })
    }
    var body: some View {
        if model.inspector == .animation && !layer.kind.isAudio {
            InspectorBlock(L("所选图层", "Selected Layer")) {
                Label(layer.name, systemImage: layer.kind.icon).lineLimit(1)
                if layer.locked { Button(L("解锁后编辑", "Unlock to Edit")) { value(\.locked).wrappedValue = false } }
            }
            Group {
                if model.canStructure { AnimationToolsBlock(model: model) }
                motionPanel
                timingPanel
            }.disabled(layer.locked)
        } else {
            formatPanel
        }
    }
    @ViewBuilder private var formatPanel: some View {
        if layer.kind == .text { TextFormatInspector(model: model).disabled(layer.locked) }
        if layer.kind == .visualizer {
            VisualizerInspector(
                config: Binding(
                    get: { layer.visualizer ?? VisualizerConfig() },
                    set: { next in
                        guard layer.id == id else { return }
                        var copy = layer
                        copy.visualizer = next
                        model.updateLayer(copy, key: "visualizer")
                    }
                ),
                status: model.visualizerStatus(for: layer),
                audioTracks: model.page.layers.filter { $0.kind.isAudio },
                onStopListening: { model.stopVisualizerPreview() },
                audioSourceName: model.visualizerSourceName(for: layer),
                onApplySocketPath: { path in model.applyVisualizerSocketPath(path, for: layer.id) }
            )
            .disabled(layer.locked)
        }
        InspectorBlock(layer.kind == .text ? L("对象", "Object") : layer.kind.title) {
            HStack {
                TextField(L("图层名称", "Layer name"), text: value(\.name)).textFieldStyle(FieldStyle()).disabled(layer.locked)
                GlyphButton(icon: layer.hidden ? "eye.slash" : "eye", hint: L("显示或隐藏", "Show or hide")) { value(\.hidden).wrappedValue.toggle() }
                GlyphButton(icon: layer.locked ? "lock.fill" : "lock.open", hint: layer.locked ? L("解锁图层", "Unlock layer") : L("锁定图层", "Lock layer"), active: layer.locked) { value(\.locked).wrappedValue.toggle() }
            }
            if model.canStructure && !layer.kind.isAudio {
                HStack(spacing: 7) {
                    Text(L("配对名", "Match Key")).font(.caption).foregroundStyle(StudioStyle.muted)
                    TextField(L("自动匹配", "Automatic"), text: Binding(get: { layer.magicKey ?? "" }, set: {
                        value(\.magicKey).wrappedValue = $0.isEmpty ? nil : $0
                    })).textFieldStyle(FieldStyle()).disabled(layer.locked)
                }.help(L("神奇移动将优先匹配相邻页中配对名相同且唯一的两个对象。留空使用自动匹配。", "Magic Move first pairs objects with the same unique key on adjacent slides. Leave blank for automatic matching."))
                if let id = layer.textStyleID, let style = model.project.design?.textStyles.first(where: { $0.id == id }) {
                    Button { model.openMasterStyles() } label: {
                        Label(style.name, systemImage: "textformat").lineLimit(1)
                    }.buttonStyle(.link).help(L("文字跟随全局样式", "Linked to a global text style"))
                }
            }
            if layer.kind == .music {
                ProductionToolButton(model: model, tool: .beatAnalysis).buttonStyle(.link)
                if let bpm = layer.musicBPM, model.page.game == nil {
                    Text(String(format: "%.2f BPM  ·  %.3f s", bpm, layer.musicFirstBeat ?? 0)).monospacedDigit().studioText()
                }
            }
            if layer.kind.isAudio || layer.kind == .video { ProductionToolButton(model: model, tool: .mixer).buttonStyle(.link) }
            if let asset = model.project.assets.first(where: { $0.id == layer.assetID }) {
                Text(asset.name).studioText()
                Button { if layer.kind == .music { model.presentMusicReplacement(layer.id) } else { model.replaceMedia(layer) } } label: { Label(L("替换", "Replace ") + layer.kind.title + "…", systemImage: "arrow.triangle.2.circlepath") }
                    .buttonStyle(.bordered).disabled(layer.locked)
            }
            if layer.kind == .game { Button(L("编辑游戏内部图层与规则", "Edit Game Layers and Rules")) { model.enterGame() }.buttonStyle(.link) }
            if layer.locked { Text(L("解锁后可修改图层内容和位置。", "Unlock this layer to change its content or position.")).studioText() }
        }
        Group {
            if !layer.kind.isAudio { transformPanel }
            if layer.kind == .image || layer.kind == .video || layer.kind == .game { cropPanel }
            if layer.kind.isMedia {
                timingPanel
                soundPanel
            }
        }.disabled(layer.locked)
    }
    private var transformPanel: some View {
        InspectorBlock(L("位置与尺寸", "Position & Size")) {
            HStack { NumericBox(label: "X", value: geometry(\.x)); NumericBox(label: "Y", value: geometry(\.y)) }
            HStack(spacing: 4) {
                NumericBox(label: L("宽", "W"), value: geometry(\.width), range: 1...51200)
                GlyphButton(icon: model.lockAspectRatio ? "link" : "link.badge.plus",
                            hint: model.lockAspectRatio ? L("已锁定宽高比（点击解锁）", "Aspect ratio locked (click to unlock)") : L("已解锁宽高比（点击锁定）", "Aspect ratio unlocked (click to lock)"),
                            active: model.lockAspectRatio, size: 22) {
                    model.lockAspectRatio.toggle()
                }
                NumericBox(label: L("高", "H"), value: geometry(\.height), range: 1...51200)
            }
            HStack {
                NumericBox(label: L("旋转", "Rotate"), value: geometry(\.rotation), range: -3600...3600, suffix: "°")
                if let natural = model.originalAspectSize(for: layer) {
                    Button(L("原始比例", "Aspect")) {
                        var next = selectionPose
                        next.height = max(1, min(51200, next.width * natural.height / natural.width))
                        model.changePose(id, pose: next, sizingImage: true)
                    }.buttonStyle(.bordered).help(L("保持当前宽度，恢复素材裁切后的原始宽高比", "Keep width and restore original image aspect ratio"))
                }
                Button(L("适配全屏", "Fit Stage")) { model.changePose(id, pose: .full, sizingImage: true) }.buttonStyle(.bordered)
            }
            PropertyRow(L("不透明度", "Opacity")) {
                Slider(value: geometry(\.opacity), in: 0...1)
                Text("\(Int((pose.opacity * 100).rounded()))%").monospacedDigit().frame(width: 35, alignment: .trailing)
            }
            HStack(spacing: 8) {
                ForEach(0..<6, id: \.self) { alignment in
                    GlyphButton(icon: ["align.horizontal.left","align.horizontal.center","align.horizontal.right","align.vertical.top","align.vertical.center","align.vertical.bottom"][alignment],
                                hint: [L("左对齐", "Align left"),L("水平居中", "Center horizontally"),L("右对齐", "Align right"),L("顶对齐", "Align top"),L("垂直居中", "Center vertically"),L("底对齐", "Align bottom")][alignment]) {
                        let bounds = CanvasGeometry.extent(selectionPose)
                        var next = pose
                        switch alignment {
                        case 0: next.x -= bounds.minX
                        case 1: next.x = 1280
                        case 2: next.x += 2560 - bounds.maxX
                        case 3: next.y -= bounds.minY
                        case 4: next.y = 400
                        default: next.y += 800 - bounds.maxY
                        }
                        model.changePose(id, pose: next)
                    }
                    if alignment == 2 { Line(vertical: true).frame(height: 15) }
                }
            }
            if let index = model.page.layers.firstIndex(where: { $0.id == id }) {
                HStack(spacing: 8) {
                    Button { model.orderLayer(id, to: model.page.layers.count - 1) } label: {
                        Label(L("置于顶层", "To Front"), systemImage: "square.3.layers.3d.top.filled").frame(maxWidth: .infinity)
                            .help(L("置于顶层", "Bring to Front"))
                    }.disabled(index == model.page.layers.count - 1)
                    Button { model.orderLayer(id, to: 0) } label: {
                        Label(L("移至底层", "To Back"), systemImage: "square.3.layers.3d.bottom.filled").frame(maxWidth: .infinity)
                            .help(L("移至底层", "Send to Back"))
                    }.disabled(index == 0)
                }.buttonStyle(StudioButtonStyle(compact: true))
            }
        }
    }
    private func crop(_ key: WritableKeyPath<StageCrop, Double>, opposing: KeyPath<StageCrop, Double>) -> Binding<Double> {
        Binding(get: { layer.crop[keyPath: key] * 100 }, set: { percent in
            var next = layer.crop
            next[keyPath: key] = max(0, min(0.99 - next[keyPath: opposing], percent / 100))
            value(\.crop).wrappedValue = next
        })
    }
    private var cropPanel: some View {
        InspectorBlock(L("裁切", "Crop")) {
            Button { model.beginCrop(id) } label: { Label(L("在画布中裁切", "Crop on Canvas"), systemImage: "crop") }
                .buttonStyle(.bordered)
            HStack {
                NumericBox(label: L("左", "Left"), value: crop(\.left, opposing: \.right), range: 0...99, suffix: "%")
                NumericBox(label: L("右", "Right"), value: crop(\.right, opposing: \.left), range: 0...99, suffix: "%")
            }
            HStack {
                NumericBox(label: L("上", "Top"), value: crop(\.top, opposing: \.bottom), range: 0...99, suffix: "%")
                NumericBox(label: L("下", "Bottom"), value: crop(\.bottom, opposing: \.top), range: 0...99, suffix: "%")
            }
            Button(L("还原裁切", "Reset Crop")) { value(\.crop).wrappedValue = StageCrop() }.buttonStyle(.link)
        }
    }
    private var timingPanel: some View {
        InspectorBlock(L("时间", "Timing")) {
            if primary { Text(L("游戏页的主伴奏每次都从开头播放。", "The backing track always starts at the beginning of this game slide.")).studioText() }
            else {
                HStack {
                    NumericBox(label: L("开始", "Start"), value: value(\.start), range: 0...86400, suffix: L("秒", "s"))
                    NumericBox(label: L("时长", "Duration"), value: value(\.duration), range: 0...86400, suffix: L("秒", "s"))
                }
                if layer.kind.isMedia { NumericBox(label: L("素材入点", "Media In"), value: value(\.trimStart), range: 0...86400, suffix: L("秒", "s")) }
                Text(layer.kind.isMedia ? (layer.loop ? L("时长为 0 时循环至切页。", "Set duration to 0 to loop until the slide changes.") : L("时长为 0 时播放至素材结束。", "Set duration to 0 to play to the end of the media.")) : L("时长为 0 时保持至切页。", "Set duration to 0 to keep this layer visible until the slide changes.")).studioText()
            }
        }
    }
    private var soundPanel: some View {
        InspectorBlock(L("播放与声音", "Playback & Audio")) {
            Toggle(L("演出时循环播放", "Loop during playback"), isOn: value(\.loop)).toggleStyle(.checkbox)
            if layer.kind == .music && model.page.game == nil && model.canStructure {
                Toggle(L("延续上一页同源音乐（无缝续播）", "Continue matching track from previous slide"), isOn: value(\.continueAcrossPages))
                    .toggleStyle(.checkbox)
                if layer.continueAcrossPages {
                    let prev = model.pageIndex > 0 ? model.project.pages[model.pageIndex - 1] : nil
                    let matched = prev != nil && prev?.game == nil && prev?.musicLayer?.assetID == layer.assetID && layer.assetID != nil
                    if matched {
                        Label(String(format: L("从上一页翻入时不断音续播；单独从本页排练时从 %.2f s 入点起播。",
                                               "Continues seamlessly from the previous slide. Direct rehearsal starts at %.2f s."),
                                     layer.trimStart),
                              systemImage: "checkmark.circle.fill")
                            .font(.caption).foregroundStyle(Color.green).fixedSize(horizontal: false, vertical: true)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(L("上一页没有同源音乐轨，续播目前无法衔接。", "Previous slide has no matching music track."),
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.caption).foregroundStyle(StudioStyle.amber).fixedSize(horizontal: false, vertical: true)
                            Button(L("改为本页独立起播", "Start Independently on This Slide")) {
                                value(\.continueAcrossPages).wrappedValue = false
                            }.buttonStyle(.link).font(.caption)
                        }
                    }
                }
            }
            PropertyRow(L("音量", "Volume")) {
                Slider(value: value(\.volume), in: 0...1)
                Text("\(Int((layer.volume * 100).rounded()))%").monospacedDigit().frame(width: 38)
            }
            HStack {
                NumericBox(label: L("淡入", "Fade In"), value: value(\.fadeIn), range: 0...86400, suffix: L("秒", "s"))
                NumericBox(label: L("淡出", "Fade Out"), value: value(\.fadeOut), range: 0...86400, suffix: L("秒", "s"))
            }
        }
    }
    private var motionPanel: some View {
        InspectorBlock(L("动画", "Animation")) {
            Picker(L("进场", "Entrance"), selection: value(\.entrance)) {
                ForEach(Motion.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker(L("退场", "Exit"), selection: value(\.exit)) {
                ForEach(Motion.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if layer.exit != .none && layer.duration == 0 { Text(L("设置图层时长后会在末尾播放退场动画。", "Set the layer duration to play an exit animation at the end.")).studioText() }
            NumericBox(label: L("动画时长", "Effect Duration"), value: value(\.motionDuration), range: 0...60, suffix: L("秒", "s"))
            HStack {
                Text(L("\(layer.keyframes.count) 个关键帧", "Keyframes  \(layer.keyframes.count)")).foregroundStyle(StudioStyle.muted)
                Spacer()
                let target = TimelineKeyframeTarget(layer: layer, time: model.playhead)
                Button { model.toggleKeyframe(id) } label: {
                    Label(target.title, systemImage: target.icon)
                }.buttonStyle(StudioButtonStyle(compact: true)).help(target.hint)
            }
            ForEach(layer.keyframes.sorted(by: { $0.time < $1.time })) { key in
                HStack {
                    Button { model.playhead = key.time + layer.start } label: {
                        Label(studioTime(key.time + layer.start), systemImage: "diamond").monospacedDigit().contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(model.selectedKeyframe?.id == key.id ? StudioStyle.accent : StudioStyle.muted)
                    Spacer()
                    GlyphButton(icon: "trash", hint: L("删除关键帧", "Delete keyframe"), size: 20) {
                        var copy = layer; copy.keyframes.removeAll { $0.id == key.id }; model.updateLayer(copy)
                    }
                }
            }
        }
    }
}

private struct AnimationToolsBlock: View {
    @ObservedObject var model: EditorStore
    var body: some View {
        InspectorBlock(L("动画工具", "Animation Tools")) {
            if !model.hasMultipleLayers && MotionPathSheet.canEdit(model.layer) {
                ProductionToolButton(model: model, tool: .motionPath).buttonStyle(.link)
            }
            ProductionToolButton(model: model, tool: .animationTrigger).buttonStyle(.link)
            ProductionToolButton(model: model, tool: .motionPresets).buttonStyle(.link)
            HStack(spacing: 8) {
                ProductionToolButton(model: model, tool: .copyAnimation)
                ProductionToolButton(model: model, tool: .pasteAnimation)
            }.controlSize(.small)
            if let brush = model.animationBrush {
                HStack {
                    Label(brush.sourceName, systemImage: "paintbrush.fill").lineLimit(1).help(brush.sourceName)
                    Spacer(minLength: 3)
                    GlyphButton(icon: "xmark", hint: ProductionTool.endBrush.title) { model.cancelAnimationBrush() }
                }.foregroundStyle(StudioStyle.accent)
            }
        }
    }
}
