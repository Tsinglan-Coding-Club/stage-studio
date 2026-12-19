import Foundation

/// 场地声卡与显示／输入参数快照，按本机保存，不影响演出工程文件。
struct VenueAudioProfile: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var audioDeviceUID: String?
    var audioDeviceName: String?
    var localOffsetMS: Double
    var stretch: Bool
    var releaseDebounceMS: Int
    var updatedAt: Date = Date()
    // Optional fields preserve pre-1.5 snapshots; absent fields leave current settings intact.
    var audienceDisplayID: UInt32? = nil
    var safeArea: Bool? = nil
    var edgeMask: StageEdgeMask? = nil
    var controllerButton: Int? = nil
    var capturesAudienceDisplay: Bool? = nil
}

enum VenueProfileStore {
    static let defaultsKey = "StageStudio.venueAudioProfiles.v1"

    static func load(defaults: UserDefaults = .standard) -> [VenueAudioProfile] {
        guard let data = defaults.data(forKey: defaultsKey),
              let profiles = try? JSONDecoder().decode([VenueAudioProfile].self, from: data) else {
            return []
        }
        return profiles.sorted { $0.updatedAt > $1.updatedAt }
    }

    static func save(_ profiles: [VenueAudioProfile], defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        defaults.set(data, forKey: defaultsKey)
    }

    @discardableResult
    static func upsert(_ profile: VenueAudioProfile, defaults: UserDefaults = .standard) -> [VenueAudioProfile] {
        var list = load(defaults: defaults)
        var updated = profile
        updated.updatedAt = Date()
        if let index = list.firstIndex(where: { $0.id == updated.id }) {
            list[index] = updated
        } else {
            list.insert(updated, at: 0)
        }
        save(list, defaults: defaults)
        return list.sorted { $0.updatedAt > $1.updatedAt }
    }

    @discardableResult
    static func delete(id: UUID, defaults: UserDefaults = .standard) -> [VenueAudioProfile] {
        var list = load(defaults: defaults)
        list.removeAll { $0.id == id }
        save(list, defaults: defaults)
        return list
    }

    @MainActor
    static func capture(name: String, from model: EditorStore, audioProfile: AudioDeviceProfile?,
                        existingID: UUID? = nil) -> VenueAudioProfile {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? (audioProfile?.name ?? L("未命名场地", "Untitled Venue")) : trimmed
        let offset = model.localCalibration.value(for: audioProfile)
        let debounce = model.hub?.releaseDebounceMS ?? 40
        return VenueAudioProfile(
            id: existingID ?? UUID(),
            name: title,
            audioDeviceUID: audioProfile?.uid ?? model.preferredAudioUID,
            audioDeviceName: audioProfile?.name,
            localOffsetMS: offset,
            stretch: model.stretch,
            releaseDebounceMS: debounce,
            updatedAt: Date(),
            audienceDisplayID: model.displayNumber,
            safeArea: model.safeArea,
            edgeMask: model.stageGuides.edgeMask,
            controllerButton: model.hub?.button ?? model.button,
            capturesAudienceDisplay: true
        )
    }

    @MainActor
    static func apply(_ profile: VenueAudioProfile, to model: EditorStore) {
        model.preferredAudioUID = profile.audioDeviceUID
        model.stretch = profile.stretch
        if profile.capturesAudienceDisplay == true { model.displayNumber = profile.audienceDisplayID }
        if let safeArea = profile.safeArea { model.safeArea = safeArea }
        if var mask = profile.edgeMask {
            mask.clamp()
            model.stageGuides.edgeMask = mask
        }
        if let button = profile.controllerButton, button >= 0 {
            model.button = button
            model.hub?.button = button
        }
        if let uid = profile.audioDeviceUID, !uid.isEmpty {
            let route = AudioDeviceProfile(name: profile.audioDeviceName ?? uid, uid: uid,
                                           sampleRate: nil, bufferFrames: nil)
            model.localCalibration.set(profile.localOffsetMS, for: route)
            model.saveCalibration?(model.localCalibration)
        }
        if let hub = model.hub {
            hub.releaseDebounceMS = profile.releaseDebounceMS
        }
    }
}
