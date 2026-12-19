import AVFoundation
import SwiftUI

/// A self-contained sheet. Nothing outside the sheet changes until the author confirms.
@MainActor struct BeatAnalysisPanel: View {
    let url: URL
    var trackName: String? = nil
    let apply: (Double, Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = BeatAnalysisSession()
    @StateObject private var audio = BeatAudition()
    @State private var selection = 0
    @State private var tempo = ""
    @State private var firstBeat = ""
    @State private var viewport = 0.0
    @State private var seconds = 8.0
    @State private var click = true
    @State private var verified = false

    private var trackTitle: String {
        let name = trackName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? url.lastPathComponent : name
    }

    private var candidate: BeatAnalysisResult.Candidate? {
        guard let result = session.result, result.candidates.indices.contains(selection) else { return nil }
        return result.candidates[selection]
    }

    private var grid: AnalyzedBeatGrid? {
        guard let result = session.result, candidate != nil,
              let bpm = number(tempo), let beat = number(firstBeat) else { return nil }
        return AnalyzedBeatGrid(bpm: bpm, firstBeat: beat, duration: result.analyzedDuration)
    }

    private var needsReview: Bool { (candidate?.confidence ?? 0) < 0.55 }
    private var canApply: Bool { grid != nil && (!needsReview || verified) }
    private var visibleRange: Range<Double> {
        let duration = session.result?.analyzedDuration ?? 0
        let start = max(0, min(viewport, duration - seconds))
        return start..<min(duration, start + seconds)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "waveform.badge.magnifyingglass").foregroundStyle(StudioStyle.accent).font(.title2)
                Text(L("自动节拍分析", "Beat Analysis")).font(.system(size: 17, weight: .semibold)).fixedSize()
                Text(trackTitle).lineLimit(1).truncationMode(.middle).foregroundStyle(StudioStyle.muted).help(trackTitle)
                Spacer()
                if let result = session.result {
                    Text(studioTime(result.duration)).monospacedDigit().foregroundStyle(StudioStyle.muted)
                }
            }.padding(.horizontal, 22).frame(height: 52).background(StudioStyle.panel)
            Line()
            if let result = session.result {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let issue = result.issue {
                            unavailable(issue)
                        } else if let candidate {
                            candidates(result, selected: candidate)
                            adjustments
                        }
                        waveform(result)
                        if let candidate {
                            Text(L("只估算固定速度（45–220 BPM）。首拍取最早匹配的起音，可能是弱起。请核对小节第一拍和曲尾对齐情况。", "Estimates one steady tempo (45–220 BPM). The first matched attack can be a pickup. Check the downbeat and alignment near the end."))
                                .studioText()
                            if candidate.confidence < 0.55 {
                                Toggle(L("估计可信度较低，我已核对速度与首拍", "Low confidence. I have checked the tempo and first beat."), isOn: $verified)
                                    .foregroundStyle(StudioStyle.amber)
                            }
                        }
                        if result.duration - result.analyzedDuration > 0.1 {
                            Text(L("仅分析文件开头 \(studioTime(result.analyzedDuration))，请另外核对之后的音乐。", "Analysis covers the first \(studioTime(result.analyzedDuration)) only. Check the rest of the track separately."))
                                .font(.callout).foregroundStyle(StudioStyle.amber)
                        }
                    }.padding(.horizontal, 22).padding(.vertical, 16)
                }
            } else {
                loading
            }
            Line()
            footer
        }
        .studioSheetSize(width: 882, height: 590).studioPanel()
        .onAppear { session.load(url) }
        .onChange(of: url) { _, next in
            audio.stop()
            viewport = 0
            session.load(next)
        }
        .onChange(of: session.completionID) { _, _ in
            if let best = session.result?.recommended { choose(0, best) }
        }
        .onChange(of: grid) { _, _ in audio.stop(); verified = false }
        .onChange(of: visibleRange) { _, _ in audio.stop() }
        .onChange(of: click) { _, _ in audio.stop() }
        .onDisappear { session.cancel(); audio.stop() }
    }

    private var loading: some View {
        VStack(spacing: 13) {
            if let failure = session.failure {
                Image(systemName: "exclamationmark.triangle").font(.title).foregroundStyle(StudioStyle.amber)
                Text(L("无法分析音频", "Couldn’t Analyze Audio")).font(.headline)
                Text(failure == .unsupportedFormat
                     ? L("请选择 8–192 kHz、1–8 声道的音频文件。", "Choose audio with 1–8 channels at 8–192 kHz.")
                     : L("请检查文件是否存在且可读取，或将音频重新导出为 WAV、AIFF、MP3 或 M4A。", "Check that the file is accessible or export it again as WAV, AIFF, MP3 or M4A."))
                    .studioText()
                Button(L("重试", "Retry")) { session.load(url) }.buttonStyle(StudioButtonStyle())
            } else {
                ProgressView(value: session.progress, total: 1) {
                    Text(L("正在本机分析节拍…", "Analyzing beats on this Mac…"))
                }.frame(width: 330)
                Text(L("最多分析开头 3 分钟。不会上传或修改音频。", "Reads up to the first 3 minutes. Audio stays on this Mac and is never modified.")).studioText()
            }
        }.padding(22).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func unavailable(_ issue: BeatAnalysisResult.Issue) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(L("未找到稳定节拍", "No Steady Beat Found"), systemImage: "exclamationmark.triangle")
                .font(.headline).foregroundStyle(StudioStyle.amber)
            Group {
                switch issue {
                case .silent:
                    Text(L("录音静音或电平过低。请检查音轨，或自行输入速度和首拍。", "The track is silent or too quiet. Check the source or enter the tempo and first beat manually."))
                case .tooShort:
                    Text(L("音频不足 4 秒。请选择包含至少 6 个清晰拍点的较长片段。", "The clip is shorter than 4 seconds. Choose a longer recording with at least 6 clear beats."))
                case .irregular:
                    Text(L("起音过少或间隔不稳定。噪声、弱起和变速都可能影响判断。请返回手动校准。", "Too few consistent attacks. Noise, pickups or tempo changes may interfere. Close this panel to set the timing manually."))
                }
            }.studioText()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func candidates(_ result: BeatAnalysisResult, selected: BeatAnalysisResult.Candidate) -> some View {
        let confidence = selected.confidence >= 0.72 ? L("高", "High") : (needsReview ? L("低", "Low") : L("中", "Medium"))
        return HStack(spacing: 8) {
            Text(L("候选速度", "Tempo candidates")).font(.headline)
            ForEach(result.candidates.indices, id: \.self) { index in
                let value = result.candidates[index]
                Button("\(decimal(value.bpm)) BPM") { choose(index, value) }
                    .buttonStyle(StudioButtonStyle(primary: selection == index, compact: true))
                    .accessibilityAddTraits(selection == index ? .isSelected : [])
                    .help(L("载入此候选及首拍 \(decimal(value.firstBeat)) 秒", "Load this tempo and first beat at \(decimal(value.firstBeat)) s"))
            }
            Spacer()
            Text(L("可信度\(confidence) · \(selected.matchedBeats)/\(selected.totalBeats) 拍匹配", "\(confidence) confidence · \(selected.matchedBeats)/\(selected.totalBeats) beats matched"))
                .font(.callout).monospacedDigit().foregroundStyle(needsReview ? StudioStyle.amber : StudioStyle.muted)
                .help(L("按候选网格与原曲起音的吻合程度估计。手动校正不重新评分。", "Based on the candidate grid and detected attacks. Manual changes are not rescored."))
        }.frame(maxWidth: .infinity)
    }

    private var adjustments: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Text(L("速度", "Tempo"))
                field(L("速度 BPM", "Tempo in BPM"), text: $tempo)
                Text("BPM").foregroundStyle(StudioStyle.muted)
                Button("½×") { scale(0.5) }.disabled((grid?.bpm ?? 0) < 2)
                    .help(L("速度减半，保留首拍", "Halve tempo and keep the first beat"))
                Button("2×") { scale(2) }.disabled((grid?.bpm ?? 601) > 300)
                    .help(L("速度加倍，保留首拍", "Double tempo and keep the first beat"))
                Spacer(minLength: 10)
                Text(L("首拍", "First beat"))
                field(L("首拍秒数", "First beat in seconds"), text: $firstBeat)
                Text(L("秒", "s")).foregroundStyle(StudioStyle.muted)
                shiftButton(-1, beat: true)
                shiftButton(-1, beat: false)
                shiftButton(1, beat: false)
                shiftButton(1, beat: true)
            }.buttonStyle(StudioButtonStyle(compact: true))
            if grid == nil {
                Text(L("速度须在 1–600 BPM 之间，首拍须在已分析的音频范围内。", "Enter 1–600 BPM and a first beat within the analyzed audio."))
                    .font(.callout).foregroundStyle(StudioStyle.danger)
            }
        }
    }

    private func field(_ name: String, text: Binding<String>) -> some View {
        TextField(name, text: text).textFieldStyle(FieldStyle()).multilineTextAlignment(.trailing)
            .monospacedDigit().frame(width: 82).accessibilityLabel(name)
    }

    private func shiftButton(_ sign: Double, beat: Bool) -> some View {
        let suffix = beat ? L("1 拍", "1 beat") : "10 ms"
        let title = (sign < 0 ? "−" : "+") + suffix
        let change = sign * (beat ? (grid?.interval ?? 0) : 0.010)
        let next = (((grid?.firstBeat ?? 0) + change) * 1000).rounded() / 1000
        return Button(title) { firstBeat = decimal(next) }
            .disabled(grid == nil || next < 0 || next >= (session.result?.analyzedDuration ?? 0))
            .help(L("移动首拍 \(title)", "Move first beat by \(title)"))
    }

    private func waveform(_ result: BeatAnalysisResult) -> some View {
        let range = visibleRange
        let end = max(0, result.analyzedDuration - seconds)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                Text("\(studioTime(range.lowerBound)) – \(studioTime(range.upperBound))").monospacedDigit().font(.callout)
                Spacer()
                if candidate != nil {
                    Label(L("首拍", "First beat"), systemImage: "arrowtriangle.down.fill").foregroundStyle(StudioStyle.amber)
                    Label { Text(L("后续拍点", "Beats")) } icon: {
                        Rectangle().frame(width: 2, height: 12)
                    }.foregroundStyle(StudioStyle.accent)
                    Button(L("定位首拍", "Find First Beat")) {
                        if let grid { focus(grid.firstBeat) }
                    }.disabled(grid == nil).buttonStyle(StudioButtonStyle(compact: true))
                }
                Picker(L("可见时长", "Visible range"), selection: $seconds) {
                    ForEach([2.0, 4.0, 8.0], id: \.self) { seconds in Text("\(Int(seconds)) s").tag(seconds) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 151)
            }.font(.callout)
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !audio.playing)) { _ in
                AnalysisWaveform(peaks: result.waveform, range: range, grid: grid, cursor: audio.cursor) { time in
                    if candidate != nil { firstBeat = decimal(min(time, result.analyzedDuration - 0.001)) }
                }
            }.frame(height: 144)
            if end > 0 {
                HStack(spacing: 10) {
                    GlyphButton(icon: "chevron.left", hint: L("前一段", "Previous section")) {
                        viewport = max(0, range.lowerBound - seconds)
                    }.disabled(range.lowerBound <= 0)
                    Slider(value: Binding(get: { range.lowerBound }, set: { viewport = $0 }), in: 0...end)
                        .accessibilityLabel(L("可见起点", "Visible start")).accessibilityValue(studioTime(range.lowerBound))
                    GlyphButton(icon: "chevron.right", hint: L("后一段", "Next section")) {
                        viewport = min(end, range.lowerBound + seconds)
                    }.disabled(range.lowerBound >= end)
                }
            }
            HStack(spacing: 15) {
                Button {
                    if audio.active { audio.stop() }
                    else { audio.start(url: url, range: range, grid: click ? grid : nil) }
                } label: {
                    Label(audio.active ? L("停止", "Stop") : L("试听选段", "Play Section"), systemImage: audio.active ? "stop.fill" : "play.fill")
                }.buttonStyle(StudioButtonStyle()).disabled(range.isEmpty)
                if candidate != nil {
                    Toggle(L("叠加节拍器", "Include metronome"), isOn: $click).disabled(grid == nil)
                    Spacer()
                    Text(L("单击波形可将该处设为首拍。", "Click the waveform to set the first beat.")).studioText()
                }
            }
            if audio.failed {
                Text(L("无法试听。请检查音频文件和本机输出设备。", "Couldn’t play the preview. Check the audio file and output device."))
                    .font(.callout).foregroundStyle(StudioStyle.danger)
            }
        }.padding(13).background(StudioStyle.panel, in: RoundedRectangle(cornerRadius: 9))
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let grid {
                Text(L("采用 \(decimal(grid.bpm)) BPM · 首拍 \(decimal(grid.firstBeat)) 秒", "Use \(decimal(grid.bpm)) BPM · First beat \(decimal(grid.firstBeat)) s"))
                    .font(.callout.weight(.medium)).monospacedDigit()
            }
            Spacer()
            Button(L("取消", "Cancel")) { session.cancel(); audio.stop(); dismiss() }
                .buttonStyle(StudioButtonStyle()).keyboardShortcut(.cancelAction)
            Button(L("采用节拍", "Use Beats")) {
                guard canApply, let grid else { return }
                audio.stop()
                apply(grid.bpm, grid.firstBeat)
                dismiss()
            }.buttonStyle(StudioButtonStyle(primary: true)).disabled(!canApply)
                .keyboardShortcut(.return, modifiers: .command)
        }.padding(.horizontal, 22).frame(height: 56).background(StudioStyle.panel)
    }

    private func choose(_ index: Int, _ value: BeatAnalysisResult.Candidate) {
        selection = index
        tempo = decimal(value.bpm)
        firstBeat = decimal(value.firstBeat)
        focus(value.firstBeat)
        verified = false
    }

    private func focus(_ beat: Double) { viewport = max(0, beat - seconds * 0.18) }
    private func scale(_ value: Double) { if let grid { tempo = decimal(grid.bpm * value) } }
    private func number(_ value: String) -> Double? {
        Double(value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
    }
    private func decimal(_ value: Double) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).precision(.fractionLength(0...3)).grouping(.never))
    }
}

