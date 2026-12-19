import SwiftUI
import UniformTypeIdentifiers

func slideCountLabel(_ count: Int) -> String {
    L("\(count) 页", count == 1 ? "1 slide" : "\(count) slides")
}

/// Pure document operations keep each batch inside a single undo transaction.
enum PageBrowserOperations {
    /// 预告的落点必须真的改变页序或所属场景。目标失效时不回退到场景末尾。
    static func canMove(_ ids: Set<UUID>, in project: StageProject, to sceneID: UUID, before target: UUID? = nil) -> Bool {
        guard project.kind == .show, !ids.isEmpty, target.map({ !ids.contains($0) }) ?? true,
              let scene = project.acts.lazy.flatMap(\.scenes).first(where: { $0.id == sceneID }) else { return false }
        let order = scene.pages.map(\.id)
        let destination = target.flatMap { order.firstIndex(of: $0) } ?? order.count
        if target != nil && destination == order.count { return false }
        if destination >= ids.count && Set(order[(destination-ids.count)..<destination]) == ids { return false }
        return ids.isSubset(of: Set(project.pages.map(\.id)))
    }
    static func move(_ ids: Set<UUID>, in project: inout StageProject, to sceneID: UUID, before target: UUID? = nil) {
        guard canMove(ids, in: project, to: sceneID, before: target) else { return }
        let moving = project.pages.filter { ids.contains($0.id) }
        for a in project.acts.indices {
            for s in project.acts[a].scenes.indices { project.acts[a].scenes[s].pages.removeAll { ids.contains($0.id) } }
        }
        for a in project.acts.indices {
            guard let s = project.acts[a].scenes.firstIndex(where: { $0.id == sceneID }) else { continue }
            let index = project.acts[a].scenes[s].pages.firstIndex(where: { $0.id == target }) ?? project.acts[a].scenes[s].pages.count
            project.acts[a].scenes[s].pages.insert(contentsOf: moving, at: index)
            return
        }
    }
    @discardableResult static func duplicate(_ ids: Set<UUID>, in project: inout StageProject) -> Set<UUID> {
        var result = Set<UUID>()
        for a in project.acts.indices {
            for s in project.acts[a].scenes.indices {
                project.acts[a].scenes[s].pages = project.acts[a].scenes[s].pages.flatMap { page -> [StagePage] in
                    guard ids.contains(page.id) else { return [page] }
                    var copy = page.copied(); copy.name += L(" 副本", " Copy"); result.insert(copy.id)
                    return [page, copy]
                }
            }
        }
        return result
    }
    static func delete(_ ids: Set<UUID>, in project: inout StageProject) {
        guard project.pages.contains(where: { !ids.contains($0.id) }) else { return }
        for a in project.acts.indices {
            for s in project.acts[a].scenes.indices { project.acts[a].scenes[s].pages.removeAll { ids.contains($0.id) } }
        }
    }
}

struct PageBrowser: View {
    @ObservedObject var model: EditorStore
    // 让菜单和快捷键立即读到同一选区。编辑页仍是批量转场的样式来源。
    private var selected: Set<UUID> {
        get { model.browserSelection ?? [] }
        nonmutating set {
            if model.browserSelection != newValue { model.browserSelection = newValue }
        }
    }
    @State private var anchor: UUID?
    @State private var collapsed = Set<UUID>()
    @State private var dragging = Set<UUID>()
    @State private var dropTarget: UUID?
    @State private var thumbnailWidth = 210.0
    @State private var query = ""

