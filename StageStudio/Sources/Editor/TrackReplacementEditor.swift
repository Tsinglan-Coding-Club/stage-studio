import SwiftUI
import AppKit
import UniformTypeIdentifiers

private enum MusicSection: String, CaseIterable {
    case versions = "原曲与版本", alignment = "首拍与速度图", loop = "循环范围", checks = "入场与曲尾", history = "替换记录"

    var title: String {
        switch self {
        case .versions: return L(rawValue, "Versions")
        case .alignment: return L(rawValue, "First Beat & Tempo")
        case .loop: return L(rawValue, "Loop Range")
        case .checks: return L(rawValue, "Entry & End")
        case .history: return L(rawValue, "History")
        }
    }
}

private enum TrackReplacementNotice {
    case trackRemoved, missingOriginal, multipleFiles, unreadableDrop, invalidOriginal
    case invalidFile(String), applyFailed(String)

    var message: String {
        switch self {
        case .trackRemoved: return L("当前音轨已移除，请关闭后重新选择。", "This track has been removed. Close this window and choose another track.")
        case .missingOriginal: return L("找不到原曲。可选择其他文件替换，或关闭后在素材库重新定位。", "Original track missing. Choose a replacement or close this window and relink it in the asset library.")
        case .multipleFiles: return L("一次只能拖入一个音频文件。", "Drop one audio file at a time.")
        case .unreadableDrop: return L("无法读取拖入的文件。请点「选择文件」从本机打开。", "Could not read the dropped file. Use Choose File to open it from this Mac.")
        case .invalidOriginal: return L("原曲无法解码。请选择新文件，或在素材库重新定位原曲。", "Could not decode the original track. Choose a new file or relink the original in the asset library.")
        case .invalidFile(let filename): return L("无法解码「\(filename)」。原曲未变。请检查文件或重新导出为 WAV、AIFF、MP3 或 M4A。", "Could not decode “\(filename)”. The original is unchanged. Check the file or export it again as WAV, AIFF, MP3 or M4A.")
        case .applyFailed(let reason): return L("未替换音乐。\(reason)", "Music was not replaced. \(reason)")
        }
    }
}

/// 虚线以内都可打开文件选择器。拖放仍交给换曲面板的统一处理入口。
struct TrackFileChoice: View {
    let height: CGFloat
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            Label(L("拖入音频，或选择文件…", "Drop audio here or choose a file…"),
                  systemImage: "square.and.arrow.down")
                .foregroundStyle(StudioStyle.accent)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(StudioStyle.panel, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6)
            .strokeBorder(StudioStyle.line, style: StrokeStyle(dash: [5, 4]))
            .allowsHitTesting(false))
        .studioRowHover(radius: 6)
        .studioPointer(.pointingHand)
    }
}

struct TrackReplacementEditor: View {
    @ObservedObject var model: EditorStore
    let layerID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var section = MusicSection.versions
    @State private var draftHistory = TrackReplacementDraftHistory()
    private var draft: TrackReplacementDraft {
        get { draftHistory.value }
        nonmutating set { draftHistory.value = newValue }
    }
    private var fields: Binding<TrackReplacementDraft> { $draftHistory.value }
    @State private var originalBeat = 0.0
    @State private var original: TrackReplacementCandidate?
    @State private var candidate: TrackReplacementCandidate?
    @State private var originalError: TrackReplacementNotice?
    @State private var error: TrackReplacementNotice?
    @State private var loadingName: String?
    @State private var applying = false
    @State private var targeted = false
    @State private var fitEach = false
    @State private var pageID: UUID?
    @State private var baseline: StageProject?
    @State private var originalTask: Task<Void, Never>?
    @State private var candidateTask: Task<Void, Never>?
    @State private var commitTask: Task<Void, Never>?
    @State private var restore: TrackReplacementRecord?
    @State private var originalAudio = ScoreAudio()
    @State private var candidateAudio = ScoreAudio()

