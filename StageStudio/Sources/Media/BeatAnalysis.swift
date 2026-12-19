import Accelerate
import AVFoundation
import Foundation

/// All times are relative to the start of the decoded file, including the introduction.
struct BeatAnalysisResult: Sendable {
    struct Candidate: Sendable {
        let bpm: Double
        let firstBeat: Double
        let confidence: Double
        let matchedBeats: Int
        let totalBeats: Int
    }

    enum Issue: Sendable { case tooShort, silent, irregular }
    let duration: Double
    let analyzedDuration: Double
    let waveform: [Float]
    let candidates: [Candidate]
    let issue: Issue?
    var recommended: Candidate? { candidates.first }
}

enum BeatAnalysisError: Error { case unreadable, unsupportedFormat }

/// An offline estimator of a **constant** pulse. It never infers a meter or a bar number.
/// Keep only 5 ms envelopes, a short PCM overlap and the FFT workspace in memory.
enum BeatAnalyzer {
    static let maximumSeconds = 180.0
    static let envelopeRate = 200.0
    static let searchBPM = 45.0...220.0

    static func analyze(url: URL, progress: @Sendable (Double) -> Void = { _ in }) throws -> BeatAnalysisResult {
        try Task.checkCancellation()
        guard url.isFileURL else { throw BeatAnalysisError.unreadable }
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let rate = file.processingFormat.sampleRate
        let channels = Int(file.processingFormat.channelCount)
        guard (8_000...192_000).contains(rate), (1...8).contains(channels) else { throw BeatAnalysisError.unsupportedFormat }
        let length = file.length
        guard length > 0, let chunk = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8192) else {
            throw BeatAnalysisError.unreadable
        }
        let limit = min(length, Int64(maximumSeconds * rate))
        let envelope = try SpectralEnvelope(rate: rate, channels: channels)
        var frames: Int64 = 0
        var lastUpdate = -1.0
        while frames < limit {
            try Task.checkCancellation()
            try file.read(into: chunk, frameCount: AVAudioFrameCount(min(limit - frames, 8192)))
            guard chunk.frameLength > 0 else { break }
            guard let samples = chunk.floatChannelData else { throw BeatAnalysisError.unreadable }
            let count = Int(chunk.frameLength)
            envelope.append(samples, count: count)
            frames += Int64(count)
            let completed = Double(frames) / Double(limit)
            if completed - lastUpdate >= 0.02 {
                progress(0.78 * completed)
                lastUpdate = completed
            }
        }
        // Compressed containers can round the final packet up in the advertised length.
        guard frames > 0, limit - frames <= 8192 else { throw BeatAnalysisError.unreadable }
        envelope.finish()
        try Task.checkCancellation()
        let seconds = Double(frames) / rate
        let peak = envelope.peaks.max() ?? 0
        let waveform = envelope.peaks.map { min(1, $0 / max(0.00001, peak)) }
        func result(_ issue: BeatAnalysisResult.Issue?, _ candidates: [BeatAnalysisResult.Candidate] = []) -> BeatAnalysisResult {
            BeatAnalysisResult(duration: Double(length) / rate, analyzedDuration: seconds,
                               waveform: waveform, candidates: candidates, issue: issue)
        }
        guard seconds >= 4 else { return result(.tooShort) }
        guard peak > 0.0001 else { return result(.silent) }
        // Near DC a sustained tone can leak into adjacent FFT bins in a periodic
        // pattern. Require changes in the signal envelope as independent evidence.
        var changes = 0, previous: Float = 0
        for i in stride(from: 0, through: waveform.count - 10, by: 10) {
            let level = waveform[i..<(i + 10)].max() ?? 0
            if abs(level - previous) > 0.04 * max(0.05, level, previous) { changes += 1 }
            previous = level
        }
        guard changes >= 5 else { return result(.irregular) }
        // The first FFT window is padded with silence. A recording that starts in
        // a steady noise bed would otherwise produce a spurious attack at zero.
        let onsetLevel = waveform.prefix(4).max() ?? 0
        let bedLevel = waveform[7..<19].max() ?? 0
        let steadyStart = onsetLevel > 0.8 * bedLevel && onsetLevel < 1.12 * bedLevel
        let candidates = try detect(envelope.flux, correction: envelope.correction,
                                    skipBoundary: steadyStart, progress: progress)
        try Task.checkCancellation()
        progress(1)
        return candidates.isEmpty ? result(.irregular) : result(nil, candidates)
    }

    private struct Attack {
        let frame: Double
        let weight: Double
    }

    private struct Estimate {
        let candidate: BeatAnalysisResult.Candidate
        let strength: Double
    }

    /// Suppress the noise floor locally. Limit the influence of a single loud transient
    /// before searching for repeated lags and fitting a grid to the actual attack times.
    private static func detect(_ flux: [Float], correction: Double, skipBoundary: Bool,
                               progress: @Sendable (Double) -> Void) throws -> [BeatAnalysisResult.Candidate] {
        let count = flux.count
        var prefix = [Double](repeating: 0, count: count + 1)
        for i in flux.indices { prefix[i + 1] = prefix[i] + Double(flux[i]) }
        let floor = Double(flux.max() ?? 0) * 0.009
        var raw: [Attack] = []
        for i in flux.indices {
            if skipBoundary && i < 4 { continue }
            let value = Double(flux[i])
            guard value > floor, (i == 0 || flux[i] > flux[i - 1]), (i == count - 1 || flux[i] >= flux[i + 1]) else { continue }
            let lo = max(0, i - 24), hi = min(count, i + 25)
            let local = (prefix[hi] - prefix[lo]) / Double(hi - lo)
            guard value > 1.7 * local else { continue }
            let left = i == 0 ? 0 : Double(flux[i - 1])
            let right = i == count - 1 ? 0 : Double(flux[i + 1])
            let delta = 0.5 * (right - left) / max(1e-10, 2 * value - left - right)
            let attack = Attack(frame: max(0, Double(i) + delta + correction), weight: value - local)
            if let previous = raw.last, attack.frame - previous.frame < 9 {
                if previous.weight < attack.weight { raw[raw.count - 1] = attack }
            } else {
                raw.append(attack)
            }
        }
        guard raw.count >= 6 else { return [] }
        let sorted = raw.map(\.weight).sorted()
        let reference = max(1e-8, sorted[sorted.count * 9 / 10])
        let events = raw.compactMap { attack -> Attack? in
            let weight = min(1.4, attack.weight / reference)
            return weight < 0.11 ? nil : Attack(frame: attack.frame, weight: weight)
        }
        guard events.count >= 6, let first = events.first, let last = events.last, last.frame - first.frame >= 600 else { return [] }

        // Correlate a short, smoothed onset train. Subtracting the mean makes the
        // expected correlation of random attacks roughly zero, even in dense noise.
        var pulse = [Float](repeating: 0, count: count + 12)
        for event in events {
            let center = Int(event.frame.rounded()) + 5
            for k in -5...5 where pulse.indices.contains(center + k) {
                pulse[center + k] += Float(event.weight * exp(-Double(k * k) / 9))
            }
        }
        let mean = pulse.reduce(0, +) / Float(pulse.count)
        for i in pulse.indices { pulse[i] -= mean }
        let low = Int((60 * envelopeRate / searchBPM.upperBound).rounded(.down))
        let high = Int((60 * envelopeRate / searchBPM.lowerBound).rounded(.up))
        let maxLag = min(4 * (high + 2), pulse.count - 1)
        var correlations = [Double](repeating: 0, count: maxLag + 1)
        try pulse.withUnsafeBufferPointer { values in
            guard let base = values.baseAddress else { return }
            var norm: Float = 0
            vDSP_dotpr(base, 1, base, 1, &norm, vDSP_Length(values.count))
            guard norm > 0 else { return }
            for lag in low - 2...maxLag {
                if lag.isMultiple(of: 64) { try Task.checkCancellation() }
                var product: Float = 0
                vDSP_dotpr(base, 1, base.advanced(by: lag), 1, &product, vDSP_Length(values.count - lag))
                correlations[lag] = Double(product / norm)
            }
        }
        func resonance(_ lag: Int) -> Double {
            var total = 0.0
            for (multiple, weight) in [0.56, 0.23, 0.13, 0.08].enumerated() {
                let offset = lag * (multiple + 1)
                if offset <= maxLag { total += weight * correlations[offset] }
            }
            return total
        }
        let seeds = (low...high).filter {
            resonance($0) > 0.085 && correlations[$0] > 0.10 &&
            resonance($0) >= resonance($0 - 1) && resonance($0) > resonance($0 + 1)
        }.sorted { resonance($0) > resonance($1) }.prefix(10)
        progress(0.82)
        let mass = events.reduce(0) { $0 + $1.weight }
        var estimates: [Estimate] = []
        for (index, lag) in seeds.enumerated() {
            try Task.checkCancellation()
            if let estimate = try fit(events, near: lag, mass: mass, resonance: resonance(lag)) {
                estimates.append(estimate)
            }
            progress(0.82 + 0.17 * Double(index + 1) / Double(seeds.count))
        }
        let ranked = estimates.sorted { $0.strength > $1.strength }
        guard let best = ranked.first else { return [] }
        return ranked.prefix(3).filter { $0.strength >= best.strength * 0.58 }.map(\.candidate)
    }

    /// Each trial period folds all attacks onto a circle. A narrow triangular window
    /// picks the phase and handles attacks on either side of the wrap at time zero.
    private static func fit(_ events: [Attack], near lag: Int, mass: Double, resonance: Double) throws -> Estimate? {
        guard let first = events.first, let last = events.last else { return nil }
        let span = last.frame - first.frame
        let step = min(0.12, 2.5 * Double(lag) / span)
        let bins = lag
        var histogram = [Double](repeating: 0, count: bins)
        var best = (score: 0.0, period: Double(lag), phase: 0.0)
        let radius = Int(ceil(1.2 / step))
        for trial in -radius...radius {
            if trial.isMultiple(of: 16) { try Task.checkCancellation() }
            let period = Double(lag) + Double(trial) * step
            let scale = Double(bins) / period
            for i in histogram.indices { histogram[i] = 0 }
            for event in events {
                let position = event.frame * scale
                let base = Int(position)
                let fraction = position - Double(base)
                let bin = base % bins
                histogram[bin] += (1 - fraction) * event.weight
                histogram[(bin + 1) % bins] += fraction * event.weight
            }
            for i in histogram.indices where histogram[i] > 0 {
                var score = histogram[i]
                for d in 1...6 {
                    score += (histogram[(i + d) % bins] + histogram[(i - d + bins) % bins]) * Double(7 - d) / 7
                }
                if score > best.score { best = (score, period, Double(i) / scale) }
            }
        }
        var period = best.period, phase = best.phase
        // Regress time against the nearest integer beat. This removes the bias from
        // using whole 5 ms lags, which otherwise becomes visible near the song's end.
        let tolerance = min(8.0, period * 0.10)
        for _ in 0..<3 {
            var n = 0.0, x = 0.0, y = 0.0, xx = 0.0, xy = 0.0
            for event in events {
                let beat = ((event.frame - phase) / period).rounded()
                let distance = abs(event.frame - phase - period * beat)
                guard distance < tolerance else { continue }
                let w = event.weight * (1 - distance / tolerance)
                n += w
                x += w * beat
                y += w * event.frame
                xx += w * beat * beat
                xy += w * beat * event.frame
            }
            guard n > 0, n * xx - x * x > 0 else { return nil }
            period = (n * xy - x * y) / (n * xx - x * x)
            phase = (y - x * period) / n
        }
        let bpm = 60 * envelopeRate / period
        guard bpm.isFinite, bpm >= searchBPM.lowerBound - 0.1, bpm <= searchBPM.upperBound + 0.1 else { return nil }
        var firstBeat: Double?, lastBeat = -Double.infinity
        var matched = 0, aligned = 0.0
        for event in events {
            let beat = ((event.frame - phase) / period).rounded()
            let predicted = phase + period * beat
            let error = abs(predicted - event.frame)
            guard predicted >= -0.5, error < tolerance, beat > lastBeat else { continue }
            if firstBeat == nil { firstBeat = max(0, predicted) }
            lastBeat = beat
            matched += 1
            aligned += event.weight * (1 - 0.6 * error / tolerance)
        }
        let total = max(matched, Int((span / period).rounded()) + 1)
        let coverage = Double(matched) / Double(total)
        let concentration = aligned / mass
        guard let start = firstBeat, matched >= 6, coverage >= 0.36, concentration >= 0.16 else { return nil }
        let strength = 0.45 * max(0, resonance) + 0.32 * concentration + 0.23 * coverage
        guard strength >= 0.35 else { return nil }
        let confidence = min(1, strength * min(1, Double(matched) / 10))
        let candidate = BeatAnalysisResult.Candidate(
            bpm: min(searchBPM.upperBound, max(searchBPM.lowerBound, (bpm * 1000).rounded() / 1000)),
            firstBeat: (start / envelopeRate * 1000).rounded() / 1000,
            confidence: confidence, matchedBeats: matched, totalBeats: total)
        return Estimate(candidate: candidate, strength: strength)
    }
}

