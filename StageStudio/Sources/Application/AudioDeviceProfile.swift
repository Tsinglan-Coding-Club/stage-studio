import Foundation
import AVFoundation
import AudioToolbox
import CoreAudio

/// 只读系统输出设备列表，不修改系统设备、音量或缓冲。名称不参与匹配同名声卡。
struct AudioDeviceProfile: Equatable, Identifiable {
    var name: String
    var uid: String?
    var sampleRate: Double?
    var bufferFrames: Int?
    var deviceID: AudioDeviceID? = nil

    var id: String { uid ?? (deviceID.map { "id:\($0)" } ?? name) }

    var formatDescription: String {
        var parts: [String] = []
        if let sampleRate, sampleRate.isFinite, sampleRate > 0 {
            parts.append(sampleRate.formatted(.number.grouping(.never).precision(.fractionLength(0...1))) + " Hz")
        }
        if let bufferFrames, bufferFrames > 0 { parts.append(L("\(bufferFrames) 帧缓冲", "\(bufferFrames)-frame buffer")) }
        return parts.joined(separator: "  ·  ")
    }

    static func read() -> Self? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return nil }
        return read(deviceID: id)
    }

    static func availableOutputs() -> [AudioDeviceProfile] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
              size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = Array(repeating: AudioDeviceID(kAudioObjectUnknown), count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else {
            return []
        }
        return ids.compactMap { id -> AudioDeviceProfile? in
            guard hasOutputChannels(id) else { return nil }
            return read(deviceID: id)
        }
    }

    struct Route: Equatable {
        var preferredUID: String?
        var output: AudioDeviceProfile?
        var missingPreferred: Bool
        var warning: String? {
            guard missingPreferred else { return nil }
            let name = output?.name ?? L("无可用输出", "No available output")
            return L("首选声卡已断开；系统默认：\(name)。已阻止自动回退，请在设备面板明确选择输出。",
                     "Preferred output disconnected; system default: \(name). Automatic fallback is blocked. Choose an output in Devices.")
        }
    }

    static func route(preferredUID: String?, outputs: [AudioDeviceProfile], defaultOutput: AudioDeviceProfile?) -> Route {
        guard let uid = preferredUID, !uid.isEmpty else {
            return Route(preferredUID: nil, output: defaultOutput, missingPreferred: false)
        }
        let selected = outputs.first { $0.uid == uid }
        return Route(preferredUID: uid, output: selected ?? defaultOutput, missingPreferred: selected == nil)
    }

    static func route(preferredUID: String?) -> Route {
        route(preferredUID: preferredUID, outputs: availableOutputs(), defaultOutput: read())
    }

    static func resolve(preferredUID: String?) -> AudioDeviceProfile? {
        let route = route(preferredUID: preferredUID)
        return route.missingPreferred ? nil : route.output
    }

    static func deviceID(forUID uid: String) -> AudioDeviceID? {
        guard !uid.isEmpty else { return nil }
        return availableOutputs().first(where: { $0.uid == uid })?.deviceID
    }

    private static func hasOutputChannels(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                                 mScope: kAudioDevicePropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return false }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return false }
        let buffers = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return buffers.contains { $0.mNumberChannels > 0 }
    }

    private static func read(deviceID id: AudioDeviceID) -> Self? {
        guard id != kAudioObjectUnknown else { return nil }
        var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        func string(_ selector: AudioObjectPropertySelector) -> String? {
            address.mSelector = selector
            var value: Unmanaged<CFString>?
            var n = UInt32(MemoryLayout.size(ofValue: value))
            guard AudioObjectGetPropertyData(id, &address, 0, nil, &n, &value) == noErr, let value else { return nil }
            let text = value.takeRetainedValue() as String
            return text.isEmpty ? nil : text
        }
        guard let name = string(kAudioObjectPropertyName) else { return nil }
        let uid = string(kAudioDevicePropertyDeviceUID)
        var rate = Float64(0), frames: UInt32 = 0
        address.mSelector = kAudioDevicePropertyNominalSampleRate
        var size = UInt32(MemoryLayout.size(ofValue: rate))
        let haveRate = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &rate) == noErr
        address.mSelector = kAudioDevicePropertyBufferFrameSize
        size = UInt32(MemoryLayout.size(ofValue: frames))
        let haveBuffer = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &frames) == noErr
        return Self(name: name, uid: uid, sampleRate: haveRate && rate.isFinite && rate > 0 ? rate : nil,
                    bufferFrames: haveBuffer && frames > 0 ? Int(frames) : nil, deviceID: id)
    }
}

/// 独立短音测试器，用于核对所选输出设备的左右声道与拍掌声。
final class AudioOutputTester {
    enum Tone { case left, right, clap }

    private var engine: AVAudioEngine?
    private var node: AVAudioPlayerNode?
    private var stopWork: DispatchWorkItem?

    deinit { stop() }