    private var page: StagePage { model.project.pages.first { $0.id == pageID } ?? model.page }
    private var layer: StageLayer? { page.layers.first { $0.id == layerID } }
    private var originalName: String { model.project.assets.first { $0.id == layer?.assetID }?.name ?? L("未设置音乐", "No music assigned") }
    private var references: [StagePage] {
        TrackReplacementPlan.pages(in: model.project, pageID: page.id, layerID: layerID, shared: true)
    }
    private var affected: [StagePage] { draft.shared ? references : [page] }
    private var issues: [TrackReplacementIssue] {
        guard let candidate, let layer else { return [] }
        return draft.issues(pages: affected, selected: layer, duration: candidate.duration)
    }
    private var canApply: Bool {
        candidate != nil && loadingName == nil && !applying && error == nil && model.player == nil && layer != nil && issues.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Line()
            HStack(spacing: 0) {
                sidebar
                Line(vertical: true)
                VStack(spacing: 0) {
                    GeometryReader { geo in
                        ScrollView {
                            panel(compact: geo.size.height < 440)
                                .padding(.horizontal, 24).padding(.vertical, 16)
                        }.id(section)
                    }
                    if section != .history || error != nil { status.padding(.horizontal, 24).padding(.bottom, 16) }
                }
            }.disabled(applying)
        }
        .frame(minWidth: 820, idealWidth: 1040, maxWidth: 1240, minHeight: 370, idealHeight: studioSheetHeight(675), maxHeight: 840)
        .studioPanel()
        .overlay { if targeted { RoundedRectangle(cornerRadius: 10).strokeBorder(StudioStyle.accent, lineWidth: 3).allowsHitTesting(false) } }
        .onDrop(of: [UTType.fileURL], isTargeted: $targeted, perform: acceptDrop)
        .onAppear(perform: start)
        .onDisappear(perform: close)
        .onChange(of: section) { _, _ in stop() }
        .alert(L("恢复替换前的版本？", "Restore the previous version?"), isPresented: Binding(get: { restore != nil }, set: { if !$0 { restore = nil } }), presenting: restore) { record in
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("恢复版本", "Restore")) { revert(record) }
        } message: { record in
            Text(L("将恢复「\(record.title)」替换前的音乐和设置，共 \(record.before.count) 页。当前换曲草稿会关闭，可在编辑器中撤销恢复。", "Restore the music and settings from before “\(record.title)” was applied? Affected slides — \(record.before.count). The current draft will close. You can undo this in the editor."))
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform").font(.title2).foregroundStyle(StudioStyle.accent)
            Text(L("替换音乐  /  \(page.name)", "Replace Music  /  \(page.name)")).font(.system(size: 16, weight: .semibold)).lineLimit(1).help(page.name)
            Text([model.actScene?.0.name, layer?.name].compactMap { $0 }.joined(separator: "  ·  "))
                .font(.callout).foregroundStyle(StudioStyle.muted).lineLimit(1)
            Spacer()
            GlyphButton(icon: "arrow.uturn.backward", hint: L("撤销草稿更改  ⌘Z", "Undo Draft Change  ⌘Z")) {
                stop()
                draftHistory.undo()
            }.disabled(applying || !draftHistory.canUndo).keyboardShortcut("z", modifiers: .command)
            GlyphButton(icon: "arrow.uturn.forward", hint: L("重做草稿更改  ⇧⌘Z", "Redo Draft Change  ⇧⌘Z")) {
                stop()
                draftHistory.redo()
            }.disabled(applying || !draftHistory.canRedo).keyboardShortcut("z", modifiers: [.command, .shift])
            Button(L("取消", "Cancel")) { dismiss() }.buttonStyle(StudioButtonStyle()).fixedSize().keyboardShortcut(.cancelAction)
            Button(L("选择文件…", "Choose File…"), action: choose).buttonStyle(StudioButtonStyle()).fixedSize()
                .keyboardShortcut("o", modifiers: [.command, .shift]).help(L("选择音频文件（⇧⌘O）", "Choose Audio File (⇧⌘O)")).disabled(applying)
            Button(L("应用替换", "Replace"), action: apply).buttonStyle(StudioButtonStyle(primary: true)).fixedSize()
                .keyboardShortcut(.return, modifiers: .command).help(L("应用替换（⌘↩）", "Replace Music (⌘↩)")).disabled(!canApply)
        }.padding(.horizontal, 18).frame(height: 56).background(StudioStyle.field)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("音乐", "Music")).font(.system(size: 12, weight: .semibold)).foregroundStyle(StudioStyle.muted)
                .padding(.horizontal, 12).padding(.bottom, 6)
            ForEach(MusicSection.allCases, id: \.self) { item in
                let selected = section == item
                Button {
                    section = item
                } label: {
                    HStack {
                        Text(item == .alignment && draft.tempo == nil ? L("首拍与速度", "First Beat & Tempo") : item.title)
                        Spacer(minLength: 0)
                        if item == .checks && !issues.isEmpty { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(StudioStyle.amber) }
                    }.font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .padding(.horizontal, 12).frame(height: 34).contentShape(Rectangle())
                        .foregroundStyle(selected ? StudioStyle.accent : StudioStyle.white)
                        .background(selected ? StudioStyle.accent.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 6)
            ViewThatFits(in: .vertical) {
                VStack(alignment: .leading, spacing: 10) {
                    Line()
                    Text(L("导入音频", "Import Audio")).font(.headline)
                    Text(L("将音频拖到窗口，或从本机选择文件。", "Drop audio here or choose a file on this Mac.")).studioText().lineSpacing(3)
                    Text("WAV  AIFF  MP3  M4A").font(.caption).foregroundStyle(StudioStyle.muted)
                }.padding(.horizontal, 10).padding(.bottom, 6)
                Text(L("可直接拖入音频", "Drop audio here")).studioText().padding(.leading, 10)
            }
        }.padding(.horizontal, 10).padding(.vertical, 16).frame(width: StudioLanguage.isEnglish ? 184 : 165).background(StudioStyle.panel)
    }

    @ViewBuilder private func panel(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 16) {
            switch section {
            case .versions:
                HStack {
                    Text(L("对照两个版本", "Compare")).font(.system(size: 17, weight: .semibold))
                    Spacer()
                    if candidate != nil && original != nil {
                        Button(fitEach ? L("各自铺满", "Fit Each") : L("等时对照", "Same Scale")) { fitEach.toggle() }
                            .buttonStyle(.plain).foregroundStyle(StudioStyle.accent).font(.callout)
                            .help(fitEach ? L("切换到相同时间刻度", "Use the same time scale for both tracks") : L("将每个波形铺满各自的轨道", "Fit each waveform to the full width of its track"))
                    }
                    if draft.tempo != nil {
                        Picker(L("替换方式", "Replacement mode"), selection: Binding(get: { draft.mode }, set: { draft.selectMode($0) })) {
                            ForEach(TrackReplacementDraft.Mode.allCases, id: \.self) { Text($0.title).tag($0) }
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 338)
                    }
                }
                waveform(false, compact: compact)
                waveform(true, compact: compact)
                analysisControls
                Line()
                HStack(spacing: 10) {
                    beatField
                    if let tempo = draft.tempo {
                        Text("\(tempo.meter)/4").monospacedDigit().foregroundStyle(StudioStyle.muted)
                    }
                    Spacer(minLength: 4)
                    scope
                }
                if draft.mode == .rebuild {
                    Label(L("重写会清空原有分谱、旋律、变速点、定位点及排练选段，保留画面与入场。", "A new score clears the original parts, melody, tempo points, anchors and rehearsal range. Visuals and entry bars stay in place."), systemImage: "exclamationmark.triangle").foregroundStyle(StudioStyle.amber)
                } else {
                    Text(draft.tempo == nil ? L("点击波形定位试听，拖动新版红线调整首拍。", "Click a waveform to seek. Drag the red line on the new track to set the first beat.") :
                        L("保留分谱与入场。点击波形定位试听，拖动新版红线调整首拍。", "Parts and entry bars stay in place. Click a waveform to seek. Drag the red line on the new track to set the first beat.")).studioText()
                }
                if draft.shared { Text(L("其他音乐轨仅更换音频，各自保留首拍、速度、分谱和循环。可在「入场与曲尾」查看所有受影响页面。", "Other tracks keep their first beat, tempo, parts and loops. See Entry & End for all affected slides.")).studioText() }
            case .alignment:
                Text(draft.tempo == nil ? L("首拍与速度", "First Beat & Tempo") : section.title).font(.title3.bold())
                waveform(true, compact: compact)
                analysisControls
                HStack {
                    beatField
                    Button(L("使用试听位置", "Use Playhead")) { draft.absoluteFirstBeat = candidateAudio.position }.disabled(candidate == nil)
                    Button(L("还原首拍", "Reset First Beat")) { draft.absoluteFirstBeat = originalBeat }
                }
                Text(L("拖动新版红线标记首拍，或用微调按钮每次移动 1 毫秒。", "Drag the red line on the new track to mark the first beat, or use the stepper to adjust it by 1 ms.")).studioText()
                if let tempo = Binding(fields.tempo) { ReplacementTempoEditor(tempo: tempo) }
            case .loop:
                Text(L("演出循环", "Show Loop")).font(.title3.bold())
                waveform(true, compact: compact)
                Toggle(L("循环播放选段", "Loop selected range"), isOn: fields.loop)
                loopFields.disabled(!draft.loop)
            case .checks:
                checks
            case .history:
                history
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var analysisControls: some View {
        HStack(spacing: 12) {
            ScoreBeatAnalysisButton(url: candidate?.url, duration: candidate?.duration ?? 0,
                                    pointCount: draft.tempo?.points.count ?? 0, stop: stop) { suggestion, use in
                draft.adopt(suggestion, use: use)
            }
            if section == .alignment && draft.tempo == nil {
                if let bpm = Binding(fields.trackBPM) {
                    NumericBox(label: L("速度", "Tempo"), value: bpm, range: 1...1000, suffix: "BPM", digits: 3)
                        .frame(width: 168)
                    Button(L("清除速度", "Clear Tempo")) { draft.trackBPM = nil }
                        .help(L("此音轨不再指定固定速度。首拍保持不变。", "Remove the fixed tempo for this track and keep the first beat."))
                } else {
                    Button(L("手动设定速度", "Set Tempo Manually")) { draft.trackBPM = 120 }
                        .help(L("从 120 BPM 开始调整", "Start editing at 120 BPM"))
                }
            } else if let bpm = draft.initialBPM {
                Text(String(format: "%.2f BPM", bpm)).font(.callout.monospacedDigit()).foregroundStyle(StudioStyle.white)
            }
            if let tempo = draft.tempo, !tempo.points.isEmpty {
                Text(L("已有 \(tempo.points.count) 个速度点", "Tempo points · \(tempo.points.count)"))
                    .font(.caption).foregroundStyle(StudioStyle.muted)
            }
            Spacer(minLength: 0)
        }
        .help(L("分析新版音频。采用结果后可在此草稿中撤销，应用替换后才会写入工程。", "Analyze the new track. You can undo changes in this draft. They are saved to the show when you replace the track."))
    }

    private var beatField: some View {
        HStack(spacing: 5) {
            NumericBox(label: L("新版首拍", "New first beat"), value: fields.absoluteFirstBeat, range: 0...86400, suffix: L("秒", "s"), digits: 3).frame(width: StudioLanguage.isEnglish ? 189 : 155)
            Stepper(L("首拍微调", "Adjust first beat"), value: fields.absoluteFirstBeat, in: 0...86400, step: 0.001).labelsHidden().help(L("每次移动 1 毫秒", "Adjust by 1 ms"))
        }
    }

    private var scope: some View {
        let count = references.flatMap(\.layers).filter { $0.kind == .music && $0.assetID == layer?.assetID }.count
        return Picker(L("替换范围", "Scope"), selection: fields.shared) {
            Text(draft.tempo == nil ? L("仅当前音轨", "This Track Only") : L("仅当前游戏副本", "This Game Copy Only")).tag(false)
            Text(L("全部音乐引用（\(references.count) 页 · \(count) 轨）", "All Uses (Slides \(references.count) · Tracks \(count))")).tag(true)
        }.frame(width: StudioLanguage.isEnglish ? 286 : 254).disabled(count < 2)
    }

    private var loopFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                NumericBox(label: L("循环起点", "Loop start"), value: fields.loopStart, range: 0...86400, suffix: L("秒", "s"), digits: 3).frame(width: 180)
                Button(L("设为试听位置", "Use Playhead")) { draft.loopStart = candidateAudio.position }.disabled(candidate == nil)
            }
            HStack {
                NumericBox(label: L("循环终点", "Loop end"), value: Binding(get: { draft.loopEnd ?? candidate?.duration ?? original?.duration ?? 0 }, set: { draft.loopEnd = $0 }),
                           range: 0...86400, suffix: L("秒", "s"), digits: 3).frame(width: 180)
                Button(L("设为试听位置", "Use Playhead")) { draft.loopEnd = candidateAudio.position }.disabled(candidate == nil)
                Button(L("跟随曲尾", "Use Track End")) { draft.loopEnd = nil }.disabled(draft.loopEnd == nil)
            }
            Stepper(L("播放次数    \(draft.loopCount == 0 ? "等待人工放行" : "\(draft.loopCount) 次")", "Play count    \(draft.loopCount == 0 ? "Until released" : String(draft.loopCount))"), value: fields.loopCount, in: 0...99999)
            Text(L("先播放入点至循环起点的引子。达到指定次数或人工放行后，从循环终点续播至曲尾。", "Playback begins at the in point. After the last loop or manual release, the track plays from the loop end to the end of the file.")).studioText()
        }
    }

    private var checks: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Text(MusicSection.checks.title).font(.title3.bold()); Spacer(); scope }
            if draft.tempo != nil { Toggle(L("正式段使用剩余的完整小节", "Use all remaining full bars for the round"), isOn: fields.wholeSong) }
            Text(L("本次涉及 \(affected.count) 页", "Affected Slides (\(affected.count))")).font(.headline)
            ForEach(affected) { item in
                let problems = issues.filter { $0.pageID == item.id }
                HStack {
                    Text(pageTitle(item)).fontWeight(.medium)
                    Spacer()
                    if let problem = problems.first {
                        Button(L("关闭并定位到此页", "Close and Go to Slide")) {
                            dismiss()
                            model.selectPage(problem.pageID)
                            model.selectLayer(problem.layerID)
                            model.showInspector = true
                        }.fixedSize().disabled(model.player != nil).help(L("关闭未应用的草稿，选中需要修正的音轨", "Discard the draft and select the track that needs attention"))
                    }
                }
                ForEach(Array(problems.enumerated()), id: \.offset) { _, problem in
                    Text(problem.message).foregroundStyle(StudioStyle.amber).textSelection(.enabled)
                }
                Line()
            }
            Text(L("可返回首拍或循环设置继续调整。定位到页面会关闭未应用的草稿，保留工程原样。", "Adjust the first beat or loop settings here. Going to a slide discards this draft and leaves the show unchanged.")).studioText()
        }
    }

    private func previousFiles(_ record: TrackReplacementRecord) -> String {
        var names: [String] = []
        for page in record.before {
            guard let after = record.after.first(where: { $0.id == page.id }) else { continue }
            for layer in page.layers where layer.kind == .music {
                guard let id = layer.assetID, after.layers.first(where: { $0.id == layer.id })?.assetID != id,
                      let name = model.project.assets.first(where: { $0.id == id })?.name else { continue }
                if !names.contains(name) { names.append(name) }
            }
        }
        return names.isEmpty ? L("先前版本", "Previous version") : names.joined(separator: L("、", ", "))
    }

    private func pageTitle(_ page: StagePage) -> String {
        guard let i = model.project.pages.firstIndex(where: { $0.id == page.id }) else { return page.name + L("（已移除）", " (removed)") }
        return L("第 \(i + 1) 页 · \(page.name)", "Slide \(i + 1) · \(page.name)")
    }

    private var history: some View {
        let records = (model.project.trackReplacementHistory ?? []).reversed()
        return VStack(alignment: .leading, spacing: 16) {
            Text(L("此工程的替换记录", "Replacement History")).font(.title3.bold())
            if records.isEmpty { Text(L("还没有替换记录。应用替换后，原曲和当时的设置会保存在这里。", "No replacements yet. When you replace music, the original track and its settings appear here.")).studioText() }
            ForEach(records) { record in
                let ready = record.canRevert(in: model.project)
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("\(previousFiles(record))  →  \(record.title)").font(.headline)
                        Text(record.before.map(pageTitle).joined(separator: L("、", ", "))).foregroundStyle(StudioStyle.muted)
                        Text(record.date.formatted(.dateTime.year().month().day().hour().minute().locale(Locale(identifier: L("zh_CN", "en_US"))))).font(.caption)
                        if !ready { Text(L("页面已更改、已移除或已恢复。为保护后续编辑，无法直接恢复。", "A slide has changed, been removed or already been restored. Restoring this version would overwrite later edits.")).studioText() }
                    }.textSelection(.enabled)
                    Spacer()
                    Button(L("恢复替换前版本", "Restore Previous")) { restore = record }.buttonStyle(StudioButtonStyle()).fixedSize().disabled(!ready || model.player != nil)
                }
                Line()
            }
        }
    }

    private var status: some View {
        let problems = issues
        let warning = error != nil || !problems.isEmpty
        let color = warning ? StudioStyle.amber : StudioStyle.accent
        return HStack(spacing: 10) {
            if applying || loadingName != nil { ProgressView().controlSize(.small) }
            else { Image(systemName: warning ? "exclamationmark.triangle" : candidate == nil ? "music.note" : "checkmark.circle") }
            if let error {
                Text(error.message).lineLimit(3).help(error.message).textSelection(.enabled)
                Spacer()
                Button(L("重新选择…", "Choose Again…"), action: choose).buttonStyle(StudioButtonStyle(compact: true)).fixedSize()
            }
            else if applying { Text(L("正在复制并校验音频…", "Copying and verifying audio…")) }
            else if let loadingName { Text(L("正在读取「\(loadingName)」并生成波形…", "Reading “\(loadingName)” and building the waveform…")).lineLimit(2) }
            else if let problem = problems.first {
                Text(problem.message).lineLimit(2).help(problem.message)
                Spacer()
                Button(L("查看 \(problems.count) 项冲突", "Review Issues (\(problems.count))")) { section = .checks }
                    .buttonStyle(StudioButtonStyle(compact: true)).fixedSize().disabled(section == .checks)
            } else if let candidate {
                Text(L("可以替换", "Ready")).fontWeight(.semibold)
                if let tempo = draft.tempo, let count = tempo.capacity(duration: candidate.duration, firstBeat: draft.firstBeat, rebuilding: draft.mode == .rebuild) {
                    Text(L("最早开局可容纳 \(count) 个正式小节，\(tempo.players) 位玩家均可加入。", "Earliest start — \(count) full \(count == 1 ? "bar" : "bars"). \(tempo.players == 1 ? "The player can join." : "All \(tempo.players) players can join.")"))
                } else { Text(L("已检查播放段、循环和翻页标记。", "Playback range, loops and advance markers checked.")) }
            } else { Text(L("拖入或选择音频开始对照。应用替换后，工程会保留原曲和设置。", "Drop audio here or choose a file to compare. The original track and settings stay in the show.")) }
        }.font(.callout).foregroundStyle(color).padding(.horizontal, 14).padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .background(color.opacity(0.075), in: RoundedRectangle(cornerRadius: 7))
    }

    @ViewBuilder private func waveform(_ editable: Bool, compact: Bool) -> some View {
        let track = editable ? candidate : original
        let height: CGFloat = compact ? 65 : 91
        if let track {
            ReplacementWaveform(track: track, title: editable ? track.url.lastPathComponent : originalName,
                                audio: editable ? candidateAudio : originalAudio, other: editable ? originalAudio : candidateAudio,
                                beat: editable ? fields.absoluteFirstBeat : .constant(originalBeat), editable: editable,
                                duration: fitEach || section != .versions ? track.duration : max(original?.duration ?? 0, candidate?.duration ?? 0), height: height)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(editable ? L("新版", "New Track") : L("原版  /  \(originalName)", "Original  /  \(originalName)")).fontWeight(.medium).lineLimit(1)
                if editable && loadingName == nil {
                    TrackFileChoice(height: height, choose: choose).disabled(applying)
                } else {
                    HStack(spacing: 10) {
                        if !editable, let originalError {
                            Text(originalError.message).foregroundStyle(StudioStyle.amber).textSelection(.enabled)
                        } else {
                            ProgressView().controlSize(.small)
                            Text(L("正在生成\(editable ? "新版" : "原版")波形…", "Building the \(editable ? "new" : "original") waveform…")).foregroundStyle(StudioStyle.muted)
                        }
                    }.padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: height)
                        .background(StudioStyle.panel, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioStyle.line, style: StrokeStyle(dash: [5,4])))
                }
            }
        }
    }

    private func start() {
        guard pageID == nil else { return }
        pageID = model.pageID
        baseline = model.project
        guard let layer else { error = .trackRemoved; return }
        draftHistory = TrackReplacementDraftHistory(TrackReplacementDraft(page: page, layer: layer))
        originalBeat = draft.absoluteFirstBeat
        guard let id = layer.assetID, let url = model.assets.url(id) else {
            originalError = .missingOriginal
            return
        }
        originalTask = read(url, originalTrack: true)
    }

    private func stop() { originalAudio.stop(); candidateAudio.stop() }
    private func close() {
        originalTask?.cancel(); candidateTask?.cancel(); commitTask?.cancel()
        originalAudio.close(); candidateAudio.close()
    }
    private func choose() {
        stop()
        let panel = NSOpenPanel()
        panel.title = L("选择音频文件", "Choose Audio File")
        panel.prompt = L("选择", "Choose")
        panel.allowedContentTypes = [.wav, .aiff, .mp3, .mpeg4Audio]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { load(url) }
    }
    private func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !applying, let provider = providers.first else { return false }
        guard providers.count == 1 else { error = .multipleFiles; return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            Task { @MainActor in
                guard !applying else { return }
                if let url, url.isFileURL { load(url) }
                else { error = .unreadableDrop }
            }
        }
        return true
    }
    private func load(_ url: URL) {
        stop()
        candidateTask?.cancel()
        candidateAudio.load(nil)
        candidateAudio.error = nil
        candidateAudio.position = 0
        candidate = nil
        loadingName = url.lastPathComponent
        error = nil
        section = .versions
        candidateTask = read(url, originalTrack: false)
    }
    private func read(_ url: URL, originalTrack: Bool) -> Task<Void, Never> {
        Task {
            let task = Task.detached(priority: .userInitiated) { try TrackReplacementCandidate.read(url) }
            let result = await withTaskCancellationHandler { await task.result } onCancel: { task.cancel() }
            guard !Task.isCancelled else { return }
            if !originalTrack { loadingName = nil }
            switch result {
            case .success(let track):
                if originalTrack { original = track } else { candidate = track }
                if let original, let candidate {
                    fitEach = min(original.duration, candidate.duration) < max(original.duration, candidate.duration) * 0.4
                }
            case .failure:
                if originalTrack { originalError = .invalidOriginal }
                else { error = .invalidFile(url.lastPathComponent) }
            }
        }
    }
    private func apply() {
        guard canApply, let candidate, let layer else { return }
        stop()
        let before = affected, store = model.assets.store
        let settings = draft
        applying = true; error = nil
        commitTask = Task {
            defer { applying = false }
            do {
                let copy = Task.detached(priority: .userInitiated) { try candidate.copyVerified(to: store) }
                let asset = try await withTaskCancellationHandler { try await copy.value } onCancel: { copy.cancel() }
                try Task.checkCancellation()
                guard model.project == baseline, model.player == nil else {
                    throw StudioError.invalid(L("工程已更改或正在放映。请关闭本面板，结束放映后重新打开。", "The show changed or is playing. Close this window and reopen it after playback stops."))
                }
                let after = try before.map { try settings.revised($0, selected: layer, assetID: asset.id) }
                let record = TrackReplacementRecord(title: asset.name, before: before, after: after)
                model.editDocument(L("替换音乐", "Replace Music"), media: [asset]) { project in
                    for page in after { if let location = project.locate(page.id) { project[location] = page } }
                    project.trackReplacementHistory = (project.trackReplacementHistory ?? []) + [record]
                }
                dismiss()
            } catch {
                if !Task.isCancelled { self.error = .applyFailed(error.localizedDescription) }
            }
        }
    }
    private func revert(_ record: TrackReplacementRecord) {
        guard record.canRevert(in: model.project), model.player == nil else { return }
        model.editDocument(L("恢复音乐版本", "Restore Music Version")) { project in
            for page in record.before { if let location = project.locate(page.id) { project[location] = page } }
        }
        dismiss()
    }
}

