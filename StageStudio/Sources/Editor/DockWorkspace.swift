import AppKit
import SwiftUI

private extension DockPanel {
    var minimumSize: CGSize {
        switch self {
        case .navigator: return CGSize(width: 185, height: 165)
        case .inspector: return CGSize(width: 276, height: 132)
        case .notes: return CGSize(width: 186, height: 74)
        case .timeline: return CGSize(width: 292, height: 122)
        }
    }
    func sideWidth(_ editor: EditorLayout) -> CGFloat {
        switch self {
        case .navigator: return editor.navigatorWidth
        case .inspector: return editor.inspectorWidth
        case .notes: return 252
        case .timeline: return 425
        }
    }
    func defaultFloat(in size: CGSize) -> CGRect {
        switch self {
        case .navigator: return CGRect(x: 34, y: 34, width: 228, height: 465)
        case .inspector: return CGRect(x: size.width - 370, y: 34, width: 326, height: 540)
        case .notes: return CGRect(x: size.width * 0.29, y: size.height * 0.26, width: 390, height: 155)
        case .timeline: return CGRect(x: size.width * 0.15, y: size.height - 284, width: min(size.width * 0.7, 850), height: 244)
        }
    }
}

enum DockResize: Hashable {
    case column(DockEdge)
    case split(DockPanel, DockPanel)
    case height(DockPanel)
    case floating(DockPanel)
}

struct DockDivider: Identifiable {
    let id: DockResize
    let frame: CGRect
}

struct DockMove {
    let panel: DockPanel
    let start: CGPoint
    let point: CGPoint
    let forceFloat: Bool
}

/// 所有命中、预览和落下后的排版使用同一个几何模型，不从视图树读回上一帧的位置。
struct DockGeometry {
    let size: CGSize
    let layout: DockLayout
    let editor: EditorLayout
    private(set) var canvas: CGRect = .zero
    private(set) var frames: [DockPanel: CGRect] = [:]
    private(set) var dividers: [DockDivider] = []
    private var centerWidth: CGFloat { min(472, size.width * 0.46) }
    private var centerHeight: CGFloat { min(186, size.height * 0.38) }
    private var gap: CGFloat { min(6, size.width / 12, size.height / 16) }

    init(size: CGSize, layout: DockLayout, editor: EditorLayout) {
        self.size = CGSize(width: max(0, size.width), height: max(0, size.height))
        self.layout = layout
        self.editor = editor
        arrange()
    }

