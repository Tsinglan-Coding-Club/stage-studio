import SwiftUI

struct StudioAnimationPreset: Identifiable {
    enum ID: Hashable {
        case brush, saved(UUID), builtIn(String)
    }
    let id: ID
    let section: String
    let title: String
    let icon: String
    let style: LayerAnimationStyle
    let parts: AnimationParts

    static func brush(_ brush: AnimationBrush) -> Self {
        Self(id: .brush, section: L("动画格式刷", "Animation Brush"), title: brush.sourceName,
             icon: "paintbrush.pointed", style: brush.style, parts: brush.parts)
    }

    static func saved(_ item: NamedAnimationPreset) -> Self {
        Self(id: .saved(item.id), section: L("我的预设 · 本机", "On This Mac"), title: item.name,
             icon: "bookmark", style: item.style, parts: item.style.options)
    }

    /// 单项预设默认只替换对应的动画通道。退场需要图层有结束时间，可在应用前取消复制时长。
    static var builtIns: [Self] {
        let base = StageLayer(kind: .text, name: "", transform: StageTransform(width: 220, height: 130))
        func frame(_ time: Double, x: Double = 0, y: Double = 0, scale: Double = 1, angle: Double = 0,
                   opacity: Double = 1, curve: LayerCurve = .easeInOut, path: LayerPath? = nil) -> LayerKeyframe {
            var pose = base.transform
            pose.x += x
            pose.y += y
            pose.width *= scale
            pose.height *= scale
            pose.rotation = angle
            pose.opacity = opacity
            return LayerKeyframe(time: time, transform: pose, curve: curve, path: path)
        }
        let enter = L("进场", "Build In"), exit = L("退场", "Build Out")
        let emphasis = L("强调", "Emphasis"), path = L("运动路径", "Motion Paths")
        func build(_ key: String, _ title: String, _ icon: String, _ motion: Motion,
                   _ seconds: Double, out: Bool = false) -> Self {
            var style = LayerAnimationStyle(base)
            style.motionDuration = seconds
            if out { style.exit = motion; style.duration = 3 }
            else { style.entrance = motion }
            let parts = AnimationParts(entrance: !out, exit: out, duration: out, frames: false)
            return Self(id: .builtIn(key), section: out ? exit : enter, title: title, icon: icon, style: style, parts: parts)
        }
        func motion(_ key: String, _ title: String, _ icon: String, _ section: String, _ frames: [LayerKeyframe]) -> Self {
            var style = LayerAnimationStyle(base)
            style.frames = frames
            return Self(id: .builtIn(key), section: section, title: title, icon: icon, style: style,
                        parts: AnimationParts(entrance: false, exit: false, duration: false))
        }
        return [
            build("fadeIn", L("渐显", "Fade In"), "circle.lefthalf.filled", .fade, 0.8),
            build("rise", L("上浮入场", "Rise In"), "arrow.up.to.line", .rise, 0.65),
            build("slideIn", L("从左滑入", "Slide In"), "arrow.right.to.line", .slide, 0.55),
            build("zoomIn", L("放大入场", "Zoom In"), "arrow.up.left.and.arrow.down.right", .zoom, 0.45),
            motion("pulse", L("脉冲", "Pulse"), "waveform.path.ecg", emphasis, [
                frame(0.22, scale: 1.24, curve: .easeOut), frame(0.42, scale: 0.96), frame(0.62)
            ]),
            motion("bounce", L("弹跳", "Bounce"), "arrow.up.and.down", emphasis, [
                frame(0.28, y: -95, curve: .easeOut), frame(0.56, curve: .easeIn),
                frame(0.72, y: -32, curve: .easeOut), frame(0.88, curve: .easeIn)
            ]),
            motion("swing", L("摇摆", "Swing"), "rotate.3d", emphasis, [
                frame(0.21, angle: -14), frame(0.52, angle: 12), frame(0.76, angle: -5), frame(1)
            ]),
            motion("shimmer", L("明暗呼吸", "Breathe"), "sun.max", emphasis, [
                frame(0.78, scale: 0.97, opacity: 0.32), frame(1.62)
            ]),
            motion("arc", L("弧线飞越", "Arc Right"), "arrow.turn.up.right", path, [
                frame(1.45, x: 480, path: LayerPath(dx1: 110, dy1: -240, dx2: -110, dy2: -240))
            ]),
            motion("wave", L("波浪滑行", "Wave"), "water.waves", path, [
                frame(1.8, x: -560, path: LayerPath(dx1: -170, dy1: -340, dx2: 170, dy2: 340))
            ]),
            motion("loop", L("环绕归位", "Loop Back"), "arrow.triangle.2.circlepath", path, [
                frame(1, x: 385, curve: .easeIn, path: LayerPath(dx1: 0, dy1: -190, dx2: 0, dy2: -190)),
                frame(2, curve: .easeOut, path: LayerPath(dx1: 0, dy1: 190, dx2: 0, dy2: 190))
            ]),
            build("fadeOut", L("渐隐", "Fade Out"), "circle.righthalf.filled", .fade, 0.8, out: true),
            build("slideOut", L("向右滑出", "Slide Out"), "arrow.right", .slide, 0.55, out: true),
            build("zoomOut", L("缩小退场", "Zoom Out"), "arrow.down.right.and.arrow.up.left", .zoom, 0.45, out: true)
        ]
    }
}

