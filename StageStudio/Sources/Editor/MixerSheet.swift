import AppKit
import AVFoundation
import SwiftUI

/// 草稿与撤销历史只保存可编辑的值，计时、电平和播放设备不随操作回滚。
struct MixerTrackSettings: Identifiable, Equatable {
    var id: UUID
    var name: String
    var kind: LayerKind
    var volume: Double
    var mix: ChannelMix
    var locked: Bool
    var hidden: Bool

    init(_ layer: StageLayer) {
        id = layer.id
        name = layer.name
        kind = layer.kind
        volume = layer.volume
        mix = layer.mix ?? ChannelMix()
        locked = layer.locked
        hidden = layer.hidden
    }
}

struct MixerSettings: Equatable {
    var master: Double
    var tracks: [MixerTrackSettings]
    init(_ page: StagePage) {
        master = page.mixVolume ?? 1
        tracks = page.layers.filter { $0.kind.isMedia }.map(MixerTrackSettings.init)
    }

    /// 仅写入混音差异，避免给未改动的旧稿补写可选默认值。
    func write(to page: inout StagePage) {
        if (page.mixVolume ?? 1) != master { page.mixVolume = master == 1 ? nil : master }
        let rows = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        for index in page.layers.indices {
            guard let track = rows[page.layers[index].id], page.layers[index].kind.isMedia else { continue }
            page.layers[index].volume = track.volume
            page.layers[index].name = track.name
            page.layers[index].locked = track.locked
            if (page.layers[index].mix ?? ChannelMix()) != track.mix {
                page.layers[index].mix = track.mix == ChannelMix() ? nil : track.mix
            }
        }
    }
    func sendChanges(from previous: Self, masterOutput: (Double) -> Void,
                     channel: (UUID, Double, ChannelMix) -> Void) {
        if previous.master != master { masterOutput(master) }
        for (old, next) in zip(previous.tracks, tracks) where old.id == next.id && !next.hidden {
            if old.volume != next.volume || old.mix != next.mix { channel(next.id, next.volume, next.mix) }
        }
    }
}

enum MixerAction {
    case master(Double), toggleMasterMute, restoreMaster
    case volume(UUID, Double), pan(UUID, Double), rename(UUID, String)
    case mute(UUID), solo(UUID), lock(UUID), restore(UUID)
    case clearSolo, reset, undo, redo, beginDrag, endDrag
}

struct MixerDraft {
    let original: MixerSettings
    private(set) var current: MixerSettings
    private var undoStack: [MixerSettings] = []
    private var redoStack: [MixerSettings] = []
    private var dragStart: MixerSettings?
    private var editingName: UUID?

