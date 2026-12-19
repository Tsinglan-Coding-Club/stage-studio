import SwiftUI
import AppKit

struct ScoreMelodyEditing {
    static func repairedTies(_ notes:[RhythmMelodyNote])->[RhythmMelodyNote] {
        notes.map {note in var n=note;if n.tieToNext && !notes.contains(where:{$0.id != n.id && $0.midiPitch==n.midiPitch && abs($0.beat.value-n.beat.value-n.duration.value)<1e-9}) {n.tieToNext=false};return n}
    }
    static func insertingRest(_ notes:[RhythmMelodyNote],from start:Double,through end:Double)->[RhythmMelodyNote] {
        var result:[RhythmMelodyNote]=[]
        for note in notes {
            let first=note.beat.value,last=first+note.duration.value
            if last<=start || first>=end {result.append(note);continue}
            if first<start {var left=note;left.duration=fraction(start-first);left.tieToNext=false;result.append(left)}
            if last>end {var right=note;right.id=UUID();right.beat=fraction(end);right.duration=fraction(last-end);result.append(right)}
        }
        return repairedTies(result)
    }
    static func spelling(_ duration:Double)->RhythmNote? {
        for denominator in [1,2,4,8,16,32,64] {for dots in 0...3 {let note=RhythmNote(denominator:denominator,dots:dots);if abs(note.beats-duration)<1e-8{return note}}};return nil
    }
    static func fraction(_ value:Double)->RhythmFraction {RhythmFraction(numerator:Int((max(0,value)*128).rounded()),denominator:128)}
    static func snapped(_ value:Double,denominator:Int)->Double {let step=4/Double(denominator);return max(0,(value/step).rounded()*step)}
    static func moved(_ notes:[RhythmMelodyNote],beatDelta:Double,pitchDelta:Int,snap:Int)->[RhythmMelodyNote] {
        guard !notes.isEmpty else{return []}
        let step=4/Double(snap);let delta=(beatDelta/step).rounded()*step
        let safeBeat=max(-(notes.map{$0.beat.value}.min() ?? 0),delta)
        let safePitch=min(127-(notes.map(\.midiPitch).max() ?? 60),max(-(notes.map(\.midiPitch).min() ?? 60),pitchDelta))
        return notes.map {note in var n=note;n.beat=fraction(note.beat.value+safeBeat);n.midiPitch += safePitch;return n}
    }
    static func duplicate(_ notes:[RhythmMelodyNote],selected:Set<UUID>,by beats:Double)->[RhythmMelodyNote] {
        notes.filter{selected.contains($0.id)}.map {note in var copy=note;copy.id=UUID();copy.beat=fraction(note.beat.value+beats);return copy}
    }
    static func attacks(in melody:[RhythmMelodyNote],selected:Set<UUID>)->[RhythmMelodyNote] {
        var incoming:[Int:Double]=[:];var attacks:[RhythmMelodyNote]=[]
        for note in melody.sorted(by:{$0.beat.value<$1.beat.value}) {let tied=incoming[note.midiPitch].map{abs($0-note.beat.value)<1e-9} ?? false;if selected.contains(note.id),!tied {var attack=note;attack.tieToNext=false;attacks.append(attack)};incoming[note.midiPitch]=note.tieToNext ? note.beat.value+note.duration.value:nil}
        return attacks
    }
    static func sounding(_ melody:[RhythmMelodyNote],map:RhythmTempoMap)->[ScoreSoundNote] {
        let sorted=melody.sorted {$0.beat.value<$1.beat.value};var result:[ScoreSoundNote]=[];var ties:[Int:Int]=[:]
        for note in sorted {
            let time=map.time(atBeat:note.beat.value);let end=map.time(atBeat:note.beat.value+note.duration.value)
            if let previous=ties[note.midiPitch],abs(result[previous].time+result[previous].duration-time)<1e-7 {result[previous].duration=end-result[previous].time;if !note.tieToNext {ties[note.midiPitch]=nil}}
            else {result.append(ScoreSoundNote(time:time,duration:end-time,pitch:note.midiPitch,velocity:Double(note.velocity)/127,timbre:1));ties[note.midiPitch]=note.tieToNext ? result.count-1:nil}
        }
        return result
    }
}

/// 选区可能只有延音的后半段。先按整首旋律解析延音，再决定能否替换分谱。
struct ScoreOnsetSource: Equatable {
    let melody: [RhythmMelodyNote]
    let selected: Set<UUID>
    let firstBeat: Double
    let span: Double
    let meter: Int

    struct Selection {
        let attacks: [RhythmMelodyNote]
        let start, end: Double
    }

    func selection() -> Selection? {
        guard meter > 0 else { return nil }
        let notes = melody.filter {
            selected.isEmpty ? ($0.beat.value >= firstBeat && $0.beat.value < firstBeat + span) : selected.contains($0.id)
        }
        guard let first = notes.map(\.beat.value).min(),
              let last = notes.map({ $0.beat.value + $0.duration.value }).max() else { return nil }
        let attacks = ScoreMelodyEditing.attacks(in: melody, selected: Set(notes.map(\.id)))
        guard !attacks.isEmpty else { return nil }
        let bar = Double(meter)
        let start = selected.isEmpty ? firstBeat : floor(first / bar) * bar
        let end = selected.isEmpty ? firstBeat + span : ceil(last / bar) * bar
        return Selection(attacks: attacks, start: start, end: max(start + bar, end))
    }
}

