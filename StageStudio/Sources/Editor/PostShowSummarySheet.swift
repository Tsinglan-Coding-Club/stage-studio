import SwiftUI

enum PostShowAnalytics {
    struct PlayerStat: Equatable, Identifiable {
        var id: Int
        var hits: Int
        var misses: Int
        var extras: Int
        var medianErrorMS: Double?
        var accuracy: Double? {
            let total = hits + misses + extras
            return total > 0 ? Double(hits) / Double(total) : nil
        }
    }

    struct Diagnosis: Equatable {
        enum Severity: Equatable { case neutral, good, caution }
        var severity: Severity
        var title: String
        var detail: String
        var suggestedOffsetDeltaMS: Double?
    }

    struct ProblemLocation: Equatable, Hashable, Identifiable {
        var page: Int
        var bar: Int
        var player: Int
        var id: Self { self }
    }

    static func problemLocations(_ samples: [RhythmJudgmentSample]) -> [ProblemLocation] {
        var counts: [ProblemLocation: Int] = [:]
        for sample in samples where sample.kind == "miss" || sample.kind == "extra" {
            guard let bar = sample.bar else { continue }
            counts[ProblemLocation(page: sample.page, bar: bar, player: sample.player), default: 0] += 1
        }
        return counts.keys.sorted {
            if counts[$0] != counts[$1] { return counts[$0]! > counts[$1]! }
            if $0.page != $1.page { return $0.page < $1.page }
            if $0.bar != $1.bar { return $0.bar < $1.bar }
            return $0.player < $1.player
        }.prefix(8).map { $0 }
    }

    struct Summary: Equatable {
        var samples: [RhythmJudgmentSample]
        var hits: Int
        var misses: Int
        var extras: Int
        var meanErrorMS: Double?
        var medianErrorMS: Double?
        var jitterMS: Double?
        var playerStats: [PlayerStat]
        var diagnosis: Diagnosis
        var problemBars: [Int]

        var totalJudgments: Int { hits + misses + extras }
        var accuracy: Double? {
            totalJudgments > 0 ? Double(hits) / Double(totalJudgments) : nil
        }
    }

    static func analyze(_ log: PerformanceLog, pageFilter: Int? = nil, playerFilter: Int? = nil) -> Summary {
        let filtered = log.judgments.filter { sample in
            if let pageFilter, sample.page != pageFilter { return false }
            if let playerFilter, sample.player != playerFilter { return false }
            return true
        }
        let hits = filtered.filter { $0.kind == "hit" }
        let misses = filtered.filter { $0.kind == "miss" }
        let extras = filtered.filter { $0.kind == "extra" }
        let errors = hits.compactMap(\.errorMS).filter(\.isFinite)
        let mean = errors.isEmpty ? nil : errors.reduce(0, +) / Double(errors.count)
        let med = HardwareLatencyEstimator.median(errors)
        let jitter: Double? = med.flatMap { m in
            let mad = HardwareLatencyEstimator.median(errors.map { abs($0 - m) }) ?? 0
            return errors.count >= 4 ? 1.4826 * mad : nil
        }

        let playerStats = (0..<3).map { p -> PlayerStat in
            let rows = filtered.filter { $0.player == p }
            let pErrors = rows.filter { $0.kind == "hit" }.compactMap(\.errorMS).filter(\.isFinite)
            return PlayerStat(
                id: p,
                hits: rows.filter { $0.kind == "hit" }.count,
                misses: rows.filter { $0.kind == "miss" }.count,
                extras: rows.filter { $0.kind == "extra" }.count,
                medianErrorMS: HardwareLatencyEstimator.median(pErrors)
            )
        }

        var problemCounts: [Int: Int] = [:]
        for row in misses + extras {
            if let bar = row.bar { problemCounts[bar, default: 0] += 1 }
        }
        let problemBars = problemCounts.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }.prefix(8).map(\.key)

