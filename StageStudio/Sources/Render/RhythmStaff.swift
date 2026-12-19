import AppKit

/// 所有横坐标均由音乐拍位映射。跨小节只改变拍位，不重置画布。
struct RhythmStaffLayout {
    let map: RhythmTempoMap
    let now: Double
    let downbeat: Double
    let ending: Double?
    let meter: Int
    let expanded: Bool
    let right: CGFloat
    let spacing: CGFloat
    let left: CGFloat = 238
    let strike: CGFloat = 512
    init(config: RhythmConfig, snapshot s: RhythmSnapshot, expanded: Bool) {
        let map = s.tempoMap ?? (try? RhythmTempoMap(bpm: config.bpm, firstBeat: config.firstBeat + config.offsetMS/1000, points: config.tempoPoints)) ??
            (try! RhythmTempoMap(bpm: 120, firstBeat: 0))
        self.map = map
        meter = max(1,min(32,config.beatsPerBar))
        now = map.beat(atTime: s.time)
        downbeat = s.formalStart.map { map.beat(atTime: $0) } ?? 0
        ending = s.endTime.map { map.beat(atTime: $0) }
        // 以整张谱的密度确定版式，演奏过程中没有突然变换比例。
        self.expanded = expanded || meter > 5
        right = self.expanded ? 2560 : 1828
        spacing = min(184,(right-strike-28) / CGFloat(max(3*meter,7)))
    }
    var firstVisible: Double { now + (left-strike)/spacing }
    var lastVisible: Double { now + (right-strike)/spacing }
    func x(_ beat: Double) -> CGFloat { strike + (beat-now)*spacing }
    func bar(at beat: Double) -> Int { Int(floor((beat-downbeat+1e-7)/Double(meter)))+1 }
    func xBar(_ beat: Double) -> CGFloat { x(beat) - min(27,spacing*0.24) }
    func visible(_ targets: [RhythmTarget]) -> ArraySlice<RhythmTarget> {
        var low = 0, high = targets.count
        while low < high {
            let mid = (low+high)/2
            if targets[mid].beat < firstVisible-0.25 { low = mid+1 } else { high = mid }
        }
        let start = max(0,low-1)
        while low < targets.count && targets[low].beat <= lastVisible+0.5 { low += 1 }
        return targets[start..<low]
    }
}