    /// 优先压缩超过最小值的余量。遇到极矮的窗口保留每个面板的入口与舞台区域。
    private static func fit(_ requested: [CGFloat], minimum: [CGFloat], to budget: CGFloat) -> [CGFloat] {
        let floor = minimum.reduce(0, +)
        let total = requested.reduce(0, +)
        if total <= budget { return requested }
        if floor >= budget {
            return minimum.map { max(0, budget) * $0 / max(1, floor) }
        }
        let ratio = (budget - floor) / (total - floor)
        return zip(requested, minimum).map { $1 + ($0 - $1) * ratio }
    }
    private func collapsed(_ item: DockItem) -> Bool {
        item.id == .timeline && layout.timelineCollapsed
    }
    private func minHeight(_ item: DockItem) -> CGFloat {
        if collapsed(item) { return 38 }
        if item.id == .notes && !item.edge.isSide && item.edge != .floating { return 38 }
        return item.id.minimumSize.height
    }
    private func widthNeeded(_ items: [DockItem]) -> CGFloat {
        items.map { $0.id.minimumSize.width }.max() ?? 0
    }
    private mutating func arrange() {
        let sides = [layout.visible(at: .left), layout.visible(at: .right)]
        let sideMin = sides.map { widthNeeded($0) }
        let desiredWidths = sides.enumerated().map { index, items -> CGFloat in
            guard !items.isEmpty else { return 0 }
            let preferred = index == 0 ? layout.leftWidth : layout.rightWidth
            let natural = items.map { $0.id.sideWidth(editor) }.max() ?? 0
            return max(sideMin[index], preferred ?? natural)
        }
        let sideGaps = sides.map { $0.isEmpty ? 0 : gap }
        let widths = Self.fit(desiredWidths, minimum: sideMin, to: size.width - centerWidth - sideGaps.reduce(0, +))
        let left = widths[0] + sideGaps[0]
        let middle = max(0, size.width - left - widths[1] - sideGaps[1])
        for (index, edge) in [DockEdge.left, .right].enumerated() where !sides[index].isEmpty {
            let x = index == 0 ? 0 : size.width - widths[index]
            let bar = index == 0 ? widths[index] : x - gap
            dividers.append(.init(id: .column(edge), frame: CGRect(x: bar, y: 0, width: gap, height: size.height)))
            arrangeColumn(sides[index], at: x, width: widths[index])
        }
        let top = layout.visible(at: .top)
        let bottom = layout.visible(at: .bottom)
        let rows = top + bottom
        let minimum = rows.map(minHeight)
        let desired = rows.enumerated().map { index, item -> CGFloat in
            if collapsed(item) { return 38 }
            let natural: CGFloat
            switch item.id {
            case .notes: natural = 42
            case .timeline: natural = editor.trackHeight(nil)
            case .navigator: natural = 230
            case .inspector: natural = 215
            }
            return max(minimum[index], item.height ?? natural)
        }
        let heights = Self.fit(desired, minimum: minimum, to: size.height - centerHeight - CGFloat(rows.count) * gap)
        var y: CGFloat = 0
        for i in top.indices {
            let item = top[i]
            frames[item.id] = CGRect(x: left, y: y, width: middle, height: heights[i])
            y += heights[i]
            if !collapsed(item) {
                dividers.append(.init(id: .height(item.id), frame: CGRect(x: left, y: y, width: middle, height: gap)))
            }
            y += gap
        }
        var end = size.height
        for i in bottom.indices.reversed() {
            let item = bottom[i]
            let h = heights[top.count + i]
            end -= h
            frames[item.id] = CGRect(x: left, y: end, width: middle, height: h)
            end -= gap
            if !collapsed(item) {
                dividers.append(.init(id: .height(item.id), frame: CGRect(x: left, y: end, width: middle, height: gap)))
            }
        }
        canvas = CGRect(x: left, y: y, width: middle, height: max(0, end - y))
        for item in layout.visible(at: .floating) {
            frames[item.id] = constrained(item.floatingFrame ?? item.id.defaultFloat(in: size), for: item.id)
        }
    }
    private mutating func arrangeColumn(_ items: [DockItem], at x: CGFloat, width: CGFloat) {
        let usable = max(0, size.height - gap * CGFloat(items.count - 1))
        let minimum = items.map(minHeight)
        let weights = items.map { item in
            collapsed(item) ? 0 : item.share ?? (item.id == .notes ? 140 : 320)
        }
        let total = max(1, weights.reduce(0, +))
        let flexible = max(0, usable - CGFloat(items.filter(collapsed).count) * 38)
        let desired = weights.enumerated().map { max(minimum[$0.offset], flexible * $0.element / total) }
        let heights = Self.fit(desired, minimum: minimum, to: usable)
        var y: CGFloat = 0
        for (i, item) in items.enumerated() {
            frames[item.id] = CGRect(x: x, y: y, width: width, height: heights[i])
            y += heights[i]
            guard i + 1 < items.count else { break }
            if !collapsed(item), !collapsed(items[i + 1]) {
                dividers.append(.init(id: .split(item.id, items[i + 1].id),
                                      frame: CGRect(x: x, y: y, width: width, height: gap)))
            }
            y += gap
        }
    }

    func constrained(_ frame: CGRect, for panel: DockPanel) -> CGRect {
        let inset = min(7, size.height / 10, size.width / 10)
        let available = CGSize(width: max(0, size.width - 2 * inset), height: max(0, size.height - 2 * inset))
        let width = min(available.width, max(panel.minimumSize.width, frame.size.width))
        let naturalHeight = max(panel.minimumSize.height, frame.size.height)
        let height = min(available.height, collapsed(layout[panel]) ? 38 : naturalHeight)
        return CGRect(x: min(size.width - inset - width, max(inset, frame.origin.x)),
                      y: min(size.height - inset - height, max(inset, frame.origin.y)),
                      width: width, height: height)
    }