/// 同一套几何决定谱面绘制、铅笔落点、选择和拖动手柄。
struct ScoreMelodyLayout {
    let grid: MelodyAxis
    let middlePitch, accidental, snap: Int
    enum Target: Equatable {
        case seek, key(Int), write(beat: Double, pitch: Int), note(UUID, resizing: Bool), marquee
        var pointer: StudioPointer {
            switch self {
            case .seek: return .scrub
            case .key: return .pointingHand
            case .write: return .pencil
            case .note(_, let resizing): return resizing ? .resizeHorizontal : .move
            case .marquee: return .crosshair
            }
        }
    }

    func target(at point: CGPoint, notes: [RhythmMelodyNote], writing: Bool, canSeek: Bool) -> Target? {
        guard CGRect(origin:.zero,size:grid.size).contains(point), point.y < MelodyAxis.playersTop else { return nil }
        if point.y < MelodyAxis.staffTop {
            return canSeek && point.x >= grid.left - 5 ? .seek : nil
        }
        let roll = point.y >= MelodyAxis.rollTop
        if point.x < grid.left - 8 { return roll ? .key(pitch(point)) : nil }
        guard point.x < grid.right else { return nil }
        if writing {
            let snapped = ScoreMelodyEditing.snapped(grid.beat(point.x),denominator:snap)
            let beat = min(grid.first + grid.span - 4/Double(snap), max(grid.first,snapped))
            return .write(beat:beat,pitch:pitch(point))
        }
        if roll {
            for note in notes.reversed() {
                guard note.beat.value + note.duration.value > grid.first, note.beat.value < grid.first + grid.span else { continue }
                let rect = pianoRect(note)
                guard rect.insetBy(dx:-1,dy:-0.5).contains(point) else { continue }
                return .note(note.id,resizing:abs(point.x-rect.maxX) < min(10,rect.width*0.3))
            }
        } else if let note = notes.lazy.filter({
            $0.beat.value >= grid.first && $0.beat.value < grid.first + grid.span && staffRect($0).contains(point)
        }).min(by: {
            abs(staffY($0.midiPitch)-point.y) < abs(staffY($1.midiPitch)-point.y)
        }) {
            return .note(note.id,resizing:false)
        }
        return .marquee
    }
    func pitch(_ point:CGPoint)->Int {
        if point.y>=MelodyAxis.rollTop {return min(127,max(0,middlePitch-Int(((point.y-MelodyAxis.rollCenter)/MelodyAxis.row).rounded())))}
        return staffPitch(y:point.y,alteration:accidental)
    }
    func staffPitch(y:Double,alteration:Int)->Int {
        let steps=Int(((187-y)/4.5).rounded())
        let octave=Int(floor(Double(steps)/7)), degree=((steps%7)+7)%7
        return min(127,max(0,60+octave*12+[0,2,4,5,7,9,11][degree]+alteration))
    }
    func staffY(_ midi:Int)->Double {
        let degrees=accidental<0 ? [0,1,1,2,2,3,4,4,5,5,6,6] : [0,0,1,1,2,3,3,4,4,5,5,6]
        return 187-Double((midi/12-5)*7+degrees[midi%12])*4.5
    }
    func pianoRect(_ note:RhythmMelodyNote)->CGRect {
        return CGRect(x:grid.x(note.beat.value)+1,y:MelodyAxis.rollCenter-Double(note.midiPitch-middlePitch)*MelodyAxis.row-4,
                      width:max(3,note.duration.value*grid.scale-2),height:8)
    }
    func staffRect(_ note:RhythmMelodyNote)->CGRect {
        CGRect(x:grid.x(note.beat.value)-2,y:max(119,min(201,staffY(note.midiPitch)))-5,width:16,height:10)
    }
}

