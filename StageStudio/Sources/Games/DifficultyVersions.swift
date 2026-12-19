import Foundation

/// 启用的版本只在 game.settings 保存一份。分谱编辑器、排练和演出始终读写同一份数据。
struct DifficultySet: Codable, Equatable {
    struct Version: Codable, Equatable, Identifiable {
        var id: UUID
        var name: String
        /// 仅非当前版本有值。按原 JSON 存放，保留旧谱面未填写的默认值与音符扩展字段。
        var fields: [String: JSONValue]?
    }
    var activeID: UUID
    var versions: [Version]
    var activeName: String? { versions.first { $0.id == activeID }?.name }
}

extension StagePage {
    var supportsDifficulties: Bool {
        guard let game, let module = GameRegistry.standard.module(game.typeID) as? ClapGameModule,
              game.dataVersion == module.version, case .object = game.settings else { return false }
        return true
    }
    var difficultyName: String { difficultySet?.activeName ?? L("原版", "Original") }
    var difficultyCount: Int { difficultySet?.versions.count ?? (supportsDifficulties ? 1 : 0) }

    /// 已启用版本交给原有播放计划检查。未启用的草稿换曲后仍可修订，不阻止当前版本开演。
    func difficultyWarnings(duration: Double?) -> [String] {
        guard supportsDifficulties, difficultySet != nil else { return [] }
        do {
            let draft = try DifficultyDraft(page: self, duration: duration)
            return draft.versions.filter { $0.id != draft.activeID }.flatMap { version in
                version.warnings.map {
                    L("未启用的难度「\(version.name)」", "Inactive difficulty “\(version.name)”") + " · " + $0
                }
            }
        } catch { return [error.localizedDescription] }
    }
}

struct DifficultyDraft {
    enum Creation: CaseIterable {
        case blank, duplicate, beginner, challenge

        var title: String {
            switch self {
            case .blank: return L("空白分谱", "Blank Score")
            case .duplicate: return L("副本", "Copy")
            case .beginner: return L("入门", "Beginner")
            case .challenge: return L("挑战", "Challenge")
            }
        }
    }

    struct Entry: Identifiable {
        let id: UUID
        var name: String
        fileprivate let fields: [String: JSONValue]
        let config: RhythmConfig?
        let warnings: [String]

        fileprivate init(id: UUID, name: String, fields: [String: JSONValue],
                         shared: [String: JSONValue], duration: Double?) {
            self.id = id
            self.name = name
            self.fields = fields
            do {
                guard fields.keys.allSatisfy(DifficultyDraft.independent.contains) else {
                    throw StudioError.invalid(L("此版本含当前软件无法处理的设置，原数据已保留。",
                                                "This version contains unsupported settings. Its data has been preserved."))
                }
                let settings = JSONValue.object(shared.merging(fields) { _, value in value })
                let config = try settings.read(RhythmConfig.self)
                self.config = config
                warnings = duration.map { config.replacementConcerns(duration: $0) } ??
                    [L("未找到可播放的伴奏，请先检查音乐。", "No playable backing track. Check the music before presenting.")]
            } catch {
                config = nil
                warnings = [error.localizedDescription]
            }
        }
    }

    /// 伴奏、首拍、速度图、波形定位、排练选区、观众语言及未知的页级设置随当前曲目。
    /// 按允许的字段拆分，避免切换旧版本时还原旧伴奏的时间轴。
    private static let independent: Set<String> = [
        "playerCount", "bars", "beatsPerBar", "players", "melody", "simultaneousStart",
        "windowMS", "inputOffsetMS", "maxMistakes", "victoryRule", "minimumAccuracy",
        "pointsPerHit", "pointsPerMistake"
    ]
    let source: StagePage
    private let original: DifficultySet
    private let duration: Double?
    private let shared: [String: JSONValue]
    private let initialPlayers: Int
    private(set) var versions: [Entry]
    private(set) var activeID: UUID
    var active: Entry { versions.first { $0.id == activeID } ?? versions[0] }