    func labelPosition(for edge: DockEdge) -> CGPoint {
        switch edge {
        case .left: return CGPoint(x: 64, y: size.height / 2)
        case .right: return CGPoint(x: size.width - 64, y: size.height / 2)
        case .top: return CGPoint(x: size.width / 2, y: 23)
        case .bottom: return CGPoint(x: size.width / 2, y: size.height - 23)
        case .floating: return CGPoint(x: size.width / 2, y: size.height / 2)
        }
    }
    func destination(_ move: DockMove) -> DockEdge {
        guard !move.forceFloat else { return .floating }
        let p = move.point
        let zones: [(DockEdge, CGFloat)] = [(.left, p.x), (.right, size.width - p.x),
                                            (.top, p.y), (.bottom, size.height - p.y)]
        // 空侧栏的标签也属于热区，允许将面板直接放到标签中间。
        for (edge, _) in zones {
            let label = labelPosition(for: edge)
            if abs(p.x - label.x) <= 60 && abs(p.y - label.y) <= 18 { return edge }
        }
        if let nearest = zones.min(by: { $0.1 < $1.1 }), nearest.1 <= min(46, size.height * 0.14, size.width * 0.14) {
            return nearest.0
        }
        if let hit = layout.items.first(where: { item in
            item.id != move.panel && item.edge != .floating && frames[item.id]?.contains(p) == true
        }) { return hit.edge }
        return .floating
    }

    func moved(_ move: DockMove) -> DockLayout {
        var result = layout
        let target = destination(move)
        if target == .floating {
            let source = frames[move.panel] ?? .zero
            var frame = layout[move.panel].floatingFrame ?? move.panel.defaultFloat(in: size)
            // 保持鼠标落在拖柄上。侧栏标题很宽时，转为小浮窗也不让手柄跑出窗口。
            let offsetX = min(max(0, move.start.x - source.minX), max(0, frame.width - 20))
            let offsetY = min(max(0, move.start.y - source.minY), 26)
            frame.origin = CGPoint(x: move.point.x - offsetX, y: move.point.y - offsetY)
            let fit = constrained(frame, for: move.panel)
            frame.origin = fit.origin
            result[move.panel].floatingFrame = frame
            result.move(move.panel, to: target)
        } else {
            let before = layout.visible(at: target).first {
                $0.id != move.panel && move.point.y < (frames[$0.id]?.midY ?? 0)
            }
            if layout[move.panel].edge == target {
                let oldOrder = layout.visible(at: target).map(\.id)
                result.move(move.panel, to: target, before: before?.id)
                if result.visible(at: target).map(\.id) == oldOrder { return layout }
            } else {
                result.move(move.panel, to: target, before: before?.id)
            }
        }
        return result
    }

