import SwiftUI
import AVFoundation
import AppKit
import UniformTypeIdentifiers

/// 分析器返回从文件开头起算的时间。采用后不再叠加旧的拍点微调，也不改输入延迟。
struct ScoreBeatSuggestion: Equatable {
    enum Use { case fixedTempo, firstBeatOnly }
    let bpm: Double
    let firstBeat: Double

    init?(bpm: Double, firstBeat: Double, duration: Double) {
        guard bpm.isFinite, (1...600).contains(bpm), firstBeat.isFinite,
              (0...86400).contains(firstBeat), duration.isFinite, firstBeat < duration else { return nil }
        self.bpm = bpm
        self.firstBeat = firstBeat
    }

    func applying(to config: RhythmConfig, use: Use) -> RhythmConfig {
        var next = config
        next.firstBeat = firstBeat
        next.offsetMS = 0
        if use == .fixedTempo {
            next.bpm = bpm
            next.tempoPoints = []
        }
        return next
    }

    var summary: String {
        String(format: L("%.2f BPM · 首拍 %.3f 秒", "%.2f BPM · First beat %.3f s"), bpm, firstBeat)
    }
}

/// 两个编辑器共用确认流程。分析面板关闭后才应用，取消不会改变草稿。
struct ScoreBeatAnalysisButton: View {
    let url: URL?
    var trackName: String? = nil
    let duration: Double
    let pointCount: Int
    let stop: () -> Void
    let apply: (ScoreBeatSuggestion, ScoreBeatSuggestion.Use) -> Void
    var openAtStart: Binding<Bool>? = nil

    private struct Source: Identifiable {
        let id = UUID()
        let url: URL
        let duration: Double
    }
    @State private var source: Source?
    @State private var response: (source: Source, bpm: Double, firstBeat: Double)?
    @State private var confirmation: ScoreBeatSuggestion?
    @State private var invalid = false

    private func open() {
        guard let url, duration > 0 else { return }
        stop()
        response = nil
        source = Source(url: url, duration: duration)
    }
    var body: some View {
        Button(action: open) {
            Label(L("自动节拍分析…", "Analyze Beats…"), systemImage: "waveform.badge.magnifyingglass")
        }
        .buttonStyle(StudioButtonStyle(compact: true))
        .disabled(url == nil || duration <= 0)
        .help(L("分析开头最多 3 分钟的音乐，估算速度和首拍。确认后才会修改草稿。", "Analyze up to the first 3 minutes for tempo and first beat. Only confirmed changes affect the draft."))
        .onChange(of: duration, initial: true) { _, value in
            if value > 0, openAtStart?.wrappedValue == true {
                openAtStart?.wrappedValue = false
                open()
            }
        }
        .sheet(item: $source, onDismiss: finish) { input in
            BeatAnalysisPanel(url: input.url, trackName: trackName) { bpm, firstBeat in
                response = (input, bpm, firstBeat)
            }
        }
        .alert(L("保留现有速度图？", "Keep the Current Tempo Map?"),
               isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
               presenting: confirmation) { suggestion in
            Button(L("仅采用首拍", "Use First Beat Only")) { apply(suggestion, .firstBeatOnly) }
            Button(L("改用固定速度", "Use Fixed Tempo"), role: .destructive) { apply(suggestion, .fixedTempo) }
            Button(L("取消", "Cancel"), role: .cancel) {}
        } message: { suggestion in
            Text(suggestion.summary + "\n" + L("仅采用首拍会保留原速度图。改用固定速度将移除全部 \(pointCount) 个速度点。两种方式都会清零拍点微调，可撤销。",
                "First Beat Only keeps the tempo map. Fixed Tempo removes all tempo points (\(pointCount)). Both reset the beat offset and can be undone."))
        }
        .alert(L("无法采用分析结果", "Cannot Apply Analysis"), isPresented: $invalid) {
            Button(L("好", "OK"), role: .cancel) {}
        } message: {
            Text(L("曲目已更改，或速度与首拍超出范围。请重新分析。", "The track changed, or the tempo or first beat is out of range. Analyze the track again."))
        }
    }

    private func finish() {
        guard let response else { return }
        self.response = nil
        guard url == response.source.url, duration == response.source.duration,
              let suggestion = ScoreBeatSuggestion(bpm: response.bpm, firstBeat: response.firstBeat, duration: duration) else {
            invalid = true
            return
        }
        if pointCount > 0 { confirmation = suggestion }
        else { apply(suggestion, .fixedTempo) }
    }
}

/// 波形绘制、指针和手势共用可见时间范围。边缘裁切只影响底色，不产生新手柄。
struct ScoreWaveAxis {
    enum Target: Equatable {
        case anchor(Int), start, end, select, seek
        var pointer: StudioPointer {
            switch self {
            case .anchor, .start, .end: return .resizeHorizontal
            case .select: return .crosshair
            case .seek: return .scrub
            }
        }
        var label: String {
            switch self {
            case .anchor(let i): return L("移动定位点 \(i + 1)", "Move marker \(i + 1)")
            case .start: return L("调整 A 点", "Move A")
            case .end: return L("调整 B 点", "Move B")
            case .select: return L("拖选区间", "Select range")
            case .seek: return L("定位试听", "Seek")
            }
        }
    }
    let duration, start, span, width: Double
    let anchors: [RhythmWaveformAnchor]
    let a, b: Double
    let looping, selecting: Bool
    var showsRange: Bool { (looping || selecting) && b > a && duration > 0 }
    func x(_ time: Double) -> Double { (time - start) / span * width }
    func visible(_ time: Double) -> Bool {
        time >= start && time <= min(duration, start + span) && duration > 0
    }
    func time(_ x: Double) -> Double { max(0, min(duration, start + x / max(1, width) * span)) }
    func newRange(from origin: Double, to cursor: Double) -> ClosedRange<Double>? {
        let first = time(origin), last = time(cursor)
        guard abs(last - first) > 0.05 else { return nil }
        return min(first, last)...max(first, last)
    }
    func target(at cursor: Double) -> Target? {
        guard duration > 0, width > 0, span > 0, cursor >= 0, cursor <= width else { return nil }
        var distance = 8.0
        var result: Target?
        for (index, anchor) in anchors.enumerated() where visible(anchor.time) {
            let d = abs(x(anchor.time) - cursor)
            if d < distance { distance = d; result = .anchor(index) }
        }
        if let result { return result }
        if showsRange {
            let da = visible(a) ? abs(x(a) - cursor) : .infinity
            let db = visible(b) ? abs(x(b) - cursor) : .infinity
            if min(da, db) < 8 { return da <= db ? .start : .end }
        }
        return selecting ? .select : .seek
    }
    func position(_ target: Target, from origin: Double, to cursor: Double) -> Double {
        let delta = (cursor - origin) / max(1, width) * span
        switch target {
        case .start: return max(0, min(a + delta, b - 0.01))
        case .end: return min(duration, max(b + delta, a + 0.01))
        case .anchor(let i) where anchors.indices.contains(i):
            let lower = i > 0 ? anchors[i - 1].time + 0.001 : 0
            let upper = i + 1 < anchors.count ? anchors[i + 1].time - 0.001 : duration
            return max(lower, min(upper, anchors[i].time + delta))
        default: return time(cursor)
        }
    }
}

/// 确认前只在副本上转换。确认时一次性写回，沿用写谱草稿的撤销与重做。
struct ScoreOnsetReplacement {
    let before, after: RhythmConfig
    let target: Int
    let affected: [Int]
    let onsetCount, firstBar, lastBar: Int

    init(draft: RhythmConfig, target: Int, notes: [RhythmMelodyNote], start: Double, end: Double) throws {
        guard (0..<draft.playerCount).contains(target), draft.players.indices.contains(target),
              draft.beatsPerBar > 0, start.isFinite, end.isFinite, start >= 0, end > start, end <= 1_000_000 else {
            throw ScoreError.message(L("请检查目标玩家和选区。", "Check the target player and range."))
        }
        var result = draft
        result.melody = ScoreMelodyEditing.attacks(in: draft.melody, selected: Set(notes.map(\.id)))
            .filter { $0.beat.value >= start && $0.beat.value < end }
        let count = result.melodyAttackOnsets.count
        guard count > 0 else {
            throw ScoreError.message(L("没有可用起音，已保留原分谱。", "No onsets found. The part is unchanged."))
        }
        try result.copyMelodyOnsets(to: target, from: ScoreMelodyEditing.fraction(start), through: ScoreMelodyEditing.fraction(end))
        result.melody = draft.melody
        before = draft
        after = result
        self.target = target
        affected = try draft.phraseUsers(for: target)
        onsetCount = count
        firstBar = Int(start / Double(draft.beatsPerBar)) + 1
        lastBar = Int(end / Double(draft.beatsPerBar))
    }

    var players: String {
        affected.map { ["A", "B", "C"][$0] }.joined(separator: L("、", ", "))
    }

