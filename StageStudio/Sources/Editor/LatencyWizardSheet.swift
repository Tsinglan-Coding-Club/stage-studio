import AppKit
import SwiftUI

/// 基于 MAD 离群值剔除的 100 BPM 硬件延迟估算器，纯函数便于单元测试。
struct HardwareLatencyEstimator {
    static let bpm: Double = 100.0
    static let beatIntervalSeconds: Double = 60.0 / bpm
    static let targetTaps: Int = 16

    struct Estimate: Equatable {
        var medianMS: Double
        var madMS: Double
        var jitterMS: Double
        var keptOffsetsMS: [Double]
        var droppedCount: Int
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count % 2 == 1 { return sorted[mid] }
        return (sorted[mid - 1] + sorted[mid]) / 2.0
    }

    static func estimate(offsetsMS: [Double]) -> Estimate? {
        let valid = offsetsMS.filter { $0.isFinite && abs($0) <= 500 }
        guard valid.count >= 4, let initialMedian = median(valid) else { return nil }
        let deviations = valid.map { abs($0 - initialMedian) }
        let rawMAD = median(deviations) ?? 0
        let robustSigma = 1.4826 * rawMAD
        let threshold = max(25.0, 2.5 * robustSigma)
        let kept = valid.filter { abs($0 - initialMedian) <= threshold }
        guard !kept.isEmpty, let finalMedian = median(kept) else { return nil }
        let finalDeviations = kept.map { abs($0 - finalMedian) }
        let finalMAD = median(finalDeviations) ?? 0
        let finalJitter = 1.4826 * finalMAD
        return Estimate(
            medianMS: finalMedian,
            madMS: finalMAD,
            jitterMS: finalJitter,
            keptOffsetsMS: kept,
            droppedCount: valid.count - kept.count
        )
    }
}

/// 16 拍声光同步硬件延迟测量向导。仅写入本机声卡补偿，不修改工程谱面的 inputOffsetMS。
struct LatencyWizardSheet: View {
    @ObservedObject var model: EditorStore
    let targetProfile: AudioDeviceProfile?
    let onApply: (Double) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var running = false
    @State private var startTime: Double = 0
    @State private var lastBeatIndex: Int = -1
    @State private var pulseActive = false
    @State private var offsetsMS: [Double] = []
    @State private var lastTapMS: Double?
    @State private var tickTimer: Timer?
    @State private var keyMonitor: Any?
    @State private var savedOnPress: ((Int, Double) -> Void)?
    @State private var capturedInput = false
    @State private var playClick = true
    @State private var tester = AudioOutputTester()
    @State private var measurementError: String?
    @State private var recordedBeats: Set<Int> = []
    private let scheduledBeats = 64

