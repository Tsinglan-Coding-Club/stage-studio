import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct GameArtboard: View {
    @ObservedObject var model: EditorStore
    @Binding var showAnchors: Bool
    @Binding var showTimeline: Bool
    @State private var drop = false
    private var eventID: String? {
        guard model.gameSelection != nil else { return nil }
        return model.selectedAction?.event ?? model.gameEventID ?? (model.gameTab == 1 ? model.gameModule?.events.first?.id : nil)
    }
    private var dropHint: String {
        let image = L("拖入图片会新增游戏图层", "Drop images to add layers")
        guard let eventID else { return image + L(" · 绑定音效请先选择事件", " · Choose an event to add a sound") }
        guard model.gameSelection?.locked == false else { return image + L(" · 请先解锁图层再绑定音效", " · Unlock the layer to add a sound") }
        let name = model.gameModule?.events.first { $0.id == eventID }?.name ?? eventID
        return image + L(" · 音频将绑定到“\(name)”事件", " · Audio will play on “\(name)”")
    }
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:9) {
                Text(L("画布", "Canvas")).fontWeight(.medium)
                Text("32∶10").font(.system(size:11,design:.monospaced)).foregroundStyle(.secondary)
                Spacer(minLength:0)
                if let event = model.simulatedEvent ?? (model.gameTab == 1 ? eventID : nil) {
                    Text((model.gameModule?.events.first { $0.id == event }?.name ?? event) + (model.simulatedEvent == nil ? L("  /  动作", "  /  Actions") : L("  /  动作预览", "  /  Action Preview")))
                        .foregroundStyle(StudioStyle.accent).lineLimit(1)
                }
                Menu {
                    ForEach(StageSignalSimulation.allCases) { mode in
                        Button {
                            model.signalSimulation = mode
                        } label: {
                            if model.signalSimulation == mode {
                                Label(mode.title, systemImage: "checkmark")
                            } else {
                                Text(mode.title)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "view.3d")
                        Text(model.signalSimulation.shortTitle).lineLimit(1)
                    }
                    .font(.system(size: 11, weight: model.signalSimulation == .standard ? .medium : .semibold))
                    .foregroundStyle(model.signalSimulation == .standard ? StudioStyle.muted : StudioStyle.amber)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(L("预览信号模拟（不影响实际舞台输出）", "Preview signal simulation (does not affect stage output)"))
                GlyphButton(icon:"minus",hint:L("缩小", "Zoom Out"),size:22) { model.gameZoom = max(0.5,model.gameZoom-0.25) }.disabled(model.gameZoom <= 0.5)
                Button { model.gameZoom = 1 } label: {
                    Text("\(Int(model.gameZoom*100))%").monospacedDigit().fixedSize().padding(3).contentShape(Rectangle())
                }.buttonStyle(.plain).studioRowHover().help(L("点按恢复到适合窗口的大小", "Click to fit the canvas to the window")).studioPointer(.pointingHand)
                GlyphButton(icon:"plus",hint:L("放大", "Zoom In"),size:22) { model.gameZoom = min(5,model.gameZoom+0.25) }.disabled(model.gameZoom >= 5)
                GlyphButton(icon:"arrow.up.left.and.arrow.down.right",hint:L("适合窗口", "Fit to Window"),size:22) { model.gameZoom = 1 }
                GlyphButton(icon:"point.topleft.down.to.point.bottomright.curvepath",hint:showAnchors ? L("隐藏运动路径", "Hide Motion Paths") : L("显示运动路径", "Show Motion Paths"),active:showAnchors,size:23) { showAnchors.toggle() }
            }.font(.system(size:12)).padding(.horizontal,15).frame(height:40)
            GeometryReader { geo in
                let width = max(60,min(geo.size.width-42,(geo.size.height-18)*3.2))*model.gameZoom
                ScrollView([.horizontal,.vertical],showsIndicators:model.gameZoom>1) {
                    GameObjectCanvas(model:model,paths:showAnchors)
                        .frame(width:width,height:width/3.2)
                        .shadow(color:.black.opacity(0.14),radius:3,y:1)
                        .overlay(Rectangle().strokeBorder(drop ? StudioStyle.accent : .clear,lineWidth:3).allowsHitTesting(false))
                        .onDrop(of:[.fileURL],isTargeted:$drop) { providers,point in
                            let document = model.documentID, page = model.pageID, event = eventID
                            let target = model.gameObjectID
                            let local = GameViewMap(model.page, at:model.playhead, width:width).local(point)
                            for provider in providers {
                                provider.loadItem(forTypeIdentifier:UTType.fileURL.identifier,options:nil) { value,_ in
                                    let file = (value as? URL) ?? (value as? Data).flatMap { URL(dataRepresentation:$0,relativeTo:nil) }
                                    DispatchQueue.main.async {
                                        guard let file, model.pageID==page, model.documentID==document, model.editingGame, model.player==nil else { return }
                                        if ResourceKind(filename:file.lastPathComponent) == .audio {
                                            guard let event else { model.issue = L("请先选择要绑定声音的事件。", "Choose an event before adding a sound."); return }
                                            guard model.gameObjectID == target, model.gameSelection?.locked == false else {
                                                model.issue = L("请先选中并解锁要绑定声音的图层。", "Select and unlock the layer before adding a sound."); return
                                            }
                                            model.assignGameAsset(slot:event,kind:.sound,source:file)
                                        } else { model.addObject(from:file,center:local) }
                                    }
                                }
                            }
                            return !providers.isEmpty
                        }
                        .frame(width:max(geo.size.width,width+38),height:max(geo.size.height,width/3.2+18))
                }
            }
            HStack(spacing:9) {
                Button { showTimeline.toggle() } label: {
                    Label(showTimeline ? L("收起动作", "Hide Timeline") : L("展开动作", "Show Timeline"),systemImage:showTimeline ? "chevron.down":"chevron.up").padding(3).contentShape(Rectangle())
                }.buttonStyle(.plain).fixedSize().studioRowHover().studioPointer(.pointingHand)
                Line(vertical:true).frame(height:13)
                let layout = model.gameLayout
                if drop {
                    Text(dropHint).foregroundStyle(StudioStyle.accent).lineLimit(2).help(dropHint)
                    Spacer(minLength:0)
                } else if let item = model.gameSelection {
                    Text(item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(item.name)
                    if let id = layout.related[item.id], let other = model.design.object(id) {
                        Button {
                            model.selectGameObject(id)
                            model.gameTab = model.selectedAction == nil ? 0 : 1
                            if model.selectedAction?.motion == .flight { showAnchors = true }
                        } label: { Label(other.name,systemImage:"arrow.left.arrow.right") }
                            .buttonStyle(.link).lineLimit(1).help(L("切换到“\(other.name)”", "Switch to “\(other.name)”"))
                    }
                    Spacer(minLength:3)
                    if model.simulatedEvent != nil {
                        Button(L("停止预览", "Stop Preview")) { model.stopSimulation() }.buttonStyle(.link)
                    } else if layout.inactive.contains(item.id) {
                        Text(L("当前画面不可见", "Hidden in this view")).foregroundStyle(StudioStyle.muted)
                    } else if item.locked {
                        Text(L("已锁定", "Locked")).foregroundStyle(StudioStyle.muted)
                    } else if model.selectedAction?.motion == .flight && showAnchors {
                        Text(L("拖动蓝色控制点调整轨迹", "Drag the blue handle to edit the path")).foregroundStyle(StudioStyle.muted).lineLimit(1)
                    } else if let action = model.selectedAction {
                        Button(L("模拟", "Preview ") + (model.gameModule?.events.first { $0.id == action.event }?.name ?? L("事件", "Event"))) { model.simulate(action.event) }.buttonStyle(.link)
                    }
                } else {
                    Text(L("按住 Option 点按可选择下层对象", "Option-click to select the layer underneath")).foregroundStyle(StudioStyle.muted)
                    Spacer()
                }
            }.font(.system(size:11.5)).padding(.horizontal,16).frame(height:37)
        }
    }
}