    init(original: MixerSettings, current: MixerSettings? = nil) {
        self.original = original
        self.current = current ?? original
    }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var changed: Bool { original != current }
    var hasEmptyName: Bool {
        zip(original.tracks, current.tracks).contains {
            $0.name != $1.name && $1.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    mutating func perform(_ action: MixerAction) {
        switch action {
        case .beginDrag:
            dragStart = current
            editingName = nil
            return
        case .endDrag:
            if let dragStart, dragStart != current {
                remember(dragStart)
                redoStack.removeAll()
            }
            dragStart = nil
            return
        case .undo, .redo:
            if dragStart != nil { perform(.endDrag) }
            editingName = nil
            if case .undo = action {
                guard let previous = undoStack.popLast() else { return }
                redoStack.append(current)
                current = previous
            } else if let next = redoStack.popLast() {
                remember(current)
                current = next
            }
            return
        default: break
        }

        let before = current
        var name: UUID?
        switch action {
        case .master(let value):
            guard value.isFinite else { return }
            current.master = max(0, min(1, value))
        case .toggleMasterMute:
            let last = undoStack.last(where: { $0.master > 0 })?.master
            current.master = current.master > 0 ? 0 : last ?? (original.master > 0 ? original.master : 1)
        case .restoreMaster: current.master = original.master
        case .clearSolo:
            for i in current.tracks.indices where !current.tracks[i].locked && !current.tracks[i].hidden {
                current.tracks[i].mix.solo = false
            }
        case .reset: current = original
        case .lock(let id):
            guard let i = current.tracks.firstIndex(where: { $0.id == id }) else { return }
            current.tracks[i].locked.toggle()
        case .volume(let id, _), .pan(let id, _), .rename(let id, _), .mute(let id), .solo(let id), .restore(let id):
            guard let i = current.tracks.firstIndex(where: { $0.id == id }), !current.tracks[i].locked else { return }
            switch action {
            case .volume(_, let value):
                guard value.isFinite else { return }
                current.tracks[i].volume = max(0, min(1, value))
            case .pan(_, let value):
                guard value.isFinite else { return }
                current.tracks[i].mix.pan = max(-1, min(1, value))
            case .rename(_, let title): current.tracks[i].name = title; name = id
            case .mute: current.tracks[i].mix.muted.toggle()
            case .solo: current.tracks[i].mix.solo.toggle()
            case .restore: current.tracks[i] = original.tracks[i]
            default: break
            }
        default: break
        }
        guard current != before, dragStart == nil else { return }
        if name == nil || editingName != name { remember(before) }
        editingName = name
        redoStack.removeAll()
    }
    private mutating func remember(_ state: MixerSettings) {
        if undoStack.count >= 80 { undoStack.removeFirst() }
        undoStack.append(state)
    }
}

struct MixerEdit {
    let documentID: UUID
    let pageID: UUID
    var draft: MixerDraft
    init(_ model: EditorStore) {
        documentID = model.documentID
        pageID = model.pageID
        draft = MixerDraft(original: MixerSettings(model.page))
    }
    func isCurrent(_ model: EditorStore) -> Bool {
        model.player == nil && model.documentID == documentID && model.pageID == pageID &&
        model.activeSheet == .mixer && MixerSettings(model.page) == draft.original
    }
    @discardableResult func apply(to model: EditorStore) -> Bool {
        guard isCurrent(model), !draft.hasEmptyName else { return false }
        if draft.changed {
            model.updatePage(L("调整本页混音", "Adjust Slide Mix")) { draft.current.write(to: &$0) }
            model.showInfo(L("本页混音已更新，按 ⌘Z 可撤销", "Slide mix updated. Press ⌘Z to undo."))
        }
        return true
    }
}

/// 只在点按试听后准备媒体。预载期间也可停止、取消或修改推子，旧任务不能自行开声。
private final class MixerPreview: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var loading = false
    @Published private(set) var time = 0.0
    @Published private(set) var channels: [MixerChannel] = []
    @Published var issue: String?
    private var token = UUID()
    private var deck: MediaDeck?
    private var timer: Timer?
    private var desired: MixerSettings?

    func play(page: StagePage, settings: MixerSettings, assets: StudioAssets, at start: Double, silent: Bool) {
        stop()
        issue = nil
        var source = page
        settings.write(to: &source)
        // 单独监听页面音视频层，不触发游戏、画面加载或自动推进。
        source.game = nil
        source.layers.removeAll { !$0.kind.isMedia }
        let cues: [MediaCue]
        do { cues = try PlaybackPlan(page: source, assets: assets).cues }
        catch { issue = error.localizedDescription; return }
        guard !cues.isEmpty else { return }
        let request = token
        desired = settings
        loading = true
        let preview = MediaDeck(outputEnabled: !silent)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let prepared = Result { try preview.prepare(cues: cues) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.token == request, let desired = self.desired else { return }
                self.loading = false
                do {
                    try prepared.get()
                    preview.masterVolume = settings.master
                    desired.sendChanges(from: settings, masterOutput: { preview.masterVolume = $0 },
                                        channel: preview.setChannelMix)
                    try preview.play(from: start)
                    self.deck = preview
                    self.running = true
                    let timer = Timer(timeInterval: 1 / 15, repeats: true) { [weak self] _ in self?.refresh() }
                    RunLoop.main.add(timer, forMode: .common)
                    self.timer = timer
                    self.refresh()
                } catch {
                    preview.stop()
                    self.issue = error.localizedDescription
                }
            }
        }
    }
    func update(_ settings: MixerSettings) {
        guard let old = desired, old != settings else { return }
        desired = settings
        guard let deck else { return }
        settings.sendChanges(from: old, masterOutput: { deck.masterVolume = $0 }, channel: deck.setChannelMix)
    }
    private func refresh() {
        guard let deck else { return }
        if let error = deck.lastError { stop(); issue = error; return }
        let readings = deck.mixerChannels
        if !readings.isEmpty && readings.allSatisfy({ deck.naturalEnd(for: $0.id) }) { stop(); return }
        time = deck.elapsed
        channels = readings
    }
    func stop() {
        token = UUID()
        timer?.invalidate(); timer = nil
        deck?.stop(); deck = nil; desired = nil
        running = false; loading = false; channels = []; time = 0
    }
    deinit { timer?.invalidate(); deck?.stop() }
}

