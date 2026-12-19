import SwiftUI

/// 单声部单小节的记谱几何。坐标由页面布局提供，符杠始终在拍内分组。
struct ScoreEngraving {
    struct Item {
        let index: Int
        let beat: Double
        var x: Double
        let y: Double
        var stemDown: Bool
        var stemTip: Double
        var beamGroup: Int?
        var accidental: UInt32?
    }
    let notes: [RhythmNote]
    let pitched: Bool
    let middleY, spacing: Double
    var items: [Item]

    static func diatonicStep(_ pitch: Int) -> Int {
        let pitch = min(127, max(0, pitch))
        return (pitch / 12 - 5) * 7 + [0,0,1,1,2,3,3,4,4,5,5,6][pitch % 12]
    }
    static func pitchY(_ pitch: Int, middleY: Double, spacing: Double) -> Double {
        middleY + spacing * 3 - Double(diatonicStep(pitch)) * spacing / 2
    }
    static func y(for note: RhythmNote, pitched: Bool, middleY: Double, spacing: Double) -> Double {
        pitched && note.pitched && !note.isRest ? pitchY(note.midiPitch, middleY:middleY, spacing:spacing) : middleY
    }
    static func flagCount(_ denominator: Int) -> Int {
        max(0, min(4, Int(log2(Double(max(1, denominator)))) - 2))
    }

    init(notes: [RhythmNote], pitched: Bool, middleY: Double, spacing: Double = 10, positions: [Double], continuing: Bool = false) {
        self.notes = notes
        self.pitched = pitched
        self.middleY = middleY
        self.spacing = spacing
        var beat = 0.0
        var accidentals: [Int: Bool] = [:]
        items = notes.enumerated().map { index, note in
            let y = Self.y(for: note, pitched: pitched, middleY: middleY, spacing: spacing)
            let down = pitched && note.pitched && y <= middleY
            let step = Self.diatonicStep(note.midiPitch)
            let sharp = [1,3,6,8,10].contains(note.midiPitch % 12)
            var accidental: UInt32?
            if pitched && note.pitched && !note.isRest && !(index == 0 && continuing) {
                if sharp != (accidentals[step] ?? false) { accidental = sharp ? 0xE262 : 0xE261 }
                accidentals[step] = sharp
            }
            let length = 3.5 + 0.55 * Double(max(0, Self.flagCount(note.denominator) - 2))
            defer { beat += note.beats }
            return Item(index: index, beat: beat, x: positions.indices.contains(index) ? positions[index] : 0,
                        y: y, stemDown: down, stemTip: y + (down ? length : -length) * spacing,
                        beamGroup: nil, accidental: accidental)
        }
        var group = 0
        var start = 0
        while start < items.count {
            guard !notes[start].isRest, notes[start].denominator >= 8 else { start += 1; continue }
            var end = start + 1
            while end < items.count, !notes[end].isRest, notes[end].denominator >= 8,
                  floor(items[end].beat + 1e-8) == floor(items[start].beat + 1e-8) { end += 1 }
            if end - start > 1 {
                let down = pitched && notes[start..<end].contains(where: { $0.pitched }) && items[start..<end].map(\.y).reduce(0,+) / Double(end-start) <= middleY
                let first = items[start], last = items[end-1]
                let slope = max(-0.18, min(0.18, (last.y-first.y) / max(1,last.x-first.x)))
                // 把整个斜杠向外移动，保证每个符干至少三个谱间距。
                var base = first.y + (down ? 3.5 : -3.5) * spacing
                for item in items[start..<end] {
                    let proposed = base + (item.x-first.x)*slope
                    let length = 3.0 + Double(max(0, Self.flagCount(notes[item.index].denominator)-2))*0.6
                    let limit = item.y + (down ? length : -length)*spacing
                    base += down ? max(0, limit-proposed) : min(0, limit-proposed)
                }
                for index in start..<end {
                    items[index].stemDown = down
                    items[index].stemTip = base + (items[index].x-first.x)*slope
                    items[index].beamGroup = group
                }
                group += 1
            }
            start = end
        }
    }

