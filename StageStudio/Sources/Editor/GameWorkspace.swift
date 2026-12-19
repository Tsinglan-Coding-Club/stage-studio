import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension EditorStore {
    var design: GameVisuals {
        guard let g = page.game, let m = gameModule else { return GameVisuals() }
        return g.resolvedVisuals(m)
    }
    var gameSelection: GameObject? { gameObjectID.flatMap { design.object($0) } }
    var selectedAction: GameAction? {
        let list = design.actions.filter { $0.target == gameObjectID }
        if let selected = list.first(where: { $0.id == gameActionID }) { return selected }
        if let event = gameEventID { return list.first { $0.event == event } }
        return list.first
    }
    func selectGameObject(_ id: String?) {
        let next = id.flatMap { design.object($0) }
        if next?.id != gameObjectID || next == nil {
            stopSimulation()
            gameActionID = nil
            gameEventID = nil
        }
        gameObjectID = next?.id
        let action = selectedAction
        gameActionID = action?.id
        gameEventID = action?.event ?? gameEventID
        if let index = action?.player ?? next?.player { gamePlayer = index }
    }
    func editDesign(key: String? = nil, media: [StudioAsset] = [], _ update: (inout GameVisuals) -> Void) {
        guard var g = page.game else { return }
        var v = design; update(&v)
        guard v.valid else { issue = L("图层或动作参数超出可用范围。", "Layer or action settings are out of range."); return }
        g.visuals = v; updateGame(g, media:media, key:key)
    }
    func modifyObject(_ id: String, key: String? = nil, _ update: (inout GameObject) -> Void) {
        editDesign(key:key) { v in guard let i = v.objects.firstIndex(where: { $0.id == id }) else { return }; update(&v.objects[i]) }
    }
    func setVisibility(_ id: String) {
        guard var game = page.game else { return }
        if game.hiddenSlots.contains(id) { game.hiddenSlots.remove(id) } else { game.hiddenSlots.insert(id) }
        updateGame(game)
    }
    func gameObjectOrder(_ item: GameObject, delta: Int) {
        guard !item.locked else { return }
        editDesign { v in
            guard let index = v.objects.firstIndex(where: { $0.id == item.id }) else { return }
            let to = min(v.objects.count-1,max(0,index+delta))
            let moving = v.objects.remove(at:index)
            v.objects.insert(moving,at:to)
        }
    }
    func addGameImage(_ asset: StudioAsset, name: String, pose: StageTransform) throws {
        guard var game = page.game, player == nil else { return }
        let item = GameObject(id:"image."+UUID().uuidString,name:name,pose:pose,custom:true)
        var v = design; v.objects.append(item)
        guard v.valid else { throw StudioError.invalid(L("图层数量或尺寸超出可用范围。", "The layer count or size exceeds the limit.")) }
        game.visuals = v; game.images[item.id] = asset.id
        updateGame(game,media:[asset])
        selectGameObject(item.id); gameTab = 0
    }
    func addObject(from source: URL? = nil, center: CGPoint? = nil) {
        guard page.game != nil, player == nil else { return }
        let url: URL
        if let source { url = source }
        else {
            let panel = NSOpenPanel(); panel.allowedContentTypes = [.image,.svg]
            panel.title = L("添加游戏图层", "Add Game Layer"); panel.prompt = L("添加", "Add")
            guard panel.runModal() == .OK, let selected = panel.url else { return }
            url = selected
        }
        report {
            let asset = try assets.importFile(url,as:.image)
            guard let picture = assets.image(asset.id) else { throw StudioError.invalid(L("无法打开素材。", "Unable to open the asset.")) }
            let factor = min(1.0,450/max(1,picture.size.width),370/max(1,picture.size.height))
            let pose = StageTransform(x:Double(center?.x ?? 1280),y:Double(center?.y ?? 400),width:max(1,picture.size.width*factor),height:max(1,picture.size.height*factor))
            try addGameImage(asset, name:url.deletingPathExtension().lastPathComponent, pose:pose)
        }
    }
    func removeGameObject(_ item: GameObject) {
        guard !item.locked, var game = page.game else { return }
        var v = design
        let affected = v.actions.filter { $0.target == item.id }
        let links = v.bindings.filter { $0.target == item.id }
        if !affected.isEmpty || !links.isEmpty {
            let alert = NSAlert(); alert.messageText = L("删除“\(item.name)”及关联动作？", "Delete “\(item.name)” and its linked actions and bindings?")
            alert.informativeText = (affected.map { "• "+$0.motion.title } + links.map { "• "+$0.property.title }).joined(separator:"\n") + L("\n只更改当前页，可从“编辑”菜单撤销。", "\nOnly this slide will change. You can undo this from the Edit menu.")
            alert.addButton(withTitle:L("删除", "Delete")); alert.addButton(withTitle:L("取消", "Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        v.remove(item.id); game.visuals = v; game.images.removeValue(forKey:item.id); game.hiddenSlots.remove(item.id)
        updateGame(game); selectGameObject(nil)
    }
    func chooseFrames(_ item: GameObject) {
        let panel = NSOpenPanel(); panel.title = L("按文件名依次导入动画帧", "Import Frames in Filename Order"); panel.prompt = L("导入动画帧", "Import Frames")
        panel.allowedContentTypes = [.image,.svg]; panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        report {
            guard panel.urls.count <= 512 else { throw StudioError.invalid(L("一个序列最多 512 帧。", "A sequence can contain up to 512 frames.")) }
            let records = try panel.urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }.map { try assets.importFile($0,as:.image) }
            let trigger = selectedAction?.event ?? gameEventID ?? gameModule?.events.first?.id
            editDesign(media:records) { v in
                guard let i = v.objects.firstIndex(where: { $0.id == item.id }) else { return }
                v.objects[i].frames = records.map(\.id)
                if let trigger, !v.actions.contains(where: { $0.target == item.id && $0.motion == .frames }) {
                    let length = Double(records.count)/max(1,item.fps)
                    v.actions.append(GameAction(event:trigger,target:item.id,motion:.frames,player:item.player,duration:min(60,max(0.01,length))))
                }
            }
        }
    }
}

struct GameWorkspace: View {
    @ObservedObject var model: EditorStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var timelineHeight: CGFloat?
    @State private var resizing: CGFloat?
    @State private var overDivider = false
    @State private var showLayers = true
    @State private var showProperties = true
    @State private var showTimeline = true
    @State private var showAnchors = true
    private var module: GameModule? { model.gameModule }
    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 1270 || geo.size.height < 725
            let side = min(264,max(191,geo.size.width*0.17))
            let right = min(346,max(283,geo.size.width*0.226))
            VStack(spacing:0) {
                header(compact:compact)
                Line()
                tools(compact:compact,side:side,right:right)
                Line()
                HStack(spacing:0) {
                    if showLayers {
                        GameLayers(model:model).frame(width:side).transition(.move(edge:.leading).combined(with:.opacity))
                        Line(vertical:true)
                    }
                    VStack(spacing:0) {
                        GameArtboard(model:model,showAnchors:$showAnchors,showTimeline:$showTimeline)
                        if showTimeline {
                            let maxHeight = min(345,geo.size.height*0.40)
                            let height = min(maxHeight,timelineHeight ?? (compact ? 174 : 189))
                            let active = overDivider || resizing != nil
                            Rectangle().fill(active ? StudioStyle.accent : StudioStyle.line)
                                .frame(height:active ? 2 : 1).frame(height:7)
                                .contentShape(Rectangle()).studioPointer(.resizeVertical, dragging: resizing != nil)
                                .onHover { overDivider = $0 }
                                .onDisappear { overDivider = false; resizing = nil }
                                .focusable()
                                .onKeyPress(.upArrow) { timelineHeight = min(maxHeight,height+10); return .handled }
                                .onKeyPress(.downArrow) { timelineHeight = max(110,height-10); return .handled }
                                .accessibilityElement(children:.ignore)
                                .accessibilityLabel(L("时间轴高度", "Timeline Height"))
                                .accessibilityValue(L("\(Int(height)) 点", "\(Int(height)) points"))
                                .accessibilityAdjustableAction { direction in
                                    timelineHeight = min(maxHeight,max(110,height + (direction == .increment ? 10 : -10)))
                                }
                                .help(L("上下拖动或用上下方向键调整时间轴高度，双击恢复默认高度", "Drag or use the up and down arrows to resize the timeline. Double-click to reset."))
                                .onTapGesture(count:2) { timelineHeight = nil }
                                .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global).onChanged { event in
                                    if resizing == nil { resizing = height }
                                    timelineHeight = min(maxHeight,max(110,(resizing ?? height)-event.translation.height))
                                }.onEnded { _ in resizing = nil })
                            GameMotionTimeline(model:model).frame(height:height).transition(.move(edge:.bottom).combined(with:.opacity))
                        }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity).background(StudioStyle.base)
                    if showProperties {
                        Line(vertical:true)
                        ScrollView {
                            VStack(spacing:0) {
                                switch model.gameTab {
                                case 1: GameMotionPanel(model:model).id(model.gameObjectID)
                                case 2: GamePlayInspector(model:model)
                                default: ObjectInspector(model:model).id(model.gameObjectID)
                                }
                            }.frame(maxWidth:.infinity,alignment:.leading)
                                .animation(reduceMotion ? nil : .easeOut(duration:0.14),value:model.gameTab)
                        }.frame(width:right).background(StudioStyle.surface).transition(.move(edge:.trailing).combined(with:.opacity))
                    }
                }.clipped()
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.18),value:showLayers)
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.18),value:showProperties)
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.18),value:showTimeline)
                Line()
                HStack(spacing:12) {
                    Button { showLayers.toggle() } label: { Label(L("图层", "Layers"),systemImage:"sidebar.left") }
                        .help(showLayers ? L("隐藏图层列表", "Hide Layers") : L("显示图层列表", "Show Layers"))
                        .studioRowHover().studioPointer(.pointingHand)
                    Line(vertical:true).frame(height:13)
                    StudioStatusHint(hint: model.pointerHint, fallback: model.info).layoutPriority(-1)
                    Spacer()
                    Button { model.activeSheet = .settlement } label: { Label(L("结算流程", "Outcomes"), systemImage:"arrow.triangle.branch").contentShape(Rectangle()) }
                        .studioRowHover().studioPointer(.pointingHand)
                    Button { model.openGameTool() } label: { Label(module?.editorTitle ?? L("编辑玩法", "Edit Game"),systemImage:"slider.horizontal.3").contentShape(Rectangle()) }
                        .studioRowHover().studioPointer(.pointingHand)
                    Button { showProperties.toggle() } label: { Label(L("检查器", "Inspector"),systemImage:"sidebar.right").contentShape(Rectangle()) }
                        .help(showProperties ? L("隐藏检查器", "Hide Inspector") : L("显示检查器", "Show Inspector"))
                        .studioRowHover().studioPointer(.pointingHand)
                }.buttonStyle(.plain).font(.system(size:11.5)).foregroundStyle(StudioStyle.muted)
                    .padding(.horizontal,16).frame(height:29)
            }.background(StudioStyle.panel)
        }.onChange(of:model.design.objects.map(\.id)) { _, ids in
            if let selection = model.gameObjectID, !ids.contains(selection) { model.selectGameObject(nil) }
        }.onExitCommand { if model.simulatedEvent != nil { model.stopSimulation() } else { model.leaveGame() } }
    }
    private func header(compact: Bool) -> some View {
        HStack(spacing:compact ? 9 : 14) {
            HStack(spacing:7) {
                Button(model.project.title) { model.leaveGame() }.buttonStyle(.plain).studioRowHover().studioPointer(.pointingHand)
                    .help(model.project.title)
                if let pair = model.actScene, model.project.kind == .show {
                    crumb; Text(pair.0.name).help(pair.0.name)
                }
                crumb; Text(String(format:"%02d  ",model.pageIndex+1) + model.page.name).fontWeight(.semibold).foregroundStyle(.primary).help(model.page.name)
                if let item = model.gameSelection { crumb; Text(item.name).help(item.name) }
            }.foregroundStyle(StudioStyle.muted).lineLimit(1).font(.system(size:13))
            Spacer(minLength:8)
            Group {
                Button { model.leaveGame() } label: { Label(model.project.kind == .game ? L("返回页面", "Back to Slide") : L("返回全剧", "Back to Show"),systemImage:"chevron.left") }
                Button(L("另存为模板…", "Save as Template…")) { model.saveAsTemplate() }
                if module?.requiresMusic == true { Button(L("局部试玩", "Playtest Excerpt")) { model.startPlayback(.local) } }
            }.buttonStyle(StudioButtonStyle(compact:compact)).fixedSize()
            Button { model.startPlayback(.page) } label: { Label(L("整页试玩", "Playtest Slide"),systemImage:"play.fill") }
                .buttonStyle(StudioButtonStyle(primary:true,compact:compact)).fixedSize()
        }.padding(.horizontal,16).frame(height:compact ? 45 : 54)
    }
    private var crumb: some View { Image(systemName:"chevron.right").font(.system(size:10,weight:.medium)).foregroundStyle(StudioStyle.faint) }
    private func tools(compact: Bool, side: CGFloat, right: CGFloat) -> some View {
        HStack(spacing:0) {
            HStack(spacing:compact ? 8 : 13) {
                Menu {
                    Button(L("从文件添加图片…", "Add Image from File…")) { model.addObject() }
                    Button(L("形状…", "Shape…")) { model.insertShape() }
                    Button(L("打开素材库…", "Open Asset Library…")) { model.openResources() }
                } label: {
                    Label(L("素材", "Assets"),systemImage:"plus").fontWeight(.medium)
                        .padding(.horizontal,12).frame(height:27)
                        .foregroundStyle(StudioStyle.accent)
                        .background(StudioStyle.accent.opacity(0.10),in:RoundedRectangle(cornerRadius:5))
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                Button { if let id = model.gameObjectID { model.assignGameAsset(slot:id,kind:.image) } } label: {
                    Text(L("替换所选", "Replace")).padding(3).contentShape(Rectangle())
                }.buttonStyle(.plain).studioRowHover().studioPointer(.pointingHand)
                    .disabled(model.gameSelection == nil || model.gameSelection?.locked == true)
            }.frame(width:side)
            Line(vertical:true).frame(height:23)
            if let module, !module.states.isEmpty {
                let picker = Picker(L("预览状态", "Preview State"),selection:Binding(get:{model.gameState},set:{ model.stopSimulation(); model.gameState = $0 })) {
                    ForEach(module.states) { item in Text(item.name).tag(item.id) }
                }
                ViewThatFits(in:.horizontal) {
                    picker.pickerStyle(.segmented).labelsHidden().fixedSize(horizontal:true,vertical:false)
                    picker.pickerStyle(.menu).frame(maxWidth:320)
                }.padding(.horizontal,compact ? 11:20)
            }
            Spacer(minLength:0)
            GlyphButton(icon:"arrow.uturn.backward",hint:L("撤销  ⌘Z", "Undo  ⌘Z")) { model.undo() }.disabled(model.undoTitle == nil)
            GlyphButton(icon:"arrow.uturn.forward",hint:L("重做  ⇧⌘Z", "Redo  ⇧⌘Z")) { model.redo() }.disabled(model.redoTitle == nil)
            Line(vertical:true).frame(height:23).padding(.leading,7)
            Picker(L("检查器", "Inspector"),selection:Binding(get:{ model.gameTab },set:{ model.gameTab = $0; showProperties = true })) {
                Text(L("外观", "Appearance")).tag(0); Text(L("事件", "Events")).tag(1); Text(L("玩法", "Game")).tag(2)
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal,15).frame(width:right)
                .onChange(of:model.gameTab) { _,_ in showProperties = true }
        }.font(.system(size:12.5)).frame(height:compact ? 42 : 48).background(StudioStyle.surface)
    }
}