        let diagnosis = diagnose(errors: errors, median: med, jitter: jitter)
        return Summary(samples: filtered, hits: hits.count, misses: misses.count, extras: extras.count,
                       meanErrorMS: mean, medianErrorMS: med, jitterMS: jitter,
                       playerStats: playerStats, diagnosis: diagnosis, problemBars: problemBars)
    }

    private static func diagnose(errors: [Double], median: Double?, jitter: Double?) -> Diagnosis {
        guard errors.count >= 6, let med = median else {
            return Diagnosis(
                severity: .neutral,
                title: L("节奏样本较少", "Not Enough Timing Samples"),
                detail: L("完成至少 6 次命中拍掌后，系统会自动诊断整体偏早／偏晚与前后半段漂移。",
                          "Record at least 6 hit judgments to diagnose timing bias and tempo drift."),
                suggestedOffsetDeltaMS: nil
            )
        }

        if errors.count >= 12 {
            let half = errors.count / 2
            let first = HardwareLatencyEstimator.median(Array(errors.prefix(half))) ?? med
            let second = HardwareLatencyEstimator.median(Array(errors.suffix(errors.count - half))) ?? med
            if abs(second - first) >= 22 {
                let lateDrift = second > first
                return Diagnosis(
                    severity: .caution,
                    title: lateDrift
                        ? L("后半段逐渐偏晚", "Progressive Late Drift")
                        : L("后半段逐渐偏早", "Progressive Early Drift"),
                    detail: String(format: L("前半段中位 %+.1f ms，后半段 %+.1f ms（差值 %+.1f ms）。建议检查谱面 BPM、速度点或音频首拍。",
                                             "First half median %+.1f ms, second half %+.1f ms (Δ %+.1f ms). Check BPM, tempo points, or first beat."),
                                   first, second, second - first),
                    suggestedOffsetDeltaMS: nil
                )
            }
        }

        if abs(med) >= 20 {
            let isLate = med > 0
            return Diagnosis(
                severity: .caution,
                title: isLate
                    ? L("整体系统性偏晚", "Systematic Late Bias")
                    : L("整体系统性偏早", "Systematic Early Bias"),
                detail: String(format: L("中位偏差 %+.1f ms。若现场硬件链路稳定，可在「设备与输出」将本机声卡补偿调整 %+.1f ms。",
                                         "Median error is %+.1f ms. If hardware routing is stable, adjust local device offset by %+.1f ms in Devices & Output."),
                               med, med),
                suggestedOffsetDeltaMS: med
            )
        }

        if let jitter, jitter >= 32 {
            return Diagnosis(
                severity: .caution,
                title: L("拍掌离散度偏高", "High Timing Jitter"),
                detail: String(format: L("中位偏差 %+.1f ms，但稳健抖动达 ±%.1f ms。建议排查手柄接触防抖或排练节奏提示。",
                                         "Median error is %+.1f ms, but jitter is ±%.1f ms. Check controller contact debounce or cues."),
                               med, jitter),
                suggestedOffsetDeltaMS: nil
            )
        }

        return Diagnosis(
            severity: .good,
            title: L("节奏同步良好", "Timing Well Aligned"),
            detail: String(format: L("中位偏差 %+.1f ms%@", "Median error %+.1f ms%@"),
                           med,
                           jitter.map { String(format: L("，抖动 ±%.1f ms", ", jitter ±%.1f ms"), $0) } ?? ""),
            suggestedOffsetDeltaMS: nil
        )
    }
}

/// 排练复盘与历史放映记录弹窗：三色散点图 + 偏差诊断 + 一键跳转谱面小节。
struct PostShowSummarySheet: View {
    @ObservedObject var model: EditorStore
    @Environment(\.dismiss) private var dismiss

    @State private var history: [PerformanceLog] = []
    @State private var selectedID: UUID?
    @State private var pageFilter: Int?
    @State private var playerFilter: Int?

    private static let playerColors: [Color] = [
        Color(hex: "#3B82F6"), // Player A
        Color(hex: "#F59E0B"), // Player B
        Color(hex: "#22C55E")  // Player C
    ]

    private var allLogs: [PerformanceLog] {
        var list: [PerformanceLog] = []
        if let latest = model.lastPerformance { list.append(latest) }
        for item in history where item.id != model.lastPerformance?.id {
            list.append(item)
        }
        return list
    }