    /// 渐细的闭合延音轮廓，起止点为符头外侧留白。
    static func tiePath(from: CGPoint, to: CGPoint, spacing: Double, below: Bool = true) -> Path {
        let distance = max(0, to.x-from.x)
        let direction = below ? 1.0 : -1.0
        let arch = min(spacing * 1.65, max(spacing * 0.5, distance * 0.12)) * direction
        let thickness = spacing * 0.16 * direction
        var path = Path()
        path.move(to: from)
        path.addCurve(to: to, control1: CGPoint(x: from.x + distance*0.25, y: from.y+arch),
                      control2: CGPoint(x: to.x-distance*0.25, y: to.y+arch))
        path.addCurve(to: from, control1: CGPoint(x: to.x-distance*0.25, y: to.y+arch+thickness),
                      control2: CGPoint(x: from.x+distance*0.25, y: from.y+arch+thickness))
        path.closeSubpath()
        return path
    }

    func draw(context: GraphicsContext, ink: Color, selected: Int? = nil, accent: Color = .blue,
              leadingTie: Double? = nil, trailingX: Double? = nil, nextY: Double? = nil) {
        let s = spacing
        let items = self.items.map { original -> Item in
            var item = original; item.x -= spacing * 0.59; return item
        }
        let headWidth = s * 1.18
        func color(_ index: Int) -> Color { selected == index ? accent : ink }
        func stemX(_ item: Item) -> Double { item.x + (item.stemDown ? 0.07 : 1.11)*s }
        func line(_ a: CGPoint, _ b: CGPoint, width: Double, color: Color) {
            var p = Path(); p.move(to:a); p.addLine(to:b)
            context.stroke(p, with:.color(color), lineWidth:width)
        }
        for item in items {
            let note = notes[item.index], tint = color(item.index)
            if note.isRest {
                let code: UInt32 = [1:0xE4E3,2:0xE4E4,4:0xE4E5,8:0xE4E6,16:0xE4E7,32:0xE4E8,64:0xE4E9][note.denominator] ?? 0xE4E5
                let restBounds = ScoreMusicFont.bounds(Int(code), spacing:s)
                let base = middleY - (pitched && note.denominator == 1 ? s : 0)
                glyph(code, context: context, at: CGPoint(x: item.x + headWidth/2 - restBounds.midX, y: base), color: tint)
            } else {
                if pitched && note.pitched {
                    if item.y >= middleY+3*s {
                        for y in stride(from:middleY+3*s,through:item.y+0.01,by:s) {
                            line(CGPoint(x:item.x-s*0.3,y:y),CGPoint(x:item.x+headWidth+s*0.3,y:y),width:s*0.1,color:tint)
                        }
                    } else if item.y <= middleY-3*s {
                        for y in stride(from:middleY-3*s,through:item.y-0.01,by:-s) {
                            line(CGPoint(x:item.x-s*0.3,y:y),CGPoint(x:item.x+headWidth+s*0.3,y:y),width:s*0.1,color:tint)
                        }
                    }
                }
                if let accidental = item.accidental { glyph(accidental,context:context,at:CGPoint(x:item.x-s*1.2,y:item.y),color:tint) }
                // 混合分谱中的无音高拍掌用叉形符头，避免把它误读成中央 C。
                let headCode = (pitched && !note.pitched ? 0xE0A7 : 0xE0A2) + min(2, max(0, note.denominator / 2))
                let headBounds = ScoreMusicFont.bounds(headCode, spacing:s)
                glyph(UInt32(headCode),context:context,at:CGPoint(x:item.x+headWidth/2-headBounds.midX,y:item.y),color:tint)
                if note.denominator > 1 {
                    line(CGPoint(x:stemX(item),y:item.y),CGPoint(x:stemX(item),y:item.stemTip),width:s*0.13,color:tint)
                    if item.beamGroup == nil, Self.flagCount(note.denominator)>0 {
                        let flag: UInt32 = UInt32(0xE240 + (Self.flagCount(note.denominator)-1)*2 + (item.stemDown ? 1:0))
                        glyph(flag,context:context,at:CGPoint(x:stemX(item),y:item.stemTip),color:tint)
                    }
                }
                if note.tieToNext {
                    let next = items.indices.contains(item.index+1) ? items[item.index+1] : nil
                    if let end = next?.x ?? trailingX {
                        let below = !item.stemDown
                        let offset = (below ? 0.85 : -0.85)*s
                        let from = CGPoint(x:item.x+headWidth*0.55,y:item.y+offset)
                        let to = CGPoint(x:end-(next == nil ? 0.59*s:0.18*s),y:(next?.y ?? nextY ?? item.y)+offset)
                        if to.x > from.x { context.fill(Self.tiePath(from:from,to:to,spacing:s,below:below),with:.color(tint)) }
                    }
                }
            }
            if note.dots > 0 {
                var dotY = note.isRest ? middleY-s*0.5 : item.y
                if !note.isRest && abs((dotY-middleY).truncatingRemainder(dividingBy:s)) < 0.01 { dotY -= s*0.5 }
                for dot in 0..<min(3,note.dots) {
                    glyph(0xE1E7,context:context,at:CGPoint(x:item.x+headWidth+s*0.4+Double(dot)*s*0.48,y:dotY),color:tint)
                }
            }
        }
        // 每层独立决定完整符杠或短杠，不把混合时值的额外层画成符尾。
        for item in items where item.beamGroup != nil {
            let count = Self.flagCount(notes[item.index].denominator)
            let direction = item.stemDown ? -1.0 : 1.0
            for level in 0..<count {
                let previous = item.index>0 ? items[item.index-1] : nil
                let next = item.index+1<items.count ? items[item.index+1] : nil
                let hasPrevious = previous.map { $0.beamGroup == item.beamGroup && Self.flagCount(notes[$0.index].denominator)>level } ?? false
                let hasNext = next.map { $0.beamGroup == item.beamGroup && Self.flagCount(notes[$0.index].denominator)>level } ?? false
                let delta = Double(level)*s*0.65*direction
                let x = stemX(item), y = item.stemTip+delta
                if hasNext, let next {
                    beam(context:context,from:CGPoint(x:x,y:y),to:CGPoint(x:stemX(next),y:next.stemTip+delta),thickness:s*0.43*direction,color:ink)
                } else if !hasPrevious {
                    let neighbor = next?.beamGroup == item.beamGroup ? next : previous
                    if let neighbor {
                        let endX = x + (neighbor.x>item.x ? 1 : -1)*min(s*1.15,abs(neighbor.x-item.x)*0.4)
                        let slope = (neighbor.stemTip-item.stemTip)/max(0.001,abs(neighbor.x-item.x))*(neighbor.x>item.x ? 1:-1)
                        beam(context:context,from:CGPoint(x:x,y:y),to:CGPoint(x:endX,y:y+(endX-x)*slope),thickness:s*0.43*direction,color:ink)
                    }
                }
            }
        }
        if let leadingTie, let first = items.first, !notes[first.index].isRest {
            let offset = (first.stemDown ? -0.85:0.85)*s
            context.fill(Self.tiePath(from:CGPoint(x:leadingTie,y:first.y+offset),to:CGPoint(x:first.x-s*0.18,y:first.y+offset),spacing:s,below:!first.stemDown),with:.color(ink))
        }
    }

    private func beam(context: GraphicsContext, from: CGPoint, to: CGPoint, thickness: Double, color: Color) {
        var path = Path(); path.move(to:from); path.addLine(to:to)
        path.addLine(to:CGPoint(x:to.x,y:to.y+thickness)); path.addLine(to:CGPoint(x:from.x,y:from.y+thickness)); path.closeSubpath()
        context.fill(path,with:.color(color))
    }

    private func glyph(_ code: UInt32, context: GraphicsContext, at point: CGPoint, color: Color) {
        context.fill(ScoreMusicFont.path(Int(code), x:point.x, y:point.y, spacing:spacing),with:.color(color))
    }
}