    private static let dragType = UTType(exportedAs: "org.muxu.page-browser.pages")
    private var pages: [StagePage] { model.project.pages }
    private var visibleIDs: [UUID] {
        model.project.acts.filter { !collapsed.contains($0.id) }.flatMap { $0.scenes }
            .filter { !collapsed.contains($0.id) }.flatMap(\.pages).filter(matches).map(\.id)
    }
    private func matches(_ page: StagePage) -> Bool { query.isEmpty || page.name.localizedStandardContains(query) }
    private var selectionSummary: String {
        let hidden = selected.subtracting(visibleIDs).count
        let total = slideCountLabel(pages.count)
        let summary = L("\(total) · 已选择 \(selected.count) 页", "\(total) · \(selected.count) selected")
        return hidden == 0 ? summary : summary + L("（含隐藏的 \(hidden) 页）", " (\(hidden) hidden)")
    }
    private var transitionHint: String {
        let index = model.pageIndex + 1
        let name = model.page.name.isEmpty ? L("未命名页面", "Untitled Slide") : model.page.name
        let source = L("第 \(index) 页「\(name)」", "slide \(index) “\(name)”")
        return selected.count > 1
            ? L("将当前页（\(source)）的转场套用到所选页面…", "Apply the transition from \(source) to the selected slides…")
            : L("选择至少两页，套用当前页（\(source)）的转场", "Select two or more slides to apply the transition from \(source)")
    }
    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if !query.isEmpty && !pages.contains(where: matches) {
                        VStack(spacing: 10) {
                            Label(L("没有匹配的页面", "No matching slides"), systemImage: "magnifyingglass").font(.headline)
                            Button(L("清除搜索", "Clear Search")) { query = "" }
                        }.frame(maxWidth: .infinity).padding(.vertical, 24)
                    } else {
                        ForEach(model.project.acts) { act in
                            group(act.id, title: act.name, count: act.scenes.flatMap(\.pages).count, act: true)
                            if !collapsed.contains(act.id) {
                                ForEach(act.scenes) { scene in
                                    sceneSection(scene)
                                }
                            }
                        }
                    }
                }.padding(20)
            }.background(Color(nsColor: .controlBackgroundColor))
            Divider()
            HStack {
                Text(selectionSummary).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                Spacer()
                Text(model.canReorderPages ? L("⌘ 多选 · ⇧ 连选 · 拖动排序 · 双击编辑", "⌘-click to add · ⇧-click for a range · Drag to reorder · Double-click to edit") : L("双击编辑页面", "Double-click to edit")).lineLimit(1).foregroundStyle(.secondary)
                Image(systemName: "photo")
                Slider(value: $thumbnailWidth, in: 140...320).frame(width: 100).help(L("缩略图大小", "Thumbnail size"))
                    .accessibilityLabel(L("缩略图大小", "Thumbnail size"))
            }.font(.caption).padding(.horizontal, 16).frame(height: 34)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(.blue).accentColor(.blue)
        .onAppear {
            guard model.browserSelection == nil else { return }
            selected = [model.pageID]
            anchor = model.pageID
        }
        .onDisappear {
            // 命令搜索与批量操作面板仍需读取浏览器选区。
            if model.showPageBrowser && model.player == nil && model.activeSheet != nil { return }
            if model.browserSelection != nil { model.browserSelection = nil }
        }
        .onChange(of: pages.map(\.id)) { _, ids in
            if model.browserSelection != nil { selected.formIntersection(ids) }
        }
        .accessibilityIdentifier("pageBrowser")
    }
    private var toolbar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                closeButton
                Text(L("浏览全部", "All Slides")).font(.headline).fixedSize()
                TextField(L("搜索页面", "Search slides"), text: $query).textFieldStyle(.roundedBorder).frame(width: 160)
                Spacer(minLength: 4)
                actions
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack { closeButton; Text(L("浏览全部", "All Slides")).font(.headline).fixedSize(); Spacer(); TextField(L("搜索页面", "Search slides"), text: $query).textFieldStyle(.roundedBorder).frame(maxWidth: 180) }
                HStack { actions; Spacer() }
            }
        }.padding(12)
    }
    private var closeButton: some View {
        Button { model.showPageBrowser = false } label: { Label(L("返回编辑", "Back to Editor"), systemImage: "chevron.left") }
            .keyboardShortcut(.escape, modifiers: [])
    }
    private var actions: some View {
        HStack(spacing: 8) {
            Button(L("全选", "Select All")) { selected = Set(visibleIDs) }.help(L("选择当前显示的全部页面", "Select all visible slides"))
            Menu(L("移至场景", "Move to Scene")) { destinations(for: selected) }
                .fixedSize(horizontal: true, vertical: false)
                .disabled(selected.isEmpty || !model.canStructure)
            if model.canStructure {
                Button { model.requestTransitionBatch(targets: selected) } label: {
                    Image(systemName: "paintbrush")
                }
                .help(transitionHint)
                .accessibilityLabel(L("批量套用转场", "Apply Transition to Selected Slides"))
                .accessibilityHint(transitionHint)
                .accessibilityIdentifier("applyTransitionToSelection")
                .disabled(selected.count < 2)
            }
            Button { duplicate() } label: { Image(systemName: "plus.square.on.square") }.help(L("复制所选页面", "Duplicate selected slides"))
                .accessibilityLabel(L("复制所选页面", "Duplicate selected slides"))
                .disabled(selected.isEmpty || !model.canStructure)
            Button { delete() } label: { Image(systemName: "trash") }.help(L("删除所选页面", "Delete selected slides"))
                .accessibilityLabel(L("删除所选页面", "Delete selected slides"))
                .disabled(selected.isEmpty || selected.count >= pages.count || !model.canStructure)
            Button { preview() } label: { Label(L("预览", "Preview"), systemImage: "play") }.disabled(selected.count != 1)
        }.controlSize(.small)
    }
    private func group(_ id: UUID, title: String, count: Int, act: Bool) -> some View {
        HStack {
            Button { if !collapsed.insert(id).inserted { collapsed.remove(id) } } label: {
                HStack(spacing: 7) {
                    Image(systemName: collapsed.contains(id) ? "chevron.right" : "chevron.down").font(.caption)
                    Text(title).font(act ? .headline : .subheadline).lineLimit(1)
                    Text(slideCountLabel(count)).font(.caption).foregroundStyle(.secondary).fixedSize()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).studioPointer(.pointingHand).studioRowHover()
                .help((collapsed.contains(id) ? L("展开", "Expand ") : L("折叠", "Collapse ")) + title)
            Spacer()
        }.contextMenu {
            Button(L("重命名", "Rename")) { model.promptName(L("修改名称", "Rename"), current: title) { model.renameGroup(id, name: $0) } }
        }
    }
    private func sceneSection(_ scene: StageScene) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            group(scene.id, title: scene.name, count: scene.pages.count, act: false)
                .background(dropTarget == scene.id ? Color.blue.opacity(0.1) : Color.clear)
                .studioReorderTarget(Self.dragType, highlighted: targetBinding(scene.id), accepts: { canDrop(scene.id) }) { moveDragged(to: scene.id) }
            if !collapsed.contains(scene.id) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: thumbnailWidth), spacing: 18)], alignment: .leading, spacing: 16) {
                    ForEach(scene.pages.filter(matches)) { page in
                        card(page).studioReorderTarget(Self.dragType, highlighted: targetBinding(page.id),
                            accepts: { canDrop(scene.id, before: page.id) }) { moveDragged(to: scene.id, before: page.id) }
                    }
                }
                if query.isEmpty && model.canReorderPages {
                    Text(scene.pages.isEmpty ? L("拖入页面到此场景", "Drop slides into this scene") : L("拖到此处移至场景末尾", "Drop here to move to the end of this scene"))
                        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity).frame(height: 26)
                        .background(dropTarget == scene.id ? Color.blue.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                        .contentShape(Rectangle())
                        .studioReorderTarget(Self.dragType, highlighted: targetBinding(scene.id), accepts: { canDrop(scene.id) }) { moveDragged(to: scene.id) }
                }
            }
        }.padding(.leading, 12)
    }
    private func card(_ page: StagePage) -> some View {
        let active = selected.contains(page.id)
        let index = (pages.firstIndex(where: { $0.id == page.id }) ?? 0) + 1
        let name = page.name.isEmpty ? L("未命名页面", "Untitled Slide") : page.name
        let title = L("第 \(index) 页，\(name)", "Slide \(index), \(name)")
        let current = page.id == model.pageID
        let detail = current ? title + L("（当前页）", " (current slide)") : title
        let hint = model.canReorderPages
            ? L("单击选择，双击编辑，拖动调整页序", "Click to select, double-click to edit, or drag to reorder")
            : L("单击选择，双击编辑", "Click to select or double-click to edit")
        return VStack(alignment: .leading, spacing: 7) {
            Image(nsImage: model.assets.thumbnail(model.project.resolvedPage(page))).resizable().aspectRatio(3.2, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(active ? Color.blue : Color(nsColor: .separatorColor), lineWidth: active ? 2 : 1))
            HStack(spacing: 6) {
                Text(String(format: "%02d", index)).monospacedDigit().foregroundStyle(.secondary)
                Text(name).lineLimit(1)
                Spacer(minLength: 0)
                if current { Image(systemName: "pencil.circle.fill").foregroundStyle(StudioStyle.accent) }
                if page.game != nil { Image(systemName: "gamecontroller").foregroundStyle(.secondary) }
            }.font(.system(size: 12))
        }.padding(7)
            .background(active ? Color.blue.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .leading) { if dropTarget == page.id { Rectangle().fill(Color.blue).frame(width: 3) } }
            .contentShape(Rectangle())
            .studioRowHover()
            .studioPointer(model.canReorderPages ? .openHand : .pointingHand)
            .help(detail + "\n" + hint)
            .onTapGesture(count: 2) { model.selectPage(page.id); model.showPageBrowser = false }
            .onTapGesture { select(page.id) }
            .studioDragSource(model.canReorderPages) {
                if !selected.contains(page.id) { selected = [page.id] }
                dragging = selected
                return NSItemProvider(item: page.id.uuidString.data(using: .utf8)! as NSData, typeIdentifier: Self.dragType.identifier)
            }
            .contextMenu {
                Button(L("编辑页面", "Edit Slide")) { model.selectPage(page.id); model.showPageBrowser = false }
                Button(L("重命名", "Rename")) { model.selectPage(page.id); model.promptName(L("页面名称", "Slide Name"), current: page.name) { name in model.updatePage { $0.name = name } } }
                Button(L("从此页预览", "Preview from This Slide")) {
                    selected = [page.id]; anchor = page.id
                    preview()
                }
                Divider()
                Button(L("选择此页", "Select This Slide")) { selected = [page.id]; anchor = page.id }
                if model.canStructure {
                    Button(L("复制所选页面", "Duplicate selected slides")) { if !selected.contains(page.id) { selected = [page.id] }; duplicate() }
                    Menu(L("移至场景", "Move to Scene")) { destinations(for: selected.contains(page.id) ? selected : [page.id]) }
                    Button(L("删除所选页面", "Delete selected slides"), role: .destructive) { if !selected.contains(page.id) { selected = [page.id] }; delete() }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(detail)
            .accessibilityAction { select(page.id) }
            .accessibilityAction(named: Text(L("编辑页面", "Edit Slide"))) { model.selectPage(page.id); model.showPageBrowser = false }
            .accessibilityAddTraits(active ? .isSelected : [])
    }
    private func destinations(for ids: Set<UUID>) -> some View {
        ForEach(model.project.acts) { act in
            ForEach(act.scenes) { scene in
                Button(act.name + " / " + scene.name) { move(ids, to: scene.id) }
            }
        }
    }
    private func select(_ id: UUID) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift), let anchor, let start = visibleIDs.firstIndex(of: anchor), let end = visibleIDs.firstIndex(of: id) {
            let range = Set(visibleIDs[min(start, end)...max(start, end)])
            if flags.contains(.command) { selected.formUnion(range) } else { selected = range }
        } else if flags.contains(.command) {
            if !selected.insert(id).inserted { selected.remove(id) }; anchor = id
        } else { selected = [id]; anchor = id }
    }
    private func targetBinding(_ id: UUID) -> Binding<Bool> {
        Binding(get: { dropTarget == id }, set: { if $0 || dropTarget == id { dropTarget = $0 ? id : nil } })
    }
    private func canDrop(_ scene: UUID, before: UUID? = nil) -> Bool {
        model.canReorderPages && PageBrowserOperations.canMove(dragging, in: model.project, to: scene, before: before)
    }
    private func moveDragged(to scene: UUID, before: UUID? = nil) -> Bool {
        defer { dragging = []; dropTarget = nil }
        guard canDrop(scene, before: before) else { return false }
        let ids = dragging
        model.editDocument(L("批量移动页面", "Move Slides")) { PageBrowserOperations.move(ids, in: &$0, to: scene, before: before) }
        return true
    }
    private func move(_ ids: Set<UUID>, to scene: UUID) {
        guard model.canStructure else { return }
        model.editDocument(L("批量移动页面", "Move Slides")) { PageBrowserOperations.move(ids, in: &$0, to: scene) }
    }
    private func duplicate() {
        guard model.canStructure else { return }
        let ids = selected
        var copies = Set<UUID>()
        model.editDocument(L("批量复制页面", "Duplicate Slides")) { copies = PageBrowserOperations.duplicate(ids, in: &$0) }
        selected = copies
    }
    private func delete() {
        guard model.canStructure, !selected.isEmpty, selected.count < pages.count else { return }
        let ids = selected
        if ids.contains(model.pageID), let survivor = pages.first(where: { !ids.contains($0.id) }) { model.selectPage(survivor.id) }
        model.editDocument(L("批量删除页面", "Delete Slides")) { PageBrowserOperations.delete(ids, in: &$0) }
        selected = [model.pageID]; anchor = model.pageID
    }
    private func preview() {
        guard selected.count == 1, let id = selected.first else { return }
        model.selectPage(id); model.startPlayback(.page)
    }
}
