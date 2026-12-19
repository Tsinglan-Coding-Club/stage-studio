import SwiftUI

private extension GameMotion {
    var editorHint: String {
        switch self {
        case .pulse: return L("短暂提亮图层，再恢复原亮度。", "Brightens the layer briefly, then returns it to normal.")
        case .chop: return L("向下挥动后回弹，角度控制挥动幅度。", "Swings down and rebounds. The angle sets the size of the swing.")
        case .flight: return L("拖动画布上的蓝色控制点改变弧线，或在下方输入坐标。", "Drag the blue handle on the canvas to bend the path, or enter coordinates below.")
        case .particles: return L("从目标位置飞溅，幅度控制粒子散开的距离。", "Emits particles from the target. Amount controls how far they travel.")
        case .ripple: return L("波纹向外扩散并淡出，幅度控制半径。", "Expands a ring that fades away. Amount controls its radius.")
        case .rotate: return L("围绕图层锚点旋转，正值为顺时针。", "Rotates around the layer anchor. Positive angles turn clockwise.")
        case .move: return L("按像素平移，正值向右或向下。", "Moves the layer in pixels. Positive values move right or down.")
        case .fade: return L("逐渐降低图层不透明度，幅度为 1 时淡至透明。", "Reduces opacity. Set Amount to 1 for a full fade.")
        case .frames: return L("按图层帧率播放图片序列，播完后保持末帧至动作结束。", "Plays images at the layer frame rate and holds the last frame until the action ends.")
        }
    }
}