    var detail: String {
        let range = firstBar == lastBar ? "\(firstBar)" : "\(firstBar)–\(lastBar)"
        let bars = firstBar == lastBar ? "bar" : "bars"
        let onsets = onsetCount == 1 ? "onset" : "onsets"
        let who = affected.count == 1 ? "Player" : "Players"
        let source = L("将用原曲第 \(range) 小节的 \(onsetCount) 个起音，替换玩家 \(players) 的整段主乐句。",
                       "Replace the entire main phrase for \(who) \(players) with \(onsetCount) \(onsets) from track \(bars) \(range).")
        let loopChanged = before.players[target].repeatStartBar != 1 || before.players[target].repeatEndBar != 0
        let loop = loopChanged ? L("玩家 \(["A","B","C"][target]) 的循环范围将重设为整段主乐句。",
                                   "Player \(["A","B","C"][target])’s loop range will reset to the full phrase.") : ""
        let undo = L("原旋律保留。可按 ⌘Z 撤销。", "The melody stays intact. Press ⌘Z to undo.")
        return [source, loop, undo].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

private struct ScoreRehearsalEditorState: Equatable {
    var start, end, rate, gap: Double
    var preparation, count, formalBar: Int
    var looping: Bool
}

struct ScoreEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: RhythmConfig
    let musicURL: URL?
    let musicTitle: String?
    let changeMusic: (() -> Void)?
    @State private var followBar = true
    var isActive: Bool = true
    let submissionID: UUID?
    let scoreReviewTarget: ScoreReviewTarget?
    @State private var showingNextPhrase = false
    let onDraftChange: ((RhythmConfig) -> Void)?
    let onDirtyChange: ((Bool) -> Void)?
    let onClose: (() -> Void)?
    let onRecoveryChange: ((RhythmConfig,Int,String,String)->Void)?
    private let requestedWorkspace: Int
    private let originalConfig: RhythmConfig
    @State private var writingNotes = false
    @State private var inputBeat=0.0
    @State private var inputValue = 4
    @State private var inputDots = 0
    @State private var inputRest = false
    @State private var showInspector = false
    private let localInputOffsetMS: Double
    let onApply: (RhythmConfig) -> Void
    var tryExcerpt: ((RhythmConfig)->Void)?
    @StateObject private var audio = ScoreAudio()
    @State private var loadedOnce=false
    @State private var savedAudioPosition=0.0
    @State private var player = 0
    @State private var bar = 0
    @State private var selected: Int?
    @State private var text = ""
    @State private var nextPhraseText=""
    @State private var message = ""
    @State private var replacement: ScoreOnsetReplacement?
    @State private var undoing = false
    @State private var revisions=ScoreUndoHistory()
    static let beatAnalysisTool = 4
    @State private var openAnalysis = false
    @State private var inspectorTab = 0
    @State private var advanced = false
    @State private var loopSelection = false
    @State private var waveZoom=1.0
    @State private var waveStart=0.0
    @State private var waveHoverX: Double?
    @GestureState private var waveDrag: DragGesture.Value?
    @State private var auxiliaryWaveform=false
    @FocusState private var scoreFocused: Bool
    @State private var workspace=0
    @State private var auditionRate=1.0
    @State private var formalAuditionBar=3
    @State private var mode = 0
    @State private var taps: [Double] = []
    @State private var calibration = 0
    @State private var calibrating = false
    @State private var result: Double?
    @State private var loopStart = 0.0
    @State private var loopEnd = 10.0
    @State private var looping = false
    @State private var rehearsalTouched=false
    @State private var recoveryRehearsal=ScoreRecoveryRehearsal()
    @State private var rehearsalBaseline:ScoreRehearsalEditorState?
    private var rehearsalEditorState:ScoreRehearsalEditorState {
        ScoreRehearsalEditorState(start:loopStart,end:loopEnd,rate:auditionRate,gap:rehearsalGap,preparation:preparationBeats,count:rehearsalCount,formalBar:formalAuditionBar,looping:looping)
    }
    @State private var preparationBeats=4
    @State private var rehearsalGap=0.0
    @State private var rehearsalCount=0
    // SCORE-01: multi-bar & ensemble view
    @State private var barSpan = 1
    @State private var ensembleMode = false
    @State private var pendingSelectBar: Int?
    // SCORE-02: multi-bar range selection & clipboard
    @State private var barRange: ClosedRange<Int>?
    @State private var barClipboard: [[RhythmNote]] = []
    // SCORE-03: live tap recording
    @State private var showTapRecorder = false
    @State private var tapGrid = 16
    @State private var tapStyle: TapQuantizeStyle = .compactRests
    @State private var tapCountIn = 4
    @State private var tapBarCount = 2
    @State private var tapAllPlayers = false
    @State private var tapRecording = false
    @State private var tapRecordStartTime = 0.0
    @State private var tapCaptureMap: RhythmTempoMap?
    @State private var tapCaptureBar = 0
    @State private var tapCaptureRate = 1.0
    @State private var tapCaptureEndTime = 0.0
    @State private var tapRecordUseWallClock = false
    @State private var tapCountInRemaining = 0
    @State private var tapBuffers: [[Double]] = [[], [], []]
    @State private var tapKeyMonitor: Any?
    @State private var tapTimer: Timer?
    // SCORE-04: MIDI import sheet wrapper
    private struct MIDIImportItem: Identifiable {
        let id = UUID()
        let document: MIDIScoreDocument
    }
    @State private var pendingMIDI: MIDIImportItem?
    private let accent = StudioStyle.accent
    init(config:RhythmConfig,musicURL:URL?,onApply:@escaping(RhythmConfig)->Void) {self.init(config:config,musicURL:musicURL,initialWorkspace:0,onApply:onApply)}
    init(config: RhythmConfig, musicURL: URL?, initialWorkspace:Int, localInputOffsetMS:Double=0, tryExcerpt:((RhythmConfig)->Void)?=nil, musicTitle:String?=nil, changeMusic:(() -> Void)?=nil, isActive:Bool=true, submissionID:UUID?=nil, scoreReviewTarget:ScoreReviewTarget?=nil, onDraftChange:((RhythmConfig)->Void)?=nil, onDirtyChange:((Bool)->Void)?=nil, onClose:(()->Void)?=nil, onRecoveryChange:((RhythmConfig,Int,String,String)->Void)?=nil, onApply: @escaping (RhythmConfig)->Void) {
        self.scoreReviewTarget = scoreReviewTarget
        self.requestedWorkspace=initialWorkspace; self.isActive=isActive; self.submissionID=submissionID; self.onDraftChange=onDraftChange; self.onDirtyChange=onDirtyChange; self.onClose=onClose; self.onRecoveryChange=onRecoveryChange
        self.localInputOffsetMS = localInputOffsetMS; self.musicTitle=musicTitle; self.changeMusic=changeMusic
        var normalized=config; normalized.playerCount=min(3,max(1,config.playerCount)); while normalized.players.count<3 {normalized.players.append(RhythmPlayerConfig())}; self.originalConfig=normalized; _draft = State(initialValue:normalized); self.musicURL = musicURL; self.onApply = onApply;self.tryExcerpt=tryExcerpt; _workspace=State(initialValue:initialWorkspace == Self.beatAnalysisTool ? 0 : min(3,max(0,initialWorkspace)))
        if initialWorkspace == Self.beatAnalysisTool {
            _showInspector = State(initialValue: true)
            _inspectorTab = State(initialValue: 2)
            _openAnalysis = State(initialValue: true)
        }
    }
    private var phrase: [[RhythmNote]] { guard draft.players.indices.contains(player) else { return [] }; let p = (try? draft.resolvedPlayer(at:player).phrase) ?? draft.players[player].phrase; return p.isEmpty ? [Array(repeating:RhythmNote(),count:draft.beatsPerBar)] : p }
    private var notes: [RhythmNote] { phrase.indices.contains(bar) ? phrase[bar] : [] }
    private var map: RhythmTempoMap? { try? RhythmTempoMap(bpm:draft.bpm, firstBeat:draft.firstBeat + draft.offsetMS/1000, points:draft.tempoPoints) }
    private var sheetLayout: some View {
        VStack(spacing:0) {
            header
            Line()
            HStack(spacing:0) {
                editorBody
                if showInspector { Line(vertical:true)
                VStack(spacing:0) {
                    Picker(L("检查器", "Inspector"),selection:$inspectorTab) {
                        Text(L("节拍", "Tempo")).tag(0); Text(L("规则", "Rules")).tag(1); Text(L("校准", "Calibrate")).tag(2); Text(L("音符", "Note")).tag(3)
                    }.labelsHidden().pickerStyle(.segmented).controlSize(StudioLanguage.isEnglish ? .small : .regular).padding(.horizontal,12).frame(height:48)
                    Line()
                    ScrollView {
                        settings.padding(.horizontal,16).padding(.vertical,15)
                    }.id(inspectorTab)
                }.frame(width:258).background(StudioStyle.panel)
                }
            }
            Line()
            footer
        }
        .frame(minWidth:onClose == nil ? 936:0,idealWidth:1170,maxWidth:.infinity,minHeight:onClose == nil ? 370:0,
               idealHeight:studioSheetHeight(778),maxHeight:.infinity)
        .studioPanel().foregroundStyle(.primary)
    }
    private var editorBody: some View {
        VStack(spacing:0) {
            HStack(spacing:14) {
                Picker(L("工作区", "Workspace"),selection:$workspace) {
                    Text(L("拍掌分谱", "Clap Parts")).tag(0); Text(L("旋律写谱", "Melody")).tag(1); Text(L("玩家入场", "Entry Bars")).tag(2); Text(L("试听混音", "Mixer")).tag(3)
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth:404)
                Spacer(minLength:0)
                Button {showInspector.toggle()} label: {Image(systemName:"sidebar.right")}
                    .help(L("显示或隐藏检查器", "Show or hide inspector"))
                if workspace == 0 {
                    Toggle(L("跟随播放", "Follow Playback"),isOn:$followBar).toggleStyle(.checkbox).font(.callout)
                        .help(L("播放原曲时，按玩家的入场小节和乐句循环自动定位分谱", "Follow the player’s part during playback, including their entry bar and phrase loops."))
                }
                    Button { auxiliaryWaveform.toggle() } label:{
                        Label(auxiliaryWaveform ? L("收起波形", "Hide Waveform") : L("原曲与选区", "Track & Range"),systemImage:"waveform")
                    }.buttonStyle(StudioButtonStyle(compact:true))
            }.padding(.horizontal,16).frame(height:48).background(StudioStyle.panel)
            Line()
            transport
            Line()
            if workspace == 0 { clapInputToolbar.padding(.horizontal,16).padding(.vertical,8); Line() }
            if workspace == 1 {
                VStack(spacing:8) {if auxiliaryWaveform {waveformPanel};workspaceContent}.padding(.horizontal,16).padding(.vertical,10)
            } else { ScrollView {
                VStack(alignment:.leading,spacing:13) {
                    if auxiliaryWaveform {waveformPanel}
                    workspaceContent
                    if audio.duration > 0 {
                        let issues=draft.replacementConcerns(duration:audio.duration)
                        if !issues.isEmpty {
                            DisclosureGroup(L("当前曲目有 \(issues.count) 项长度或入场问题", "Track length and entry issues (\(issues.count))")) {
                                ForEach(issues,id:\.self) {Text($0).frame(maxWidth:.infinity,alignment:.leading)}
                            }.font(.caption).foregroundStyle(StudioStyle.danger)
                        }
                    }
                }.padding(.horizontal,16).padding(.vertical,14)
            }}
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    private var footer: some View {
        HStack(spacing:12) {
            if !message.isEmpty {
                Image(systemName:"info.circle.fill").foregroundStyle(accent)
                Text(message).font(.system(size:12)).lineLimit(2).help(message).textSelection(.enabled)
                GlyphButton(icon:"xmark.circle.fill",hint:L("收起提示", "Dismiss Message")) {message=""}
            } else {
                Text(footerHint).font(.system(size:12)).foregroundStyle(StudioStyle.muted).lineLimit(2)
            }
            Spacer(minLength:8)
            HStack(spacing:5) {
                Image(systemName:"metronome")
                Text(String(format:"%g BPM",draft.bpm))
                Text("·  \(draft.beatsPerBar)/4")
            }.font(.system(size:12,weight:.medium)).monospacedDigit().foregroundStyle(StudioStyle.muted)
        }.padding(.horizontal,18).frame(height:44).background(StudioStyle.panel)
    }
    private var footerHint: String {
        if calibrating {return L("听到四分拍时按空格或手柄。已记录 \(taps.count) 拍。", "Press Space or the controller button on each quarter note. Taps recorded · \(taps.count).")}
        if workspace == 2 {return L("按正式段计算加入时刻。修改模拟起点不会改变演出时的实际启动时间。", "Entry bars count from the start of the round. The simulated start only affects the preview.")}
        if workspace == 3 {return L("此处的混音只供编曲和校对，正式演出不会播放这些提示声。", "Use this mix to check the arrangement. Preview cues stay silent during the show.")}
        if workspace == 1 {return L("改写旋律不影响判定。可以用旋律起音替换玩家的整段主乐句。", "Editing the melody leaves scoring unchanged. You can replace a player’s entire main phrase with melody onsets.")}
        if let location=playLocation {
            return L("原曲第 \(location.originalBar) 小节   ·   正式段第 \(location.formalBar) 小节   ·   玩家 \(["A","B","C"][player])  \(location.label)", "Track bar \(location.originalBar)   ·   Round bar \(location.formalBar)   ·   Player \(["A","B","C"][player])  \(location.label)")
        }
        return L("拍掌只判节奏。原曲第 \(formalAuditionBar) 小节起模拟正式段，可在“玩家入场”修改。", "Only clap timing counts. The preview round starts at track bar \(formalAuditionBar). Change this in Entry Bars.")
    }

    private var draftEditor:some View {sheetLayout
        .onAppear {
            let firstOpen = !loadedOnce
            if firstOpen {normalize();syncText();loadRehearsal();rehearsalBaseline=rehearsalEditorState;loadedOnce=true}
            audio.load(musicURL)
            if firstOpen, workspace == 1, let map {
                // 初次进入写谱区时，让分谱与旋律同屏。试听仍可随时回到引子。
                let start = Double((formalAuditionBar-1)*draft.beatsPerBar)
                let target = map.time(atBeat:start)
                if target<audio.duration, draft.melody.contains(where:{$0.beat.value>=start && $0.beat.value<start+Double(2*draft.beatsPerBar)}) {
                    savedAudioPosition=target
                }
            }
            audio.seek(savedAudioPosition)
            rebuildAudio()
        }
        .onDisappear {
            stopTapRecordingResources()
            savedAudioPosition=audio.position
            audio.close()
        }
        .onChange(of:selected) { _,value in if value != nil {inspectorTab=3} }
        .onChange(of: text) { _,_ in reportDirty() }
        .onChange(of: nextPhraseText) { _,_ in reportDirty() }
        .onChange(of:workspace) { _,value in
            if value != 0 && inspectorTab==3 {inspectorTab=0}
            if value != 0 && tapRecording {finishTapRecording(apply:false)}
        }
        .onChange(of:player) { _,_ in
            if let nextBar = pendingSelectBar {
                pendingSelectBar = nil
                bar = max(0, min(max(0, phrase.count - 1), nextBar))
            } else {
                bar = 0
            }
            barRange = nil
            inputBeat = 0
            selected = nil
            syncText()
            rebuildAudio()
        }
        .onChange(of:draft) { old,_ in
            let restored=undoing;if undoing {undoing=false} else {revisions.record(old)}
            if restored {audio.endRehearsal()}
            if old.rehearsal != draft.rehearsal {loadRehearsal(resetMissing:true)}
            if old.bpm != draft.bpm || old.firstBeat != draft.firstBeat || old.offsetMS != draft.offsetMS || old.tempoPoints != draft.tempoPoints {audio.endRehearsal();loadRehearsal()}
            result=nil;taps=[];rebuildAudio();onDraftChange?(draft);reportDirty()
        }
        .onChange(of:draft.playerCount) { _,count in
            player=min(player,max(0,count-1))
            if count <= 1 { ensembleMode = false; tapAllPlayers = false }
            normalize()
        }
    }
    private var loopEditor: some View { draftEditor
        .onChange(of:looping) { _,v in rehearsalTouched=true;if !v && !calibrating {audio.endRehearsal()};audio.loop=false }
        .onChange(of:loopStart) { _,v in rehearsalTouched=true;audio.loopStart=v }
        .onChange(of:loopEnd) { _,v in rehearsalTouched=true;audio.loopEnd=v }
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("StageStudioCalibrationPress"))) { notification in
            guard isActive, let uptime=notification.object as? Double,uptime.isFinite else{return}
            let age=ProcessInfo.processInfo.systemUptime-uptime
            guard age >= -0.01,age<0.5 else{return}
            if tapRecording {
                recordScoreTap(for: notification.userInfo?["player"] as? Int ?? player, age: max(0, age))
            } else {
                recordTap(at:audio.position-max(0,age))
            }
        }
        .onChange(of:calibration) { _,_ in result=nil;taps=[];calibrating=false }
    }
    private var tutorialTopic: StudioTutorials.Topic {
        if openAnalysis { return .beats }
        if calibrating || (showInspector && inspectorTab == 2) { return .calibration }
        if showInspector && inspectorTab == 1 { return .judgement }
        if auxiliaryWaveform { return .practice }
        switch workspace {
        case 1: return .notation
        case 2: return .joining
        case 3: return .parts
        default:
            if advanced { return .scoreText }
            if mode == 2 { return .grid }
            if showInspector && inspectorTab == 0 { return .tempo }
            return .score
        }
    }
    private func navigate(to value: Int) {
        workspace = value == Self.beatAnalysisTool ? 0 : min(3, max(0, value))
        if value == Self.beatAnalysisTool { inspectorTab=2; showInspector=true; openAnalysis=true }
    }
    private func reviewScore(_ target: ScoreReviewTarget) {
        guard let position = target.position(in: draft) else {
            message = L("当前草稿中找不到该声部或小节。", "This part or bar is unavailable in the current draft.")
            return
        }
        workspace = 0
        if let source = position.sourceBar {
            selectEnsembleBar(player: target.player, bar: source)
        } else {
            if player != target.player { switchPlayer(target.player) }
            guard player == target.player else { return }
            inspectorTab = 1
            showInspector = true
            showingNextPhrase = position.nextBar != nil
        }
        guard player == target.player else { return }
        message = L("正式第 \(target.bar) 小节", "Score bar \(target.bar)") + " · " + position.label
    }
    private var toolNavigation: some View { loopEditor
        .onChange(of: scoreReviewTarget, initial: true) { _, target in
            if let target { reviewScore(target) }
        }
        .disabled(!isActive)
        .preference(key: ScoreTutorialKey.self, value: tutorialTopic)
        .onChange(of:requestedWorkspace) { _, value in navigate(to: value) }
        .onReceive(NotificationCenter.default.publisher(for: .studioNavigateScore)) { event in
            guard let submissionID, let editor = event.object as? EditorStore,
                  editor.toolTab?.id == submissionID else { return }
            navigate(to: editor.scoreTool)
        }
        .onChange(of:rehearsalEditorState) {_,_ in reportDirty()}
        .onReceive(NotificationCenter.default.publisher(for: .studioSubmitTool)) { event in
            guard isActive, onClose != nil else { return }
            if let submissionID, (event.object as? EditorStore)?.toolTab?.id != submissionID { return }
            if calibrating {
                message = L("请先完成校准，再保存分谱。", "Finish calibration before saving the part.")
                return
            }
            commitScore()
        }
        .onChange(of:isActive) { _,active in
            if !active {
                audio.stop()
                calibrating=false
                if tapRecording { finishTapRecording(apply: false) }
                scoreFocused=false
            }
        }
    }
    var body: some View { toolNavigation
        .onChange(of:waveZoom) { old,new in let center=waveStart+audio.duration/max(1,old)/2;waveStart=max(0,min(max(0,audio.duration-audio.duration/new),center-audio.duration/new/2)) }
        .onChange(of:audio.position) { _,time in
            if calibrating,time>=min(loopEnd,audio.duration),time>loopStart {finishCalibration()}
            if followBar, workspace==0, audio.playing, let next=playLocation?.sourceBar,
               next != bar, phrase.indices.contains(next) { bar=next;selected=nil }
        }
        .onChange(of:auditionRate) { _,value in rehearsalTouched=true;audio.playbackRate=value }
        .onChange(of:preparationBeats) { _,_ in rehearsalTouched=true }
        .onChange(of:rehearsalCount) { _,_ in rehearsalTouched=true }
        .onChange(of:rehearsalGap) { _,_ in rehearsalTouched=true }
        .onChange(of:formalAuditionBar) { _,_ in rehearsalTouched=true;rebuildAudio() }
        .onChange(of:audio.duration) { _,value in if draft.rehearsal==nil,value>0,loopEnd>value {if rehearsalBaseline==rehearsalEditorState {rehearsalBaseline?.end=value};loopEnd=value};rebuildAudio() }
        .onChange(of:audio.error) { _,v in if let v { message=v } }
        .alert(L("替换整段主乐句？", "Replace the Entire Main Phrase?"),
               isPresented: Binding(get: { replacement != nil }, set: { if !$0 { replacement = nil } }),
               presenting: replacement) { plan in
            Button(L("取消", "Cancel"), role: .cancel) { }
            Button(L("替换分谱", "Replace Part"), role: .destructive) { confirmReplacement(plan) }
        } message: { plan in
            Text(plan.detail)
        }
        .sheet(item: $pendingMIDI) { item in
            ScoreMIDIImportSheet(document: item.document, meter: draft.beatsPerBar, playerCount: draft.playerCount) { importTempo, melodyTrackID, playerTrackIDs in
                applyMIDIImport(item.document, importTempo: importTempo, melodyTrackID: melodyTrackID, playerTrackIDs: playerTrackIDs)
            }
        }
    }
    private var waveformPanel:some View {VStack(alignment:.leading,spacing:10) {
                    HStack {Text(L("原曲波形", "Track Waveform")).font(.caption.weight(.medium));Spacer();Button {waveStart=max(0,min(max(0,audio.duration-waveSpan),audio.position-waveSpan/2))} label:{Image(systemName:"scope")}.accessibilityLabel(L("定位到当前播放头", "Center on Playhead")).help(L("定位到当前播放头", "Center on Playhead"));Image(systemName:"minus.magnifyingglass").foregroundStyle(.secondary);Slider(value:$waveZoom,in:1...32).frame(width:100).accessibilityLabel(L("波形缩放", "Waveform Zoom")).help(L("波形缩放，1–32 倍", "Waveform zoom, 1–32×"));Image(systemName:"plus.magnifyingglass").foregroundStyle(.secondary);Text("\(waveZoom,specifier:"%.1f")×").font(.system(.caption,design:.monospaced)).frame(width:35)}.controlSize(.small)
                    waveform.frame(height:72)
                    if waveZoom>1.01 {Slider(value:$waveStart,in:0...max(0.001,audio.duration-waveSpan)).accessibilityLabel(L("波形位置", "Waveform Position")).help(L("左右移动波形可视区间", "Scroll the waveform"))}

                    HStack(spacing:12) {
                        Toggle(isOn:$loopSelection) {Label(L("拖选排练区间", "Select Range"),systemImage:"selection.pin.in.out")}.toggleStyle(.button).help(L("开启后在波形上拖出排练区间；关闭时点击或拖动定位播放头", "Turn on to drag a rehearsal range on the waveform. Turn off to click or drag the playhead."))
                        Button {audio.seek(loopStart)} label: {Image(systemName:"backward.end.alt")}.accessibilityLabel(L("定位到 A 点", "Go to A")).help(L("定位到 A 点", "Go to A")).disabled(audio.duration<=0)
                        if loopEnd>loopStart {Text("\(clock(loopStart)) – \(clock(loopEnd))").font(.system(.caption,design:.monospaced)).foregroundStyle(.secondary)}
                        Spacer()
                        Button(L("此处设为首拍", "Set First Beat Here")) {draft.firstBeat=audio.position;draft.offsetMS=0}.disabled(audio.duration<=0).help(L("把当前播放位置设为音乐首拍，并清零拍点微调", "Set the first beat at the playhead and reset the beat offset."))
                    }.controlSize(.small)
    }}
    private var workspaceContent:some View {Group {
                    if workspace==0 {
                        HStack {
                            Picker(L("分谱", "Parts"),selection:Binding(get:{player},set:{ newPlayer in switchPlayer(newPlayer) })) { ForEach(0..<max(1,draft.playerCount),id:\.self) { Text(L("玩家 \(["A","B","C"][$0])", "Player \(["A","B","C"][$0])")).tag($0) } }.pickerStyle(.segmented).frame(maxWidth:270)
                            Spacer()
                            Picker(L("显示", "View"),selection:$mode) { Text(notes.contains(where:{$0.pitched}) ? L("五线谱", "Staff"):L("节奏谱", "Rhythm")).tag(0); Text(L("钢琴卷帘", "Piano Roll")).tag(1);Text(L("节奏网格", "Grid")).tag(2) }.pickerStyle(.segmented).frame(width:275)
                        }
                        scoreProToolbar
                        sharedPhraseBar
                        HStack(spacing:8) {
                            Text(L("谱面小节", "Bars")).font(.caption).foregroundStyle(.secondary)
                            ScrollView(.horizontal,showsIndicators:false) {
                                HStack(spacing:6) {
                                    ForEach(phrase.indices,id:\.self) { index in
                                        let inRange = barRange?.contains(index) ?? false
                                        let isCurrent = bar == index
                                        Button {
                                            if NSEvent.modifierFlags.contains(.shift) {
                                                let anchor = barRange?.lowerBound ?? bar
                                                barRange = min(anchor, index)...max(anchor, index)
                                                bar = index
                                            } else {
                                                barRange = nil
                                                bar = index
                                            }
                                            inputBeat = 0
                                            selected = nil
                                        } label: {
                                            VStack(spacing:3) {
                                                Text("\(index+1)").font(.body.weight(.semibold))
                                                Text(L("\(phrase[index].count) 音", "\(phrase[index].count) \(phrase[index].count == 1 ? "note" : "notes")")).font(.system(size:9))
                                            }
                                            .frame(width:StudioLanguage.isEnglish ? 55 : 40,height:38)
                                            .foregroundStyle(isCurrent ? Color.white : (inRange ? accent : StudioStyle.white))
                                            .background(isCurrent ? StudioStyle.actionFill : (inRange ? accent.opacity(0.20) : StudioStyle.field), in:RoundedRectangle(cornerRadius:5))
                                            .overlay(RoundedRectangle(cornerRadius:5).stroke(inRange && !isCurrent ? accent.opacity(0.75) : .clear, lineWidth: 1))
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .help(L("编辑第 \(index+1) 小节；按住 ⇧ 点击可连选多小节", "Edit Bar \(index+1). ⇧-click to select a range."))
                                        .contextMenu { barContextMenu(for: index) }
                                    }
                                }
                            }
                            if let range = barRange, range.count > 1 {
                                Button {
                                    barRange = nil
                                } label: {
                                    Label(L("M\(range.lowerBound + 1)–\(range.upperBound + 1)", "M\(range.lowerBound + 1)–\(range.upperBound + 1)"), systemImage: "xmark.circle.fill")
                                        .font(.caption.monospacedDigit())
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(accent)
                                .help(L("清除多小节选区", "Clear bar range selection"))
                            }
                            Menu {Button(L("新增四分拍小节", "Add Bar of Quarter Notes")) {addBar()};Button(L("复制当前小节", "Duplicate Bar")) {duplicateBar()};Button(L("删除当前小节", "Delete Bar"),role:.destructive) {removeBar()}.disabled(phrase.count<=1)} label:{Image(systemName:"plus.rectangle.on.rectangle")}.menuStyle(.borderlessButton).frame(width:28).accessibilityLabel(L("编辑小节", "Edit Bars")).help(L("新增、复制或删除小节", "Add, duplicate or delete a bar"))
                            let total = notes.reduce(0) { $0 + ScoreToken.length($1) }
                            Text(String(format: L("%.2f / %d 拍", "%.2f / %d beats"), total, draft.beatsPerBar)).font(.system(.caption,design:.monospaced)).foregroundStyle(barValid ? StudioStyle.muted:StudioStyle.danger)
                        }
                        if ensembleMode || barSpan > 1 {
                            ScoreEnsembleView(
                                draft: draft,
                                playerCount: draft.playerCount,
                                startBar: bar,
                                span: barSpan,
                                fullEnsemble: ensembleMode && draft.playerCount > 1,
                                activePlayer: player,
                                playBeat: ensemblePlayBeat,
                                selectBar: { targetPlayer, targetBar in
                                    selectEnsembleBar(player: targetPlayer, bar: targetBar)
                                }
                            )
                        }
                    Group {if mode==2 {ScoreRhythmGrid(notes:notes,meter:draft.beatsPerBar,selected:selected,playBeat:localPlayBeat,select:{writingNotes=false;selected=$0;scoreFocused=true},rest:{i,value in editNote(i){$0.isRest=value;$0.tieToNext=false}},cursorBeat:writingNotes ? inputBeat:nil,inputDenominator:inputValue,inputDots:inputDots,write:writingNotes ? {beat,rest in inputRest=rest;writeAt(beat)}:nil).frame(height:165)}else {ScoreNotation(notes:notes, beats:draft.beatsPerBar, piano:mode==1, selected:selected, accent:accent, playBeat:localPlayBeat, select:{writingNotes=false;selected=$0;scoreFocused=true;if notes.indices.contains($0),!notes[$0].isRest {audio.audition(pitch:notes[$0].midiPitch,velocity:notes[$0].velocity,percussive:!notes[$0].pitched)}}, change:{index,pitch,denominator in
                        editNote(index) {if let pitch {$0.midiPitch=pitch;$0.pitched=true};if let denominator {$0.denominator=denominator}}
                    },insert:{pitch in appendInput(pitch:pitch)},cursorBeat:writingNotes ? inputBeat:nil,inputDenominator:inputValue,inputDots:inputDots,write:writingNotes ? {beat,pitch in writeAt(beat,pitch)}:nil)
                    .frame(height:mode==1 ? 240:210).background(StudioStyle.surface,in:RoundedRectangle(cornerRadius:6)).overlay(RoundedRectangle(cornerRadius:6).stroke(StudioStyle.line))
                    }}.focusable().focused($scoreFocused).focusEffectDisabled()
                    .onKeyPress(characters:CharacterSet(charactersIn:"12345670.nabcdefg"),phases:.down) {press in
                        guard isActive,press.modifiers.intersection([.command,.control,.option]).isEmpty else{return .ignored}
                        let key=press.characters.lowercased()
                        if let value=ScoreInputShortcut.denominator(key) {inputValue=value;if !writingNotes,let i=selected {editNote(i){$0.denominator=value}};return .handled}
                        if key=="n" {writingNotes.toggle();return .handled}
                        if key=="." {
                            if !writingNotes, let i=selected, notes.indices.contains(i) { inputDots = notes[i].dots == 0 ? 1 : 0; editNote(i){$0.dots=inputDots} }
                            else { inputDots = inputDots == 0 ? 1 : 0 }
                            return .handled
                        }
                        if key=="0" {inputRest=true;if writingNotes {appendInput()} else if let i=selected {editNote(i){$0.isRest=true;$0.tieToNext=false}};return .handled}
                        if writingNotes,let pitch=ScoreInputShortcut.pitch(key) {inputRest=false;appendInput(pitch:pitch);return .handled}
                        return .ignored
                    }
                    .onKeyPress(.upArrow) {transposeSelection(1)}
                    .onKeyPress(.downArrow) {transposeSelection(-1)}
                    .onKeyPress(.leftArrow) {stepSelection(-1)}
                    .onKeyPress(.rightArrow) {stepSelection(1)}
                    .onKeyPress(.delete) {deleteSelection()}
                    .onKeyPress(.space,phases:.down) { _ in if calibrating {recordTap(at:audio.position)} else {togglePlayback()};return .handled}
                    HStack {Label(mode==2 ? L("双击切换休止；上下拖动切换目标／休止", "Double-click or drag vertically to switch between clap and rest"):mode==1 ? L("拖动音块调整音高；拖右边缘调整时值", "Drag to change pitch or drag the right edge to resize") : L("点击选音；上下拖动调整音高", "Click to select, drag vertically to change pitch"),systemImage:"cursorarrow");Spacer();Text(L("← → 选音 · ↑ ↓ 半音 · Delete 删除", "← → Select · ↑ ↓ Semitone · Delete"))}.font(.caption2).foregroundStyle(.secondary)
                    DisclosureGroup(L("高级：文字分谱", "Advanced Text Entry"),isExpanded:$advanced) { VStack(alignment:.leading,spacing:7) {
                        Text(L("整份分谱 · 小节用 | 分隔", "Edit the full part. Separate bars with |.")).font(.caption).foregroundStyle(.secondary)
                        TextEditor(text:$text).font(.system(.body,design:.monospaced)).frame(height:56).scrollContentBackground(.hidden).padding(8).background(StudioStyle.surface,in:RoundedRectangle(cornerRadius:5)).overlay(RoundedRectangle(cornerRadius:5).stroke(StudioStyle.line))
                        HStack { Text(L("4 四分  ·  8. 附点八分  ·  r8 休止  ·  @64 音高  ·  ~ 延音", "4 Quarter  ·  8. Dotted eighth  ·  r8 Rest  ·  @64 Pitch  ·  ~ Tie")).font(.caption2).foregroundStyle(.secondary); Spacer(); Button(L("更新分谱", "Update Part"),action:applyText) }
                    }
                    }
                    if !barValid {
                        let currentTotal = ScoreBarRepair.totalBeats(notes)
                        let meterBeats = Double(max(1, draft.beatsPerBar))
                        HStack(spacing: 10) {
                            Label(L("本小节尚未填满，或已超出拍号。请调整时值后应用。", "This bar is too short or too long. Adjust the note values before applying."),
                                  systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(StudioStyle.danger)
                            Spacer(minLength: 4)
                            if currentTotal < meterBeats - 1e-8 {
                                Button(L("补齐休止", "Fill with Rests")) { quickFixBar(.fill) }
                                    .buttonStyle(StudioButtonStyle(compact: true))
                            }
                            if currentTotal > meterBeats + 1e-8 {
                                Button(L("裁齐至拍号", "Trim to Meter")) { quickFixBar(.trim) }
                                    .buttonStyle(StudioButtonStyle(compact: true))
                                Button(L("顺延至下小节", "Overflow to Next Bar")) { quickFixBar(.overflow) }
                                    .buttonStyle(StudioButtonStyle(compact: true))
                            }
                        }
                        .controlSize(.small)
                    }
                    } else if workspace==1 {
                        ScoreMelodyWorkspace(melody:$draft.melody,meter:draft.beatsPerBar,playerCount:draft.playerCount,playBeat:map?.beat(atTime:audio.position),audition:{pitch,velocity in audio.audition(pitch:pitch,velocity:velocity)},copyOnsets:copyMelody,reference:MelodyReference(config:draft,peaks:audio.peaks,duration:audio.duration,formalStartBar:formalAuditionBar,seek:{ audio.seek($0) }))
                    } else if workspace==2 {
                        ScoreJoinEditor(config:$draft,musicDuration:audio.duration,seek:{time in audio.seek(time);audio.play()},originalStartBar:$formalAuditionBar)
                    } else {
                        ScoreMixer(channels:$audio.channels,rate:$auditionRate,playerCount:draft.playerCount)
                        Stepper(L("分谱试听：正式段从原曲第 \(formalAuditionBar) 小节起", "Preview parts with the round starting at track bar \(formalAuditionBar)"),value:$formalAuditionBar,in:1...4096).font(.caption)
                    }
    }}
    private var ensemblePlayBeat: Double? {
        guard let location = playLocation, let sourceBar = location.sourceBar else { return nil }
        return Double(sourceBar * draft.beatsPerBar) + location.beatInBar
    }

    private func selectEnsembleBar(player targetPlayer: Int, bar targetBar: Int) {
        let safeBar = max(0, targetBar)
        if targetPlayer != player {
            pendingSelectBar = safeBar
            switchPlayer(targetPlayer)
        } else {
            bar = min(safeBar, max(0, phrase.count - 1))
            barRange = nil
            inputBeat = 0
            selected = nil
        }
    }

    private var scoreProToolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Text(L("跨小节", "Span")).font(.caption).foregroundStyle(StudioStyle.muted)
                Picker(L("跨小节", "Span"), selection: $barSpan) {
                    Text("1").tag(1)
                    Text("2").tag(2)
                    Text("4").tag(4)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 96)
                .help(L("选择连续显示的小节数量", "Choose how many consecutive bars to display"))
            }
            Toggle(L("总谱", "Ensemble"), isOn: $ensembleMode)
                .toggleStyle(.button)
                .disabled(draft.playerCount <= 1)
                .help(L("并排显示全部玩家分谱，并标出合拍起音", "Show all player parts stacked with unison onset guides"))
            Spacer(minLength: 4)
            Button {
                showTapRecorder.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: tapRecording ? "record.circle.fill" : "circle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(tapRecording ? StudioStyle.danger : Color(hex: "#E05A47"))
                    Text(tapRecording ? L("录谱中…", "Recording…") : L("跟拍录谱", "Tap Record"))
                }
            }
            .buttonStyle(StudioButtonStyle(compact: true))
            .popover(isPresented: $showTapRecorder, arrowEdge: .bottom) {
                tapRecorderPopover
            }
            Menu {
                Button(L("导入 MIDI…", "Import MIDI…"), action: importMIDI)
                Button(L("导出 MIDI…", "Export MIDI…"), action: exportMIDI)
            } label: {
                Label("MIDI", systemImage: "pianokeys")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(L("导入或导出标准 MIDI（.mid）文件", "Import or export Standard MIDI (.mid) files"))
        }
        .controlSize(.small)
    }

    private var tapRecorderPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "record.circle")
                    .foregroundStyle(tapRecording ? StudioStyle.danger : StudioStyle.accent)
                Text(L("实时跟拍录谱", "Live Tap Recording")).font(.headline)
                Spacer()
                Text(L("从第 \(bar + 1) 小节起", "From Bar \(bar + 1)"))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(StudioStyle.muted)
            }
            Picker(L("量化网格", "Grid"), selection: $tapGrid) {
                Text("1/4").tag(4)
                Text("1/8").tag(8)
                Text("1/16").tag(16)
            }
            .pickerStyle(.segmented)
            .disabled(tapRecording)
            Picker(L("时值风格", "Note Style"), selection: $tapStyle) {
                ForEach(TapQuantizeStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            }
            .disabled(tapRecording)
            HStack(spacing: 14) {
                Stepper(L("预备拍 \(tapCountIn)", "Count-in \(tapCountIn)"), value: $tapCountIn, in: 0...8)
                    .disabled(tapRecording)
                Stepper(L("录制 \(tapBarCount) 小节", "Bars \(tapBarCount)"), value: $tapBarCount, in: 1...16)
                    .disabled(tapRecording)
            }
            if draft.playerCount > 1 {
                Picker(L("目标声部", "Target"), selection: $tapAllPlayers) {
                    Text(L("仅玩家 \(["A","B","C"][player])", "Player \(["A","B","C"][player]) Only")).tag(false)
                    Text(L("全员（J / K / L）", "All (J / K / L)")).tag(true)
                }
                .pickerStyle(.segmented)
                .disabled(tapRecording)
                if tapAllPlayers && draft.players.contains(where: { $0.phraseSourcePlayer != nil }) {
                    Text(L("合录会将录到起音的声部从共用乐句中分离。", "Recorded parts will be unlinked from shared phrases."))
                        .font(.caption).foregroundStyle(StudioStyle.amber).fixedSize(horizontal: false, vertical: true)
                }
            }
            if tapRecording {
                HStack(spacing: 8) {
                    if tapCountInRemaining > 0 {
                        Text(L("预备拍：\(tapCountInRemaining)", "Count-in: \(tapCountInRemaining)"))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(StudioStyle.amber)
                    } else {
                        let counts = (0..<max(1, draft.playerCount)).map {
                            "\(["A","B","C"][$0]): \(tapBuffers[$0].count)"
                        }.joined(separator: "  ·  ")
                        Text(L("正在录谱  ", "Recording  ") + counts)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(StudioStyle.danger)
                    }
                    Spacer()
                }
                .padding(.vertical, 4)
            } else {
                Text(L("录谱时按空格、J/K/L 或手柄敲击。完成后将自动量化并写入草稿，可按 ⌘Z 撤销。",
                       "Tap Space, J/K/L, or a controller while recording. Taps are quantized in one undoable edit."))
                    .font(.caption)
                    .foregroundStyle(StudioStyle.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if tapRecording {
                    Button(L("记一拍", "Tap")) { recordScoreTap(for: player) }
                        .buttonStyle(StudioButtonStyle(compact: true))
                    Spacer()
                    Button(L("取消", "Cancel")) { finishTapRecording(apply: false) }
                        .buttonStyle(StudioButtonStyle(compact: true))
                    Button(L("停止并量化", "Stop & Quantize")) { finishTapRecording(apply: true) }
                        .buttonStyle(StudioButtonStyle(primary: true, compact: true))
                } else {
                    Spacer()
                    Button(L("开始跟拍录谱", "Start Recording")) { startTapRecording() }
                        .buttonStyle(StudioButtonStyle(primary: true, compact: true))
                }
            }
        }
        .padding(16)
        .frame(width: 340)
        .controlSize(.small)
    }

    @ViewBuilder private func barContextMenu(for index: Int) -> some View {
        let activeRange: ClosedRange<Int> = {
            if let barRange, barRange.contains(index),
               barRange.lowerBound >= 0, barRange.upperBound < phrase.count {
                return barRange
            }
            return index...index
        }()
        let rangeLabel = activeRange.count > 1
            ? L("（M\(activeRange.lowerBound + 1)–\(activeRange.upperBound + 1)）", " (M\(activeRange.lowerBound + 1)–\(activeRange.upperBound + 1))")
            : ""
        Button(L("试听此小节", "Play from This Bar")) {
            bar = index
            guard let map else { return }
            audio.seek(map.time(atBeat: auditionStartBeat(player) + Double(index * draft.beatsPerBar)))
            if !audio.playing { audio.play() }
        }.disabled(musicURL == nil)
        Divider()
        Button(L("复制小节", "Copy Bars") + rangeLabel) { copyBarRange(activeRange) }
        Button(L("粘贴到之后", "Paste After") + " (M\(activeRange.upperBound + 1))") {
            pasteBars(after: activeRange.upperBound)
        }.disabled(barClipboard.isEmpty)
        if draft.playerCount > 1 {
            Menu(L("复制到玩家", "Copy to Player")) {
                ForEach(0..<draft.playerCount, id: \.self) { target in
                    if target != player {
                        Button(L("玩家 \(["A","B","C"][target])", "Player \(["A","B","C"][target])")) {
                            copyBarRange(activeRange, toPlayer: target)
                        }
                    }
                }
            }
        }
        Divider()
        Button(L("清空为休止符", "Clear to Rests") + rangeLabel) { clearBarRangeToRests(activeRange) }
        Button(L("删除小节", "Delete Bars") + rangeLabel, role: .destructive) {
            deleteBarRange(activeRange)
        }.disabled(phrase.count - activeRange.count < 1)
    }

    private enum BarQuickFix { case fill, trim, overflow }
    private func quickFixBar(_ fix: BarQuickFix) {
        guard protectPendingText() else { return }
        do {
            var p = try pendingPhrase()
            guard p.indices.contains(bar) else { return }
            let meter = draft.beatsPerBar
            switch fix {
            case .fill:
                p[bar] = ScoreBarRepair.fillWithRests(p[bar], meter: meter)
            case .trim:
                p[bar] = ScoreBarRepair.trimToMeter(p[bar], meter: meter)
            case .overflow:
                p = ScoreBarRepair.overflowToNextBar(p, bar: bar, meter: meter)
            }
            try draft.setPhrase(p, for: player)
            bar = min(bar, max(0, p.count - 1))
            syncText()
            message = L("已修复第 \(bar + 1) 小节时值。可按 ⌘Z 撤销。", "Fixed bar \(bar + 1). Press ⌘Z to undo.")
        } catch {
            message = error.localizedDescription
        }
    }

    private func copyBarRange(_ range: ClosedRange<Int>) {
        guard phrase.indices.contains(range.lowerBound), phrase.indices.contains(range.upperBound) else { return }
        barClipboard = Array(phrase[range])
        message = L("已复制 \(barClipboard.count) 个小节。", "Copied \(barClipboard.count) \(barClipboard.count == 1 ? "bar" : "bars").")
    }

    private func pasteBars(after index: Int) {
        guard !barClipboard.isEmpty, protectPendingText() else { return }
        do {
            var p = try pendingPhrase()
            let insertAt = max(0, min(p.count, index + 1))
            p.insert(contentsOf: barClipboard, at: insertAt)
            try draft.setPhrase(p, for: player)
            bar = insertAt
            barRange = insertAt...(insertAt + barClipboard.count - 1)
            syncText()
            message = L("已粘贴 \(barClipboard.count) 个小节。", "Pasted \(barClipboard.count) \(barClipboard.count == 1 ? "bar" : "bars").")
        } catch {
            message = error.localizedDescription
        }
    }

    private func copyBarRange(_ range: ClosedRange<Int>, toPlayer target: Int) {
        guard draft.players.indices.contains(target), protectPendingText() else { return }
        do {
            var next = try pendingTextDraft()
            let source = try next.resolvedPlayer(at: player).phrase
            guard source.indices.contains(range.lowerBound), source.indices.contains(range.upperBound) else { return }
            let slice = Array(source[range])
            var dest = try next.resolvedPlayer(at: target).phrase
            while dest.count <= range.upperBound {
                dest.append(Array(repeating: RhythmNote(isRest: true), count: next.beatsPerBar))
            }
            for (offset, barNotes) in slice.enumerated() {
                dest[range.lowerBound + offset] = barNotes
            }
            try next.setPhrase(dest, for: target)
            draft = next
            syncText()
            message = L("已将第 \(range.lowerBound + 1)–\(range.upperBound + 1) 小节复制到玩家 \(["A","B","C"][target])。",
                        "Copied bars \(range.lowerBound + 1)–\(range.upperBound + 1) to Player \(["A","B","C"][target]).")
        } catch {
            message = error.localizedDescription
        }
    }

    private func clearBarRangeToRests(_ range: ClosedRange<Int>) {
        guard protectPendingText() else { return }
        do {
            var p = try pendingPhrase()
            guard p.indices.contains(range.lowerBound), p.indices.contains(range.upperBound) else { return }
            let rests = Array(repeating: RhythmNote(isRest: true), count: max(1, draft.beatsPerBar))
            for i in range { p[i] = rests }
            try draft.setPhrase(p, for: player)
            syncText()
            message = L("已清空第 \(range.lowerBound + 1)–\(range.upperBound + 1) 小节为休止符。",
                        "Cleared bars \(range.lowerBound + 1)–\(range.upperBound + 1) to rests.")
        } catch {
            message = error.localizedDescription
        }
    }

    private func deleteBarRange(_ range: ClosedRange<Int>) {
        guard protectPendingText() else { return }
        do {
            var p = try pendingPhrase()
            guard p.indices.contains(range.lowerBound), p.indices.contains(range.upperBound),
                  p.count - range.count >= 1 else { return }
            p.removeSubrange(range)
            try draft.setPhrase(p, for: player)
            barRange = nil
            bar = min(range.lowerBound, max(0, p.count - 1))
            syncText()
        } catch {
            message = error.localizedDescription
        }
    }

    private func startTapRecording() {
        guard protectPendingText() else { return }
        if calibrating { calibrating = false }
        guard let captureMap = map else { return }
        let captureStart = captureMap.time(atBeat: Double(bar * max(1, draft.beatsPerBar)))
        if musicURL != nil, audio.duration > 0, !(0..<audio.duration).contains(captureStart) {
            message = L("录谱起点超出音频范围，请调整首拍或选择小节。", "Recording starts outside the audio. Adjust the first beat or select another bar.")
            return
        }
        tapCaptureMap = captureMap
        tapCaptureBar = bar
        tapCaptureRate = min(2, max(0.25, auditionRate))
        tapCaptureEndTime = captureMap.time(atBeat: Double((bar + tapBarCount) * max(1, draft.beatsPerBar)))
        audio.endRehearsal()
        audio.stop()
        audio.playbackRate = tapCaptureRate
        tapBuffers = [[], [], []]
        tapRecording = true
        tapCountInRemaining = max(0, tapCountIn)
        tapRecordUseWallClock = (musicURL == nil || audio.duration <= 0 || map == nil)
        installTapKeyMonitor()

        let startBeat = Double(tapCaptureBar * max(1, draft.beatsPerBar))
        let beatInterval = (captureMap.time(atBeat: startBeat + 1) - captureStart) / tapCaptureRate
        if tapCountInRemaining > 0 {
            audio.audition(pitch: 84, velocity: 90, percussive: true)
            tapTimer = Timer.scheduledTimer(withTimeInterval: beatInterval, repeats: true) { _ in
                Task { @MainActor in
                    guard tapRecording else { return }
                    tapCountInRemaining -= 1
                    if tapCountInRemaining > 0 {
                        let isAccent = tapCountInRemaining % max(1, draft.beatsPerBar) == 0
                        audio.audition(pitch: isAccent ? 84 : 76, velocity: 85, percussive: true)
                    } else {
                        beginTapCapturePhase()
                    }
                }
            }
        } else {
            beginTapCapturePhase()
        }
    }

    private func beginTapCapturePhase() {
        tapTimer?.invalidate()
        tapTimer = nil
        guard tapRecording else { return }
        guard let captureMap = tapCaptureMap else { return }
        let startTime = captureMap.time(atBeat: Double(tapCaptureBar * max(1, draft.beatsPerBar)))
        if !tapRecordUseWallClock {
            tapRecordStartTime = startTime
            audio.seek(startTime)
            audio.play()
        } else {
            tapRecordStartTime = ProcessInfo.processInfo.systemUptime
        }
        tapTimer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { _ in
            Task { @MainActor in
                guard tapRecording else { return }
                let time = tapCaptureTime()
                if time >= tapCaptureEndTime || (!tapRecordUseWallClock && !audio.playing && !audio.preparing) {
                    finishTapRecording(apply: true)
                }
            }
        }
    }

    private func tapCaptureTime(age: Double = 0) -> Double {
        let start = tapCaptureMap?.time(atBeat: Double(tapCaptureBar * max(1, draft.beatsPerBar))) ?? 0
        return ScoreTapCaptureTiming.mediaTime(position: tapRecordUseWallClock ? ProcessInfo.processInfo.systemUptime : audio.position,
                                               age: age, rate: tapCaptureRate, wallClock: tapRecordUseWallClock,
                                               clockStart: tapRecordStartTime, mediaStart: start)
    }

    private func recordScoreTap(for target: Int, age: Double = 0) {
        guard tapRecording, tapCountInRemaining <= 0 else { return }
        guard let safeTarget = ScoreTapCaptureTiming.target(input: target, selected: player,
                                                            allPlayers: tapAllPlayers, playerCount: draft.playerCount) else { return }
        let time = tapCaptureTime(age: age)
        guard time < tapCaptureEndTime else { return }
        if let last = tapBuffers[safeTarget].last, time - last < 0.04 * tapCaptureRate { return }
        tapBuffers[safeTarget].append(time)
    }

    private func finishTapRecording(apply: Bool) {
        let wasRecording = tapRecording
        tapRecording = false
        tapCountInRemaining = 0
        stopTapRecordingResources()
        if !tapRecordUseWallClock { audio.stop() }
        guard wasRecording, apply else { return }

        guard protectPendingText() else { return }
        guard let qMap = tapCaptureMap else { return }
        do {
            var next = try pendingTextDraft()
            let totalTaps = try ScoreTapQuantizer.applyRecording(tapBuffers, to: &next, selected: player,
                allPlayers: tapAllPlayers, tempoMap: qMap, startBar: tapCaptureBar,
                barCount: tapBarCount, grid: tapGrid, style: tapStyle)
            guard totalTaps > 0 else {
                message = L("没有落在录制范围内的起音。原谱已保留。", "No onsets in the recording range. The score is unchanged.")
                return
            }
            draft = next
            syncText()
            showTapRecorder = false
            message = L("已量化 \(totalTaps) 次敲击并写入第 \(tapCaptureBar + 1)–\(tapCaptureBar + tapBarCount) 小节。可按 ⌘Z 撤销。",
                        "Quantized \(totalTaps) taps into bars \(tapCaptureBar + 1)–\(tapCaptureBar + tapBarCount). Press ⌘Z to undo.")
        } catch {
            message = error.localizedDescription
        }
    }

    private func installTapKeyMonitor() {
        if let tapKeyMonitor { NSEvent.removeMonitor(tapKeyMonitor) }
        tapKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard tapRecording, isActive else { return event }
            if event.isARepeat { return event }
            if event.modifierFlags.intersection([.command, .control, .option]).isEmpty == false { return event }
            if event.keyCode == 53 { // Escape
                finishTapRecording(apply: false)
                return nil
            }
            if event.keyCode == 36 { // Return
                finishTapRecording(apply: true)
                return nil
            }
            if event.keyCode == 49 { // Space
                recordScoreTap(for: player)
                return nil
            }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "j": recordScoreTap(for: 0); return nil
            case "k": recordScoreTap(for: 1); return nil
            case "l": recordScoreTap(for: 2); return nil
            default: return event
            }
        }
    }

    private func stopTapRecordingResources() {
        tapTimer?.invalidate()
        tapTimer = nil
        if let tapKeyMonitor {
            NSEvent.removeMonitor(tapKeyMonitor)
            self.tapKeyMonitor = nil
        }
    }

    private var midiFileType: UTType {
        UTType(filenameExtension: "mid") ?? .midi
    }

    private func importMIDI() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [midiFileType, .midi]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("导入", "Import")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let doc = try MIDIScoreIO.read(data)
            pendingMIDI = MIDIImportItem(document: doc)
        } catch {
            message = error.localizedDescription
        }
    }

    private func applyMIDIImport(_ doc: MIDIScoreDocument, importTempo: Bool, melodyTrackID: Int?, playerTrackIDs: [Int?]) {
        guard protectPendingText() else { return }
        do {
            var next = try pendingTextDraft()
            if importTempo {
                if doc.initialBPM.isFinite, (1...600).contains(doc.initialBPM) {
                    next.bpm = doc.initialBPM
                }
                next.tempoPoints = doc.tempoPoints(firstBeat: next.firstBeat)
            }
            if let mID = melodyTrackID, let track = doc.tracks.first(where: { $0.id == mID }) {
                next.melody = doc.melodyNotes(from: track)
            }
            for p in 0..<min(3, max(1, next.playerCount)) {
                if let tID = playerTrackIDs[p], let track = doc.tracks.first(where: { $0.id == tID }) {
                    let bars = doc.clapBars(from: track, meter: next.beatsPerBar)
                    try next.setPhrase(bars, for: p)
                }
            }
            draft = next
            bar = 0
            barRange = nil
            syncText()
            message = L("已从 MIDI 导入草稿。可按 ⌘Z 撤销。", "Imported MIDI into draft. Press ⌘Z to undo.")
        } catch {
            message = error.localizedDescription
        }
    }

    private func exportMIDI() {
        do {
            let value = try pendingTextDraft()
            let data = MIDIScoreIO.write(config: value)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [midiFileType, .midi]
            panel.canCreateDirectories = true
            let base = (musicTitle ?? musicURL?.deletingPathExtension().lastPathComponent ?? "score")
                .replacingOccurrences(of: "/", with: "-")
            panel.nameFieldStringValue = base + ".mid"
            panel.prompt = L("导出", "Export")
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try data.write(to: url, options: .atomic)
            message = L("已导出 MIDI 到「\(url.lastPathComponent)」。", "Exported MIDI to “\(url.lastPathComponent)”.")
        } catch {
            message = error.localizedDescription
        }
    }

    private func auditionStartBeat(_ player:Int)->Double {Double((formalAuditionBar-1+(draft.simultaneousStart ? 0:draft.players[player].joinBar-1))*draft.beatsPerBar)}
    private var sharedPhraseBar:some View {
        let members=(try? draft.phraseUsers(for:player)) ?? [player]
        let owner=(try? draft.phraseOwner(for:player)) ?? player
        return HStack(spacing:10) {
            Menu {ForEach(0..<draft.playerCount,id:\.self) {source in if source != player {
                Button(L("与玩家 \(["A","B","C"][source]) 共用主乐句", "Share Player \(["A","B","C"][source])’s Main Phrase")) {changePhraseLink(source:source,linked:true)}.disabled((try? draft.phraseOwner(for:source))==owner)
                Button(L("复制玩家 \(["A","B","C"][source]) 为独立副本", "Make an Independent Copy of Player \(["A","B","C"][source])’s Phrase")) {changePhraseLink(source:source,linked:false)}
            }}} label:{Label(L("共用乐句", "Share Phrase"),systemImage:"link")}.fixedSize().disabled(draft.playerCount<2)
            Text(members.count>1 ? L("玩家 \(members.map{["A","B","C"][$0]}.joined(separator:"、")) 共用 · 更改会同步", "Linked players \(members.map{["A","B","C"][$0]}.joined(separator:", ")) · Edits sync"):L("当前分谱为独立副本", "Independent copy")).font(.caption).foregroundStyle(members.count>1 ? accent:Color.secondary)
            Spacer(minLength:0)
            if members.count>1 {Button(L("解除关联，保留副本", "Unlink and Keep Copy")) {detachPhrase()}}
        }.controlSize(.small).help(L("只共享主乐句。各玩家的加入、循环范围与次数、接续乐句仍独立保存。解除任意一位后，其余玩家继续共用。", "Only the main phrase is shared. Each player keeps their own entry bar, loop settings and next phrase. Unlinking one player leaves the others linked."))
    }
    private func pendingTextDraft() throws -> RhythmConfig {
        let main=try pendingPhrase(),next=try pendingNextPhrase()
        var result=draft
        if main != phrase {try result.setPhrase(main,for:player)}
        result.players[player].nextPhrase=next
        return result
    }
    private func changePhraseLink(source:Int,linked:Bool) {
        do {
            var result=try pendingTextDraft()
            if linked {try result.linkPhrase(of:player,to:source)} else {let content=try result.resolvedPlayer(at:source).phrase;try result.unlinkPhrase(of:player);try result.setPhrase(content,for:player)}
            draft=result;bar=0;syncText()
        }catch{message=error.localizedDescription}
    }
    private func detachPhrase() {
        do {var result=try pendingTextDraft();try result.unlinkPhrase(of:player);draft=result;syncText()}
        catch {message=error.localizedDescription}
    }
    private var header: some View {
        HStack(spacing:10) {
            Image(systemName:"music.note.list").font(.system(size:18,weight:.medium)).foregroundStyle(accent)
            Text(L("节奏与乐谱", "Rhythm & Score")).font(.system(size:16,weight:.semibold)).fixedSize()
            let trackTitle = musicTitle ?? musicURL?.lastPathComponent ?? L("未选择音乐", "No track selected")
            Text(trackTitle).help(trackTitle)
                .font(.system(size:12)).foregroundStyle(StudioStyle.muted).lineLimit(1).truncationMode(.middle).layoutPriority(-1)
            Spacer(minLength:4)
            GlyphButton(icon:"arrow.uturn.backward",hint:L("撤销  ⌘Z", "Undo  ⌘Z")) {undo()}
                .disabled(!revisions.canUndo).keyboardShortcut("z",modifiers:.command)
            GlyphButton(icon:"arrow.uturn.forward",hint:L("重做  ⇧⌘Z", "Redo  ⇧⌘Z")) {redo()}
                .disabled(!revisions.canRedo).keyboardShortcut("z",modifiers:[.command,.shift])
            Line(vertical:true).frame(height:18)
            Button(L("取消", "Cancel")) {if onClose != nil {audio.stop()} else {audio.close()};closeEditor()}.buttonStyle(StudioButtonStyle()).keyboardShortcut(.cancelAction)
            if changeMusic != nil {
                Button(musicURL == nil ? L("应用并选曲…", "Apply & Choose Track…") : L("应用并换曲…", "Apply & Change Track…")) {commitScore(goToMusic:true)}
                    .buttonStyle(StudioButtonStyle()).disabled(calibrating)
                    .help(L("先应用谱面草稿，再打开本页的音乐设置", "Apply the score and open music settings for this slide."))
            }
            if tryExcerpt != nil {
                Button(L("局部试玩", "Playtest Range"),action:playExcerpt).buttonStyle(StudioButtonStyle())
                    .disabled(musicURL==nil || calibrating)
                    .help(L("用草稿和 A/B 选区试玩。Esc 返回此处，不修改工程", "Playtest the draft in the A/B range. Press Esc to return without changing the show."))
                    .keyboardShortcut("r",modifiers:[.command,.option])
            }
            Button(L("应用到游戏页", "Apply to Game Slide")) {commitScore()}
                .buttonStyle(StudioButtonStyle(primary:true)).disabled(calibrating)
                .keyboardShortcut(.return,modifiers:.command).help(L("应用到游戏页  ⌘↩", "Apply to Game Slide  ⌘↩"))
        }.padding(.horizontal,18).frame(height:56).background(StudioStyle.field)
    }
    private func togglePlayback() {
        guard isActive else{return}
        if audio.playing || audio.wantsPlayback {audio.stop();return}
        rebuildAudio()
        if looping && (!audio.hasRehearsal || audio.rehearsalStage == .finished) {startSelectedRehearsal()}
        else {audio.play()}
    }
    private var transport: some View {
        HStack(spacing:10) {
            Button(action:togglePlayback) {
                Image(systemName:audio.playing || audio.wantsPlayback ? "pause.fill":"play.fill").frame(width:16)
            }.buttonStyle(StudioButtonStyle(primary:true,compact:true)).disabled(musicURL==nil)
             .accessibilityLabel(audio.playing || audio.wantsPlayback ? L("暂停试听", "Pause Preview") : L("播放试听", "Play Preview"))
             .help(audio.playing || audio.wantsPlayback ? L("暂停试听", "Pause Preview") : L("播放原曲与所选声部", "Play the track and selected parts"))
            GlyphButton(icon:"backward.end.fill",hint:L("回到原曲开头", "Go to Track Start")) {audio.seek(0)}
            Text(clock(audio.position)).font(.system(size:13,weight:.semibold,design:.monospaced))
                .foregroundStyle(accent).fixedSize()
            if calibrating {
                Button(L("完成校准", "Finish Calibration"),action:finishCalibration).keyboardShortcut(.return,modifiers:[])
            } else if audio.rehearsalPass>0 {
                Text(L("第 \(audio.rehearsalPass) 遍  \(audio.rehearsalStageTitle) \(audio.rehearsalCountdown.map(String.init) ?? "")", "Pass \(audio.rehearsalPass)  \(audio.rehearsalStageTitle) \(audio.rehearsalCountdown.map(String.init) ?? "")"))
                    .font(.caption).lineLimit(1).foregroundStyle(StudioStyle.muted)
            } else if audio.preparing {
                Text(L("准备试听中…", "Preparing…")).font(.caption).foregroundStyle(StudioStyle.muted).lineLimit(1)
            } else {
                Text("/  "+clock(audio.duration)).font(.system(size:11,design:.monospaced)).foregroundStyle(StudioStyle.muted)
            }
            Spacer(minLength:0)
            Toggle(L("选区循环", "Loop A/B"),isOn:$looping).toggleStyle(.button).controlSize(.small)
                .disabled(audio.duration<=0 || calibrating).help(L("按 A/B 选区、遍数与预备拍试听", "Preview the A/B range with the chosen repetitions and count-in."))
            Picker(L("保调速度", "Playback Speed"),selection:$auditionRate) {
                ForEach([0.25,0.5,0.75,1,1.25,1.5,2],id:\.self) {Text(String(format:"%g×",$0)).tag($0)}
            }.labelsHidden().frame(width:72).controlSize(.small).disabled(calibrating).help(L("调整播放速度，保留原音高", "Change playback speed while preserving pitch"))
            Toggle(L("原曲", "Track"),isOn:$audio.original).toggleStyle(.checkbox).controlSize(.small)
            Toggle(L("旋律", "Melody"),isOn:$audio.pitches).toggleStyle(.checkbox).controlSize(.small)
        }.padding(.horizontal,16).frame(height:43).background(StudioStyle.surface)
    }

    private var waveSpan:Double {max(0.001,audio.duration/max(1,waveZoom))}
    private var waveform: some View { GeometryReader { geo in
        let axis = ScoreWaveAxis(duration:audio.duration, start:waveStart, span:waveSpan, width:geo.size.width,
                                 anchors:draft.waveformAnchors, a:loopStart, b:loopEnd, looping:looping, selecting:loopSelection)
        let origin = waveDrag.map { Double($0.startLocation.x) } ?? waveHoverX
        let cursor = waveDrag.map { Double($0.location.x) } ?? waveHoverX
        let target = origin.flatMap { axis.target(at:$0) }
        let time = target.map { axis.position($0, from:origin ?? 0, to:cursor ?? 0) }
        ZStack(alignment:.leading) {
            RoundedRectangle(cornerRadius:6).fill(StudioStyle.surface)
            Canvas { context,size in
                drawWave(&context,size:size,axis:axis,target:target,time:time)
            }
            if axis.visible(audio.position) { Rectangle().fill(accent).frame(width:2).offset(x:axis.x(audio.position)) }
            if audio.peaks.isEmpty { Text(musicURL == nil ? L("选择音乐后显示波形", "Choose a track to see its waveform.") : L("正在读取波形…", "Loading waveform…")).font(.caption).foregroundStyle(.secondary).padding() }
        }.overlay(RoundedRectangle(cornerRadius:6).stroke(StudioStyle.line)).contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase { case .active(let point): waveHoverX=point.x; case .ended: waveHoverX=nil }
        }
        .onDisappear { waveHoverX=nil }
        .studioPointer(drag: waveDrag == nil ? nil : target?.pointer) { point,_ in axis.target(at:point.x)?.pointer }
        .gesture(DragGesture(minimumDistance:0)
            .updating($waveDrag) { value,state,_ in state=value }
            .onChanged { value in
                if axis.target(at:value.startLocation.x) == .seek { audio.seek(axis.time(value.location.x)) }
            }
            .onEnded { value in finishWaveDrag(value,axis:axis) })
        .help(audio.duration <= 0 ? L("选择音乐后可在波形上定位", "Choose a track to seek on the waveform.") : (target?.label ?? (loopSelection ? L("拖动选择原曲排练区间", "Drag to select a rehearsal range") : L("点击或拖动定位播放头", "Click or drag to move the playhead"))))
    } }

    private func drawWave(_ context: inout GraphicsContext, size: CGSize, axis: ScoreWaveAxis,
                          target: ScoreWaveAxis.Target?, time: Double?) {
        drawWaveRange(&context, size:size, axis:axis, target:target, time:time)
        let peaks = ScoreWaveformReader.visiblePeaks(audio.peaks, duration: audio.duration,
            start: waveStart, span: waveSpan, pixels: max(1, Int(size.width)))
        var path = Path()
        for (i, peak) in peaks.enumerated() {
            let x = Double(i) / Double(peaks.count) * size.width
            let h = Double(peak) * size.height * 0.32
            path.move(to: CGPoint(x: x, y: size.height * 0.43 - h))
            path.addLine(to: CGPoint(x: x, y: size.height * 0.43 + h))
        }
        context.stroke(path, with: .color(StudioStyle.teal.opacity(0.9)), lineWidth: 1)
        if let map, axis.visible(map.firstBeat) {
            let first = axis.x(map.firstBeat)
            var marker = Path()
            marker.move(to: CGPoint(x: first, y: 0))
            marker.addLine(to: CGPoint(x: first, y: size.height - 16))
            context.stroke(marker, with: .color(StudioStyle.surface), lineWidth: 3)
            context.stroke(marker, with: .color(StudioStyle.amber), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            let markerLabel = context.resolve(Text(L("首拍", "First Beat")).font(.system(size:10, weight: .medium)).foregroundColor(StudioStyle.amber))
            let halfWidth = markerLabel.measure(in:size).width / 2
            let labelX = first + 2*halfWidth + 6 <= size.width ? first + halfWidth + 6 : first - halfWidth - 6
            let labelRect = CGRect(x: labelX - halfWidth - 3, y: 2, width: 2 * halfWidth + 6, height: 16)
            context.fill(Path(roundedRect: labelRect, cornerRadius: 3), with: .color(StudioStyle.surface.opacity(0.97)))
            context.draw(markerLabel, at:CGPoint(x:labelX,y:10))
        }
        if audio.duration>0 {for i in 0...4 {let x=Double(i)/4*size.width;let time=waveStart+Double(i)/4*waveSpan;context.draw(Text(clock(time)).font(.system(size:9,design:.monospaced)).foregroundColor(StudioStyle.muted),at:CGPoint(x:min(size.width-27,max(27,x)),y:size.height-9))}}
        for (i,anchor) in axis.anchors.enumerated() {
            let active = target == .anchor(i)
            let t = active ? time ?? anchor.time : anchor.time
            guard axis.visible(t) else {continue}
            let x = axis.x(t)
            context.fill(Path(roundedRect: CGRect(x:x-7,y:3,width:14,height:25),cornerRadius:3),
                         with:.color(StudioStyle.surface.opacity(0.94)))
            if active {context.fill(Path(ellipseIn:CGRect(x:x-8,y:2,width:16,height:16)),with:.color(accent.opacity(0.2)))}
            context.draw(Text("◆").font(.system(size:active ? 13:10)).foregroundColor(accent),at:CGPoint(x:x,y:10))
            context.draw(Text("\(i+1)").font(.system(size:8)).foregroundColor(accent),at:CGPoint(x:x,y:22))
        }
        if let time, let target, axis.visible(time) {
            var guide = Path()
            guide.move(to:CGPoint(x:axis.x(time),y:2));guide.addLine(to:CGPoint(x:axis.x(time),y:size.height-17))
            context.stroke(guide,with:.color(accent.opacity(0.85)),style:StrokeStyle(lineWidth:1,dash:[3,2]))
            let left = axis.x(time) > size.width/2
            let hint = Text(target.label + "  " + clock(time)).font(.system(size:11,weight:.medium).monospacedDigit()).foregroundColor(.white)
            let text = context.resolve(hint)
            let w = text.measure(in:size).width + 14
            let rect = CGRect(x:left ? 5:size.width-w-5,y:25,width:w,height:20)
            context.fill(Path(roundedRect:rect,cornerRadius:4),with:.color(StudioStyle.actionFill))
            context.draw(text,at:CGPoint(x:rect.midX,y:rect.midY))
        }
    }

    private func drawWaveRange(_ context: inout GraphicsContext, size: CGSize, axis: ScoreWaveAxis,
                               target: ScoreWaveAxis.Target?, time: Double?) {
        var a = axis.a, b = axis.b
        if let drag = waveDrag, let time {
            switch target {
            case .select:
                if let range = axis.newRange(from:drag.startLocation.x,to:drag.location.x) {
                    a = range.lowerBound; b = range.upperBound
                }
            case .start: a = time
            case .end: b = time
            default: break
            }
        }
        guard axis.showsRange || (target == .select && waveDrag != nil) else {return}
        let left = max(0,axis.x(a)), right = min(size.width,axis.x(b))
        if right > left {
            context.fill(Path(CGRect(x:left,y:0,width:right-left,height:size.height)),with:.color(accent.opacity(0.12)))
        }
        for (time,handle) in [(a,ScoreWaveAxis.Target.start),(b,.end)] where axis.visible(time) {
            let x = axis.x(time), active = target == handle
            let w: CGFloat = active ? 9 : 6
            context.fill(Path(CGRect(x:x-0.75,y:0,width:1.5,height:size.height-20)),with:.color(accent))
            context.fill(Path(roundedRect:CGRect(x:x-w/2,y:4,width:w,height:active ? 16:12),cornerRadius:2),with:.color(accent))
        }
    }

    private func finishWaveDrag(_ value: DragGesture.Value, axis: ScoreWaveAxis) {
        let origin = value.startLocation.x
        guard let target = axis.target(at:origin), value.translation.width != 0 else {return}
        let time = axis.position(target,from:origin,to:value.location.x)
        switch target {
        case .seek: return
        case .anchor(let i):
            if draft.waveformAnchors.indices.contains(i) {draft.waveformAnchors[i].time=time}
            return
        case .select:
            guard let range = axis.newRange(from:origin,to:value.location.x) else {return}
            loopStart=range.lowerBound; loopEnd=range.upperBound; looping=true
        case .start: loopStart=time
        case .end: loopEnd=time
        }
        storeRehearsalDraft()
    }
    private var settings: some View { VStack(alignment:.leading,spacing:22) {
        if inspectorTab==0 { section(L("节拍与起点", "Tempo & Start"),icon:"metronome") {
            number(L("速度 BPM", "Tempo (BPM)"),value:$draft.bpm); Stepper(L("拍号  \(draft.beatsPerBar)/4", "Meter  \(draft.beatsPerBar)/4"),value:$draft.beatsPerBar,in:1...12)
            number(L("首拍位置（秒）", "First Beat (s)"),value:$draft.firstBeat); number(L("拍点微调（毫秒）", "Beat Offset (ms)"),value:$draft.offsetMS)
        }
        }
        if inspectorTab==1 {section(L("玩家与规则", "Players & Rules"),icon:"person.3") {
            Stepper(L("人数  \(draft.playerCount)", "Players  \(draft.playerCount)"),value:Binding(get:{draft.playerCount},set:{value in if protectPendingText(){draft.playerCount=value}}),in:1...3)
            Stepper(L("正式小节  \(draft.bars)", "Round Length (bars)  \(draft.bars)"),value:$draft.bars,in:0...999); Text(L("0 表示使用剩余完整小节", "Set to 0 for all remaining full bars.")).font(.caption2).foregroundStyle(.secondary)
            Stepper(L("错误上限  \(draft.maxMistakes)", "Mistake Limit  \(draft.maxMistakes)"),value:$draft.maxMistakes,in:0...999)
            if draft.players.indices.contains(player) { Stepper(L("加入小节  \(draft.players[player].joinBar)", "Entry Bar  \(draft.players[player].joinBar)"),value:$draft.players[player].joinBar,in:1...999); Toggle(L("循环使用本玩家乐句", "Loop This Player’s Phrase"),isOn:$draft.players[player].repeatPhrase)
                if draft.players[player].repeatPhrase {Stepper(L("起始谱面小节 \(draft.players[player].repeatStartBar)", "First Part Bar  \(draft.players[player].repeatStartBar)"),value:$draft.players[player].repeatStartBar,in:1...4096);Stepper(L("结束谱面小节 \(draft.players[player].repeatEndBar)", "Last Part Bar  \(draft.players[player].repeatEndBar)"),value:$draft.players[player].repeatEndBar,in:0...4096);Stepper(L("循环遍数 \(draft.players[player].repeatCount)", "Passes  \(draft.players[player].repeatCount)"),value:$draft.players[player].repeatCount,in:0...4096);Text(L("结束 0＝乐句末尾；遍数 0＝填至轮末。循环之后播放剩余谱面和接续乐句。", "Set the last bar to 0 to reach the phrase end, or passes to 0 to loop until the round ends. After the loop, the rest of the part and the next phrase play.")).font(.caption2).foregroundStyle(.secondary)}
                DisclosureGroup(L("接续乐句", "Next Phrase"), isExpanded: $showingNextPhrase) {VStack(alignment:.leading,spacing:7) {TextField(L("用 | 分隔完整小节", "Separate full bars with |"),text:$nextPhraseText).textFieldStyle(.roundedBorder);HStack {Button(L("更新接续乐句", "Update")) {_ = applyNextPhrase()};Button(L("用当前分谱", "Use Part")) {draft.players[player].nextPhrase=phrase;nextPhraseText=ScoreToken.text(phrase)};Button(L("清空", "Clear")) {draft.players[player].nextPhrase=[];nextPhraseText=""}}.controlSize(.small)}}
            }
            number(L("判定窗口 ± 毫秒", "Hit Window (±ms)"),value:$draft.windowMS); number(L("谱面输入补偿（毫秒）", "Input Offset (ms)"),value:$draft.inputOffsetMS)
            Text(String(format:L("本机另加 %+.1f 毫秒，合计 %+.1f 毫秒", "Device %+.1f ms · Total %+.1f ms"),localInputOffsetMS,localInputOffsetMS + draft.inputOffsetMS)).studioText()
            Stepper(L("命中得分  \(draft.pointsPerHit)", "Points per Hit  \(draft.pointsPerHit)"),value:$draft.pointsPerHit,in:0...10000)
            Stepper(L("错误扣分  \(draft.pointsPerMistake)", "Penalty per Mistake  \(draft.pointsPerMistake)"),value:$draft.pointsPerMistake,in:0...10000)
            number(L("最低正确率（0–1）", "Min. Accuracy (0–1)"),value:$draft.minimumAccuracy)
            Picker(L("胜利条件", "Win Rule"),selection:$draft.victoryRule) { Text(L("全员通过", "All Players Pass")).tag(RhythmVictoryRule.allPlayers);Text(L("至少一人通过", "Any Player Passes")).tag(RhythmVictoryRule.anyPlayer) }
        }
        }
        if inspectorTab==0 {section(L("速度图", "Tempo Map"),icon:"point.topleft.down.to.point.bottomright.curvepath") {
            Text(L("拍位从 0 起；渐变连接下一点", "Beats start at 0. A ramp changes tempo gradually up to the next point.")).font(.caption2).foregroundStyle(.secondary)
            ScoreTempoGraph(points:$draft.tempoPoints,bpm:$draft.bpm).frame(height:130)
            Text(L("双击添加点 · 拖动调整拍位与 BPM", "Double-click to add a point. Drag to change the beat and BPM.")).font(.caption2).foregroundStyle(.secondary)
            ForEach(draft.tempoPoints.indices,id:\.self) { i in VStack(alignment:.leading,spacing:5) { HStack { number(L("拍位", "Beat"),value:$draft.tempoPoints[i].beat); Button { draft.tempoPoints.remove(at:i) } label:{Image(systemName:"trash")}.accessibilityLabel(L("删除速度点 \(i+1)", "Delete Tempo Point \(i+1)")).help(L("删除速度点", "Delete Tempo Point")) }; number("BPM",value:$draft.tempoPoints[i].bpm); Toggle(L("渐变至下一点", "Ramp to Next Point"),isOn:$draft.tempoPoints[i].rampToNext) }.padding(8).background(StudioStyle.field,in:RoundedRectangle(cornerRadius:8)) }
            Button(L("添加速度点", "Add Tempo Point")) { draft.tempoPoints.append(RhythmTempoPoint(beat:(draft.tempoPoints.last?.beat ?? -4)+4,bpm:draft.bpm)) }
        }
        section(L("波形定位点", "Waveform Markers"),icon:"mappin.and.ellipse") {
            Text(L("拖动波形上的菱形调整音频参考位置；拍位保持不变。速度图仍决定目标时间。", "Drag a diamond to move the audio reference while keeping its beat fixed. The tempo map still sets target times.")).font(.caption2).foregroundStyle(.secondary)
            ForEach(draft.waveformAnchors.indices,id:\.self) {index in HStack {Text(String(format: L("%d · %.2f 拍", "%d · Beat %.2f"), index + 1, draft.waveformAnchors[index].beat.value)).font(.caption);TextField(L("秒", "Seconds"),value:$draft.waveformAnchors[index].time,format:.number.precision(.fractionLength(3))).textFieldStyle(.roundedBorder);Button {draft.waveformAnchors.remove(at:index)} label:{Image(systemName:"trash")}.accessibilityLabel(L("删除波形定位点 \(index+1)", "Delete Waveform Marker \(index+1)")).help(L("删除波形定位点", "Delete Waveform Marker"))}}
            Button(L("在播放头添加定位点", "Add Marker at Playhead")) {guard let map else{return};let beat=max(0,map.beat(atTime:audio.position));guard !draft.waveformAnchors.contains(where:{abs($0.time-audio.position)<0.01 || abs($0.beat.value-beat)<0.01}) else{return};draft.waveformAnchors.append(RhythmWaveformAnchor(beat:ScoreMelodyEditing.fraction(beat),time:audio.position));draft.waveformAnchors.sort{$0.time<$1.time}}.disabled(audio.duration<=0)
        }
        section(L("排练 A/B 选区", "A/B Rehearsal Range"),icon:"repeat") {
            number(L("起点（秒）", "Start (s)"),value:$loopStart);number(L("终点（秒）", "End (s)"),value:$loopEnd)
            Toggle(L("循环此选区", "Loop Range"),isOn:$looping)
            Stepper(L("每遍预备 \(preparationBeats) 拍", "Count-in (beats)  \(preparationBeats)"),value:$preparationBeats,in:0...32)
            number(L("遍间隔（秒）", "Gap (s)"),value:$rehearsalGap)
            Stepper(L("循环次数 \(rehearsalCount)", "Passes  \(rehearsalCount)"),value:$rehearsalCount,in:0...100000)
            Text(L("次数 0＝手动停止；预备不播放原曲。各次回绕按统一采样时间排程，不累计小节时长。", "Set passes to 0 to loop until stopped. The track stays silent during count-in. All passes use one sample clock to avoid drift.")).font(.caption2).foregroundStyle(.secondary)
            Picker(L("保调速度", "Playback Speed"),selection:$auditionRate){ForEach([0.25,0.5,0.75,1,1.25,1.5,2],id:\.self){Text(String(format:"%g×",$0)).tag($0)}}
            Button(L("更新排练区间", "Update Range"),action:storeRehearsalDraft).disabled(audio.duration<=0)
            Button(L("从选区开始 / 局部重听", "Play from Range Start"),action:startSelectedRehearsal).disabled(audio.duration<=0)
            Text(L("排练选段与演出音乐循环分开保存。改变速度时，从选区重新预备。", "The rehearsal range is saved separately from the show loop. Changing speed restarts the count-in.")).font(.caption2).foregroundStyle(.secondary)
        }
        }
        if inspectorTab==2 {
            section(L("自动节拍分析", "Beat Analysis"), icon: "waveform") {
                ScoreBeatAnalysisButton(url: musicURL, trackName: musicTitle, duration: audio.duration, pointCount: draft.tempoPoints.count,
                                        stop: audio.stop, apply: applyAnalysis, openAtStart: $openAnalysis)
                    .disabled(calibrating)
                Text(musicURL == nil ? L("请先选择音乐。", "Choose a track first.") :
                    L("从原曲开头估算节拍。采用后清零拍点微调，输入补偿保持不变。", "Estimate beats from the start of the track. Applying resets the beat offset and keeps input compensation."))
                    .font(.caption).foregroundStyle(StudioStyle.muted).fixedSize(horizontal: false, vertical: true)
                Text(String(format: L("当前 %.2f BPM · 首拍 %.3f 秒", "Current %.2f BPM · First beat %.3f s"),
                            map?.points.first?.bpm ?? draft.bpm, draft.firstBeat + draft.offsetMS / 1000))
                    .font(.caption.monospacedDigit()).foregroundStyle(StudioStyle.white)
            }
            calibrationPanel
        }
        if inspectorTab==3 {selectedNotePanel}
    }.font(.callout) }
    private func section<Content:View>(_ title:String,icon:String,@ViewBuilder content:()->Content)->some View { VStack(alignment:.leading,spacing:12) { Label(title,systemImage:icon).font(.subheadline.bold()).foregroundStyle(accent); content() } }
    private func number(_ label:String,value:Binding<Double>)->some View { HStack { Text(label).font(.caption); Spacer(); TextField(label,value:value,format:.number.precision(.fractionLength(0...3))).textFieldStyle(.roundedBorder).frame(width:85) } }
    private func closeEditor() { if let onClose {onClose()} else {dismiss()} }
    private func reportDirty() {
        let pending = ScoreOverwrite.hasPending(main:text,next:nextPhraseText,phrase:phrase,nextPhrase:draft.players[player].nextPhrase)
        let rehearsalDirty=rehearsalBaseline.map{$0 != rehearsalEditorState} ?? false
        onDirtyChange?(draft != originalConfig || pending || rehearsalDirty)
        let candidate = rehearsalDirty ? (try? selectedRehearsal(forPlayback:false))?.config:nil
        let recoverable=recoveryRehearsal.applying(to:draft,dirty:rehearsalDirty,candidate:candidate)
        onRecoveryChange?(recoverable,player,text,nextPhraseText)
    }
    private func appendInput(pitch: Int? = nil) {
        let note = RhythmNote(denominator: inputValue, dots: inputDots, isRest: inputRest,
                              midiPitch: inputRest ? 60 : (pitch ?? 60), pitched: pitch != nil && !inputRest)
        do {
            var staged=try pendingTextDraft()
            let source=try pendingPhrase()
            let nextBar=inputBeat>=Double(draft.beatsPerBar) ? bar+1:bar
            let at=inputBeat>=Double(draft.beatsPerBar) ? 0:inputBeat
            let result=try ScoreOverwrite.write(source,bar:nextBar,beat:at,note:note,meter:draft.beatsPerBar)
            try staged.setPhrase(result.bars,for:player);draft=staged
            if result.beat==0 {bar=max(0,result.bar-1);inputBeat=Double(draft.beatsPerBar)} else {bar=result.bar;inputBeat=result.beat}
            text=ScoreToken.text(result.bars);selected=nil
        } catch {message=error.localizedDescription}
    }
    private func appendExplicit() {
        mutateBar {$0.append(RhythmNote(denominator:inputValue,dots:inputDots,isRest:inputRest))}
        selected=notes.indices.last
    }
    private func beginInput() {
        if let selected,notes.indices.contains(selected) {inputBeat=notes.prefix(selected).reduce(0){$0+$1.beats}} else {inputBeat=0}
        selected=nil;scoreFocused=true
    }
    private func writeAt(_ beat:Double,_ pitch:Int?=nil) {inputBeat=beat;appendInput(pitch:pitch);scoreFocused=true}
    private var inputPositionLabel:String {
        let boundary=inputBeat>=Double(draft.beatsPerBar)
        return String(format:L("光标：第 %d 小节 · %.3g 拍", "Cursor: bar %d · beat %.3g"),bar+1+(boundary ? 1:0),boundary ? 1:inputBeat+1)
    }
    private var clapInputToolbar: some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:14) {clapPrimaryControls;clapModifiers.fixedSize();noteInspector.fixedSize()}
            VStack(alignment:.leading,spacing:7) {clapPrimaryControls;HStack {clapModifiers;Spacer();noteInspector}}
        }
    }
    private var clapPrimaryControls:some View {
        HStack(spacing:10) {
                Toggle(L("输入模式", "Input"),isOn:$writingNotes).toggleStyle(.button).onChange(of:writingNotes) {_,value in if value {beginInput()};scoreFocused=true}.help(L("N 切换输入；1–7 时值；0 休止；. 附点；A–G 音高", "N input · 1–7 duration · 0 rest · . dot · A–G pitch"))
                ScoreDurationPalette(value:writingNotes ? inputValue:(selected.flatMap{notes.indices.contains($0) ? notes[$0].denominator:nil} ?? inputValue),rest:writingNotes ? inputRest:(selected.flatMap{notes.indices.contains($0) ? notes[$0].isRest:nil} ?? inputRest)) {value in
                    inputValue=value
                    scoreFocused=true
                    if !writingNotes,let i=selected {editNote(i){$0.denominator=value}}
                }
                Spacer(minLength:0)
                Text(writingNotes ? inputPositionLabel : L("选择音符可改时值；N 开始写入", "Select to edit · N to write")).font(.caption).foregroundStyle(.secondary)
                Button {appendInput()} label: {Label(L("写入光标处", "Write at Cursor"),systemImage:"pencil.tip")}.buttonStyle(StudioButtonStyle(compact:true)).disabled(!writingNotes)
            }
    }
    private var clapModifiers: some View {
        HStack(spacing:10) {
            Toggle(L("休止", "Rest"),isOn:Binding(get:{writingNotes ? inputRest:(selected.flatMap{notes.indices.contains($0) ? notes[$0].isRest:nil} ?? inputRest)},set:{value in inputRest=value;if !writingNotes,let i=selected {editNote(i){$0.isRest=value;if value {$0.tieToNext=false}}}})).toggleStyle(.button)
            Picker(L("附点", "Dots"),selection:Binding(get:{writingNotes ? inputDots:(selected.flatMap{notes.indices.contains($0) ? notes[$0].dots:nil} ?? inputDots)},set:{value in inputDots=value;if !writingNotes,let i=selected {editNote(i){$0.dots=value}}})) {ForEach(0...3,id:\.self){Text($0==0 ? "—":String(repeating:"·",count:$0)).tag($0)}}.pickerStyle(.segmented).frame(width:130)
            if let i=selected,notes.indices.contains(i) {
                Toggle(L("延音", "Tie"),isOn:Binding(get:{notes[i].tieToNext},set:{value in editNote(i){$0.tieToNext=value}})).toggleStyle(.button).disabled(notes[i].isRest)
                Button(L("取消选择", "Deselect")) {selected=nil}
            }
        }.controlSize(.small)
    }
    private var noteInspector: some View { VStack(alignment:.leading,spacing:8) {
        HStack {

            Button(L("显式追加", "Append"),action:appendExplicit).help(L("追加到小节末尾，可能超拍", "Append at the end; this can overfill the bar."))
            Button(L("填满余拍", "Fill with Rests")) {mutateBar {ScoreEditing.fill(&$0,beats:draft.beatsPerBar)}}.disabled(notes.reduce(0){$0+ScoreToken.length($1)}>=Double(draft.beatsPerBar)).help(L("用可表示的休止符补齐本小节剩余时值", "Fill the rest of this bar with available rest values."))
            Spacer()
            if let i=selected,notes.indices.contains(i) {Button(L("复制音符", "Duplicate Note")) {mutateBar {guard $0.indices.contains(i) else{return};$0.insert($0[i],at:i+1)}}}
        }
    }.controlSize(.small) }
    private var selectedNotePanel:some View {section(L("所选音符", "Selected Note"),icon:"music.note") {
        if let i=selected,notes.indices.contains(i) {
            Text(L("第 \(bar+1) 小节 · 第 \(i+1) 音", "Bar \(bar+1) · Note \(i+1)")).font(.caption).foregroundStyle(.secondary)
            Text(notes[i].isRest ? L("休止符", "Rest"):notes[i].pitched ? ScoreEditing.pitchName(notes[i].midiPitch):L("拍掌目标", "Clap Target")).font(.title3.weight(.semibold))
            Picker(L("时值", "Value"),selection:Binding(get:{notes[i].denominator},set:{value in editNote(i){$0.denominator=value}})) {ForEach([1,2,4,8,16,32,64],id:\.self){Text(ScoreEditing.noteValueTitle($0)).tag($0)}}
            Picker(L("附点", "Dots"),selection:Binding(get:{notes[i].dots},set:{value in editNote(i){$0.dots=value}})) {ForEach(0...3,id:\.self){Text($0==0 ? L("无附点", "None"):L("\($0) 个附点", "\($0) \($0 == 1 ? "dot" : "dots")")).tag($0)}}
            Toggle(L("休止", "Rest"),isOn:Binding(get:{notes[i].isRest},set:{value in editNote(i){$0.isRest=value;if value {$0.tieToNext=false}}}))
            Toggle(L("延音至后音", "Tie to Next Note"),isOn:Binding(get:{notes[i].tieToNext},set:{value in editNote(i){$0.tieToNext=value}})).disabled(notes[i].isRest).help(L("连接相邻同音高后音，不新增拍掌起音", "Tie to the next note of the same pitch without adding a clap target."))
            Divider()
            Toggle(L("使用音高", "Use Pitch"),isOn:Binding(get:{notes[i].pitched},set:{value in editNote(i){$0.pitched=value}}))
            Stepper(L("音高 \(ScoreEditing.pitchName(notes[i].midiPitch)) · \(notes[i].midiPitch)", "Pitch \(ScoreEditing.pitchName(notes[i].midiPitch)) · \(notes[i].midiPitch)"),value:Binding(get:{notes[i].midiPitch},set:{value in editNote(i){$0.midiPitch=value;$0.pitched=true}}),in:0...127)
            Stepper(L("力度 \(notes[i].velocity)", "Velocity \(notes[i].velocity)"),value:Binding(get:{notes[i].velocity},set:{value in editNote(i){$0.velocity=value}}),in:1...127)
            let onset = notes.prefix(i).reduce(1.0) { $0 + ScoreToken.length($1) }
            Text(String(format: L("起拍 %.3g · 时值 %.3g 拍", "Beat %.3g · Length %.3g beats"), onset, ScoreToken.length(notes[i]))).font(.system(.caption,design:.monospaced)).foregroundStyle(.secondary)
            Divider()
            Button(L("均分为两个音符", "Split into Equal Notes")) {mutateBar {notes in guard notes.indices.contains(i),notes[i].denominator<64 else{return};var n=notes[i];n.denominator *= 2;n.tieToNext=false;notes.replaceSubrange(i...i,with:[n,n])}}.disabled(notes[i].denominator>=64)
            Button(L("删除此音", "Delete Note"),role:.destructive) {_ = deleteSelection()}
            Text(L("音高仅用于教学试听；拍掌判定仍由节奏起音决定。", "Pitch is for preview only. Claps are scored by onset timing.")).font(.caption2).foregroundStyle(.secondary)
        }else{Text(L("在节奏谱、钢琴卷帘或网格中点选音符，属性会显示在这里。", "Select a note in the score, piano roll or grid to see its properties.")).font(.caption).foregroundStyle(.secondary)}
    }}
    private func mutateBar(_ action:(inout [RhythmNote])->Void) {
        do {var p=try pendingPhrase();guard p.indices.contains(bar) else{return};action(&p[bar]);try draft.setPhrase(p,for:player);text=ScoreToken.text(p)}catch{message=error.localizedDescription}
    }
    private func applyAnalysis(_ suggestion: ScoreBeatSuggestion, use: ScoreBeatSuggestion.Use) {
        let next = suggestion.applying(to: draft, use: use)
        guard next != draft else {
            message = L("节拍设置与分析结果一致。", "The beat settings already match the analysis.")
            return
        }
        draft = next
        message = use == .firstBeatOnly
            ? L("已对齐首拍并保留速度图。可按 ⌘Z 撤销。", "Aligned the first beat and kept the tempo map. Press ⌘Z to undo.")
            : suggestion.summary + L(" · 可按 ⌘Z 撤销。", " · Press ⌘Z to undo.")
    }
    private var calibrationPanel: some View { section(L("听音乐跟拍校准", "Tap Calibration"),icon:"hand.tap") {
        Picker(L("校准", "Calibrate"),selection:$calibration){Text(L("速度", "Tempo")).tag(0);Text(L("首拍相位", "First Beat")).tag(1)}.pickerStyle(.segmented)
        Button(calibrating ? L("结束采样", "Stop Sampling") : L("播放所选区间并采样", "Play Range & Record Taps")) { if calibrating { finishCalibration() } else { looping=false;audio.playbackRate=1;auditionRate=1;audio.seek(loopStart);if !audio.playing {audio.play()};taps=[];result=nil;calibrating=true } }.disabled(musicURL==nil)
        if calibrating { Button(L("跟拍 · \(taps.count) 拍", "Tap · \(taps.count)")) { recordTap(at:audio.position) }.buttonStyle(StudioButtonStyle(primary:true,compact:true)).keyboardShortcut(.space,modifiers:[]) }
        if let result { Text(calibration==0 ? String(format:L("建议 %.2f BPM", "Suggested tempo %.2f BPM"),result) : String(format:L("建议增加 %+.1f 毫秒", "Suggested offset change %+.1f ms"),result)).font(.caption); Button(L("采用结果", "Use Result")) { if calibration==0 {draft.bpm=result} else {draft.offsetMS += result}; self.result=nil } }
        Text(L("跟随四分音符，至少 8 拍；稳定 16 拍完成。先校准速度，再校准首拍。相位只调整附近半拍，整拍错位请改首拍位置。Joy-Con 或空格均可跟拍。持续隔拍或倍拍需试听核对。包含个人偏差，不能独立测出硬件延迟。", "Tap at least 8 quarter notes with Space or a Joy-Con. Recording stops after 16 steady taps. Calibrate tempo first, then the first beat. Phase adjustment covers half a beat in either direction. For whole beats, move the first beat manually. Listen for half or double tempo. Results include personal timing and cannot isolate hardware latency.")).font(.caption2).foregroundStyle(.secondary)
    } }
    private var barValid:Bool {abs(notes.reduce(0){$0+ScoreToken.length($1)}-Double(draft.beatsPerBar))<1e-8}
    private var playLocation: ScorePosition? {
        guard let map, let p=try? draft.resolvedPlayer(at:player) else{return nil}
        return ScorePosition(songBeat:map.beat(atTime:audio.position),meter:draft.beatsPerBar,
                             formalStartBar:formalAuditionBar,roundLength:draft.bars,player:p,
                             simultaneous:draft.simultaneousStart)
    }
    private var localPlayBeat: Double? {
        guard let location=playLocation, location.sourceBar == bar else{return nil}
        return location.beatInBar
    }
    private func protectPendingText() -> Bool {
        guard !ScoreOverwrite.hasPending(main:text,next:nextPhraseText,phrase:phrase,nextPhrase:draft.players[player].nextPhrase) else {
            message=L("有尚未更新的文字分谱或接续乐句。请先更新文字，再撤销、重做或执行此操作。", "Part text or the next phrase has pending edits. Update the text before undo, redo or this operation.")
            return false
        }
        return true
    }
    private func undo() { guard isActive else{return}; let pending = !protectPendingText();restoreDraft(revisions.undo(current:draft,pendingText:pending)) }
    private func redo() { guard isActive else{return}; let pending = !protectPendingText();restoreDraft(revisions.redo(current:draft,pendingText:pending)) }
    private func restoreDraft(_ value: RhythmConfig?) {
        guard let value else { return }
        // 撤销节拍分析时保留尚未提交的文字分谱、接续乐句和选音。
        let partsChanged = value.players != draft.players || value.beatsPerBar != draft.beatsPerBar ||
            value.playerCount != draft.playerCount
        message = ""
        undoing = true
        draft = value
        if partsChanged {
            bar = min(bar, max(0, phrase.count - 1))
            syncText()
        }
    }
    private func addBar() {guard protectPendingText() else{return};do {var p=try pendingPhrase();p.append(Array(repeating:RhythmNote(),count:draft.beatsPerBar));try draft.setPhrase(p,for:player);bar=p.count-1;syncText()}catch{message=error.localizedDescription}}
    private func duplicateBar() {guard protectPendingText() else{return};do {var p=try pendingPhrase();guard p.indices.contains(bar) else{return};p.insert(p[bar],at:bar+1);try draft.setPhrase(p,for:player);bar += 1;syncText()}catch{message=error.localizedDescription}}
    private func removeBar() {guard protectPendingText() else{return};do {var p=try pendingPhrase();guard p.count>1,p.indices.contains(bar) else{return};p.remove(at:bar);try draft.setPhrase(p,for:player);bar=min(bar,p.count-1);syncText()}catch{message=error.localizedDescription}}
    private func transposeSelection(_ delta:Int)->KeyPress.Result {guard isActive, let selected,notes.indices.contains(selected) else{return .ignored};editNote(selected){$0.midiPitch=min(127,max(0,$0.midiPitch+delta));$0.pitched=true};return .handled}
    private func stepSelection(_ delta:Int)->KeyPress.Result {guard isActive, !notes.isEmpty else{return .ignored};selected=min(notes.count-1,max(0,(selected ?? (delta>0 ? -1:notes.count))+delta));return .handled}
    private func deleteSelection()->KeyPress.Result {guard isActive, let selected else{return .ignored};if notes.reduce(0,{$0+$1.beats})>Double(draft.beatsPerBar)+1e-9 {mutateBar {if $0.indices.contains(selected){$0.remove(at:selected)}}} else {editNote(selected){$0.isRest=true;$0.tieToNext=false}};self.selected=nil;return .handled}
    private func recordTap(at time:Double) { guard calibrating,audio.playing,time>=loopStart,time<=loopEnd, taps.last.map({time-$0>=0.1}) ?? true else{return};taps.append(time);if taps.count>=16,calibrationEstimate()?.ready == true {finishCalibration()} else if taps.count>=32 {finishCalibration()} }
    private func switchPlayer(_ next:Int) {
        do { let staged=try pendingTextDraft();draft=staged;player=next }
        catch {
            pendingSelectBar = nil
            message=L("请先修正当前分谱：\(error.localizedDescription)", "Fix this part first. \(error.localizedDescription)")
        }
    }
    private func calibrationEstimate() -> RhythmCalibrationEstimate? {
        if calibration == 0 { let c=RhythmTempoCalibrator(); if loopEnd>loopStart {try? c.selectInterval(start:loopStart,end:loopEnd)}; for tap in taps { _ = try? c.add(tap) }; return c.estimate() }
        guard let c=try? RhythmBeatCalibrator(bpm:draft.bpm,baseStartSeconds:draft.firstBeat,currentOffsetMS:draft.offsetMS,inputOffsetMS:draft.inputOffsetMS+localInputOffsetMS) else { return nil }
        for tap in taps { _ = try? c.add(tap) }; return c.estimate()
    }
    private func finishCalibration() { calibrating=false; audio.stop(); guard let estimate=calibrationEstimate(),estimate.ready else {result=nil;message=L("采样不足或不稳定，请连续跟随至少 8 个四分拍", "Tap at least 8 steady quarter notes in a row and try again.");return};result=calibration==0 ? estimate.averageBPM : estimate.offsetMS-draft.offsetMS;message=L("有效 \(estimate.used) 拍，排除 \(estimate.rejected)；\(estimate.message)", "\(estimate.used) taps used, \(estimate.rejected) excluded. \(estimate.message)") }
    private func normalize() { while draft.players.count<3 { draft.players.append(RhythmPlayerConfig()) } }
    private func pendingPhrase() throws -> [[RhythmNote]] {try ScoreToken.preserving(text,existing:phrase)}
    private func syncText() {text=ScoreToken.text(phrase);nextPhraseText=draft.players.indices.contains(player) ? ScoreToken.text(draft.players[player].nextPhrase):"";selected=nil}
    private func pendingNextPhrase() throws -> [[RhythmNote]] {
        if nextPhraseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        return try ScoreToken.preserving(nextPhraseText, existing: draft.players[player].nextPhrase)
    }
    @discardableResult private func applyNextPhrase() -> Bool {
        guard draft.players.indices.contains(player) else { return false }
        do {
            let next = try pendingNextPhrase()
            draft.players[player].nextPhrase = next
            return true
        } catch {
            message = L("接续乐句：\(error.localizedDescription)", "Next phrase — \(error.localizedDescription)")
            return false
        }
    }
    private func editNote(_ i:Int,_ change:(inout RhythmNote)->Void) {
        do {
            var p=try pendingPhrase()
            guard p.indices.contains(bar),p[bar].indices.contains(i) else {message=L("请先更新分谱，再选择音符", "Update the part before selecting a note.");return}
            var changed=p[bar][i];change(&changed)
            p = try ScoreOverwrite.edit(p, bar: bar, index: i, note: changed, meter: draft.beatsPerBar)
            try draft.setPhrase(p,for:player);text=ScoreToken.text(p)
        }catch{message=error.localizedDescription}
    }
    private func applyText() { do { let p=try pendingPhrase(); guard !p.isEmpty,!p.contains(where:{$0.isEmpty}) else{throw ScoreError.message(L("谱面不能为空", "The score can’t be empty."))}; try draft.setPhrase(p,for:player);bar=min(bar,p.count-1);selected=nil;message=L("分谱已更新；应用前会检查每小节拍数", "Part updated. Each bar’s beat count will be checked before applying.") } catch {message=error.localizedDescription} }
    private func preparedDraft(requireExcerpt:Bool=false)throws->RhythmConfig {
        var result=try pendingTextDraft()
        if requireExcerpt || rehearsalTouched || result.rehearsal != nil {result.rehearsal=try selectedRehearsal(forPlayback:false).config}
        try result.materializePhraseLinks();_ = try RhythmEngine(config:result,duration:audio.duration>0 ? audio.duration:3600)
        draft=result
        return result
    }
    private func commitScore(goToMusic:Bool=false) {
        guard isActive else{return}
        do {
            let value=try preparedDraft()
            audio.stop()
            onApply(value)
            if goToMusic {changeMusic?()}
            closeEditor()
        } catch {message=error.localizedDescription}
    }
    private func playExcerpt() {
        guard isActive else{return}
        guard let tryExcerpt else{return}
        do {let value=try preparedDraft(requireExcerpt:true);savedAudioPosition=audio.position;audio.endRehearsal();tryExcerpt(value)}catch{message=error.localizedDescription}
    }
    private func loadRehearsal(resetMissing:Bool=false) {
        guard let config=draft.rehearsal,let map else{if resetMissing {loopStart=0;loopEnd=audio.duration>0 ? min(10,audio.duration):10;preparationBeats=4;rehearsalGap=0;rehearsalCount=0;auditionRate=1;formalAuditionBar=3};return}
        loopStart=map.time(atBeat:config.startBeat.value);loopEnd=map.time(atBeat:config.endBeat.value);preparationBeats=config.preparationBeats;rehearsalGap=config.gapSeconds;rehearsalCount=config.repeatCount;auditionRate=config.playbackRate;formalAuditionBar=config.formalStartBar ?? 3
    }
    private func selectedRehearsal(forPlayback:Bool=true) throws -> RhythmRehearsalPlan {
        guard let map else{throw ScoreError.message(L("请先修正首拍与速度图", "Check the first beat and tempo map first."))}
        var plan=try ScoreRehearsalSelection.make(startSeconds:loopStart,endSeconds:loopEnd,map:map,musicDuration:audio.duration>0 ? audio.duration:nil,preparation:preparationBeats,gap:rehearsalGap,count:forPlayback && !looping ? 1:rehearsalCount,rate:auditionRate,existing:draft.rehearsal)
        var config=plan.config;config.formalStartBar=formalAuditionBar;plan=try RhythmRehearsalPlan(config:config,tempoMap:map);return plan
    }
    private func storeRehearsalDraft() {do {let plan=try selectedRehearsal(forPlayback:false);if audio.hasRehearsal {audio.endRehearsal()};draft.rehearsal=plan.config}catch{message=error.localizedDescription}}
    private func startSelectedRehearsal() {do {let stored=try selectedRehearsal(forPlayback:false);let plan=try selectedRehearsal();audio.endRehearsal();draft.rehearsal=stored.config;try audio.startRehearsal(plan)}catch{message=error.localizedDescription}}
    private func copyMelody(_ notes: [RhythmMelodyNote], _ target: Int, _ start: Double, _ end: Double) {
        // 自由输入区可能尚未写入 draft。不要因切换目标玩家或撤销而丢掉这些文字。
        guard draft.players.indices.contains(player), (try? pendingPhrase()) == phrase,
              (try? pendingNextPhrase()) == draft.players[player].nextPhrase else {
            message = L("请先在拍掌分谱中更新尚未应用的文字分谱或接续乐句，再替换主乐句。",
                        "Update pending part text or the next phrase in Clap Parts before replacing a phrase.")
            return
        }
        do {
            let plan = try ScoreOnsetReplacement(draft: draft, target: target, notes: notes, start: start, end: end)
            guard plan.after != draft else {
                message = L("主乐句与起音相同，无需替换。", "The phrase already matches the onsets.")
                return
            }
            replacement = plan
        } catch { message = error.localizedDescription }
    }
    private func confirmReplacement(_ plan: ScoreOnsetReplacement) {
        guard protectPendingText() else{return}
        guard draft == plan.before else {
            message = L("草稿已更改，请重新选择起音。", "The draft has changed. Select the onsets again.")
            return
        }
        draft = plan.after
        player = plan.target
        bar = 0
        syncText()
        message = L("已替换玩家 \(plan.players) 的主乐句。原旋律保留，可按 ⌘Z 撤销。",
                    "Replaced the main phrase for \(plan.players). The melody is unchanged. Press ⌘Z to undo.")
    }
    private func rebuildAudio() {
        guard let map,audio.duration>0 else{audio.setTracks([:]);return}
        var tracks:[ScoreMixTrack:[ScoreSoundNote]]=[:]
        tracks[.melody]=ScoreMelodyEditing.sounding(draft.melody,map:map)
        let available=map.beat(atTime:audio.duration)
        if available.isFinite,available>0 {
            let count=min(100000,Int(ceil(available)))
            tracks[.metronome]=(0..<count).map {beat in ScoreSoundNote(time:map.time(atBeat:Double(beat)),duration:0.06,pitch:beat%draft.beatsPerBar==0 ? 84:76,velocity:0.8,timbre:3)}
            for p in 0..<draft.playerCount {
                let start=Double((formalAuditionBar-1+(draft.simultaneousStart ? 0:draft.players[p].joinBar-1))*draft.beatsPerBar)
                let bars=min(4096,max(0,Int(ceil((available-start)/Double(draft.beatsPerBar)))))
                if let resolved=try? draft.resolvedPlayer(at:p),let expanded=try? resolved.expandedPhrase(bars:bars,beatsPerBar:draft.beatsPerBar) {
                    var notes=ScoreSequence.notes(phrase:expanded,map:map,duration:audio.duration,repeating:false,startBeat:start)
                    for i in notes.indices {notes[i].timbre=2;notes[i].duration=min(0.16,notes[i].duration)}
                    tracks[ScoreMixTrack(rawValue:3+p)!]=notes
                }
            }
        }
        audio.setTracks(tracks)
    }
    private func clock(_ t:Double)->String {
        let ms = Int((max(0,min(86_400,t))*1000).rounded())
        return String(format:"%02d:%02d.%03d",ms/60_000,(ms/1000)%60,ms%1000)
    }
}