/// 图示与实际播放共用图层姿态、曲线和节拍采样；本地单调时钟不改文稿播放头，也不启动音轨。
struct AnimationPreviewSample {
    private let layer: StageLayer
    private let beat: BeatMotion?
    let seconds: Double
    let bounds: CGRect
    let trace: [CGPoint]

    init(style: LayerAnimationStyle, parts: AnimationParts) {
        var symbol = StageLayer(kind: .text, name: "", transform: StageTransform(width: 220, height: 130))
        style.applyVisuals(to: &symbol, parts: parts, preview: true)
        layer = symbol
        let beatMotion = parts.beat ? style.beat : nil
        beat = beatMotion
        let last = symbol.keyframes.map(\.time).max() ?? 0
        let intro = symbol.entrance == .none ? 0 : symbol.motionDuration
        let span = symbol.duration > 0 ? symbol.duration : max(1.2, last + 0.25, intro + 0.45, beatMotion == nil ? 0 : 2)
        seconds = span
        var points = [CGPoint]()
        var extent = CGRect.null
        for index in 0...60 {
            let time = span * Double(index) / 60
            let pose = Self.sample(symbol, beat: beatMotion, at: time)
            points.append(CGPoint(x: pose.x, y: pose.y))
            let radius = hypot(pose.width, pose.height) / 2
            extent = extent.union(CGRect(x: pose.x - radius, y: pose.y - radius, width: 2 * radius, height: 2 * radius))
        }
        trace = points
        let width = max(650, extent.width + 80), height = max(365, extent.height + 65)
        bounds = CGRect(x: extent.midX - width / 2, y: extent.midY - height / 2, width: width, height: height)
    }

    private static func sample(_ layer: StageLayer, beat: BeatMotion?, at time: Double) -> StageTransform {
        let pose = layer.pose(at: time)
        guard let beat else { return pose }
        return beat.applied(to: pose, beat: time * beat.bpm / 60, beatsPerBar: beat.beatsPerBar)
    }

    func pose(at fraction: Double) -> StageTransform {
        Self.sample(layer, beat: beat, at: seconds * max(0, min(1, fraction)))
    }
}

private struct AnimationSwatch: View {
    let style: LayerAnimationStyle
    let parts: AnimationParts
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sample: AnimationPreviewSample?
    @State private var clock = TransitionPreviewClock()
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    private func refresh() {
        let next = AnimationPreviewSample(style: style, parts: parts)
        sample = next
        if reduceMotion || parts.isEmpty { clock.seek(0.5) }
        else { clock.play(at: now, duration: next.seconds, restart: true) }
    }

