import Foundation

enum TapQuantizeStyle: String, CaseIterable, Identifiable {
    case compactRests
    case sustainToNext
    var id: String { rawValue }
    var title: String {
        switch self {
        case .compactRests: return L("紧凑短音补休止", "Compact + Rests")
        case .sustainToNext: return L("延续至下一音", "Sustain to Next")
        }
    }
}

/// 将跟拍敲击时间按速度图量化为合法拍掌小节。
enum ScoreTapQuantizer {
    /// 将一组音频绝对时间（秒）量化为从 `startBar`（0-based）开始的 `barCount` 个合法小节。
    static func quantize(taps: [Double], tempoMap: RhythmTempoMap, startBar: Int, barCount: Int,
                         meter: Int, gridDenominator: Int = 16, pitch: Int = 60,
                         style: TapQuantizeStyle = .compactRests) -> [[RhythmNote]] {
        let safeMeter = max(1, meter)
        let safeBars = max(1, barCount)
        let safeGrid = [4, 8, 16].contains(gridDenominator) ? gridDenominator : 16
        let ticksPerBeat = 16 // 1/64 resolution
        let gridTicks = max(4, 64 / safeGrid)
        let totalTicks = safeBars * safeMeter * ticksPerBeat
        let startBeat = Double(max(0, startBar) * safeMeter)

        var onsets = Set<Int>()
        for time in taps where time.isFinite {
            let beat = tempoMap.beat(atTime: time) - startBeat
            guard beat >= -0.25, beat < Double(safeBars * safeMeter) + 0.1 else { continue }
            let rawTicks = beat * Double(ticksPerBeat)
            let snapped = Int((rawTicks / Double(gridTicks)).rounded()) * gridTicks
            if snapped >= 0 && snapped < totalTicks {
                onsets.insert(snapped)
            }
        }
        let sorted = onsets.sorted()
        var bars: [[RhythmNote]] = []
        for b in 0..<safeBars {
            let barStart = b * safeMeter * ticksPerBeat
            let barEnd = barStart + safeMeter * ticksPerBeat
            let barHits = sorted.filter { $0 >= barStart && $0 < barEnd }.map { $0 - barStart }
            bars.append(buildBar(hits: barHits, meter: safeMeter, gridTicks: gridTicks, pitch: pitch, style: style))
        }
        return bars
    }

    private static func buildBar(hits: [Int], meter: Int, gridTicks: Int, pitch: Int, style: TapQuantizeStyle) -> [RhythmNote] {
        let barTicks = meter * 16
        guard !hits.isEmpty else {
            return Array(repeating: RhythmNote(isRest: true), count: meter)
        }
        var result: [RhythmNote] = []
        var cursor = 0
        for (i, hit) in hits.enumerated() {
            if hit > cursor {
                result.append(contentsOf: ScoreBarRepair.decomposeRests(beats: Double(hit - cursor) / 16.0))
                cursor = hit
            }
            let nextBoundary = i + 1 < hits.count ? hits[i + 1] : barTicks
            let spanTicks = max(gridTicks, nextBoundary - cursor)
            let noteTicks = style == .sustainToNext ? spanTicks : min(spanTicks, max(gridTicks, 16))
            let actualNoteTicks = min(noteTicks, barTicks - cursor)
            let template = RhythmNote(isRest: false, midiPitch: pitch, pitched: false)
            result.append(contentsOf: ScoreBarRepair.decomposeNotes(beats: Double(actualNoteTicks) / 16.0, template: template, tieAll: false))
            cursor += actualNoteTicks
        }
        if cursor < barTicks {
            result.append(contentsOf: ScoreBarRepair.decomposeRests(beats: Double(barTicks - cursor) / 16.0))
        }
        return ScoreBarRepair.fillWithRests(ScoreBarRepair.trimToMeter(result, meter: meter), meter: meter)
    }
}
