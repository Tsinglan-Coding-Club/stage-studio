import AppKit
import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

/// 时间、选择和导入结果都只存在于面板草稿。确认时按文稿和页面身份核对原始轨道。
struct CaptionDraft {
    let documentID: UUID
    let source: StagePage
    let initialLength: Double
    var track: SubtitleTrack
    var cues: [StageCue]
    var selection: UUID?
    var time: Double
    init(model: EditorStore) {
        documentID = model.documentID
        source = model.page
        initialLength = TimelineEditing.extent(source, durations: model.assets.durations)
        track = source.subtitleTrack ?? SubtitleTrack()
        cues = source.stageCues ?? []
        time = CaptionTiming.snapped(model.playhead)
        selection = model.captionCueID
        if let item = subtitle { time = item.start }
        else if let item = cue { time = item.time }
        else { selection = track.active(at: time).first?.id ?? track.items.first?.id ?? cues.first?.id }
    }
    var length: Double {
        min(CaptionTiming.limit, max(initialLength, track.endTime + 3, (cues.last?.time ?? 0) + 3, time))
    }
    var subtitle: SubtitleCue? { track.items.first { $0.id == selection } }
    var cue: StageCue? { cues.first { $0.id == selection } }
    var reference: String? {
        guard let selection else { return nil }
        return source.layers.first { $0.animationTrigger?.kind == .stageCue && $0.animationTrigger?.cueID == selection }?.name
    }
    var page: StagePage {
        var result = source
        if source.subtitleTrack != nil || track != SubtitleTrack() {
            result.subtitleTrack = track
        }
        if source.stageCues != nil || !cues.isEmpty { result.stageCues = cues }
        return result
    }
    mutating func select(_ id: UUID, at seconds: Double) {
        selection = id
        time = CaptionTiming.snapped(seconds)
    }
    mutating func update(_ item: SubtitleCue) {
        guard let i = track.items.firstIndex(where: { $0.id == item.id }) else { return }
        track.items[i] = item
    }
    mutating func update(_ item: StageCue) {
        guard let i = cues.firstIndex(where: { $0.id == item.id }) else { return }
        let moved = item.time != cues[i].time
        cues[i] = item
        if moved { cues.sort { $0.time < $1.time } }
    }
    mutating func appendSubtitle(copy: SubtitleCue? = nil) {
        guard track.items.count < CaptionTiming.itemLimit else { return }
        let duration = copy.map { $0.end - $0.start } ?? 3
        let start = min(copy?.end ?? time, CaptionTiming.limit - 0.001)
        var end = min(CaptionTiming.limit, start + duration)
        if copy == nil, let next = track.items.first(where: { $0.start > start }) { end = min(end, next.start) }
        let item = SubtitleCue(start: start, end: CaptionTiming.snapped(end), text: copy?.text ?? L("新字幕", "New subtitle"))
        track.items.append(item)
        select(item.id, at: start)
    }
    mutating func appendCue(copy: StageCue? = nil) {
        guard cues.count < CaptionTiming.itemLimit else { return }
        var item = copy ?? StageCue(time: time, text: L("新提示", "New cue"))
        item.id = UUID()
        if let copy { item.time = CaptionTiming.snapped(copy.time + 1) }
        cues.append(item)
        cues.sort { $0.time < $1.time }
        select(item.id, at: item.time)
    }
    mutating func remove() {
        guard reference == nil else { return }
        if let index = track.items.firstIndex(where: { $0.id == selection }) {
            track.items.remove(at: index)
            selection = track.items.isEmpty ? cues.first?.id : track.items[min(index, track.items.count - 1)].id
        } else if let index = cues.firstIndex(where: { $0.id == selection }) {
            cues.remove(at: index)
            selection = cues.isEmpty ? track.items.first?.id : cues[min(index, cues.count - 1)].id
        }
        time = subtitle?.start ?? cue?.time ?? time
    }
    mutating func install(_ items: [SubtitleCue], merge: Bool) throws {
        let combined = (merge ? track.items : []) + items
        guard combined.count <= CaptionTiming.itemLimit else {
            throw StudioError.invalid(L("合并后会超过每页 20,000 条字幕。", "Merging would exceed 20,000 subtitles on this slide."))
        }
        track.items = combined
        if let first = items.first { select(first.id, at: first.start) }
    }
    func apply(to model: EditorStore) throws {
        guard model.documentID == documentID, model.pageID == source.id,
              model.canStructure, model.activeSheet == .captions, !model.editingGame, model.page == source else {
            throw StudioError.invalid(L("页面已更改，请关闭并重新打开字幕与提示。", "This slide has changed. Close and reopen Subtitles & Cues."))
        }
        let updated = page
        var ids = Set<UUID>()
        try updated.validateCaptionTracks { id in
            guard ids.insert(id).inserted else { throw StudioError.invalid(L("字幕或提示编号重复。", "Duplicate subtitle or cue ID.")) }
        }
        model.updatePage(L("编辑字幕与舞台提示", "Edit Subtitles & Stage Cues")) {
            $0.subtitleTrack = updated.subtitleTrack
            $0.stageCues = updated.stageCues
        }
        model.playhead = time
    }
}

struct CaptionCueSheet: View {
    @ObservedObject var model: EditorStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: CaptionDraft
    @StateObject private var audio = CaptionAudioPlayer()
    @State private var styleShown = false
    @State private var pasteShown = false
    @State private var pasteText = ""
    @State private var pasteDuration = 2.5
    @State private var keyMonitor: Any?
    @State private var pending: [SubtitleCue] = []
    @State private var error: String?
    @State private var status: String?
    @State private var busy = false
    @State private var reading: Task<Void, Never>?