    private func symbol(_ sample: AnimationPreviewSample) -> some View {
        let pose = sample.pose(at: clock.progress)
        return Canvas { context, size in
            let scale = min(size.width / sample.bounds.width, size.height / sample.bounds.height)
            guard scale > 0, scale.isFinite else { return }
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -sample.bounds.midX, y: -sample.bounds.midY)
            var track = Path()
            track.addLines(sample.trace)
            context.stroke(track, with: .color(.white.opacity(0.48)),
                           style: StrokeStyle(lineWidth: 1.5 / scale, lineCap: .round, dash: [2 / scale, 5 / scale]))
            context.translateBy(x: pose.x, y: pose.y)
            context.rotate(by: .degrees(pose.rotation))
            context.scaleBy(x: pose.width / 220, y: pose.height / 130)
            context.opacity = pose.opacity
            let shape = Path(roundedRect: CGRect(x: -110, y: -65, width: 220, height: 130), cornerRadius: 28)
            context.fill(shape, with: .linearGradient(Gradient(colors: [Color(hex: "#59D3DE"), Color(hex: "#5285F2")]),
                                                       startPoint: CGPoint(x: -85, y: -65), endPoint: CGPoint(x: 90, y: 65)))
            var arrow = Path()
            arrow.move(to: CGPoint(x: -42, y: 0))
            arrow.addLine(to: CGPoint(x: 42, y: 0))
            arrow.move(to: CGPoint(x: 11, y: -30))
            arrow.addLine(to: CGPoint(x: 42, y: 0))
            arrow.addLine(to: CGPoint(x: 11, y: 30))
            context.stroke(arrow, with: .color(.white), style: StrokeStyle(lineWidth: 13, lineCap: .round, lineJoin: .round))
        }
        .background(Color(hex: "#162844"))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel(L("动画图示，静音预览", "Animated diagram, muted preview"))
    }

    var body: some View {
        VStack(spacing: 6) {
            if let sample {
                symbol(sample).frame(height: 150)
                HStack(spacing: 6) {
                    let playing = clock.start != nil
                    GlyphButton(icon: playing ? "pause.fill" : "play.fill",
                                hint: playing ? L("暂停预览", "Pause Preview") : L("播放预览", "Play Preview")) {
                        if playing { clock.seek(clock.progress) }
                        else { clock.play(at: now, duration: sample.seconds) }
                    }
                    GlyphButton(icon: "arrow.counterclockwise", hint: L("从头预览", "Replay Preview")) {
                        clock.play(at: now, duration: sample.seconds, restart: true)
                    }
                    Slider(value: Binding(get: { clock.progress }, set: { clock.seek($0) }), in: 0...1,
                           onEditingChanged: { if $0 { clock.seek(clock.progress) } })
                        .accessibilityLabel(L("动画进度", "Animation progress"))
                    Text(String(format: "%.2f / %.2f", sample.seconds * clock.progress, sample.seconds) + L(" 秒", " s"))
                        .monospacedDigit().font(.system(size: 11)).fixedSize()
                }.foregroundStyle(StudioStyle.muted)
            }
        }
        .onAppear { refresh() }
        .onChange(of: parts) { _, _ in refresh() }
        .onChange(of: reduceMotion) { _, disabled in if disabled { clock.seek(0.5) } }
        .task(id: clock.start) {
            guard let sample else { return }
            while clock.start != nil && !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 16_666_667) } catch { return }
                guard !Task.isCancelled else { return }
                clock.tick(at: now, duration: sample.seconds)
            }
        }
        .onDisappear { clock.seek(0) }
    }
}

private struct AnimationTargets: View {
    let plan: AnimationBatch
    @Binding var selected: Set<UUID>
    @State private var query = ""

    private struct Section: Identifiable {
        let group: AnimationBatch.Group
        let layers: [StageLayer]
        var id: UUID { group.id }
        var editable: Set<UUID> { Set(layers.filter(\.acceptsAnimationBrush).map(\.id)) }
    }

