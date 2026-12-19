import SwiftUI

/// 时间轴与检查器读取同一页面；拖动动作条改延迟，拖动右端改时长。
struct GameMotionTimeline: View {
    @ObservedObject var model: EditorStore
    @State private var playhead = 0.0
    @State private var drag: MotionBarDrag?
    @State private var scopeAll = false
    private var visuals: GameVisuals { model.design }
    private var event: String { model.selectedAction?.event ?? model.gameEventID ?? model.gameModule?.events.first?.id ?? "" }
    private var actions: [GameAction] {
        guard !event.isEmpty else { return [] }
        if scopeAll {
            return visuals.actions.filter { $0.event == event }
        }
        guard let selection = model.gameObjectID else { return [] }
        return visuals.actions.filter { $0.event == event && $0.target == selection }
    }
    private var eventSoundInfo: (name: String, isCustom: Bool)? {
        guard let game = model.page.game, !event.isEmpty else { return nil }
        if let id = game.sounds[event] {
            let assetName = model.project.assets.first(where: { $0.id == id })?.name ?? L("自定义音效", "Custom Sound")
            return (assetName, true)
        }
        if event == model.gameModule?.pressSound {
            return (L("内置拍掌声", "Built-in Clap"), false)
        }
        return nil
    }
    private var displayedTime: Double { model.simulatedEvent == event ? model.simulationTime : playhead }
    private func lead(_ a: GameAction) -> Double { model.gameModule?.triggerLead(a,in:visuals,player:a.player ?? model.gamePlayer) ?? 0 }
    private var span: Double {
        if let drag { return drag.span }
        let longest = actions.map { lead($0)+$0.delay+$0.duration }.max() ?? 0
        return min(240,max(0.5,longest*1.15))
    }
    private func select(_ a: GameAction) {
        if a.target != model.gameObjectID { model.selectGameObject(a.target) }
        if model.gameActionID != a.id { model.gameActionID = a.id }
        if model.gameEventID != a.event { model.gameEventID = a.event }
        if let player = a.player, player != model.gamePlayer { model.gamePlayer = player }
        if model.gameTab != 1 { model.gameTab = 1 }
    }
    private func label(_ action: GameAction) -> some View {
        let current = action.id == model.gameActionID
        let title = visuals.object(action.target)?.name ?? action.target
        return Button { select(action) } label: {
            HStack(spacing:5) {
                Image(systemName:action.enabled ? "diamond.fill" : "diamond").font(.system(size:7)).foregroundStyle(current ? Color.blue : Color.secondary)
                VStack(alignment:.leading,spacing:1) {
                    Text(title).lineLimit(1).truncationMode(.middle)
                    Text(action.motion.title).lineLimit(1).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
            }.foregroundStyle(current ? Color.blue : Color.primary).font(.system(size:11,weight:current ? .medium:.regular))
                .padding(.horizontal,4).frame(maxHeight:.infinity).contentShape(Rectangle())
                .background(current ? Color.blue.opacity(0.08) : .clear, in:RoundedRectangle(cornerRadius:4))
        }.buttonStyle(.plain).studioRowHover(radius:4).studioPointer(.pointingHand)
            .help(L("选择", "Select ") + title + " · " + action.motion.title)
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                let trigger = model.gameModule?.events.first { $0.id == event }?.name ?? L("事件", "Event")
                Text(L("\(trigger)动作", "\(trigger) Actions")).fontWeight(.semibold).lineLimit(1)
                Picker("", selection: $scopeAll) {
                    Text(L("当前对象", "Current Object")).tag(false)
                    Text(L("事件全部动作", "All Event Actions")).tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                GlyphButton(icon:"play.fill",hint:L("模拟事件", "Preview Event"),size:22) { model.simulate(event) }.disabled(event.isEmpty)
                Button {
                    model.simulateBurst(event)
                } label: {
                    Text(L("⚡ 连拍 ×3", "⚡ Burst ×3"))
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(StudioButtonStyle(compact: true))
                .disabled(event.isEmpty)
                .help(L("连续模拟触发 3 次（间隔 0.35 秒）", "Simulate 3 sequential hits (0.35s apart)"))
                Text(String(format: "%.2f s", displayedTime)).foregroundStyle(StudioStyle.accent).monospacedDigit().fixedSize()
                GlyphButton(icon:"stop.fill",hint:L("复位预览", "Reset Preview"),size:22) { model.stopSimulation(); playhead = 0 }
                Spacer(minLength:0)
                ViewThatFits(in:.horizontal) {
                    Text(L("拖动调整延迟 · 右端调整时长", "Drag to set delay · Drag the right edge to resize")).fixedSize()
                    Text(L("拖动改延迟 · 右端改时长", "Drag to move or resize")).fixedSize()
                    Color.clear.frame(width:0)
                }.font(.caption).foregroundStyle(.secondary).layoutPriority(-1)
            }.font(.system(size: 12)).padding(.horizontal, 16).frame(height: 34)
            Divider()
            if actions.isEmpty && eventSoundInfo == nil {
                Text(!scopeAll && model.gameObjectID == nil ? L("选择对象以查看事件时间轴", "Select an object to see its event timeline") : L("在事件面板中添加动作", "Add an action in Events")).font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geo in
                    let labelWidth: CGFloat = min(168,max(104,geo.size.width*0.27))
                    let width = max(32, geo.size.width-labelWidth-10)
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            Text(L("图层  /  动作", "Layer  /  Action")).font(.system(size: 10)).foregroundStyle(.secondary).frame(width: labelWidth, alignment: .leading)
                            ruler(width: width)
                        }.frame(height: 24)
                        ScrollView(.vertical) {
                            LazyVStack(spacing: 2) {
                                if let sound = eventSoundInfo {
                                    HStack(spacing: 0) {
                                        soundLabel(sound).frame(width: labelWidth - 8).padding(.trailing, 8)
                                        soundTrack(sound, width: width)
                                    }.frame(height: 24)
                                }
                                ForEach(actions) { action in
                                    HStack(spacing: 0) {
                                        label(action).frame(width:labelWidth-8).padding(.trailing,8)
                                        track(action, width: width)
                                    }.frame(height: 32)
                                }
                            }.padding(.bottom, 4)
                        }
                    }
                }.padding(.horizontal, 16)
            }
        }.background(Color(nsColor: .controlBackgroundColor)).tint(.blue)
            .onChange(of: model.gameObjectID) { if drag == nil { playhead = 0 } }
            .onChange(of: model.simulatedEvent) { if model.simulatedEvent == nil { playhead = 0 } }
    }
    private func ruler(width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0...5, id: \.self) { i in
                Text(String(format: "%.2g", span*Double(i)/5)).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                    .position(x: min(width-12, max(12, width*Double(i)/5)), y: 10)
            }
            Rectangle().fill(Color.red).frame(width: 1, height: 24).offset(x: width*min(1,displayedTime/span))
        }.frame(width: width, height: 24).contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { value in
            playhead = GameMotionTiming.time(value.location.x, width: width, span: span)
            model.scrubSimulation(event: event, time: playhead)
        }).studioPointer(.scrub)
            .focusable()
            .onKeyPress(.leftArrow) { stepPreview(-1); return .handled }
            .onKeyPress(.rightArrow) { stepPreview(1); return .handled }
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(L("动作预览时间", "Action Preview Time"))
            .accessibilityValue(String(format:"%.2f s", displayedTime))
            .accessibilityAdjustableAction { stepPreview($0 == .increment ? 1 : -1) }
            .help(L("单击或拖动，静音定位预览时间。左右方向键微调。", "Click or drag to scrub silently. Use the arrow keys for fine adjustments."))
    }
    private func soundLabel(_ sound: (name: String, isCustom: Bool)) -> some View {
        HStack(spacing: 5) {
            Image(systemName: model.silent ? "speaker.slash" : "speaker.wave.2.fill")
                .font(.system(size: 9))
                .foregroundStyle(model.silent ? Color.secondary : StudioStyle.amber)
            Text(sound.name)
                .lineLimit(1).truncationMode(.middle)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .font(.system(size: 10.5))
        .padding(.horizontal, 4)
        .frame(maxHeight: .infinity)
        .help(L("事件音效（只读指示）", "Event sound (read-only indicator)") + " · " + sound.name)
    }
    private func soundTrack(_ sound: (name: String, isCustom: Bool), width: CGFloat) -> some View {
        let markerWidth = max(18, min(width, width * 0.16 / span))
        return ZStack(alignment: .leading) {
            Path { p in
                for i in 0...5 { let x = width*Double(i)/5; p.move(to: CGPoint(x:x,y:0)); p.addLine(to: CGPoint(x:x,y:24)) }
            }.stroke(Color.secondary.opacity(0.12), lineWidth: 0.5)
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(StudioStyle.amber.opacity(model.silent ? 0.10 : 0.25))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(StudioStyle.amber.opacity(model.silent ? 0.3 : 0.65), lineWidth: 1))
                    .frame(width: markerWidth, height: 15)
                Text(model.silent ? L("静音", "Muted") : L("只读音效", "Sound"))
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Rectangle().fill(Color.red.opacity(0.8)).frame(width: 1, height: 24).offset(x: width*min(1,displayedTime/span)).allowsHitTesting(false)
        }.frame(width: width, height: 24).clipped()
    }
    private func stepPreview(_ direction: Double) {
        playhead = min(span, max(0, displayedTime + direction * 0.01))
        model.scrubSimulation(event:event,time:playhead)
    }
    private func track(_ a: GameAction, width: CGFloat) -> some View {
        let start = width*(lead(a)+a.delay)/span
        let barWidth = min(max(0,width-start),max(14,width*a.duration/span))
        let grip = MotionBarPart.gripWidth(barWidth)
        let locked = visuals.object(a.target)?.locked != false
        return ZStack(alignment: .leading) {
            Path { p in
                for i in 0...5 { let x = width*Double(i)/5; p.move(to: CGPoint(x:x,y:0)); p.addLine(to: CGPoint(x:x,y:32)) }
                p.move(to: CGPoint(x:0,y:27)); p.addLine(to: CGPoint(x:width,y:27))
            }.stroke(Color.secondary.opacity(0.17), lineWidth: 0.5)
            RoundedRectangle(cornerRadius: 3).fill(Color.blue.opacity(a.enabled ? 0.09 : 0.025))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.blue.opacity(model.gameActionID == a.id ? 0.8 : 0.22)))
                .overlay { MotionCurvePreview(curve: a.motion == .frames ? .linear : a.curve).padding(.horizontal, 3) }
                .frame(width: barWidth, height: 26)
                .overlay {
                    HStack(spacing: 0) {
                        zone(.delay, action:a, width:width, locked:locked).frame(width:barWidth-grip)
                        zone(.duration, action:a, width:width, locked:locked).frame(width:grip)
                    }
                }
                .offset(x:start)
                .onDisappear { finishDrag(a.id) }
            Rectangle().fill(Color.red.opacity(0.8)).frame(width: 1, height: 32).offset(x: width*min(1,displayedTime/span)).allowsHitTesting(false)
        }.frame(width: width, height: 32).clipped().opacity(a.enabled ? 1 : 0.4)
    }
    private func zone(_ part: MotionBarPart, action: GameAction, width: CGFloat, locked: Bool) -> some View {
        let held = drag?.origin.id == action.id ? drag?.part : nil
        return MotionBarZone(part:part, locked:locked, held:held)
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace:.global).onChanged { value in
                if drag == nil {
                    guard let start = MotionBarDrag(model:model, action:action, part:part, width:width, span:span) else { return }
                    drag = start
                    select(action)
                }
                guard var current = drag, current.origin.id == action.id, current.part == part else { return }
                current.update(model, translation:value.translation.width)
                drag = current
            }.onEnded { _ in finishDrag(action.id) })
            .onTapGesture {
                guard !locked else { return }
                select(action)
                playhead = lead(action)+action.delay
                model.scrubSimulation(event:action.event, time:playhead)
            }
            .focusable(!locked)
            .onKeyPress(.leftArrow) { adjustTiming(action,part,by:-0.01) }
            .onKeyPress(.rightArrow) { adjustTiming(action,part,by:0.01) }
            .disabled(locked)
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(part == .delay ? L("延迟", "Delay") : L("时长", "Duration"))
            .accessibilityValue(String(format:"%.3f s",part == .delay ? action.delay : action.duration))
            .accessibilityAdjustableAction { direction in
                _ = adjustTiming(action,part,by:direction == .increment ? 0.01 : -0.01)
            }
            .studioPointer((held ?? part).pointer(locked:locked, dragging:held != nil), dragging:held == part && !locked)
            .help(part.hint(action, lead:lead(action), locked:locked))
    }
    private func adjustTiming(_ action:GameAction, _ part:MotionBarPart, by delta:Double) -> KeyPress.Result {
        guard drag == nil, model.editingGame, model.player == nil,
              visuals.object(action.target)?.locked == false,
              let current = visuals.actions.first(where:{ $0.id == action.id && $0.target == action.target }) else { return .ignored }
        select(current)
        let key: WritableKeyPath<GameAction, Double> = part == .delay ? \.delay : \.duration
        let value = max(part == .delay ? 0 : 0.01,min(60,current[keyPath:key]+delta))
        guard value != current[keyPath:key] else { return .handled }
        model.editDesign(key:"timing-\(current.id)-\(part)") { design in
            guard let index = design.actions.firstIndex(where:{ $0.id == current.id }) else { return }
            design.actions[index][keyPath:key] = value
        }
        return .handled
    }
    private func finishDrag(_ id: UUID) {
        guard let current = drag, current.origin.id == id else { return }
        drag = nil
        current.finish(model)
    }
}