struct ScoreNotation: View {
    let notes:[RhythmNote]; let beats:Int; let piano:Bool; let selected:Int?; let accent:Color
    let playBeat:Double?
    let select:(Int)->Void
    let change:(Int,Int?,Int?)->Void
    let insert:(Int?)->Void
    var cursorBeat:Double?=nil
    var inputDenominator=4
    var inputDots=0
    var write:((Double,Int?)->Void)?=nil
    @State private var hover: ScorePartLayout.Target?
    @State private var dragIndex:Int?
    @State private var dragDelta=CGSize.zero
    @State private var resizing=false
    @State private var pitchCenter=60
    private var pitched:Bool {notes.contains{$0.pitched}}
    private var centerPitch:Int {pitchCenter}
    private func x(_ beat:Double,_ width:Double)->Double { 52+beat/Double(max(1,beats))*(width-78) }
    var body:some View { GeometryReader { geo in
        let layout = ScorePartLayout(notes: notes, meter: beats, width: geo.size.width, piano: piano)
        Canvas { c,size in draw(context:c,size:size) }
        .overlay(alignment:.topLeading) {
            // Each menu captures its own note, even if the pointer leaves while the menu is open.
            ForEach(layout.columns) { column in
                let width = max(0, min(column.end, geo.size.width) - column.start)
                if width > 0 {
                    Color.clear.frame(width:width,height:geo.size.height).contentShape(Rectangle())
                        .contextMenu { noteMenu(column.id) }.offset(x:column.start)
                }
            }
        }
        .contentShape(Rectangle())
        .studioPointer(drag: dragIndex == nil ? nil : (resizing ? .resizeHorizontal : .resizeVertical)) { point, _ in
            if write != nil {return .pencil}
            return layout.target(at:point.x)?.pointer ?? .pencil
        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): hover = layout.target(at:point.x)
            case .ended: hover = nil
            }
        }
        .gesture(DragGesture(minimumDistance:2).onChanged {value in
            guard write == nil else{return}
            if dragIndex == nil, let target = layout.target(at:value.startLocation.x) {
                dragIndex = target.index
                resizing = target.resizing
                select(target.index)
            }
            dragDelta=value.translation
        }.onEnded {value in
            defer{dragIndex=nil;dragDelta = .zero;resizing=false}
            guard let index=dragIndex,notes.indices.contains(index) else{return}
            if resizing {let target=ScoreToken.length(notes[index])+Double(value.translation.width)/(geo.size.width-78)*Double(beats);change(index,nil,ScoreEditing.denominator(for:target,dots:notes[index].dots))}
            else {change(index,ScoreEditing.pitch(notes[index].midiPitch,verticalDelta:value.translation.height,pixelsPerSemitone:piano ? 8:6),nil)}
        })
        .onTapGesture(count:2) {point in if write != nil {return};if let index=layout.target(at:point.x)?.index {select(index);change(index,nil,notes[index].denominator<64 ? notes[index].denominator*2:notes[index].denominator)}else{insert(piano ? min(127,max(0,centerPitch-Int(((point.y-geo.size.height/2)/8).rounded()))):nil)}}
        .onTapGesture {point in if write != nil {writePoint(point,size:geo.size);return};if let index=layout.target(at:point.x)?.index {select(index)}}
        .onAppear {let pitches=notes.map(\.midiPitch).sorted();pitchCenter=pitches.isEmpty ? 60:pitches[pitches.count/2]}
        .help(piano ? L("上下拖动调整音高，拖右边缘调整时值。双击音符缩短一半，双击空白使用工具栏时值添加音符。", "Drag vertically for pitch or drag the right edge for duration. Double-click a note to halve it, or empty space to insert the toolbar value."):L("点击选音，上下拖动调整音高。双击音符缩短一半，双击空白使用工具栏时值添加音符。", "Click to select and drag vertically for pitch. Double-click a note to halve it, or empty space to insert the toolbar value."))
    } }
    private func writePoint(_ point:CGPoint,size:CGSize) {
        let raw=(point.x-52)/max(1,size.width-78)*Double(beats)
        let beat=ScoreInputSnap.beat(raw,meter:beats,denominator:inputDenominator,dots:inputDots)
        let offset=Int(((point.y-size.height/2)/8).rounded())
        // 无音高的拍掌谱写节奏。卷帘与五线谱按实际点击高度输入试听音高。
        let pitch: Int?
        if piano {
            pitch = min(127,max(0,centerPitch-offset))
        } else if pitched {
            let step = Int(((size.height/2 + 36 - point.y)/6).rounded())
            let octave = Int(floor(Double(step)/7))
            pitch = min(127,max(0,60 + octave*12 + [0,2,4,5,7,9,11][step-octave*7]))
        } else { pitch = nil }
        write?(beat,pitch)
    }
    private func draw(context c:GraphicsContext,size:CGSize) {
            let mid=size.height/2
            if piano {
                for pitch in max(0,centerPitch-24)...min(127,centerPitch+24) { let y=mid-Double(pitch-centerPitch)*8; if y>=0 && y<size.height { var p=Path();p.move(to:CGPoint(x:30,y:y));p.addLine(to:CGPoint(x:size.width-16,y:y)); if [1,3,6,8,10].contains(pitch%12) {c.fill(Path(CGRect(x:30,y:y-4,width:size.width-46,height:8)),with:.color(StudioStyle.white.opacity(0.055)))}
                    c.stroke(p,with:.color(StudioStyle.white.opacity(pitch%12==0 ? 0.26:0.09)),lineWidth:1); if pitch%12==0 {c.draw(Text("C\(pitch/12-1)").font(.system(size:9)).foregroundColor(StudioStyle.muted),at:CGPoint(x:16,y:y))} } }
            } else {
                for line in (pitched ? -2...2:0...0) { var p=Path();p.move(to:CGPoint(x:22,y:mid+Double(line)*12));p.addLine(to:CGPoint(x:size.width-20,y:mid+Double(line)*12));c.stroke(p,with:.color(StudioStyle.white.opacity(0.5)),lineWidth:1) }
                if pitched {c.draw(Text("𝄞").font(.system(size:55)).foregroundColor(StudioStyle.white),at:CGPoint(x:28,y:mid-3))}
            }
            for beat in 0...max(1,beats) { let xx=x(Double(beat),size.width);var p=Path();p.move(to:CGPoint(x:xx,y:16));p.addLine(to:CGPoint(x:xx,y:size.height-16));c.stroke(p,with:.color(StudioStyle.white.opacity(beat==0 || beat==beats ? 0.33:0.12)),lineWidth:1);if beat<beats {c.draw(Text("\(beat+1)").font(.system(size:10)).foregroundColor(StudioStyle.muted),at:CGPoint(x:xx,y:10))} }
            var onsets:[Double]=[];var cursor=0.0;for note in notes {onsets.append(cursor);cursor += ScoreToken.length(note)}
            func canBeam(_ a:Int,_ b:Int)->Bool {guard notes.indices.contains(a),notes.indices.contains(b) else{return false};return !notes[a].isRest && !notes[b].isRest && notes[a].denominator>=8 && notes[b].denominator>=8 && floor(onsets[a]+0.00001)==floor(onsets[b]+0.00001)}
            func staffY(_ n:RhythmNote)->Double {guard pitched else{return mid};let pitch=min(127,max(0,n.midiPitch));let degrees=[0,0,1,1,2,3,3,4,4,5,5,6];return mid+36-Double((pitch/12-5)*7+degrees[pitch%12])*6}
            var beat=0.0
            for (i,originalNote) in notes.enumerated() {
                var n=originalNote
                if dragIndex==i {if resizing {n.denominator=ScoreEditing.denominator(for:ScoreToken.length(n)+Double(dragDelta.width)/(size.width-78)*Double(beats),dots:n.dots)}else{n.midiPitch=ScoreEditing.pitch(n.midiPitch,verticalDelta:dragDelta.height,pixelsPerSemitone:piano ? 8:6)}}
                let xx=x(beat,size.width);let width=ScoreToken.length(n)/Double(max(1,beats))*(size.width-78);let sounding=playBeat.map{$0>=beat && $0<beat+ScoreToken.length(originalNote)} ?? false;let color=selected==i || sounding ? accent:StudioStyle.white
                let hovering = dragIndex == nil && hover?.index == i
                if selected==i || hovering {
                    let rect = CGRect(x:xx,y:25,width:width,height:size.height-42)
                    c.fill(Path(roundedRect:rect,cornerRadius:4),with:.color(accent.opacity(selected==i ? 0.09:0.05)))
                    if selected==i {c.stroke(Path(roundedRect:rect,cornerRadius:4),with:.color(accent.opacity(0.45)),lineWidth:1)}
                }
                if piano {
                    let y = mid-Double(n.midiPitch-centerPitch)*8
                    let inset = min(2, width * 0.08)
                    let rect = CGRect(x:xx+inset,y:y-7,width:max(1,width-2*inset),height:14)
                    let style = ScoreBlockStyle(rest:n.isRest, highlighted:selected==i || sounding)
                    let block = Path(roundedRect:rect,cornerRadius:3)
                    c.fill(block, with:.color(style.fill))
                    c.stroke(block, with:.color(style.border), lineWidth: 0.8)
                    if width>34 {c.draw(Text(n.isRest ? L("休止", "Rest"):ScoreEditing.pitchName(n.midiPitch)).font(.system(size:9,weight:.medium)).foregroundColor(style.label),at:CGPoint(x:xx+min(width/2,28),y:y))}
                    if selected==i || hovering {
                        let hot = hovering && hover?.resizing == true || dragIndex == i && resizing
                        let edge = xx + width - min(5, width * 0.18)
                        c.fill(Path(CGRect(x:edge-0.75,y:y-4,width:1.5,height:8)),with:.color(style.label))
                        if hot {
                            c.fill(Path(CGRect(x:xx+width-2,y:25,width:2,height:size.height-42)),with:.color(accent.opacity(0.7)))
                        }
                    }
                }
                else {
                    // Diatonic staff placement: C4 has its own ledger line below the staff.
                    let pc=((n.midiPitch%12)+12)%12;let degrees=[0,0,1,1,2,3,3,4,4,5,5,6];let step=(n.midiPitch/12-5)*7+degrees[pc];let y=pitched ? mid+36-Double(step)*6:mid
                    if n.isRest {
                        if n.denominator<=2 { c.fill(Path(CGRect(x:xx+1,y:mid+(n.denominator==1 ? -12 : -5),width:15,height:5)),with:.color(color)) }
                        else if n.denominator==4 { var rest=Path();rest.move(to:CGPoint(x:xx+10,y:mid-18));rest.addLine(to:CGPoint(x:xx+15,y:mid-9));rest.addLine(to:CGPoint(x:xx+7,y:mid));rest.addLine(to:CGPoint(x:xx+13,y:mid+8));rest.addQuadCurve(to:CGPoint(x:xx+7,y:mid+18),control:CGPoint(x:xx-2,y:mid+8));c.stroke(rest,with:.color(color),style:StrokeStyle(lineWidth:2.8,lineCap:.round,lineJoin:.round)) }
                        else { let flags=max(1,min(4,Int(log2(Double(max(1,n.denominator))))-2));var stem=Path();stem.move(to:CGPoint(x:xx+15,y:mid-17));stem.addLine(to:CGPoint(x:xx+7,y:mid+18));c.stroke(stem,with:.color(color),lineWidth:2);for f in 0..<flags {let yy=mid-13+Double(f)*7;c.fill(Path(ellipseIn:CGRect(x:xx+2,y:yy-3,width:6,height:6)),with:.color(color));var hook=Path();hook.move(to:CGPoint(x:xx+5,y:yy));hook.addQuadCurve(to:CGPoint(x:xx+14-Double(f),y:yy-2),control:CGPoint(x:xx+10,y:yy+5));c.stroke(hook,with:.color(color),lineWidth:1.7)} }
                    }
                    else {
                        let head=Path(ellipseIn:CGRect(x:xx,y:y-4,width:12,height:8));if n.denominator<=2 {c.stroke(head,with:.color(color),lineWidth:2)}else{c.fill(head,with:.color(color))}
                        if y>=mid+36 { for yy in stride(from:mid+36,through:y,by:12) {var ledger=Path();ledger.move(to:CGPoint(x:xx-3,y:yy));ledger.addLine(to:CGPoint(x:xx+16,y:yy));c.stroke(ledger,with:.color(color),lineWidth:1)} }
                        if y<=mid-36 { for yy in stride(from:mid-36,through:y,by:-12) {var ledger=Path();ledger.move(to:CGPoint(x:xx-3,y:yy));ledger.addLine(to:CGPoint(x:xx+16,y:yy));c.stroke(ledger,with:.color(color),lineWidth:1)} }
                        if pitched && [1,3,6,8,10].contains(pc) {c.draw(Text("♯").font(.system(size:18)).foregroundColor(color),at:CGPoint(x:xx-9,y:y))}
                        if n.denominator>1 {var stem=Path();stem.move(to:CGPoint(x:xx+11,y:y));stem.addLine(to:CGPoint(x:xx+11,y:y-32));c.stroke(stem,with:.color(color),lineWidth:1.5)
                            let flags=max(0,Int(log2(Double(max(1,n.denominator))))-2);for f in 0..<flags where !(canBeam(i,i+1) && f<Int(log2(Double(notes[i+1].denominator)))-2) && !(canBeam(i-1,i) && f<Int(log2(Double(notes[i-1].denominator)))-2) { var flag=Path();let yy=y-31+Double(f)*6;flag.move(to:CGPoint(x:xx+11,y:yy));flag.addQuadCurve(to:CGPoint(x:xx+19,y:yy+12),control:CGPoint(x:xx+26,y:yy+3));c.stroke(flag,with:.color(color),lineWidth:2) }
                        }
                        if n.tieToNext {var tie=Path();tie.move(to:CGPoint(x:xx+7,y:y+9));tie.addQuadCurve(to:CGPoint(x:xx+width+5,y:y+9),control:CGPoint(x:xx+width/2,y:y+24));c.stroke(tie,with:.color(color),lineWidth:1.5)}
                    }
                    for dot in 0..<max(0,min(3,n.dots)) {c.fill(Path(ellipseIn:CGRect(x:xx+17+Double(dot)*5,y:(n.isRest ? mid:y)-3,width:3,height:3)),with:.color(color))}
                };beat += ScoreToken.length(originalNote)
            }
            if !piano,notes.count>1 {for i in 0..<(notes.count-1) where canBeam(i,i+1) {let levels=max(0,min(4,Int(log2(Double(min(notes[i].denominator,notes[i+1].denominator))))-2));for level in 0..<levels {var beam=Path();let dy=Double(level)*6;beam.move(to:CGPoint(x:x(onsets[i],size.width)+11,y:staffY(notes[i])-31+dy));beam.addLine(to:CGPoint(x:x(onsets[i+1],size.width)+11,y:staffY(notes[i+1])-31+dy));c.stroke(beam,with:.color(StudioStyle.white),lineWidth:3)}}}
            if let cursorBeat {let xx=x(cursorBeat,size.width);var cursor=Path();cursor.move(to:CGPoint(x:xx,y:20));cursor.addLine(to:CGPoint(x:xx,y:size.height-12));c.stroke(cursor,with:.color(accent),lineWidth:2.5);c.draw(Text("✎").foregroundColor(accent),at:CGPoint(x:xx+7,y:19))}
            if let playBeat,playBeat>=0,playBeat<=Double(beats) {var playhead=Path();let xx=x(playBeat,size.width);playhead.move(to:CGPoint(x:xx,y:21));playhead.addLine(to:CGPoint(x:xx,y:size.height-12));c.stroke(playhead,with:.color(StudioStyle.danger),lineWidth:1.5)}
    }
    @ViewBuilder private func noteMenu(_ index: Int) -> some View {
        let note = notes[index]
        Button(L("升高半音", "Raise by a Semitone")) { change(index,note.midiPitch+1,nil) }.disabled(note.midiPitch>=127)
        Button(L("降低半音", "Lower by a Semitone")) { change(index,note.midiPitch-1,nil) }.disabled(note.midiPitch<=0)
        Button(L("缩短一半", "Halve Duration")) { change(index,nil,note.denominator*2) }.disabled(note.denominator>=64)
        Button(L("延长一倍", "Double Duration")) { change(index,nil,note.denominator/2) }.disabled(note.denominator<=1)
    }
}