private struct GameLayers: View {
    @ObservedObject var model: EditorStore
    var body: some View {
        VStack(spacing:0) {
            HStack {
                Text(model.gameModule?.states.first { $0.id == model.gameState }?.name ?? L("状态", "State")).fontWeight(.semibold)
                Spacer()
                Text(L("图层", "Layers")).foregroundStyle(.secondary)
            }.padding(.horizontal,16).frame(height:44).font(.system(size:13))
            let layout = model.gameLayout
            let targets = Set(model.design.actions.map(\.target))
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing:1) {
                        ForEach(Array(model.design.objects.reversed())) { item in
                            row(item,inactive:layout.inactive.contains(item.id),bound:targets.contains(item.id)).id(item.id)
                        }
                    }.padding(.horizontal,7).padding(.bottom,7)
                }.onAppear { if let id = model.gameObjectID { reader.scrollTo(id) } }
                    .onChange(of:model.gameObjectID) { _,id in if let id { reader.scrollTo(id) } }
            }
            Line()
            HStack(spacing:3) {
                Button { model.openResources() } label: { Text(L("打开素材库", "Asset Library")).frame(maxWidth:.infinity) }.buttonStyle(StudioButtonStyle(compact:true))
                Spacer(minLength:2)
                GlyphButton(icon:"chevron.up",hint:L("上移图层", "Move Layer Up")) { if let item = model.gameSelection { model.gameObjectOrder(item,delta:1) } }
                    .disabled(model.gameSelection?.locked != false || model.gameObjectID == model.design.objects.last?.id)
                GlyphButton(icon:"chevron.down",hint:L("下移图层", "Move Layer Down")) { if let item = model.gameSelection { model.gameObjectOrder(item,delta:-1) } }
                    .disabled(model.gameSelection?.locked != false || model.gameObjectID == model.design.objects.first?.id)
            }.padding(10)
        }.background(StudioStyle.panel)
    }
    private func row(_ item: GameObject, inactive: Bool, bound: Bool) -> some View {
        let chosen = item.id == model.gameObjectID
        let hidden = model.page.game?.hiddenSlots.contains(item.id) == true
        let state = [hidden ? L("已隐藏", "Hidden") : (inactive ? L("当前状态不可见", "Hidden in this state") : nil), item.locked ? L("已锁定", "Locked") : nil]
            .compactMap { $0 }.joined(separator:" · ")
        let color = [Color(hex:"#CB4F3B"),Color(hex:"#187871"),Color(hex:"#AE7414")]
        return HStack(spacing:5) {
            GlyphButton(icon:hidden ? "eye.slash" : "eye",hint:hidden ? L("显示", "Show") : L("隐藏", "Hide"),size:19) { model.setVisibility(item.id) }
            Button {
                model.selectGameObject(item.id)
                if model.gameTab == 2 || model.selectedAction == nil { model.gameTab = 0 }
                else if model.selectedAction?.motion == .flight { model.gameTab = 1 }
            } label: {
                HStack(spacing:5) {
                    let index = item.player ?? -1
                    Circle().fill(color.indices.contains(index) ? color[index] : StudioStyle.faint.opacity(0.65)).frame(width:7,height:7)
                        .padding(.horizontal,3)
                    Text(item.name).lineLimit(1).truncationMode(.middle).font(.system(size:12.5,weight:chosen ? .semibold:.regular))
                    Spacer(minLength:1)
                    if bound {
                        Image(systemName:"diamond.fill").font(.system(size:7)).foregroundStyle(StudioStyle.accent)
                            .accessibilityLabel(L("已绑定动作", "Has linked actions"))
                    }
                }.frame(maxHeight:.infinity).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
                .accessibilityValue(state)
                .help([item.name, state, bound ? L("已绑定动作", "Has linked actions") : ""].filter { !$0.isEmpty }.joined(separator:" · "))
            GlyphButton(icon:item.locked ? "lock.fill":"lock.open",hint:item.locked ? L("解锁", "Unlock"):L("锁定", "Lock"),size:19) {
                model.modifyObject(item.id) { $0.locked.toggle() }
            }
        }.padding(.horizontal,5).frame(height:31).contentShape(Rectangle())
            .foregroundStyle(chosen ? StudioStyle.accent : StudioStyle.white)
            .opacity(hidden || inactive ? 0.49 : 1)
            .modifier(GameLayerHighlight(chosen:chosen))
            .studioPointer(.pointingHand)
            .contextMenu {
                Button(L("编辑外观", "Edit Appearance")) { model.selectGameObject(item.id); model.gameTab = 0 }
                Button(L("替换图片…", "Replace Image…")) { model.assignGameAsset(slot:item.id,kind:.image) }.disabled(item.locked)
                Button(L("编辑事件", "Edit Events")) { model.selectGameObject(item.id); model.gameTab = 1 }
                Button(L("重命名…", "Rename…")) { model.promptName(L("图层名称", "Layer Name"),current:item.name) { name in model.modifyObject(item.id) { $0.name = name } } }.disabled(item.locked)
                Button(L("移到最上层", "Bring to Front")) { model.gameObjectOrder(item,delta:512) }.disabled(item.locked)
                Button(L("移到最下层", "Send to Back")) { model.gameObjectOrder(item,delta:-512) }.disabled(item.locked)
                Divider()
                Button(L("删除图层", "Delete Layer"),role:.destructive) { model.removeGameObject(item) }.disabled(item.locked)
            }
    }
}

private struct GameLayerHighlight: ViewModifier {
    let chosen: Bool
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.background(StudioStyle.accent.opacity(chosen ? 0.14 : (hovered ? 0.07 : 0)),
                           in:RoundedRectangle(cornerRadius:5))
            .animation(reduceMotion ? nil : .easeOut(duration:0.10),value:hovered)
            .onHover { hovered = $0 }
    }
}