/// 画板、幻灯片图层、局部对象三者的坐标转换，与演出合成共用裁切几何。
struct GameViewMap {
    var transform: CGAffineTransform
    var visible: CGRect
    init(_ page: StagePage, at time: Double, width: Double) {
        let layer = page.layers.first { $0.kind == .game }
        let pose = layer?.pose(at:time,includeMotion:false) ?? .full
        let area = StageRenderer.gameArea(size:pose.rect.size,crop:layer?.crop ?? StageCrop())
        let crop = layer?.crop ?? StageCrop()
        visible = layer?.hidden == false && pose.opacity > 0
            ? CGRect(x:2560*crop.left,y:800*crop.top,width:2560*(1-crop.left-crop.right),height:800*(1-crop.top-crop.bottom))
            : .null
        let scale = max(0.00001,width/2560)
        transform = CGAffineTransform(scaleX:scale,y:scale).translatedBy(x:pose.x,y:pose.y)
            .rotated(by:pose.rotation * .pi/180)
            .translatedBy(x:area.minX-pose.width/2,y:area.minY-pose.height/2)
            .scaledBy(x:area.width/2560,y:area.height/800)
    }
    func local(_ point: CGPoint) -> CGPoint { point.applying(transform.inverted()) }
    func screen(_ point: CGPoint) -> CGPoint { point.applying(transform) }
    func corners(_ item:GameObject) -> [CGPoint] {
        let t = item.displayPose, r = t.rect
        return [CGPoint(x:r.minX,y:r.minY),CGPoint(x:r.maxX,y:r.minY),CGPoint(x:r.maxX,y:r.maxY),CGPoint(x:r.minX,y:r.maxY)].map {
            screen(CanvasGeometry.world(.init(x:$0.x-t.x,y:$0.y-t.y),in:t))
        }
    }
}