    func resized(_ handle: DockResize, by delta: CGSize) -> DockLayout {
        var result = layout
        switch handle {
        case .column(let edge):
            let items = layout.visible(at: edge)
            guard let first = items.first, let width = frames[first.id]?.width else { break }
            let change = delta.width * (edge == .left ? 1 : -1)
            let maximum = width + canvas.width - centerWidth
            guard maximum >= widthNeeded(items) else { return layout }
            let next = max(widthNeeded(items), min(width + change, maximum))
            guard abs(next - width) > 0.001 else { return layout }
            // 先固定被压缩的另一栏。否则缩小窗口后，拖宽一栏反而会让另一栏恢复原宽度。
            let other: DockEdge = edge == .left ? .right : .left
            let neighbors = layout.visible(at: other)
            if let first = neighbors.first, let shown = frames[first.id]?.width {
                let natural = neighbors.map { $0.id.sideWidth(editor) }.max() ?? 0
                let preferred = (other == .right ? layout.rightWidth : layout.leftWidth) ?? natural
                if preferred > shown + 0.001 {
                    if other == .right { result.rightWidth = shown } else { result.leftWidth = shown }
                }
            }
            if edge == .left { result.leftWidth = next } else { result.rightWidth = next }
        case .split(let first, let second):
            guard let a = frames[first], let b = frames[second] else { break }
            let lower = minHeight(layout[first]) - a.height
            let upper = b.height - minHeight(layout[second])
            guard lower <= upper else { return layout }
            let change = max(lower, min(delta.height, upper))
            guard abs(change) > 0.001 else { return layout }
            for item in layout.visible(at: layout[first].edge) { result[item.id].share = frames[item.id]?.height }
            result[first].share = a.height + change
            result[second].share = b.height - change
        case .height(let panel):
            guard let rect = frames[panel] else { break }
            let change = delta.height * (layout[panel].edge == .top ? 1 : -1)
            let maxHeight = rect.height + canvas.height - centerHeight
            guard maxHeight >= minHeight(layout[panel]) else { return layout }
            let next = max(minHeight(layout[panel]), min(maxHeight, rect.height + change))
            guard abs(next - rect.height) > 0.001 else { return layout }
            if canvas.height <= centerHeight + 0.001 {
                for item in layout.visible(at: .top) + layout.visible(at: .bottom) where !collapsed(item) {
                    result[item.id].height = frames[item.id]?.height
                }
            }
            result[panel].height = next
        case .floating(let panel):
            guard var rect = frames[panel] else { break }
            rect.size.width = min(size.width - 7 - rect.minX, rect.width + delta.width)
            rect.size.height = min(size.height - 7 - rect.minY, rect.height + delta.height)
            result[panel].floatingFrame = constrained(rect, for: panel)
            result.raise(panel)
        }
        return result
    }
}

extension DockLayout {
    mutating func resetSize(_ handle: DockResize) {
        switch handle {
        case .column(let edge):
            if edge == .left { leftWidth = nil } else { rightWidth = nil }
        case .split(let panel, _):
            for item in visible(at: self[panel].edge) { self[item.id].share = nil }
        case .height(let panel): self[panel].height = nil
        case .floating(let panel): self[panel].floatingFrame = nil
        }
    }
    func forPreview() -> Self {
        var copy = self
        for item in items where !item.edge.isSide || item.id == .timeline || item.id == .notes {
            copy[item.id].visible = false
        }
        return copy
    }
}

private struct DockSizing {
    let handle: DockResize
    let delta: CGSize
}

/// 画布始终占据同一个视图位置。面板换边、重排和收起只改变分配的矩形，不卸下原位文字编辑器。
struct DockWorkspace: View {
    @ObservedObject var model: EditorStore
    @ObservedObject private var workspace: WorkspaceLayouts
    let layout: EditorLayout
    @GestureState private var moving: DockMove?
    @GestureState private var sizing: DockSizing?
    @State private var hovered: DockResize?
    private static let coordinates = "Muxu.Editor.Docks"

    init(model: EditorStore, layout: EditorLayout) {
        self.model = model
        self.layout = layout
        workspace = model.workspace
    }