    private var estimate: HardwareLatencyEstimator.Estimate? {
        HardwareLatencyEstimator.estimate(offsetsMS: offsetsMS)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("声卡延迟测量向导", "Latency Calibration Wizard")).font(.system(size: 17, weight: .semibold))
                    Text(L("100 BPM · \(HardwareLatencyEstimator.targetTaps) 拍稳健中位数估算 · 仅写入本机声卡补偿",
                           "100 BPM · \(HardwareLatencyEstimator.targetTaps)-tap robust median · Updates local device offset only"))
                        .font(.system(size: 11.5)).foregroundStyle(StudioStyle.muted)
                }
                Spacer()
                if let name = targetProfile?.name {
                    Label(name, systemImage: "speaker.wave.2")
                        .font(.system(size: 11.5)).foregroundStyle(StudioStyle.muted)
                        .lineLimit(1).truncationMode(.middle)
                }
            }.padding(.horizontal, 22).frame(height: 58)
            Line()
            VStack(spacing: 16) {
                metronomeCard
                tapChart
                resultCard
                Text(measurementError ?? L("测量相对音频引擎预调度拍点的跟拍偏差，包含声卡／返听、人的跟拍和输入传输；不是纯硬件延迟。光圈仅供参考。",
                    "Measures tapping offset from pre-scheduled audio beats, including output/monitoring, human timing and input transport; not isolated hardware latency. The pulse is only a visual guide."))
                    .font(.system(size: 11)).foregroundStyle(measurementError == nil ? StudioStyle.muted : StudioStyle.amber)
            }.padding(22)
            Line()
            HStack(spacing: 10) {
                Toggle(L("节拍提示音", "Play Click"), isOn: $playClick)
                    .toggleStyle(.checkbox)
                    .disabled(model.silent || running)
                Spacer()
                Button(L("取消", "Cancel")) { stop(); dismiss() }.buttonStyle(StudioButtonStyle())
                if running {
                    Button(L("停止", "Stop")) { stop() }.buttonStyle(StudioButtonStyle())
                } else {
                    Button(offsetsMS.isEmpty ? L("开始测量", "Start") : L("重新测量", "Restart")) { start() }
                        .buttonStyle(StudioButtonStyle(primary: offsetsMS.count < 4))
                }
                Button(L("应用到本机声卡", "Apply to Device")) {
                    if let est = estimate {
                        let clamped = max(LocalInputCalibration.range.lowerBound,
                                          min(LocalInputCalibration.range.upperBound, (est.medianMS * 10).rounded() / 10))
                        onApply(clamped)
                    }
                    stop()
                    dismiss()
                }
                .buttonStyle(StudioButtonStyle(primary: estimate != nil && !running))
                .disabled(estimate == nil || running || measurementError != nil || !playClick || model.silent)
            }.padding(.horizontal, 22).frame(height: 56).background(StudioStyle.panel)
        }
        .studioSheetSize(width: 560, height: 570)
        .onDisappear { stop() }
    }

    private var metronomeCard: some View {
        HStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(pulseActive ? StudioStyle.accent.opacity(0.26) : StudioStyle.field)
                    .frame(width: 82, height: 82)
                    .scaleEffect(pulseActive ? 1.12 : 1.0)
                    .animation(.easeOut(duration: 0.14), value: pulseActive)
                Circle()
                    .strokeBorder(pulseActive ? StudioStyle.accent : StudioStyle.line, lineWidth: pulseActive ? 3 : 1.5)
                    .frame(width: 68, height: 68)
                VStack(spacing: 2) {
                    Text("\(offsetsMS.count)/\(HardwareLatencyEstimator.targetTaps)")
                        .font(.system(size: 18, weight: .bold).monospacedDigit())
                    Text(L("已采集", "Taps")).font(.system(size: 10.5)).foregroundStyle(StudioStyle.muted)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(running
                     ? L("跟随提示光圈和拍点，用手套／手柄或空格 / J 敲击 16 下。", "Tap with your glove, controller, or Space / J on each beat for 16 taps.")
                     : L("点击「开始测量」，待节奏稳定后跟随 100 BPM 拍点敲击。", "Click Start, settle into the 100 BPM pulse, then tap along."))
                    .font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button {
                        recordTap(at: ProcessInfo.processInfo.systemUptime)
                    } label: {
                        Label(L("点此试拍 (空格)", "Tap Here (Space)"), systemImage: "hand.tap.fill")
                    }
                    .buttonStyle(StudioButtonStyle(compact: true))
                    .disabled(!running)
                    if let lastTapMS {
                        Text(String(format: L("本次 %+.1f ms", "Last %+.1f ms"), lastTapMS))
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(abs(lastTapMS) > 80 ? StudioStyle.amber : StudioStyle.muted)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(StudioStyle.panel, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(StudioStyle.line))
    }

    private var tapChart: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("各拍偏差分布（-250 至 +250 ms）", "Per-Tap Offset Distribution (-250 to +250 ms)"))
                    .font(.system(size: 11.5, weight: .medium)).foregroundStyle(StudioStyle.muted)
                Spacer()
                if let est = estimate, est.droppedCount > 0 {
                    Text(L("已剔除 \(est.droppedCount) 个离群点", "\(est.droppedCount) outlier(s) excluded"))
                        .font(.system(size: 11)).foregroundStyle(StudioStyle.amber)
                }
            }
            Canvas { ctx, size in
                let midY = size.height / 2
                let zeroLine = Path { p in
                    p.move(to: CGPoint(x: 0, y: midY))
                    p.addLine(to: CGPoint(x: size.width, y: midY))
                }
                ctx.stroke(zeroLine, with: .color(StudioStyle.line), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                if let est = estimate {
                    let medY = midY - CGFloat(max(-250, min(250, est.medianMS)) / 250.0) * (size.height * 0.44)
                    let medPath = Path { p in
                        p.move(to: CGPoint(x: 0, y: medY))
                        p.addLine(to: CGPoint(x: size.width, y: medY))
                    }
                    ctx.stroke(medPath, with: .color(StudioStyle.accent), lineWidth: 1.5)
                }

                let count = max(HardwareLatencyEstimator.targetTaps, offsetsMS.count)
                let keptSet = estimate?.keptOffsetsMS ?? []
                for (i, ms) in offsetsMS.enumerated() {
                    let x = size.width * CGFloat(i + 1) / CGFloat(count + 1)
                    let clamped = max(-250.0, min(250.0, ms))
                    let y = midY - CGFloat(clamped / 250.0) * (size.height * 0.44)
                    let isKept = estimate == nil || keptSet.contains(where: { abs($0 - ms) < 1e-6 })
                    let color = isKept ? StudioStyle.accent : StudioStyle.amber
                    let rect = CGRect(x: x - 4.5, y: y - 4.5, width: 9, height: 9)
                    ctx.fill(Path(ellipseIn: rect), with: .color(color.opacity(isKept ? 0.9 : 0.45)))
                }
            }
            .frame(height: 112)
            .background(StudioStyle.surface, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioStyle.line))
        }
    }

    private var resultCard: some View {
        HStack(spacing: 16) {
            stat(L("估算补偿", "Median Offset"),
                 estimate.map { String(format: "%+.1f ms", $0.medianMS) } ?? "—",
                 highlight: estimate != nil)
            stat(L("稳健抖动", "Jitter (σ)"),
                 estimate.map { String(format: "±%.1f ms", $0.jitterMS) } ?? "—")
            stat(L("有效样本", "Valid Taps"),
                 estimate.map { "\($0.keptOffsetsMS.count)/\(offsetsMS.count)" } ?? "\(offsetsMS.count)")
        }
    }

    private func stat(_ title: String, _ value: String, highlight: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11)).foregroundStyle(StudioStyle.muted)
            Text(value).font(.system(size: 18, weight: .semibold).monospacedDigit())
                .foregroundStyle(highlight ? StudioStyle.accent : StudioStyle.white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(StudioStyle.panel, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(StudioStyle.line))
    }

    private func start() {
        stop()
        offsetsMS.removeAll()
        lastTapMS = nil
        lastBeatIndex = -1
        measurementError = nil
        recordedBeats.removeAll()
        guard playClick, !model.silent else {
            measurementError = L("请开启声音和节拍提示音后测量。", "Enable audio and Play Click before measuring.")
            return
        }
        do {
            startTime = try tester.scheduleCalibration(preferredUID: targetProfile?.uid ?? model.preferredAudioUID,
                interval: HardwareLatencyEstimator.beatIntervalSeconds, beats: scheduledBeats)
        } catch {
            measurementError = error.localizedDescription
            return
        }
        running = true

        if let hub = model.hub {
            capturedInput = true
            savedOnPress = hub.onPress
            hub.onPress = { _, stamp in
                recordTap(at: stamp)
            }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.isARepeat { return nil }
            let code = event.keyCode
            if code == 49 || code == 38 || code == 40 || code == 37 || code == 0 { // Space / J / K / L / A
                recordTap(at: event.timestamp)
                return nil
            }
            return event
        }
        let timer = Timer(timeInterval: 0.01, repeats: true) { _ in
            tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func stop() {
        running = false
        tickTimer?.invalidate()
        tickTimer = nil
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if capturedInput {
            model.hub?.onPress = savedOnPress
            capturedInput = false
            savedOnPress = nil
        }
        tester.stop()
        pulseActive = false
    }

    private func tick() {
        guard running else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - startTime
        guard elapsed >= 0 else { return }
        let beat = Int(floor(elapsed / HardwareLatencyEstimator.beatIntervalSeconds))
        guard beat < scheduledBeats else { stop(); return }
        if beat > lastBeatIndex {
            lastBeatIndex = beat
            pulseActive = true

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                if running { pulseActive = false }
            }
        }
    }

    private func recordTap(at stamp: Double) {
        guard running, stamp.isFinite else { return }
        let elapsed = stamp - startTime
        let interval = HardwareLatencyEstimator.beatIntervalSeconds
        guard elapsed >= -interval * 0.45 else { return }
        let beatIndex = Int(round(elapsed / interval))
        guard beatIndex >= 0, beatIndex < scheduledBeats, !recordedBeats.contains(beatIndex) else { return }
        let nearestBeat = Double(beatIndex) * interval
        let offsetMS = (elapsed - nearestBeat) * 1000.0
        guard abs(offsetMS) <= 290 else { return }
        recordedBeats.insert(beatIndex)
        offsetsMS.append(offsetMS)
        lastTapMS = offsetMS
        if offsetsMS.count >= HardwareLatencyEstimator.targetTaps {
            stop()
        }
    }
}
