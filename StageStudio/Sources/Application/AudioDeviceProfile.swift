import Foundation
import CoreAudio

/// 只读系统默认输出，不修改系统设备、音量或缓冲。名称不参与匹配同名声卡。
struct AudioDeviceProfile: Equatable {
    var name: String
    var uid: String?
    var sampleRate: Double?
    var bufferFrames: Int?

    var formatDescription: String {
        var parts: [String] = []
        if let sampleRate, sampleRate.isFinite, sampleRate > 0 {
            parts.append(sampleRate.formatted(.number.grouping(.never).precision(.fractionLength(0...1))) + " Hz")
        }
        if let bufferFrames, bufferFrames > 0 { parts.append(L("\(bufferFrames) 帧缓冲", "\(bufferFrames)-frame buffer")) }
        return parts.joined(separator: "  ·  ")
    }
    static func read() -> Self? {
        var address = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDefaultOutputDevice,
                                               mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&address,0,nil,&size,&id) == noErr,
              id != kAudioObjectUnknown else { return nil }
        func string(_ selector: AudioObjectPropertySelector) -> String? {
            address.mSelector = selector
            var value: Unmanaged<CFString>?
            var n = UInt32(MemoryLayout.size(ofValue:value))
            guard AudioObjectGetPropertyData(id,&address,0,nil,&n,&value) == noErr, let value else { return nil }
            let text = value.takeRetainedValue() as String
            return text.isEmpty ? nil : text
        }
        guard let name = string(kAudioObjectPropertyName) else { return nil }
        let uid = string(kAudioDevicePropertyDeviceUID)
        var rate = Float64(0), frames: UInt32 = 0
        address.mSelector = kAudioDevicePropertyNominalSampleRate
        size = UInt32(MemoryLayout.size(ofValue:rate))
        let haveRate = AudioObjectGetPropertyData(id,&address,0,nil,&size,&rate) == noErr
        address.mSelector = kAudioDevicePropertyBufferFrameSize
        size = UInt32(MemoryLayout.size(ofValue:frames))
        let haveBuffer = AudioObjectGetPropertyData(id,&address,0,nil,&size,&frames) == noErr
        return Self(name:name,uid:uid,sampleRate:haveRate && rate.isFinite && rate > 0 ? rate : nil,
                    bufferFrames:haveBuffer && frames > 0 ? Int(frames) : nil)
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
