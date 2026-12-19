import Foundation

/// 一个系统内各声部共用起音列。列距按时值开方，并给密集短音、附点和变音记号留白。
struct ScorePageLayout {
    struct Part: Equatable {
        let player: Int
        let bars: [[RhythmNote]]
        let pitched: Bool

        init(player: Int, bars: [[RhythmNote]]) {
            self.player = player
            self.bars = bars
            pitched = bars.contains { $0.contains { $0.pitched && !$0.isRest } }
        }
    }

    struct Measure: Identifiable {
        let id: Int
        let left, right: Double
        let beats, positions: [Double]
        var width: Double { right - left }

        func x(_ beat: Double) -> Double { Self.interpolate(beat, from: beats, to: positions) }
        func beat(at x: Double) -> Double { Self.interpolate(x, from: positions, to: beats) }

        private static func interpolate(_ value: Double, from: [Double], to: [Double]) -> Double {
            var low = 0, high = from.count - 1
            if value <= from[low] { return to[low] }
            if value >= from[high] { return to[high] }
            while high - low > 1 {
                let mid = (low + high) / 2
                if from[mid] <= value { low = mid } else { high = mid }
            }
            return to[low] + (value - from[low]) / (from[high] - from[low]) * (to[high] - to[low])
        }

        func centers(_ notes: [RhythmNote]) -> [Double] {
            var beat = 0.0
            return notes.map { note in
                defer { beat += note.beats }
                return x(beat)
            }
        }
    }

    struct Staff: Identifiable {
        let id: Int
        let top, middle, bottom: Double
        let pitched: Bool

        func pitch(at y: Double, spacing: Double) -> Int? {
            guard pitched else { return nil }
            let step = Int(((middle + spacing * 3 - y) * 2 / spacing).rounded())
            let octave = Int(floor(Double(step) / 7))
            return min(127, max(0, 60 + octave * 12 + [0,2,4,5,7,9,11][step - octave * 7]))
        }
    }

    struct System: Identifiable {
        let id: Int
        let measures: [Measure]
        let staves: [Staff]
        let width, height, left, spacing: Double
        var end: Double { measures.last?.right ?? left }

        func hit(_ point: CGPoint, parts: [Part]) -> Hit? {
            guard let staff = staves.first(where: { point.y >= $0.top && point.y < $0.bottom }),
                  let measure = measures.first(where: { point.x >= $0.left && point.x < $0.right }),
                  let part = parts.first(where: { $0.player == staff.id }),
                  part.bars.indices.contains(measure.id) else { return nil }
            let notes = part.bars[measure.id]
            let centers = measure.centers(notes)
            let nearest = centers.indices.min { abs(centers[$0] - point.x) < abs(centers[$1] - point.x) }
            let header = point.y < staff.top + 2.1 * spacing
            let note = nearest.flatMap { i -> Int? in
                let y = ScoreEngraving.y(for: notes[i], pitched: staff.pitched, middleY: staff.middle, spacing: spacing)
                let dy = abs(point.y - y)
                guard !header, dy <= spacing * 4.6, abs(point.x - centers[i]) <= spacing * 1.45 else { return nil }
                return i
            }
            let beat: Double
            if let note, abs(centers[note] - point.x) < spacing * 0.55 {
                beat = measure.beat(at: centers[note])
            } else {
                beat = measure.beat(at: point.x)
            }
            let pitch = staff.pitch(at: point.y, spacing: spacing)
            return Hit(player: staff.id, bar: measure.id, note: note, beat: beat, pitch: pitch, header: header)
        }
    }

    struct Hit: Equatable {
        let player, bar: Int
        let note: Int?
        let beat: Double
        let pitch: Int?
        let header: Bool
    }

    private struct Metrics {
        let beats, gaps: [Double]
        let padding, width: Double
        init(index: Int, parts: [Part], meter: Int, spacing s: Double) {
            var onsets: Set<Double> = [0, Double(meter)]
            var dots: [Double: Int] = [:]
            var accidental = Set<Double>()
            for part in parts where part.bars.indices.contains(index) {
                var beat = 0.0
                for note in part.bars[index] {
                    onsets.insert(beat)
                    if note.dots > 0 { dots[beat] = max(dots[beat] ?? 0, note.dots) }
                    if part.pitched && note.pitched && !note.isRest && [1,3,6,8,10].contains(note.midiPitch % 12) {
                        accidental.insert(beat)
                    }
                    beat += note.beats
                }
                onsets.insert(beat)
            }
            let times = onsets.sorted()
            var widths = [Double]()
            for (a, b) in zip(times, times.dropFirst()) {
                let minGap = 2.15 + Double(dots[a] ?? 0) * 0.5 + (accidental.contains(b) ? 1.05 : 0)
                let gap = min(7.5, 4.15 * sqrt(b - a))
                widths.append(max(minGap, gap) * s)
            }
            beats = times
            gaps = widths
            padding = s * (accidental.contains(0) ? 2.65 : 1.85)
            width = padding + widths.reduce(0,+)
        }
    }

