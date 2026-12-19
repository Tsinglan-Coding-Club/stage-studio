import AppKit
import SwiftUI

/// 记录主时钟采样间隔，不用 SwiftUI body 的重绘次数冒充物理显示刷新率。
final class ShowStatistics {
    struct Sample: Equatable {
        var hz: Double
        var p95: Double
        var peak: Double
        var slow: Int
        var count: Int
    }
    private var previous: Double?
    private var window = [(end: Double, seconds: Double)]()
    private(set) var revision = 0
    func tick(_ now: Double) {
        guard now.isFinite else { return }
        defer { previous = now }
        guard let before = previous, now > before else { return }
        if now - before > 5 { window.removeAll(keepingCapacity: true) }
        window.append((now, now - before))
        if let first = window.first, first.end <= now - 5 {
            window.removeFirst(window.prefix { $0.end <= now - 5 }.count)
        }
        if window.count > 600 { window.removeFirst(window.count - 600) }
        revision &+= 1
    }
    func breakSample() {
        previous = nil; window.removeAll(keepingCapacity: true); revision &+= 1
    }
    var hertz: Double? {
        guard !window.isEmpty else { return nil }
        return Double(window.count) / window.reduce(0.0) { $0 + $1.seconds }
    }
    var sample: Sample? {
        guard let hz = hertz else { return nil }
        let sorted = window.map { $0.seconds * 1000 }.sorted()
        return Sample(hz: hz, p95: sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1],
                      peak: sorted.last ?? 0, slow: sorted.filter { $0 > 50.000001 }.count, count: sorted.count)
    }
    var values: [Double] { window.suffix(240).map { $0.seconds * 1000 } }
}

/// 两种倒计时均只供控制台查看。开演前可暂停节目，把开场倒数留在单调时钟上。
struct ShowCountdown {
    enum Clock: String, Hashable {
        case show, preshow
        var title: String { self == .show ? L("演出剩余", "Show time") : L("开演倒数", "Until curtain") }
    }
    private(set) var deadline: Double?
    private(set) var clock: Clock = .show
    init(duration: Double? = nil) {
        if let duration, duration.isFinite, duration > 0 { deadline = min(86400, duration) }
    }
    func remaining(at elapsed: Double, now: Double = ProcessInfo.processInfo.systemUptime) -> Double? {
        let origin = clock == .show ? elapsed : now
        guard origin.isFinite else { return nil }
        return deadline.map { $0 - max(0, origin) }
    }
    mutating func set(seconds: Double, elapsed: Double, clock: Clock = .show, now: Double = ProcessInfo.processInfo.systemUptime) {
        let origin = clock == .show ? elapsed : now
        guard seconds.isFinite, (1...86400).contains(seconds), origin.isFinite else { return }
        self.clock = clock
        deadline = max(0, origin) + seconds
    }
    mutating func resetElapsed(from elapsed: Double) {
        if clock == .show { deadline = remaining(at: elapsed) }
    }
    mutating func clear() { deadline = nil; clock = .show }
    func label(at elapsed: Double, now: Double = ProcessInfo.processInfo.systemUptime) -> String {
        guard let remaining = remaining(at: elapsed, now: now) else { return PresenterTimer.text(elapsed) }
        let length = remaining > 0 ? ceil(remaining) : floor(-remaining)
        return (remaining < 0 ? "+" : "") + PresenterTimer.text(length)
    }
}

struct CountdownPanel: View {
    @ObservedObject var player: ShowPlayer
    @Binding var countdown: ShowCountdown
    let timer: PresenterTimer
    @State private var selected = ShowCountdown.Clock.show
    @State private var minutes = 5
    @State private var seconds = 0
    @Environment(\.dismiss) private var dismiss
    private var duration: Double { Double(minutes) * 60 + Double(seconds) }
    private func apply(_ duration: Double) {
        let now = ProcessInfo.processInfo.systemUptime
        countdown.set(seconds: duration, elapsed: timer.read(at: now), clock: selected, now: now)
        player.record(selected == .show ? "演出倒计时" : "开演倒数", PresenterTimer.text(duration))
        dismiss()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("演出倒计时", "Show Countdown")).font(.headline)
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let now = ProcessInfo.processInfo.systemUptime
                let elapsed = timer.read(at: now)
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text(L("放映用时", "Elapsed"))
                        Spacer()
                        Text(PresenterTimer.text(elapsed)).monospacedDigit()
                    }.foregroundStyle(PresenterStyle.secondary)
                    if let left = countdown.remaining(at: elapsed, now: now) {
                        Text(countdown.clock.title + (left < 0 ? L(" · 已超时", " · Overtime") : ""))
                            .foregroundStyle(PresenterStyle.secondary)
                        Text(countdown.label(at: elapsed, now: now)).font(.system(size: 31, weight: .medium).monospacedDigit())
                            .foregroundStyle(left < 0 ? PresenterStyle.alert : left <= 30 ? PresenterStyle.caution : .white)
                    }
                }
            }
            PresenterStyle.rule
            Picker(L("计时方式", "Timer mode"), selection: $selected) {
                Text(ShowCountdown.Clock.show.title).tag(ShowCountdown.Clock.show)
                Text(ShowCountdown.Clock.preshow.title).tag(ShowCountdown.Clock.preshow)
            }.labelsHidden().pickerStyle(.segmented)
            HStack(spacing: 8) {
                ForEach([1, 5, 15, 30], id: \.self) { m in
                    Button(L("\(m) 分钟", "\(m) min")) { apply(Double(m) * 60) }
                }
            }
            HStack(spacing: 6) {
                TextField("", value: $minutes, format: .number.grouping(.never))
                    .frame(width: 52).accessibilityLabel(L("分钟", "Minutes"))
                Stepper("", value: $minutes, in: 0...1440).labelsHidden()
                Text(L("分", "min"))
                TextField("", value: $seconds, format: .number).frame(width: 38)
                    .accessibilityLabel(L("秒", "Seconds"))
                Stepper("", value: $seconds, in: 0...59).labelsHidden()
                Text(L("秒", "s"))
                Spacer()
                Button(L("开始", "Start")) { apply(duration) }
                    .disabled(!(0...1440).contains(minutes) || !(0...59).contains(seconds) || !(1...86400).contains(duration))
                    .buttonStyle(.borderedProminent)
            }
            Text(selected == .show
                 ? L("暂停演出时停止计时。到时只在操作台显示超时，不翻页、不发声。",
                     "This timer pauses with the show. Overtime appears on the console only. No sound or slide change.")
                 : L("暂停演出时仍倒数。到时只在操作台显示超时，需手动开演。",
                     "Keeps counting while paused. The console shows overtime at zero. Start the show manually."))
                .font(.callout).foregroundStyle(PresenterStyle.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(L("关闭倒计时", "Clear Timer")) { countdown.clear(); player.record("清除倒计时"); dismiss() }
                    .disabled(countdown.deadline == nil)
                Spacer()
                Button(L("完成", "Done")) { dismiss() }
            }
        }.padding(18).frame(width: 354)
            .background(PresenterStyle.rail).tint(PresenterStyle.blue).environment(\.colorScheme, .dark)
            .onAppear { selected = countdown.clock }
    }
}