    var body: some View {
        GeometryReader { proxy in
            let current = workspace.snapshot(in: model).current
            let shown = model.player == nil || model.tryingScore ? current : current.forPreview()
            let original = DockGeometry(size: proxy.size, layout: shown, editor: layout)
            let geo = previewSize(in: original)
            ZStack(alignment: .topLeading) {
                stage.inDockRect(geo.canvas)
                ForEach(DockPanel.allCases) { panel in
                    if let frame = geo.frames[panel] {
                        let item = geo.layout[panel]
                        panelView(item, frame: frame, original: original)
                            .disabled(model.player != nil)
                            .opacity(moving?.panel == panel ? 0.54 : 1)
                            .inDockRect(frame)
                            .zIndex(stacking(item, in: geo.layout))
                    }
                }
                ForEach(geo.dividers) { bar in
                    divider(bar, original: original)
                        .inDockRect(bar.frame)
                        .allowsHitTesting(model.player == nil)
                        .zIndex(2)
                }
                if let moving, model.player == nil {
                    DockFeedback(move: moving, original: original)
                        .allowsHitTesting(false).accessibilityHidden(true).zIndex(20)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .background(StudioStyle.base).clipped()
            .coordinateSpace(name: Self.coordinates)
        }
    }
    @ViewBuilder private var stage: some View {
        if let player = model.player, !model.tryingScore {
            InPlacePreview(model: model, player: player)
        } else {
            EditorWorkspace(model: model, layout: layout)
        }
    }
    private func previewSize(in original: DockGeometry) -> DockGeometry {
        guard let sizing, model.player == nil else { return original }
        let resized = original.resized(sizing.handle, by: sizing.delta)
        return DockGeometry(size: original.size, layout: resized, editor: layout)
    }
    private func stacking(_ item: DockItem, in layout: DockLayout) -> Double {
        guard item.edge == .floating else { return 1 }
        return 4 + Double(layout.visible(at: .floating).firstIndex(of: item) ?? 0)
    }

    private func panelView(_ item: DockItem, frame: CGRect, original: DockGeometry) -> some View {
        let floating = item.edge == .floating
        let shape = RoundedRectangle(cornerRadius: floating ? 9 : 0, style: .continuous)
        let compactNotes = item.id == .notes && !floating && !item.edge.isSide
        let collapsed = item.id == .timeline && original.layout.timelineCollapsed
        return VStack(spacing: 0) {
            if item.id != .timeline && !compactNotes {
                titleBar(item, original: original)
                Line()
            }
            switch item.id {
            case .navigator:
                if frame.height < 164 || frame.width < 184 {
                    ScrollView([.horizontal, .vertical]) {
                        PageNavigator(model: model).frame(width: max(185, frame.width), height: max(140, frame.height - 27))
                    }
                } else { PageNavigator(model: model) }
            case .inspector:
                StudioInspector(model: model).id(StudioLanguage.current)
            case .notes:
                HStack(spacing: 6) {
                    if compactNotes {
                        grip(item.id, title: true, original: original).fixedSize()
                        menu(item, original: original)
                        Line(vertical: true).frame(height: 16)
                    }
                    PageNotes(model: model, pageID: model.pageID).id(model.pageID)
                    if compactNotes { hideButton(item) }
                }.padding(.horizontal, compactNotes ? 10 : 7).padding(.vertical, 5)
            case .timeline:
                timeline(item, collapsed: collapsed, original: original)
                    .id(model.pageID)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(item.id == .notes && !floating ? StudioStyle.base : StudioStyle.surface)
        .clipShape(shape)
        .overlay { if floating { shape.strokeBorder(StudioStyle.line, lineWidth: 1).allowsHitTesting(false) } }
        .overlay(alignment: .bottomTrailing) {
            if floating && !collapsed {
                let handle = DockResize.floating(item.id)
                Image(systemName: "arrow.down.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(hovered == handle ? StudioStyle.accent : StudioStyle.muted)
                    .frame(width: 18, height: 18)
                    .background(StudioStyle.panel, in: RoundedRectangle(cornerRadius: 4))
                    .contentShape(Rectangle())
                    .gesture(resizeGesture(handle, original: original))
                    .onTapGesture(count: 2) { reset(handle) }
                    .onHover { hover($0, handle) }
                    .studioPointer(.resizeNWSE, dragging: sizing?.handle == handle)
                    .help(L("拖动调整浮动面板大小，双击复位", "Drag to resize the floating panel or double-click to reset it"))
                    .accessibilityLabel(L("调整", "Resize ") + item.id.title)
                    .accessibilityAdjustableAction { adjust(handle, direction: $0, original: original) }
                    .padding(2)
            }
        }
        .shadow(color: .black.opacity(floating ? 0.21 : 0), radius: floating ? 9 : 0, y: floating ? 3 : 0)
        .simultaneousGesture(TapGesture().onEnded {
            guard floating, model.canArrangeWorkspace else { return }
            workspace.update(in: model) { $0.raise(item.id) }
        })
    }
    private func timeline(_ item: DockItem, collapsed: Bool, original: DockGeometry) -> some View {
        let controls = HStack(spacing: 0) {
            grip(item.id, title: false, original: original)
            menu(item, original: original)
        }.frame(width: 46, height: 26)
        return LayerTimeline(page: model.page, selection: model.layerID, time: model.playhead,
                             durations: model.assets.durations, select: { id in
            let keepAnimation = model.inspector == .animation && model.page.layers.contains { $0.id == id && !$0.kind.isAudio }
            model.selectLayer(id, reveal: !keepAnimation)
        }, seek: { model.playhead = $0 }, update: { model.updateLayer($0, final: $1) },
                             toggleKeyframe: model.toggleKeyframe,
                             commands: TimelineCommands(expanded: !collapsed, toggle: {
            workspace.update(in: model) { next in
                if item.edge.isSide && !collapsed && next.visible(at: item.edge).count == 1 {
                    next[.timeline].visible = false
                } else { next.timelineCollapsed.toggle() }
            }
        }, preview: { model.startPlayback(.page) }, configureAdvance: {
            model.showInspector = true
            model.inspector = .page
        }), assetURL: model.assets.url, editor: model, dockControls: AnyView(controls))
    }
    private func titleBar(_ item: DockItem, original: DockGeometry) -> some View {
        HStack(spacing: 3) {
            grip(item.id, title: true, original: original)
            menu(item, original: original)
            hideButton(item)
        }
        .padding(.horizontal, 5).frame(height: 26).background(StudioStyle.panel)
    }
    private func menu(_ item: DockItem, original: DockGeometry) -> some View {
        Menu {
            DockPanelCommands(model: model, panel: item.id, geometry: original)
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium)).frame(width: 22, height: 22)
        }
        .menuIndicator(.hidden).menuStyle(.borderlessButton).frame(width: 22).tint(StudioStyle.muted)
        .studioPointer(.pointingHand)
        .accessibilityLabel(item.id.title + L("停靠选项", " docking options"))
        .help(L("调整位置、排序或隐藏面板", "Move, reorder, or hide this panel"))
    }
    private func hideButton(_ item: DockItem) -> some View {
        GlyphButton(icon: "xmark", hint: L("隐藏", "Hide ") + item.id.title, size: 21) {
            model[keyPath: item.id.visibility] = false
        }
    }
    private func grip(_ panel: DockPanel, title: Bool, original: DockGeometry) -> some View {
        let active = moving?.panel == panel
        let hint = L("拖到边缘停靠，拖到另一面板上方或下方排序，拖到画布上浮动。按住 ⌥ 可自由移动。",
                     "Drag to an edge to dock, above or below another panel to reorder, or over the canvas to float. Hold ⌥ to move freely.")
        return HStack(spacing: 4) {
            Canvas { context, _ in
                for x in [CGFloat(1), 6] {
                    for y in [CGFloat(0), 5, 10] {
                        context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 2.5, height: 2.5)), with: .foreground)
                    }
                }
            }.frame(width: 10, height: 13).padding(.horizontal, 5)
            if title {
                Text(panel.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .frame(width: title ? nil : 24, height: 24)
        .foregroundStyle(active ? StudioStyle.accent : StudioStyle.muted)
        .contentShape(Rectangle()).studioRowHover(radius: 4)
        .studioPointer(active ? .closedHand : .openHand, dragging: active)
        .gesture(moveGesture(panel, original: original))
        .contextMenu { DockPanelCommands(model: model, panel: panel, geometry: original) }
        .help(hint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("移动", "Move ") + panel.title)
        .accessibilityHint(hint)
    }

    private func moveGesture(_ panel: DockPanel, original: DockGeometry) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.coordinates))
            .updating($moving) { value, state, _ in
                guard model.canArrangeWorkspace else { return }
                state = DockMove(panel: panel, start: value.startLocation, point: value.location,
                                 forceFloat: NSEvent.modifierFlags.contains(.option))
            }
            .onEnded { value in
                guard model.canArrangeWorkspace, original.layout[panel].visible else { return }
                let move = DockMove(panel: panel, start: value.startLocation, point: value.location,
                                    forceFloat: NSEvent.modifierFlags.contains(.option))
                workspace.update(in: model) { $0 = original.moved(move) }
            }
    }