    private var visible: [Section] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return plan.groups.compactMap { group in
            let label = String(format: "%02d  ", group.number) + group.section + " " + group.page.name
            let match = search.isEmpty || label.localizedCaseInsensitiveContains(search)
            let layers = group.page.layers.reversed().filter {
                !$0.kind.isAudio && $0.kind != .game &&
                (match || $0.name.localizedCaseInsensitiveContains(search) || $0.kind.title.localizedCaseInsensitiveContains(search))
            }
            return layers.isEmpty ? nil : Section(group: group, layers: layers)
        }
    }

    private func pageHeader(_ section: Section) -> some View {
        let ids = section.editable
        let checked = selected.intersection(ids)
        let all = !ids.isEmpty && checked.count == ids.count
        let icon = all ? "checkmark.square.fill" : (checked.isEmpty ? "square" : "minus.square.fill")
        let group = section.group
        return Button {
            if all { selected.subtract(ids) }
            else { selected.formUnion(ids) }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: icon).foregroundStyle(checked.isEmpty ? StudioStyle.faint : StudioStyle.accent)
                Text(String(format: "%02d", group.number)).monospacedDigit().foregroundStyle(StudioStyle.muted)
                Text(group.page.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if group.id == plan.pageID {
                    Text(L("当前页", "Current")).font(.system(size: 11)).foregroundStyle(StudioStyle.accent)
                }
            }.padding(.horizontal, 10).frame(height: 31).background(StudioStyle.panel).contentShape(Rectangle())
        }
        .buttonStyle(.plain).studioRowHover(radius: 0).studioPointer(.pointingHand).disabled(ids.isEmpty)
        .help(group.section + "  /  " + group.page.name + "\n" + L("选择或取消本页匹配的图层", "Toggle matching layers on this slide"))
        .accessibilityValue(L("已选 \(checked.count) 层", "\(checked.count) layers selected"))
    }

    private func layerRow(_ layer: StageLayer) -> some View {
        let check = Binding<Bool>(get: { selected.contains(layer.id) }, set: { on in
            if on { selected.insert(layer.id) } else { selected.remove(layer.id) }
        })
        return Toggle(isOn: check) {
            HStack(spacing: 6) {
                Image(systemName: layer.kind.icon).foregroundStyle(StudioStyle.muted).frame(width: 16)
                Text(layer.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 3)
                if layer.locked { Image(systemName: "lock.fill").accessibilityLabel(L("已锁定", "Locked")) }
                if layer.hidden { Image(systemName: "eye.slash").accessibilityLabel(L("已隐藏", "Hidden")) }
                if layer.hasBrushAnimation {
                    Image(systemName: "diamond.fill").font(.system(size: 9)).foregroundStyle(StudioStyle.accent)
                        .accessibilityLabel(L("已有动画", "Animated"))
                }
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .toggleStyle(.checkbox).padding(.leading, 26).padding(.trailing, 12).frame(height: 29)
        .studioRowHover(radius: 0).disabled(!layer.acceptsAnimationBrush)
        .help([layer.name, layer.kind.title, layer.locked ? L("已锁定", "Locked") : nil,
               layer.hasBrushAnimation ? L("已有动画", "Animated") : nil].compactMap { $0 }.joined(separator: " · "))
    }

    var body: some View {
        let sections = visible
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    SectionHeader(name: L("应用到", "Apply To"), icon: "square.on.square")
                    Spacer()
                    Text(L("已选 \(selected.count) 层", "\(selected.count) selected")).foregroundStyle(StudioStyle.muted)
                }
                HStack(spacing: 4) {
                    TextField(L("搜索页码、页面、图层", "Find a slide or layer"), text: $query).textFieldStyle(FieldStyle())
                    if !query.isEmpty {
                        GlyphButton(icon: "xmark.circle.fill", hint: L("清空搜索", "Clear Search")) { query = "" }
                    }
                }
                HStack(spacing: 6) {
                    Button(L("原选区", "Selection")) { selected = plan.initialIDs; query = "" }
                        .disabled(plan.initialIDs.isEmpty)
                        .help(L("恢复打开面板前的图层选区", "Restore the canvas selection"))
                    Button(query.isEmpty ? L("全选", "All") : L("选中结果", "Add Matches")) {
                        for section in sections { selected.formUnion(section.editable) }
                    }.disabled(sections.isEmpty)
                    Button(L("清空", "Clear")) { selected.removeAll() }.disabled(selected.isEmpty)
                }.buttonStyle(StudioButtonStyle(compact: true))
            }.padding(14)
            Line()
            ScrollView {
                LazyVStack(spacing: 0) {
                    if sections.isEmpty {
                        Text(plan.groups.isEmpty
                             ? L("请先添加文字、图片或视频图层。", "Add a text, image or video layer first.")
                             : L("没有匹配的图层。", "No matching layers."))
                            .studioText().padding(18)
                    }
                    ForEach(sections) { section in
                        pageHeader(section)
                        ForEach(section.layers) { layer in layerRow(layer) }
                    }
                }
            }
        }
    }
}

