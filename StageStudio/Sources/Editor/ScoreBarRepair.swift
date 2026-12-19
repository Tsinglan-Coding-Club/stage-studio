import Foundation

/// 拍掌分谱欠拍／超拍一键就地修复。保留合法起音顺序，精确分解为标准时值。
enum ScoreBarRepair {
    private static let allowedDenominators = [1, 2, 4, 8, 16, 32, 64]

    static func totalBeats(_ bar: [RhythmNote]) -> Double {
        bar.reduce(0) { $0 + ScoreToken.length($1) }
    }

    /// 用最少的标准休止符将欠拍的小节补满至拍号。
    static func fillWithRests(_ bar: [RhythmNote], meter: Int) -> [RhythmNote] {
        let target = Double(max(1, meter))
        let current = totalBeats(bar)
        let deficit = target - current
        guard deficit > 1e-8 else { return bar }
        var result = bar
        result.append(contentsOf: decomposeRests(beats: deficit))
        return result
    }

    /// 将超拍的小节裁齐到拍号长度，截断处若原本有长音则按剩余时值拆成合法音符。
    static func trimToMeter(_ bar: [RhythmNote], meter: Int) -> [RhythmNote] {
        let target = Double(max(1, meter))
        var used = 0.0
        var result: [RhythmNote] = []
        for note in bar {
            let len = ScoreToken.length(note)
            if used + len <= target + 1e-8 {
                result.append(note)
                used += len
            } else {
                let remaining = target - used
                if remaining > 1e-8 {
                    result.append(contentsOf: decomposeNotes(beats: remaining, template: note, tieAll: false))
                }
                break
            }
        }
        if result.isEmpty {
            return Array(repeating: RhythmNote(isRest: true), count: max(1, meter))
        }
        let after = totalBeats(result)
        if after < target - 1e-8 {
            result.append(contentsOf: decomposeRests(beats: target - after))
        }
        return result
    }

    /// 将当前小节超出拍号的部分顺延到下一小节（必要时新增下一小节）。
    static func overflowToNextBar(_ bars: [[RhythmNote]], bar index: Int, meter: Int) -> [[RhythmNote]] {
        guard bars.indices.contains(index) else { return bars }
        let target = Double(max(1, meter))
        let source = bars[index]
        guard totalBeats(source) > target + 1e-8 else { return bars }
        var updated = bars
        var currentBar: [RhythmNote] = []
        var overflow: [RhythmNote] = []
        var used = 0.0
        for note in source {
            let len = ScoreToken.length(note)
            if overflow.isEmpty && used + len <= target + 1e-8 {
                currentBar.append(note)
                used += len
            } else if overflow.isEmpty && target - used > 1e-8 {
                let head = target - used
                let tail = len - head
                var headNotes = decomposeNotes(beats: head, template: note, tieAll: !note.isRest)
                if !note.isRest, !headNotes.isEmpty { headNotes[headNotes.count - 1].tieToNext = true }
                currentBar.append(contentsOf: headNotes)
                overflow.append(contentsOf: decomposeNotes(beats: tail, template: note, tieAll: false))
                used = target
            } else {
                overflow.append(note)
            }
        }
        updated[index] = fillWithRests(currentBar, meter: meter)
        if !overflow.isEmpty {
            let nextIndex = index + 1
            if updated.indices.contains(nextIndex) {
                let combined = overflow + updated[nextIndex]
                updated[nextIndex] = trimToMeter(combined, meter: meter)
            } else {
                updated.append(fillWithRests(overflow, meter: meter))
            }
        }
        return updated
    }

    static func decomposeRests(beats: Double) -> [RhythmNote] {
        decompose(beats: beats) { denom, dots in
            RhythmNote(denominator: denom, dots: dots, isRest: true)
        }
    }

    static func decomposeNotes(beats: Double, template: RhythmNote, tieAll: Bool) -> [RhythmNote] {
        var list = decompose(beats: beats) { denom, dots in
            var copy = template
            copy.denominator = denom
            copy.dots = dots
            copy.tieToNext = false
            return copy
        }
        if !template.isRest && list.count > 1 {
            for i in 0..<(list.count - 1) { list[i].tieToNext = true }
        }
        if tieAll && !template.isRest && !list.isEmpty {
            list[list.count - 1].tieToNext = true
        }
        return list
    }

    private static func decompose(beats: Double, build: (Int, Int) -> RhythmNote) -> [RhythmNote] {
        var ticks = max(0, Int((beats * 16.0).rounded()))
        guard ticks > 0 else { return [] }
        // In 16 ticks per quarter note: whole=64, half=32, quarter=16, 8th=8, 16th=4, 32nd=2, 64th=1
        let candidates: [(Int, Int, Int)] = [
            (64, 1, 0), (48, 2, 1), (32, 2, 0), (24, 4, 1), (16, 4, 0),
            (12, 8, 1), (8, 8, 0), (6, 16, 1), (4, 16, 0), (3, 32, 1),
            (2, 32, 0), (1, 64, 0)
        ]
        var result: [RhythmNote] = []
        while ticks > 0 {
            if let match = candidates.first(where: { $0.0 <= ticks }) {
                result.append(build(match.1, match.2))
                ticks -= match.0
            } else {
                break
            }
        }
        return result
    }
}