private struct AnalysisWaveform: View {
    let peaks: [Float]
    let range: Range<Double>
    let grid: AnalyzedBeatGrid?
    let cursor: Double?
    let setFirstBeat: (Double) -> Void
    @State private var hover: CGFloat?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            Canvas { context, size in
                guard size.width > 0, !range.isEmpty else { return }
                let middle = size.height * 0.5
                var wave = Path()
                let pixels = max(1, Int(size.width.rounded(.up)))
                for i in 0..<pixels {
                    let left = Int(time(CGFloat(i), width: size.width) * BeatAnalyzer.envelopeRate)
                    let right = Int(ceil(time(CGFloat(i + 1), width: size.width) * BeatAnalyzer.envelopeRate))
                    guard left < peaks.count else { continue }
                    let end = min(peaks.count, max(left + 1, right))
                    let peak = peaks[left..<end].max() ?? 0
                    let height = max(0.5, CGFloat(peak) * (middle - 9))
                    wave.move(to: CGPoint(x: CGFloat(i), y: middle - height))
                    wave.addLine(to: CGPoint(x: CGFloat(i), y: middle + height))
                }
                context.stroke(wave, with: .color(StudioStyle.accent.opacity(0.40)), lineWidth: 1)
                let scale = size.width / (range.upperBound - range.lowerBound)
                func mark(_ position: Double, color: Color, thickness: CGFloat) {
                    let x = (position - range.lowerBound) * scale
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                    context.stroke(path, with: .color(color), lineWidth: thickness)
                }
                if let grid {
                    for beat in grid.beats(in: range) {
                        if beat == grid.firstBeat {
                            mark(beat, color: StudioStyle.amber, thickness: 2.5)
                            let x = (beat - range.lowerBound) * scale
                            var flag = Path()
                            flag.move(to: CGPoint(x: x - 7, y: 0))
                            flag.addLine(to: CGPoint(x: x + 7, y: 0))
                            flag.addLine(to: CGPoint(x: x, y: 10))
                            flag.closeSubpath()
                            context.fill(flag, with: .color(StudioStyle.amber))
                        } else {
                            mark(beat, color: StudioStyle.accent, thickness: 1)
                        }
                    }
                }
                if let cursor, range.contains(cursor) { mark(cursor, color: StudioStyle.danger, thickness: 2) }
                if let hover {
                    let position = time(hover, width: size.width)
                    mark(position, color: StudioStyle.muted.opacity(0.8), thickness: 1)
                    let point = CGPoint(x: min(size.width - 44, max(44, hover)), y: size.height - 14)
                    let box = CGRect(x: point.x - 41, y: point.y - 10, width: 82, height: 20)
                    context.fill(Path(roundedRect: box, cornerRadius: 5), with: .color(StudioStyle.surface.opacity(0.96)))
                    context.draw(Text(String(format: "%.3f s", position)).font(.caption.monospacedDigit()), at: point)
                }
            }
            .background(StudioStyle.surface).clipShape(RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case let .active(location): hover = location.x
                case .ended: hover = nil
                }
            }
            .onTapGesture { point in setFirstBeat(time(point.x, width: width)) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("波形与拍点", "Waveform and beat markers"))
            .accessibilityValue("\(studioTime(range.lowerBound)) – \(studioTime(range.upperBound))")
        }
    }

    private func time(_ x: CGFloat, width: CGFloat) -> Double {
        range.lowerBound + min(1, max(0, x / max(1, width))) * (range.upperBound - range.lowerBound)
    }
}