/// Hann-windowed, multiband spectral flux. Sum channel powers before computing
/// positive spectral changes so opposite-polarity stereo channels cannot cancel.
private final class SpectralEnvelope {
    private let rate: Double
    private let width: Int
    private let exponent: vDSP_Length
    private let fft: FFTSetup
    private var window: [Float]
    private var carry: [[Float]]
    private var origin: Int
    private var real: [Float]
    private var imaginary: [Float]
    private var samples: [Float]
    private var spectrum: [Float]
    private var power: [Float]
    private let bands: [Range<Int>]
    private var previous: [Float]
    private var frame = 0
    private(set) var flux: [Float] = []
    private(set) var peaks: [Float] = []

    /// The steepest rise of a Hann-windowed impulse precedes its center.
    var correction: Double { Double(width) / rate * BeatAnalyzer.envelopeRate / 4 - 0.5 }

    init(rate: Double, channels: Int) throws {
        self.rate = rate
        let logSize = vDSP_Length(log2(rate * 0.023).rounded())
        let size = 1 << logSize
        exponent = logSize
        width = size
        guard let setup = vDSP_create_fftsetup(logSize, FFTRadix(kFFTRadix2)) else { throw BeatAnalysisError.unsupportedFormat }
        fft = setup
        window = [Float](repeating: 0, count: size)
        vDSP_hann_window(&window, vDSP_Length(size), Int32(vDSP_HANN_NORM))
        carry = Array(repeating: [Float](repeating: 0, count: size / 2), count: channels)
        origin = -size / 2
        real = [Float](repeating: 0, count: size / 2)
        imaginary = real
        samples = window
        spectrum = real
        power = real
        var ranges: [Range<Int>] = []
        var start = 1
        while start < size / 2, Double(start) * rate / Double(size) < 15_000 {
            let end = min(size / 2, max(start + 1, Int((Double(start) * 1.20).rounded())))
            ranges.append(start..<end)
            start = end
        }
        bands = ranges
        previous = [Float](repeating: 0, count: bands.count)
    }