    init(page: StagePage, duration: Double?) throws {
        guard page.supportsDifficulties, let game = page.game, case let .object(settings) = game.settings else {
            throw StudioError.invalid(L("请选择受支持的拍掌节奏游戏。", "Choose a supported Clap Rhythm game."))
        }
        let id = UUID()
        let original = page.difficultySet ?? DifficultySet(activeID: id, versions: [
            .init(id: id, name: page.difficultyName, fields: nil)
        ])
        guard original.versions.contains(where: { $0.id == original.activeID }),
              Set(original.versions.map(\.id)).count == original.versions.count,
              original.versions.allSatisfy({ ($0.id == original.activeID) == ($0.fields == nil) }) else {
            throw StudioError.invalid(L("难度编号或当前版本信息不完整，已保留原始设置。请从工程历史恢复。",
                                        "The difficulty IDs or active version are inconsistent. Original settings are preserved. Restore a project version."))
        }
        let shared = settings.filter { !Self.independent.contains($0.key) }
        let live = settings.filter { Self.independent.contains($0.key) }
        let versions = original.versions.map { item in
            Entry(id: item.id, name: item.name, fields: item.fields ?? live, shared: shared, duration: duration)
        }
        guard let current = versions.first(where: { $0.id == original.activeID }), let config = current.config else {
            let explanation = versions.first { $0.id == original.activeID }?.warnings.first ?? ""
            throw StudioError.invalid(L("当前分谱无法读取。", "Cannot read the current score. ") + explanation)
        }
        self.source = page
        self.original = original
        self.duration = duration
        self.shared = shared
        initialPlayers = config.playerCount
        self.versions = versions
        activeID = original.activeID
    }

    private static func clean(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private func contains(_ name: String, except id: UUID? = nil) -> Bool {
        versions.contains { $0.id != id && Self.clean($0.name).caseInsensitiveCompare(name) == .orderedSame }
    }
    func nameIssue(_ name: String, for id: UUID) -> String? {
        let name = Self.clean(name)
        if name.isEmpty { return L("请输入难度名称。", "Enter a difficulty name.") }
        if name.rangeOfCharacter(from: .newlines) != nil {
            return L("请使用单行名称。", "Use a single line for the name.")
        }
        if contains(name, except: id) { return L("这个名称已使用，请换一个名称。", "That name is in use. Choose another.") }
        return nil
    }
    mutating func rename(_ name: String) throws {
        if let reason = nameIssue(name, for: activeID) { throw StudioError.invalid(reason) }
        guard let index = versions.firstIndex(where: { $0.id == activeID }) else { return }
        versions[index].name = Self.clean(name)
    }
    mutating func select(_ id: UUID) throws {
        guard versions.contains(where: { $0.id == id }) else {
            throw StudioError.invalid(L("找不到该难度版本。", "Difficulty version not found."))
        }
        activeID = id
    }
    var replacementAfterDeletion: Entry? {
        versions.first { $0.id != activeID && $0.id == original.activeID } ??
            versions.first { $0.id != activeID && $0.config != nil }
    }
    mutating func removeActive() throws {
        guard let next = replacementAfterDeletion else {
            throw StudioError.invalid(L("请至少保留一份可用的分谱。", "Keep at least one readable score."))
        }
        versions.removeAll { $0.id == activeID }
        activeID = next.id
    }

    mutating func add(_ creation: Creation) throws {
        let current = active
        guard var config = current.config else {
            throw StudioError.invalid(L("请先选择一份可读取的分谱。", "Choose a readable score first."))
        }
        var fields = current.fields
        if creation != .duplicate {
            config.makeDifficulty(creation)
            guard case let .object(values) = try JSONValue.storing(config) else {
                throw StudioError.invalid(L("无法生成新分谱。", "Cannot generate a new score."))
            }
            fields = values.filter { Self.independent.contains($0.key) }
        }
        let base = creation == .duplicate ? current.name + " " + creation.title : creation.title
        var name = base, number = 2
        while contains(name) { name = "\(base) \(number)"; number += 1 }
        let entry = Entry(id: UUID(), name: name, fields: fields, shared: shared, duration: duration)
        guard entry.config != nil else {
            throw StudioError.invalid(entry.warnings.first ?? L("生成的谱面无效。", "Generated score is invalid."))
        }
        versions.append(entry)
        activeID = entry.id
    }

    /// 完成时一次性折叠为可保存的页面，途中切换版本不反复移动或添加舞台图层。
    func result() throws -> StagePage {
        let selected = active
        guard var game = source.game, let config = selected.config else {
            throw StudioError.invalid(selected.warnings.first ?? L("无法启用这份分谱。", "This score cannot be activated."))
        }
        let set = DifficultySet(activeID: activeID, versions: versions.map {
            .init(id: $0.id, name: $0.name, fields: $0.id == activeID ? nil : $0.fields)
        })
        if set == original { return source }
        var page = source
        page.difficultySet = set
        if activeID != original.activeID {
            if initialPlayers != config.playerCount, let visuals = game.visuals {
                let updated = EnsembleTemplate.adapted(visuals, from: initialPlayers, to: config.playerCount)
                guard updated.valid else {
                    throw StudioError.invalid(L("切换人数需要更多图层或动作，请先清理不使用的对象。",
                                                "This player count requires more layers or actions. Remove unused objects first."))
                }
                game.visuals = updated
            }
            game.settings = .object(shared.merging(selected.fields) { _, value in value })
            page.game = game
        }
        return page
    }
}

extension RhythmConfig {
    /// 循环首音可能在首遍是起音、重回循环时却是延音。保留这些分谱及其引用者，
    /// 避免把过循环接点的同一音写成两次拍掌，或静默解除共享乐句。
    var difficultyTiedLoops: Set<Int> {
        Set(players.enumerated().compactMap { index, part in
            let end = part.repeatEndBar == 0 ? part.phrase.count : part.repeatEndBar
            guard part.repeatPhrase, part.repeatCount != 1, end > 0,
                  end <= part.phrase.count, part.phrase[end - 1].last?.tieToNext == true else { return nil }
            return part.phraseSourcePlayer ?? index
        })
    }

