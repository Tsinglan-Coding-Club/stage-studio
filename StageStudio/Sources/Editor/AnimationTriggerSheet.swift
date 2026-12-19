import AppKit
import SwiftUI

/// 一页共用一个草稿。切换目标时保留其他层的编辑，确认时只写两个动画字段。
struct AnimationTriggerDraft {
    let documentID: UUID
    let original: StagePage
    private(set) var page: StagePage
    var selectedID: UUID?

    init(model: EditorStore) {
        documentID = model.documentID
        original = model.page
        page = model.page
        let choices = model.page.layers.filter { $0.supportsAnimationTriggers && !$0.locked }
        selectedID = choices.first(where: { $0.id == model.layerID })?.id
            ?? choices.last(where: { !$0.hidden })?.id ?? choices.last?.id
    }

    var selected: StageLayer? { page.layers.first { $0.id == selectedID } }

    var changes: [Int] {
        page.layers.indices.filter { i in
            let before = original.layers[i], after = page.layers[i]
            return before.animationTrigger != after.animationTrigger || before.beatMotion != after.beatMotion
        }
    }

    mutating func edit(_ id: UUID, _ change: (inout AnimationTrigger?, inout BeatMotion?) -> Void) {
        guard let i = page.layers.firstIndex(where: { $0.id == id }),
              !page.layers[i].locked, page.layers[i].supportsAnimationTriggers else { return }
        var trigger = page.layers[i].animationTrigger, motion = page.layers[i].beatMotion
        change(&trigger, &motion)
        if trigger?.kind == .timeline { trigger = nil }
        guard trigger != page.layers[i].animationTrigger || motion != page.layers[i].beatMotion else { return }
        page.layers[i].animationTrigger = trigger
        page.layers[i].beatMotion = motion
    }

    func unavailableLayer() -> StageLayer? {
        for index in changes {
            let layer = page.layers[index]
            if let trigger = layer.animationTrigger, !trigger.compatible(with: page) { return layer }
            if let motion = layer.beatMotion, !motion.valid || page.musicLayer == nil { return layer }
        }
        return nil
    }

    @discardableResult func apply(to model: EditorStore) -> Bool {
        guard model.documentID == documentID, model.page == original, model.activeSheet == .animationTrigger,
              model.player == nil, unavailableLayer() == nil else { return false }
        let indices = changes
        guard !indices.isEmpty else { return true }
        model.updatePage(L("编辑触发器与音乐动画", "Edit Triggers and Beat Motion")) { slide in
            for i in indices where slide.layers.indices.contains(i) && !slide.layers[i].locked {
                slide.layers[i].animationTrigger = page.layers[i].animationTrigger
                slide.layers[i].beatMotion = page.layers[i].beatMotion
            }
        }
        return true
    }
}

struct AnimationTriggerSheet: View {
    @ObservedObject var model: EditorStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: AnimationTriggerDraft
    @State private var stale = false
    @State private var analyzing = false
    @State private var grid: AnimationBeatGrid