struct MixerSheet: View {
    @ObservedObject var model: EditorStore
    @Environment(\.dismiss) private var dismiss
    @State private var edit: MixerEdit
    @State private var fromPlayhead: Bool
    @State private var noAudio = Set<UUID>()
    @StateObject private var preview = MixerPreview()

    init(model: EditorStore) {
        self.model = model
        _edit = State(initialValue: MixerEdit(model))
        _fromPlayhead = State(initialValue: model.playhead > 0)
    }
    private var listening: Bool { preview.running || preview.loading }
    private var playable: Bool {
        edit.draft.current.tracks.contains { !$0.hidden && !noAudio.contains($0.id) }
    }
    private func send(_ action: MixerAction) {
        edit.draft.perform(action)
        preview.update(edit.draft.current)
        if let tab = model.toolTab {
            var page = tab.source
            edit.draft.current.write(to: &page)
            tab.checkpoint(page)
        }
    }
    private func applyDraft() {
        preview.stop()
        if edit.apply(to: model) { model.closeEditingTool(dismiss, apply: true) }
    }
    private var problem: String? {
        if !edit.isCurrent(model) { return L("页面或音轨已更改，请关闭后重新打开。", "The slide or tracks changed. Reopen the mixer.") }
        if edit.draft.hasEmptyName { return L("轨道名称不能为空。", "Enter a name for every renamed track.") }
        return preview.issue
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("多音轨混音台", "Multitrack Mixer")).font(.system(size: 18, weight: .semibold))
                    Text(L("第 \(model.pageIndex + 1) 页", "Slide \(model.pageIndex + 1)") + " · " + model.page.name)
                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(model.page.name)
                }
                Spacer(minLength: 8)
                MixerHistoryControls(draft: edit.draft, send: send)
            }.padding(.horizontal, 20).frame(height: 69).background(StudioStyle.panel)
            Line()
            HStack(spacing: 12) {
                Button {
                    if listening { preview.stop() }
                    else {
                        preview.play(page: model.page, settings: edit.draft.current, assets: model.assets,
                                     at: fromPlayhead ? model.playhead : 0, silent: model.silent)
                    }
                } label: {
                    Label(listening ? L("停止", "Stop") : model.silent ? L("静音预览", "Silent Preview") : L("试听", "Listen"),
                          systemImage: listening ? "stop.fill" : "play.fill")
                }.disabled(!listening && (!playable || !edit.isCurrent(model)))
                    .help(L("仅预览本页已启用的音视频轨道。关闭面板即停止。", "Preview enabled media tracks on this slide. Closing the mixer stops playback."))
                if preview.loading { ProgressView().controlSize(.small) }
                if listening {
                    Text(preview.loading ? L("准备媒体…", "Preparing media…") : studioTime(preview.time)).monospacedDigit()
                } else if model.playhead > 0 {
                    Toggle(L("从播放头 ", "From playhead ") + studioTime(model.playhead), isOn: $fromPlayhead).toggleStyle(.checkbox)
                }
                Spacer(minLength: 6)
                MixerTrackSummary(settings: edit.draft.current)
            }.padding(.horizontal, 20).frame(height: 47)
            Line()
            MixerRack(draft: edit.draft, readings: preview.channels, noAudio: noAudio, live: false, send: send)
            Line()
            HStack(spacing: 10) {
                if let problem {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(StudioStyle.amber)
                    Text(problem).lineLimit(2).help(problem)
                } else {
                    Text(L("电平为波形峰值估计。名称和锁定与图层同步。", "Meters show estimated peaks. Track names and locks follow their layers."))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button(L("取消", "Cancel")) { preview.stop(); model.closeEditingTool(dismiss) }
                    .buttonStyle(StudioButtonStyle()).keyboardShortcut(.cancelAction)
                Button(L("完成", "Done")) {
                    applyDraft()
                }.buttonStyle(StudioButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(!edit.isCurrent(model) || edit.draft.hasEmptyName)
            }.font(.system(size: 12)).padding(.horizontal, 20).frame(height: 58).background(StudioStyle.panel)
        }.studioToolSize(model: model, width: edit.draft.current.tracks.count < 3 ? 860 : 912, height: 562)
            .onChange(of: model.toolIsActive) { _, active in if !active { preview.stop() } }
            .onReceive(NotificationCenter.default.publisher(for: .studioSubmitTool)) { event in
                if event.object as? EditorStore === model && model.toolIsActive { applyDraft() }
            }
            .onDisappear { preview.stop() }
            .onChange(of: model.silent) { _, _ in preview.stop() }
            .onChange(of: edit.isCurrent(model)) { _, current in
                if !current { preview.stop() }
            }
            .task {
                for layer in model.page.layers where layer.kind == .video {
                    guard let url = layer.assetID.flatMap(model.assets.url) else { continue }
                    let tracks = try? await AVURLAsset(url: url).loadTracks(withMediaType: .audio)
                    guard !Task.isCancelled else { return }
                    if tracks?.isEmpty == true { noAudio.insert(layer.id) }
                }
            }
    }
}

