import SwiftUI
import UniformTypeIdentifiers

struct PageNavigator: View {
    @ObservedObject var model: EditorStore
    @State private var collapsed = Set<UUID>()
    @State private var dropBefore: UUID?
    @State private var targetScene: UUID?
    @State private var dragging: UUID?
    private static let dragType = UTType(exportedAs: "org.muxu.studio.navigator-page")
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Text(model.project.kind == .game ? L("独立游戏", "Standalone Game") : L("演出流程", "Show")).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Text(slideCountLabel(model.project.pages.count)).font(.caption.monospacedDigit()).foregroundStyle(StudioStyle.muted).fixedSize()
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
            Line()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(model.project.acts) { act in
                            groupHeader(act.id, name: act.name, isAct: true).padding(.top, 7)
                            if !collapsed.contains(act.id) {
                                ForEach(act.scenes) { scene in
                                    groupHeader(scene.id, name: scene.name, isAct: false)
                                        .background(targetScene == scene.id ? StudioStyle.accent.opacity(0.12) : .clear)
                                        .studioReorderTarget(Self.dragType, highlighted: highlight(scene.id, section: true),
                                            accepts: { canDrop(scene.id) }) { drop(scene: scene.id, before: nil) }
                                    if !collapsed.contains(scene.id) {
                                        ForEach(scene.pages) { page in
                                            pageRow(page)
                                                .id(page.id)
                                                .studioDragSource(model.canReorderPages) {
                                                    dragging = page.id
                                                    return NSItemProvider(item: Data(page.id.uuidString.utf8) as NSData,
                                                                          typeIdentifier: Self.dragType.identifier)
                                                }
                                                .studioReorderTarget(Self.dragType, highlighted: highlight(page.id, section: false),
                                                    accepts: { canDrop(scene.id, before: page.id) }) { drop(scene: scene.id, before: page.id) }
                                                .overlay(alignment: .top) { if dropBefore == page.id { Capsule().fill(StudioStyle.accent).frame(height: 2) } }
                                        }
                                        if model.canReorderPages { endDrop(scene) }
                                    }
                                }
                            }
                        }
                    }.padding(.horizontal, 9).padding(.bottom, 15)
                }.onChange(of: model.pageID, initial: true) { _, id in
                    if let group = model.actScene { collapsed.remove(group.0.id); collapsed.remove(group.1.id) }
                    DispatchQueue.main.async {
                        guard model.pageID == id else { return }
                        proxy.scrollTo(id)
                    }
                }
            }
            if model.canStructure {
                Line()
                HStack(spacing: 3) {
                    Button { model.finishDirectEditing(); model.libraryMode = false } label: { Label(L("新建页面", "New Slide"), systemImage: "plus") }
                        .buttonStyle(StudioButtonStyle(compact: true)).help(L("从页面库插入…", "Insert from Slide Library…"))
                    Spacer(minLength: 0)
                    GlyphButton(icon: "plus.square.on.square", hint: L("复制当前页", "Duplicate current slide")) { model.duplicatePage() }
                    GlyphButton(icon: "trash", hint: L("删除当前页", "Delete current slide")) { model.deletePage() }.disabled(!model.canDeletePage)
                }.padding(.horizontal, 9).frame(height: 45)
            }
        }.background(StudioStyle.panel)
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
    private func pageRow(_ page: StagePage) -> some View {
        let active = page.id == model.pageID
        let index = (model.project.pages.firstIndex(where: { $0.id == page.id }) ?? 0) + 1
        let title = page.name.isEmpty ? L("未命名页面", "Untitled Slide") : page.name
        let hint = model.canReorderPages
            ? L("单击选择，拖动排序，右键查看更多操作", "Click to select, drag to reorder, or right-click for more options")
            : L("单击选择，右键查看更多操作", "Click to select or right-click for more options")
        return HStack(alignment: .top, spacing: 8) {
            Text(String(format: "%02d", index)).font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(active ? StudioStyle.accent : StudioStyle.faint)
                .frame(minWidth: 23, alignment: .trailing).padding(.top, 2)
            VStack(alignment: .leading, spacing: 6) {
                Image(nsImage: model.assets.thumbnail(model.project.resolvedPage(page))).resizable().aspectRatio(3.2, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(active ? StudioStyle.accent : StudioStyle.line, lineWidth: active ? 1.5 : 1))
                    .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
                HStack(spacing: 5) {
                    if page.game != nil { Image(systemName: "gamecontroller").foregroundStyle(StudioStyle.muted).font(.caption) }
                    Text(title).lineLimit(1)
                    Spacer(minLength: 0)
                    if page.advance != .manual { Image(systemName: "arrow.right.circle").font(.caption).foregroundStyle(StudioStyle.muted) }
                }.font(.system(size: 12, weight: active ? .medium : .regular))
                    .foregroundStyle(active ? StudioStyle.accent : StudioStyle.muted)
            }
        }.padding(.leading, 0).padding(.trailing, 10).padding(.vertical, 8)
            .background(active ? StudioStyle.accent.opacity(0.115) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .studioRowHover(radius: 8)
            .studioPointer(model.canReorderPages ? .openHand : .pointingHand)
            .onTapGesture { model.selectPage(page.id) }
            .accessibilityElement(children: .combine).accessibilityLabel(L("第 \(index) 页，\(title)", "Slide \(index), \(title)"))
            .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { model.selectPage(page.id) }
            .help(title + "\n" + hint)
            .contextMenu {
                Button(L("重命名", "Rename")) {
                    model.selectPage(page.id); model.promptName(L("页面名称", "Slide Name"), current: page.name) { name in model.updatePage { $0.name = name } }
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
        return PageBrowserOperations.canMove([dragging], in: model.project, to: scene, before: before)
    }
    private func drop(scene: UUID, before: UUID?) -> Bool {
        defer { dragging = nil; targetScene = nil; dropBefore = nil }
        guard let dragging, canDrop(scene, before: before) else { return false }
        model.movePage(dragging, to: scene, before: before)
        collapsed.remove(scene)
        if let (act, _) = model.actScene { collapsed.remove(act.id) }
        return true
    }
}
