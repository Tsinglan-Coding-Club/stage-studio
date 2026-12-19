import SwiftUI

/// 多小节连续横排与 A/B/C 三声部总谱并排对照视图。
struct ScoreEnsembleView: View {
    let draft: RhythmConfig
    let playerCount: Int
    let startBar: Int
    let span: Int
    let fullEnsemble: Bool
    let activePlayer: Int
    let playBeat: Double?
    let selectBar: (Int, Int) -> Void

    private static let partColors: [Color] = [
        Color(hex: "#E05A47"),
        Color(hex: "#3E92CC"),
        Color(hex: "#34A853")
    ]

    private var visiblePlayers: [Int] {
        fullEnsemble ? Array(0..<max(1, min(3, playerCount))) : [activePlayer]
    }

    private func resolvedPhrase(_ p: Int) -> [[RhythmNote]] {
        guard draft.players.indices.contains(p) else { return [Array(repeating: RhythmNote(), count: draft.beatsPerBar)] }
        let phrase = (try? draft.resolvedPlayer(at: p).phrase) ?? draft.players[p].phrase
        return phrase.isEmpty ? [Array(repeating: RhythmNote(), count: draft.beatsPerBar)] : phrase
    }

    private func unisonBeats(barIndex: Int) -> Set<Double> {
        guard fullEnsemble, visiblePlayers.count > 1 else { return [] }
        var shared: Set<Double>?
        for p in visiblePlayers {
            let phrase = resolvedPhrase(p)
            guard phrase.indices.contains(barIndex) else { return [] }
            let onsets = ScoreEnsembleOnsets.beats(in: phrase, bar: barIndex)
            shared = shared.map { $0.intersection(onsets) } ?? onsets
        }
        return shared ?? []
    }