struct MixerTrackSummary: View {
    let settings: MixerSettings
    var body: some View {
        let tracks = settings.tracks.filter { !$0.hidden }
        let muted = tracks.filter { $0.mix.muted }.count
        let solo = tracks.filter { $0.mix.solo && !$0.mix.muted }.count
        HStack(spacing: 13) {
            Text(L("\(tracks.count) 轨启用", "\(tracks.count) enabled"))
            if muted > 0 { Text(L("\(muted) 轨静音", "\(muted) muted")).foregroundStyle(.red) }
            if solo > 0 { Text(L("\(solo) 轨独奏", "\(solo) solo")).fontWeight(.semibold) }
        }.font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
    }
}

struct MixerHistoryControls: View {
    let draft: MixerDraft
    let send: (MixerAction) -> Void
    var body: some View {
        HStack(spacing: 8) {
            Button { send(.undo) } label: { Label(L("撤销", "Undo"), systemImage: "arrow.uturn.backward") }
                .labelStyle(.iconOnly).help(L("撤销上一次混音操作", "Undo the last mixer change")).disabled(!draft.canUndo)
            Button { send(.redo) } label: { Label(L("重做", "Redo"), systemImage: "arrow.uturn.forward") }
                .labelStyle(.iconOnly).help(L("重做混音操作", "Redo the mixer change")).disabled(!draft.canRedo)
            Divider().frame(height: 18).padding(.horizontal, 3)
            Button(L("取消独奏", "Clear Solo")) { send(.clearSolo) }
                .disabled(!draft.current.tracks.contains { $0.mix.solo && !$0.locked && !$0.hidden })
                .help(L("取消所有已启用且未锁定轨道的独奏", "Clear solo on all enabled, unlocked tracks"))
            Button(L("恢复原混音", "Restore Mix")) { send(.reset) }
                .disabled(!draft.changed)
                .help(L("恢复本页原来的推子、名称和锁定状态，可撤销", "Restore original faders, names and locks for this slide. This can be undone."))
        }.fixedSize()
    }
}