enum MotionBarPart {
    case delay, duration

    // 主体和右柄相邻，视觉与命中共用宽度。最短的 14 点动作条保留 8 点给主体。
    static func gripWidth(_ width: CGFloat) -> CGFloat { min(10, max(0, width * 3 / 7)) }

    func pointer(locked: Bool, dragging: Bool) -> StudioPointer {
        if locked { return .forbidden }
        return self == .duration ? .resizeHorizontal : (dragging ? .closedHand : .openHand)
    }
    func hint(_ action: GameAction, lead: Double, locked: Bool) -> String {
        let timing = String(format:L("开始 %.3f 秒 · 时长 %.3f 秒", "Start %.3f s · Duration %.3f s"),lead+action.delay,action.duration)
        if locked { return L("图层已锁定，请先解锁再调时 · ", "Unlock the layer to edit timing · ") + timing }
        let state = action.enabled ? "" : L("动作已停用，仍可调时 · ", "Action disabled · Timing can still be edited · ")
        let adjustment = self == .delay ? L("左右拖动调整延迟", "Drag to change the delay") : L("左右拖动调整时长", "Drag to change the duration")
        return state + adjustment + L(" · ← → 微调 0.01 秒 · ", " · ← → adjust by 0.01 s · ") + timing
    }
}