@MainActor private final class BeatAnalysisSession: ObservableObject {
    @Published private(set) var result: BeatAnalysisResult?
    @Published private(set) var failure: BeatAnalysisError?
    @Published private(set) var progress = 0.0
    private var work: Task<BeatAnalysisResult, Error>?
    private var generation = UUID()
    var completionID: UUID? { result == nil ? nil : generation }

    func load(_ url: URL) {
        cancel()
        result = nil
        failure = nil
        progress = 0
        let id = generation
        let update: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor [weak self] in
                guard let self, self.generation == id else { return }
                self.progress = max(self.progress, value)
            }
        }
        let task = Task.detached(priority: .userInitiated) { try BeatAnalyzer.analyze(url: url, progress: update) }
        work = task
        Task { [weak self] in
            let outcome = await task.result
            guard let self, self.generation == id else { return }
            self.work = nil
            switch outcome {
            case .success(let result): self.result = result
            case .failure(let error): self.failure = (error as? BeatAnalysisError) ?? .unreadable
            }
        }
    }

    func cancel() {
        generation = UUID()
        work?.cancel()
        work = nil
    }
}

/// Audio output is created only by pressing Play. A generation token prevents
/// a late decode or a stopped player's completion from reviving an old selection.
@MainActor private final class BeatAudition: ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var playing = false
    @Published private(set) var failed = false
    private var work: Task<AVAudioPCMBuffer, Error>?
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var generation = UUID()
    private var startTime = 0.0

    var cursor: Double? {
        guard playing, let player, let now = player.lastRenderTime,
              let time = player.playerTime(forNodeTime: now), time.sampleRate > 0 else { return nil }
        return startTime + Double(time.sampleTime) / time.sampleRate
    }

    func start(url: URL, range: Range<Double>, grid: AnalyzedBeatGrid?) {
        stop()
        let id = generation
        active = true
        startTime = range.lowerBound
        let task = Task.detached(priority: .userInitiated) { try BeatAnalyzer.preview(url: url, range: range, grid: grid) }
        work = task
        Task { [weak self] in
            let outcome = await task.result
            guard let self, self.generation == id else { return }
            self.work = nil
            do {
                let buffer = try outcome.get()
                let engine = AVAudioEngine(), player = AVAudioPlayerNode()
                self.engine = engine
                self.player = player
                engine.attach(player)
                engine.connect(player, to: engine.mainMixerNode, format: buffer.format)
                try engine.start()
                player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                    Task { @MainActor in
                        if let self, self.generation == id { self.stop() }
                    }
                }
                player.play()
                self.playing = true
            } catch {
                self.stop()
                self.failed = true
            }
        }
    }

    func stop() {
        generation = UUID()
        work?.cancel()
        work = nil
        playing = false
        active = false
        failed = false
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
    }
}