private struct ReplacementTempoEditor: View {
    @Binding var tempo: ReplacementTempo
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Line()
            HStack {
                Text(L("速度图", "Tempo Map")).font(.headline)
                NumericBox(label: L("初始速度", "Initial tempo"), value: $tempo.bpm, range: 1...600, suffix: "BPM").frame(width: StudioLanguage.isEnglish ? 179 : 160)
                    .disabled(tempo.points.first?.beat == 0)
                Text(L("横轴为四分拍。双击添加变速点，拖动调整拍位与速度。", "The horizontal axis shows quarter notes. Double-click to add a point. Drag to change its beat and tempo.")).studioText()
            }
            ScoreTempoGraph(points: $tempo.points, bpm: $tempo.bpm).frame(height: 126)
            ForEach(tempo.points.indices, id: \.self) { i in
                HStack {
                    NumericBox(label: L("拍位", "Beat"), value: $tempo.points[i].beat, range: 0...1_000_000).frame(width: 134)
                    NumericBox(label: L("速度", "Tempo"), value: $tempo.points[i].bpm, range: 1...600, suffix: "BPM").frame(width: 154)
                    Toggle(L("渐变至下一点", "Ramp to next point"), isOn: $tempo.points[i].rampToNext)
                    Button(L("删除", "Delete")) { tempo.points.remove(at: i) }
                }
            }
        }
    }
}