private struct MotionBarZone: View {
    let part: MotionBarPart
    let locked: Bool
    let held: MotionBarPart?
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let active = !locked && (held.map { $0 == part } ?? hovered)
        RoundedRectangle(cornerRadius: 3).fill(Color.blue.opacity(active ? 0.16 : 0))
            .overlay {
                if part == .duration {
                    RoundedRectangle(cornerRadius: 1).fill(locked ? Color.secondary : .blue)
                        .frame(width: active ? 4 : 3, height: active ? 20 : 16)
                }
            }
            .clipped().contentShape(Rectangle())
            .animation(reduceMotion || held != nil ? nil : .easeOut(duration:0.10),value:active)
            .onHover { hovered = $0 }
    }
}

/// 拖动中检查器可能展开、选区可能切换。固定按下时的比例和动作，只接受自己上一次提交的版本。
struct MotionBarDrag {
    let origin: GameAction
    let part: MotionBarPart
    let width: CGFloat
    let span: Double
    private let documentID: UUID
    private let pageID: UUID
    private var current: GameDocument

    init?(model: EditorStore, action: GameAction, part: MotionBarPart, width: CGFloat, span: Double) {
        guard model.editingGame, model.player == nil, let game = model.page.game,
              width > 0, span > 0, model.design.object(action.target)?.locked == false,
              model.design.actions.contains(action) else { return nil }
        self.origin = action; self.part = part; self.width = width; self.span = span
        self.documentID = model.documentID; self.pageID = model.pageID; self.current = game
    }
    private func matches(_ model: EditorStore) -> Bool {
        model.documentID == documentID && model.pageID == pageID && model.player == nil && model.page.game == current
    }
    mutating func update(_ model: EditorStore, translation: CGFloat) {
        guard matches(model), model.editingGame, model.gameActionID == origin.id,
              model.gameObjectID == origin.target, translation.isFinite else { return }
        var visuals = model.design
        guard let index = visuals.actions.firstIndex(where: { $0.id == origin.id }) else { return }
        let previous = visuals.actions[index]
        switch part {
        case .delay:
            visuals.actions[index].delay = GameMotionTiming.shifted(origin.delay, delta:translation, width:width, span:span)
        case .duration:
            visuals.actions[index].duration = min(60,max(0.01,origin.duration+Double(translation/width)*span))
        }
        guard visuals.actions[index] != previous else { return }
        current.visuals = visuals
        model.commitGameGesture(current,final:false)
    }
    func finish(_ model: EditorStore) {
        if matches(model) { model.commitGameGesture(current,final:true) }
    }
}

enum GameMotionTiming {
    static func tracks(in visuals: GameVisuals, event: String, player: Int, selection: String?) -> [GameAction] {
        visuals.actions.filter {
            $0.event == event && ($0.player == nil || $0.player == player || $0.target == selection)
        }
    }
    static func span(_ actions: [GameAction]) -> Double { min(120, max(0.5, (actions.map { $0.delay+$0.duration }.max() ?? 0)*1.15)) }
    static func time(_ x: CGFloat, width: CGFloat, span: Double) -> Double { guard width > 0 else { return 0 }; return min(span,max(0,Double(x/width)*span)) }
    static func shifted(_ delay: Double, delta: CGFloat, width: CGFloat, span: Double) -> Double { guard width > 0 else { return delay }; return min(60,max(0,delay+Double(delta/width)*span)) }
}
