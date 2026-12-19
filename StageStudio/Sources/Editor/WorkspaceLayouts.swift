import SwiftUI
import Combine

enum DockPanel: String, CaseIterable, Codable, Identifiable {
    case navigator, inspector, notes, timeline
    var id: Self { self }
    var title: String {
        switch self {
        case .navigator: return L("页面导航器", "Slide Navigator")
        case .inspector: return L("属性检查器", "Inspector")
        case .notes: return L("页面备注", "Slide Notes")
        case .timeline: return L("时间轴", "Timeline")
        }
    }
    var symbol: String {
        switch self {
        case .navigator: return "rectangle.stack"
        case .inspector: return "slider.horizontal.3"
        case .notes: return "note.text"
        case .timeline: return "timeline.selection"
        }
    }
    var defaultEdge: DockEdge {
        switch self {
        case .navigator: return .left
        case .inspector: return .right
        case .notes, .timeline: return .bottom
        }
    }
    var visibility: ReferenceWritableKeyPath<EditorStore, Bool> {
        switch self {
        case .navigator: return \.showNavigator
        case .inspector: return \.showInspector
        case .notes: return \.showNotes
        case .timeline: return \.showTimeline
        }
    }
}

enum DockEdge: String, CaseIterable, Codable, Identifiable {
    case left, right, top, bottom, floating
    var id: Self { self }
    var isSide: Bool { self == .left || self == .right }
    var title: String {
        switch self {
        case .left: return L("停靠左侧", "Dock Left")
        case .right: return L("停靠右侧", "Dock Right")
        case .top: return L("停靠顶部", "Dock at Top")
        case .bottom: return L("停靠底部", "Dock at Bottom")
        case .floating: return L("浮动", "Float")
        }
    }
    var symbol: String {
        switch self {
        case .left: return "sidebar.left"
        case .right: return "sidebar.right"
        case .top: return "rectangle.topthird.inset.filled"
        case .bottom: return "rectangle.bottomthird.inset.filled"
        case .floating: return "macwindow.on.rectangle"
        }
    }
}

/// 尺寸按窗口内的屏幕点记录。窗口暂时变小时只约束显示值，放大后仍能找回原来的大小。
struct DockItem: Codable, Equatable, Identifiable {
    let id: DockPanel
    var edge: DockEdge
    var visible = true
    var height: CGFloat?
    var share: CGFloat?
    var floatingFrame: CGRect?

    init(_ id: DockPanel) {
        self.id = id
        edge = id.defaultEdge
    }
}

/// 每个面板只出现一次。数组的顺序决定各栏从上到下的排列和浮动面板的层叠顺序。
struct DockLayout: Codable, Equatable {
    var items = DockPanel.allCases.map(DockItem.init)
    var leftWidth: CGFloat?
    var rightWidth: CGFloat?
    var timelineCollapsed = false

    subscript(id: DockPanel) -> DockItem {
        get { items.first(where: { $0.id == id }) ?? DockItem(id) }
        set {
            guard newValue.id == id else { return }
            if let i = items.firstIndex(where: { $0.id == id }) { items[i] = newValue }
            else { items.append(newValue) }
        }
    }
    func visible(at edge: DockEdge) -> [DockItem] { items.filter { $0.visible && $0.edge == edge } }

    mutating func move(_ panel: DockPanel, to edge: DockEdge, before next: DockPanel? = nil) {
        var item = self[panel]
        if item.edge != edge { item.share = nil }
        item.edge = edge
        item.visible = true
        if panel == .timeline && edge.isSide { timelineCollapsed = false }
        items.removeAll { $0.id == panel }
        if let next, let index = items.firstIndex(where: { $0.id == next && $0.edge == edge }) {
            items.insert(item, at: index)
        } else {
            items.append(item)
        }
    }

    mutating func raise(_ panel: DockPanel) {
        guard self[panel].visible, self[panel].edge == .floating,
              visible(at: .floating).last?.id != panel else { return }
        move(panel, to: .floating)
    }

