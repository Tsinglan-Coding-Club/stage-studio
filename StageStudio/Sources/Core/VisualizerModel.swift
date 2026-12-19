import Foundation

/// 音乐可视化样式。与图层顺序、变换和透明度共用舞台合成管线。
enum VisualizerStyle: String, Codable, CaseIterable, Identifiable {
    case spectrumBars
    case waveformRibbon
    case beatPulseRing
    case externalFeed

    var id: Self { self }

    var title: String {
        switch self {
        case .spectrumBars: return L("频谱柱", "Spectrum Bars")
        case .waveformRibbon: return L("波形丝带", "Waveform Ribbon")
        case .beatPulseRing: return L("节拍脉冲环", "Beat Pulse Ring")
        case .externalFeed: return L("外部画面输入", "External Feed")
        }
    }

    var icon: String {
        switch self {
        case .spectrumBars: return "chart.bar.fill"
        case .waveformRibbon: return "waveform.path"
        case .beatPulseRing: return "circle.dashed.inset.filled"
        case .externalFeed: return "rectangle.connected.to.line.below"
        }
    }
}

/// 外部画面未连接或超时后的回退显示方式。
enum VisualizerFallback: String, Codable, CaseIterable, Identifiable {
    case spectrumBars
    case idleAnimation
    case transparent

    var id: Self { self }

    var title: String {
        switch self {
        case .spectrumBars: return L("回退为频谱柱", "Fallback to Spectrum Bars")
        case .idleAnimation: return L("待机呼吸动效", "Idle Breathing Effect")
        case .transparent: return L("保持透明", "Stay Transparent")
        }
    }
}

/// 本地 Unix 域套接字外部帧源配置（仅本机 IPC，不开网络端口）。
struct VisualizerExternalSource: Codable, Equatable {
    static let defaultSocketPath = "/tmp/stage-studio-visualizer.sock"
    /// macOS `sockaddr_un.sun_path` 为 104 字节（含末尾空字节）。
    static let maxSocketPathBytes = 103

    var socketPath: String = Self.defaultSocketPath
    var idleTimeout: Double = 2.0
    var fallback: VisualizerFallback = .spectrumBars

    var isValidSocketPath: Bool {
        let trimmed = socketPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/"), !trimmed.contains("\0") else { return false }
        return trimmed.utf8.count <= Self.maxSocketPathBytes
    }

    var valid: Bool {
        isValidSocketPath && idleTimeout.isFinite && (0.1...60.0).contains(idleTimeout)
    }

    init(
        socketPath: String = Self.defaultSocketPath,
        idleTimeout: Double = 2.0,
        fallback: VisualizerFallback = .spectrumBars
    ) {
        self.socketPath = socketPath
        self.idleTimeout = idleTimeout
        self.fallback = fallback
    }

    enum CodingKeys: String, CodingKey {
        case socketPath, idleTimeout, fallback
    }

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        socketPath = try c.decodeIfPresent(String.self, forKey: .socketPath) ?? socketPath
        idleTimeout = try c.decodeIfPresent(Double.self, forKey: .idleTimeout) ?? idleTimeout
        fallback = try c.decodeIfPresent(VisualizerFallback.self, forKey: .fallback) ?? fallback
    }
}

/// 单个可视化图层的配置，可随工程文稿持久化。
struct VisualizerConfig: Codable, Equatable {
    static let barCountRange: ClosedRange<Int> = 8...64
    static let smoothingRange: ClosedRange<Double> = 0.0...0.95
    static let gainRange: ClosedRange<Double> = 0.1...4.0

    var style: VisualizerStyle = .spectrumBars
    var barCount: Int = 32
    var smoothing: Double = 0.65
    var primaryHex: String = "#5BD6FF"
    var secondaryHex: String = "#FF7CE5"
    var gain: Double = 1.0
    var reactiveToBeats: Bool = true
    var externalSource: VisualizerExternalSource = VisualizerExternalSource()
    /// 可选：指定绑定到本页的某条音频图层。为 nil 时默认跟随首条可用音乐轨道。
    var sourceTrackID: UUID? = nil

    var valid: Bool {
        Self.barCountRange.contains(barCount)
            && smoothing.isFinite && Self.smoothingRange.contains(smoothing)
            && gain.isFinite && Self.gainRange.contains(gain)
            && Self.isValidHexColor(primaryHex)
            && Self.isValidHexColor(secondaryHex)
            && externalSource.valid
    }