/// 编辑直接写回页面的 visuals，选择与预览均由 EditorStore 统一管理。
struct GameMotionPanel: View {
    @ObservedObject var model: EditorStore
    private var visuals: GameVisuals { guard let g = model.page.game, let m = model.gameModule else { return GameVisuals() }; return g.resolvedVisuals(m) }
    private var target: String? { model.gameObjectID }
    private var events: [GameSlot] { model.gameModule?.events ?? [] }
    private var event: String {
        if let a = visuals.actions.first(where: { $0.id == model.gameActionID && $0.target == target }) { return a.event }
        if let eventID = model.gameEventID, events.contains(where: { $0.id == eventID }) { return eventID }
        return visuals.actions.first { $0.target == target }?.event ?? events.first?.id ?? ""
    }
    private var players: [Int] { Array(Set(visuals.objects.compactMap(\.player) + [model.gamePlayer])).sorted() }
    private func playerName(_ index: Int) -> String { L("玩家 ", "Player ") + (index < 3 ? ["A","B","C"][index] : String(index + 1)) }
    private var actions: [GameAction] { visuals.actions.filter { $0.target == target && $0.event == event } }
    private var selected: GameAction? { actions.first { $0.id == model.gameActionID } ?? actions.first }
    private func edit(_ key: String, _ change: (inout GameVisuals) -> Void) {
        guard model.gameSelection?.locked == false, var game = model.page.game else { return }; var v = visuals; change(&v)
        guard v.valid else { model.issue = L("动作的时间或数值范围无效，请检查后重试。", "Check the action timing and values, then try again."); return }; game.visuals = v; model.updateGame(game, key: key)
    }
    private func action<T>(_ a: GameAction, _ path: WritableKeyPath<GameAction,T>) -> Binding<T> {
        Binding(get: { visuals.actions.first { $0.id == a.id }?[keyPath: path] ?? a[keyPath: path] }, set: { value in
            edit("action-\(a.id)-\(path)") { v in if let i = v.actions.firstIndex(where: { $0.id == a.id }) { v.actions[i][keyPath: path] = value } }
        })
    }
    private func mapping<T>(_ b: GameValueBinding, _ path: WritableKeyPath<GameValueBinding,T>) -> Binding<T> {
        Binding(get: { visuals.bindings.first { $0.id == b.id }?[keyPath: path] ?? b[keyPath: path] }, set: { value in
            edit("mapping-\(b.id)-\(path)") { v in if let i = v.bindings.firstIndex(where: { $0.id == b.id }) { v.bindings[i][keyPath: path] = value } }
        })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("事件绑定", "Event Bindings") + (visuals.objects.first { $0.id == target }.map { " / " + $0.name } ?? ""))
                .font(.system(size: 14, weight: .semibold))
            if target == nil {
                Text(L("在画布或图层中选择一个对象，编辑它的事件与数值来源。", "Select an object on the canvas or in Layers to edit its events and data sources.")).foregroundStyle(.secondary)
            } else {
                if model.gameSelection?.locked == true {
                    Label(L("图层已锁定，请先解锁再编辑。", "Unlock the layer to edit it."), systemImage:"lock").foregroundStyle(.secondary)
                }
                if events.isEmpty { Text(L("此游戏没有可绑定事件。", "This game has no events to bind.")).foregroundStyle(.secondary) }
                else { eventEditor.disabled(model.gameSelection?.locked != false) }
                Divider()
                valueEditor.disabled(model.gameSelection?.locked != false)
            }
        }.font(.system(size: 12)).padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .tint(StudioStyle.accent)
    }
    private var eventEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker(L("来源事件", "Trigger"), selection: Binding(get: { event }, set: { id in
                model.stopSimulation()
                model.gameEventID = id
                model.gameActionID = visuals.actions.first { $0.event == id && $0.target == target }?.id
            })) {
                ForEach(events) { Text($0.name).tag($0.id) }
            }
            HStack {
                Text(L("动作 · \(actions.count)", "Actions · \(actions.count)")).foregroundStyle(.secondary)
                Spacer()
                Button { addAction() } label: { Label(L("添加", "Add"), systemImage: "plus") }.disabled(visuals.actions.count >= 2048)
            }
            ForEach(actions) { a in actionRow(a) }
            if let a = selected { actionEditor(a) }
            else { Text(L("添加动作，将此事件连接到所选对象。", "Add an action to link this event to the selected object.")).foregroundStyle(.secondary) }
            Divider()
            soundEditor
            HStack {
                Picker(L("模拟玩家", "Preview as"), selection: $model.gamePlayer) {
                    ForEach(players, id: \.self) { Text(playerName($0)).tag($0) }
                }
                GlyphButton(icon:"stop.fill",hint:L("停止并恢复画面", "Stop and reset the preview")) { model.stopSimulation() }
                    .disabled(model.simulatedEvent == nil)
            }
            Button { model.simulate(event) } label: { Label(L("模拟一次", "Preview ") + (events.first { $0.id == event }?.name ?? L("事件", "Event")), systemImage: "play.fill").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).controlSize(.large)
        }
    }
    private func actionRow(_ a:GameAction) -> some View {
        HStack(spacing:4) {
            Toggle(L("启用动作", "Enable Action"), isOn:action(a,\.enabled)).labelsHidden().toggleStyle(.checkbox)
                .help(a.enabled ? L("停用动作", "Disable Action") : L("启用动作", "Enable Action"))
            Button { model.gameActionID = a.id } label: {
                VStack(alignment:.leading,spacing:2) {
                    Text(a.motion.title).fontWeight(.medium).lineLimit(1)
                    Text(String(format:"%.0f ms",a.duration*1000)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain).studioPointer(.pointingHand).help(a.motion.editorHint)
            GlyphButton(icon:"chevron.up",hint:L("动作上移", "Move Action Up"),size:21) { reorder(a,-1) }.disabled(actions.first?.id == a.id)
            GlyphButton(icon:"chevron.down",hint:L("动作下移", "Move Action Down"),size:21) { reorder(a,1) }.disabled(actions.last?.id == a.id)
            GlyphButton(icon:"minus.circle",hint:L("删除动作", "Delete Action"),size:21) {
                edit("remove-action") { $0.actions.removeAll { $0.id == a.id } }
                if model.gameActionID == a.id { model.gameActionID = nil }
            }
        }.padding(6)
            .background(StudioStyle.accent.opacity(selected?.id == a.id ? 0.09 : 0),in:RoundedRectangle(cornerRadius:5))
            .studioRowHover(radius:5)
    }
    private func actionEditor(_ a: GameAction) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Picker(L("动作", "Action"), selection: action(a, \.motion)) { ForEach(GameMotion.allCases, id: \.self) { Text($0.title).tag($0) } }
            Text(a.motion.editorHint).studioText()
            Picker(L("目标", "Target"), selection: Binding(get: { a.target }, set: { id in
                guard let dest = visuals.object(id), !dest.locked else { return }
                action(a, \.target).wrappedValue = id
                model.selectGameObject(id); model.gameActionID = a.id; model.gameEventID = a.event
            })) {
                ForEach(visuals.objects) { item in Text(item.name).tag(item.id).disabled(item.locked) }
            }
            Picker(L("玩家条件", "Player"), selection: action(a, \.player)) {
                Text(L("任意玩家", "Any Player")).tag(Int?.none)
                ForEach(players, id: \.self) { Text(playerName($0)).tag(Optional($0)) }
            }
            Stepper(L("连击至少 \(a.minCombo)", "Minimum combo   \(a.minCombo)"), value: action(a, \.minCombo), in: 0...1_000_000)
            HStack { number(L("延迟", "Delay"), action(a, \.delay), 0...60, L("秒", "s")); number(L("时长", "Duration"), action(a, \.duration), 0.01...60, L("秒", "s")) }
            if a.motion != .frames {
                Picker(L("曲线", "Curve"), selection: action(a, \.curve)) { ForEach(GameCurve.allCases, id: \.self) { Text($0.title).tag($0) } }
                MotionCurvePreview(curve: a.curve).frame(height: 48).accessibilityLabel(a.curve.title + L("曲线预览", " curve preview"))
            }
            if [.pulse, .fade, .particles, .ripple].contains(a.motion) { number(L("幅度", "Amount"), action(a, \.amount), 0...10, "×") }
            if a.motion == .move {
                HStack { number(L("水平", "X"), action(a, \.dx), -51200...51200, "px"); number(L("垂直", "Y"), action(a, \.dy), -51200...51200, "px") }
            }
            if [.rotate, .chop, .flight].contains(a.motion) { number(L("旋转", "Rotation"), action(a, \.angle), -51200...51200, "°") }
            if a.motion == .flight, let game = model.page.game {
                HStack {
                    number(L("控制点 X", "Control X"), path(a, \.controlX, fallback:game.flight.controlX), -5...5)
                    number("Y", path(a, \.controlY, fallback:game.flight.controlY), -5...5)
                }
                Button(L("还原初始路径", "Reset Path")) {
                    edit("reset-path") { v in
                        guard let i = v.actions.firstIndex(where: { $0.id == a.id }) else { return }
                        v.actions[i].controlX = nil; v.actions[i].controlY = nil
                    }
                }.buttonStyle(.link).disabled(a.controlX == nil && a.controlY == nil)
            }
            if a.motion == .frames, let object = model.gameSelection {
                Button(object.frames.isEmpty ? L("导入帧序列…", "Import Frames…") : L("更换 \(object.frames.count) 帧…", "Replace Frames (\(object.frames.count))…")) { model.chooseFrames(object) }
            }
            let lead = model.gameModule?.triggerLead(a,in:visuals,player:a.player ?? model.gamePlayer) ?? 0
            Text(lead > 0 ? String(format:L("前置动作 %.3f 秒，延迟从前置动作结束后计算。", "The preceding action takes %.3f s. The delay starts when it ends."),lead) : L("延迟从事件触发时开始计算。", "The delay starts when the event fires."))
                .font(.caption).foregroundStyle(.secondary)
        }.padding(.top, 3)
    }
    private var soundEditor: some View {
        HStack {
            Text(L("事件音", "Event Sound")).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(model.project.assets.first { $0.id == model.page.game?.sounds[event] }?.name ?? L("未绑定", "None")).lineLimit(1).truncationMode(.middle)
            Button(L("选择…", "Choose…")) { model.assignGameAsset(slot: event, kind: .sound) }
            if model.page.game?.sounds[event] != nil {
                GlyphButton(icon:"xmark.circle",hint:L("清除事件音", "Remove Event Sound"),size:21) {
                    guard var g = model.page.game else { return }
                    g.sounds.removeValue(forKey:event); model.updateGame(g)
                }
            }
        }.buttonStyle(.borderless)
    }
    private var valueEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("数值绑定", "Value Bindings")).fontWeight(.semibold)
                Spacer()
                GlyphButton(icon:"plus",hint:L("添加数值绑定", "Add Value Binding")) { addMapping() }
                    .disabled((model.gameModule?.metrics.isEmpty ?? true) || visuals.bindings.count >= 2048)
            }
            if model.gameModule?.metrics.isEmpty ?? true { Text(L("此游戏没有可绑定数值。", "This game has no values to bind.")).foregroundStyle(.secondary) }
            ForEach(visuals.bindings.filter { $0.target == target }) { b in
                VStack(spacing: 10) {
                    HStack {
                        Toggle(L("启用", "Enabled"), isOn: mapping(b, \.enabled)).toggleStyle(.checkbox)
                        Spacer()
                        GlyphButton(icon:"minus.circle",hint:L("删除数值绑定", "Delete Value Binding"),size:21) {
                            edit("remove-mapping") { $0.bindings.removeAll { $0.id == b.id } }
                        }
                    }
                    Picker(L("来源数值", "Source"), selection: mapping(b, \.metric)) { ForEach(model.gameModule?.metrics ?? []) { Text($0.name).tag($0.id) } }
                    Picker(L("目标属性", "Property"), selection: mapping(b, \.property)) { ForEach(VisualProperty.allCases, id: \.self) { Text($0.title).tag($0) } }
                    HStack { number(L("来源从", "Input"), mapping(b, \.sourceMin), -1e9...b.sourceMax-0.000001); number(L("到", "to"), mapping(b, \.sourceMax), b.sourceMin+0.000001...1e9) }
                    HStack { number(L("映射从", "Output"), mapping(b, \.lower), -1e9...1e9); number(L("到", "to"), mapping(b, \.upper), -1e9...1e9) }
                    Text(L("超出来源范围时保持边界值。", "Values outside the input range use the nearest endpoint.")).font(.caption).foregroundStyle(.secondary)
                }.padding(10).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }
    private func path(_ a: GameAction, _ key: WritableKeyPath<GameAction, Double?>, fallback: Double) -> Binding<Double> {
        let value = action(a, key)
        return Binding(get: { value.wrappedValue ?? fallback }, set: { value.wrappedValue = $0 })
    }
    private func number(_ label: String, _ binding: Binding<Double>, _ range: ClosedRange<Double>, _ unit: String = "") -> some View {
        HStack(spacing: 3) {
            Text(label).foregroundStyle(.secondary).fixedSize()
            TextField(label, value: Binding(get: { binding.wrappedValue }, set: { if $0.isFinite { binding.wrappedValue = min(range.upperBound, max(range.lowerBound, $0)) } }), format: .number.precision(.fractionLength(0...3)).grouping(.never))
                .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).accessibilityLabel(label)
            if !unit.isEmpty { Text(unit).foregroundStyle(.secondary) }
        }
    }
    private func addAction() {
        guard let target, !event.isEmpty else { return }
        let a = GameAction(event: event, target: target, motion: .pulse, player: model.gameSelection?.player)
        edit("add-action") { $0.actions.append(a) }; model.gameActionID = a.id
    }
    private func reorder(_ a: GameAction, _ direction: Int) {
        guard let position = actions.firstIndex(where: { $0.id == a.id }), actions.indices.contains(position+direction) else { return }
        let other = actions[position+direction].id
        edit("reorder-action") { v in guard let i = v.actions.firstIndex(where: { $0.id == a.id }), let j = v.actions.firstIndex(where: { $0.id == other }) else { return }; v.actions.swapAt(i,j) }
    }
    private func addMapping() {
        guard let target, let metric = model.gameModule?.metrics.first, visuals.bindings.count < 2048 else { return }
        edit("add-mapping") { $0.bindings.append(GameValueBinding(metric: metric.id, target: target, property: .opacity)) }
    }
}

struct MotionCurvePreview: View {
    let curve: GameCurve
    var body: some View {
        GeometryReader { geo in
            Path { p in
                for i in 0...80 {
                    let t = Double(i)/80
                    let point = CGPoint(x: t*geo.size.width, y: geo.size.height*(0.85-curve.sample(t)*0.65))
                    if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
                }
            }.stroke(Color.blue, lineWidth: 1.5)
        }.padding(6).background(Color.blue.opacity(0.035), in: RoundedRectangle(cornerRadius: 4))
    }
}