struct RhythmStaff {
    typealias Ink = StageInk
    let pen: StageInk
    let layout: RhythmStaffLayout
    let config: RhythmConfig
    let s: RhythmSnapshot
    let pitched: Bool
    var c: CGContext { pen.c }
    private let grid = Ink.color(0x90AFC9,0.59)
    private let old = Ink.color(0x9AAFC7)
    private let lineInk = Ink.color(0x9BB7D0,0.63)
    private let rowColors = [Ink.color(0x203551),Ink.color(0x172F49),Ink.color(0x203451)]
    func draw() {
        let top = 96.0, bottom = 756.0
        let l = layout
        if s.phase == .playing || s.phase == .waiting {
            let attr: [NSAttributedString.Key: Any] = [.font: NSFont(name:"Georgia-Bold",size:37) ?? NSFont.boldSystemFont(ofSize:37), .foregroundColor: Ink.ivory]
            for (i, number) in [l.meter,4].enumerated() {
                let value = String(number) as NSString
                value.draw(at: CGPoint(x:63-value.size(withAttributes:attr).width/2,y:7+Double(i)*31),withAttributes:attr)
            }
        }
        for i in 0..<config.playerCount {
            let row = EnsembleTemplate.lane(i,count:config.playerCount)
            pen.fill(.init(x:l.left,y:row.minY,width:l.right-l.left-5,height:row.height-3),rowColors[i])
        }
        c.saveGState(); c.clip(to:.init(x:l.left,y:0,width:l.right-l.left-5,height:800))
        let activeBar = l.bar(at:l.now)
        let activeBeat = (activeBar-1)*l.meter
        let first = min(activeBeat,Int(floor(l.firstVisible-l.downbeat))-1), last = Int(ceil(l.lastVisible-l.downbeat))+1
        let activeLabelX = max(l.left+5,l.xBar(l.downbeat+Double(activeBeat))-6)
        if first <= last {
            for index in first...last {
                let beat = l.downbeat + Double(index)
                if let end = l.ending, beat >= end-1e-7 { continue }
                if index < 0 && s.formalStart == nil { continue }
                if index%l.meter == 0 {
                    let x = l.xBar(beat)
                    if index >= 0 {
                        let number = index/l.meter+1
                        let active = number == activeBar
                        let left = active ? activeLabelX : x-6
                        let label = CGRect(x:left,y:25,width:76,height:44)
                        // 小节线可先进入预读区，编号等到整个字框可见时再绘制。
                        if label.minX >= l.left && label.maxX <= l.right - 5 {
                            ScoreLettering.draw(String(number),in:c,rect:label,
                                                color:active ? Ink.gold : Ink.color(0xBBCFE5))
                        }
                    } else if index == -l.meter && x >= l.left && x + 96 <= l.right - 5 {
                        pen.label(config.cues.text("预备", "Ready"),.init(x:x,y:19,width:96,height:56),size:26,Ink.gold)
                    }
                    if index >= -l.meter {
                        pen.line([.init(x:x,y:top+2),.init(x:x,y:bottom-6)],grid,2.3)
                    }
                } else if index >= -l.meter && !(activeBar >= 1 && (activeLabelX-4...activeLabelX+80).contains(l.x(beat))) {
                    pen.oval(.init(x:l.x(beat)-3.5,y:48,width:7,height:7),grid)
                }
            }
        }
        if let end = l.ending {
            let x = l.xBar(end)
            pen.line([.init(x:x-10,y:top+1),.init(x:x-10,y:bottom-5)],Ink.ivory,2)
            pen.line([.init(x:x,y:top+1),.init(x:x,y:bottom-5)],Ink.ivory,7)
        }
        pen.fill(.init(x:l.strike-23,y:top,width:46,height:bottom-top),Ink.gold.withAlphaComponent(0.135))
        pen.line([.init(x:l.strike,y:84),.init(x:l.strike,y:764)],Ink.gold,4)
        pen.line([.init(x:l.strike-18,y:69),.init(x:l.strike+18,y:69),.init(x:l.strike,y:88)],Ink.gold,closed:true)
        pen.line([.init(x:l.strike-18,y:774),.init(x:l.strike+18,y:774),.init(x:l.strike,y:755)],Ink.gold,closed:true)
        for i in 0..<config.playerCount {
            let row = EnsembleTemplate.lane(i,count:config.playerCount)
            let player = s.players.indices.contains(i) ? s.players[i] : RhythmPlayerSnapshot()
            drawRow(i,player:player,rect:row)
        }
        c.restoreGState()
    }
    private func drawRow(_ i: Int, player p: RhythmPlayerSnapshot, rect: CGRect) {
        c.saveGState(); defer { c.restoreGState() }
        let l = layout
        c.clip(to: .init(x:l.left,y:rect.minY,width:l.right-l.left-4,height:rect.height-3))
        if p.outcome == .failure { c.setAlpha(0.39) }
        let accent = Ink.accents[i], base = rect.midY+27
        let hasPitch = pitched && p.targets.contains { $0.note.pitched && !$0.note.isRest }
        let center = hasPitch ? rect.midY+8 : base
        for j in (hasPitch ? -2 : 0)...(hasPitch ? 2 : 0) {
            let y = center+Double(j)*15
            pen.line([CGPoint(x:l.left+3,y:y),CGPoint(x:l.right-13,y:y)],lineInk,hasPitch ? 1.9 : 2.8)
        }
        if let first = p.joinTime, let formal = s.formalStart, first > formal+0.001, s.time < first {
            let beat = l.map.beat(atTime:first), x = l.xBar(beat)
            if x < l.right+8 {
                pen.line([.init(x:x,y:rect.minY+6),.init(x:x,y:rect.maxY-10)],accent,5)
                pen.line([.init(x:x+3,y:rect.minY+7),.init(x:x+38,y:rect.minY+21),.init(x:x+3,y:rect.minY+35)],accent,closed:true)
            }
            let end = min(l.right-20,x-15)
            if end > l.strike+230 {
                let bars = Int(ceil((beat-l.now)/Double(l.meter)-1e-8))
                if bars > 1 && s.phase == .playing {
                    pen.label(config.cues.text("第 \(l.bar(at:beat)) 小节加入", "Enter at bar \(l.bar(at:beat))"), .init(x:l.strike+55,y:center-73,width:274,height:60),size:30,accent)
                }
            }
        }
        var targets = Array(l.visible(p.targets))
        if s.phase == .preparing || s.phase == .leadIn, let prep = s.preparationStart {
            let b = l.map.beat(atTime:prep)
            for step in 0..<l.meter {
                let beat = b+Double(step), time = l.map.time(atBeat:beat)
                let hit = s.events.suffix(96).contains { $0.kind == .preparationHit && $0.player == i && abs($0.time-time-config.inputOffsetMS/1000) <= config.windowMS/1000+0.00001 }
                targets.append(RhythmTarget(id:-step-1,time:time,endTime:l.map.time(atBeat:beat+1),beat:beat,note:RhythmNote(),state:hit ? .hit : .pending,requiresAttack:false))
            }
            targets.sort { $0.beat < $1.beat }
        }
        func height(_ target: RhythmTarget) -> Double {
            guard hasPitch, target.note.pitched, !target.note.isRest else { return center }
            return center - min(44,max(-44,Double(diatonic(target.note.midiPitch)-diatonic(71))*7.5))
        }
        for j in targets.indices {
            let t = targets[j], note = t.note
            let x = l.x(t.beat), y = height(t)
            let prior = j > 0 ? targets[j-1] : nil, next = j+1 < targets.count ? targets[j+1] : nil
            let gap1: Double = prior.map { (t.beat-$0.beat)*Double(l.spacing) } ?? 100.0
            let gap2: Double = next.map { ($0.beat-t.beat)*Double(l.spacing) } ?? 100.0
            let factor = max(0.1,min(1.04,min(gap1,gap2)/37))
            let hit = t.state == .hit && (t.requiresAttack || t.id < 0), miss = t.state == .miss && t.requiresAttack
            let past = t.beat < l.now - 0.12
            let pulse = hit && abs(l.now-t.beat) < 0.39
            let tone = pulse ? accent : past ? old : t.id < 0 ? Ink.gold : Ink.ivory
            let stemSize = hasPitch ? 53.0 : 80.0
            let stemTop = hasPitch ? min(rect.midY-16, y-stemSize) : y-stemSize
            if note.isRest { drawRest(x:x,y:center,scale:factor,note:note,color:tone) }
            else {
                if pulse {
                    let rad = 29*factor
                    pen.oval(.init(x:x-rad,y:y-rad,width:rad*2,height:rad*2),Ink.navy,stroke:accent,width:4.3)
                }
                c.saveGState()
                c.translateBy(x:x,y:y); c.rotate(by:-0.46); c.scaleBy(x:factor,y:factor)
                let open = note.denominator <= 2
                pen.oval(.init(x:-15.5,y:-10.5,width:31,height:21),open ? (pulse ? Ink.navy : rowColors[i]) : tone,
                         stroke:tone,width:open ? 4.0 : 2.6)
                if open { pen.oval(.init(x:-10,y:-5,width:20,height:10),pulse ? Ink.navy : rowColors[i]) }
                c.restoreGState()
                if note.denominator != 1 {
                    let stemX = x+14*factor
                    pen.line([.init(x:stemX,y:y-3*factor),.init(x:stemX,y:stemTop)],tone,max(2,3.8*factor))
                    let levels = max(0,Int(log2(Double(note.denominator)))-2)
                    func grouped(_ sibling: RhythmTarget?, level: Int) -> Bool {
                        guard let other = sibling, !other.note.isRest,
                              Int(log2(Double(other.note.denominator)))-2 >= level else { return false }
                        return Int(floor(t.beat-l.downbeat+0.000001)) == Int(floor(other.beat-l.downbeat+0.000001))
                    }
                    if levels > 0 {
                        for level in 1...levels {
                            let top = stemTop+Double(level-1)*14
                            let before = grouped(prior,level:level), after = grouped(next,level:level)
                            if after, let neighbor = next {
                                let neighborX = l.x(neighbor.beat)
                                let nextGap = j+2 < targets.count ? (targets[j+2].beat-neighbor.beat)*l.spacing : 100
                                let size = max(0.1,min(1.04,min(gap2,nextGap)/37))
                                let y2 = (hasPitch ? min(rect.midY-16,height(neighbor)-stemSize) : height(neighbor)-stemSize)+Double(level-1)*14
                                let end = neighborX+14*size
                                pen.line([.init(x:stemX-1.8,y:top-1), .init(x:end+1.8,y:y2-1), .init(x:end+1.8,y:y2+10), .init(x:stemX-1.8,y:top+10)],tone,closed:true)
                            } else if !before {
                                if level > 1 && (grouped(prior,level:1) || grouped(next,level:1)) {
                                    let dir = grouped(prior,level:1) ? -1.0 : 1.0
                                    let side = dir*min(17,min(gap1,gap2)*0.49)
                                    pen.fill(.init(x:min(stemX,stemX+side),y:top,width:abs(side),height:8.5),tone)
                                } else { flag(stemX,top,color:tone,scale:factor) }
                            }
                        }
                    }
                }
                if note.tieToNext, let next {
                    let right = l.x(next.beat), y2 = height(next)
                    let p = CGMutablePath()
                    p.move(to:.init(x:x+5,y:y+19));p.addCurve(to:.init(x:right-6,y:y2+19),control1:.init(x:x+(right-x)*0.3,y:y+42),control2:.init(x:x+(right-x)*0.7,y:y2+42))
                    pen.path(p,tone,width:3.3)
                }
                if hasPitch && note.pitched && [1,3,6,8,10].contains(note.midiPitch%12) {
                    pen.label("♯",.init(x:x-39,y:y-20,width:22,height:40),size:28,tone)
                }
            }
            for dot in 0..<note.dots {
                pen.oval(.init(x:x+(22+Double(dot)*10)*factor,y:y-13*factor,width:6.8*factor,height:6.8*factor),tone)
            }
            let feedbackY = rect.maxY-43
            if hit {
                pen.line([.init(x:x-9*factor,y:feedbackY),.init(x:x-2*factor,y:feedbackY+7),.init(x:x+11*factor,y:feedbackY-8)],accent,4.5)
            } else if miss {
                let radius = max(1.5, min(8, min(gap1,gap2)*0.30))
                pen.oval(.init(x:x-radius,y:feedbackY-radius,width:radius*2,height:radius*2),.clear,stroke:Ink.color(0xFCC2B4),width:min(3.5,radius*0.5))
            }
        }
        let oldest = l.map.time(atBeat:l.firstVisible-1) + config.inputOffsetMS/1000
        for event in s.events.reversed() {
            if event.time < oldest - 0.25 { break }
            guard event.player == i && event.kind == .extra else { continue }
            let x = l.x(l.map.beat(atTime:event.time-config.inputOffsetMS/1000)), y = rect.maxY-43
            if x < l.left-10 { break }
            let red = Ink.color(0xFF937C)
            pen.line([.init(x:x-8,y:y-8),.init(x:x+8,y:y+8)],red,4.2)
            pen.line([.init(x:x-8,y:y+8),.init(x:x+8,y:y-8)],red,4.2)
        }
    }
    private func diatonic(_ midi: Int) -> Int {
        midi/12*7 + [0,0,1,1,2,3,3,4,4,5,5,6][midi%12]
    }
    private func flag(_ x: Double, _ y: Double, color: NSColor, scale: Double) {
        let p = CGMutablePath()
        p.move(to:.init(x:x,y:y)); p.addCurve(to:.init(x:x+14*scale,y:y+46),control1:.init(x:x+3*scale,y:y+14),control2:.init(x:x+38*scale,y:y+17))
        p.addQuadCurve(to:.init(x:x,y:y+16),control:.init(x:x+25*scale,y:y+27));p.closeSubpath()
        pen.path(p,color,fill:true)
    }
    private func drawRest(x: Double,y: Double,scale: Double,note: RhythmNote,color: NSColor) {
        c.saveGState(); defer { c.restoreGState() }
        c.translateBy(x:x,y:y-6); c.scaleBy(x:scale,y:scale)
        if note.denominator <= 2 {
            pen.line([.init(x:-24,y:0),.init(x:24,y:0)],color,2.7)
            pen.fill(.init(x:-15,y:note.denominator == 1 ? 0 : -11,width:30,height:11),color);return
        }
        if note.denominator == 4 {
            let p = CGMutablePath()
            p.move(to:.init(x:-9,y:-40)); p.addLine(to:.init(x:12,y:-15))
            p.addLine(to:.init(x:2,y:0)); p.addLine(to:.init(x:14,y:15))
            p.addCurve(to:.init(x:1,y:35),control1:.init(x:0,y:6),control2:.init(x:-9,y:17))
            p.addCurve(to:.init(x:3,y:8),control1:.init(x:-18,y:23),control2:.init(x:-16,y:4))
            p.addLine(to:.init(x:-10,y:-5)); p.addLine(to:.init(x:0,y:-20)); p.closeSubpath()
            pen.path(p,color,fill:true)
        } else {
            let count = max(1,Int(log2(Double(note.denominator)))-2)
            let off = -16.0-Double(count-1)*8
            pen.line([.init(x:13,y:off),.init(x:-4,y:27+Double(count-1)*7)],color,3.5)
            for j in 0..<count {
                let q = Double(j)
                pen.oval(.init(x:-13-q*4.5,y:off+q*13-3,width:13,height:13),color)
                let p = CGMutablePath(); p.move(to:.init(x:-7-q*4.5,y:off+q*13+6))
                p.addQuadCurve(to:.init(x:13-q*4.5,y:off+q*13),control:.init(x:3-q*4.5,y:off+q*13+10))
                pen.path(p,color,width:3)
            }
        }
    }
}