    mutating func reorder(_ panel: DockPanel, by delta: Int) {
        let edge = self[panel].edge
        let group = visible(at: edge).map(\.id)
        guard let index = group.firstIndex(of: panel), group.indices.contains(index + delta),
              let first = items.firstIndex(where: { $0.id == panel }),
              let second = items.firstIndex(where: { $0.id == group[index + delta] }) else { return }
        items.swapAt(first, second)
    }

    mutating func show(_ panel: DockPanel, visible: Bool) {
        self[panel].visible = visible
        guard visible else { return }
        raise(panel)
        if panel == .timeline { timelineCollapsed = false }
    }

    func readingVisibility(from model: EditorStore) -> Self {
        var copy = self
        for panel in DockPanel.allCases where copy[panel].visible != model[keyPath: panel.visibility] {
            copy.show(panel, visible: model[keyPath: panel.visibility])
        }
        return copy
    }

    func normalized() -> Self {
        var layout = self
        var seen = Set<DockPanel>()
        layout.items = items.filter { seen.insert($0.id).inserted }
        for id in DockPanel.allCases where !seen.contains(id) { layout.items.append(DockItem(id)) }
        func length(_ value: CGFloat?) -> CGFloat? {
            guard let value, value.isFinite, value > 0 else { return nil }
            return min(16_384, value)
        }
        layout.leftWidth = length(leftWidth)
        layout.rightWidth = length(rightWidth)
        for i in layout.items.indices {
            var item = layout.items[i]
            item.height = length(item.height)
            item.share = length(item.share)
            if let r = item.floatingFrame,
               !r.origin.x.isFinite || !r.origin.y.isFinite || length(r.size.width) == nil || length(r.size.height) == nil {
                item.floatingFrame = nil
            }
            layout.items[i] = item
        }
        return layout
    }
}

struct SavedWorkspace: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var layout: DockLayout
}

struct WorkspaceLayoutArchive: Codable, Equatable {
    var current = DockLayout()
    var saved: [SavedWorkspace] = []

    func nameError(_ name: String, excluding id: UUID? = nil) -> String? {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return L("请输入布局名称。", "Enter a layout name.") }
        guard value.count <= 48, value.rangeOfCharacter(from: .controlCharacters) == nil else {
            return L("请使用不超过 48 个字符的单行名称。", "Use a single line of up to 48 characters.")
        }
        if saved.contains(where: { $0.id != id && $0.name.compare(value, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame }) {
            return L("已存在同名布局，请换一个名称。", "A layout with this name already exists.")
        }
        return nil
    }
    @discardableResult mutating func save(_ name: String) -> UUID? {
        guard nameError(name) == nil else { return nil }
        let savedID = UUID()
        saved.append(SavedWorkspace(id: savedID, name: name.trimmingCharacters(in: .whitespacesAndNewlines), layout: current))
        return savedID
    }
    @discardableResult mutating func rename(_ id: UUID, to name: String) -> Bool {
        guard let index = saved.firstIndex(where: { $0.id == id }), nameError(name, excluding: id) == nil else { return false }
        saved[index].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return true
    }
    mutating func load(_ id: UUID) {
        if let match = saved.first(where: { $0.id == id }) { current = match.layout }
    }
    mutating func overwrite(_ id: UUID) {
        if let index = saved.firstIndex(where: { $0.id == id }) { saved[index].layout = current }
    }
    mutating func remove(_ id: UUID) { saved.removeAll { $0.id == id } }

    func normalized() -> Self {
        var result = Self(current: current.normalized())
        var seen = Set<UUID>()
        for entry in saved where result.nameError(entry.name) == nil && seen.insert(entry.id).inserted {
            let name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            result.saved.append(.init(id: entry.id, name: name, layout: entry.layout.normalized()))
        }
        return result
    }
}