    deinit { vDSP_destroy_fftsetup(fft) }

    func append(_ channels: UnsafePointer<UnsafeMutablePointer<Float>>, count: Int) {
        for channel in carry.indices {
            carry[channel].append(contentsOf: UnsafeBufferPointer(start: channels[channel], count: count))
        }
        drain()
    }

    func finish() {
        for i in carry.indices { carry[i].append(contentsOf: repeatElement(Float(0), count: width / 2 - 1)) }
        drain()
    }

    private func sample(_ index: Int) -> Int {
        Int((Double(index) * rate / BeatAnalyzer.envelopeRate).rounded())
    }

    private func drain() {
        var offset = sample(frame) - width / 2 - origin
        while offset + width <= carry[0].count {
            var peak: Float = 0
            let hop = sample(frame + 1) - sample(frame)
            vDSP_vclr(&power, 1, vDSP_Length(width / 2))
            for channel in carry.indices {
                carry[channel].withUnsafeBufferPointer { input in
                    let base = input.baseAddress!.advanced(by: offset)
                    var level: Float = 0
                    vDSP_maxmgv(base.advanced(by: width / 2), 1, &level, vDSP_Length(hop))
                    peak = max(peak, level)
                    vDSP_vmul(base, 1, window, 1, &samples, 1, vDSP_Length(width))
                }
                transform()
                vDSP_vadd(spectrum, 1, power, 1, &power, 1, vDSP_Length(width / 2))
            }
            peaks.append(peak.isFinite ? peak : 0)
            var rise: Float = 0
            power.withUnsafeBufferPointer { values in
                for (index, band) in bands.enumerated() {
                    var sum: Float = 0
                    vDSP_sve(values.baseAddress!.advanced(by: band.lowerBound), 1, &sum, vDSP_Length(band.count))
                    let amplitude = sqrt(max(0, sum / Float(band.count)))
                    rise += max(0, amplitude - previous[index])
                    previous[index] = amplitude
                }
            }
            flux.append(rise.isFinite ? rise : 0)
            frame += 1
            offset += hop
        }
        for i in carry.indices { carry[i].removeFirst(offset) }
        origin += offset
    }

