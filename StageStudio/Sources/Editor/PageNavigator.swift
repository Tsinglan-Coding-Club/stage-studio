import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum NavigatorFilter: String, CaseIterable, Identifiable {
    case all, games, autoAdvance, captions
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return L("全部", "All")
        case .games: return L("游戏页", "Games")
        case .autoAdvance: return L("自动翻页", "Auto")
        case .captions: return L("字幕/提示", "Cues")
        }
    }
}

struct PageNavigator: View {
    @ObservedObject var model: EditorStore
    @State private var collapsed = Set<UUID>()
    @State private var dropBefore: UUID?
    @State private var targetScene: UUID?
    @State private var dragging: UUID?
    @State private var showFilter = false
    @State private var query = ""
    @State private var filter: NavigatorFilter = .all
    @State private var renamingPageID: UUID?
    @State private var renameDraft = ""
    @FocusState private var renameFocused: Bool
    private static let dragType = UTType(exportedAs: "org.muxu.studio.navigator-page")

    private var filteredMode: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty || filter != .all }
    private func matchesFilter(_ page: StagePage, act: ShowAct, scene: StageScene) -> Bool {
        switch filter {
        case .all: break
        case .games: guard page.game != nil else { return false }
        case .autoAdvance: guard page.advance != .manual else { return false }
        case .captions: guard page.subtitleTrack?.items.isEmpty == false || page.stageCues?.isEmpty == false else { return false }
        }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return true }
        return page.name.lowercased().contains(q) || act.name.lowercased().contains(q) || scene.name.lowercased().contains(q)
    }

    private func continuationState(for page: StagePage) -> (active: Bool, valid: Bool)? {
        guard page.game == nil, let music = page.musicLayer, music.continueAcrossPages, let assetID = music.assetID else { return nil }
        let pages = model.project.pages
        guard let idx = pages.firstIndex(where: { $0.id == page.id }) else { return (true, false) }
        guard idx > 0 else { return (true, false) }
        let prev = pages[idx - 1]
        let valid = prev.game == nil && prev.musicLayer?.assetID == assetID
        return (true, valid)
    }

    private func preflightBadge(for pageID: UUID) -> (blocking: Bool, messages: [String])? {
        guard model.preflight.checked else { return nil }
        let matches = model.preflight.documentIssues.filter { $0.pageID == pageID }
        guard !matches.isEmpty else { return nil }
        return (matches.contains(where: \.blocking), matches.map(\.message))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Text(model.project.kind == .game ? L("独立游戏", "Standalone Game") : L("演出流程", "Show")).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Text(slideCountLabel(model.project.pages.count)).font(.caption.monospacedDigit()).foregroundStyle(StudioStyle.muted).fixedSize()
                if model.project.kind == .show {
                    GlyphButton(icon: "line.3.horizontal.decrease.circle", hint: L("筛选与搜索页面", "Filter and search slides"), active: showFilter || filteredMode, size: 22) {
                        showFilter.toggle()
                        if !showFilter { query = ""; filter = .all }
                    }
                }
                if model.canStructure {
                    Menu {
                        Button(L("新建普通页", "New Slide")) { model.appendPage(StagePage()) }
                        Button(L("从页面库插入…", "Insert from Slide Library…")) { model.finishDirectEditing(); model.libraryMode = false }
                        Button(L("新建游戏页…", "New Game Slide…")) { model.finishDirectEditing(); model.libraryMode = true }
                        Divider()
                        Button(L("新建场景", "New Scene")) { model.addScene(newAct: false) }
                        Button(L("新建幕", "New Act")) { model.addScene(newAct: true) }
                    } label: { Image(systemName: "plus").frame(width: 20, height: 24) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(L("新增页面、场景或幕", "Add a slide, scene, or act"))
                    .accessibilityLabel(L("新增页面、场景或幕", "Add a slide, scene, or act"))
                }
            }.padding(.horizontal, 12).frame(height: 43)
            if showFilter || filteredMode {
                VStack(spacing: 6) {
                    TextField(L("搜索页名、幕或场景…", "Search slides, acts, scenes…"), text: $query)
                        .textFieldStyle(FieldStyle()).font(.system(size: 11.5))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(NavigatorFilter.allCases) { item in
                                Button(item.title) { filter = item }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 10.5, weight: filter == item ? .semibold : .regular))
                                    .foregroundStyle(filter == item ? Color.white : StudioStyle.muted)
                                    .padding(.horizontal, 7).padding(.vertical, 3)
                                    .background(filter == item ? StudioStyle.accent : StudioStyle.field, in: Capsule())
                                    .studioPointer(.pointingHand)
                            }
                        }
                    }
                }
                .padding(.horizontal, 9).padding(.bottom, 7)
            }
            Line()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(model.project.acts) { act in
                            let actPages = act.scenes.flatMap { scene in scene.pages.filter { matchesFilter($0, act: act, scene: scene) } }
                            if !filteredMode || !actPages.isEmpty {
                                groupHeader(act.id, name: act.name, isAct: true).padding(.top, 7)
                                if !collapsed.contains(act.id) || filteredMode {
                                    ForEach(act.scenes) { scene in
                                        let visiblePages = scene.pages.filter { matchesFilter($0, act: act, scene: scene) }
                                        if !filteredMode || !visiblePages.isEmpty {
                                            groupHeader(scene.id, name: scene.name, isAct: false)
                                                .background(targetScene == scene.id ? StudioStyle.accent.opacity(0.12) : .clear)
                                                .studioReorderTarget(Self.dragType, highlighted: highlight(scene.id, section: true),
                                                    accepts: { canDrop(scene.id) }) { drop(scene: scene.id, before: nil) }
                                            if !collapsed.contains(scene.id) || filteredMode {
                                                ForEach(visiblePages) { page in
                                                    if let cont = continuationState(for: page) {
                                                        continuationBridge(valid: cont.valid)
                                                    }
                                                    pageRow(page)
                                                        .id(page.id)
                                                        .studioDragSource(model.canReorderPages && renamingPageID != page.id) {
                                                            dragging = page.id
                                                            return NSItemProvider(item: Data(page.id.uuidString.utf8) as NSData,
                                                                                  typeIdentifier: Self.dragType.identifier)
                                                        }
                                                        .studioReorderTarget(Self.dragType, highlighted: highlight(page.id, section: false),
                                                            accepts: { canDrop(scene.id, before: page.id) }) { drop(scene: scene.id, before: page.id) }
                                                        .overlay(alignment: .top) { if dropBefore == page.id { Capsule().fill(StudioStyle.accent).frame(height: 2) } }
                                                }
                                                if model.canReorderPages && !filteredMode { endDrop(scene) }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }.padding(.horizontal, 9).padding(.bottom, 15)
                }.onChange(of: model.pageID, initial: true) { _, id in
                    if let group = model.actScene { collapsed.remove(group.0.id); collapsed.remove(group.1.id) }
                    if model.navigatorSelection.isEmpty { model.navigatorSelection = [id] }
                    DispatchQueue.main.async {
                        guard model.pageID == id else { return }
                        proxy.scrollTo(id)
                    }
                }
            }
            if model.canStructure {
                Line()
                HStack(spacing: 3) {
                    if model.navigatorSelection.count > 1 {
                        Text(L("已选 \(model.navigatorSelection.count) 页", "\(model.navigatorSelection.count) selected"))
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(StudioStyle.accent).padding(.leading, 4)
                    } else {
                        Button { model.finishDirectEditing(); model.libraryMode = false } label: { Label(L("新建页面", "New Slide"), systemImage: "plus") }
                            .buttonStyle(StudioButtonStyle(compact: true)).help(L("从页面库插入…", "Insert from Slide Library…"))
                    }
                    Spacer(minLength: 0)
                    GlyphButton(icon: "plus.square.on.square", hint: L("复制所选页面", "Duplicate selected slides")) { model.duplicateSelectedNavigatorPages() }
                    GlyphButton(icon: "trash", hint: L("删除所选页面", "Delete selected slides")) { model.deleteSelectedNavigatorPages() }.disabled(!model.canDeletePage)
                }.padding(.horizontal, 9).frame(height: 45)
            }
        }.background(StudioStyle.panel)
    }

    private func continuationBridge(valid: Bool) -> some View {
        HStack(spacing: 4) {
            Rectangle().fill(valid ? StudioStyle.accent.opacity(0.6) : StudioStyle.amber.opacity(0.8))
                .frame(width: 2, height: 10)
            Image(systemName: valid ? "music.note" : "exclamationmark.triangle")
                .font(.system(size: 8.5, weight: .semibold))
            Text(valid ? L("续播", "Continue") : L("续播断链", "Broken link"))
                .font(.system(size: 9.5, weight: .medium))
            Spacer()
        }
        .foregroundStyle(valid ? StudioStyle.accent : StudioStyle.amber)
        .padding(.leading, 36)
        .frame(height: 12)
        .help(valid ? L("与上一页同源音乐无缝续播", "Continues the matching music track from the previous slide")
                    : L("已开启续播，但上一页没有同源音乐轨", "Continuation is on, but the previous slide has no matching track"))
    }

    private func groupHeader(_ id: UUID, name: String, isAct: Bool) -> some View {
        let action = (collapsed.contains(id) ? L("展开", "Expand ") : L("折叠", "Collapse ")) + name
        return Button { if !collapsed.insert(id).inserted { collapsed.remove(id) } } label: {
            HStack(spacing: 7) {
                Image(systemName: collapsed.contains(id) ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .bold)).frame(width: 11)
                Text(name).lineLimit(1).font(.system(size: isAct ? 13.5 : 12, weight: isAct ? .semibold : .medium))
                Spacer(minLength: 2)
            }.foregroundStyle(isAct ? StudioStyle.white : StudioStyle.muted)
                .padding(.leading, isAct ? 5 : 17).frame(height: isAct ? 27 : 24).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .studioRowHover().studioPointer(.pointingHand)
            .help(action).accessibilityLabel(action)
            .contextMenu {
                Button(L("重命名", "Rename")) { model.promptName(L("修改名称", "Rename"), current: name) { model.renameGroup(id, name: $0) } }
                if model.canStructure {
                    Button(L("上移", "Move Up")) { model.moveGroup(id, by: -1) }
                    Button(L("下移", "Move Down")) { model.moveGroup(id, by: 1) }
                    Divider()
                    Button(L("删除", "Delete"), role: .destructive) { model.requestRemoveGroup(id, name: name) }
                }
            }
    }

    private func commitPageRename(_ page: StagePage) {
        let next = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingPageID = nil
        guard !next.isEmpty, next != page.name else { return }
        model.selectPage(page.id)
        model.updatePage(L("重命名页面", "Rename Slide")) { $0.name = next }
    }

    private func pageRow(_ page: StagePage) -> some View {
        let active = page.id == model.pageID
        let multiSelected = model.navigatorSelection.count > 1 && model.navigatorSelection.contains(page.id)
        let selected = active || multiSelected
        let index = (model.project.pages.firstIndex(where: { $0.id == page.id }) ?? 0) + 1
        let title = page.name.isEmpty ? L("未命名页面", "Untitled Slide") : page.name
        let badge = preflightBadge(for: page.id)
        let hasSubs = page.subtitleTrack?.items.isEmpty == false
        let hasCues = page.stageCues?.isEmpty == false
        let hint = model.canReorderPages
            ? L("单击选择，⌘/⇧ 多选，双击页名重命名，拖动排序，右键查看更多操作", "Click to select, ⌘/⇧ multi-select, double-click name to rename, drag to reorder")
            : L("单击选择，右键查看更多操作", "Click to select or right-click for more options")
        return HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 4) {
                Text(String(format: "%02d", index)).font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(selected ? StudioStyle.accent : StudioStyle.faint)
                if let badge {
                    Circle().fill(badge.blocking ? StudioStyle.danger : StudioStyle.amber)
                        .frame(width: 6, height: 6)
                        .help(badge.messages.joined(separator: "\n"))
                }
            }
            .frame(minWidth: 23, alignment: .trailing).padding(.top, 2)
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottomTrailing) {
                    Image(nsImage: model.assets.thumbnail(model.project.resolvedPage(page))).resizable().aspectRatio(3.2, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(active ? StudioStyle.accent : multiSelected ? StudioStyle.accent.opacity(0.6) : StudioStyle.line, lineWidth: active ? 1.5 : 1))
                        .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
                    if page.transition != .cut {
                        Text(String(format: "%.1fs", page.transitionDuration))
                            .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(.black.opacity(0.62), in: Capsule())
                            .padding(3)
                    }
                }
                HStack(spacing: 5) {
                    if page.game != nil { Image(systemName: "gamecontroller").foregroundStyle(StudioStyle.muted).font(.caption) }
                    if renamingPageID == page.id {
                        TextField("", text: $renameDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(StudioStyle.field, in: RoundedRectangle(cornerRadius: 3))
                            .focused($renameFocused)
                            .onSubmit { commitPageRename(page) }
                            .onExitCommand { renamingPageID = nil }
                    } else {
                        Text(title).lineLimit(1)
                            .onTapGesture(count: 2) {
                                renameDraft = page.name
                                renamingPageID = page.id
                                renameFocused = true
                            }
                    }
                    Spacer(minLength: 0)
                    if hasSubs { Image(systemName: "captions.bubble").font(.system(size: 9.5)).foregroundStyle(StudioStyle.muted) }
                    if hasCues { Image(systemName: "flag.fill").font(.system(size: 9)).foregroundStyle(StudioStyle.amber.opacity(0.85)) }
                    if page.advance != .manual { Image(systemName: "arrow.right.circle").font(.caption).foregroundStyle(StudioStyle.muted) }
                }.font(.system(size: 12, weight: selected ? .medium : .regular))
                    .foregroundStyle(selected ? StudioStyle.accent : StudioStyle.muted)
            }
        }.padding(.leading, 0).padding(.trailing, 10).padding(.vertical, 8)
            .background(active ? StudioStyle.accent.opacity(0.115) : multiSelected ? StudioStyle.accent.opacity(0.065) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .studioRowHover(radius: 8)
            .studioPointer(model.canReorderPages ? .openHand : .pointingHand)
            .onTapGesture {
                let flags = NSApp.currentEvent?.modifierFlags ?? []
                model.selectNavigatorPage(page.id, modifiers: flags)
            }
            .accessibilityElement(children: .combine).accessibilityLabel(L("第 \(index) 页，\(title)", "Slide \(index), \(title)"))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { model.selectPage(page.id) }
            .help(title + "\n" + hint)
            .contextMenu {
                if model.navigatorSelection.count > 1 && model.navigatorSelection.contains(page.id) {
                    Text(L("已选 \(model.navigatorSelection.count) 页", "\(model.navigatorSelection.count) slides selected"))
                    Divider()
                    Button(L("批量应用转场…", "Apply Transition to Selected…")) {
                        model.showPageBrowser = true
                        model.browserSelection = model.navigatorSelection
                        model.activeSheet = .transitionBatch
                    }
                    Button(L("制作副本", "Duplicate Selected")) { model.duplicateSelectedNavigatorPages() }
                    Menu(L("移至场景", "Move to Scene")) {
                        ForEach(model.project.acts) { act in
                            ForEach(act.scenes) { scene in
                                Button(act.name + "  /  " + scene.name) { model.movePages(model.navigatorSelection, to: scene.id) }
                            }
                        }
                    }
                    Divider()
                    Button(L("删除所选页面", "Delete Selected Slides"), role: .destructive) { model.deleteSelectedNavigatorPages() }
                } else {
                    Button(L("重命名", "Rename")) {
                        renameDraft = page.name
                        renamingPageID = page.id
                        renameFocused = true
                    }
                    Button(L("从此页预览", "Preview from This Slide")) { model.selectPage(page.id); model.startPlayback(.page) }
                    Button(L("从此页排练", "Rehearse from This Slide")) { model.selectPage(page.id); model.startRehearsal() }
                    if page.game != nil {
                        Button(L("编辑游戏", "Edit Game")) { model.selectPage(page.id); model.enterGame() }
                        Button(L("存为我的模板…", "Save as My Template…")) { model.selectPage(page.id); model.saveAsTemplate() }
                        Button(L("导出独立游戏…", "Export Standalone Game…")) { model.selectPage(page.id); model.requestSave(gameOnly: true) }
                    }
                    if model.canStructure {
                        Divider()
                        Button(L("制作副本", "Duplicate")) { model.selectPage(page.id); model.duplicatePage() }
                        Button(L("上移", "Move Up")) { model.reorderPage(page.id, delta: -1) }.disabled(index == 1)
                        Button(L("下移", "Move Down")) { model.reorderPage(page.id, delta: 1) }.disabled(index == model.project.pages.count)
                        Menu(L("移至场景", "Move to Scene")) {
                            ForEach(model.project.acts) { act in
                                ForEach(act.scenes) { scene in
                                    Button(act.name + "  /  " + scene.name) { model.movePage(page.id, to: scene.id) }
                                }
                            }
                        }
                        Divider()
                        Button(L("删除页面", "Delete Slide"), role: .destructive) { model.selectPage(page.id); model.deletePage() }.disabled(!model.canDeletePage)
                    }
                }
            }
    }
    private func endDrop(_ scene: StageScene) -> some View {
        ZStack {
            if scene.pages.isEmpty { Text(L("拖入页面", "Drop slides here")).font(.caption).foregroundStyle(StudioStyle.faint) }
            if targetScene == scene.id { Capsule().fill(StudioStyle.accent).frame(height: 2) }
        }.frame(maxWidth: .infinity).frame(height: scene.pages.isEmpty ? 28 : 7)
            .contentShape(Rectangle())
            .studioReorderTarget(Self.dragType, highlighted: highlight(scene.id, section: true),
                accepts: { canDrop(scene.id) }) { drop(scene: scene.id, before: nil) }
    }
    private func highlight(_ id: UUID, section: Bool) -> Binding<Bool> {
        Binding(get: { (section ? targetScene : dropBefore) == id }, set: { active in
            guard active || (section ? targetScene : dropBefore) == id else { return }
            if section { targetScene = active ? id : nil } else { dropBefore = active ? id : nil }
        })
    }
    private func canDrop(_ scene: UUID, before: UUID? = nil) -> Bool {
        guard let dragging, model.canReorderPages else { return false }
        let moving: Set<UUID> = model.navigatorSelection.count > 1 && model.navigatorSelection.contains(dragging) ? model.navigatorSelection : [dragging]
        return PageBrowserOperations.canMove(moving, in: model.project, to: scene, before: before)
    }
    private func drop(scene: UUID, before: UUID?) -> Bool {
        defer { dragging = nil; targetScene = nil; dropBefore = nil }
        guard let dragging, canDrop(scene, before: before) else { return false }
        if model.navigatorSelection.count > 1 && model.navigatorSelection.contains(dragging) {
            model.movePages(model.navigatorSelection, to: scene, before: before)
        } else {
            model.movePage(dragging, to: scene, before: before)
        }
        collapsed.remove(scene)
        if let (act, _) = model.actScene { collapsed.remove(act.id) }
        return true
    }
}