/// 主窗口启动时才连接本机偏好。文稿替换、演出快照和独立窗口均不携带这份数据。
final class WorkspaceLayouts: ObservableObject {
    static let preferenceKey = "Muxu.WorkspaceLayouts.v1"
    @Published private(set) var archive = WorkspaceLayoutArchive()
    private var history: [WorkspaceLayoutArchive] = []
    private var future: [WorkspaceLayoutArchive] = []
    private var visibilityObserver: AnyCancellable?
    private var defaults: UserDefaults?
    private var applying = false

    var canUndo: Bool { !history.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    func connect(to model: EditorStore, defaults: UserDefaults?) {
        visibilityObserver = nil
        self.defaults = defaults
        history.removeAll()
        future.removeAll()
        if let data = defaults?.data(forKey: Self.preferenceKey),
           let decoded = try? JSONDecoder().decode(WorkspaceLayoutArchive.self, from: data) {
            archive = decoded.normalized()
            applyVisibility(to: model)
        } else {
            archive.current = archive.current.readingVisibility(from: model)
        }
        // 同一面板再次收到“显示”命令时，也要将被遮住的浮窗移到最前，或展开已折叠的时间轴。
        visibilityObserver = Publishers.Merge4(
            model.$showNavigator.dropFirst().map { (DockPanel.navigator, $0) },
            model.$showInspector.dropFirst().map { (DockPanel.inspector, $0) },
            model.$showNotes.dropFirst().map { (DockPanel.notes, $0) },
            model.$showTimeline.dropFirst().map { (DockPanel.timeline, $0) }
        ).sink { [weak self] id, visible in
            guard let self, !self.applying else { return }
            var next = self.archive
            next.current.show(id, visible: visible)
            self.record(next)
        }
    }

    func snapshot(in model: EditorStore) -> WorkspaceLayoutArchive {
        var result = archive
        result.current = result.current.readingVisibility(from: model)
        return result
    }

    func update(in model: EditorStore, _ action: (inout DockLayout) -> Void) {
        var next = snapshot(in: model)
        action(&next.current)
        apply(next, in: model)
    }
    func apply(_ next: WorkspaceLayoutArchive, in model: EditorStore) {
        guard model.player == nil, !model.editingGame, !model.showPageBrowser else { return }
        record(next)
        applyVisibility(to: model)
    }
    func undo(in model: EditorStore) {
        guard model.canArrangeWorkspace, let previous = history.popLast() else { return }
        future.append(archive)
        install(previous)
        applyVisibility(to: model)
    }
    func redo(in model: EditorStore) {
        guard model.canArrangeWorkspace, let next = future.popLast() else { return }
        history.append(archive)
        install(next)
        applyVisibility(to: model)
    }
    private func applyVisibility(to model: EditorStore) {
        applying = true
        defer { applying = false }
        for item in archive.current.items where model[keyPath: item.id.visibility] != item.visible {
            model[keyPath: item.id.visibility] = item.visible
        }
    }
    private func record(_ next: WorkspaceLayoutArchive) {
        guard next != archive else { return }
        history.append(archive)
        if history.count > 24 { history.removeFirst() }
        future.removeAll()
        install(next)
    }
    private func install(_ next: WorkspaceLayoutArchive) {
        archive = next
        if let defaults, let data = try? JSONEncoder().encode(next) {
            defaults.set(data, forKey: Self.preferenceKey)
        }
    }
}

extension EditorStore {
    var canArrangeWorkspace: Bool { canOpenEditorTool && !editingGame && !showPageBrowser }
    func requestWorkspaceLayouts() {
        guard canArrangeWorkspace else { return }
        finishDirectEditing()
        activeSheet = .workspaceLayouts
    }
    func restoreDefaultWorkspace() {
        guard canArrangeWorkspace else { return }
        workspace.update(in: self) { $0 = DockLayout() }
    }
}

/// 标题菜单和“显示”菜单共用动作。所有拖动都有可从键盘选择的停靠、排序与尺寸选项。
struct DockPanelCommands: View {
    @ObservedObject var model: EditorStore
    let panel: DockPanel
    var geometry: DockGeometry? = nil

