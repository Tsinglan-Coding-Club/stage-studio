import Foundation

/// 在固定拍位覆盖，不推动下游音符。不可用既有时值精确表示时整次拒绝。
enum ScoreOverwrite {
    struct Result { let bars:[[RhythmNote]]; let bar:Int; let beat:Double }
    private typealias Location = (bar: Int, note: Int)

    /// 跨小节延音是一枚起音。改音高要覆盖整条延音，删掉其中一段不能把其余尾音变成新拍掌。
    static func edit(_ bars: [[RhythmNote]], bar: Int, index: Int, note: RhythmNote, meter: Int) throws -> [[RhythmNote]] {
        guard bars.indices.contains(bar), bars[bar].indices.contains(index) else {
            throw ScoreError.message(L("请先更新分谱，再选择音符", "Update the part before selecting a note."))
        }
        let old = bars[bar][index]
        if old.beats != note.beats, bars[bar].reduce(0, { $0 + $1.beats }) <= Double(meter) {
            let beat = bars[bar].prefix(index).reduce(0) { $0 + $1.beats }
            return try write(bars, bar: bar, beat: beat, note: note, meter: meter).bars
        }
        func previous(_ at: Location) -> Location? {
            if at.note > 0 { return (at.bar, at.note - 1) }
            guard at.bar > 0, let last = bars[at.bar - 1].indices.last else { return nil }
            return (at.bar - 1, last)
        }
        func next(_ at: Location) -> Location? {
            if at.note + 1 < bars[at.bar].count { return (at.bar, at.note + 1) }
            guard at.bar + 1 < bars.count, !bars[at.bar + 1].isEmpty else { return nil }
            return (at.bar + 1, 0)
        }
        let here: Location = (bar, index)
        if note.tieToNext && !old.tieToNext {
            // 乐句末尾可以跨接下一轮，复用接点由节奏引擎按实际展开顺序校验。
            if note.isRest || next(here).map({ bars[$0.bar][$0.note].isRest || bars[$0.bar][$0.note].midiPitch != note.midiPitch }) == true {
                throw ScoreError.message(L("延音需要紧邻的同音高后音。", "A tie needs an adjacent note of the same pitch."))
            }
        }
        var result = bars
        result[bar][index] = note
        guard !old.isRest, note.isRest || old.midiPitch != note.midiPitch else { return result }
        var at = here
        while let prior = previous(at) {
            let source = bars[prior.bar][prior.note]
            guard source.tieToNext && !source.isRest && source.midiPitch == old.midiPitch else { break }
            if note.isRest {
                result[prior.bar][prior.note].tieToNext = false
                break
            }
            result[prior.bar][prior.note].midiPitch = note.midiPitch
            result[prior.bar][prior.note].pitched = note.pitched
            at = prior
        }
        at = here
        while bars[at.bar][at.note].tieToNext, let following = next(at) {
            let source = bars[following.bar][following.note]
            guard !source.isRest, source.midiPitch == old.midiPitch else { break }
            if note.isRest {
                result[following.bar][following.note] = rest(for: source)
            } else {
                result[following.bar][following.note].midiPitch = note.midiPitch
                result[following.bar][following.note].pitched = note.pitched
            }
            at = following
        }
        return result
    }

    /// 清除整段时，左边不能留下指向休止符的延音，右边的延音尾部也不能变成新的拍掌。
    static func clear(_ bars: inout [[RhythmNote]], range: ClosedRange<Int>, meter: Int) throws {
        guard bars.indices.contains(range.lowerBound), bars.indices.contains(range.upperBound) else { return }
        let first = range.lowerBound, last = range.upperBound
        if first > 0, let prior = bars[first-1].indices.last { bars[first-1][prior].tieToNext = false }
        if let index = bars[last].indices.last, bars[last][index].tieToNext {
            bars = try edit(bars, bar: last, index: index, note: rest(for: bars[last][index]), meter: meter)
        }
        let rests = Array(repeating: RhythmNote(isRest: true), count: max(1, meter))
        for b in range { bars[b] = rests }
    }