/// 主输出固定在右侧，纵向滚动时整台混音台共用一个视口。
struct MixerRack: View {
    let draft: MixerDraft
    let readings: [MixerChannel]
    var noAudio = Set<UUID>()
    let live: Bool
    var showOutput = 1.0
    let send: (MixerAction) -> Void
    private var tracks: [MixerTrackSettings] { draft.current.tracks }
    var body: some View {
        let meters = Dictionary(uniqueKeysWithValues: readings.map { ($0.id, $0) })
        let anySolo = tracks.contains {
            !$0.hidden && !noAudio.contains($0.id) && meters[$0.id]?.hasAudio != false && $0.mix.solo && !$0.mix.muted
        }
        GeometryReader { viewport in
            let stripHeight: CGFloat = live ? 352 : min(670, max(352, viewport.size.height - 26))
            let share = floor((viewport.size.width - 1) / CGFloat(tracks.count + 1))
            let masterWidth = tracks.isEmpty ? 204 : max(172, share)
            let channelWidth = max(176, share - 1)
            ScrollView(.vertical) {
                HStack(spacing: 0) {
                    if tracks.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "waveform").font(.system(size: 25)).foregroundStyle(.secondary)
                            Text(L("本页没有音视频轨道", "No media tracks on this slide")).fontWeight(.medium)
                            if !live {
                                Text(L("先插入音乐、音效或视频。", "Add music, sound effects or video to create channels."))
                                    .foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth: .infinity)
                    } else {
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: 0) {
                                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                                    MixerChannelStrip(number: index + 1, track: track,
                                                      original: draft.original.tracks[index], meter: meters[track.id],
                                                      noAudio: noAudio.contains(track.id) || meters[track.id]?.hasAudio == false,
                                                      anySolo: anySolo, live: live, send: send)
                                        .frame(maxWidth: 270)
                                        .frame(width: channelWidth, height: stripHeight)
                                    Divider().frame(height: stripHeight - 12)
                                }
                            }.padding(.vertical, 7)
                        }.frame(height: stripHeight + 26)
                    }
                    Divider()
                    MixerMasterStrip(volume: draft.current.master, original: draft.original.master,
                                     peak: readings.map(\.level).max() ?? 0, live: live,
                                     showOutput: showOutput, send: send)
                        .frame(maxWidth: 270)
                        .frame(width: masterWidth, height: stripHeight).padding(.vertical, 13)
                        .background(Color.accentColor.opacity(0.075))
                }.frame(minHeight: max(viewport.size.height, stripHeight + 26))
            }
        }.font(.system(size: 12))
    }
}

private struct MixerChannelStrip: View {
    let number: Int
    let track: MixerTrackSettings
    let original: MixerTrackSettings
    let meter: MixerChannel?
    let noAudio: Bool
    let anySolo: Bool
    let live: Bool
    let send: (MixerAction) -> Void
    private var status: String {
        if track.hidden { return L("图层已隐藏", "Hidden layer") }
        if noAudio { return L("视频无音轨", "Video has no audio") }
        if track.mix.muted { return L("静音", "Muted") }
        if meter?.suppressed ?? track.mix.isSuppressed(anySolo: anySolo) { return L("其他轨道独奏", "Other tracks soloed") }
        if let meter {
            return meter.active ? L("输出 ", "Gain ") + MixerLevel.percent(meter.gain) : L("未播放", "Idle")
        }
        return track.mix.solo ? L("独奏", "Solo") : L("就绪", "Ready")
    }
    private var panTitle: String {
        let amount = Int((abs(track.mix.pan) * 100).rounded())
        if amount == 0 { return L("居中", "Center") }
        return (track.mix.pan < 0 ? L("左 ", "L ") : L("右 ", "R ")) + "\(amount)"
    }
    private var title: String { track.name.isEmpty ? track.kind.title : track.name }
    private var lockTitle: String {
        if live { return track.locked ? L("解锁本轮推子", "Unlock for This Run") : L("锁定本轮推子", "Lock for This Run") }
        return track.locked ? L("解锁图层", "Unlock Layer") : L("锁定图层", "Lock Layer")
    }
    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: track.kind.icon).foregroundStyle(Color.accentColor)
                Text(String(format: "%02d", number)).monospacedDigit().fontWeight(.semibold)
                Text(track.kind.title).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Button { send(.restore(track.id)) } label: {
                    Label(L("恢复本轨", "Restore Track"), systemImage: "arrow.counterclockwise")
                }.disabled(track == original || track.locked).help(L("恢复此轨的原始混音和名称", "Restore the original mix and name of this track"))
                Button { send(.lock(track.id)) } label: {
                    Label(lockTitle, systemImage: track.locked ? "lock.fill" : "lock.open")
                }.help(lockTitle)
            }.buttonStyle(.borderless).labelStyle(.iconOnly).frame(height: 21)
            Group {
                if live { Text(title).lineLimit(1).truncationMode(.middle).fontWeight(.semibold) }
                else {
                    TextField(track.kind.title, text: Binding(get: { track.name }, set: { send(.rename(track.id, $0)) }))
                        .multilineTextAlignment(.center).textFieldStyle(.roundedBorder).disabled(track.locked)
                        .accessibilityLabel(L("第 \(number) 轨名称", "Track \(number) name"))
                }
            }.frame(height: 24).help(title)
            HStack(spacing: 6) {
                MixerToggle(title: L("静音", "Mute"), selected: track.mix.muted, color: .red) { send(.mute(track.id)) }
                MixerToggle(title: L("独奏", "Solo"), selected: track.mix.solo, color: .yellow) { send(.solo(track.id)) }
            }.disabled(track.locked || noAudio)
            VStack(spacing: 1) {
                HStack {
                    Text(L("声像", "Pan")).foregroundStyle(.secondary)
                    Spacer()
                    Button(panTitle) { send(.pan(track.id, 0)) }
                        .buttonStyle(.borderless).monospacedDigit().help(L("声像回到中央", "Center pan"))
                }
                Slider(value: Binding(get: { track.mix.pan }, set: { send(.pan(track.id, $0)) }).roundedForSlider(100),
                       in: -1...1, onEditingChanged: { send($0 ? .beginDrag : .endDrag) })
                    .accessibilityLabel(title + L(" 声像", " Pan")).accessibilityValue(panTitle)
                    .help(L("向左或向右移动声像，点按数值回到中央", "Pan left or right. Click the value to return to center."))
            }.frame(height: 40).disabled(track.locked || noAudio)
            MixerLevel(name: title, value: track.volume, peak: meter?.level ?? 0,
                       disabled: track.locked || noAudio, isMaster: false, send: send) { send(.volume(track.id, $0)) }
            Text(status).lineLimit(1).monospacedDigit().foregroundStyle(.secondary).help(status).frame(height: 17)
        }.padding(.horizontal, 14).accessibilityElement(children: .contain)
            .accessibilityLabel(L("第 \(number) 轨 ", "Track \(number) ") + title)
    }
}