    var body: some View {
        let current = model.workspace.snapshot(in: model).current
        let item = current[panel]
        let siblings = current.visible(at: item.edge)
        let floating = item.edge == .floating
        let index = siblings.firstIndex(of: item) ?? 0
        Button(item.visible ? L("隐藏", "Hide ") + panel.title : L("显示", "Show ") + panel.title) {
            model[keyPath: panel.visibility].toggle()
        }
        Divider()
        ForEach(DockEdge.allCases) { edge in
            Button {
                model.workspace.update(in: model) { layout in
                    if layout[panel].edge != edge { layout.move(panel, to: edge) }
                    else { layout.show(panel, visible: true) }
                    if panel == .timeline { layout.timelineCollapsed = false }
                }
            } label: {
                Label(edge.title, systemImage: item.visible && edge == item.edge ? "checkmark" : edge.symbol)
            }
        }
        if item.visible {
            Divider()
            if floating {
                Button(L("移到最前", "Bring to Front")) {
                    model.workspace.update(in: model) { $0.raise(panel) }
                }.disabled(index == siblings.count - 1)
                Button(L("返回默认位置", "Return to Default Dock")) {
                    model.workspace.update(in: model) {
                        $0.move(panel, to: panel.defaultEdge, before: panel == .notes ? .timeline : nil)
                    }
                }
            } else {
                Button(L("向上移动", "Move Up")) { model.workspace.update(in: model) { $0.reorder(panel, by: -1) } }
                    .disabled(index == 0)
                Button(L("向下移动", "Move Down")) { model.workspace.update(in: model) { $0.reorder(panel, by: 1) } }
                    .disabled(index == siblings.count - 1)
            }
            let handle: DockResize = floating ? .floating(panel) : item.edge.isSide ? .column(item.edge) : .height(panel)
            if let geometry, !(panel == .timeline && current.timelineCollapsed) {
                Button(L("增大面板", "Enlarge Panel")) { nudge(geometry, handle, by: 32) }
                Button(L("缩小面板", "Shrink Panel")) { nudge(geometry, handle, by: -32) }
            }
            Button(floating ? L("重置浮动位置和大小", "Reset Floating Position and Size") : L("恢复默认尺寸", "Reset Size")) {
                model.workspace.update(in: model) { layout in
                    layout.resetSize(handle)
                    if item.edge.isSide {
                        for sibling in siblings { layout[sibling.id].share = nil }
                    }
                }
            }
        }
    }
    private func nudge(_ geometry: DockGeometry, _ handle: DockResize, by amount: CGFloat) {
        let edge = geometry.layout[panel].edge
        let delta = CGSize(width: edge == .right ? -amount : amount, height: edge == .bottom ? -amount : amount)
        model.workspace.update(in: model) { $0 = geometry.resized(handle, by: delta) }
    }
}

struct WorkspaceLayoutMenu: View {
    @ObservedObject var model: EditorStore
    @ObservedObject private var workspace: WorkspaceLayouts

