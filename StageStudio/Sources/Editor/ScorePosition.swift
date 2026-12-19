import Foundation

/// 复盘给出正式段的编号。按当前草稿重新解析入场、循环和接续乐句。
struct ScoreReviewTarget: Equatable {
    let id = UUID()
    let player: Int
    let bar: Int

    func position(in config: RhythmConfig) -> ScorePosition? {
        guard (0..<max(0, config.playerCount)).contains(player), config.players.indices.contains(player),
              (1...4096).contains(bar), let part = try? config.resolvedPlayer(at: player) else { return nil }
        return ScorePosition(songBeat: Double(bar - 1) * Double(config.beatsPerBar), meter: config.beatsPerBar,
                             formalStartBar: 1, roundLength: config.bars, player: part, simultaneous: config.simultaneousStart)
    }
}

/// 试听光标以原曲拍位定位。源谱的循环区间可能只占中间几小节。
struct ScorePosition: Equatable {
    let originalBar: Int
    let formalBar: Int
    let sourceBar: Int?
    let nextBar: Int?
    let beatInBar: Double
    let label: String

    init?(songBeat: Double, meter: Int, formalStartBar: Int, roundLength: Int, player: RhythmPlayerConfig, simultaneous: Bool) {
        guard songBeat.isFinite, (0...1_000_000).contains(songBeat), (1...32).contains(meter),
              (1...4096).contains(formalStartBar), (0...4096).contains(roundLength),
              (1...4096).contains(player.joinBar) else { return nil }
        let original = Int(floor((songBeat+1e-9)/Double(meter)))+1
        originalBar = original
        let formal = original-formalStartBar+1
        guard formal > 0 else {return nil}
        formalBar = formal
        beatInBar = max(0,songBeat-Double((original-1)*meter))
        let offset = formal-(simultaneous ? 1:player.joinBar)
        if roundLength > 0 && formal > roundLength {
            sourceBar=nil;nextBar=nil;label=L("本轮结束", "Round over");return
        }
        if offset < 0 {
            sourceBar=nil;nextBar=nil;label=L("还有 \(-offset) 小节加入", "Enters in \(-offset) \(offset == -1 ? "bar" : "bars")");return
        }
        let count=player.phrase.count
        var cursor=offset
        if count == 0 {
            sourceBar=0;nextBar=nil;label=L("默认四分拍", "Default quarter notes");return
        }
        if player.repeatPhrase {
            let start=player.repeatStartBar-1
            let end=player.repeatEndBar == 0 ? count : player.repeatEndBar
            guard (0..<count).contains(start), end>start, end<=count, (0...4096).contains(player.repeatCount) else {return nil}
            if cursor>=start {
                let length=end-start, repeated=length*player.repeatCount
                if player.repeatCount==0 || cursor-start<repeated {cursor=start+(cursor-start)%length}
                else {cursor=end+cursor-start-repeated}
            }
        }
        if cursor<count {sourceBar=cursor;nextBar=nil;label=L("分谱第 \(cursor+1) 小节", "Part bar \(cursor+1)")}
        else if cursor<count+player.nextPhrase.count {sourceBar=nil;nextBar=cursor-count;label=L("接续乐句第 \(cursor-count+1) 小节", "Next phrase, bar \(cursor-count+1)")}
        else {sourceBar=nil;nextBar=nil;label=L("乐句已结束", "Phrase over")}
    }
}

extension ScoreWaveformReader {
    /// 一像素一根峰值线。缩放只遍历可见样本，近距离看首拍时保留小瞬态。
    static func visiblePeaks(_ values: [Float], duration: Double, start: Double, span: Double, pixels: Int) -> [Float] {
        guard !values.isEmpty, duration.isFinite, duration>0, start.isFinite, start>=0, start<duration,
              span.isFinite, span>0, pixels>0, pixels<=16384 else {return []}
        let count=Double(values.count)
        let left=Int((count*(start/duration)).rounded(.down))
        let right=Int((count*min(1,(start+span)/duration)).rounded(.up))
        guard right>left else {return []}
        let width=min(pixels,right-left)
        var peaks=Array(repeating:Float(0),count:width)
        for i in left..<right {
            let column=(i-left)*width/(right-left)
            if values[i].isFinite {peaks[column]=max(peaks[column],min(1,abs(values[i])))}
        }
        return peaks
    }
}