    init(model: EditorStore) {
        self.model = model
        _draft = State(initialValue: AnimationTriggerDraft(model: model))
        _grid = State(initialValue: AnimationBeatGrid(page: model.page))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Line()
            if let layer = draft.selected {
                HStack(alignment: .top, spacing: 0) {
                    ScrollView {
                        AnimationTriggerControls(page: draft.page, layer: layer, grid: grid,
                            url: draft.page.musicLayer?.assetID.flatMap(model.assets.url),
                            musicDuration: model.assets.musicDuration(on: draft.page),
                            analyzing: $analyzing,
                            change: { body in draft.edit(layer.id, body) })
                            .id(layer.id)
                    }.frame(width: 448).background(StudioStyle.surface)
                    Line(vertical: true)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 15) {
                            TriggerPreviewPane(assets: model.assets, page: model.project.resolvedPage(draft.page),
                                               layer: layer, grid: grid, analyzing: analyzing)
                                .id(layer.id)
                            Line()
                            layerList
                        }.padding(18)
                    }
                }
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        Image(systemName: "square.3.layers.3d").font(.system(size: 34)).foregroundStyle(StudioStyle.faint)
                        Text(L("本页没有可编辑的视觉图层", "No editable visual layers on this slide")).font(.headline)
                        Text(L("请先添加文字、图片或游戏，或解锁需要编辑的图层。",
                               "Add text, an image or a game, or unlock a layer to edit it.")).studioText()
                    }.padding(48).frame(maxWidth: .infinity)
                }
            }
            Line()
            footer
        }.background(StudioStyle.panel).studioSheetSize(width: 914, height: 644)
    }

    private var header: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("触发器与音乐动画", "Triggers & Beat Motion")).font(.system(size: 17, weight: .semibold))
                Text(draft.page.name).lineLimit(1).truncationMode(.middle).foregroundStyle(StudioStyle.muted)
            }
            Spacer()
            if draft.selected != nil {
                Picker(L("图层", "Layer"), selection: $draft.selectedID) {
                    ForEach(draft.page.layers.reversed().filter { $0.supportsAnimationTriggers && !$0.locked }) { layer in
                        Text(layer.name).lineLimit(1).tag(Optional(layer.id))
                    }
                }.frame(width: 330).help(L("切换图层会保留本页草稿。", "Switch layers without losing changes on this slide."))
            }
        }.padding(.horizontal, 20).frame(height: 68)
    }

    private var layerList: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(name: L("本页图层", "Slide Layers"), icon: "square.3.layers.3d")
            ForEach(draft.page.layers.reversed().filter(\.supportsAnimationTriggers)) { layer in
                Button {
                    draft.selectedID = layer.id
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: layer.kind.icon).frame(width: 18)
                        Text(layer.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        if layer.hidden { Image(systemName: "eye.slash").accessibilityLabel(L("已隐藏", "Hidden")) }
                        if layer.locked { Image(systemName: "lock").accessibilityLabel(L("已锁定", "Locked")) }
                        if layer.beatMotion != nil { Image(systemName: "waveform").accessibilityLabel(L("音乐驱动", "Beat motion")) }
                        Text(triggerSummary(layer)).foregroundStyle(StudioStyle.muted).lineLimit(1).layoutPriority(1)
                    }.font(.system(size: 12)).padding(.horizontal, 10).frame(height: 30)
                        .background(draft.selectedID == layer.id ? StudioStyle.accent.opacity(0.12) : StudioStyle.surface,
                                    in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(layer.locked).studioRowHover()
                    .help(layer.locked ? L("请先在图层列表解锁。", "Unlock this layer in the layer list first.") : layer.name)
            }
        }
    }

    private func triggerSummary(_ layer: StageLayer) -> String {
        guard let trigger = layer.animationTrigger else { return AnimationTrigger.Kind.timeline.title }
        switch trigger.kind {
        case .manual: return L("动作 \(trigger.step)", "Action \(trigger.step)")
        case .music: return "♪  " + studioTime(trigger.musicTime)
        default: return trigger.kind.title
        }
    }

    private var footer: some View {
        let invalid = draft.unavailableLayer()
        return HStack(spacing: 10) {
            if stale {
                Text(L("页面已更改，请关闭后重新打开。", "This slide changed. Close and reopen the panel.")).foregroundStyle(StudioStyle.danger)
            } else if let invalid {
                Button { draft.selectedID = invalid.id } label: {
                    Label(L("检查“\(invalid.name)”的触发来源", "Check the source for “\(invalid.name)”"), systemImage: "exclamationmark.triangle")
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(StudioStyle.amber).contentShape(Rectangle())
                }.buttonStyle(.plain)
            } else {
                Text(L("已修改 \(draft.changes.count) 个图层，可一次撤销。", "Layers changed · \(draft.changes.count)    Undo together with ⌘Z.")).studioText()
            }
            Spacer()
            Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(StudioButtonStyle())
            Button(L("完成", "Done")) {
                if draft.apply(to: model) { dismiss() } else { stale = true }
            }.keyboardShortcut(.defaultAction).buttonStyle(StudioButtonStyle(primary: true)).disabled(invalid != nil || stale)
        }.padding(.horizontal, 20).frame(height: 58)
    }
}

