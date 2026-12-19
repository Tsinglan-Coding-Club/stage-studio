import Foundation

struct JSONKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

extension StagePage {
    func assetIDs(in registered: Set<UUID>) -> Set<UUID> {
        assetIDs.union(game?.privateAssetIDs(in: registered) ?? [])
    }
}

extension GameDocument {
    // 旧类型没有独立依赖表。只认登记过的完整 UUID，避免把谱音编号或文字中的编号当成素材。
    func privateAssetIDs(in registered: Set<UUID>) -> Set<UUID> {
        var ids = assetDependencies ?? []
        if !registered.isEmpty {
            settings.collectAssets(in: registered, into: &ids)
            for value in extraFields.values { value.collectAssets(in: registered, into: &ids) }
        }
        return ids
    }

    mutating func remapPrivateAssets(_ assets: [UUID: UUID]) {
        let changes = assets.filter { $0.key != $0.value }
        guard !changes.isEmpty else { return }
        assetDependencies = assetDependencies.map { Set($0.map { changes[$0] ?? $0 }) }
        settings = settings.remappingAssets(changes)
        extraFields = extraFields.mapValues { $0.remappingAssets(changes) }
    }

    // 类型可以增加字段。宿主只解读已知字段，存回时把其余字段放回原位置。
    private enum Key: String, CodingKey {
        case typeID, templateID, settings, images, hiddenSlots, sounds, flight, policies
        case effectVolume, visuals, typeVersion, assetDependencies, templateImages
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        self.init(typeID: try c.decode(String.self, forKey: .typeID),
                  templateID: try c.decode(String.self, forKey: .templateID),
                  settings: try c.decode(JSONValue.self, forKey: .settings))
        images = try c.decode([String: UUID].self, forKey: .images)
        templateImages = try c.decodeIfPresent([String: UUID].self, forKey: .templateImages)
        hiddenSlots = try c.decode(Set<String>.self, forKey: .hiddenSlots)
        sounds = try c.decode([String: UUID].self, forKey: .sounds)
        flight = try c.decode(FlightPath.self, forKey: .flight)
        policies = try c.decode([String: Settlement].self, forKey: .policies)
        effectVolume = try c.decode(Double.self, forKey: .effectVolume)
        visuals = try c.decodeIfPresent(GameVisuals.self, forKey: .visuals)
        typeVersion = try c.decodeIfPresent(Int.self, forKey: .typeVersion)
        assetDependencies = try c.decodeIfPresent(Set<UUID>.self, forKey: .assetDependencies)
        let extras = try decoder.container(keyedBy: JSONKey.self)
        for key in extras.allKeys where Key(rawValue: key.stringValue) == nil {
            extraFields[key.stringValue] = try extras.decode(JSONValue.self, forKey: key)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(typeID, forKey: .typeID)
        try c.encode(templateID, forKey: .templateID)
        try c.encode(settings, forKey: .settings)
        try c.encode(images, forKey: .images)
        try c.encodeIfPresent(templateImages, forKey: .templateImages)
        try c.encode(hiddenSlots, forKey: .hiddenSlots)
        try c.encode(sounds, forKey: .sounds)
        try c.encode(flight, forKey: .flight)
        try c.encode(policies, forKey: .policies)
        try c.encode(effectVolume, forKey: .effectVolume)
        try c.encodeIfPresent(visuals, forKey: .visuals)
        try c.encodeIfPresent(typeVersion, forKey: .typeVersion)
        try c.encodeIfPresent(assetDependencies, forKey: .assetDependencies)
        var extras = encoder.container(keyedBy: JSONKey.self)
        for (name, value) in extraFields {
            guard Key(rawValue: name) == nil else { throw StudioError.invalid(L("专属字段与宿主字段重名。", "A game-specific field has the same name as a host field.")) }
            try extras.encode(value, forKey: JSONKey(stringValue: name))
        }
    }
}

private extension JSONValue {
    func collectAssets(in registered: Set<UUID>, into ids: inout Set<UUID>) {
        func check(_ text: String) {
            if text.utf8.count == 36, let id = UUID(uuidString: text), registered.contains(id) { ids.insert(id) }
        }
        switch self {
        case .string(let text): check(text)
        case .object(let fields):
            for (key, value) in fields { check(key); value.collectAssets(in: registered, into: &ids) }
        case .array(let values):
            for value in values { value.collectAssets(in: registered, into: &ids) }
        default: break
        }
    }

    func remappingAssets(_ changes: [UUID: UUID]) -> JSONValue {
        func replace(_ text: String) -> String {
            guard text.utf8.count == 36, let id = UUID(uuidString: text), let target = changes[id] else { return text }
            return text == text.lowercased() ? target.uuidString.lowercased() : target.uuidString
        }
        switch self {
        case .string(let text): return .string(replace(text))
        case .object(let fields):
            var result: [String: JSONValue] = [:]
            for (key, value) in fields { result[replace(key)] = value.remappingAssets(changes) }
            return .object(result)
        case .array(let values): return .array(values.map { $0.remappingAssets(changes) })
        default: return self
        }
    }
}