struct AnimationPresetsSheet: View {
    @ObservedObject var model: EditorStore
    @Environment(\.dismiss) private var dismiss
    @State private var plan: AnimationBatch
    @State private var selected: Set<UUID>
    @State private var library: AnimationPresetLibrary
    @State private var builtIns: [StudioAnimationPreset]
    @State private var chosen: StudioAnimationPreset
    @State private var parts: AnimationParts
    @State private var previewID = 0
    @State private var presetName = ""
    @State private var naming = false
    @State private var deleting: NamedAnimationPreset?
    @State private var error: String?

    init(model: EditorStore, storage: AnimationPresetStorage = UserDefaults.standard) {
        self.model = model
        let plan = AnimationBatch(model)
        let options = StudioAnimationPreset.builtIns
        let chosen = model.animationBrush.flatMap { $0.document == model.documentID ? StudioAnimationPreset.brush($0) : nil } ?? options[0]
        _plan = State(initialValue: plan)
        _selected = State(initialValue: plan.initialIDs)
        _library = State(initialValue: AnimationPresetLibrary(storage: storage))
        _builtIns = State(initialValue: options)
        _chosen = State(initialValue: chosen)
        _parts = State(initialValue: chosen.parts)
    }

    private func select(_ item: StudioAnimationPreset) {
        chosen = item
        parts = item.parts
        previewID &+= 1
    }

    private func save() {
        guard plan.current(in: model), model.activeSheet == .motionPresets,
              model.canCopyAnimation, let layer = model.layer else { return }
        do { select(.saved(try library.save(presetName, style: LayerAnimationStyle(layer)))) }
        catch { self.error = error.localizedDescription }
    }