    var body: some View {
        let meter = max(1, draft.beatsPerBar)
        let maxBars = visiblePlayers.map { resolvedPhrase($0).count }.max() ?? 1
        let clampedStart = max(0, min(startBar, max(0, maxBars - 1)))
        let barIndices = Array(clampedStart..<min(maxBars, clampedStart + max(1, span)))
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(fullEnsemble
                     ? L("全员总谱对照 · 金色竖线表示共同起音（合拍），单击任意小节切换编辑光标", "Full Ensemble View · Gold lines mark unison onsets. Click any bar to edit.")
                     : L("连续小节视图 · 跨小节延音连贯显示，单击小节切换编辑", "Multi-Bar View · Ties connect across barlines. Click a bar to edit."))
                    .font(.caption).foregroundStyle(StudioStyle.muted)
                Spacer()
                Text(L("第 \(clampedStart + 1)–\((barIndices.last ?? clampedStart) + 1) 小节", "Bars \(clampedStart + 1)–\((barIndices.last ?? clampedStart) + 1)"))
                    .font(.caption.monospacedDigit()).foregroundStyle(StudioStyle.muted)
            }
            GeometryReader { geo in
                let labelW: CGFloat = 36
                let rowH: CGFloat = fullEnsemble ? 58 : 88
                let usableW = max(10, geo.size.width - labelW - 14)
                let barW = usableW / CGFloat(max(1, barIndices.count))
                Canvas { context, size in
                    let labelW = Double(labelW)
                    let rowH = Double(rowH)
                    let usableW = max(10, size.width - labelW - 14)
                    let barW = usableW / Double(max(1, barIndices.count))

                    // Draw unison gold vertical guides across all players
                    if fullEnsemble {
                        for (col, bIdx) in barIndices.enumerated() {
                            for onset in unisonBeats(barIndex: bIdx) {
                                let x = labelW + Double(col) * barW + (onset / Double(meter)) * barW
                                var line = Path()
                                line.move(to: CGPoint(x: x, y: 16))
                                line.addLine(to: CGPoint(x: x, y: size.height - 6))
                                context.stroke(line, with: .color(StudioStyle.amber.opacity(0.45)), style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
                            }
                        }
                    }

                    for (row, p) in visiblePlayers.enumerated() {
                        let phrase = resolvedPhrase(p)
                        let midY = 20 + Double(row) * rowH + rowH * 0.5
                        let tint = Self.partColors[min(2, p)]
                        let badge = Text(["A", "B", "C"][min(2, p)])
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(tint)
                        context.draw(badge, at: CGPoint(x: 18, y: midY))

                        // Baseline
                        var staff = Path()
                        staff.move(to: CGPoint(x: labelW, y: midY))
                        staff.addLine(to: CGPoint(x: size.width - 14, y: midY))
                        context.stroke(staff, with: .color(StudioStyle.white.opacity(0.42)), lineWidth: 1)

                        for (col, bIdx) in barIndices.enumerated() {
                            let x0 = labelW + Double(col) * barW
                            if p == activePlayer && bIdx == startBar {
                                context.fill(Path(CGRect(x: x0, y: midY - rowH * 0.42, width: barW, height: rowH * 0.84)),
                                             with: .color(tint.opacity(0.08)))
                            }
                            if row == 0 {
                                let barNum = Text("M\(bIdx + 1)").font(.system(size: 9.5, weight: .medium)).foregroundColor(StudioStyle.muted)
                                context.draw(barNum, at: CGPoint(x: x0 + 12, y: 10))
                            }
                            // Beat grid & barline
                            for b in 0...meter {
                                let bx = x0 + Double(b) / Double(meter) * barW
                                var grid = Path()
                                grid.move(to: CGPoint(x: bx, y: midY - rowH * 0.36))
                                grid.addLine(to: CGPoint(x: bx, y: midY + rowH * 0.36))
                                let isBarline = b == 0 || b == meter
                                context.stroke(grid, with: .color(StudioStyle.white.opacity(isBarline ? 0.38 : 0.11)),
                                               lineWidth: isBarline ? 1.2 : 0.7)
                            }
                            guard phrase.indices.contains(bIdx) else { continue }
                            var beat = 0.0
                            for note in phrase[bIdx] {
                                let len = ScoreToken.length(note)
                                let nx = x0 + (beat / Double(meter)) * barW
                                let nw = (len / Double(meter)) * barW
                                if note.isRest {
                                    context.fill(Path(CGRect(x: nx + 4, y: midY - 3, width: max(4, min(12, nw * 0.35)), height: 6)),
                                                 with: .color(StudioStyle.faint.opacity(0.55)))
                                } else {
                                    let head = Path(ellipseIn: CGRect(x: nx + 2, y: midY - 4.5, width: 10, height: 9))
                                    if note.denominator <= 2 { context.stroke(head, with: .color(tint), lineWidth: 1.8) }
                                    else { context.fill(head, with: .color(tint)) }
                                    if note.denominator > 1 {
                                        var stem = Path()
                                        stem.move(to: CGPoint(x: nx + 11, y: midY))
                                        stem.addLine(to: CGPoint(x: nx + 11, y: midY - 20))
                                        context.stroke(stem, with: .color(tint), lineWidth: 1.3)
                                    }
                                    if note.tieToNext {
                                        var tie = Path()
                                        tie.move(to: CGPoint(x: nx + 7, y: midY + 7))
                                        tie.addQuadCurve(to: CGPoint(x: nx + nw + 5, y: midY + 7),
                                                         control: CGPoint(x: nx + nw / 2, y: midY + 17))
                                        context.stroke(tie, with: .color(tint.opacity(0.85)), lineWidth: 1.3)
                                    }
                                }
                                beat += len
                            }
                        }
                    }
                    if let playBeat {
                        let startB = Double(clampedStart * meter)
                        let totalB = Double(max(1, barIndices.count) * meter)
                        if playBeat >= startB && playBeat <= startB + totalB {
                            let px = labelW + (playBeat - startB) / totalB * usableW
                            var line = Path()
                            line.move(to: CGPoint(x: px, y: 16))
                            line.addLine(to: CGPoint(x: px, y: size.height - 4))
                            context.stroke(line, with: .color(StudioStyle.danger), lineWidth: 1.6)
                        }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { point in
                    let row = max(0, min(visiblePlayers.count - 1, Int((point.y - 20) / rowH)))
                    let p = visiblePlayers[row]
                    let col = max(0, min(barIndices.count - 1, Int(max(0, point.x - labelW) / max(1, barW))))
                    selectBar(p, barIndices[col])
                }
            }
            .frame(height: fullEnsemble ? CGFloat(28 + visiblePlayers.count * 58) : 114)
            .background(StudioStyle.surface, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioStyle.line))
        }
    }
}

/// 与判定引擎一致：延音后续音不产生新的起音，含跨小节延音。
enum ScoreEnsembleOnsets {
    static func beats(in phrase: [[RhythmNote]], bar: Int) -> Set<Double> {
        guard phrase.indices.contains(bar) else { return [] }
        var tied = phrase.prefix(bar).flatMap { $0 }.last?.tieToNext ?? false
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