private struct MixerToggle: View {
    let title: String
    let selected: Bool
    let color: Color
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if selected { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)) }
                Text(title).fontWeight(.medium)
            }.frame(maxWidth: .infinity).frame(height: 25)
                .foregroundStyle(selected ? Color.black : Color.primary)
                .background(selected ? color.opacity(0.85) : Color.secondary.opacity(0.13), in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).opacity(enabled ? 1 : 0.52).help(title)
            .accessibilityLabel(title).accessibilityValue(selected ? L("开", "On") : L("关", "Off"))
            .studioPointer(.pointingHand)
    }
}

private struct MixerMasterStrip: View {
    let volume: Double
    let original: Double
    let peak: Double
    let live: Bool
    let showOutput: Double
    let send: (MixerAction) -> Void
    var body: some View {
        VStack(spacing: 7) {
            HStack {
                Image(systemName: "speaker.wave.2.fill").foregroundStyle(Color.accentColor)
                Text(L("主输出", "Master")).fontWeight(.semibold)
                Spacer()
                Button { send(.restoreMaster) } label: {
                    Label(L("恢复主输出", "Restore Master"), systemImage: "arrow.counterclockwise")
                }.buttonStyle(.borderless).labelStyle(.iconOnly).disabled(volume == original)
                    .help(L("恢复本页原来的主输出音量", "Restore this slide’s original master volume"))
            }.frame(height: 21)
            Text(L("本页混音", "Slide Mix")).font(.system(size: 14, weight: .semibold)).frame(height: 24)
            MixerToggle(title: L("主输出静音", "Mute Master"), selected: volume == 0, color: .red) { send(.toggleMasterMute) }
            VStack(spacing: 4) {
                Text(live ? L("演出总音量", "Show Volume") : L("打开时的音量", "Original Volume"))
                Text(MixerLevel.percent(live ? showOutput : original)).monospacedDigit().fontWeight(.medium)
            }.foregroundStyle(.secondary).frame(height: 40)
            MixerLevel(name: L("本页主输出", "Slide Master"), value: volume, peak: peak,
                       disabled: false, isMaster: true, send: send) { send(.master($0)) }
            Text(L("最高单轨电平", "Loudest Track")).foregroundStyle(.secondary).frame(height: 17)
        }.padding(.horizontal, 14)
    }
}

