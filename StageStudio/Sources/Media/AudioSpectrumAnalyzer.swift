import Accelerate
import AVFoundation
import Foundation

enum AudioSpectrumError: LocalizedError, Equatable {
    case unreadable
    case unsupportedFormat
    case emptyAudio

    var errorDescription: String? {
        switch self {
        case .unreadable:
            return L("无法读取音频文件进行频谱分析。", "Unable to read audio file for spectrum analysis.")
        case .unsupportedFormat:
            return L("不支持的音频格式（仅支持 8–192 kHz 浮点 PCM）。", "Unsupported audio format (requires 8–192 kHz float PCM).")
        case .emptyAudio:
            return L("音频数据为空。", "Audio data is empty.")
        }
    }
}

/// 基于 Accelerate/vDSP 的 1024 点 Hann 窗实时 FFT 频谱分析器。
/// 预加载单声道 PCM 数据后，可在任意播放时间戳线程安全地查询对数分布频段能量、RMS、峰值与节拍脉冲。
final class AudioSpectrumAnalyzer: @unchecked Sendable {
    static let fftSize = 1024
    static let log2FFTSize: vDSP_Length = 10
    static let halfFFT = fftSize / 2
    static let defaultBandCount = 32
    static let maximumLoadedSeconds = 600.0

    let sampleRate: Double
    let bandCount: Int
    var duration: Double { Double(monoSamples.count) / sampleRate }
    var frameCount: Int { monoSamples.count }

    private let monoSamples: [Float]
    private let window: [Float]
    private let fftSetup: FFTSetup
    private let bandBins: [(lower: Double, upper: Double)]

    // 由 lock 保护的复用工作区，避免在渲染热路径中反复分配内存。
    private let lock = NSLock()
    private var windowedBuffer: [Float]
    private var realBuffer: [Float]
    private var imagBuffer: [Float]
    private var powerBuffer: [Float]
    private var magnitudes: [Float]
    private var smoothedBands: [Float]
    private var smoothedRMS: Float = 0
    private var smoothedPeak: Float = 0
    private var smoothedPulse: Float = 0
    private var lastQueryTime: Double = -.infinity

    /// 从预混单声道浮点样本数组构建分析器。
    init(samples: [Float], sampleRate: Double, bandCount: Int = AudioSpectrumAnalyzer.defaultBandCount) {
        let validRate = sampleRate.isFinite && sampleRate >= 1000 ? sampleRate : 44_100
        let validBands = max(1, min(128, bandCount))
        self.sampleRate = validRate
        self.bandCount = validBands
        self.monoSamples = samples

        var hann = [Float](repeating: 0, count: Self.fftSize)
        vDSP_hann_window(&hann, vDSP_Length(Self.fftSize), Int32(vDSP_HANN_DENORM))
        self.window = hann

        guard let setup = vDSP_create_fftsetup(Self.log2FFTSize, FFTRadix(kFFTRadix2)) else {
            preconditionFailure("vDSP_create_fftsetup failed for 1024-pt FFT")
        }
        self.fftSetup = setup
        self.bandBins = Self.makeLogBandBins(bandCount: validBands, sampleRate: validRate)

        self.windowedBuffer = [Float](repeating: 0, count: Self.fftSize)
        self.realBuffer = [Float](repeating: 0, count: Self.halfFFT)
        self.imagBuffer = [Float](repeating: 0, count: Self.halfFFT)
        self.powerBuffer = [Float](repeating: 0, count: Self.halfFFT)
        self.magnitudes = [Float](repeating: 0, count: Self.halfFFT)
        self.smoothedBands = [Float](repeating: 0, count: validBands)
    }

    /// 从已解码的 Float32 `AVAudioPCMBuffer` 构建分析器（自动混缩为单声道）。
    convenience init(buffer: AVAudioPCMBuffer, bandCount: Int = AudioSpectrumAnalyzer.defaultBandCount) throws {
        guard buffer.frameLength > 0 else { throw AudioSpectrumError.emptyAudio }
        let rate = buffer.format.sampleRate
        let channels = Int(buffer.format.channelCount)
        guard (8_000...192_000).contains(rate), (1...32).contains(channels),
              let channelData = buffer.floatChannelData else {
            throw AudioSpectrumError.unsupportedFormat
        }
        let count = Int(buffer.frameLength)
        var mono = [Float](repeating: 0, count: count)
        if buffer.format.isInterleaved {
            let interleaved = UnsafeBufferPointer(start: channelData[0], count: count * channels)
            let inv = 1.0 / Float(channels)
            for i in 0..<count {
                var sum: Float = 0
                let base = i * channels
                for ch in 0..<channels {
                    sum += interleaved[base + ch]
                }
                mono[i] = sum * inv
            }
        } else {
            var inv = 1.0 / Float(channels)
            mono.withUnsafeMutableBufferPointer { dst in
                guard let dstPtr = dst.baseAddress else { return }
                for ch in 0..<channels {
                    vDSP_vadd(dstPtr, 1, channelData[ch], 1, dstPtr, 1, vDSP_Length(count))
                }
                if channels > 1 {
                    vDSP_vsmul(dstPtr, 1, &inv, dstPtr, 1, vDSP_Length(count))
                }
            }
        }
        self.init(samples: mono, sampleRate: rate, bandCount: bandCount)
    }