    private var selectedLog: PerformanceLog? {
        if let id = selectedID, let found = allLogs.first(where: { $0.id == id }) { return found }
        return allLogs.first
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("排练复盘与历史记录", "Rehearsal Review & History")).font(.system(size: 18, weight: .semibold))
                Spacer()
                Button {
                    history = ShowLogArchive.loadHistory()
                } label: {
                    Label(L("刷新记录", "Refresh"), systemImage: "arrow.clockwise")
                }.buttonStyle(StudioButtonStyle(compact: true))
            }.padding(.horizontal, 22).frame(height: 54)
            Line()
            HStack(spacing: 0) {
                sidebar.frame(width: 248)
                Line(vertical: true)
                detailPane
            }
            Line()
            HStack {
                Text(L("自动保留最近 30 场 JSON 记录（本机 Application Support）。",
                       "Keeps the 30 most recent JSON logs in local Application Support.")).studioText()
                Spacer()
                if selectedLog != nil && selectedLog === model.lastPerformance {
                    Button(L("导出 CSV…", "Export CSV…")) { model.exportLastPerformance() }
                        .buttonStyle(StudioButtonStyle())
                }
                Button(L("完成", "Done")) { dismiss() }
                    .buttonStyle(StudioButtonStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
            }.padding(.horizontal, 22).frame(height: 55).background(StudioStyle.panel)
        }
        .studioSheetSize(width: 920, height: 640)
        .onAppear {
            history = ShowLogArchive.loadHistory()
            selectedID = allLogs.first?.id
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("历史场次 (\(allLogs.count))", "Sessions (\(allLogs.count))"))
                .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(StudioStyle.muted)
                .padding(.horizontal, 14).padding(.vertical, 10)
            Line()
            if allLogs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath").font(.title2).foregroundStyle(StudioStyle.faint)
                    Text(L("暂无放映记录", "No show logs yet")).font(.system(size: 12.5)).foregroundStyle(StudioStyle.muted)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(allLogs) { log in
                            let selected = selectedLog?.id == log.id
                            Button {
                                selectedID = log.id
                                pageFilter = nil
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(log.title).font(.system(size: 12.5, weight: selected ? .semibold : .medium)).lineLimit(1)
                                        Spacer()
                                        if log.silent {
                                            Text(L("静音", "Muted"))
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .padding(.horizontal, 5).padding(.vertical, 1)
                                                .background(StudioStyle.amber.opacity(0.18), in: Capsule())
                                                .foregroundStyle(StudioStyle.amber)
                                        }
                                    }
                                    Text(formatDate(log.startDate)).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(StudioStyle.muted)
                                    Text(L("\(log.judgments.count) 条判定 · 接收 \(log.accepted)",
                                           "\(log.judgments.count) judgments · \(log.accepted) inputs"))
                                        .font(.system(size: 10.5)).foregroundStyle(StudioStyle.faint)
                                }
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(selected ? StudioStyle.accent.opacity(0.14) : .clear,
                                            in: RoundedRectangle(cornerRadius: 6))
                            }.buttonStyle(.plain)
                        }
                    }.padding(8)
                }
            }
        }.background(StudioStyle.panel)
    }

    @ViewBuilder
    private var detailPane: some View {
        if let log = selectedLog {
            let pagesWithSamples = Array(Set(log.judgments.map(\.page))).sorted()
            let summary = PostShowAnalytics.analyze(log, pageFilter: pageFilter, playerFilter: playerFilter)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    headerCard(log: log, pages: pagesWithSamples)
                    diagnosisCard(summary.diagnosis)
                    kpiRow(summary)
                    scatterCard(log: log, summary: summary)
                    playerBreakdown(summary)
                    if !summary.problemBars.isEmpty {
                        problemBarStrip(log: log, locations: PostShowAnalytics.problemLocations(summary.samples))
                    }
                }.padding(18)
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "chart.xyaxis.line").font(.largeTitle).foregroundStyle(StudioStyle.faint)
                Text(L("完成一次「演出」放映后，将在此生成复盘分析。", "Run a Show session to generate post-show analytics here."))
                    .foregroundStyle(StudioStyle.muted)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func headerCard(log: PerformanceLog, pages: [Int]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(log.title).font(.system(size: 16, weight: .semibold))
                    Text("\(formatDate(log.startDate)) · " + (log.silent ? L("无声排练", "Silent Rehearsal") : L("有声放映", "Audio Enabled")))
                        .font(.system(size: 11.5)).foregroundStyle(StudioStyle.muted)
                }
                Spacer()
                if pages.count > 1 {
                    Picker(L("页面", "Slide"), selection: $pageFilter) {
                        Text(L("全部页面", "All Slides")).tag(Int?.none)
                        ForEach(pages, id: \.self) { idx in
                            let title = log.pageTitles.indices.contains(idx) ? log.pageTitles[idx] : L("第 \(idx + 1) 页", "Slide \(idx + 1)")
                            Text("\(idx + 1). \(title)").tag(Optional(idx))
                        }
                    }.frame(width: 190)
                }
                Picker(L("玩家", "Player"), selection: $playerFilter) {
                    Text(L("全部", "All")).tag(Int?.none)
                    Text("A").tag(Optional(0))
                    Text("B").tag(Optional(1))
                    Text("C").tag(Optional(2))
                }.pickerStyle(.segmented).frame(width: 170)
            }
            Text(L("时钟间隔：", "Frame intervals: ") + log.effectiveIntervals.summary)
                .font(.system(size: 11)).foregroundStyle(StudioStyle.faint)
        }
    }

    private func diagnosisCard(_ diagnosis: PostShowAnalytics.Diagnosis) -> some View {
        let color: Color = diagnosis.severity == .good ? Color(hex: "#22C55E")
            : diagnosis.severity == .caution ? StudioStyle.amber : StudioStyle.muted
        let icon = diagnosis.severity == .good ? "checkmark.seal.fill"
            : diagnosis.severity == .caution ? "exclamationmark.triangle.fill" : "info.circle"
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(color).font(.system(size: 16))
            VStack(alignment: .leading, spacing: 3) {
                Text(diagnosis.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
                Text(diagnosis.detail).font(.system(size: 12)).foregroundStyle(StudioStyle.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(12)
        .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(color.opacity(0.35)))
    }

    private func kpiRow(_ summary: PostShowAnalytics.Summary) -> some View {
        HStack(spacing: 10) {
            kpi(L("正确率", "Accuracy"), summary.accuracy.map { String(format: "%.1f%%", $0 * 100) } ?? "—")
            kpi(L("命中 / 漏拍 / 错多", "Hit / Miss / Extra"), "\(summary.hits) / \(summary.misses) / \(summary.extras)")
            kpi(L("中位偏差", "Median Bias"), summary.medianErrorMS.map { String(format: "%+.1f ms", $0) } ?? "—")
            kpi(L("抖动 σ", "Jitter σ"), summary.jitterMS.map { String(format: "±%.1f ms", $0) } ?? "—")
        }
    }

    private func kpi(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10.5)).foregroundStyle(StudioStyle.muted)
            Text(value).font(.system(size: 15, weight: .semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(StudioStyle.panel, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(StudioStyle.line))
    }

    private func scatterCard(log: PerformanceLog, summary: PostShowAnalytics.Summary) -> some View {
        let hitSamples = summary.samples.filter { $0.errorMS != nil }
        let maxBar = max(1, hitSamples.compactMap(\.bar).max() ?? 1)
        let maxTime = max(1.0, hitSamples.map(\.pageTime).max() ?? 1.0)
        let useBars = !hitSamples.isEmpty && hitSamples.allSatisfy { $0.bar != nil }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(useBars ? L("正式谱面小节 × 拍掌误差（ms）", "Score Bar vs. Timing Error (ms)")
                             : L("时间 × 拍掌误差散点图（ms）", "Time vs. Timing Error (ms)"))
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                HStack(spacing: 10) {
                    legendDot("A", Self.playerColors[0])
                    legendDot("B", Self.playerColors[1])
                    legendDot("C", Self.playerColors[2])
                }
            }
            if useBars, let sample = hitSamples.first, let score = sample.bar, let track = sample.trackBar {
                Text(L("首次命中 · 第 \(sample.page + 1) 页 · 正式第 \(score) 小节 · 原曲第 \(track) 小节",
                       "First hit · Slide \(sample.page + 1) · Score bar \(score) · Track bar \(track)"))
                    .font(.system(size: 10.5)).foregroundStyle(StudioStyle.faint)
            }
            if hitSamples.isEmpty {
                Text(L("本场无带误差毫秒值的命中数据。", "No hit samples with timing error in this session."))
                    .font(.system(size: 12)).foregroundStyle(StudioStyle.muted)
                    .frame(maxWidth: .infinity, minHeight: 160)
                    .background(StudioStyle.surface, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(StudioStyle.line))
            } else {
                GeometryReader { geo in
                    let size = geo.size
                    let padX: CGFloat = 38
                    let padY: CGFloat = 18
                    let plotW = max(1, size.width - padX - 12)
                    let plotH = max(1, size.height - padY * 2)
                    let midY = padY + plotH / 2
                    ZStack(alignment: .topLeading) {
                        Canvas { ctx, _ in
                            // ±45ms & ±90ms guides
                            for ms in [-90.0, -45.0, 0.0, 45.0, 90.0] {
                                let y = midY - CGFloat(ms / 150.0) * (plotH / 2)
                                let path = Path { p in
                                    p.move(to: CGPoint(x: padX, y: y))
                                    p.addLine(to: CGPoint(x: padX + plotW, y: y))
                                }
                                let isZero = ms == 0
                                ctx.stroke(path,
                                           with: .color(isZero ? StudioStyle.accent.opacity(0.6) : StudioStyle.line.opacity(0.7)),
                                           style: StrokeStyle(lineWidth: isZero ? 1.2 : 0.8, dash: isZero ? [] : [3, 3]))
                                ctx.draw(Text(String(format: "%+.0f", ms)).font(.system(size: 9).monospacedDigit()).foregroundStyle(StudioStyle.faint),
                                         at: CGPoint(x: 18, y: y), anchor: .center)
                            }
                            for sample in hitSamples {
                                guard let err = sample.errorMS else { continue }
                                let ratio: Double = useBars
                                    ? Double((sample.bar ?? 1) - 1) / Double(max(1, maxBar - 1))
                                    : sample.pageTime / maxTime
                                let x = padX + CGFloat(max(0, min(1, ratio))) * plotW
                                let clampedErr = max(-150.0, min(150.0, err))
                                let y = midY - CGFloat(clampedErr / 150.0) * (plotH / 2)
                                let color = Self.playerColors.indices.contains(sample.player)
                                    ? Self.playerColors[sample.player] : StudioStyle.accent
                                ctx.fill(Path(ellipseIn: CGRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7)),
                                         with: .color(color.opacity(0.85)))
                            }
                        }
                    }
                }
                .frame(height: 196)
                .background(StudioStyle.surface, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(StudioStyle.line))
            }
        }
    }

    private func legendDot(_ label: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).font(.system(size: 11)).foregroundStyle(StudioStyle.muted)
        }
    }

    private func playerBreakdown(_ summary: PostShowAnalytics.Summary) -> some View {
        HStack(spacing: 10) {
            ForEach(summary.playerStats) { stat in
                let label = DeviceSnapshot.playerName(stat.id)
                let color = Self.playerColors[stat.id]
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Circle().fill(color).frame(width: 8, height: 8)
                        Text(L("玩家 \(label)", "Player \(label)")).font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Text(stat.accuracy.map { String(format: "%.0f%%", $0 * 100) } ?? "—")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    }
                    Text(L("命中 \(stat.hits) · 漏 \(stat.misses) · 错多 \(stat.extras)",
                           "H \(stat.hits) · M \(stat.misses) · E \(stat.extras)"))
                        .font(.system(size: 10.5)).foregroundStyle(StudioStyle.muted)
                    Text(stat.medianErrorMS.map { String(format: L("中位 %+.1f ms", "Median %+.1f ms"), $0) } ?? L("无命中样本", "No hits"))
                        .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(StudioStyle.faint)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(StudioStyle.panel, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(StudioStyle.line))
            }
        }
    }

    private func problemBarStrip(log: PerformanceLog, locations: [PostShowAnalytics.ProblemLocation]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("问题正式谱面小节（点击打开对应声部）", "Problem Score Bars (Open Player Part)"))
                .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(StudioStyle.muted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(locations) { location in
                        Button(L("第 \(location.page + 1) 页 · 谱面 \(location.bar) · \(DeviceSnapshot.playerName(location.player))",
                                 "Slide \(location.page + 1) · Score \(location.bar) · \(DeviceSnapshot.playerName(location.player))")) {
                            if let page = log.currentPageIndex(for: location.page, in: model.project) {
                                model.openReplayScore(pageIndex: page, bar: location.bar, player: location.player)
                            }
                        }.buttonStyle(StudioButtonStyle(compact: true))
                         .disabled(log.currentPageIndex(for: location.page, in: model.project) == nil)
                    }
                }
            }
        }
    }

    private func formatDate(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return fmt.string(from: date)
    }
}