    private static func rest(for note: RhythmNote) -> RhythmNote {
        RhythmNote(denominator: note.denominator, dots: note.dots, isRest: true)
    }
    static func pieces(ticks:Int, note:RhythmNote) throws -> [RhythmNote] {
        guard ticks>=0,ticks<=128*64 else {throw ScoreError.message(L("时值超出可写范围", "Duration is out of range."))}
        if ticks==0 {return []}
        let values=ScoreDurationPalette.values.flatMap {d in (0...3).map {dots -> (Int,Int,Int) in (Int((RhythmNote(denominator:d,dots:dots).beats*128).rounded()),d,dots)}}.sorted{$0.0>$1.0}
        var steps=[Int?](repeating:nil,count:ticks+1);steps[0] = -1
        for total in 1...ticks {for (index,value) in values.enumerated() where value.0<=total && steps[total-value.0] != nil {steps[total]=index;break}}
        guard steps[ticks] != nil else {throw ScoreError.message(L("剩余时值无法用当前音符精确表示。请换一个拍位或时值。", "The remaining duration cannot be spelled exactly. Choose another position or value."))}
        var remaining=ticks,result:[RhythmNote]=[]
        while remaining>0 {let value=values[steps[remaining]!];var n=note;n.denominator=value.1;n.dots=value.2;n.tieToNext=false;result.append(n);remaining-=value.0}
        if !note.isRest,result.count>1 {for i in 0..<(result.count-1) {result[i].tieToNext=true}}
        if !result.isEmpty {result[result.count-1].tieToNext=note.tieToNext && !note.isRest}
        return result
    }
    static func write(_ bars:[[RhythmNote]],bar:Int,beat:Double,note:RhythmNote,meter:Int) throws -> Result {
        guard meter>0,meter<=64,bar>=0,bar<4096,beat.isFinite,beat>=0,beat<Double(meter),note.beats>0 else {throw ScoreError.message(L("写入位置无效", "Invalid input position."))}
        let measure=meter*128,start=bar*measure+Int((beat*128).rounded()),length=Int((note.beats*128).rounded()),end=start+length
        guard end<=4096*measure else {throw ScoreError.message(L("已到分谱末端", "The part limit has been reached."))}
        let count=max(bars.count,(end+measure-1)/measure)
        var result:[[RhythmNote]]=[]
        var cutTiePitch: Int?
        for b in 0..<count {
            var source=b<bars.count ? bars[b]:[]
            let used=source.reduce(0){$0+Int(($1.beats*128).rounded())}
            guard used<=measure else {throw ScoreError.message(L("请先修正超拍小节再覆盖写入", "Fix overfull bars before writing."))}
            source += try pieces(ticks:measure-used,note:RhythmNote(isRest:true))
            var output:[RhythmNote]=[],cursor=b*measure
            for original in source {
                let cutTail = !original.isRest && cutTiePitch == original.midiPitch
                let old = cutTail ? rest(for: original) : original
                let last=cursor+Int((old.beats*128).rounded())
                // 被覆盖的延音若跨过小节线，后面每一段都仍属同一次起音。
                let affected = cutTail || (cursor < end && last > start)
                cutTiePitch = affected && original.tieToNext && !original.isRest ? original.midiPitch : nil
                if last<=start || cursor>=end {output.append(old)} else {
                    if cursor<start {var left=old;left.tieToNext=false;output += try pieces(ticks:start-cursor,note:left)}
                    if last>end {output += try pieces(ticks:last-end,note:RhythmNote(isRest:true))}
                }
                cursor=last
            }
            let localStart=max(start,b*measure),localEnd=min(end,(b+1)*measure)
            if localEnd>localStart {
                var input=note;input.tieToNext = !note.isRest && localEnd<end
                let inserted=try pieces(ticks:localEnd-localStart,note:input)
                var before=0,index=0
                while index<output.count && before<localStart-b*measure {before+=Int((output[index].beats*128).rounded());index+=1}
                output.insert(contentsOf:inserted,at:index)
            }
            result.append(output)
        }
        let locations=result.indices.flatMap {b in result[b].indices.map{(b,$0)}}
        var time=0
        for (index,location) in locations.enumerated() {
            let (b,i)=location
            time+=Int((result[b][i].beats*128).rounded())
            if time==start {result[b][i].tieToNext=false}
            if result[b][i].tieToNext {
                if index+1<locations.count {let next=locations[index+1];if result[next.0][next.1].isRest || result[next.0][next.1].midiPitch != result[b][i].midiPitch {result[b][i].tieToNext=false}}
                // 乐句末尾的延音可能连接循环起点或接续乐句。无关位置的编辑不能解除它。
            }
        }
        return Result(bars:result,bar:end/measure,beat:Double(end%measure)/128)
    }
    static func hasPending(main:String,next:String,phrase:[[RhythmNote]],nextPhrase:[[RhythmNote]])->Bool {
        main != ScoreToken.text(phrase) || next != ScoreToken.text(nextPhrase)
    }
}