    init(model: EditorStore) {
        self.model = model
        workspace = model.workspace
    }
    var body: some View {
        let state = workspace.snapshot(in: model)
        Menu(L("工作区布局", "Workspace Layouts")) {
            Button(L("保存与管理布局…", "Save and Manage Layouts…")) { model.requestWorkspaceLayouts() }
            Button(L("恢复默认布局", "Restore Default Layout")) { model.restoreDefaultWorkspace() }
            if !state.saved.isEmpty {
                Divider()
                ForEach(state.saved) { entry in
                    Button {
                        workspace.update(in: model) { $0 = entry.layout }
                    } label: {
                        if entry.layout == state.current { Label(entry.name, systemImage: "checkmark") }
                        else { Text(verbatim: entry.name) }
                    }
                }
            }
            Divider()
            Button(L("撤销布局更改", "Undo Layout Change")) { workspace.undo(in: model) }.disabled(!workspace.canUndo)
            Button(L("重做布局更改", "Redo Layout Change")) { workspace.redo(in: model) }.disabled(!workspace.canRedo)
            Divider()
            ForEach(DockPanel.allCases) { panel in
                Menu(panel.title) { DockPanelCommands(model: model, panel: panel) }
            }
        }.disabled(!model.canArrangeWorkspace)
    }
}

private enum LayoutConfirmation: Identifiable {
    case replace(SavedWorkspace)
    case remove(SavedWorkspace)
    var id: UUID {
        switch self {
        case .replace(let item), .remove(let item): return item.id
        }
    }
}

/// 先在副本内试选和管理，取消不修改当前工作区，也不会删掉已经存好的布局。
struct WorkspaceLayoutsSheet: View {
    @ObservedObject var model: EditorStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: WorkspaceLayoutArchive
    @State private var name = ""
    @State private var renaming: UUID?
    @State private var confirmation: LayoutConfirmation?
    @FocusState private var editingName: Bool

