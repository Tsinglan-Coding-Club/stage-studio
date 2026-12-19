import SwiftUI

struct MelodyReference {
    let config: RhythmConfig
    let peaks: [Float]
    let duration: Double
    let formalStartBar: Int
    /// Original audio time in seconds, including the lead-in and offset.
    let seek: (Double) -> Void

    var tempoMap: RhythmTempoMap? {
        try? RhythmTempoMap(bpm: config.bpm, firstBeat: config.firstBeat + config.offsetMS / 1000,
                            points: config.tempoPoints)
    }

    /// Same original-song coordinates and phrase expansion as the audition mixer.
    func onsets(player: Int, range: Range<Double>) -> [Double] {
        guard player < config.playerCount, let part = try? config.resolvedPlayer(at: player),
              (1...32).contains(config.beatsPerBar) else { return [] }
        let meter = Double(config.beatsPerBar)
        let join = (Double(formalStartBar) - 1 + (config.simultaneousStart ? 0 : Double(part.joinBar) - 1)) * meter
        guard join >= 0, join < range.upperBound else { return [] }
        let count = min(4096, Int(ceil((range.upperBound - join) / meter)))
        let start = max(0, Int(floor((range.lowerBound - join) / meter)))
        guard start < count, let bars = try? part.expandedPhrase(bars: count, beatsPerBar: config.beatsPerBar),
              start < bars.count else { return [] }
        var tied = start > 0 && bars[start - 1].last?.tieToNext == true
        var result = [Double]()
        for bar in start..<bars.count {
            var beat = join + Double(bar) * meter
            for note in bars[bar] {
                if !tied && !note.isRest && range.contains(beat) { result.append(beat) }
                tied = note.tieToNext
                beat += note.beats
            }
        }
        return result
    }

    func peak(from start: Double, to end: Double) -> Double {
        guard !peaks.isEmpty, duration > 0, start >= 0, start < duration, end > start else { return 0 }
        let count = Double(peaks.count)
        let lower = min(peaks.count - 1, Int(start / duration * count))
        let upper = min(peaks.count, Int(ceil(min(end, duration) / duration * count)))
        return min(1, Double(peaks[lower..<max(lower+1, upper)].max() ?? 0))
    }
}

/// All tracks, pointer interactions and note geometry share the same beat transform.
struct MelodyAxis {
    let size: CGSize
    let first: Double
    let span: Double
    static let staffTop = 108.0, rollTop = 212.0, playersTop = 329.0, height = 410.0
    static let row = 9.0, rollCenter = (rollTop + playersTop) / 2
    static let ink = StudioStyle.white
    static let accent = StudioStyle.accent
    static let teal = StudioStyle.teal
    var left: Double { min(155, max(125, size.width * 0.18)) }
    var right: Double { max(left + 1, size.width - 16) }
    var scale: Double { (right - left) / span }
    func x(_ beat: Double) -> Double { left + (beat - first) * scale }
    func beat(_ x: Double) -> Double { first + (x - left) / scale }

