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

    /// 全员录制时，各声部单独写入。无有效起音的范围与仍在共用的原谱保持不变。
    static func applyRecording(_ buffers: [[Double]], to config: inout RhythmConfig,
                               selected: Int, allPlayers: Bool, tempoMap: RhythmTempoMap,
                               startBar: Int, barCount: Int, grid: Int, style: TapQuantizeStyle) throws -> Int {
        var next = config
        var total = 0
        for player in buffers.indices.prefix(max(0, min(3, config.playerCount))) where allPlayers || player == selected {
            let taps = buffers[player]
            guard !taps.isEmpty else { continue }
            let bars = quantize(taps: taps, tempoMap: tempoMap, startBar: startBar, barCount: barCount,
                                meter: next.beatsPerBar, gridDenominator: grid, style: style)
            guard bars.contains(where: { $0.contains { !$0.isRest } }) else { continue }
            if allPlayers, next.players.indices.contains(player), try next.phraseUsers(for: player).count > 1 {
                try next.unlinkPhrase(of: player)
            }
            var part = try next.resolvedPlayer(at: player).phrase
            while part.count < startBar + bars.count {
                part.append(Array(repeating: RhythmNote(isRest: true), count: next.beatsPerBar))
            }
            part.replaceSubrange(startBar..<(startBar + bars.count), with: bars)
            try next.setPhrase(part, for: player)
            total += taps.count
        }
        config = next
        return total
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

/// 将输入事件的主机时间差换算回媒体时间；慢放时延迟也按播放倍率换算。
enum ScoreTapCaptureTiming {
    static func mediaTime(position: Double, age: Double, rate: Double, wallClock: Bool,
                          clockStart: Double, mediaStart: Double) -> Double {
        wallClock ? mediaStart + (position - age - clockStart) * rate : position - age * rate
    }

    static func target(input: Int, selected: Int, allPlayers: Bool, playerCount: Int) -> Int? {
        guard (0..<min(3, max(1, playerCount))).contains(input) else { return nil }
        return allPlayers ? input : (input == selected ? selected : nil)
    }
}