    func play(_ tone: Tone, preferredUID: String?) throws {
        stop()
        guard let resolved = AudioDeviceProfile.resolve(preferredUID: preferredUID) else {
            throw StudioError.invalid(AudioDeviceProfile.route(preferredUID: preferredUID).warning ??
                L("没有可用的音频输出设备。", "No audio output device is available."))
        }
        let engine = AVAudioEngine()
        if let preferredUID, !preferredUID.isEmpty {
            guard let id = resolved.deviceID, let audioUnit = engine.outputNode.audioUnit else {
                throw StudioError.invalid(L("无法初始化所选音频输出。", "Cannot initialize the selected audio output."))
            }
            var target = id
            let status = AudioUnitSetProperty(audioUnit,
                                              kAudioOutputUnitProperty_CurrentDevice,
                                              kAudioUnitScope_Global,
                                              0,
                                              &target,
                                              UInt32(MemoryLayout<AudioDeviceID>.size))
            guard status == noErr else {
                throw StudioError.invalid(L("无法切换音频输出设备（\(status)）。", "Could not switch audio output device (\(status))."))
            }
        }
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let buffer: AVAudioPCMBuffer
        let duration: Double
        switch tone {
        case .left:
            buffer = Self.makeSine(frequency: 440, duration: 0.35, leftGain: 0.45, rightGain: 0, format: format)
            duration = 0.45
        case .right:
            buffer = Self.makeSine(frequency: 660, duration: 0.35, leftGain: 0, rightGain: 0.45, format: format)
            duration = 0.45
        case .clap:
            let mono = MediaDeck.makeClap()
            buffer = Self.stereo(from: mono, format: format)
            duration = Double(mono.frameLength) / mono.format.sampleRate + 0.15
        }
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.prepare()
        try engine.start()
        self.engine = engine
        self.node = player
        player.scheduleBuffer(buffer)
        player.play()
        let work = DispatchWorkItem { [weak self] in self?.stop() }
        stopWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    /// One prepared engine and one host-time anchor for the whole calibration run.
    /// Anchor is the render schedule, not measured acoustic arrival at the performer.
    func scheduleCalibration(preferredUID: String?, interval: Double, beats: Int) throws -> Double {
        stop()
        guard let output = AudioDeviceProfile.resolve(preferredUID: preferredUID),
              let id = output.deviceID else {
            throw StudioError.invalid(AudioDeviceProfile.route(preferredUID: preferredUID).warning ??
                L("没有可用的音频输出设备。", "No audio output device is available."))
        }
        let engine = AVAudioEngine()
        guard let unit = engine.outputNode.audioUnit else {
            throw StudioError.invalid(L("音频输出无法初始化。", "Cannot initialize audio output."))
        }
        var target = id
        let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global, 0, &target, UInt32(MemoryLayout<AudioDeviceID>.size))
        guard status == noErr else {
            throw StudioError.invalid(L("音频输出绑定失败（\(status)）。", "Audio output binding failed (\(status))."))
        }
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let click = Self.stereo(from: MediaDeck.makeClap(), format: format)
        let framesPerBeat = Int((interval * format.sampleRate).rounded())
        let count = framesPerBeat * beats
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        for channel in 0..<2 {
            let samples = buffer.floatChannelData![channel]
            samples.initialize(repeating: 0, count: count)
            for beat in 0..<beats {
                samples.advanced(by: beat * framesPerBeat).update(from: click.floatChannelData![channel],
                    count: min(framesPerBeat, Int(click.frameLength)))
            }
        }
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.prepare()
        try engine.start()
        self.engine = engine
        node = player
        let anchor = AVAudioTime.hostTime(forSeconds: ProcessInfo.processInfo.systemUptime + 0.3)
        player.scheduleBuffer(buffer)
        player.play(at: AVAudioTime(hostTime: anchor))
        return AVAudioTime.seconds(forHostTime: anchor)
    }

    func stop() {
        stopWork?.cancel()
        stopWork = nil
        node?.stop()
        engine?.stop()
        node = nil
        engine = nil
    }

    private static func makeSine(frequency: Double, duration: Double, leftGain: Float, rightGain: Float, format: AVAudioFormat) -> AVAudioPCMBuffer {
        let count = Int((format.sampleRate * duration).rounded())
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        let left = buffer.floatChannelData![0]
        let right = buffer.floatChannelData![1]
        let fadeFrames = max(1, Int(format.sampleRate * 0.015))
        for i in 0..<count {
            let phase = 2 * Double.pi * frequency * Double(i) / format.sampleRate
            let fadeIn = min(1, Double(i) / Double(fadeFrames))
            let fadeOut = min(1, Double(count - 1 - i) / Double(fadeFrames))
            let env = Float(min(fadeIn, fadeOut))
            let sample = Float(sin(phase)) * env
            left[i] = sample * leftGain
            right[i] = sample * rightGain
        }
        return buffer
    }

    private static func stereo(from mono: AVAudioPCMBuffer, format: AVAudioFormat) -> AVAudioPCMBuffer {
        let count = Int(mono.frameLength)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        let src = mono.floatChannelData![0]
        let left = buffer.floatChannelData![0]
        let right = buffer.floatChannelData![1]
        for i in 0..<count {
            left[i] = src[i]
            right[i] = src[i]
        }
        return buffer
    }
}

/// 每台设备独立记录实地测得的额外补偿。舞台硬件和输入传输时间不能由缓冲帧数推断。
struct LocalInputCalibration: Equatable {
    private static let key = "Muxu.OutputInputCompensationMS.v1"
    private(set) var values: [String: Double] = [:]
    static let range = -1000.0...1000.0
    init(defaults: UserDefaults? = nil) {
        guard let saved = defaults?.dictionary(forKey:Self.key) as? [String:Double] else { return }
        values = saved.filter { !$0.key.isEmpty && $0.value.isFinite && Self.range.contains($0.value) }
    }
    func value(for output: AudioDeviceProfile?) -> Double {
        output?.uid.flatMap { values[$0] } ?? 0
    }
    mutating func set(_ correction: Double, for output: AudioDeviceProfile?) {
        guard let id = output?.uid, !id.isEmpty, correction.isFinite, Self.range.contains(correction) else { return }
        if correction == 0 { values.removeValue(forKey:id) }
        else { values[id] = correction }
    }
    func save(to defaults: UserDefaults) { defaults.set(values,forKey:Self.key) }
}