    fileprivate mutating func makeDifficulty(_ kind: DifficultyDraft.Creation) {
        switch kind {
        case .duplicate: return
        case .blank: melody = []
        case .beginner:
            windowMS = max(140, windowMS)
            maxMistakes = 0
            minimumAccuracy = 0
        case .challenge:
            windowMS = min(75, windowMS)
            maxMistakes = maxMistakes == 0 ? 8 : min(8, maxMistakes)
            minimumAccuracy = max(0.85, minimumAccuracy)
        }
        let meter = beatsPerBar
        while players.count < playerCount { players.append(RhythmPlayerConfig()) }
        let tiedLoops = difficultyTiedLoops
        for i in players.indices {
            let part = players[i]
            if kind == .blank {
                let rest = Array(repeating: RhythmNote(isRest: true), count: meter)
                players[i] = RhythmPlayerConfig(joinBar: part.joinBar, phrase: [rest])
            } else if !tiedLoops.contains(part.phraseSourcePlayer ?? i) {
                let score = part.phrase.isEmpty ? [Array(repeating: RhythmNote(), count: meter)] : part.phrase
                players[i].phrase = Self.arrange(score, meter: meter, kind: kind)
                players[i].nextPhrase = Self.arrange(part.nextPhrase, meter: meter, kind: kind,
                                                      incomingTie: score.last?.last?.tieToNext == true)
            }
        }
    }

    /// 入门版每个四分拍只保留首个起音，放在整拍上。挑战版平分没有延音线的长音。
    /// 保留分谱长度、共用乐句、接续与入场位置。原版的休止和跨小节延音不制造新起音。
    private static func arrange(_ bars: [[RhythmNote]], meter: Int, kind: DifficultyDraft.Creation,
                                incomingTie: Bool = false) -> [[RhythmNote]] {
        var continuation = incomingTie
        return bars.map { bar in
            var result = kind == .beginner ? Array(repeating: RhythmNote(isRest: true), count: meter) : []
            var beat = 0.0
            for note in bar {
                if kind == .beginner {
                    let slot = Int(beat)
                    if !note.isRest, !continuation, result.indices.contains(slot), result[slot].isRest {
                        result[slot] = RhythmNote(midiPitch: note.midiPitch, velocity: note.velocity, pitched: note.pitched)
                    }
                } else if !note.isRest, !continuation, !note.tieToNext, note.beats >= 1 {
                    var half = note
                    half.denominator *= 2
                    result.append(half)
                    result.append(half)
                } else {
                    result.append(note)
                }
                continuation = note.tieToNext
                beat += note.beats
            }
            return result
        }
    }
}