    private var musicTrack: StageLayer? {
        draft.source.musicLayer ?? draft.source.layers.first(where: { $0.kind.isAudio && !$0.hidden })
    }

    init(model: EditorStore) {
        self.model = model
        _draft = State(initialValue: CaptionDraft(model: model))
    }
    var body: some View {
        VStack(spacing: 0) {
            header
            Line()
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    list(subtitles: true)
                    Line()
                    list(subtitles: false)
                }.frame(width: 326).background(StudioStyle.panel)
                Line(vertical: true)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        previewHeader
                        CaptionStill(page: model.project.resolvedPage(draft.page), assets: model.assets, time: draft.time)
                        CaptionRuler(
                            draft: $draft,
                            audio: audio,
                            musicStart: musicTrack?.start ?? 0,
                            musicTrimStart: musicTrack?.trimStart ?? 0,
                            onTogglePlay: toggleAudio,
                            onStep: stepPlayhead,
                            onSeek: { audio.seek(pageTime: $0) },
                            pasteShown: $pasteShown,
                            pasteText: $pasteText,
                            pasteDuration: $pasteDuration,
                            onPaste: insertPastedLines
                        )
                        Line()
                        inspector
                    }.padding(.horizontal, 18).padding(.vertical, 12)
                }
            }
            Line()
            footer
        }.studioToolSize(model: model, width: 928, height: 710)
            .onChange(of: draft.selection) { _, _ in audio.seek(pageTime: draft.time) }
            .onChange(of: draft.track) { _, _ in updateDirty() }
            .onChange(of: draft.cues) { _, _ in updateDirty() }
            .onReceive(NotificationCenter.default.publisher(for: .studioSubmitTool)) { event in
                if event.object as? EditorStore === model && model.toolIsActive && !busy { applyDraft() }
            }
            .onAppear {
                model.captionCueID = nil
                audio.load(page: draft.source, assets: model.assets)
                installKeyMonitor()
            }
            .onDisappear {
                reading?.cancel()
                audio.stop()
                removeKeyMonitor()
            }
            .onChange(of: model.toolIsActive) { _, active in
                if !active { audio.stop() }
            }
            .alert(L("如何导入 \(pending.count) 条字幕？", "Import \(pending.count) subtitles?"),
                   isPresented: Binding(get: { !pending.isEmpty }, set: { if !$0 { pending = [] } }), presenting: pending) { items in
                Button(L("合并", "Merge")) { install(items, merge: true) }
                Button(L("替换字幕", "Replace Subtitles"), role: .destructive) { install(items, merge: false) }
                Button(L("取消", "Cancel"), role: .cancel) {}
            } message: { _ in
                Text(L("合并会保留现有字幕并按时间排序。舞台提示和样式保持不变。",
                       "Merge keeps existing subtitles and sorts by time. Stage cues and styling stay unchanged."))
            }
            .alert(L("字幕与舞台提示", "Subtitles & Stage Cues"),
                   isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button(L("好", "OK"), role: .cancel) {}
            } message: { Text(error ?? "") }
    }

    private func updateDirty() {
        model.toolTab?.checkpoint(draft.page)
    }
    private func applyDraft() {
        do { try draft.apply(to: model); model.closeEditingTool(dismiss, apply: true) }
        catch { self.error = error.localizedDescription }
    }
    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "captions.bubble").foregroundStyle(StudioStyle.accent).font(.title2)
            Text(L("字幕与舞台提示", "Subtitles & Stage Cues")).font(.system(size: 17, weight: .semibold))
            Text(draft.source.name).lineLimit(1).truncationMode(.middle).foregroundStyle(StudioStyle.muted)
            Spacer()
            if busy { ProgressView().controlSize(.small) }
            Button(L("导入 SRT…", "Import SRT…"), action: chooseFile).buttonStyle(StudioButtonStyle())
                .help(L("打开 UTF-8 或带 BOM 的 UTF-16 字幕文件", "Open an SRT file in UTF-8 or UTF-16 with a byte order mark"))
                .disabled(busy)
            Button(L("导出 SRT…", "Export SRT…"), action: export).buttonStyle(StudioButtonStyle())
                .disabled(draft.track.items.isEmpty || busy)
                .help(L("仅导出草稿中的字幕文字和时间，不含样式或舞台提示", "Export draft subtitle text and times only. Styling and stage cues stay in the show."))
        }.padding(.horizontal, 19).frame(height: 55).background(StudioStyle.panel)
    }
    private var footer: some View {
        HStack(spacing: 10) {
            Text(status ?? L("按页面时间定位。拖动色块或提示可平移，拖动色块两端可调时长。",
                             "Drag a subtitle or cue to move it. Drag either edge of a subtitle to trim it."))
                .font(.system(size: 12)).foregroundStyle(StudioStyle.muted).lineLimit(2)
            Spacer()
            Button(L("取消", "Cancel")) { model.closeEditingTool(dismiss) }.buttonStyle(StudioButtonStyle()).keyboardShortcut(.cancelAction)
            Button(L("完成", "Done")) {
                applyDraft()
            }.buttonStyle(StudioButtonStyle(primary: true)).disabled(busy).keyboardShortcut(.return, modifiers: .command)
                .help(L("将两条轨道一起保存到页面，可一次撤销（⌘↩）", "Apply both tracks in one undoable change (⌘↩)"))
        }.padding(.horizontal, 19).frame(height: 54).background(StudioStyle.panel)
    }
    private var previewHeader: some View {
        HStack(spacing: 9) {
            SectionHeader(name: L("观众画面", "Audience Preview"), icon: "display")
            Text(CaptionTimebase.describe(pageTime: draft.time, page: draft.source))
                .foregroundStyle(StudioStyle.accent)
                .monospacedDigit()
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Toggle(L("显示字幕", "Show subtitles"), isOn: $draft.track.enabled).toggleStyle(.checkbox).controlSize(.small)
            Button(L("字幕样式", "Style")) { styleShown.toggle() }.buttonStyle(StudioButtonStyle(compact: true))
                .help(L("调整本页整条字幕轨道的样式", "Style all subtitles on this slide"))
                .popover(isPresented: $styleShown, arrowEdge: .bottom) { CaptionStylePanel(style: $draft.track.style) }
        }
    }

    private func toggleAudio() {
        if !audio.playing && !model.silent, let uid = model.preferredAudioUID, !uid.isEmpty,
           let warning = AudioDeviceProfile.route(preferredUID: uid).warning {
            model.issue = warning
            return
        }
        audio.toggle(pageTime: draft.time, preferredUID: model.preferredAudioUID, silent: model.silent) { pageTime in
            draft.time = CaptionTiming.snapped(pageTime)
        }
    }

    private func stepPlayhead(_ delta: Double) {
        let next = CaptionTiming.snapped(max(0, min(CaptionTiming.limit, draft.time + delta)))
        draft.time = next
        audio.seek(pageTime: next)
    }

    private func insertPastedLines() {
        let lines = pasteText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else {
            pasteShown = false
            return
        }
        let duration = max(0.2, min(60, pasteDuration))
        var cursor = draft.time
        var firstID: UUID?
        var inserted = 0
        for line in lines {
            guard draft.track.items.count < CaptionTiming.itemLimit, cursor < CaptionTiming.limit - 0.05 else { break }
            let end = CaptionTiming.snapped(min(CaptionTiming.limit, cursor + duration))
            guard end > cursor else { break }
            let item = SubtitleCue(start: CaptionTiming.snapped(cursor), end: end, text: line)
            draft.track.items.append(item)
            if firstID == nil { firstID = item.id }
            inserted += 1
            cursor = end
        }
        if let firstID {
            draft.select(firstID, at: draft.track.items.first(where: { $0.id == firstID })?.start ?? draft.time)
        }
        pasteText = ""
        pasteShown = false
        status = L("已按顺序插入 \(inserted) 条字幕。", "Inserted \(inserted) sequential subtitles.")
    }

    private func setStartAtPlayhead() {
        guard let item = draft.subtitle else { return }
        let updated = item.adjusted(.start, delta: draft.time - item.start)
        draft.update(updated)
    }

    private func setEndAtPlayheadAndAdvance() {
        guard let item = draft.subtitle,
              let index = draft.track.items.firstIndex(where: { $0.id == item.id }) else { return }
        let updated = item.adjusted(.end, delta: draft.time - item.end)
        draft.update(updated)
        if index + 1 < draft.track.items.count {
            draft.selection = draft.track.items[index + 1].id
        }
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard model.toolIsActive, pending.isEmpty, !pasteShown, !styleShown else { return event }
            guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return event }
            if let responder = NSApp.keyWindow?.firstResponder,
               responder is NSText || responder is NSTextField {
                return event
            }
            if event.keyCode == 49 { // Space
                guard audio.duration > 0 else { return event }
                toggleAudio()
                return nil
            }
            switch event.charactersIgnoringModifiers {
            case "[":
                setStartAtPlayhead()
                return nil
            case "]":
                setEndAtPlayheadAndAdvance()
                return nil
            case "m", "M":
                draft.appendCue()
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
    private func list(subtitles: Bool) -> some View {
        let count = subtitles ? draft.track.items.count : draft.cues.count
        let title = subtitles ? L("观众字幕", "Subtitles") : L("舞台提示", "Stage Cues")
        let add = subtitles ? L("在播放头添加字幕", "Add subtitle at playhead") : L("在播放头添加舞台提示", "Add stage cue at playhead")
        return VStack(spacing: 0) {
            HStack(spacing: 7) {
                SectionHeader(name: title, icon: subtitles ? "captions.bubble" : "flag.fill")
                    .foregroundStyle(subtitles ? StudioStyle.accent : StudioStyle.amber)
                Text("\(count)").monospacedDigit().font(.caption).foregroundStyle(StudioStyle.muted)
                Spacer()
                if !subtitles { Text(L("仅操作员", "Operator only")).font(.caption).foregroundStyle(StudioStyle.amber) }
                GlyphButton(icon: "plus", hint: add) {
                    if subtitles { draft.appendSubtitle() } else { draft.appendCue() }
                }.disabled(count >= CaptionTiming.itemLimit)
            }.padding(.horizontal, 12).frame(height: 39)
            Line()
            if count == 0 {
                VStack(spacing: 7) {
                    Button { if subtitles { draft.appendSubtitle() } else { draft.appendCue() } }
                        label: { Label(add, systemImage: "plus.circle").contentShape(Rectangle()) }
                        .buttonStyle(.plain).foregroundStyle(StudioStyle.accent).font(.system(size: 12, weight: .medium))
                        .studioPointer(.pointingHand)
                    if subtitles { Text(L("也可导入 SRT 文件", "Or import an SRT file")).studioText() }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            if subtitles {
                                ForEach(draft.track.items) { item in
                                    row(item.id, at: item.start, detail: CaptionTiming.display(item.end), text: item.text,
                                        valid: SubtitleCue.validText(item.text), subtitle: true)
                                }
                            } else {
                                ForEach(draft.cues) { item in
                                    row(item.id, at: item.time, detail: item.kind.title, text: item.text,
                                        valid: StageCue.validText(item.text), subtitle: false)
                                }
                            }
                        }
                    }.onChange(of: draft.selection, initial: true) { _, selection in
                        if let selection { proxy.scrollTo(selection, anchor: .center) }
                    }
                }
            }
        }.frame(maxHeight: .infinity)
    }
    private func row(_ id: UUID, at start: Double, detail: String, text: String, valid: Bool, subtitle: Bool) -> some View {
        let selected = draft.selection == id
        let tint = subtitle ? StudioStyle.accent : StudioStyle.amber
        return Button { draft.select(id, at: start) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(CaptionTiming.display(start))
                    Text(subtitle ? "–" : "·").foregroundStyle(StudioStyle.faint)
                    Text(detail)
                    Spacer()
                    if !valid { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(StudioStyle.danger) }
                }.font(.system(size: 11.5, weight: .medium)).monospacedDigit().foregroundStyle(selected ? tint : StudioStyle.muted)
                Text(text.isEmpty ? L("请填写文字", "Enter text") : text.replacingOccurrences(of: "\n", with: "  "))
                    .lineLimit(1).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.horizontal, 15).frame(height: 49).contentShape(Rectangle())
                .background(selected ? tint.opacity(0.10) : .clear)
                .overlay(alignment: .leading) { if selected { Rectangle().fill(tint).frame(width: 3) } }
        }.buttonStyle(.plain).id(id).studioRowHover(radius: 0).studioPointer(.pointingHand)
            .accessibilityAddTraits(selected ? .isSelected : []).help(text)
    }

    @ViewBuilder private var inspector: some View {
        if let item = draft.subtitle {
            itemHeader(subtitle: true)
            textEditor(id: item.id, subtitle: true)
            HStack(spacing: 7) {
                NumericBox(label: L("开始", "Start"), value: subtitleTime(start: true),
                           range: 0...CaptionTiming.limit, suffix: L("秒", "s"), digits: 3)
                GlyphButton(icon: "arrow.right.to.line", hint: L("用播放头设置开始时间", "Set start to playhead")) {
                    subtitleTime(start: true).wrappedValue = draft.time
                }
                NumericBox(label: L("结束", "End"), value: subtitleTime(start: false),
                           range: 0...CaptionTiming.limit, suffix: L("秒", "s"), digits: 3)
                GlyphButton(icon: "arrow.left.to.line", hint: L("用播放头设置结束时间", "Set end to playhead")) {
                    let head = draft.time
                    subtitleTime(start: false).wrappedValue = head
                    draft.time = head
                }
                Text(CaptionTiming.display(item.end - item.start)).font(.system(size: 11.5)).monospacedDigit()
                    .foregroundStyle(StudioStyle.muted).help(L("字幕时长", "Subtitle duration"))
            }
            if !SubtitleCue.validText(item.text) {
                warning(L("请填写字幕，不要包含空行或独立的时间码。每条最多 4096 字节。",
                          "Enter text with no blank lines or timing lines. Limit each subtitle to 4096 bytes."))
            }
        } else if let cue = draft.cue {
            itemHeader(subtitle: false)
            textEditor(id: cue.id, subtitle: false)
            HStack(spacing: 7) {
                NumericBox(label: L("时间", "Time"), value: cueTime, range: 0...CaptionTiming.limit, suffix: L("秒", "s"), digits: 3)
                GlyphButton(icon: "arrow.right.to.line", hint: L("用播放头设置提示时间", "Set cue time to playhead")) {
                    cueTime.wrappedValue = draft.time
                }
                NumericBox(label: L("提前提醒", "Lead time"), value: cueBinding(\.leadTime, fallback: 5),
                           range: 0...3600, suffix: L("秒", "s"), digits: 2)
                Picker(L("类型", "Type"), selection: cueBinding(\.kind, fallback: .general)) {
                    ForEach(StageCue.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden().frame(width: 122)
            }
            if !cue.valid { warning(L("请填写提示，最多 1024 字节。", "Enter cue text of up to 1024 bytes.")) }
            if let name = draft.reference {
                warning(L("图层「\(name)」引用了这条提示。删除前请先更改该图层的触发器。",
                          "Layer “\(name)” uses this cue. Change its trigger before deleting the cue."))
            }
        } else {
            HStack(spacing: 9) {
                Button { draft.appendSubtitle() } label: { Label(L("添加字幕", "Add Subtitle"), systemImage: "plus") }
                Button { draft.appendCue() } label: { Label(L("添加舞台提示", "Add Stage Cue"), systemImage: "plus") }
            }.buttonStyle(StudioButtonStyle())
            Text(L("字幕显示在观众屏。舞台提示仅显示在操作台，类别用于区分提醒，不会控制外部设备。",
                   "Subtitles appear on the audience display. Stage cues are operator reminders only and do not control external equipment."))
                .studioText()
        }
    }
    private func itemHeader(subtitle: Bool) -> some View {
        let count = subtitle ? draft.track.items.count : draft.cues.count
        return HStack(spacing: 5) {
            SectionHeader(name: subtitle ? L("字幕文字", "Subtitle Text") : L("操作员提示", "Operator Cue"),
                          icon: subtitle ? "captions.bubble" : "flag.fill")
            Spacer()
            GlyphButton(icon: "scope", hint: L("定位到所选条目", "Locate selection")) {
                draft.time = draft.subtitle?.start ?? draft.cue?.time ?? draft.time
            }
            GlyphButton(icon: "plus.square.on.square", hint: L("制作副本", "Duplicate")) {
                if let item = draft.subtitle { draft.appendSubtitle(copy: item) }
                else if let cue = draft.cue { draft.appendCue(copy: cue) }
            }.disabled(count >= CaptionTiming.itemLimit)
            GlyphButton(icon: "trash", hint: L("删除所选条目", "Delete selection")) { draft.remove() }
                .disabled(draft.reference != nil)
        }
    }
    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(StudioStyle.amber)
            .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
    }
    private func textEditor(id: UUID, subtitle: Bool) -> some View {
        let binding = Binding<String>(get: {
            if subtitle { return draft.track.items.first { $0.id == id }?.text ?? "" }
            return draft.cues.first { $0.id == id }?.text ?? ""
        }, set: { text in
            guard id == draft.selection else { return }
            if var item = draft.subtitle {
                item.text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
                draft.update(item)
            } else if var item = draft.cue { item.text = text; draft.update(item) }
        })
        return TextEditor(text: binding).font(.system(size: 14)).frame(height: 48).padding(5)
            .background(StudioStyle.surface).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(StudioStyle.line))
            .id(id).accessibilityLabel(subtitle ? L("字幕文字", "Subtitle text") : L("提示文字", "Cue text"))
    }
    private func subtitleTime(start: Bool) -> Binding<Double> {
        let id = draft.selection
        return Binding(get: { (start ? draft.subtitle?.start : draft.subtitle?.end) ?? 0 }, set: { value in
            guard let item = draft.subtitle, id == item.id else { return }
            let change = item.adjusted(start ? .start : .end, delta: value - (start ? item.start : item.end))
            draft.update(change)
            draft.time = start ? change.start : max(change.start, change.end - 0.001)
        })
    }
    private var cueTime: Binding<Double> {
        let id = draft.selection
        return Binding(get: { draft.cue?.time ?? 0 }, set: { value in
            guard var cue = draft.cue, id == cue.id else { return }
            cue.time = CaptionTiming.snapped(value)
            draft.update(cue)
            draft.time = cue.time
        })
    }
    private func cueBinding<T>(_ path: WritableKeyPath<StageCue, T>, fallback: T) -> Binding<T> {
        let id = draft.selection
        return Binding(get: { draft.cue?[keyPath: path] ?? fallback }, set: { value in
            guard var item = draft.cue, id == item.id else { return }
            item[keyPath: path] = value
            draft.update(item)
        })
    }

    private var fileType: UTType { UTType(filenameExtension: "srt") ?? .plainText }
    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [fileType]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("导入", "Import")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true
        reading = Task { @MainActor in
            defer { busy = false }
            do {
                let items = try await Task.detached(priority: .userInitiated) { try CaptionSRT.read(url) }.value
                guard !Task.isCancelled else { return }
                if draft.track.items.isEmpty { install(items, merge: false) }
                else { pending = items }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
    private func install(_ items: [SubtitleCue], merge: Bool) {
        do {
            try draft.install(items, merge: merge)
            status = L("已在草稿中导入 \(items.count) 条字幕。", "Imported \(items.count) subtitles into the draft.")
        } catch { self.error = error.localizedDescription }
        pending = []
    }
    private func export() {
        do {
            let data = try CaptionSRT.export(draft.track)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [fileType]
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = draft.source.name.replacingOccurrences(of: "/", with: "-") + ".srt"
            panel.prompt = L("导出", "Export")
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try data.write(to: url, options: .atomic)
            status = L("已导出字幕到「\(url.lastPathComponent)」。", "Exported subtitles to “\(url.lastPathComponent)”.")
        } catch { self.error = error.localizedDescription }
    }
}

private struct CaptionStylePanel: View {
    @Binding var style: SubtitleStyle
    private func color(_ path: WritableKeyPath<SubtitleStyle, String>) -> Binding<Color> {
        Binding(get: { Color(hex: style[keyPath: path]) }, set: { style[keyPath: path] = $0.studioHex })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(L("本页字幕样式", "Slide Subtitle Style")).font(.headline)
                Spacer()
                Button(L("还原默认", "Reset")) { style = SubtitleStyle() }.buttonStyle(.plain).foregroundStyle(StudioStyle.accent)
            }
            Picker(L("垂直位置", "Vertical position"), selection: $style.position) {
                ForEach(SubtitleStyle.Position.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            HStack(spacing: 9) {
                NumericBox(label: L("字号", "Size"), value: $style.fontSize, range: 16...150, suffix: "pt", digits: 0)
                NumericBox(label: L("边距", "Margin"), value: $style.margin, range: 0...240, suffix: "pt", digits: 0)
                    .disabled(style.position == .center)
            }
            HStack(spacing: 16) {
                Toggle(L("粗体", "Bold"), isOn: $style.bold)
                Spacer()
                ColorPicker(L("文字", "Text"), selection: color(\.color), supportsOpacity: false)
                ColorPicker(L("底色", "Fill"), selection: color(\.background), supportsOpacity: false)
            }
            HStack {
                Text(L("底色不透明度", "Fill opacity"))
                Slider(value: $style.backgroundOpacity.roundedForSlider(100), in: 0...1).labelsHidden()
                    .accessibilityLabel(L("底色不透明度", "Fill opacity"))
                Text(style.backgroundOpacity.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().frame(width: 46)
            }
        }.font(.system(size: 12)).padding(17).frame(width: 332)
    }
}

/// 拖动时先更新字幕和其他图层，短暂停留后按视频的实际入点与循环区间取帧。
/// 不创建播放设备。游戏保留编辑器插图，不启动现场判定。
private struct CaptionStill: View {
    let page: StagePage
    let assets: StudioAssets
    let time: Double
    @State private var clips: [UUID: CGImage] = [:]
    @State private var loading = false
    @State private var failed = false
    private var image: NSImage {
        let duration = page.musicLayer?.assetID.flatMap { assets.durations[$0] }
        let resolved = AnimationTriggerState.preview(page, at: time, musicDuration: duration)
        var frame = assets.editFrame(resolved, time: time)
        frame.editing = false
        frame.video = { [clips] id in clips[id] }
        return StageRenderer.image(frame, width: 1128)
    }
    var body: some View {
        Image(nsImage: image).resizable().aspectRatio(3.2, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityLabel(L("当前时间的观众画面静帧", "Audience still at the playhead"))
            .help(L("静帧按页面时间定位，游戏区域显示编辑器插图，不播放声音。",
                    "This silent still follows slide time. Games use their editor illustration."))
            .overlay(alignment: .topTrailing) {
                if loading { ProgressView().controlSize(.small).padding(6).background(.thinMaterial, in: Circle()).padding(6) }
                else if failed {
                    Label(L("未能读取视频帧", "Video frame unavailable"), systemImage: "exclamationmark.triangle")
                        .font(.caption).padding(5).background(.thinMaterial, in: Capsule()).padding(6)
                }
            }.task(id: time) { await updateVideo() }
    }
    @MainActor private func updateVideo() async {
        let layers = page.layers.filter { $0.kind == .video && !$0.hidden && $0.start <= time }
        guard !layers.isEmpty else {
            clips = [:]; loading = false; failed = false
            return
        }
        loading = true
        do { try await Task.sleep(nanoseconds: 65_000_000) } catch { return }
        var frames: [UUID: CGImage] = [:]
        var missing = false
        for layer in layers {
            guard !Task.isCancelled else { return }
            guard let id = layer.assetID, let url = assets.url(id) else { missing = true; continue }
            let asset = AVURLAsset(url: url)
            do {
                let duration: Double
                if let known = assets.durations[id] { duration = known }
                else { duration = try await asset.load(.duration).seconds }
                let cue = MediaCue(id: layer.id, url: url, kind: .video, start: layer.start, duration: layer.duration,
                                   loop: layer.loop, trimStart: layer.trimStart, loopStart: layer.loopStart,
                                   loopEnd: layer.loopEnd, loopCount: layer.loopCount)
                guard let position = MediaTimeline.sourcePosition(cue: cue, sourceDuration: duration, elapsed: time) else { continue }
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 1128, height: 800)
                generator.requestedTimeToleranceBefore = .zero
                generator.requestedTimeToleranceAfter = .zero
                let result = try await generator.image(at: CMTime(seconds: position, preferredTimescale: 60_000))
                frames[layer.id] = result.image
            } catch { missing = true }
        }
        guard !Task.isCancelled else { return }
        clips = frames
        failed = missing
        loading = false
    }
}

/// 编辑面板的小型双轨标尺。手势从按下时的快照计算，缩放或时长改变不会累积误差。
struct CaptionViewport {
    let start: Double
    let span: Double
    let width: CGFloat
    init(center: Double, span: Double, length: Double, width: CGFloat) {
        self.span = max(0.1, min(span, length))
        self.start = max(0, min(length - self.span, center - self.span / 2))
        self.width = max(1, width)
    }
    func x(_ time: Double) -> CGFloat { (time - start) * width / span }
    func time(_ x: CGFloat) -> Double { CaptionTiming.snapped(start + max(0, min(x, width)) * span / width) }
    func rect(_ item: SubtitleCue) -> CGRect {
        CGRect(x: x(item.start), y: 22, width: max(4, x(item.end) - x(item.start)), height: 21)
    }
    enum Target {
        case scrub
        case subtitle(SubtitleCue, SubtitleCue.Edit)
        case cue(StageCue)
        var pointer: StudioPointer {
            switch self {
            case .scrub: return .scrub
            case .cue, .subtitle(_, .move): return .openHand
            case .subtitle: return .resizeHorizontal
            }
        }
    }
    func hit(_ point: CGPoint, draft: CaptionDraft) -> Target {
        if (20...45).contains(point.y) {
            let t = time(point.x)
            let pad = 5 * span / width
            let items = draft.track.overlapping(from: t - pad, to: t + pad).filter { rect($0).contains(point) }
            if let item = items.first(where: { $0.id == draft.selection }) ?? items.last {
                let frame = rect(item)
                let grip = frame.width >= 18 ? min(7, frame.width / 4) : 0
                if grip > 0 && point.x <= frame.minX + grip { return .subtitle(item, .start) }
                if grip > 0 && point.x >= frame.maxX - grip { return .subtitle(item, .end) }
                return .subtitle(item, .move)
            }
        } else if point.y >= 46 {
            let position = start + point.x * span / width
            let status = StageCueStatus(draft.cues, at: position)
            let nearest = [status.current, status.next].compactMap { $0 }.min { abs($0.time - position) < abs($1.time - position) }
            if let nearest, abs(x(nearest.time) - point.x) < 10 {
                if let selected = draft.cue, selected.time == nearest.time { return .cue(selected) }
                return .cue(nearest)
            }
        }
        return .scrub
    }
    func drag(_ target: Target, location: CGFloat, delta: CGFloat, draft: inout CaptionDraft) {
        let shift = delta * span / width
        switch target {
        case .scrub: draft.time = time(location)
        case .subtitle(let item, let edit):
            let moved = item.adjusted(edit, delta: shift)
            draft.update(moved)
            draft.select(moved.id, at: edit == .end ? max(moved.start, moved.end - 0.001) : moved.start)
        case .cue(var item):
            item.time = CaptionTiming.snapped(item.time + shift)
            draft.update(item)
            draft.select(item.id, at: item.time)
        }
    }
}

private struct CaptionRuler: View {
    @Binding var draft: CaptionDraft
    @ObservedObject var audio: CaptionAudioPlayer
    let musicStart: Double
    let musicTrimStart: Double
    let onTogglePlay: () -> Void
    let onStep: (Double) -> Void
    let onSeek: (Double) -> Void
    @Binding var pasteShown: Bool
    @Binding var pasteText: String
    @Binding var pasteDuration: Double
    let onPaste: () -> Void
    @State private var span: Double?
    @State private var gesture: (CaptionViewport, CaptionViewport.Target)?
    private var visible: Double { min(span ?? draft.length, draft.length) }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Button(action: onTogglePlay) {
                    Image(systemName: audio.playing ? "pause.fill" : "play.fill").frame(width: 14)
                }
                .buttonStyle(StudioButtonStyle(primary: true, compact: true))
                .disabled(audio.duration <= 0)
                .accessibilityLabel(audio.playing ? L("暂停音频", "Pause audio") : L("播放音频", "Play audio"))
                .help(L("播放或暂停本页音频（Space）", "Play or pause slide audio (Space)"))

                Button { onStep(-0.1) } label: { Text("−0.1s").monospacedDigit() }
                    .buttonStyle(StudioButtonStyle(compact: true))
                    .help(L("播放头后退 0.1 秒", "Step playhead back 0.1 s"))
                Button { onStep(0.1) } label: { Text("+0.1s").monospacedDigit() }
                    .buttonStyle(StudioButtonStyle(compact: true))
                    .help(L("播放头前进 0.1 秒", "Step playhead forward 0.1 s"))

                Picker(L("倍速", "Speed"), selection: $audio.rate) {
                    Text("0.75×").tag(0.75)
                    Text("1.0×").tag(1.0)
                    Text("1.5×").tag(1.5)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 148)
                .disabled(audio.duration <= 0)
                .help(L("调整打点试听倍速", "Adjust audio spotting speed"))

                Spacer(minLength: 4)

                Text(L("[ 开始 · ] 结束并下条 · M 舞台提示", "[ Start · ] End & Next · M Cue"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(StudioStyle.faint)
                    .lineLimit(1)

                Button(L("批量粘贴台词…", "Paste Script…")) { pasteShown.toggle() }
                    .buttonStyle(StudioButtonStyle(compact: true))
                    .popover(isPresented: $pasteShown, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(L("批量粘贴台词", "Paste Script Lines")).font(.headline)
                            Text(L("每行拆分为一条字幕，从当前播放头顺序排布。", "Each non-empty line becomes a sequential subtitle starting at the playhead."))
                                .font(.caption).foregroundStyle(StudioStyle.muted)
                            TextEditor(text: $pasteText)
                                .font(.system(size: 13))
                                .frame(height: 120)
                                .padding(4)
                                .background(StudioStyle.surface)
                                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(StudioStyle.line))
                            HStack {
                                NumericBox(label: L("每条时长", "Duration"), value: $pasteDuration,
                                           range: 0.5...30, suffix: L("秒", "s"), digits: 1)
                                    .frame(width: 150)
                                Spacer()
                                Button(L("取消", "Cancel")) { pasteShown = false }
                                    .buttonStyle(StudioButtonStyle(compact: true))
                                Button(L("顺序插入", "Insert"), action: onPaste)
                                    .buttonStyle(StudioButtonStyle(primary: true, compact: true))
                                    .disabled(pasteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                        .padding(14)
                        .frame(width: 360)
                    }
            }.controlSize(.small)
            HStack(spacing: 6) {
                NumericBox(label: L("定位", "Seek"), value: Binding(get: { draft.time }, set: {
                    let next = CaptionTiming.snapped($0)
                    draft.time = next
                    onSeek(next)
                }), range: 0...CaptionTiming.limit, suffix: L("秒", "s"), digits: 3).frame(width: 142)
                Slider(value: Binding(
                    get: { draft.time },
                    set: {
                        let next = (max(0, min(draft.length, $0)) * 1000).rounded() / 1000
                        draft.time = next
                        onSeek(next)
                    }
                ), in: 0...draft.length).controlSize(.small).labelsHidden()
                    .accessibilityLabel(L("页面时间", "Slide time"))
                GlyphButton(icon: "minus.magnifyingglass", hint: L("缩小时间刻度", "Zoom out")) {
                    span = min(draft.length, visible * 2)
                }.disabled(visible >= draft.length)
                GlyphButton(icon: "plus.magnifyingglass", hint: L("放大时间刻度", "Zoom in")) {
                    span = max(0.5, visible / 2)
                }.disabled(visible <= 0.5)
                GlyphButton(icon: "arrow.left.and.right", hint: L("显示整页时间", "Fit slide")) { span = nil }
            }
            HStack(spacing: 7) {
                VStack(spacing: 9) {
                    Image(systemName: "captions.bubble").foregroundStyle(StudioStyle.accent)
                    Image(systemName: "flag.fill").foregroundStyle(StudioStyle.amber)
                }.frame(width: 19).padding(.top, 19).accessibilityHidden(true)
                GeometryReader { geometry in
                    let viewport = gesture?.0 ?? CaptionViewport(center: draft.time, span: visible,
                                                               length: draft.length, width: geometry.size.width)
                    Canvas { context, size in draw(&context, size: size, view: viewport) }
                        .clipped().contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { move in
                            let current = gesture ?? (viewport, viewport.hit(move.startLocation, draft: draft))
                            gesture = current
                            current.0.drag(current.1, location: move.location.x, delta: move.translation.width, draft: &draft)
                            if case .scrub = current.1 { onSeek(draft.time) }
                        }.onEnded { _ in gesture = nil })
                        .studioPointer(drag: gesture?.1.pointer) { point, _ in viewport.hit(point, draft: draft).pointer }
                        .accessibilityLabel(L("字幕与舞台提示双轨时间轴", "Subtitle and stage cue timeline"))
                        .help(L("拖动标尺定位，拖动字幕和旗标调整时间", "Scrub the ruler or drag subtitles and flags to retime them"))
                }
            }.frame(height: 70)
            cueStatus
        }
    }
    private var cueStatus: some View {
        let status = StageCueStatus(draft.cues, at: draft.time)
        let now = status.currentText ?? "—"
        let next = status.nextText ?? "—"
        let remaining = status.remaining.map { "−" + CaptionTiming.display($0) } ?? ""
        return HStack(spacing: 10) {
            Text(L("当前", "Now")).foregroundStyle(StudioStyle.muted)
            Text(now).lineLimit(1).help(now).frame(maxWidth: .infinity, alignment: .leading)
            Text(L("下条", "Next")).foregroundStyle(StudioStyle.muted)
            Text(next).lineLimit(1).help(next).frame(maxWidth: .infinity, alignment: .leading)
            Text(remaining).monospacedDigit().foregroundStyle(status.isWarning ? StudioStyle.danger : StudioStyle.amber)
        }.font(.system(size: 11.5, weight: .medium)).padding(.horizontal, 9).frame(height: 26)
            .background(StudioStyle.amber.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
            .accessibilityLabel(L("操作员预览，当前 \(now)，下一条 \(next) \(remaining)",
                                  "Operator preview, now \(now), next \(next) \(remaining)"))
    }
    private func draw(_ context: inout GraphicsContext, size: CGSize, view: CaptionViewport) {
        let width = size.width
        for y in [21.0, 46.0] {
            context.fill(Path(roundedRect: CGRect(x: 0, y: y, width: width, height: 23), cornerRadius: 4), with: .color(StudioStyle.field))
        }
        if !audio.peaks.isEmpty, audio.duration > 0 {
            let midY = 32.5
            var wave = Path()
            let pixels = max(1, Int(width))
            for px in 0..<pixels {
                let pageTime = view.start + (Double(px) / Double(pixels)) * view.span
                guard let peak = audio.peak(at: pageTime) else { continue }
                let amp = Double(min(1, max(0, peak))) * 9.5
                guard amp > 0.3 else { continue }
                wave.move(to: CGPoint(x: Double(px), y: midY - amp))
                wave.addLine(to: CGPoint(x: Double(px), y: midY + amp))
            }
            context.stroke(wave, with: .color(StudioStyle.teal.opacity(0.28)), lineWidth: 1)
        }
        for i in 0...5 {
            let x = width * Double(i) / 5
            let stamp = CaptionTiming.display(view.start + view.span * Double(i) / 5)
            let tick = Text(stamp).font(.system(size: 10).monospacedDigit()).foregroundColor(StudioStyle.faint)
            context.draw(tick, at: CGPoint(x: x, y: 9), anchor: i == 0 ? .leading : i == 5 ? .trailing : .center)
            context.fill(Path(CGRect(x: x, y: 19, width: 1, height: 50)), with: .color(StudioStyle.line))
        }
        let subtitles = draft.track.overlapping(from: view.start, to: view.start + view.span)
        for item in subtitles where item.id != draft.selection { draw(item, context: &context, view: view, selected: false) }
        if let selected = subtitles.first(where: { $0.id == draft.selection }) {
            draw(selected, context: &context, view: view, selected: true)
        }
        for item in StageCueStatus.visible(draft.cues, in: view.start...(view.start + view.span)) {
            let x = min(width - 3, max(3, view.x(item.time)))
            let selected = item.id == draft.selection
            let flag = Path { path in
                path.move(to: .init(x: x - 2, y: 65))
                path.addLine(to: .init(x: x - 2, y: 49))
                path.addLine(to: .init(x: x + 10, y: 53))
                path.addLine(to: .init(x: x, y: 58))
                path.addLine(to: .init(x: x, y: 65))
                path.closeSubpath()
            }
            context.fill(flag, with: .color(StudioStyle.amber.opacity(selected ? 1 : 0.62)))
            if selected { context.stroke(flag, with: .color(StudioStyle.amber), lineWidth: 1.4) }
        }
        let head = min(width - 1, max(0, view.x(draft.time)))
        context.fill(Path(CGRect(x: head, y: 17, width: 1.5, height: 52)), with: .color(StudioStyle.danger))
    }
    private func draw(_ item: SubtitleCue, context: inout GraphicsContext, view: CaptionViewport, selected: Bool) {
        let rect = view.rect(item)
        let shape = Path(roundedRect: rect, cornerRadius: 4)
        let color = draft.track.enabled ? StudioStyle.accent : StudioStyle.faint
        context.fill(shape, with: .color(color.opacity(selected ? 1 : 0.30)))
        context.stroke(shape, with: .color(color.opacity(0.8)), lineWidth: 0.8)
        guard rect.width > 23 else { return }
        if selected {
            for x in [rect.minX + 4, rect.maxX - 5] {
                context.fill(Path(CGRect(x: x, y: 27, width: 1, height: 11)), with: .color(.white))
            }
        }
        if rect.width > 43 {
            let label = Text(String(item.text.prefix(40))).font(.system(size: 10.5)).foregroundColor(selected ? .white : StudioStyle.muted)
            context.drawLayer { layer in
                layer.clip(to: Path(rect.insetBy(dx: 8, dy: 0)))
                layer.draw(label, at: CGPoint(x: max(8, rect.minX + 8), y: rect.midY), anchor: .leading)
            }
        }
    }
}