struct PerformancePanel: View {
    @ObservedObject var player: ShowPlayer
    let model: EditorStore
    private func row(_ title: String, _ content: String, warning: Bool = false) -> some View {
        HStack(spacing: 12) {
            Text(title).foregroundStyle(PresenterStyle.secondary)
            Spacer()
            Text(content).monospacedDigit().foregroundStyle(warning ? PresenterStyle.caution : .white)
        }
    }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let sample = player.statistics.sample
            let values = player.statistics.values
            let output = player.outputMeter
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L("性能监视", "Performance Monitor")).font(.headline)
                    Spacer()
                    Text(L("最近 5 秒", "Last 5 s")).foregroundStyle(PresenterStyle.secondary)
                }
                Canvas { c, size in
                    let base = size.height - 2
                    let grid = 50.0
                    var guide = Path()
                    guide.move(to: CGPoint(x: 0, y: base / 2))
                    guide.addLine(to: CGPoint(x: size.width, y: base / 2))
                    c.stroke(guide, with: .color(PresenterStyle.caution.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [4,4]))
                    for (i, ms) in values.enumerated() {
                        let x = size.width * CGFloat(240 - values.count + i) / 240
                        let y = max(0, base * (1 - ms / (grid * 2)))
                        c.fill(Path(CGRect(x: x, y: y, width: size.width / 240, height: max(1, base - y))),
                               with: .color(ms > grid ? PresenterStyle.caution : PresenterStyle.blue))
                    }
                }.frame(height: 64).background(.black.opacity(0.38), in: RoundedRectangle(cornerRadius: 5))
                row(L("放映时钟", "Playback updates"), sample.map { String(format: "%.1f Hz", $0.hz) } ?? "—")
                row(L("间隔  P95 / 峰值", "Interval  P95 / peak"), sample.map { String(format:"%.1f / %.1f ms", $0.p95, $0.peak) } ?? "—")
                row(L("超过 50 毫秒", "Above 50 ms"), sample.map { "\($0.slow) / \($0.count)" } ?? "—", warning: (sample?.slow ?? 0) > 0)
                PresenterStyle.rule
                let state = ProgramComparison(model: model, player: player)
                row(L("输出状态", "Output"), state.label, warning: state.pending)
                row(L("合成尺寸", "Render size"), output.size.map { "\(Int($0.width)) × \(Int($0.height))" } ?? "—")
                row(L("合成与提交", "Render and submit"), output.lagMS.map { String(format: "%.2f ms", $0) } ?? "—")
                row(L("提交 / 失败", "Submitted / failed"), "\(output.uploads) / \(output.failedUploads)", warning: output.failedUploads > 0)
                if let log = player.log {
                    row(L("输入接收 / 拒绝", "Input accepted / rejected"), "\(log.accepted) / \(log.rejected)", warning: log.rejected > 0)
                    row(L("日志省略", "Log entries omitted"), "\(log.skipped)", warning: log.skipped > 0)
                }
                row(L("音频设备报告延时", "Reported audio latency"),
                    player.silent || player.latency <= 0 ? "—" : String(format: "%.1f ms", player.latency * 1000))
                Text(L("时钟图显示最近 240 个间隔，虚线为 50 毫秒。静帧按需提交。此处不测量投影掉帧或演员返听延时。",
                       "The chart shows up to 240 intervals. The dashed line marks 50 ms. Static frames are reused. Projector drops and monitor latency require on-site measurement."))
                    .font(.caption).foregroundStyle(PresenterStyle.secondary).fixedSize(horizontal: false, vertical: true)
            }.font(.system(size: 13)).padding(18).frame(width: 358)
                .background(PresenterStyle.rail)
        }.environment(\.colorScheme, .dark)
    }
}
