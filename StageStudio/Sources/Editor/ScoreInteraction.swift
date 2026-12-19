import Foundation

/// 分谱按整列选音。列边界同时用于悬停、右键菜单和手势起点。
struct ScorePartLayout {
    struct Column: Identifiable {
        let id: Int
        let start, end: Double
        var width: Double { end - start }
        var handleWidth: Double { min(10, width * 0.3) }
    }
    struct Target: Equatable {
        let index: Int
        let resizing: Bool
        var pointer: StudioPointer { resizing ? .resizeHorizontal : .resizeVertical }
    }
    let columns: [Column]
    let piano: Bool
    init(notes: [RhythmNote], meter: Int, width: Double, piano: Bool = false, grid: Bool = false) {
        self.piano = piano
        let span = max(0, width - (grid ? 65 : 78))
        var beat = 0.0
        func x(_ value: Double) -> Double { 52 + value / Double(max(1, meter)) * span }
        columns = notes.enumerated().map { i, note in
            let start = x(beat)
            beat += ScoreToken.length(note)
            return Column(id: i, start: start, end: x(beat))
        }
    }
    func target(at x: Double) -> Target? {
        guard let column = columns.first(where: { x >= $0.start && x < $0.end }) else { return nil }
        return Target(index: column.id, resizing: piano && column.end - x < column.handleWidth)
    }
}

/// Pure editing operations shared by the notation gestures, inspector and offline tests.
struct ScoreEditing {
    static func noteIndex(at beat:Double,notes:[RhythmNote])->Int? {
        guard beat.isFinite,beat>=0 else{return nil}
        var cursor=0.0
        for (index,note) in notes.enumerated() {let end=cursor+ScoreToken.length(note);if beat>=cursor && beat<end{return index};cursor=end}
        return nil
    }
    static func pitch(_ original:Int,verticalDelta:Double,pixelsPerSemitone:Double)->Int {
        guard verticalDelta.isFinite,pixelsPerSemitone>0 else{return original}
        return min(127,max(0,original-Int((verticalDelta/pixelsPerSemitone).rounded())))
    }
    static func denominator(for beats:Double,dots:Int)->Int {
        [1,2,4,8,16,32,64].min {a,b in
            abs(ScoreToken.length(RhythmNote(denominator:a,dots:dots))-beats)<abs(ScoreToken.length(RhythmNote(denominator:b,dots:dots))-beats)
        } ?? 4
    }
    static func fill(_ notes:inout [RhythmNote],beats:Int) {
        var remaining=Double(beats)-notes.reduce(0){$0+ScoreToken.length($1)}
        guard remaining>0,remaining.isFinite else{return}
        for denominator in [1,2,4,8,16,32,64] {
            let length=4/Double(denominator)
            while remaining>=length-1e-9 && notes.count<2048 {notes.append(RhythmNote(denominator:denominator,isRest:true));remaining -= length}
        }
    }
    static func noteValueTitle(_ denominator: Int) -> String {
        let english: String
        switch denominator {
        case 1: english = "Whole Note"
        case 2: english = "Half Note"
        case 4: english = "Quarter Note"
        case 8: english = "Eighth Note"
        default: english = "\(denominator)\(denominator == 32 ? "nd" : "th") Note"
        }
        return L(denominator == 1 ? "全音符" : "\(denominator) 分音符", english)
    }
    static func pitchName(_ midi:Int)->String {
        let pitch=min(127,max(0,midi));return ["C","C♯","D","D♯","E","F","F♯","G","G♯","A","A♯","B"][pitch%12]+String(pitch/12-1)
    }
}

struct ScoreUndoHistory {
    private var past:[RhythmConfig]=[]
    private var future:[RhythmConfig]=[]
    var canUndo:Bool {!past.isEmpty}
    var canRedo:Bool {!future.isEmpty}
    mutating func record(_ value:RhythmConfig) {past.append(value);if past.count>100 {past.removeFirst()};future=[]}
    mutating func undo(current:RhythmConfig,pendingText:Bool=false)->RhythmConfig? {guard !pendingText else{return nil};guard let previous=past.popLast() else{return nil};future.append(current);return previous}
    mutating func redo(current:RhythmConfig,pendingText:Bool=false)->RhythmConfig? {guard !pendingText else{return nil};guard let next=future.popLast() else{return nil};past.append(current);return next}
}

struct ScoreRehearsalSelection {
    static func make(startSeconds:Double,endSeconds:Double,map:RhythmTempoMap,musicDuration:Double?,preparation:Int,gap:Double,count:Int,rate:Double,existing:RhythmRehearsalConfig?=nil)throws->RhythmRehearsalPlan {
        guard startSeconds.isFinite,endSeconds.isFinite,startSeconds>=0,endSeconds>startSeconds,musicDuration.map({endSeconds <= $0+1e-7}) ?? true else{throw ScoreError.message(L("排练起止点必须位于原曲内，终点晚于起点", "Set both rehearsal markers within the track, with B after A."))}
        let start=map.beat(atTime:startSeconds),end=map.beat(atTime:endSeconds)
        guard start.isFinite,end.isFinite,abs(start)<=1_000_000,abs(end)<=1_000_000 else{throw ScoreError.message(L("排练拍位超出支持范围", "The rehearsal beats are outside the supported range."))}
        func fraction(_ value:Double,_ rounding:FloatingPointRoundingRule)->RhythmFraction {
            let denominator=Int(min(65536,max(1,floor(999_999_999/max(1,abs(value))))))
            return RhythmFraction(numerator:Int((value*Double(denominator)).rounded(rounding)),denominator:denominator)
        }
        var first=fraction(start,.up)
        var last=fraction(end,.down)
        if let existing {if abs(map.time(atBeat:existing.startBeat.value)-startSeconds)<1e-7 {first=existing.startBeat};if abs(map.time(atBeat:existing.endBeat.value)-endSeconds)<1e-7 {last=existing.endBeat}}
        return try RhythmRehearsalPlan(config:RhythmRehearsalConfig(startBeat:first,endBeat:last,preparationBeats:preparation,gapSeconds:gap,repeatCount:count,playbackRate:rate),tempoMap:map)
    }
}