    private func transform() {
        real.withUnsafeMutableBufferPointer { re in
            imaginary.withUnsafeMutableBufferPointer { im in
                var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                samples.withUnsafeBytes { raw in
                    let src = raw.bindMemory(to: DSPComplex.self)
                    vDSP_ctoz(src.baseAddress!, 2, &split, 1, vDSP_Length(width / 2))
                }
                vDSP_fft_zrip(fft, &split, 1, exponent, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &spectrum, 1, vDSP_Length(width / 2))
            }
        }
    }
}

/// The same grid drives both the overlay and click preview. No count-in precedes beat one.
struct AnalyzedBeatGrid: Equatable, Sendable {
    let bpm: Double
    let firstBeat: Double
    var interval: Double { 60 / bpm }

    init?(bpm: Double, firstBeat: Double, duration: Double) {
        guard (1.0...600.0).contains(bpm), duration.isFinite, duration > 0,
              firstBeat >= 0, firstBeat < duration else { return nil }
        self.bpm = bpm
        self.firstBeat = firstBeat
    }

    func beats(in range: Range<Double>) -> [Double] {
        guard range.lowerBound.isFinite, range.upperBound.isFinite, range.upperBound > firstBeat else { return [] }
        let end = min(BeatAnalyzer.maximumSeconds, range.upperBound)
        guard end > max(firstBeat, range.lowerBound) else { return [] }
        let first = Int(max(0, ceil((range.lowerBound - firstBeat) / interval - 1e-9)))
        let pastLast = Int(ceil((end - firstBeat) / interval - 1e-9))
        return (first..<max(first, pastLast)).map { firstBeat + Double($0) * interval }
    }
}