private struct AnimationTriggerControls: View {
    let page: StagePage
    let layer: StageLayer
    let grid: AnimationBeatGrid
    let url: URL?
    let musicDuration: Double?
    @Binding var analyzing: Bool
    let change: ((inout AnimationTrigger?, inout BeatMotion?) -> Void) -> Void

    private var trigger: AnimationTrigger { layer.animationTrigger ?? AnimationTrigger() }
    private var motion: BeatMotion { layer.beatMotion ?? BeatMotion() }
    private var events: [GameSlot] {
        guard let game = page.game else { return [] }
        return GameRegistry.standard.module(game.typeID)?.events ?? []
    }
    private var selectableEvents: [GameSlot] { events.filter { $0.id != "press" } }
    private var cues: [StageCue] { page.stageCues ?? [] }
    private var canFilterPlayer: Bool {
        if trigger.kind == .clap { return true }
        guard trigger.kind == .gameEvent else { return false }
        return grid.gameMeter == nil || !["unison", "unstarted", "start"].contains(trigger.event)
    }

    private func triggerValue<T>(_ path: WritableKeyPath<AnimationTrigger, T>) -> Binding<T> {
        Binding(get: { trigger[keyPath: path] }, set: { value in
            change { saved, _ in
                var updated = saved ?? AnimationTrigger()
                updated[keyPath: path] = value
                saved = updated
            }
        })
    }

    private func beatValue<T>(_ path: WritableKeyPath<BeatMotion, T>) -> Binding<T> {
        Binding(get: { motion[keyPath: path] }, set: { value in
            change { _, saved in saved?[keyPath: path] = value }
        })
    }

    private func available(_ kind: AnimationTrigger.Kind) -> Bool {
        switch kind {
        case .timeline, .manual: return true
        case .music: return page.musicLayer != nil
        case .clap: return events.contains { $0.id == "press" }
        case .gameEvent: return !selectableEvents.isEmpty
        case .stageCue: return !cues.isEmpty
        }
    }