    private func remove(_ item: NamedAnimationPreset) {
        do {
            try library.delete(item.id)
            if chosen.id == .saved(item.id) { select(builtIns[0]) }
        } catch { self.error = error.localizedDescription }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(L("动画预设", "Animation Presets")).font(.system(size: 17, weight: .semibold))
            Spacer()
            if model.isAnimationBrushActive {
                Button(L("结束格式刷", "End Brush")) {
                    model.cancelAnimationBrush()
                    if chosen.id == .brush { select(builtIns[0]) }
                }.buttonStyle(StudioButtonStyle(compact: true))
            }
            Button {
                presetName = String((model.layer?.name ?? "").prefix(80))
                naming = true
            } label: {
                Label(L("将图层动画另存为预设…", "Save Layer Animation…"), systemImage: "bookmark")
            }.buttonStyle(StudioButtonStyle()).disabled(!model.canCopyAnimation || library.unreadable)
                .help(model.canCopyAnimation
                      ? L("保存画布所选图层「\(model.layer?.name ?? "")」的动画。", "Save the animation of “\(model.layer?.name ?? "")” on the canvas.")
                      : L("请先在画布选中一个带动画的未锁定图层。", "Select one unlocked animated layer on the canvas first."))
        }.padding(.horizontal, 18).frame(height: 56).background(StudioStyle.panel)
    }

    private func presetRow(_ item: StudioAnimationPreset, saved: NamedAnimationPreset? = nil) -> some View {
        let active = item.id == chosen.id
        return HStack(spacing: 2) {
            Button { select(item) } label: {
                HStack(spacing: 9) {
                    Image(systemName: item.icon).frame(width: 19).foregroundStyle(active ? StudioStyle.accent : StudioStyle.muted)
                    Text(item.title).fontWeight(active ? .semibold : .regular).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if active { Image(systemName: "checkmark").foregroundStyle(StudioStyle.accent) }
                }.padding(.horizontal, 8).frame(height: 32).contentShape(Rectangle())
            }.buttonStyle(.plain).studioPointer(.pointingHand)
                .accessibilityAddTraits(active ? [.isSelected] : [])
                .help(L("选择并预览「\(item.title)」", "Select and preview “\(item.title)”"))
            if let saved {
                GlyphButton(icon: "trash", hint: L("删除预设「\(saved.name)」", "Delete “\(saved.name)”")) {
                    deleting = saved
                }
            }
        }.background(active ? StudioStyle.accent.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .studioRowHover()
    }

    private func groupName(_ label: String) -> some View {
        Text(label).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(StudioStyle.muted)
            .padding(.leading, 8).padding(.top, 10).padding(.bottom, 3)
    }

    private var libraryList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if model.isAnimationBrushActive, let brush = model.animationBrush {
                    let item = StudioAnimationPreset.brush(brush)
                    groupName(item.section)
                    presetRow(item)
                }
                if library.unreadable {
                    Text(L("无法读取本机预设，原数据已保留。", "Couldn’t read local presets. Saved data is intact."))
                        .foregroundStyle(StudioStyle.danger).padding(8).fixedSize(horizontal: false, vertical: true)
                }
                if !library.entries.isEmpty {
                    groupName(L("我的预设 · 本机", "On This Mac"))
                    ForEach(library.entries) { item in presetRow(.saved(item), saved: item) }
                }
                ForEach(builtIns.indices, id: \.self) { i in
                    let item = builtIns[i]
                    if i == 0 || item.section != builtIns[i - 1].section { groupName(item.section) }
                    presetRow(item)
                }
            }.padding(.horizontal, 10).padding(.bottom, 14)
        }
    }

    private func part(_ text: String, _ detail: String, _ binding: Binding<Bool>) -> some View {
        Toggle(isOn: binding) {
            HStack {
                Text(text)
                Spacer()
                Text(detail).foregroundStyle(StudioStyle.muted).lineLimit(1).truncationMode(.middle)
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.toggleStyle(.checkbox).frame(height: 24).padding(.horizontal, 4).studioRowHover()
    }

    private var settings: some View {
        let style = chosen.style
        let seconds = String(format: "%.2f", style.motionDuration) + L(" 秒", " s")
        let end = style.duration == 0 ? L("直到离页", "Until Slide Ends") : String(format: "%.2f", style.duration) + L(" 秒", " s")
        let clear = L("清除", "Clear")
        return ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                Text(chosen.title).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    .help(chosen.title)
                AnimationSwatch(style: style, parts: parts).id(previewID)
                if parts.beat, let beat = style.beat {
                    let bpm = String(format: "%.1f", beat.bpm)
                    Text(L("静音图示 · 从首拍开始，按 \(bpm) BPM、每小节 \(beat.beatsPerBar) 拍示意。",
                           "Muted diagram from beat one · \(bpm) BPM · \(beat.beatsPerBar) beats per bar.")).studioText()
                } else {
                    Text(L("静音图示 · 从触发时刻开始。", "Muted diagram from the moment of triggering.")).studioText()
                }
                Line().padding(.vertical, 4)
                HStack {
                    Text(L("替换的属性", "Properties to Replace")).fontWeight(.semibold)
                    Spacer()
                    Button(L("恢复推荐", "Reset")) { parts = chosen.parts }
                        .buttonStyle(.link).disabled(parts == chosen.parts)
                }.padding(.horizontal, 4)
                part(L("进场", "Build In"), style.entrance == .none ? clear : style.entrance.title + " · " + seconds, $parts.entrance)
                part(L("退场", "Build Out"), style.exit == .none ? clear : style.exit.title + " · " + seconds, $parts.exit)
                part(L("图层时长", "Layer Duration"), end, $parts.duration)
                part(L("关键帧与路径", "Keyframes & Paths"),
                     style.frames.isEmpty ? clear : L("\(style.frames.count) 帧", "\(style.frames.count) \(style.frames.count == 1 ? "keyframe" : "keyframes")"), $parts.frames)
                part(L("触发器", "Trigger"), style.trigger?.kind.title ?? clear, $parts.trigger)
                part(L("音乐驱动", "Beat Motion"), style.beat?.effect.title ?? clear, $parts.beat)
                Text(L("进退场共用时长。保留图层内容、原点和开始时间。", "Builds share one duration. Content, origin and start time stay unchanged."))
                    .studioText().padding(.horizontal, 4)
            }.padding(16)
        }
    }

    private func feedback(_ changes: AnimationBatch.Changes) -> String {
        if !plan.current(in: model) {
            return L("文稿已变更，请重新打开动画预设。", "The document changed. Reopen Animation Presets.")
        }
        if parts.isEmpty { return L("请勾选要替换的属性。", "Select the properties to replace.") }
        if selected.isEmpty { return L("请勾选目标图层，或将预设载入格式刷。", "Choose target layers or load the brush.") }
        var lines = [String]()
        if changes.incompatible > 0 {
            lines.append(L("将跳过 \(changes.incompatible) 层不支持的触发或节拍属性。", "Skipping unsupported trigger or beat properties on \(changes.incompatible) \(changes.incompatible == 1 ? "layer" : "layers")."))
        }
        if changes.clipped > 0 {
            lines.append(L("\(changes.clipped) 层缺少退场时间或有关键帧超出时长。", "Check the end time or keyframe range on \(changes.clipped) \(changes.clipped == 1 ? "layer" : "layers")."))
        }
        if !lines.isEmpty { return lines.joined(separator: " ") }
        if changes.count == 0 { return L("所选图层的动画无需更改。", "No animation changes in this selection.") }
        return L("将更新 \(changes.pageCount) 页，可按 ⌘Z 一次撤销。", "Updates \(changes.pageCount) \(changes.pageCount == 1 ? "slide" : "slides"). Undo the batch with ⌘Z.")
    }

    private var footer: some View {
        let changes = plan.changes(chosen.style, parts: parts, ids: selected)
        let stale = !plan.current(in: model)
        let warning = stale || changes.incompatible > 0 || changes.clipped > 0
        let count = changes.count
        return HStack(spacing: 10) {
            Text(feedback(changes)).foregroundStyle(warning ? StudioStyle.amber : StudioStyle.muted)
                .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 2)
            Button {
                guard plan.current(in: model), model.activeSheet == .motionPresets else { return }
                model.loadAnimationBrush(name: chosen.title, style: chosen.style, parts: parts)
                dismiss()
            } label: {
                Label(L("载入格式刷", "Load Brush"), systemImage: "paintbrush.pointed")
            }.buttonStyle(StudioButtonStyle()).disabled(stale || parts.isEmpty)
                .help(L("退出面板，选择任意页的图层后粘贴动画。", "Close this panel, select layers on any slide, then paste the animation."))
            Button(L("取消", "Cancel")) { dismiss() }
                .buttonStyle(StudioButtonStyle()).keyboardShortcut(.cancelAction)
            Button(L("应用到 \(count) 层", "Apply to \(count) \(count == 1 ? "Layer" : "Layers")")) {
                if plan.apply(to: model, style: chosen.style, parts: parts, ids: selected) > 0 { dismiss() }
            }.buttonStyle(StudioButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                .disabled(stale || count == 0)
        }.padding(.horizontal, 18).frame(minHeight: 60).background(StudioStyle.panel)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Line()
            HStack(spacing: 0) {
                libraryList.frame(width: 224)
                Line(vertical: true)
                settings.frame(width: 365)
                Line(vertical: true)
                AnimationTargets(plan: plan, selected: $selected)
            }
            Line()
            footer
        }
        .studioSheetSize(width: 918, height: 650).font(.system(size: 12.5)).controlSize(.small)
        .alert(L("保存图层动画", "Save Layer Animation"), isPresented: $naming) {
            TextField(L("预设名称", "Preset name"), text: $presetName)
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("保存", "Save")) { save() }.disabled(presetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            Text(L("保存「\(model.layer?.name ?? "")」的动画到本机。不会保存文字、图片或视频。",
                   "Save the animation of “\(model.layer?.name ?? "")” on this Mac. Text, images and video are excluded."))
        }
        .alert(L("删除本机预设？", "Delete Local Preset?"),
               isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("删除", "Delete"), role: .destructive) { remove(item) }
        } message: { item in
            Text(L("删除「\(item.name)」不会影响已应用的动画。", "Deleting “\(item.name)” leaves applied animations intact."))
        }
        .alert(L("无法更新预设", "Couldn’t Update Presets"),
               isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(L("好", "OK"), role: .cancel) {}
        } message: { Text(error ?? "") }
    }
}