struct ScoreMelodyWorkspace:View {
    @Environment(\.isEnabled) private var isEnabled
    @Binding var melody:[RhythmMelodyNote]
    let meter:Int
    let playerCount:Int
    let playBeat:Double?
    let audition:(Int,Int)->Void
    let copyOnsets:([RhythmMelodyNote],Int,Double,Double)->Void
    @State private var selected:Set<UUID>=[]
    @State private var tool=0
    @State private var followPlayback=true
    @State private var inputBeat:Double?
    @State private var denominator=8
    @State private var dots=0
    @State private var snap=8
    @State private var velocity=88
    @State private var firstBar=1
    @State private var pitchCenter=64
    @State private var visibleBars=2
    @State private var restTool=false
    @State private var drag:[RhythmMelodyNote]=[]
    @State private var delta=CGSize.zero
    @State private var resize=false
    @State private var marquee: CGRect?
    @State private var gestureNote:UUID?
    @State private var copyTarget=0
    @State private var hasOnsets = false
    private var onsetSource: ScoreOnsetSource {
        ScoreOnsetSource(melody: melody, selected: selected, firstBeat: firstBeat, span: span, meter: meter)
    }
    private var onsetHint: String {
        if !hasOnsets {
            return selected.isEmpty ? L("当前小节没有可用起音。", "No onsets in the visible bars.")
                                    : L("选区没有可用起音，请选择非延续音。", "Select a note with a new onset.")
        }
        return selected.isEmpty ? L("未选音符，使用当前窗口内的全部起音。", "Uses all onsets in the visible bars.")
                                : L("仅用所选起音，和弦与延音只计一次。", "Uses selected onsets. Chords and ties count once.")
    }
    @State private var clipboard:[RhythmMelodyNote]=[]
    @FocusState private var focused:Bool
    private let blue = MelodyAxis.accent
    private let reference: MelodyReference?
    @State private var accidental = 0
    @State private var staffDrag = false
    @State private var hover: ScoreMelodyLayout.Target?
    @GestureState private var seeking = false
    init(melody:Binding<[RhythmMelodyNote]>,meter:Int,playerCount:Int,playBeat:Double?,audition:@escaping(Int,Int)->Void,copyOnsets:@escaping([RhythmMelodyNote],Int,Double,Double)->Void,selection:Set<UUID>=[],reference:MelodyReference?=nil) {self.reference=reference;_melody=melody;self.meter=meter;self.playerCount=playerCount;self.playBeat=playBeat;self.audition=audition;self.copyOnsets=copyOnsets;_selected=State(initialValue:selection)}
    private var firstBeat:Double {Double((firstBar-1)*meter)}
    private var span:Double {Double(visibleBars*meter)}
    private var picked:[RhythmMelodyNote] {melody.filter{selected.contains($0.id)}}
    private var middlePitch:Int {min(121,max(6,pitchCenter))}
    private func fitPitch() {let pitches=melody.filter{$0.beat.value+$0.duration.value>firstBeat && $0.beat.value<firstBeat+span}.map(\.midiPitch).sorted();guard let low=pitches.first,let high=pitches.last else{return}
        pitchCenter=high-low<=12 ? (low+high)/2:pitches[pitches.count/2]}
    var body:some View {VStack(alignment:.leading,spacing:7) {
        writeControls
        ViewThatFits(in:.horizontal) {HStack {pageControls;Spacer();Toggle(L("跟随播放", "Follow Playback"),isOn:$followPlayback).toggleStyle(.checkbox)};VStack(alignment:.leading) {pageControls;Toggle(L("跟随播放", "Follow Playback"),isOn:$followPlayback).toggleStyle(.checkbox)}}
        ScrollView { VStack(alignment:.leading,spacing:7) {
        HStack {
            Picker(L("复制起音到", "Target"),selection:$copyTarget){ForEach(0..<playerCount,id:\.self){Text(L("玩家 \(["A","B","C"][$0])", "Player \(["A","B","C"][$0])")).tag($0)}}.frame(width:StudioLanguage.isEnglish ? 155 : 170).id(StudioLanguage.current)
            Button(L("用起音替换分谱…", "Replace Part with Onsets…")) {
                guard let selection = onsetSource.selection() else { return }
                copyOnsets(selection.attacks, copyTarget, selection.start, selection.end)
            }.buttonStyle(.borderedProminent).tint(StudioStyle.actionFill).fixedSize().disabled(!hasOnsets || !(0..<playerCount).contains(copyTarget))
            Spacer()
            Text(onsetHint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false, vertical:true)
        }.controlSize(.small)
        if !picked.isEmpty {selectionInspector}
        GeometryReader {geo in
            let map = layout(geo.size)
            let canSeek = reference?.tempoMap != nil
            let dragPointer: StudioPointer? = seeking ? .scrub : marquee != nil ? .crosshair :
                drag.isEmpty ? nil : (resize ? .resizeHorizontal : .move)
            Canvas {context,size in draw(context:context,size:size)}
                .background(StudioStyle.surface,in:RoundedRectangle(cornerRadius:5)).overlay(RoundedRectangle(cornerRadius:5).stroke(StudioStyle.line))
                .contentShape(Rectangle())
                .studioPointer(drag: dragPointer) { point, _ in
                    return map.target(at:point,notes:melody,writing:tool==1,canSeek:canSeek)?.pointer
                }
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        let target = map.target(at:point,notes:melody,writing:tool==1,canSeek:canSeek)
                        if target != hover { hover = target }
                    case .ended: hover = nil
                    }
                }
                .onTapGesture {point in
                    guard let target = map.target(at:point,notes:melody,writing:tool==1,canSeek:canSeek) else { return }
                    focused=true
                    switch target {
                    case .seek: seek(point.x,map.grid)
                    case .key(let pitch): audition(pitch,velocity)
                    case .write(let beat,let pitch): write(at:beat,pitch:pitch)
                    case .note(let id,_):
                        guard let note = melody.first(where: { $0.id == id }) else { return }
                        if NSEvent.modifierFlags.contains(.shift) {
                            if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
                        } else { selected = [id] }
                        velocity = note.velocity
                        if let spelling=ScoreMelodyEditing.spelling(note.duration.value) {denominator=spelling.denominator;dots=spelling.dots}
                        audition(note.midiPitch,note.velocity)
                    case .marquee: selected = []
                    }
                }
                .gesture(DragGesture(minimumDistance:3).updating($seeking) { value, state, _ in
                    state = canSeek && value.startLocation.y < MelodyAxis.staffTop && value.startLocation.x >= map.grid.left - 5
                }.onChanged {value in
                    if drag.isEmpty,marquee==nil {
                        // 铅笔只在点按时写入，拖动沿用选择工具的行为。
                        let start = value.startLocation
                        staffDrag = start.y < MelodyAxis.rollTop
                        switch map.target(at:start,notes:melody,writing:false,canSeek:canSeek) {
                        case .note(let id,let resizing):
                            gestureNote = id
                            if !selected.contains(id) { selected = [id] }
                            drag = melody.filter { selected.contains($0.id) }
                            resize = resizing
                        case .marquee: marquee = CGRect(origin:start,size:.zero)
                        default: return
                        }
                        focused = true
                    }
                    if marquee != nil {marquee=CGRect(x:min(value.startLocation.x,value.location.x),y:min(value.startLocation.y,value.location.y),width:abs(value.translation.width),height:abs(value.translation.height))}else{delta=value.translation}
                }.onEnded {value in
                    defer{drag=[];delta = .zero;resize=false;marquee=nil;gestureNote=nil}
                    if value.startLocation.y < MelodyAxis.staffTop, value.startLocation.x >= map.grid.left - 5 { seek(value.location.x,map.grid);return }
                    guard !drag.isEmpty || marquee != nil else { return }
                    if let marquee {
                        let grid=axis(geo.size)
                        let staff=marquee.intersection(CGRect(x:grid.left-8,y:MelodyAxis.staffTop,width:grid.right-grid.left+8,height:MelodyAxis.rollTop-MelodyAxis.staffTop))
                        let roll=marquee.intersection(CGRect(x:grid.left,y:MelodyAxis.rollTop,width:grid.right-grid.left,height:MelodyAxis.playersTop-MelodyAxis.rollTop))
                        selected=Set(melody.filter { note in
                            roll.intersects(map.pianoRect(note)) ||
                            (note.beat.value>=firstBeat && note.beat.value<firstBeat+span && staff.intersects(map.staffRect(note)))
                        }.map(\.id))
                        return
                    }
                    let updated=transformed(size:geo.size);for note in updated {if let index=melody.firstIndex(where:{$0.id==note.id}){melody[index]=note}};melody=ScoreMelodyEditing.repairedTies(melody)
                })
        }.frame(height:MelodyAxis.height).accessibilityLabel(L("旋律五线谱与钢琴卷帘", "Melody Staff and Piano Roll")).focusable().focused($focused).focusEffectDisabled()
            .onKeyPress(.delete) {removeSelection();return .handled}
            .onKeyPress(characters:CharacterSet(charactersIn:"12345670.nabcdefg"),phases:.down) {press in
                guard isEnabled, press.modifiers.intersection([.command,.control,.option]).isEmpty else{return .ignored}
                let key=press.characters.lowercased()
                if let value=ScoreInputShortcut.denominator(key) {denominator=value;if tool==0 {changeSelected{$0.duration=ScoreMelodyEditing.fraction(ScoreToken.length(RhythmNote(denominator:value,dots:dots)))}};return .handled}
                if key=="n" {tool=tool==0 ? 1:0;if tool==1 {inputBeat=picked.map{$0.beat.value+$0.duration.value}.max() ?? firstBeat};return .handled}
                if key=="." {dots=dots==0 ? 1:0;if tool==0 {changeSelected{$0.duration=ScoreMelodyEditing.fraction(ScoreToken.length(RhythmNote(denominator:denominator,dots:dots)))}};return .handled}
                if key=="0" {restTool=true;tool=1;write(at:inputBeat ?? firstBeat,pitch:60);return .handled}
                if tool==1,let pitch=ScoreInputShortcut.pitch(key) {restTool=false;write(at:inputBeat ?? firstBeat,pitch:pitch);return .handled}
                return .ignored
            }
            .onKeyPress(.upArrow) {transpose(1);return .handled}.onKeyPress(.downArrow) {transpose(-1);return .handled}
            .onKeyPress(.leftArrow) {shift(-4/Double(snap));return .handled}.onKeyPress(.rightArrow) {shift(4/Double(snap));return .handled}
            .onKeyPress("c",phases:.down) {press in guard press.modifiers.contains(.command) else{return .ignored};clipboard=picked;return .handled}
            .onKeyPress("v",phases:.down) {press in guard press.modifiers.contains(.command) else{return .ignored};paste();return .handled}
        HStack {Label(L("点击标尺或波形定位 · 点琴键试听 · 拖音符右缘改时值", "Seek on ruler or waveform · Click keys to listen · Drag right edge to resize"),systemImage:"info.circle");Spacer();Text(L("Shift 多选 · 空白拖框选", "Shift-click or drag to select a group"))}.font(.caption2).foregroundStyle(.secondary)
        }}
    }.onAppear {fitPitch()}
        .onChange(of:isEnabled) {_,enabled in if !enabled {focused=false}}
        // 播放指针逐帧更新。仅在选区、可见小节或旋律改变时检查起音。
        .onChange(of: onsetSource, initial: true) { _, source in hasOnsets = source.selection() != nil }
        .onChange(of:firstBar) {_,_ in inputBeat=nil;fitPitch()}
        .onChange(of:visibleBars) {_,_ in fitPitch()}
        .onChange(of:playerCount) {_,count in copyTarget=min(copyTarget,max(0,count-1))}
        .onChange(of:playBeat,initial:true) {_,position in
            guard followPlayback, let position,position.isFinite,position>=0,position<4096*Double(meter),
                  drag.isEmpty,marquee==nil,position<firstBeat || position>=firstBeat+span else {return}
            firstBar=Int(position/span)*visibleBars+1
        }
    }
    private var writeControls:some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:14) {melodyPrimaryControls;modifierControls.fixedSize()}
            VStack(alignment:.leading,spacing:7) {melodyPrimaryControls;ViewThatFits(in:.horizontal) {modifierControls;ScrollView(.horizontal) {modifierControls}}}
        }
    }
    private var melodyPrimaryControls:some View {
HStack(spacing:10) {
            ScoreDurationPalette(value:denominator,rest:restTool) {value in
                denominator=value
                if tool==0 {changeSelected{$0.duration=ScoreMelodyEditing.fraction(ScoreToken.length(RhythmNote(denominator:value,dots:dots)))}}
            }
            Spacer(minLength:0)
            Picker(L("工具", "Tool"),selection:$tool) {Text(L("选择", "Select")).tag(0);Text(L("写入", "Write")).tag(1)}.pickerStyle(.segmented).frame(width:140).help(L("N 切换输入；1–7 时值；0 休止；. 附点；A–G 音高", "N input · 1–7 duration · 0 rest · . dot · A–G pitch"))
        }
    }
    private var modifierControls:some View {HStack(spacing:7) {
        Text(L("附点", "Dots")).fixedSize()
        Picker(L("附点", "Dots"),selection:Binding(get:{dots},set:{value in dots=value;if tool==0 {changeSelected{$0.duration=ScoreMelodyEditing.fraction(ScoreToken.length(RhythmNote(denominator:denominator,dots:value)))}}})){ForEach(0...3,id:\.self){Text($0==0 ? L("无附点", "None"):String(repeating:"·",count:$0)).tag($0)}}.labelsHidden().pickerStyle(.segmented).frame(width:110).id(StudioLanguage.current)
        Picker(L("五线谱升降号", "Staff Accidental"),selection:Binding(get:{accidental},set:{accidental=$0;tool=1;restTool=false})) {
            Text("♭").accessibilityLabel(L("降号", "Flat")).tag(-1)
            Text("♮").accessibilityLabel(L("还原号", "Natural")).tag(0)
            Text("♯").accessibilityLabel(L("升号", "Sharp")).tag(1)
        }.labelsHidden().frame(width:48).help(L("五线谱写入升降号，选降号时用降号显示黑键音。卷帘按琴键音高写入", "Choose an accidental for staff input. Select flat to show black keys as flats. The piano roll uses the pitch of each key."))
        Toggle(L("休止", "Rest"),isOn:$restTool).toggleStyle(.button).help(L("休止工具移除点击拍位上的发声音符；独立旋律的空白即休止", "Clear sounding notes for the chosen duration. Gaps in the melody are rests."))
        Picker(L("吸附", "Snap"),selection:$snap){ForEach([4,8,16,32,64],id:\.self){Text("1/\($0)").tag($0)}}.frame(width:105)
    }.controlSize(.small).onChange(of:restTool){_,enabled in if enabled {tool=1}}

    }
    private var pageControls: some View {
        HStack {
            Stepper(L("第 \(firstBar) 小节", "Bar \(firstBar)"), value: $firstBar, in: 1...4096).fixedSize()
            Picker(L("跨度", "Visible Bars"), selection: $visibleBars) {
                Text(L("1 小节", "1 bar")).tag(1)
                Text(L("2 小节", "2 bars")).tag(2)
                Text(L("4 小节", "4 bars")).tag(4)
            }.labelsHidden().frame(width: 85)
            Menu {
                Button(L("适合当前音符", "Fit Visible Notes"), action: fitPitch)
                ForEach([6,18,30,42,54,60,66,72,78,90,102,114,121], id: \.self) { pitch in
                    let name = ScoreEditing.pitchName(pitch)
                    Button(L("以 \(name) 为中心", "Center on \(name)")) { pitchCenter = pitch }
                }
            } label: {
                Image(systemName: "pianokeys").accessibilityLabel(L("卷帘音区", "Piano Roll Range"))
            }
            .fixedSize().id(StudioLanguage.current)
            .help(L("调整卷帘音区，不改变音符音高", "Adjust the piano roll range without changing note pitches."))
        }.controlSize(.small)
    }
    private func location(_ note:RhythmMelodyNote) -> String {
        let bar=Int(note.beat.value)/meter
        let within=RhythmFraction.approximating(note.beat.value-Double(bar*meter)+1)
        func value(_ f:RhythmFraction)->String { f.denominator==1 ? "\(f.numerator)":"\(f.numerator)/\(f.denominator)" }
        return L("第 \(bar+1) 小节 · 第 \(value(within)) 拍 · 时值 \(value(note.duration)) 拍", "Bar \(bar+1) · Beat \(value(within)) · Duration \(value(note.duration)) \(note.duration.value <= 1 ? "beat" : "beats")")
    }
    private var selectionInspector:some View {VStack(alignment:.leading,spacing:8) {
        HStack {Text(picked.count==1 ? ScoreEditing.pitchName(picked[0].midiPitch):L("已选 \(picked.count) 音", "\(picked.count) notes selected")).font(.headline);Text(picked.count==1 ? location(picked[0]):L("同一和弦起音仅复制一次", "Only one onset is copied per chord.")).font(.caption).foregroundStyle(.secondary);Spacer();Button(L("删除", "Delete"),role:.destructive,action:removeSelection)}
        ScrollView(.horizontal,showsIndicators:false) { HStack {
            Button("♭"){accidental = -1;transpose(-1)}.accessibilityLabel(L("降低半音", "Lower by a semitone")).help(L("降低半音", "Lower by a semitone"))
            Button("♯"){accidental = 1;transpose(1)}.accessibilityLabel(L("升高半音", "Raise by a semitone")).help(L("升高半音", "Raise by a semitone"))
            Text(L("力度", "Velocity")).font(.caption);Slider(value:Binding(get:{Double(velocity)},set:{value in velocity=Int(value)}),in:1...127,onEditingChanged:{editing in if !editing {changeSelected{$0.velocity=velocity}}}).frame(minWidth:62,maxWidth:120).accessibilityLabel(L("力度", "Velocity"));Text("\(velocity)").font(.system(.caption,design:.monospaced)).frame(width:25)
            Toggle(L("延音至后音", "Tie to Next"),isOn:Binding(get:{picked.allSatisfy(\.tieToNext)},set:{value in changeSelected{$0.tieToNext=value}})).toggleStyle(.checkbox).disabled(picked.contains{note in !melody.contains(where:{$0.id != note.id && $0.midiPitch==note.midiPitch && abs($0.beat.value-note.beat.value-note.duration.value)<1e-9})}).help(L("延音连接相邻的同音高后音；请先写入后音", "Tie to the next adjacent note of the same pitch. Add the next note first."))
            Button(L("分割", "Split")) {splitSelected()}.help(L("在每个所选音符中点分割，默认用延音线连接，保留一次起音", "Split each selected note in half and tie the halves to keep a single onset."))
            Button(L("复制", "Copy")) {clipboard=picked}
            Button(L("粘贴", "Paste")) {paste()}.disabled(clipboard.isEmpty)
            Spacer()
        }.controlSize(.small) }
    }.padding(12).background(StudioStyle.surface,in:RoundedRectangle(cornerRadius:5))}
    private func axis(_ size:CGSize)->MelodyAxis { MelodyAxis(size:size,first:firstBeat,span:span) }
    private func seek(_ x:Double,_ axis:MelodyAxis) {
        guard x>=axis.left-5,let reference,let map=reference.tempoMap else{return}
        let position = min(axis.right,max(axis.left,x))
        reference.seek(map.time(atBeat:axis.beat(position)))
    }
    private func layout(_ size: CGSize) -> ScoreMelodyLayout {
        ScoreMelodyLayout(grid: axis(size), middlePitch: middlePitch, accidental: accidental, snap: snap)
    }
    private func transformed(size:CGSize)->[RhythmMelodyNote] {
        let dx=Double(delta.width)/axis(size).scale
        if !resize {
            var change = -Int((delta.height/MelodyAxis.row).rounded())
            if staffDrag,let anchor=drag.first(where:{$0.id==gestureNote}) {
                let map = layout(size)
                let y=map.staffY(anchor.midiPitch)
                change=map.staffPitch(y:y+delta.height,alteration:0)-map.staffPitch(y:y,alteration:0)
            }
            return ScoreMelodyEditing.moved(drag,beatDelta:dx,pitchDelta:change,snap:snap)
        }
        return drag.map {note in var n=note;n.duration=ScoreMelodyEditing.fraction(max(4/Double(snap),ScoreMelodyEditing.snapped(note.duration.value+dx,denominator:snap)));return n}
    }
    private func write(at:Double,pitch:Int) {
        let duration=ScoreToken.length(RhythmNote(denominator:denominator,dots:dots))
        inputBeat=at+duration
        if restTool {melody=ScoreMelodyEditing.insertingRest(melody,from:at,through:at+duration);selected=[];return}
        if let index=melody.firstIndex(where:{abs($0.beat.value-at)<1e-9 && $0.midiPitch==pitch}) {melody[index].duration=ScoreMelodyEditing.fraction(duration);melody[index].velocity=velocity;selected=[melody[index].id]}
        else {let n=RhythmMelodyNote(beat:ScoreMelodyEditing.fraction(at),duration:ScoreMelodyEditing.fraction(duration),midiPitch:pitch,velocity:velocity);melody.append(n);selected=[n.id]}
        melody=ScoreMelodyEditing.repairedTies(melody);if abs(pitch-middlePitch)>6 {pitchCenter=pitch};audition(pitch,velocity)
    }
    private func changeSelected(_ change:(inout RhythmMelodyNote)->Void) {var copy=melody;for i in copy.indices where selected.contains(copy[i].id){change(&copy[i])};melody=copy}
    private func removeSelection() {melody=ScoreMelodyEditing.repairedTies(melody.filter{!selected.contains($0.id)});selected=[]}
    private func transpose(_ delta:Int) {let changed=ScoreMelodyEditing.moved(picked,beatDelta:0,pitchDelta:delta,snap:snap);for note in changed {if let index=melody.firstIndex(where:{$0.id==note.id}) {melody[index]=note}};melody=ScoreMelodyEditing.repairedTies(melody)}
    private func shift(_ delta:Double) {let changed=ScoreMelodyEditing.moved(picked,beatDelta:delta,pitchDelta:0,snap:snap);for note in changed {if let index=melody.firstIndex(where:{$0.id==note.id}) {melody[index]=note}};melody=ScoreMelodyEditing.repairedTies(melody)}
    private func splitSelected() {var result:[RhythmMelodyNote]=[];for note in melody {guard selected.contains(note.id),note.duration.value>=1.0/64 else{result.append(note);continue};var first=note;first.duration=ScoreMelodyEditing.fraction(note.duration.value/2);first.tieToNext=true;var second=note;second.id=UUID();second.beat=ScoreMelodyEditing.fraction(note.beat.value+note.duration.value/2);second.duration=first.duration;result += [first,second]};melody=result}
    private func paste() {guard !clipboard.isEmpty else{return};let start=clipboard.map{$0.beat.value}.min() ?? 0;let copies=clipboard.map {note in var n=note;n.id=UUID();n.beat=ScoreMelodyEditing.fraction(note.beat.value-start+firstBeat);return n};melody += copies;selected=Set(copies.map(\.id))}
    private func draw(context c:GraphicsContext,size:CGSize) {
        let map = layout(size)
        let grid = map.grid
        grid.draw(c,meter:meter,pitch:middlePitch,reference:reference,players:playerCount)
        let moving = transformed(size:size)
        let notes = melody.compactMap { original -> RhythmMelodyNote? in
            let note = moving.first(where:{$0.id==original.id}) ?? original
            return note.beat.value+note.duration.value>firstBeat && note.beat.value<firstBeat+span ? note:nil
        }.sorted { $0.beat.value < $1.beat.value }
        var staff = c, roll = c
        staff.clip(to:Path(CGRect(x:grid.left-11,y:MelodyAxis.staffTop,width:grid.right-grid.left+24,height:104)))
        roll.clip(to:Path(CGRect(x:grid.left,y:MelodyAxis.rollTop,width:grid.right-grid.left,height:117)))
        let ink = MelodyAxis.ink
        let hint = drag.isEmpty && marquee == nil && !seeking ? hover : nil
        if case .key(let pitch) = hint {
            let y = MelodyAxis.rollCenter - Double(pitch-middlePitch)*MelodyAxis.row
            c.fill(Path(CGRect(x:grid.left-57,y:y-4.5,width:57,height:9)),with:.color(blue.opacity(0.17)))
        }
        // Only beam consecutive, equal subdivisions within one beat.
        var beams: [UUID:Double] = [:]
        for group in Dictionary(grouping:notes,by:{Int(floor($0.beat.value))}).values {
            guard group.count>1, let head=group.first, let last=group.last,
                  let value=ScoreMelodyEditing.spelling(head.duration.value),value.denominator>=8,
                  zip(group,group.dropFirst()).allSatisfy({a,b in
                      a.duration==b.duration && abs(a.beat.value+a.duration.value-b.beat.value)<1e-8
                  }) else {continue}
            let positions = group.map{map.staffY($0.midiPitch)}
            guard let high=positions.min(),let low=positions.max(),high>=115,low<=204,low-high<32 else{continue}
            let down = high+low<320
            let y = down ? low+25 : high-25
            let dx = down ? 2.0:11.0
            for note in group { beams[note.id]=y }
            for level in 0..<(Int(log2(Double(value.denominator)))-2) {
                let rect=CGRect(x:grid.x(head.beat.value)+dx-0.5,y:y+Double(level)*(down ? -5:5)-1.3,
                                width:(last.beat.value-head.beat.value)*grid.scale+1,height:2.6)
                staff.fill(Path(rect),with:.color(ink))
            }
        }
        if !notes.isEmpty {
            for i in 0..<Int(span) {
                let start=firstBeat+Double(i)
                guard !notes.contains(where:{$0.beat.value < start+1 && $0.beat.value+$0.duration.value>start}) else{continue}
                staff.fill(ScoreMusicFont.path(0xE4E5, x: grid.x(start) + 2, y: 160, spacing: 9), with: .color(ink))
            }
        }
        var altered = Set<Int>()
        var bar = -1
        for note in notes {
            let start=note.beat.value,end=start+note.duration.value
            let chosen=selected.contains(note.id)
            let active=playBeat.map{$0>=start && $0<end} ?? false
            let color=chosen || active ? blue:ink
            let rect=map.pianoRect(note)
            let block=Path(roundedRect:rect,cornerRadius:2)
            roll.fill(block,with:.color(chosen || active ? blue:blue.opacity(0.51)))
            let hovered = hint == .note(note.id,resizing:false) || hint == .note(note.id,resizing:true)
            if chosen || hovered {
                roll.stroke(block,with:.color(blue),lineWidth:1)
                let edge = rect.maxX - min(3,rect.width*0.2)
                roll.fill(Path(CGRect(x:edge-0.5,y:rect.minY+1,width:1,height:6)),with:.color(chosen || active ? StudioStyle.surface : StudioStyle.white))
                if hint == .note(note.id,resizing:true) || (resize && gestureNote == note.id) {
                    roll.fill(Path(roundedRect:CGRect(x:rect.maxX-1.5,y:rect.minY-2,width:3,height:12),cornerRadius:1),with:.color(blue))
                }
            }
            if start<firstBeat {continue}
            if hovered {
                staff.stroke(Path(roundedRect:map.staffRect(note).insetBy(dx:-1,dy:-1),cornerRadius:5),with:.color(blue.opacity(0.75)),lineWidth:1.2)
            }
            let xx=grid.x(start), yy=map.staffY(note.midiPitch)
            if yy<115 || yy>204 {
                let tag=ScoreEditing.pitchName(note.midiPitch)
                staff.draw(Text(tag).font(.system(size:10,weight:.semibold)).foregroundColor(color),
                           at:CGPoint(x:xx+7,y:yy<115 ? 119:201))
                continue
            }
            if yy>=187 || yy<=133 {
                for y in stride(from:yy>=187 ? 187.0:133.0,through:yy,by:yy>=187 ? 9.0:-9.0) {
                    staff.fill(Path(CGRect(x:xx-2,y:y-0.5,width:17,height:1)),with:.color(color))
                }
            }
            let currentBar=Int(start)/meter
            if bar != currentBar {altered.removeAll();bar=currentBar}
            let chromatic = [1,3,6,8,10].contains(note.midiPitch%12)
            if chromatic || altered.contains(note.midiPitch) {
                staff.fill(ScoreMusicFont.path(chromatic ? (accidental < 0 ? 0xE260 : 0xE262) : 0xE261, x: xx - 10, y: yy, spacing: 9), with: .color(color))
                if chromatic {altered.insert(note.midiPitch+(accidental<0 ? 1:-1))} else {altered.remove(note.midiPitch)}
            }
            let spelling=ScoreMelodyEditing.spelling(note.duration.value)
            let denominator=spelling?.denominator ?? 4
            let headCode = denominator == 1 ? 0xE0A2 : denominator == 2 ? 0xE0A3 : 0xE0A4
            let head = ScoreMusicFont.path(headCode, x: xx + 1.5, y: yy, spacing: 9)
            staff.fill(head, with: .color(color))
            let down=beams[note.id].map{$0>yy} ?? (yy<=160)
            let stemX=xx+(down ? 2:11),tip=beams[note.id] ?? (yy+(down ? 25:-25))
            if denominator>1 {
                staff.fill(Path(CGRect(x:stemX-0.65,y:min(yy,tip),width:1.3,height:abs(tip-yy))),with:.color(color))
            }
            if beams[note.id] == nil, denominator >= 8 {
                let level = max(1, min(4, Int(log2(Double(denominator))) - 2))
                let code = 0xE240 + (level - 1) * 2 + (down ? 1 : 0)
                staff.fill(ScoreMusicFont.path(code, x: stemX, y: tip, spacing: 9), with: .color(color))
            }
            if let spelling {
                for dot in 0..<spelling.dots {
                    let y = yy.truncatingRemainder(dividingBy:9)==7 ? yy-4.5:yy
                    staff.fill(ScoreMusicFont.path(0xE1E7, x: xx + 15 + Double(dot) * 4.5, y: y, spacing: 9), with: .color(color))
                }
            } else {
                staff.draw(Text("\(note.duration.numerator)/\(note.duration.denominator)").font(.system(size:8)).foregroundColor(ink),
                           at:CGPoint(x:xx+7,y:yy+(down ? -12:12)))
            }
            if note.tieToNext {
                let side=down ? -1.0:1.0
                let from = CGPoint(x: xx + 7, y: yy + 7 * side)
                let to = CGPoint(x: grid.x(end) + 6, y: yy + 7 * side)
                let rise = min(13, max(5, (to.x - from.x) * 0.12)) * side
                var tie = Path()
                tie.move(to: from)
                tie.addCurve(to: to, control1: CGPoint(x: from.x + (to.x-from.x) * 0.25, y: from.y + rise),
                             control2: CGPoint(x: to.x - (to.x-from.x) * 0.25, y: to.y + rise))
                tie.addCurve(to: from, control1: CGPoint(x: to.x - (to.x-from.x) * 0.25, y: to.y + rise - 1.6 * side),
                             control2: CGPoint(x: from.x + (to.x-from.x) * 0.25, y: from.y + rise - 1.6 * side))
                tie.closeSubpath()
                staff.fill(tie, with: .color(color))
            }
        }
        if case .write(let beat,let pitch) = hint {
            let x = grid.x(beat)
            let duration = ScoreToken.length(RhythmNote(denominator:denominator,dots:dots))
            let width = max(3,duration*grid.scale-2)
            if restTool {
                let range = CGRect(x:x,y:MelodyAxis.staffTop,width:width+2,height:MelodyAxis.playersTop-MelodyAxis.staffTop)
                let shading = GraphicsContext.Shading.color(StudioStyle.amber.opacity(0.14))
                staff.fill(Path(range),with:shading)
                roll.fill(Path(range),with:shading)
                staff.fill(ScoreMusicFont.path(0xE4E5 + max(0, Int(log2(Double(denominator))) - 2) - (denominator == 1 ? 2 : denominator == 2 ? 1 : 0), x: x + 2, y: 160, spacing: 9), with: .color(StudioStyle.amber))
            } else {
                let y = MelodyAxis.rollCenter-Double(pitch-middlePitch)*MelodyAxis.row
                let block = Path(roundedRect:CGRect(x:x+1,y:y-4,width:width,height:8),cornerRadius:2)
                roll.fill(block,with:.color(blue.opacity(0.13)))
                roll.stroke(block,with:.color(blue.opacity(0.8)),style:StrokeStyle(lineWidth:1,dash:[3,2]))
                let head = ScoreMusicFont.path(denominator == 1 ? 0xE0A2 : denominator == 2 ? 0xE0A3 : 0xE0A4, x: x + 1.5, y: map.staffY(pitch), spacing: 9)
                staff.fill(head,with:.color(blue.opacity(0.25)))
                staff.stroke(head,with:.color(blue.opacity(0.8)),lineWidth:1.3)
            }
        }
        if let playBeat,playBeat>=firstBeat,playBeat<=firstBeat+span {
            let xx=grid.x(playBeat), red=StudioStyle.danger
            var marker=Path()
            marker.addLines([CGPoint(x:xx-5,y:2),CGPoint(x:xx+5,y:2),CGPoint(x:xx,y:10)])
            c.fill(marker,with:.color(red))
            c.fill(Path(CGRect(x:xx-0.6,y:7,width:1.2,height:size.height-7)),with:.color(red.opacity(0.85)))
        }
        if let marquee {c.fill(Path(marquee),with:.color(blue.opacity(0.1)));c.stroke(Path(marquee),with:.color(blue),lineWidth:1)}
    }
}