    func draw(_ c: GraphicsContext, meter: Int, pitch: Int, reference: MelodyReference?, players: Int) {
        let ink = Self.ink, muted = StudioStyle.muted, grid = StudioStyle.line
        let gutter = left - 57
        func line(_ x: Double, _ y: Double, _ end: Double, _ bottom: Double, _ color: Color, _ width: Double = 0.75) {
            var p = Path()
            p.move(to: CGPoint(x:x, y:y))
            p.addLine(to: CGPoint(x:end, y:bottom))
            c.stroke(p, with:.color(color), lineWidth:width)
        }
        func label(_ text: String, _ x: Double, _ y: Double, _ color: Color, _ font: Double = 11, _ anchor: UnitPoint = .leading) {
            c.draw(Text(text).font(.system(size:font, weight:.medium)).foregroundColor(color),
                   at:CGPoint(x:x,y:y),anchor:anchor)
        }
        c.fill(Path(CGRect(x:0,y:0,width:gutter,height:size.height)),with:.color(StudioStyle.panel))
        line(gutter, 0, gutter, size.height, grid)
        for y in [29.0, 65, Self.staffTop, Self.rollTop, Self.playersTop, 356, 383] {
            line(0,y,size.width,y,grid)
        }
        label(L("小节 / 拍", "Bar / Beat"),10,15,ink)
        label(L("速度图", "Tempo"),10,47,ink)
        label(L("原曲", "Track"),10,86,ink)
        label(L("旋律", "Melody"),10,152,Self.accent)
        label(L("钢琴", "Piano"),10,169,muted,10)
        label(L("卷帘", "Piano Roll"),10,Self.rollCenter,ink)
        for i in -6...6 {
            let midi = pitch - i
            let y = Self.rollCenter + Double(i) * Self.row
            if [1,3,6,8,10].contains(midi%12) {
                c.fill(Path(CGRect(x:left,y:y-4.5,width:right-left,height:9)),with:.color(ink.opacity(0.055)))
                c.fill(Path(roundedRect:CGRect(x:gutter+1,y:y-3,width:19,height:6),cornerRadius:1),with:.color(ink))
            } else {
                label(ScoreEditing.pitchName(midi),left-18,y,muted,9,.center)
            }
            line(gutter,y+4.5,right,y+4.5,ink.opacity(0.14),0.6)
        }
        for i in 0...Int(span) {
            let xx = x(first+Double(i)), down = i%meter == 0
            line(xx,29,xx,size.height,ink.opacity(down ? 0.29 : 0.13))
            guard i < Int(span) else { continue }
            if scale > 34 || down {
                let bar = Int(first)/meter + 1 + i/meter
                label("\(bar).\(i%meter+1)",xx+3,15,down ? Self.accent : muted,10.5)
            }
            if scale > 35 { line(xx+scale/2,Self.rollTop,xx+scale/2,size.height,ink.opacity(0.09)) }
        }
        for i in 0...4 { line(gutter+5,142+Double(i)*9,right,142+Double(i)*9,ink.opacity(0.50),0.95) }
        c.fill(ScoreMusicFont.path(0xE050, x: gutter + 6, y: 169, spacing: 9), with: .color(ink))
        ScoreMusicFont.drawMeter(meter, in: c, center: CGPoint(x: gutter + 39, y: 160),
                                 spacing: meter >= 10 ? 7 : 9, ink: ink)
        let colors = ScorePartPalette.ink
        for i in 0..<3 {
            let y = Self.playersTop + 13.5 + Double(i)*27
            let color = i < players ? colors[i] : muted
            c.fill(Path(ellipseIn:CGRect(x:8,y:y-9,width:18,height:18)),with:.color(color.opacity(0.12)))
            label(["A","B","C"][i],17,y,color,11,.center)
            label(i < players ? L("分谱", "Part") : L("未启用", "Off"),31,y,i < players ? ink : muted,10)
            for beat in reference?.onsets(player:i,range:first..<(first+span)) ?? [] {
                let rect = CGRect(x:x(beat)+2,y:y-5,width:min(13,scale*0.28),height:10)
                c.fill(Path(roundedRect:rect,cornerRadius:2.2),with:.color(color))
            }
        }
        guard let reference, let map = reference.tempoMap else {
            label(reference == nil ? L("未关联原曲", "No track linked") : L("请检查速度图", "Check the tempo map"),left+8,48,muted)
            return
        }
        let teal = Self.teal
        let low = map.points.map(\.bpm).min() ?? 0, high = map.points.map(\.bpm).max() ?? 0
        func tempoY(_ bpm:Double) -> Double { 56 - (bpm - low) / max(1, high - low) * 7 }
        var labelEnd = 0.0
        for (i,p) in map.points.enumerated() {
            let next = i+1 < map.points.count ? map.points[i+1] : nil
            let start = max(first,p.beat), end = min(first+span,next?.beat ?? (first+span))
            guard end > start else { continue }
            func bpm(_ beat:Double) -> Double {
                guard let next,p.rampToNext else { return p.bpm }
                return p.bpm + (next.bpm-p.bpm)*(beat-p.beat)/(next.beat-p.beat)
            }
            let xx = x(start), y = tempoY(bpm(start))
            line(xx,y,x(end),tempoY(bpm(end)),teal,1.6)
            if let next, next.beat == end { line(x(end),tempoY(bpm(end)),x(end),tempoY(next.bpm),teal,1.5) }
            if start == p.beat {
                var diamond = Path()
                diamond.addLines([CGPoint(x:xx,y:y-3.5),CGPoint(x:xx+3.5,y:y),CGPoint(x:xx,y:y+3.5),CGPoint(x:xx-3.5,y:y)])
                c.fill(diamond,with:.color(teal))
            }
            if xx >= labelEnd && xx+62 < size.width {
                label(String(format:"%g BPM",(bpm(start)*10).rounded()/10),xx+6,y-11,teal,10)
                labelEnd = xx+68
            }
        }
        guard reference.duration > 0, !reference.peaks.isEmpty else {
            label(reference.duration > 0 ? L("正在读取波形…", "Loading waveform…") : L("导入音乐后显示波形", "Import music to see the waveform"),left+8,86,muted)
            return
        }
        var waveform = Path()
        for xx in stride(from:left+1, to:right, by:2.5) {
            let start = map.time(atBeat:beat(xx-1))
            guard start < reference.duration else { break }
            let h = max(0.5, reference.peak(from:start,to:map.time(atBeat:beat(xx+1.5))) * 19)
            waveform.move(to:CGPoint(x:xx,y:86-h))
            waveform.addLine(to:CGPoint(x:xx,y:86+h))
        }
        c.stroke(waveform,with:.color(teal),lineWidth:1.15)
    }
}