    init(model: EditorStore) {
        self.model = model
        _draft = State(initialValue: model.workspace.snapshot(in: model))
    }
    private var editing: Bool { renaming != nil || !name.isEmpty }
    private var error: String? { editing ? draft.nameError(name, excluding: renaming) : nil }
    private var matching: String? { draft.saved.first(where: { $0.layout == draft.current })?.name }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(L("工作区布局", "Workspace Layouts"), systemImage: "rectangle.3.group")
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
                Button(L("恢复默认布局", "Restore Default Layout")) {
                    draft.current = DockLayout()
                }.buttonStyle(StudioButtonStyle(compact: true)).disabled(editing || draft.current == DockLayout())
            }.padding(.horizontal, 22).frame(height: 56).background(StudioStyle.panel)
            Line()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        currentPreview.id("current")
                        Grid(horizontalSpacing: 16, verticalSpacing: 8) {
                            GridRow {
                                panelControls(.navigator)
                                panelControls(.inspector)
                            }
                            GridRow {
                                panelControls(.notes)
                                panelControls(.timeline)
                            }
                        }.disabled(renaming != nil)
                        nameField
                        Line()
                        Text(L("已保存的布局", "Saved Layouts"))
                            .font(.system(size: 13, weight: .semibold))
                        if draft.saved.isEmpty {
                            Text(L("输入名称即可将当前布局保存到这台 Mac。", "Enter a name to save the current layout on this Mac."))
                                .studioText().padding(.bottom, 8)
                        }
                        LazyVStack(spacing: 6) {
                            ForEach(draft.saved) { item in
                                savedRow(item) {
                                    name = item.name
                                    renaming = item.id
                                    proxy.scrollTo("current", anchor: .top)
                                    editingName = true
                                }
                            }
                        }
                    }.padding(22)
                }
            }
            Line()
            HStack(spacing: 10) {
                Text(L("点按“完成”应用更改。本机会记住上次布局，演出文稿保持不变。",
                       "Done applies your changes. This Mac remembers the latest layout separately from your show."))
                    .studioText()
                Spacer(minLength: 8)
                Button(L("取消", "Cancel")) { dismiss() }.buttonStyle(StudioButtonStyle()).keyboardShortcut(.cancelAction)
                Button(editing ? L("保存并完成", "Save and Done") : L("完成", "Done")) {
                    guard error == nil, model.activeSheet == .workspaceLayouts, model.player == nil else { return }
                    if editing { commitName() }
                    model.workspace.apply(draft, in: model)
                    dismiss()
                }.buttonStyle(StudioButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(error != nil || model.player != nil)
            }.padding(.horizontal, 22).frame(height: 58).background(StudioStyle.panel)
        }
        .studioSheetSize(width: 862, height: 560)
        .alert(item: $confirmation) { request in
            switch request {
            case .replace(let item):
                return Alert(title: Text(L("替换“\(item.name)”？", "Replace “\(item.name)”?")),
                             message: Text(L("使用上方预览中的排列替换此布局。", "Use the arrangement shown in the current preview.")),
                             primaryButton: .default(Text(L("替换", "Replace"))) { draft.overwrite(item.id) },
                             secondaryButton: .cancel(Text(L("取消", "Cancel"))))
            case .remove(let item):
                return Alert(title: Text(L("删除“\(item.name)”？", "Delete “\(item.name)”?")),
                             message: Text(L("当前面板的排列会保留。", "The current panel arrangement will stay in place.")),
                             primaryButton: .destructive(Text(L("删除", "Delete"))) { draft.remove(item.id) },
                             secondaryButton: .cancel(Text(L("取消", "Cancel"))))
            }
        }
    }
    private var currentPreview: some View {
        HStack(spacing: 20) {
            WorkspaceThumbnail(layout: draft.current).frame(width: 218, height: 116)
            VStack(alignment: .leading, spacing: 8) {
                Text(matching ?? L("当前布局", "Current Layout"))
                    .font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(L("拖动面板标题或点状把手，在四边停靠。放到另一个面板的上半部或下半部即可排序。",
                       "Drag a title or dotted handle to any edge. Drop in the upper or lower half of a panel to order them."))
                    .studioText()
                Text(L("拖到画布上可浮动，按住 ⌥ 可自由移动。拖动分隔线调整大小，双击复位。",
                       "Drop over the canvas to float. Hold ⌥ to move freely. Drag dividers to resize or double-click to reset."))
                    .studioText()
                Text(L("在“显示”菜单中重新打开隐藏的面板。", "Use View to reopen hidden panels."))
                    .studioText()
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func panelControls(_ panel: DockPanel) -> some View {
        let item = draft.current[panel]
        let siblings = draft.current.visible(at: item.edge)
        let index = siblings.firstIndex(of: item) ?? 0
        let floating = item.edge == .floating
        return HStack(spacing: 6) {
            Toggle(panel.title, isOn: Binding(
                get: { draft.current[panel].visible },
                set: { draft.current.show(panel, visible: $0) }
            )).toggleStyle(.checkbox).lineLimit(1)
            Spacer(minLength: 2)
            Picker(panel.title, selection: Binding(
                get: { draft.current[panel].edge },
                set: { draft.current.move(panel, to: $0) }
            )) {
                ForEach(DockEdge.allCases) { edge in
                    Label(edge.title, systemImage: edge.symbol).tag(edge)
                }
            }.labelsHidden().frame(width: 156)
                .help(L("选择停靠位置并显示面板", "Choose where to show this panel"))
            GlyphButton(icon: floating ? "arrow.backward" : "arrow.up",
                        hint: floating ? L("后移一层", "Send Backward") : L("向上移动", "Move Up"), size: 23) {
                draft.current.reorder(panel, by: -1)
            }.disabled(!item.visible || index == 0)
            GlyphButton(icon: floating ? "arrow.forward" : "arrow.down",
                        hint: floating ? L("前移一层", "Bring Forward") : L("向下移动", "Move Down"), size: 23) {
                draft.current.reorder(panel, by: 1)
            }.disabled(!item.visible || index + 1 >= siblings.count)
        }
        .font(.system(size: 12.5)).padding(.horizontal, 10).frame(height: 37)
        .background(StudioStyle.panel, in: RoundedRectangle(cornerRadius: 6))
    }
    private var nameField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                Text(renaming == nil ? L("将当前布局存为", "Save Current Layout As") : L("重命名布局", "Rename Layout"))
                    .fontWeight(.medium)
                TextField(L("布局名称", "Layout name"), text: $name)
                    .textFieldStyle(FieldStyle()).focused($editingName)
                    .onSubmit { if editing && error == nil { commitName() } }
                if editing {
                    GlyphButton(icon: "xmark.circle", hint: L("取消输入", "Cancel Name Edit"), size: 23) { cancelName() }
                }
                Button(renaming == nil ? L("添加布局", "Add Layout") : L("重命名", "Rename")) { commitName() }
                    .buttonStyle(StudioButtonStyle()).disabled(!editing || error != nil)
            }
            if let error { Text(error).font(.caption).foregroundStyle(StudioStyle.danger) }
        }
    }
    private func commitName() {
        guard draft.nameError(name, excluding: renaming) == nil else { return }
        if let renaming { draft.rename(renaming, to: name) } else { draft.save(name) }
        cancelName()
    }
    private func cancelName() {
        renaming = nil
        name = ""
        editingName = false
    }
    private func savedRow(_ item: SavedWorkspace, rename: @escaping () -> Void) -> some View {
        let selected = item.layout == draft.current
        return HStack(spacing: 11) {
            WorkspaceThumbnail(layout: item.layout).frame(width: 92, height: 51)
            Text(verbatim: item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(item.name)
            Spacer(minLength: 4)
            Button(selected ? L("已选用", "Selected") : L("载入", "Load")) {
                draft.load(item.id)
            }.buttonStyle(StudioButtonStyle(compact: true)).disabled(selected || editing)
            Button(L("重命名", "Rename"), action: rename).buttonStyle(StudioButtonStyle(compact: true)).disabled(editing)
            Button(L("用当前布局替换", "Replace with Current")) { confirmation = .replace(item) }
                .buttonStyle(StudioButtonStyle(compact: true)).disabled(selected || editing)
            GlyphButton(icon: "trash", hint: L("删除布局", "Delete Layout") + " · " + item.name) {
                confirmation = .remove(item)
            }.disabled(editing)
        }
        .padding(9)
        .background(selected ? StudioStyle.accent.opacity(0.08) : StudioStyle.panel, in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct WorkspaceThumbnail: View {
    let layout: DockLayout
    var body: some View {
        GeometryReader { proxy in
            let size = CGSize(width: 1360, height: 730)
            let geometry = DockGeometry(size: size, layout: layout, editor: EditorLayout(size: CGSize(width: 1360, height: 850)))
            let scale = min(proxy.size.width / size.width, proxy.size.height / size.height)
            ZStack(alignment: .topLeading) {
                StudioStyle.base
                RoundedRectangle(cornerRadius: 2).fill(StudioStyle.accent.opacity(0.65))
                    .frame(width: geometry.canvas.width * 0.86 * scale, height: min(geometry.canvas.height * 0.76, geometry.canvas.width * 0.27) * scale)
                    .position(x: geometry.canvas.midX * scale, y: geometry.canvas.midY * scale)
                ForEach(layout.items) { item in
                    if let rect = geometry.frames[item.id] {
                        let floating = item.edge == .floating
                        RoundedRectangle(cornerRadius: 2)
                            .fill(floating ? StudioStyle.surface : StudioStyle.panel)
                            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(floating ? StudioStyle.accent : StudioStyle.line))
                            .overlay {
                                if min(rect.width, rect.height) * scale > 13 {
                                    Image(systemName: item.id.symbol).font(.system(size: min(13, scale * 90)))
                                        .foregroundStyle(StudioStyle.muted)
                                }
                            }
                            .frame(width: rect.width * scale, height: rect.height * scale)
                            .position(x: rect.midX * scale, y: rect.midY * scale)
                            .zIndex(floating ? 1 : 0)
                    }
                }
            }.clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(StudioStyle.line))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(layout.items.filter(\.visible).map { $0.id.title + " · " + $0.edge.title }.joined(separator: ", "))
    }
}