    static func isValidHexColor(_ hex: String) -> Bool {
        let stripped = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard stripped.count == 6 || stripped.count == 8 else { return false }
        return UInt64(stripped, radix: 16) != nil
    }

    init(
        style: VisualizerStyle = .spectrumBars,
        barCount: Int = 32,
        smoothing: Double = 0.65,
        primaryHex: String = "#5BD6FF",
        secondaryHex: String = "#FF7CE5",
        gain: Double = 1.0,
        reactiveToBeats: Bool = true,
        externalSource: VisualizerExternalSource = VisualizerExternalSource(),
        sourceTrackID: UUID? = nil
    ) {
        self.style = style
        self.barCount = barCount
        self.smoothing = smoothing
        self.primaryHex = primaryHex
        self.secondaryHex = secondaryHex
        self.gain = gain
        self.reactiveToBeats = reactiveToBeats
        self.externalSource = externalSource
        self.sourceTrackID = sourceTrackID
    }

    enum CodingKeys: String, CodingKey {
        case style, barCount, smoothing, primaryHex, secondaryHex, gain, reactiveToBeats, externalSource, sourceTrackID
    }

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        style = try c.decodeIfPresent(VisualizerStyle.self, forKey: .style) ?? style
        barCount = try c.decodeIfPresent(Int.self, forKey: .barCount) ?? barCount
        smoothing = try c.decodeIfPresent(Double.self, forKey: .smoothing) ?? smoothing
        primaryHex = try c.decodeIfPresent(String.self, forKey: .primaryHex) ?? primaryHex
        secondaryHex = try c.decodeIfPresent(String.self, forKey: .secondaryHex) ?? secondaryHex
        gain = try c.decodeIfPresent(Double.self, forKey: .gain) ?? gain
        reactiveToBeats = try c.decodeIfPresent(Bool.self, forKey: .reactiveToBeats) ?? reactiveToBeats
        externalSource = try c.decodeIfPresent(VisualizerExternalSource.self, forKey: .externalSource) ?? externalSource
        sourceTrackID = try c.decodeIfPresent(UUID.self, forKey: .sourceTrackID)
    }
}

/// 某一播放时刻的频谱快照。所有能量值均已归一化至 0...1。
struct AudioSpectrumSnapshot: Equatable, Sendable {
    var bands: [Float]
    var rms: Float
    var peak: Float
    var beatPulse: Float

    init(bands: [Float], rms: Float, peak: Float, beatPulse: Float) {
        self.bands = bands
        self.rms = rms
        self.peak = peak
        self.beatPulse = beatPulse
    }

    static func silent(bandCount: Int = 32) -> AudioSpectrumSnapshot {
        let count = max(1, bandCount)
        return AudioSpectrumSnapshot(
            bands: [Float](repeating: 0, count: count),
            rms: 0,
            peak: 0,
            beatPulse: 0
        )
    }

    /// 根据平滑系数（0 = 立即响应，接近 1 = 强惯性）将上一帧与本帧混合。
    func smoothed(previous: AudioSpectrumSnapshot, factor: Float) -> AudioSpectrumSnapshot {
        let alpha = min(max(factor, 0), 0.98)
        guard alpha > 0, previous.bands.count == bands.count else { return self }
        let inv = 1 - alpha
        var blended = [Float](repeating: 0, count: bands.count)
        for i in bands.indices {
            blended[i] = previous.bands[i] * alpha + bands[i] * inv
        }
        return AudioSpectrumSnapshot(
            bands: blended,
            rms: previous.rms * alpha + rms * inv,
            peak: previous.peak * alpha + peak * inv,
            beatPulse: previous.beatPulse * alpha + beatPulse * inv
        )
    }
}

/// Per-layer temporal state, updated once per media timestamp, never during drawing.
struct VisualizerSpectrumFilter {
    private var previous: (time: Double, config: VisualizerConfig, snapshot: AudioSpectrumSnapshot)?
    mutating func update(_ raw: AudioSpectrumSnapshot, at time: Double, config: VisualizerConfig) -> AudioSpectrumSnapshot {
        if let previous, previous.time == time, previous.config == config { return previous.snapshot }
        var output = raw
        if let previous, previous.config == config, time > previous.time, time - previous.time <= 0.25 {
            // Normalize inertia to 60 Hz so monitor refresh rates do not change the response.
            let factor = pow(min(0.98, max(0, config.smoothing)), (time - previous.time) * 60)
            output = raw.smoothed(previous: previous.snapshot, factor: Float(factor))
        }
        previous = (time, config, output)
        return output
    }
}
