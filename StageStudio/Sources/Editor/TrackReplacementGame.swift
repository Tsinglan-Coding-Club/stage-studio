import Foundation

private extension GameDocument {
    /// 换曲只更新用户调整过的时间轴和局长。整份重编码会补齐旧稿默认值，
    /// 也会移除分谱、音符和旋律中当前版本尚不认识的字段。
    func editingRhythmTiming(_ change: (RhythmConfig, inout [String: JSONValue]) throws -> Void) throws -> Self {
        guard let module = GameRegistry.standard.module(typeID) as? ClapGameModule,
              dataVersion == module.version, case var .object(fields) = settings else {
            throw StudioError.invalid(L("无法修改此版本的拍掌节奏设置。", "Cannot edit this version of the Clap Rhythm settings."))
        }
        let config = try settings.read(RhythmConfig.self)
        try change(config, &fields)
        var copy = self
        copy.settings = .object(fields)
        return copy
    }
}

extension ClapGameModule {
    func musicUsesWholeSong(_ game: GameDocument) -> Bool { (try? game.settings.read(RhythmConfig.self).bars) == 0 }
    func settingMusicWholeSong(_ game: GameDocument, enabled: Bool) throws -> GameDocument {
        try game.editingRhythmTiming { config, fields in
            guard enabled != (config.bars == 0) else { return }
            let bars = enabled ? 0 : max(1, config.players.map { $0.phrase.count }.max() ?? 1,
                                             config.players.map(\.joinBar).max() ?? 1)
            fields["bars"] = .number(Decimal(bars))
        }
    }
    func musicFirstBeat(_ game: GameDocument) -> Double { (try? game.settings.read(RhythmConfig.self).firstBeat) ?? 0 }
    func settingMusicFirstBeat(_ game: GameDocument, seconds: Double) throws -> GameDocument {
        try game.editingRhythmTiming { config, fields in
            if config.firstBeat != seconds { fields["firstBeat"] = try .storing(seconds) }
        }
    }
    func musicReplacementConcerns(_ game: GameDocument, duration: Double) -> [String] {
        do { return try game.settings.read(RhythmConfig.self).replacementConcerns(duration: duration) }
        catch { return [error.localizedDescription] }
    }
}

/// 只为能提供拍掌节奏设置的游戏显示速度图，普通音轨保留独立的秒数定位。
struct ReplacementTempo: Equatable {
    var bpm: Double
    var points: [RhythmTempoPoint]
    let meter: Int
    var offsetMS: Double
    let players: Int
    let bars: Int
    init?(_ game: GameDocument) {
        guard let module = GameRegistry.standard.module(game.typeID) as? ClapGameModule,
              game.dataVersion == module.version,
              let config = try? game.settings.read(RhythmConfig.self) else { return nil }
        bpm = config.bpm
        points = config.tempoPoints
        meter = config.beatsPerBar
        offsetMS = config.offsetMS
        players = config.playerCount
        bars = config.bars
    }

    func apply(to game: GameDocument, firstBeat: Double, rebuilding: Bool) throws -> GameDocument {
        try game.editingRhythmTiming { config, fields in
            // 一次写入速度、首拍及微调，避免中间态的新首拍被旧负微调推至零秒之前。
            let offset = rebuilding ? 0 : offsetMS
            if config.bpm != bpm { fields["bpm"] = try .storing(bpm) }
            if config.firstBeat != firstBeat { fields["firstBeat"] = try .storing(firstBeat) }
            if config.offsetMS != offset { fields["offsetMS"] = try .storing(offset) }
            if config.tempoPoints != points {
                fields["tempoPoints"] = try revisedPoints(original: config.tempoPoints, raw: fields["tempoPoints"])
            }
        }
    }

    /// 速度图的拍位唯一。插入或移除变速点后，同拍位的点沿用原始记谱和扩展信息。
    private func revisedPoints(original: [RhythmTempoPoint], raw: JSONValue?) throws -> JSONValue {
        guard case let .array(values) = raw, values.count == original.count else { return try .storing(points) }
        let byPosition = Dictionary(uniqueKeysWithValues: original.indices.map { (original[$0].position, $0) })
        return .array(try points.map { point in
            guard let index = byPosition[point.position], case var .object(fields) = values[index] else {
                return try .storing(point)
            }
            let previous = original[index]
            if point.bpm != previous.bpm { fields["bpm"] = try .storing(point.bpm) }
            if point.rampToNext != previous.rampToNext { fields["rampToNext"] = .bool(point.rampToNext) }
            return .object(fields)
        })
    }

    func capacity(duration: Double, firstBeat: Double, rebuilding: Bool) -> Int? {
        guard (1...32).contains(meter), (0...86400).contains(duration),
              let map = try? RhythmTempoMap(bpm: bpm, firstBeat: firstBeat + (rebuilding ? 0 : offsetMS / 1000), points: points) else { return nil }
        let beats = map.beat(atTime: duration)
        guard beats.isFinite else { return nil }
        return max(0, Int(floor((beats + 1e-8) / Double(meter))) - 2)
    }
}