private struct MixerLevel: View {
    let name: String
    let value: Double
    let peak: Double
    let disabled: Bool
    let isMaster: Bool
    let send: (MixerAction) -> Void
    let changed: (Double) -> Void
    static func percent(_ value: Double) -> String { "\(Int((min(1, max(0, value)) * 100).rounded()))%" }
    static func decibels(_ value: Double) -> String {
        value > 0 ? String(format: "%.1f dB", 20 * log10(value)) : "−∞ dB"
    }
    private var label: String { name + L(" 音量", " Volume") }
    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 13) {
                MixerFader(value: value, label: label, changed: changed, send: send)
                    .frame(width: 24).frame(minHeight: 134, maxHeight: .infinity).disabled(disabled)
                HStack(spacing: 6) {
                    MixerMeter(peak: peak, master: isMaster)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach([0, -12, -24, -36, -48], id: \.self) { db in
                            if db != 0 { Spacer(minLength: 0) }
                            Text("\(db)").font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }.accessibilityHidden(true)
                }.frame(minHeight: 123, maxHeight: .infinity).padding(.vertical, 5.5)
            }
            HStack(spacing: 6) {
                Text(Self.percent(value)).font(.system(size: 14, weight: .semibold)).frame(width: 43, alignment: .trailing)
                Stepper(label, value: Binding(get: { value }, set: changed), in: 0...1, step: 0.01)
                    .labelsHidden().controlSize(.small).disabled(disabled)
                    .help(L("每次调整 1%", "Adjust by 1%"))
                Text(Self.decibels(value)).foregroundStyle(.secondary).font(.system(size: 11))
            }.monospacedDigit().frame(height: 23)
        }
    }
}

/// 用原生纵向推子保留键盘和辅助功能操作。鼠标一次拖动只生成一个撤销步骤。
private struct MixerFader: NSViewRepresentable {
    let value: Double
    let label: String
    let changed: (Double) -> Void
    let send: (MixerAction) -> Void
    final class Slider: NSSlider {
        var changed: ((Double) -> Void)?
        var send: ((MixerAction) -> Void)?
        @objc func moved() { changed?(doubleValue) }
        override func mouseDown(with event: NSEvent) {
            guard isEnabled else { return }
            send?(.beginDrag)
            defer { send?(.endDrag) }
            super.mouseDown(with: event)
        }
    }
    func makeNSView(context: Context) -> Slider {
        let slider = Slider(frame: .init(x: 0, y: 0, width: 24, height: 134))
        slider.isVertical = true
        slider.minValue = 0; slider.maxValue = 1; slider.altIncrementValue = 0.01
        slider.isContinuous = true; slider.target = slider; slider.action = #selector(Slider.moved)
        return slider
    }
    func updateNSView(_ view: Slider, context: Context) {
        view.isEnabled = context.environment.isEnabled
        view.doubleValue = value
        view.changed = changed; view.send = send
        view.toolTip = label + " · " + MixerLevel.percent(value)
        view.setAccessibilityLabel(label)
        view.setAccessibilityValueDescription(MixerLevel.percent(value))
    }
}

private struct MixerMeter: View {
    let peak: Double
    let master: Bool
    private var hint: String {
        let title = master ? L("各轨估计峰值的最大值", "Highest estimated track peak") : L("估计峰值", "Estimated peak")
        return title + " · " + MixerLevel.decibels(peak)
    }
    var body: some View {
        Canvas { context, size in
            let count = 24
            let step = size.height / CGFloat(count)
            let level = peak > 0 ? 20 * log10(peak) : -Double.infinity
            for index in 0..<count {
                let threshold = Double(index * 2 - 48)
                let color: Color = threshold >= -2 ? .red : threshold >= -8 ? .orange : .green
                let rect = CGRect(x: 0, y: size.height - CGFloat(index + 1) * step,
                                  width: size.width, height: max(1, step - 1))
                context.fill(Path(roundedRect: rect, cornerRadius: 1),
                             with: .color(level >= threshold ? color : Color.secondary.opacity(0.18)))
            }
        }.frame(width: 10, height: 116).help(hint)
            .accessibilityElement(children: .ignore).accessibilityLabel(hint)
    }
}