extension BeatAnalyzer {
    /// Make a short, in-memory preview only in response to a user action. No device is
    /// opened here and the original audio is never rewritten. Each click is placed
    /// from its absolute timestamp to avoid cumulative rounding errors.
    static func preview(url: URL, range: Range<Double>, grid: AnalyzedBeatGrid?) throws -> AVAudioPCMBuffer {
        try Task.checkCancellation()
        guard url.isFileURL, range.lowerBound >= 0, range.upperBound <= maximumSeconds,
              range.upperBound > range.lowerBound, range.upperBound - range.lowerBound <= 8.001 else {
            throw BeatAnalysisError.unreadable
        }
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        let rate = format.sampleRate
        guard (8_000...192_000).contains(rate), (1...8).contains(format.channelCount) else {
            throw BeatAnalysisError.unsupportedFormat
        }
        let start = Int64((range.lowerBound * rate).rounded())
        let count = min(file.length, Int64((range.upperBound * rate).rounded())) - start
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else {
            throw BeatAnalysisError.unreadable
        }
        file.framePosition = start
        try file.read(into: buffer, frameCount: buffer.frameCapacity)
        try Task.checkCancellation()
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { throw BeatAnalysisError.unreadable }
        let length = Int(buffer.frameLength)
        let times = grid?.beats(in: range) ?? []
        var gain: Float = 0.65
        for c in 0..<Int(format.channelCount) {
            try Task.checkCancellation()
            vDSP_vsmul(data[c], 1, &gain, data[c], 1, vDSP_Length(length))
            for time in times {
                let offset = Int((time * rate).rounded()) - Int(start)
                guard offset >= 0, offset < length else { continue }
                for i in 0..<min(Int(rate * 0.032), length - offset) {
                    let t = Double(i) / rate
                    data[c][offset + i] += Float(0.24 * sin(2 * .pi * 1320 * t) * exp(-185 * t))
                }
            }
        }
        return buffer
    }
}