    private var kindSelection: Binding<AnimationTrigger.Kind> {
        Binding(get: { trigger.kind }, set: { kind in
            guard available(kind) else { return }
            change { saved, _ in
                var updated = AnimationTrigger(kind: kind)
                if kind != .timeline { updated.delay = saved?.delay ?? 0 }
                switch kind {
                case .music: updated.musicTime = page.musicLayer?.trimStart ?? 0
                case .stageCue: updated.cueID = cues.first?.id
                case .gameEvent: updated.event = selectableEvents.first(where: { $0.id == "hit" })?.id ?? selectableEvents.first?.id ?? ""
                default: break
                }
                saved = updated
            }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InspectorBlock(L("动画起点", "Start Animation")) {
                Picker(L("触发方式", "Trigger"), selection: kindSelection) {
                    ForEach(AnimationTrigger.Kind.allCases, id: \.self) { kind in
                        Text(kind.title).tag(kind).disabled(!available(kind))
                    }
                }
                triggerOptions
                if trigger.kind != .timeline {
                    NumericBox(label: L("触发后延迟", "Delay"), value: triggerValue(\.delay), range: 0...86_400, suffix: L("秒", "s"), digits: 3)
                    Text(L("等待触发时图层隐藏。触发后从头播放，保留关键帧、时长和退场。切回时间轴可恢复原起点。",
                           "The layer stays hidden until triggered. Playback keeps its keyframes, duration and exit. Timeline restores the original start.")).studioText()
                }
                if trigger.kind.repeats {
                    Picker(L("再次触发", "Repeat"), selection: triggerValue(\.retrigger)) {
                        ForEach(AnimationTrigger.Retrigger.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                }
                if layer.hidden {
                    warning(L("图层已隐藏。请先在图层列表中显示它。", "This layer is hidden. Show it in the layer list first."))
                }
                if let message = layer.animationTriggerWarning(on: page, musicDuration: musicDuration) { warning(message) }
            }
            InspectorBlock(L("音乐驱动动画", "Beat Motion")) {
                Toggle(L("跟随主轨拍点", "Animate to the Main Track"), isOn: Binding(
                    get: { layer.beatMotion != nil },
                    set: { enabled in change { _, value in value = enabled ? BeatMotion() : nil } }
                )).disabled(page.musicLayer == nil && layer.beatMotion == nil)
                if layer.beatMotion != nil {
                    beatOptions
                } else if page.musicLayer == nil {
                    Text(L("先在本页添加音乐，或显示已隐藏的主轨。", "Add music to this slide or show the hidden main track first.")).studioText()
                } else {
                    Text(L("音乐播放时，按拍点叠加缩放、跳动、摇摆或透明度变化。", "Add a pulse, bounce, sway or opacity change on each beat.")).studioText()
                }
            }
            Button(L("恢复时间轴并移除音乐动画", "Reset to Timeline & Remove Beat Motion")) {
                change { saved, motion in saved = nil; motion = nil }
            }.buttonStyle(StudioButtonStyle(compact: true)).disabled(layer.beatMotion == nil && layer.animationTrigger == nil)
                .padding(16)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var triggerOptions: some View {
        switch trigger.kind {
        case .timeline:
            Text(L("按时间轴在 \(studioTime(layer.start)) 进入。更改开始时间请回到图层时间轴。",
                   "Starts at \(studioTime(layer.start)). Adjust the start on the layer timeline.")).studioText()
            if page.game == nil {
                Text(L("拍掌和游戏事件可在游戏页使用。", "Clap input and game events are available on game slides.")).studioText()
            }
            if cues.isEmpty {
                Text(L("添加舞台提示后，可按提示时间触发。", "Add a stage cue to trigger an animation at its scheduled time.")).studioText()
            }
        case .manual:
            HStack {
                NumericBox(label: L("动作编号", "Action Number"),
                           value: Binding(get: { Double(trigger.step) }, set: { triggerValue(\.step).wrappedValue = Int($0.rounded()) }),
                           range: 1...9999, digits: 0)
                Stepper(L("调整动作编号", "Adjust Action Number"), value: triggerValue(\.step), in: 1...9999).labelsHidden()
            }
            Text(L("在控制台点“下一动作”或按 N。按编号从小到大执行，相同编号同时开始，翻页独立操作。",
                   "Click Next Action or press N in the console. Numbers run in order. Matching numbers start together. Slide navigation stays separate.")).studioText()
        case .music:
            NumericBox(label: L("原曲位置", "Track Position"), value: triggerValue(\.musicTime), range: 0...86_400, suffix: L("秒", "s"), digits: 3)
            Text(L("按原曲秒数定位，主轨循环时可再次触发。", "Use seconds in the source file. A loop can trigger the animation again.")).studioText()
        case .clap:
            Text(L("一次有效拍掌触发一次，无需命中音符。", "Each clap input can trigger the layer, even when it misses a note.")).studioText()
        case .gameEvent:
            Picker(L("事件", "Event"), selection: Binding(get: { trigger.event }, set: { event in
                change { saved, _ in saved?.event = event; saved?.player = nil }
            })) {
                if !selectableEvents.contains(where: { $0.id == trigger.event }) {
                    Text(L("事件不可用", "Event Unavailable")).tag(trigger.event)
                }
                ForEach(selectableEvents) { event in Text(event.name).tag(event.id) }
            }
        case .stageCue:
            Picker(L("舞台提示", "Stage Cue"), selection: triggerValue(\.cueID)) {
                if !cues.contains(where: { $0.id == trigger.cueID }) {
                    Text(L("提示已移除", "Cue Removed")).tag(trigger.cueID)
                }
                ForEach(cues) { cue in
                    Text(studioTime(cue.time) + "  " + String(cue.text.prefix(48))).lineLimit(1).tag(Optional(cue.id))
                }
            }
            Text(L("到达提示时间时触发，提前提醒不会启动动画。", "Starts at the scheduled cue time. The advance warning has no effect.")).studioText()
        }
        if canFilterPlayer {
            Picker(L("玩家", "Player"), selection: triggerValue(\.player)) {
                Text(L("任意玩家", "Any Player")).tag(Int?.none)
                ForEach(0..<(grid.gamePlayerCount ?? 3), id: \.self) { i in
                    Text(["A", "B", "C"][i]).tag(Optional(i))
                }
            }.pickerStyle(.segmented)
        }
    }

    @ViewBuilder private var beatOptions: some View {
        Picker(L("效果", "Effect"), selection: beatValue(\.effect)) {
            ForEach(BeatMotion.Effect.allCases, id: \.self) { effect in Text(effect.title).tag(effect) }
        }.pickerStyle(.segmented)
        Picker(L("拍点", "Timing"), selection: beatValue(\.interval)) {
            ForEach(BeatMotion.Interval.allCases, id: \.self) { interval in Text(interval.title).tag(interval) }
        }
        HStack {
            Slider(value: beatValue(\.strength).roundedForSlider(100), in: 0...1) { Text(L("力度", "Strength")) }
            Text("\(Int((motion.strength * 100).rounded()))%").monospacedDigit().frame(width: 44, alignment: .trailing)
        }
        Toggle(L("突出每小节第一拍", "Emphasize Downbeats"), isOn: beatValue(\.accent))
            .disabled(motion.interval == .downbeat)
        if let track = page.musicLayer {
            Label(track.name, systemImage: "music.note").lineLimit(1).truncationMode(.middle).font(.system(size: 12, weight: .medium))
        }
        if let map = grid.tempoMap, let meter = grid.gameMeter {
            Text(L("跟随游戏速度图 · \(meter)/4 · 首拍 \(studioTime(map.firstBeat)) · \(map.points.count) 段速度",
                   "Game tempo map · \(meter)/4 · First beat \(studioTime(map.firstBeat)) · Tempo segments \(map.points.count)")).studioText()
        } else {
            ordinaryTempo
        }
    }

    @ViewBuilder private var ordinaryTempo: some View {
        Stepper(L("每小节 \(motion.beatsPerBar) 拍", "Beats per Bar · \(motion.beatsPerBar)"),
                value: beatValue(\.beatsPerBar), in: 1...32)
        if grid.trackBPM != nil || grid.trackFirstBeat != nil {
            Toggle(L("使用主轨已保存的速度与首拍", "Use Track Tempo and First Beat"), isOn: Binding(
                get: { motion.followTrack }, set: { follow in
                    change { _, value in
                        value?.followTrack = follow
                        if !follow {
                            if let bpm = grid.trackBPM { value?.bpm = bpm }
                            if let first = grid.trackFirstBeat { value?.firstBeat = first }
                        }
                    }
                }
            ))
        }
        HStack {
            if motion.followTrack, let bpm = grid.trackBPM {
                Text(String(format: "%.2f BPM", bpm)).monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
            } else {
                NumericBox(label: "BPM", value: beatValue(\.bpm), range: 1...1000, digits: 3)
            }
            if motion.followTrack, let first = grid.trackFirstBeat {
                Text(L("首拍 ", "First beat ") + studioTime(first)).monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
            } else {
                NumericBox(label: L("首拍", "First Beat"), value: beatValue(\.firstBeat), range: 0...86_400, suffix: L("秒", "s"), digits: 3)
            }
        }
        Text(L("首拍相对原曲文件。这里的修改和分析结果仅应用于当前图层。",
               "First beat is measured from the start of the file. Changes and analysis results here affect this layer only.")).studioText()
        if let url {
            Button(L("自动分析节拍…", "Analyze Beats…")) { analyzing = true }
                .buttonStyle(StudioButtonStyle(compact: true))
                .sheet(isPresented: $analyzing) {
                    BeatAnalysisPanel(url: url, trackName: page.musicLayer?.name) { bpm, first in
                        guard (1...1000).contains(bpm), (0...86_400).contains(first) else { return }
                        change { _, value in
                            value?.bpm = bpm
                            value?.firstBeat = first
                            value?.followTrack = false
                        }
                    }
                }
        }
    }

    private func warning(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle").font(.system(size: 12))
            .foregroundStyle(StudioStyle.amber).fixedSize(horizontal: false, vertical: true)
    }
}

/// 仅使用静帧素材和独立的单调时钟。不会打开音频设备、派发真实拍掌或移动文稿播放头。
private struct TriggerPreviewPane: View {
    let assets: StudioAssets
    let page: StagePage
    let layer: StageLayer
    let grid: AnimationBeatGrid
    let analyzing: Bool
    @State private var seed: RenderFrame?
    @State private var clock = AnimationTriggerState()
    @State private var time = 0.0
    @State private var duration: Double?
    @State private var anchor: Double?

    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private var trigger: AnimationTrigger { layer.animationTrigger ?? AnimationTrigger() }
    private var source: Double? {
        AnimationTriggerState.previewPosition(on: page, at: time, musicDuration: duration)
    }
    private var cueTime: Double? { page.stageCues?.first(where: { $0.id == trigger.cueID })?.time }
    private var firstBeat: Double? {
        guard let motion = layer.beatMotion else { return nil }
        if let map = grid.tempoMap { return map.firstBeat }
        return motion.followTrack ? grid.trackFirstBeat ?? motion.firstBeat : motion.firstBeat
    }
    private func pageTime(for marker: Double) -> Double {
        guard let track = page.musicLayer else { return 0 }
        return track.start + max(0, marker - track.trimStart)
    }
    private var focusTime: Double? {
        switch trigger.kind {
        case .timeline: return layer.start
        case .stageCue: return cueTime
        case .music: return pageTime(for: trigger.musicTime)
        default: return nil
        }
    }
    private var limit: Double {
        let start = (focusTime ?? 0) + trigger.delay
        let end = start + max(layer.duration, layer.keyframes.map(\.time).max() ?? 0, 5)
        let main = (page.musicLayer?.start ?? 0) + (duration ?? 0)
        let downbeat = firstBeat.map(pageTime(for:)) ?? 0
        return max(15, main, end + 2, downbeat + 8, (page.stageCues?.last?.time ?? 0) + 5)
    }
    private var seeking: Binding<Double> {
        Binding(get: { time }, set: { seek($0, reset: $0 < time) })
    }

    private func update(to seconds: Double) {
        time = min(limit, max(0, seconds))
        clock.updatePreview(page: page, time: time, musicDuration: duration)
        if time >= limit { anchor = nil }
    }

    private func seek(_ seconds: Double, reset: Bool) {
        anchor = nil
        if reset {
            clock.reset(for: page, musicDuration: duration)
            update(to: 0)
        }
        update(to: seconds)
    }

    private func play() {
        if time >= limit { seek(0, reset: true) }
        anchor = now - time
    }

    private func simulate() {
        if time >= limit { seek(0, reset: true) }
        let name = trigger.kind == .clap ? "press" : trigger.event
        let input = GameSignal(name: name, time: time, player: trigger.player ?? 0)
        clock.receive(input, on: page, at: time)
        if anchor == nil { play() }
    }

    private var frame: RenderFrame? {
        guard var frame = seed else { return nil }
        frame.page = clock.rendered(page, at: time)
        frame.time = time
        frame.editing = false
        return frame
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionHeader(name: L("静音预览", "Silent Preview"), icon: "speaker.slash")
                Spacer()
                if let source {
                    Text("♪  " + studioTime(source)).monospacedDigit().foregroundStyle(StudioStyle.muted)
                        .help(L("音乐文件中的实际位置", "Position in the source track"))
                }
            }
            Color.black.aspectRatio(3.2, contentMode: .fit)
                .overlay { if let frame { TriggerStageMonitor(frame: frame) } }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("静音舞台动画预览", "Silent stage animation preview"))
            HStack(spacing: 5) {
                GlyphButton(icon: anchor == nil ? "play.fill" : "pause.fill",
                            hint: anchor == nil ? L("播放动画", "Play Animation") : L("暂停动画", "Pause Animation")) {
                    if anchor == nil { play() } else { anchor = nil }
                }
                GlyphButton(icon: "backward.end.fill", hint: L("回到开头并重置触发器", "Rewind and reset triggers")) {
                    seek(0, reset: true)
                }
                Slider(value: seeking, in: 0...limit, onEditingChanged: { if $0 { anchor = nil } })
                    .accessibilityLabel(L("预览进度", "Preview position"))
                NumericBox(label: L("页", "Slide"), value: seeking, range: 0...limit, suffix: L("秒", "s"), digits: 3)
                    .frame(width: 121)
            }
            simulationButtons
            Text(L("视频和游戏使用静帧。向后定位会重置模拟输入。", "Video and game content use stills. Seeking back clears simulated inputs.")).studioText()
        }
        .onAppear {
            seed = assets.editFrame(page)
            duration = assets.musicDuration(on: page)
            seek(0, reset: true)
        }
        .onChange(of: layer.animationTrigger) { _, _ in seek(time, reset: true) }
        .onChange(of: layer.beatMotion != nil) { _, _ in seek(time, reset: true) }
        .onChange(of: analyzing) { _, open in if open { anchor = nil } }
        .onDisappear { anchor = nil }
        .task(id: anchor) {
            guard let start = anchor else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 33_333_333) } catch { return }
                guard !Task.isCancelled, anchor == start else { return }
                update(to: now - start)
            }
        }
    }

    @ViewBuilder private var simulationButtons: some View {
        HStack(spacing: 8) {
            if let step = clock.nextStep(on: page) {
                Button(L("下一动作 · \(step)", "Next Action · \(step)")) {
                    if time >= limit { seek(0, reset: true) }
                    if clock.advance(on: page, at: time), anchor == nil { play() }
                }.buttonStyle(StudioButtonStyle(primary: true, compact: true))
                    .help(L("只触发当前编号的一组图层。", "Trigger the layers with this action number."))
            }
            if trigger.kind == .clap || trigger.kind == .gameEvent {
                Button(trigger.kind == .clap ? L("模拟拍掌", "Simulate Clap") : L("模拟事件", "Simulate Event")) {
                    simulate()
                }.buttonStyle(StudioButtonStyle(compact: true))
                    .help(L("仅向预览发送选中的事件。", "Send the selected event to the preview only."))
            } else if let focusTime, focusTime > 0 {
                Button(L("定位触发点", "Go to Trigger")) { seek(focusTime, reset: focusTime < time) }
                    .buttonStyle(StudioButtonStyle(compact: true))
            }
            if let firstBeat {
                Button(L("定位首拍", "First Beat")) {
                    let position = pageTime(for: firstBeat)
                    seek(position, reset: position < time)
                }.buttonStyle(StudioButtonStyle(compact: true))
            }
        }
    }
}

private struct TriggerStageMonitor: NSViewRepresentable {
    let frame: RenderFrame

    final class Surface: NSView {
        var frameToDraw: RenderFrame?
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            guard let frameToDraw, let context = NSGraphicsContext.current?.cgContext else { return }
            StageRenderer.draw(frameToDraw, in: context, size: bounds.size)
        }
    }
    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) {
        view.frameToDraw = frame
        view.needsDisplay = true
    }
}
