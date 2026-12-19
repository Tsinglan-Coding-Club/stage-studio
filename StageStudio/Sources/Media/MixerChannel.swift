import AVFoundation
import Accelerate
import AudioToolbox
import os

/// 音量仍由图层的 volume 保存，旧文稿没有 mix 时使用居中的原声。
struct ChannelMix: Codable, Equatable {
    var muted = false
    var solo = false
    var pan = 0.0

    var participatesInSolo: Bool { solo && !muted }
    func isSuppressed(anySolo: Bool) -> Bool { muted || (anySolo && !solo) }
    func applyPan(to node: AVAudioPlayerNode) {
        let value = Float(pan)
        if node.pan != value { node.pan = value }
    }
}

extension ChannelMix {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        muted = try values.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        solo = try values.decodeIfPresent(Bool.self, forKey: .solo) ?? false
        pan = try values.decodeIfPresent(Double.self, forKey: .pan) ?? 0
    }
}

/// 只读快照。gain 是推子、包络、独奏和总线作用后的增益，level 是波形峰值估计，
/// 两者都不能代替声卡输出或现场声压实测。静音排练可检查增益而不会启动设备。
struct MixerChannel: Identifiable, Equatable {
    let id: UUID
    let title: String
    let kind: MediaKind
    let volume: Double
    let mix: ChannelMix
    let active: Bool
    let hasAudio: Bool
    let suppressed: Bool
    let gain: Double
    let level: Double
}

extension MediaCue {
    mutating func setMix(volume: Double, mix: ChannelMix) {
        guard volume.isFinite, mix.pan.isFinite else { return }
        self.volume = min(1, max(0, volume))
        self.mix = mix
        self.mix.pan = min(1, max(-1, mix.pan))
    }
}

extension MediaPlaybackPlan {
    func channel(at offset: Double, running: Bool, hasAudio: Bool, anySolo: Bool,
                 busGain: Double, peak: (Double) -> Double) -> MixerChannel {
        let source = sourcePosition(at: offset)
        let active = running && source != nil
        let gain = active && hasAudio ? gain(at: offset, anySolo: anySolo) * busGain : 0
        let level = gain > 0 ? source.map { min(1, max(0, peak($0) * gain)) } ?? 0 : 0
        let name = cue.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        return MixerChannel(id: cue.id,
            title: name.flatMap { $0.isEmpty ? nil : $0 } ?? cue.url.lastPathComponent,
            kind: cue.kind, volume: min(1, max(0, cue.volume)), mix: cue.mix, active: active,
            hasAudio: hasAudio, suppressed: cue.mix.isSuppressed(anySolo: anySolo),
            gain: gain, level: level)
    }
}

struct MixerPeak: Sendable {
    var left: Float = 0
    var right: Float = 0

    func level(pan: Double) -> Double {
        max(Double(left) * min(1, max(0, 1 - pan)), Double(right) * min(1, max(0, 1 + pan)))
    }

    /// 已预载的音乐、音效只读当前位置的 25 ms 短窗，不重新解码或分配整轨波形。
    static func estimate(_ buffer: AVAudioPCMBuffer, at time: Double, pan: Double) -> Double {
        let rate = buffer.format.sampleRate
        guard time.isFinite, time >= 0, time * rate < Double(buffer.frameLength) else { return 0 }
        let first = Int(time * rate)
        let count = min(Int(buffer.frameLength) - first, max(1, Int(rate * 0.025)))
        return read(buffer, first: first, count: count).level(pan: pan)
    }

    static func read(_ buffer: AVAudioPCMBuffer, first: Int, count: Int) -> MixerPeak {
        guard count > 0, let channels = buffer.floatChannelData else { return MixerPeak() }
        let stride = buffer.stride, channelCount = Int(buffer.format.channelCount)
        var peak = MixerPeak()
        for channel in 0..<channelCount {
            var value: Float = 0
            vDSP_maxmgv(channels[channel].advanced(by: first * stride), vDSP_Stride(stride), &value, vDSP_Length(count))
            guard value.isFinite else { continue }
            if channelCount != 2 || channel == 0 { peak.left = max(peak.left, value) }
            if channelCount != 2 || channel == 1 { peak.right = max(peak.right, value) }
        }
        return peak
    }
}

/// 影片原声按媒体时间从文件流式排程，画面的 AVPlayer 始终静音，避免双重输出。
/// 保留影片编辑表里的空段和裁切，同时避免再次扣除解码器已经去掉的编码前导。
final class MovieSoundtrack {
    let file: AVAudioFile
    let meter = StreamPeakMeter()
    private let ranges: [Range]
    private struct Range {
        let start: Double
        let end: Double
        let fileFrame: Int64
    }