    let systems: [System]
    let parts: [Part]
    let meter: Int

    init(parts: [Part], meter: Int, width: Double, zoom: Double) {
        self.parts = parts
        self.meter = max(1, meter)
        let s = 11.5 * zoom
        let left = parts.count > 1 ? 3.4 * s : 1.7 * s
        let count = parts.map { $0.bars.count }.max() ?? 0
        let metrics = (0..<count).map { Metrics(index: $0, parts: parts, meter: max(1, meter), spacing: s) }
        var rows = [System](), start = 0
        while start < count {
            let indent = left + (start == 0 ? (meter >= 10 ? 7.8 : 6.5) : 3.8) * s
            let available = max(1, width - indent - s * 1.7)
            var end = start, natural = 0.0
            while end < count && (end == start || natural + metrics[end].width <= available * 1.04) {
                natural += metrics[end].width
                end += 1
            }
            let scale = min(end == count ? 1.24 : 1.45, max(0.96, available / natural))
            var x = indent
            var measures = [Measure]()
            for index in start..<end {
                let m = metrics[index]
                let origin = x
                x += m.padding * scale
                var positions = [x]
                for gap in m.gaps {
                    x += gap * scale
                    positions.append(x)
                }
                measures.append(Measure(id: index, left: origin, right: x, beats: m.beats, positions: positions))
            }
            var y = 0.0, staves = [Staff]()
            for part in parts {
                var above = part.pitched ? 5.6 : 4.6, below = part.pitched ? 5.2 : 2.7
                if part.pitched {
                    for b in start..<end where part.bars.indices.contains(b) {
                        for note in part.bars[b] where !note.isRest {
                            let offset = ScoreEngraving.y(for: note, pitched: true, middleY: 0, spacing: 1)
                            above = max(above, -offset + 1.65)
                            below = max(below, offset + 1.65)
                        }
                    }
                }
                let mid = y + (above + (part.player == parts.first?.player ? 2.2 : 1.0)) * s
                let last = mid + below * s
                staves.append(Staff(id: part.player, top: y, middle: mid, bottom: last, pitched: part.pitched))
                y = last
            }
            rows.append(System(id: start, measures: measures, staves: staves,
                               width: max(width, x + 1.7 * s), height: y, left: left, spacing: s))
            start = end
        }
        systems = rows
    }

    func systemID(for bar: Int) -> Int? { systems.last(where: { $0.id <= bar })?.id }

    /// 拖动坐标相对于起始谱行，越过折行后再映射到目标谱行。
    func dragEnd(from row: System, at point: CGPoint) -> Hit? {
        guard point.y < 0 || point.y >= row.height else { return row.hit(point, parts: parts) }
        guard var i = systems.firstIndex(where: { $0.id == row.id }) else { return nil }
        var p = point
        while p.y < 0 && i > 0 { i -= 1; p.y += systems[i].height }
        while p.y >= systems[i].height && i + 1 < systems.count { p.y -= systems[i].height; i += 1 }
        return systems[i].hit(p, parts: parts)
    }
}

/// 与判定引擎一致：延音后续音不产生新的起音，含跨小节延音。
enum ScoreEnsembleOnsets {
    static func beats(in phrase: [[RhythmNote]], bar: Int) -> Set<Double> {
        guard phrase.indices.contains(bar) else { return [] }
        var tied = bar > 0 && phrase[bar - 1].last?.tieToNext == true
        var beat = 0.0
        var result = Set<Double>()
        for note in phrase[bar] {
            if !note.isRest && !tied { result.insert((beat * 64).rounded() / 64) }
            tied = note.tieToNext
            beat += ScoreToken.length(note)
        }
        return result
    }
}

struct ScoreNotePosition: Equatable {
    let bar, note: Int
    let beat: Double

    static func step(in bars: [[RhythmNote]], bar: Int, note: Int?, delta: Int, cursor: Double? = nil) -> Self? {
        guard bars.indices.contains(bar), abs(delta) == 1 else { return nil }
        var b = bar, i = (note ?? (delta > 0 ? -1 : bars[bar].count)) + delta
        if let cursor {
            var beat = 0.0
            i = 0
            for item in bars[b] {
                if delta > 0 ? beat > cursor + 1e-8 : beat >= cursor - 1e-8 { break }
                beat += item.beats
                i += 1
            }
            if delta < 0 { i -= 1 }
        }
        while bars.indices.contains(b) {
            if bars[b].indices.contains(i) {
                return Self(bar: b, note: i, beat: bars[b].prefix(i).reduce(0) { $0 + $1.beats })
            }
            b += delta
            guard bars.indices.contains(b) else { break }
            i = delta > 0 ? 0 : bars[b].count - 1
        }
        return nil
    }
}