    private func hover(_ inside: Bool, _ handle: DockResize) {
        if inside { hovered = handle } else if hovered == handle { hovered = nil }
    }
    private func divider(_ bar: DockDivider, original: DockGeometry) -> some View {
        let vertical = bar.frame.width < bar.frame.height
        let active = hovered == bar.id || sizing?.handle == bar.id
        return ZStack {
            StudioStyle.panel
            Line(vertical: vertical)
            Capsule().fill(active ? StudioStyle.accent : StudioStyle.faint.opacity(0.5))
                .frame(width: vertical ? 3 : 33, height: vertical ? 33 : 3)
        }
        .contentShape(Rectangle())
        .onHover { hover($0, bar.id) }
        .onDisappear { hover(false, bar.id) }
        .studioPointer(vertical ? .resizeHorizontal : .resizeVertical, dragging: sizing?.handle == bar.id)
        .gesture(resizeGesture(bar.id, original: original))
        .onTapGesture(count: 2) { reset(bar.id) }
        .help(L("拖动调整大小，双击恢复默认尺寸", "Drag to resize or double-click to reset"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(bar.id.label)
        .accessibilityAdjustableAction { adjust(bar.id, direction: $0, original: original) }
    }
    private func adjust(_ handle: DockResize, direction: AccessibilityAdjustmentDirection, original: DockGeometry) {
        guard model.canArrangeWorkspace else { return }
        var step: CGFloat = direction == .increment ? 20 : -20
        if case .height(let panel) = handle, original.layout[panel].edge == .bottom { step *= -1 }
        if case .column(.right) = handle { step *= -1 }
        workspace.update(in: model) { $0 = original.resized(handle, by: CGSize(width: step, height: step)) }
    }
    private func reset(_ handle: DockResize) {
        guard model.canArrangeWorkspace else { return }
        workspace.update(in: model) { $0.resetSize(handle) }
    }
    private func resizeGesture(_ handle: DockResize, original: DockGeometry) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.coordinates))
            .updating($sizing) { value, state, _ in
                guard model.canArrangeWorkspace else { return }
                state = DockSizing(handle: handle, delta: value.translation)
            }
            .onEnded { value in
                guard model.canArrangeWorkspace else { return }
                workspace.update(in: model) { $0 = original.resized(handle, by: value.translation) }
            }
    }
}