struct GameObjectCanvas: NSViewRepresentable {
    @ObservedObject var model: EditorStore
    var paths: Bool
    func makeNSView(context: Context) -> GameObjectView { GameObjectView(model:model) }
    func updateNSView(_ view: GameObjectView, context: Context) {
        view.setAccessibilityLabel(L("游戏图层画布", "Game Layer Canvas"))
        view.paths = paths; view.needsDisplay = true; view.refreshPointer()
    }
}

final class GameObjectView: PointerTrackingView {
    let model: EditorStore
    var paths = true
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    private var map: GameViewMap { GameViewMap(model.page,at:model.playhead,width:bounds.width) }
    private let blue = NSColor(srgbRed:0.09,green:0.43,blue:0.99,alpha:1)
    private enum Target: Equatable {
        case body(String), anchor(String), locked(String), resize(CGPoint), rotate, control, lockedControl, preview
    }
    private struct Hit {
        let target: Target
        let pointer: StudioPointer
        let hint: String
        init(_ target: Target, _ pointer: StudioPointer, _ hint: String) {
            self.target = target; self.pointer = pointer; self.hint = hint
        }
    }
    private var hover: Target?
    private enum Gesture { case move, resize(CGPoint,GameObject), rotate(CGPoint, CanvasGeometry.Rotation), path(UUID,CGPoint,CGPoint,CGPoint) }
    private var drag: (kind:Gesture, initial:GameDocument, id:String, start:CGPoint, current:GameDocument, documentID:UUID, pageID:UUID)?
    init(model:EditorStore) { self.model = model; super.init(frame:.zero); setAccessibilityLabel(L("游戏图层画布", "Game Layer Canvas")) }
    required init?(coder:NSCoder) { nil }
    private func geometry(_ id: String) -> (GameAction,CGPoint,CGPoint,CGPoint)? {
        guard paths, let module = model.gameModule, let g = model.page.game,
              let object = model.design.object(id), let action = model.selectedAction,
              let line = module.trajectory(game:g,object:object,action:action) else { return nil }
        return (action,line.0,line.1,line.2)
    }
    func rotateHandle(_ corners:[CGPoint]) -> CGPoint {
        let top = CGPoint(x:(corners[0].x+corners[1].x)/2,y:(corners[0].y+corners[1].y)/2)
        let v = CGPoint(x:corners[0].x-corners[3].x,y:corners[0].y-corners[3].y), len = max(0.001,hypot(v.x,v.y))
        return .init(x:top.x+v.x*19/len,y:top.y+v.y*19/len)
    }
    /// 边中点只在相邻角点间有足够空间时显示，绘制和命中共用同一组把手。
    private func handles(_ points: [CGPoint]) -> [(direction:CGPoint, point:CGPoint)] {
        let corners = [CGPoint(x:-1,y:-1),CGPoint(x:1,y:-1),CGPoint(x:1,y:1),CGPoint(x:-1,y:1)]
        var result: [(CGPoint,CGPoint)] = []
        for i in corners.indices {
            let j = (i+1)%4, a = points[i], b = points[j]
            result.append((corners[i],a))
            if hypot(b.x-a.x,b.y-a.y) >= 30 {
                result.append((CGPoint(x:(corners[i].x+corners[j].x)/2,y:(corners[i].y+corners[j].y)/2),
                               CGPoint(x:(a.x+b.x)/2,y:(a.y+b.y)/2)))
            }
        }
        return result
    }
    private var canEdit: Bool {
        model.editingGame && model.player == nil && !model.page.layers.contains { $0.kind == .game && $0.locked }
    }
    private func hit(at p: CGPoint, modifiers: NSEvent.ModifierFlags) -> Hit? {
        guard canEdit, bounds.contains(p), let game = model.page.game else { return nil }
        let m = map, q = m.local(p)
        guard !m.visible.isNull else { return nil }
        if model.simulatedEvent != nil { return Hit(.preview,.pointingHand,L("点按停止动作预览", "Click to stop the action preview")) }
        let layout = model.gameLayout
        func distance(_ point: CGPoint) -> CGFloat { hypot(p.x-point.x,p.y-point.y) }
        if let selected = model.gameSelection, !layout.inactive.contains(selected.id) {
            if let (_,_,control,_) = geometry(selected.id), distance(controlHandle(m.screen(control))) <= 8 {
                return selected.locked ? Hit(.lockedControl,.forbidden,L("轨迹已锁定，可在图层列表解锁", "Path locked · Unlock the layer in Layers"))
                    : Hit(.control,.openHand,L("拖动蓝色控制点调整“\(selected.name)”的飞行弧线", "Drag the blue handle to edit the flight path for “\(selected.name)”"))
            }
            if let item = layout.poses[selected.id], !item.locked {
                let corners = m.corners(item)
                if distance(rotateHandle(corners)) <= 7 {
                    return Hit(.rotate,.rotate,L("拖动旋转 · Shift 按 15° 吸附", "Drag to rotate · Hold Shift to snap to 15° increments"))
                }
                let center = m.screen(.init(x:item.displayPose.x,y:item.displayPose.y))
                let nearest = handles(corners).min { distance($0.point) < distance($1.point) }
                if let h = nearest, distance(h.point) <= min(7,hypot(h.point.x-center.x,h.point.y-center.y)*0.72) {
                    let d = h.direction
                    let vector = CanvasGeometry.rotate(d,degrees:item.displayPose.rotation)
                    let t = m.transform
                    let pointer = StudioPointer.resize(direction:CGPoint(x:t.a*vector.x+t.c*vector.y,y:t.b*vector.x+t.d*vector.y))
                    let dimension = d.x == 0 ? L("高度", "height") : (d.y == 0 ? L("宽度", "width") : L("大小", "size"))
                    return Hit(.resize(d),pointer,L("拖动调整\(dimension) · Shift 保持比例", "Drag to change \(dimension) · Hold Shift to keep proportions"))
                }
            }
        }
        guard m.visible.contains(q) else { return nil }
        // 锁定图层不遮挡下层。按住 Option 预示下一次点击会穿透到的实际对象。
        var hits: [GameObject] = [], locked: GameObject?
        for object in model.design.objects.reversed() {
            guard let item = layout.poses[object.id], CanvasGeometry.contains(q,in:item.displayPose) else { continue }
            if let image = game.imageID(item.id).flatMap(model.assets.image) ?? model.gameModule?.builtInImage(item.id) {
                let point = CanvasGeometry.local(q,in:item.displayPose)
                let x = item.pose.x + (item.flipX ? -point.x : point.x)
                let y = item.pose.y + (item.flipY ? -point.y : point.y)
                guard image.hitTest(.init(x:x-0.5,y:y-0.5,width:1,height:1),withDestinationRect:item.pose.rect,
                                    context:nil,hints:nil,flipped:true) else { continue }
            }
            if item.locked { if hits.isEmpty && locked == nil { locked = item } }
            else { hits.append(item) }
        }
        guard !hits.isEmpty else {
            return locked.map { Hit(.locked($0.id),.forbidden,L("“\($0.name)”已锁定，可在图层列表解锁", "“\($0.name)” is locked · Unlock it in Layers")) }
        }
        let current = hits.firstIndex { $0.id == model.gameObjectID }
        let index = current.map { modifiers.contains(.option) ? ($0+1)%hits.count : $0 } ?? 0
        let item = hits[index]
        if item.id == model.gameObjectID, distance(m.screen(item.anchor)) <= 4 {
            return Hit(.anchor(item.id),.move,L("旋转中心 · 在“外观”调整锚点 · 拖动移动图层", "Adjust the pivot in Appearance · Drag to move the layer"))
        }
        let prefix = locked.map { L("“\($0.name)”已锁定 · ", "“\($0.name)” is locked · ") } ?? ""
        let suffix = hits.count > 1 ? L(" · ⌥ 点按切换下层", " · Option-click to select underneath") : ""
        return Hit(.body(item.id),.move,prefix + item.name + L(" · 拖动移动 · 双击编辑事件", " · Drag to move · Double-click to edit events") + suffix)
    }
    override func pointer(at point: CGPoint, modifiers: NSEvent.ModifierFlags) -> StudioPointer? {
        hit(at:point,modifiers:modifiers)?.pointer
    }
    override func hoverChanged(at point: CGPoint?, modifiers: NSEvent.ModifierFlags) -> StudioPointer? {
        guard drag == nil else { return displayedPointer }
        let next = point.flatMap { hit(at:$0,modifiers:modifiers) }
        if toolTip != next?.hint { toolTip = next?.hint }
        model.pointerHint.set(next?.hint, from:self)
        if hover != next?.target { hover = next?.target; needsDisplay = true }
        return next?.pointer
    }
    override func draw(_ dirtyRect:NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, bounds.width > 0 else { return }
        let page = model.page
        let frame = model.assets.editFrame(page,time:model.playhead,event:model.simulatedEvent,eventTime:model.simulationTime,
                                           selectedPlayer:model.gamePlayer,state:model.gameState)
        if model.signalSimulation == .standard {
            StageRenderer.draw(frame,in:context,size:bounds.size,stretch:true)
        } else {
            let rendered = StageRenderer.image(frame, width: 1920)
            let simulated = StageSignalSimulator.process(rendered, mode: model.signalSimulation)
            simulated.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.medium])
        }
        let m = map, pen = StageInk(c:context)
        guard canEdit, !m.visible.isNull else { return }
        let layout = model.gameLayout
        context.saveGState(); defer { context.restoreGState() }
        if model.simulatedEvent == nil, drag == nil {
            switch hover {
            case .body(let id), .locked(let id):
                if let item = layout.poses[id], id != model.gameObjectID {
                    let points = m.corners(item)
                    let color = item.locked ? NSColor.lightGray : blue
                    context.saveGState()
                    var transform = m.transform
                    context.addPath(CGPath(rect:m.visible,transform:&transform))
                    context.clip()
                    pen.line(points+[points[0]],.white.withAlphaComponent(0.8),2.5)
                    pen.line(points+[points[0]],color,1.25)
                    context.restoreGState()
                }
            default: break
            }
        }
        guard let selected = model.gameSelection, !layout.inactive.contains(selected.id) else { return }
        if model.simulatedEvent == nil, let item = layout.poses[selected.id] {
            let points = m.corners(item), anchor = m.screen(item.anchor)
            let selection = item.locked ? NSColor.lightGray : blue
            pen.line(points+[points[0]],.white.withAlphaComponent(0.85),2.6)
            pen.line(points+[points[0]],selection,1.4)
            if !item.locked {
                for (direction,p) in handles(points) {
                    let active = hover == .resize(direction), r: CGFloat = active ? 5 : 3.7
                    pen.fill(.init(x:p.x-r,y:p.y-r,width:2*r,height:2*r),active ? .white : selection)
                    pen.fill(.init(x:p.x-r+1.2,y:p.y-r+1.2,width:2*r-2.4,height:2*r-2.4),active ? selection : .white)
                }
                let handle = rotateHandle(points)
                pen.line([.init(x:(points[0].x+points[1].x)/2,y:(points[0].y+points[1].y)/2),handle],.white,1)
                let r: CGFloat = hover == .rotate ? 5.5 : 4
                pen.oval(.init(x:handle.x-r,y:handle.y-r,width:2*r,height:2*r),hover == .rotate ? blue : .white,
                         stroke:hover == .rotate ? .white : blue,width:1)
                let a: CGFloat = hover == .anchor(item.id) ? 5 : 3.5
                pen.oval(.init(x:anchor.x-a,y:anchor.y-a,width:2*a,height:2*a),.white,stroke:blue,width:1)
                pen.oval(.init(x:anchor.x-1.5,y:anchor.y-1.5,width:3,height:3),blue)
            }
        }
        guard let (_,a,b,d) = geometry(selected.id) else { return }
        let start = m.screen(a), control = m.screen(b), end = m.screen(d)
        context.setLineDash(phase:0,lengths:[4,3]); pen.line([start,control,end],.white.withAlphaComponent(0.7),1)
        context.setLineDash(phase:0,lengths:[])
        let curve = CGMutablePath()
        curve.move(to:start); curve.addQuadCurve(to:end,control:control)
        pen.path(curve,.white,width:3);pen.path(curve,blue,width:1.7)
        for p in [start,end] { pen.oval(.init(x:p.x-3.5,y:p.y-3.5,width:7,height:7),.white,stroke:blue,width:1) }
        let dot = controlHandle(control)
        let r: CGFloat = hover == .control ? 7 : 5.5
        pen.oval(.init(x:dot.x-r,y:dot.y-r,width:2*r,height:2*r),
                 selected.locked || model.simulatedEvent != nil ? .lightGray : blue,stroke:.white,width:1.8)
    }
    private func controlHandle(_ p: CGPoint) -> CGPoint {
        .init(x:max(7,min(bounds.width-7,p.x)),y:max(7,min(bounds.height-7,p.y)))
    }
    private func currentPage(_ document:UUID, _ page:UUID) -> Bool {
        model.documentID == document && model.pageID == page && model.editingGame && model.player == nil
    }
    override func mouseDown(with event:NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow,from:nil), m = map, q = m.local(p)
        guard let g = model.page.game, canEdit, !m.visible.isNull else { return }
        guard let hit = hit(at:p,modifiers:event.modifierFlags) else { model.selectGameObject(nil); return }
        hover = hit.target; needsDisplay = true
        func begin(_ gesture: Gesture, _ id: String, _ cursor: StudioPointer) {
            drag = (gesture,g,id,q,g,model.documentID,model.pageID)
            beginPointerDrag(cursor)
        }
        switch hit.target {
        case .preview: model.stopSimulation(); refreshPointer()
        case .locked: model.selectGameObject(nil)
        case .lockedControl: break
        case .control:
            guard let id = model.gameObjectID, let (action,start,control,end) = geometry(id) else { return }
            begin(.path(action.id,start,control,end),id,.closedHand)
        case .resize(let direction):
            guard let id = model.gameObjectID, let item = model.gameLayout.poses[id] else { return }
            begin(.resize(direction,item),id,hit.pointer)
        case .rotate:
            guard let id = model.gameObjectID, let item = model.gameLayout.poses[id] else { return }
            begin(.rotate(item.anchor, .init()),id,.rotate)
        case .body(let id), .anchor(let id):
            model.selectGameObject(id)
            if model.gameTab == 2 || model.selectedAction == nil { model.gameTab = 0 }
            if event.clickCount == 2 { model.gameTab = 1 }
            else { begin(.move,id,.closedHand) }
        }
    }
    override func mouseDragged(with event:NSEvent) {
        guard var state = drag, currentPage(state.documentID,state.pageID), state.current == model.page.game, let module = model.gameModule else { drag = nil; endPointerDrag(with:event); return }
        let m = map, p = m.local(convert(event.locationInWindow,from:nil))
        var v = state.initial.resolvedVisuals(module)
        guard let i = v.objects.firstIndex(where: { $0.id == state.id }) else { return }
        let delta = CGPoint(x:p.x-state.start.x,y:p.y-state.start.y), first = v.objects[i]
        switch state.kind {
        case .move: v.objects[i].pose.x += delta.x; v.objects[i].pose.y += delta.y
        case .resize(let handle,let item):
            v.objects[i].pose = item.resizing(source:first.pose,handle:handle,delta:delta,proportional:event.modifierFlags.contains(.shift))
        case .rotate(let a, var rotation):
            let angle = rotation.offset(from: state.start, to: p, center: a)
            state.kind = .rotate(a, rotation)
            let target = first.pose.rotation + angle
            v.objects[i].pose.rotation = event.modifierFlags.contains(.shift) ? (target/15).rounded()*15 : target
        case .path(let id,let start,let control,let end):
            guard let j = v.actions.firstIndex(where: { $0.id == id }) else { return }
            let span = end.x-start.x
            if abs(span) > 0.001 {
                v.actions[j].controlX = min(5,max(-5,(control.x+delta.x-start.x)/span))
            }
            let height = 480*state.initial.flight.strength
            if abs(height) > 0.001 {
                v.actions[j].controlY = min(5,max(-5,(control.y+delta.y-min(start.y,end.y))/height))
            }
        }
        guard v.valid else { return }
        state.current.visuals = v; drag = state
        let pose = v.objects[i].pose
        switch state.kind {
        case .rotate: model.pointerHint.set(String(format:L("旋转  %.1f°", "Rotation  %.1f°"),pose.rotation),from:self)
        case .resize: model.pointerHint.set(String(format:L("宽  %.1f    高  %.1f", "Width  %.1f    Height  %.1f"),pose.width,pose.height),from:self)
        case .move: model.pointerHint.set(String(format:L("中心  X  %.1f    Y  %.1f", "Center  X  %.1f    Y  %.1f"),pose.x,pose.y),from:self)
        case .path: model.pointerHint.set(L("调整轨迹控制点 · Esc 取消", "Editing path · Esc to cancel"),from:self)
        }
        model.commitGameGesture(state.current,final:false); needsDisplay = true
    }
    override func mouseUp(with event:NSEvent) {
        if let state = drag, currentPage(state.documentID,state.pageID), model.page.game == state.current { model.commitGameGesture(state.current,final:true) }
        drag = nil; model.pointerHint.set(nil,from:self); endPointerDrag(with:event)
    }
    override func pointerInteractionCancelled() {
        model.pointerHint.set(nil,from:self)
        guard let state = drag else { return }
        drag = nil
        if currentPage(state.documentID,state.pageID), state.current == model.page.game {
            model.commitGameGesture(state.initial,final:true)
        }
    }
    override func keyDown(with event:NSEvent) {
        guard model.editingGame, model.player == nil else { return }
        if event.keyCode == 53 {
            if drag != nil {
                pointerInteractionCancelled(); endPointerDrag(with:nil)
            } else if model.simulatedEvent != nil { model.stopSimulation() }
            else { model.leaveGame() }
            return
        }
        guard canEdit, model.simulatedEvent == nil, let item = model.gameSelection,!item.locked else { super.keyDown(with:event);return }
        let amount = event.modifierFlags.contains(.shift) ? 10.0 : 1.0
        switch event.keyCode {
        case 51,117: model.removeGameObject(item)
        case 123...126:
            let layout = model.gameLayout
            guard !layout.inactive.contains(item.id), !layout.effects.contains(item.id) else { return }
            model.modifyObject(item.id,key:"nudge."+item.id) { value in
                if event.keyCode == 123 || event.keyCode == 124 { value.pose.x += event.keyCode == 123 ? -amount : amount }
                else { value.pose.y += event.keyCode == 126 ? -amount : amount }
            }
        default: super.keyDown(with:event)
        }
    }
}