    /// 从本地音频文件读取 PCM 并构建分析器（最长读取 `maximumLoadedSeconds` 秒以控制内存）。
    convenience init(url: URL, bandCount: Int = AudioSpectrumAnalyzer.defaultBandCount) throws {
        guard url.isFileURL else { throw AudioSpectrumError.unreadable }
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        let rate = format.sampleRate
        let channels = Int(format.channelCount)
        guard (8_000...192_000).contains(rate), (1...32).contains(channels) else {
            throw AudioSpectrumError.unsupportedFormat
        }
        let limit = min(file.length, Int64(Self.maximumLoadedSeconds * rate))
        guard limit > 0 else { throw AudioSpectrumError.emptyAudio }

        let chunkCapacity: AVAudioFrameCount = 8192
        guard let chunk = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkCapacity) else {
            throw AudioSpectrumError.unreadable
        }

        var mono = [Float]()
        mono.reserveCapacity(Int(limit))
        let scale = 1.0 / Float(channels)
        var scratch = [Float](repeating: 0, count: Int(chunkCapacity))

        var readFrames: Int64 = 0
        while readFrames < limit {
            let remaining = min(limit - readFrames, Int64(chunkCapacity))
            try file.read(into: chunk, frameCount: AVAudioFrameCount(remaining))
            let got = Int(chunk.frameLength)
            if got == 0 { break }
            guard let data = chunk.floatChannelData else { throw AudioSpectrumError.unreadable }

            scratch.withUnsafeMutableBufferPointer { dst in
                guard let dstPtr = dst.baseAddress else { return }
                vDSP_vclr(dstPtr, 1, vDSP_Length(got))
                for ch in 0..<channels {
                    vDSP_vadd(dstPtr, 1, data[ch], 1, dstPtr, 1, vDSP_Length(got))
                }
                if channels > 1 {
                    var factor = scale
                    vDSP_vsmul(dstPtr, 1, &factor, dstPtr, 1, vDSP_Length(got))
                }
            }
            mono.append(contentsOf: scratch.prefix(got))
            readFrames += Int64(got)
        }
        guard !mono.isEmpty else { throw AudioSpectrumError.emptyAudio }
        self.init(samples: mono, sampleRate: rate, bandCount: bandCount)
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
    }

    /// 清除时间平滑状态（例如切页或从头重播时）。
    func resetSmoothing() {
        lock.lock()
        defer { lock.unlock() }
        vDSP_vclr(&smoothedBands, 1, vDSP_Length(bandCount))
        smoothedRMS = 0
        smoothedPeak = 0
        smoothedPulse = 0
        lastQueryTime = -.infinity
    }

    /// 查询指定播放时刻（秒）的频谱快照。
    func snapshot(at time: Double, smoothing: Double = 0, gain: Double = 1) -> AudioSpectrumSnapshot {
        var result = AudioSpectrumSnapshot.silent(bandCount: bandCount)
        analyze(at: time, smoothing: smoothing, gain: gain, into: &result)
        return result
    }

    /// 零额外堆分配的热路径重载：复用 `output.bands` 的容量写入结果。
    func analyze(at time: Double, smoothing: Double = 0, gain: Double = 1, into output: inout AudioSpectrumSnapshot) {
        if output.bands.count != bandCount {
            output.bands = [Float](repeating: 0, count: bandCount)
        }
        guard time.isFinite, !monoSamples.isEmpty else {
            for i in 0..<bandCount { output.bands[i] = 0 }
            output.rms = 0
            output.peak = 0
            output.beatPulse = 0
            return
        }

        let gainFloat = Float(gain.isFinite ? max(0.0, min(8.0, gain)) : 1.0)
        let smoothingClamped = Float(smoothing.isFinite ? max(0.0, min(0.98, smoothing)) : 0.0)
        let centerIndex = Int((time * sampleRate).rounded())
        let startIndex = centerIndex - Self.halfFFT

        lock.lock()
        defer { lock.unlock() }

        // 1. 提取 1024 样本窗口（越界处补零）
        fillWindowedBuffer(startingAt: startIndex)

        // 2. 计算原始窗的 RMS 与 Peak（先乘以 Hann 前或直接从源采样计算更准确）
        let (rawRMS, rawPeak) = computeTimeDomainLevels(startingAt: startIndex)
        let rmsNorm = min(1.0, max(0.0, rawRMS * gainFloat))
        let peakNorm = min(1.0, max(0.0, rawPeak * gainFloat))

        // 3. 加 Hann 窗并执行 1024 点实数 FFT
        windowedBuffer.withUnsafeMutableBufferPointer { buf in
            guard let ptr = buf.baseAddress else { return }
            vDSP_vmul(ptr, 1, window, 1, ptr, 1, vDSP_Length(Self.fftSize))
        }
        runForwardFFT()

        // 4. 映射到对数频段（归一化至 0...1，采用感知 dB 映射）
        let floorDB: Float = -60.0
        let invSpanDB: Float = 1.0 / 60.0
        for band in 0..<bandCount {
            let range = bandBins[band]
            let mag = sampleMagnitude(lower: range.lower, upper: range.upper)
            let scaled = mag * gainFloat
            let value: Float
            if scaled <= 1e-6 {
                value = 0
            } else {
                let db = 20.0 * log10f(scaled)
                // 轻微高频补偿，避免音乐中高频段偏弱
                let tilt = Float(band) / Float(max(1, bandCount - 1)) * 6.0
                value = min(1.0, max(0.0, (db + tilt - floorDB) * invSpanDB))
            }
            output.bands[band] = value
        }

        // 5. 低瞬时能量对比近期窗口均值估算节拍脉冲（任意时间戳均可确定性计算）
        let pulse = computeBeatPulse(atCenter: centerIndex, gain: gainFloat)

        // 6. 连续播放时应用指数平滑；大幅跳转/拖动进度条时立即响应
        let isSequential = lastQueryTime.isFinite && time >= lastQueryTime && (time - lastQueryTime) <= 0.25
        let alpha = isSequential ? smoothingClamped : 0.0
        let invAlpha = 1.0 - alpha
        for band in 0..<bandCount {
            let v = smoothedBands[band] * alpha + output.bands[band] * invAlpha
            smoothedBands[band] = v
            output.bands[band] = v
        }
        smoothedRMS = smoothedRMS * alpha + rmsNorm * invAlpha
        smoothedPeak = smoothedPeak * alpha + peakNorm * invAlpha
        smoothedPulse = smoothedPulse * alpha + pulse * invAlpha
        lastQueryTime = time

        output.rms = smoothedRMS
        output.peak = smoothedPeak
        output.beatPulse = smoothedPulse
    }

    // MARK: - Private DSP Helpers (call only while holding `lock`)

    private func fillWindowedBuffer(startingAt startIndex: Int) {
        let count = monoSamples.count
        let n = Self.fftSize
        vDSP_vclr(&windowedBuffer, 1, vDSP_Length(n))

        let copyStart = max(0, startIndex)
        let copyEnd = min(count, startIndex + n)
        guard copyEnd > copyStart else { return }

        let dstOffset = copyStart - startIndex
        let copyCount = copyEnd - copyStart
        monoSamples.withUnsafeBufferPointer { src in
            windowedBuffer.withUnsafeMutableBufferPointer { dst in
                guard let s = src.baseAddress, let d = dst.baseAddress else { return }
                d.advanced(by: dstOffset).update(from: s.advanced(by: copyStart), count: copyCount)
            }
        }
    }

    private func computeTimeDomainLevels(startingAt startIndex: Int) -> (rms: Float, peak: Float) {
        let copyStart = max(0, startIndex)
        let copyEnd = min(monoSamples.count, startIndex + Self.fftSize)
        guard copyEnd > copyStart else { return (0, 0) }
        let len = vDSP_Length(copyEnd - copyStart)
        var rms: Float = 0
        var peak: Float = 0
        monoSamples.withUnsafeBufferPointer { src in
            guard let base = src.baseAddress else { return }
            let ptr = base.advanced(by: copyStart)
            vDSP_rmsqv(ptr, 1, &rms, len)
            vDSP_maxmgv(ptr, 1, &peak, len)
        }
        return (rms.isFinite ? rms : 0, peak.isFinite ? peak : 0)
    }

    private func runForwardFFT() {
        realBuffer.withUnsafeMutableBufferPointer { re in
            imagBuffer.withUnsafeMutableBufferPointer { im in
                guard let rePtr = re.baseAddress, let imPtr = im.baseAddress else { return }
                var split = DSPSplitComplex(realp: rePtr, imagp: imPtr)
                windowedBuffer.withUnsafeBytes { raw in
                    let interleaved = raw.bindMemory(to: DSPComplex.self)
                    guard let base = interleaved.baseAddress else { return }
                    vDSP_ctoz(base, 2, &split, 1, vDSP_Length(Self.halfFFT))
                }
                vDSP_fft_zrip(fftSetup, &split, 1, Self.log2FFTSize, FFTDirection(FFT_FORWARD))
                // realp[0] 为 DC，imagp[0] 为 Nyquist，清零 imagp[0] 防止高频能量污染低频 bin 0
                imPtr[0] = 0
                vDSP_zvmags(&split, 1, &powerBuffer, 1, vDSP_Length(Self.halfFFT))
            }
        }
        // vDSP_HANN_DENORM 相干增益为 0.5，vDSP_fft_zrip 前向输出放大 2 倍，归一化系数精确为 2 / N。
        let n = vDSP_Length(Self.halfFFT)
        var count = Int32(Self.halfFFT)
        vvsqrtf(&magnitudes, powerBuffer, &count)
        var scale = 2.0 / Float(Self.fftSize)
        magnitudes.withUnsafeMutableBufferPointer { mag in
            guard let ptr = mag.baseAddress else { return }
            vDSP_vsmul(ptr, 1, &scale, ptr, 1, n)
        }
    }

    private func sampleMagnitude(lower: Double, upper: Double) -> Float {
        let maxBin = Double(Self.halfFFT - 1)
        let lo = max(1.0, min(maxBin, lower))
        let hi = max(lo, min(maxBin, upper))

        if hi - lo < 1.0 {
            let mid = (lo + hi) * 0.5
            let idx = Int(mid)
            let next = min(Self.halfFFT - 1, idx + 1)
            let frac = Float(mid - Double(idx))
            return magnitudes[idx] * (1.0 - frac) + magnitudes[next] * frac
        }

        let startBin = Int(floor(lo))
        let endBin = min(Self.halfFFT - 1, Int(ceil(hi)))
        var maxMag: Float = 0
        var sumMag: Float = 0
        var count = 0
        for bin in startBin...endBin {
            let m = magnitudes[bin]
            if m > maxMag { maxMag = m }
            sumMag += m
            count += 1
        }
        guard count > 0 else { return 0 }
        // 混合均值与峰值，既保留瞬态锋利度也避免频段抖动
        let avg = sumMag / Float(count)
        return avg * 0.55 + maxMag * 0.45
    }

    private func computeBeatPulse(atCenter centerIndex: Int, gain: Float) -> Float {
        let total = monoSamples.count
        guard total > 0 else { return 0 }

        // 短窗（~25 ms）对比近期背景窗（~350 ms）的 RMS 抬升
        let shortHalf = max(64, Int(sampleRate * 0.0125))
        let recentLen = max(shortHalf * 4, Int(sampleRate * 0.35))

        let sStart = max(0, centerIndex - shortHalf)
        let sEnd = min(total, centerIndex + shortHalf)
        guard sEnd > sStart else { return 0 }

        let rStart = max(0, centerIndex - recentLen)
        let rEnd = min(total, centerIndex)
        guard rEnd > rStart else { return 0 }

        var shortRMS: Float = 0
        var recentRMS: Float = 0
        monoSamples.withUnsafeBufferPointer { src in
            guard let base = src.baseAddress else { return }
            vDSP_rmsqv(base.advanced(by: sStart), 1, &shortRMS, vDSP_Length(sEnd - sStart))
            vDSP_rmsqv(base.advanced(by: rStart), 1, &recentRMS, vDSP_Length(rEnd - rStart))
        }

        let sVal = shortRMS * gain
        let rVal = recentRMS * gain
        guard sVal > 0.015 else { return 0 }
        let ratio = (sVal - rVal * 1.05) / max(0.05, rVal)
        return min(1.0, max(0.0, ratio * 1.8))
    }

    private static func makeLogBandBins(bandCount: Int, sampleRate: Double) -> [(lower: Double, upper: Double)] {
        let minFreq = 24.0
        let maxFreq = max(minFreq * 2.0, min(18_000.0, sampleRate * 0.48))
        let logMin = log(minFreq)
        let logMax = log(maxFreq)
        let binHz = sampleRate / Double(fftSize)

        var ranges: [(lower: Double, upper: Double)] = []
        ranges.reserveCapacity(bandCount)
        for i in 0..<bandCount {
            let t0 = Double(i) / Double(bandCount)
            let t1 = Double(i + 1) / Double(bandCount)
            let f0 = exp(logMin + (logMax - logMin) * t0)
            let f1 = exp(logMin + (logMax - logMin) * t1)
            ranges.append((lower: f0 / binHz, upper: f1 / binHz))
        }
        return ranges
    }
}