private extension DockResize {
    var label: String {
        switch self {
        case .column(let edge): return edge == .left ? L("左栏宽度", "Left column width") : L("右栏宽度", "Right column width")
        case .split(let panel, _), .height(let panel): return panel.title + L("高度", " height")
        case .floating(let panel): return panel.title + L("大小", " size")
        }
    }
}

private extension View {
    func inDockRect(_ rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY)
    }
}

private struct DockFeedback: View {
    let move: DockMove
    let original: DockGeometry
    var body: some View {
        let size = original.size
        let destination = original.destination(move)
        let next = DockGeometry(size: size, layout: original.moved(move), editor: original.editor)
        let target = next.frames[move.panel] ?? .zero
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8)
                .fill(StudioStyle.accent.opacity(0.16))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(StudioStyle.accent, lineWidth: 2))
                .inDockRect(target)
            ForEach([DockEdge.left, .right, .top, .bottom]) { edge in
                Label(edge.title, systemImage: edge.symbol)
                    .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(edge == destination ? Color.white : StudioStyle.white)
                    .padding(.horizontal, 9).frame(height: 28)
                    .background(edge == destination ? StudioStyle.actionFill : StudioStyle.surface, in: Capsule())
                    .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
                    .position(original.labelPosition(for: edge))
            }
            if destination == .floating {
                Label(L("浮动", "Float") + " · " + move.panel.title, systemImage: move.panel.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 11).frame(height: 28).foregroundStyle(.white)
                    .background(StudioStyle.actionFill, in: Capsule())
                    .position(x: target.midX, y: target.midY)
            }
        }.frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}