/// 试听位置只刷新这一行，避免音频计时器不断重建所有游戏的校验结果。
struct ReplacementWaveAxis {
    enum Target: Equatable {
        case seek, beat, reset
        var pointer: StudioPointer {
            switch self {
            case .seek: return .scrub
            case .beat: return .resizeHorizontal
            case .reset: return .crosshair
            }
        }
        var label: String {
            switch self {
            case .seek: return L("定位试听", "Seek")
            case .beat: return L("拖动新版首拍", "Drag to move first beat")
            case .reset: return L("点击重设首拍", "Click to reset first beat")
            }
        }
    }
    let editable: Bool
    let beat, trackDuration, duration, width: Double
    var invalidBeat: Bool { !(beat >= 0 && beat < trackDuration) }
    var waveWidth: Double { width * trackDuration / duration }
    var marker: Double { min(width - 1, max(1, beat / duration * width)) }

    func target(at x: Double) -> Target? {
        guard duration > 0, trackDuration > 0, width > 0, x >= 0, x <= waveWidth else {return nil}
        guard editable else {return .seek}
        if invalidBeat {return .reset}
        return abs(x - marker) <= 11 ? .beat : .seek
    }
    func seconds(at x: Double, for target: Target) -> Double {
        let seconds = max(0, min(trackDuration, duration * x / max(1,width)))
        if target == .seek {return seconds}
        return max(0, min(trackDuration - 0.001, (seconds * 1000).rounded() / 1000))
    }
}