    static func load(from asset: AVURLAsset) async throws -> MovieSoundtrack? {
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return nil }
        let segments = try await track.load(.segments)
        let mappings = segments.filter { !$0.isEmpty }.map(\.timeMapping)
        if !mappings.isEmpty { return try MovieSoundtrack(url: asset.url, mappings: mappings) }
        let range = try await track.load(.timeRange)
        guard range.duration.seconds > 0 else { return nil }
        return try MovieSoundtrack(url: asset.url, mappings: [CMTimeMapping(
            source: CMTimeRange(start: .zero, duration: range.duration), target: range)])
    }

    init(url: URL, mappings: [CMTimeMapping]) throws {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) }
        catch {
            throw MediaError.decoding(L("无法读取影片“\(url.lastPathComponent)”的原声。请转为 AAC 或 PCM 后重试。",
                                        "Can’t read the soundtrack in “\(url.lastPathComponent)”. Try AAC or PCM audio."))
        }
        let rate = file.processingFormat.sampleRate, frames = file.length
        guard frames > 0, rate.isFinite, rate > 0 else {
            throw MediaError.decoding(L("无法读取影片原声", "Can’t read the movie soundtrack."))
        }
        // 例如带剪辑信息的 MP4 常已按 packet table 去掉 AAC 前导，同样的 MOV 可能保留原始帧。
        let removed = Self.primingFrames(url)
        var ranges: [Range] = []
        for mapping in mappings {
            let start = mapping.target.start.seconds, source = mapping.source.start.seconds
            let duration = min(mapping.source.duration.seconds, mapping.target.duration.seconds)
            guard start.isFinite, source.isFinite, duration.isFinite, duration > 0,
                  let raw = Int64(exactly: (source * rate).rounded()), raw >= 0 else { continue }
            let first = max(0, raw - removed)
            guard first < frames else { continue }
            let end = start + min(duration, Double(frames - first) / rate)
            ranges.append(Range(start: start, end: end, fileFrame: first))
        }
        guard !ranges.isEmpty else { throw MediaError.decoding(L("影片原声没有有效片段", "The movie soundtrack has no valid segments.")) }
        self.file = file
        self.ranges = ranges
    }

    private static func primingFrames(_ url: URL) -> Int64 {
        var handle: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &handle) == noErr, let handle else { return 0 }
        defer { AudioFileClose(handle) }
        var info = AudioFilePacketTableInfo()
        var size = UInt32(MemoryLayout<AudioFilePacketTableInfo>.size)
        guard AudioFileGetProperty(handle, kAudioFilePropertyPacketTableInfo, &size, &info) == noErr else { return 0 }
        return max(0, Int64(info.mPrimingFrames))
    }

    func peak(at source: Double, pan: Double) -> Double {
        guard ranges.contains(where: { $0.start <= source && source < $0.end }) else { return 0 }
        return meter.peak(pan: pan)
    }

    /// 使用相对于节点起播点的绝对样本时间，空段和每圈均不累计取整误差。
    @discardableResult
    func schedule(on node: AVAudioPlayerNode, source: Double, duration: Double, timeline: Double) -> Bool {
        let rate = file.processingFormat.sampleRate
        var scheduled = false
        for range in ranges {
            let from = max(range.start, source), to = min(range.end, source + duration)
            guard from < to else { continue }
            let first = range.fileFrame + Int64(((from - range.start) * rate).rounded())
            let last = range.fileFrame + Int64(((to - range.start) * rate).rounded())
            guard last > first, let count = AVAudioFrameCount(exactly: last - first) else { continue }
            let frame = max(0, AVAudioFramePosition(((timeline + from - source) * rate).rounded()))
            node.scheduleSegment(file, startingFrame: first, frameCount: count, at: AVAudioTime(sampleTime: frame, atRate: rate))
            scheduled = true
        }
        return scheduled
    }
}

/// 只观察流式音轨的节点。回调不触碰调度队列、磁盘或界面，遇到读数冲突直接略过这一块。
final class StreamPeakMeter {
    private let meter = OSAllocatedUnfairLock(initialState: MixerPeak())
    func peak(pan: Double) -> Double { meter.withLock { $0 }.level(pan: pan) }
    func reset() { meter.withLock { $0 = MixerPeak() } }

    func observe(_ node: AVAudioPlayerNode) {
        node.installTap(onBus: 0, bufferSize: 4096, format: nil) { [meter] buffer, _ in
            let peak = MixerPeak.read(buffer, first: 0, count: Int(buffer.frameLength))
            _ = meter.withLockIfAvailable { $0 = peak }
        }
    }
}