private struct ReplacementWaveform: View {
    let track: TrackReplacementCandidate
    let title: String
    @ObservedObject var audio: ScoreAudio
    let other: ScoreAudio
    @Binding var beat: Double
    let editable: Bool
    let duration: Double
    let height: CGFloat
    @State private var hoverX: Double?
    @State private var dragging: ReplacementWaveAxis.Target?
    @State private var originalBeat = 0.0
    @State private var previewBeat: Double?
    @State private var resume = false
    @State private var stopAt: Double?
    private var color: Color { editable ? StudioStyle.accent : StudioStyle.muted }
    private var name: String { editable ? L("新版", "New Track") : L("原版", "Original") }
    private var playing: Bool { audio.playing || audio.wantsPlayback }
    private var playbackAction: String {
        playing ? L("暂停\(name)", "Pause \(name)") : L("试听\(name)", "Preview \(name)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 9) {
                Button(action: toggle) {
                    Image(systemName: playing ? "pause.fill" : "play.fill").frame(width: 22, height: 24).contentShape(Rectangle())
                }.buttonStyle(.plain).keyboardShortcut(.space, modifiers: editable ? [] : .option)
                    .accessibilityLabel(playbackAction)
                    .help(playbackAction + (editable ? L("（空格）", " (Space)") : L("（⌥空格）", " (⌥Space)")))
                Text("\(name)  /  \(title)").fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(title)
                Spacer(minLength: 2)
                Button(L("试听首拍", "Preview First Beat"), action: audition).buttonStyle(.plain).font(.callout).fixedSize()
                    .disabled(!(0..<track.duration).contains(beat)).help(L("从首拍前 1 秒开始，试听约 4 秒", "Preview about 4 seconds, starting 1 second before the first beat"))
                Text("\(time(audio.position))  /  \(time(track.duration))").font(.system(size: 12, design: .monospaced)).fixedSize()
            }.foregroundStyle(color)
            GeometryReader { geo in
                let axis = ReplacementWaveAxis(editable:editable, beat:previewBeat ?? beat, trackDuration:track.duration,
                                               duration:duration, width:geo.size.width)
                let target = dragging ?? hoverX.flatMap {axis.target(at:$0)}
                Canvas { context, size in draw(&context, size, axis:axis, target:target) }
                    .contentShape(Rectangle())
                    .onContinuousHover {phase in switch phase {case .active(let point): hoverX=point.x; case .ended: hoverX=nil}}
                    .onDisappear { hoverX=nil; dragging=nil; resume=false; previewBeat=nil }
                    .studioPointer(drag:dragging?.pointer) {point,_ in axis.target(at:point.x)?.pointer}
                    .help((target?.label ?? (editable ? L("拖动新版红线调整首拍，点击波形定位试听", "Drag the red line to set the first beat. Click the waveform to seek.") : L("点击原版波形定位试听", "Click the original waveform to seek")))
                        + L("（← / → 每次 1 秒）", " (← / → by 1 s)"))
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        guard let intent = dragging ?? axis.target(at:value.startLocation.x) else {return}
                        if dragging == nil {
                            dragging = intent
                            originalBeat = beat
                            resume = playing
                            if playing { audio.stop() }
                            stopAt = nil
                        }
                        switch intent {
                        case .seek: audio.position = axis.seconds(at:value.location.x,for:.seek)
                        case .reset: previewBeat = axis.seconds(at:value.location.x,for:.reset)
                        case .beat:
                            guard value.translation.width != 0 else { previewBeat = nil; return }
                            let x = originalBeat / duration * axis.width + value.translation.width
                            previewBeat = axis.seconds(at:x,for:.beat)
                        }
                    }.onEnded { _ in
                        if let previewBeat { beat = previewBeat }
                        previewBeat = nil
                        if resume { play() }
                        dragging = nil; resume = false
                    })
            }.frame(height: height).background(StudioStyle.panel, in: RoundedRectangle(cornerRadius: 5))
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .focusable()
                .onKeyPress(.leftArrow) { seek(by: -1); return .handled }
                .onKeyPress(.rightArrow) { seek(by: 1); return .handled }
                .accessibilityElement().accessibilityLabel(L("\(name)试听位置", "\(name) playback position")).accessibilityValue(time(audio.position))
                .accessibilityHint(L("左右方向键每次移动 1 秒", "Use the left and right arrow keys to seek by 1 second"))
                .accessibilityAdjustableAction { seek(by: $0 == .increment ? 1 : -1) }
            if let error = audio.error { Text(L("试听失败。请检查文件与输出设备。", "Preview failed. Check the file and audio output device.")).help(error).foregroundStyle(StudioStyle.amber).textSelection(.enabled) }
        }
        .onChange(of: audio.position) { _, position in
            if let stopAt, position >= stopAt { audio.stop(); self.stopAt = nil }
        }
    }

    private func time(_ seconds: Double) -> String {
        let ms = Int((seconds * 1000).rounded())
        return String(format: "%02d:%02d.%03d", ms/60000, (ms/1000)%60, ms%1000)
    }
    private func play() {
        other.stop()
        if audio.duration != track.duration || audio.error != nil {
            let position = audio.position
            audio.error = nil; audio.load(track.url); audio.position = position
        }
        audio.play()
    }
    private func seek(by delta: Double) {
        stopAt = nil
        let next = max(0, min(track.duration, audio.position + delta))
        if playing { audio.seek(next) } else { audio.position = next }
    }
    private func toggle() {
        stopAt = nil
        if playing { audio.stop() } else { play() }
    }
    private func audition() {
        audio.stop()
        audio.position = max(0, beat - 1)
        stopAt = min(track.duration, audio.position + 4)
        play()
    }
    private func draw(_ context: inout GraphicsContext, _ size: CGSize, axis: ReplacementWaveAxis, target: ReplacementWaveAxis.Target?) {
        let width = size.width, h = size.height
        let waveWidth = axis.waveWidth
        let count = max(1, min(track.peaks.count, Int(waveWidth / 3)))
        var wave = Path()
        for i in 0..<count {
            let a = i * track.peaks.count / count, b = (i+1) * track.peaks.count / count
            let x = (Double(i) + 0.5) * waveWidth / Double(count)
            let amp = max(0.6, min(1, Double(track.peaks[a..<b].max() ?? 0)) * (h-20) * 0.48)
            wave.move(to: CGPoint(x: x, y: h/2 + 7 - amp))
            wave.addLine(to: CGPoint(x: x, y: h/2 + 7 + amp))
        }
        context.stroke(wave, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        let x = axis.marker
        let red = StudioStyle.danger
        let label = String(format: L("首拍 %.3f 秒", "First Beat %.3f s"), axis.beat)
        let beatText = context.resolve(Text(label).font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundColor(red))
        let labelWidth = beatText.measure(in: size).width
        let leftLabel = x + labelWidth + 12 < width ? x + 7 : max(2, x - labelWidth - 7)
        let reservedStart = min(x - 6, leftLabel) - 3
        let reservedEnd = max(x + 6, leftLabel + labelWidth) + 3
        let step: Double = [0.01,0.02,0.05,0.1,0.2,0.5,1,2,5,10,15,20,30,60,120,300,600,1200,1800,3600,7200,14400]
            .first { $0 * width / duration >= 71 } ?? 14400
        for value in stride(from: step, to: duration, by: step) {
            let tick = width * value / duration
            context.fill(Path(CGRect(x: tick, y: 18, width: 1, height: h-18)), with: .color(StudioStyle.line))
            if tick + 48 < width && (axis.invalidBeat || tick > reservedEnd || tick + 48 < reservedStart) {
                let label = step < 1 ? String(format: L("%.2f 秒", "%.2f s"), value) : String(studioTime(value).dropLast(3))
                context.draw(Text(label).font(.system(size: 10).monospacedDigit()).foregroundColor(StudioStyle.muted),
                             at: CGPoint(x: tick+3, y: 10), anchor: .leading)
            }
        }
        if audio.position > 0 {
            context.fill(Path(CGRect(x: audio.position / duration * width, y: 0, width: 2, height: h)), with: .color(StudioStyle.white))
        }
        if !axis.invalidBeat {
            if target == .beat || target == .reset {
                context.fill(Path(CGRect(x:x-6,y:0,width:12,height:h)),with:.color(red.opacity(0.16)))
            }
            context.fill(Path(CGRect(x: x-1, y: 0, width: 2, height: h)), with: .color(red))
            var arrow = Path()
            arrow.move(to: CGPoint(x:x-5,y:0)); arrow.addLine(to: CGPoint(x:x+5,y:0)); arrow.addLine(to: CGPoint(x:x,y:8)); arrow.closeSubpath()
            context.fill(arrow, with: .color(red))
            context.draw(beatText, at: CGPoint(x: leftLabel, y: 10), anchor: .leading)
        }
        if dragging == nil, let hoverX, let target, target != .beat {
            context.fill(Path(CGRect(x:hoverX-0.5,y:0,width:1,height:h)),with:.color(StudioStyle.accent))
        }
        let hint: String
        if editable && axis.invalidBeat {
            hint = L("首拍越界，点击波形重设", "First beat out of range. Click the waveform to reset.")
        } else if let target, let hoverX {
            let position = target == .seek ? (dragging == nil ? axis.seconds(at:hoverX,for:.seek) : audio.position) : axis.beat
            hint = (target == .reset ? L("新版首拍", "New first beat") : target.label) + "  " + time(position)
        } else {return}
        let text = context.resolve(Text(hint).font(.system(size:11,weight:.medium).monospacedDigit()).foregroundColor(.white))
        let w = text.measure(in:size).width + 14
        let rect = CGRect(x:(hoverX ?? 0) < width/2 ? width-w-5 : 5,y:h-25,width:w,height:20)
        context.fill(Path(roundedRect:rect,cornerRadius:4),with:.color(axis.invalidBeat && editable ? StudioStyle.warningFill : StudioStyle.actionFill))
        context.draw(text,at:CGPoint(x:rect.midX,y:rect.midY))
    }
}
