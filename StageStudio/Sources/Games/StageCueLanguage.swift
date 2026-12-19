import Foundation

/// 游戏页自带的观众提示语言，始终随游戏副本保存。既有游戏未设置时使用原始中文。
enum StageCueLanguage: String, Codable, CaseIterable {
    case chinese = "zh-Hans"
    case english = "en"
    func text(_ zh: String, _ en: String) -> String { self == .english ? en : zh }
    func title(for result: GameResult) -> String {
        if self == .chinese { return result.audienceTitle }
        switch result {
        case .success: return "Success"
        case .failure: return "Round over"
        case .unstarted: return "No start"
        case .aborted: return "Round stopped"
        }
    }
}

extension RhythmConfig {
    var cues: StageCueLanguage { cueLanguage ?? .chinese }
}

extension ClapGameModule {
    func cueLanguage(in game: GameDocument) -> StageCueLanguage {
        // 控制台和结算预览逐帧调用。无需每次重新解码整份分谱。
        guard case let .object(settings) = game.settings, case let .string(code) = settings["cueLanguage"] else { return .chinese }
        return StageCueLanguage(rawValue: code) ?? .chinese
    }

    /// 只在插入新的内置游戏时选择英文模板。不改写导入、粘贴或从磁盘打开的游戏。
    func localizeNewSlide(_ original: StagePage, template: GameTemplate) throws -> StagePage {
        guard StudioLanguage.isEnglish, let game = original.game else { return original }
        var slide = original
        slide.game = try ExampleShow.englishGame(game)
        slide.name = template.displayName
        for index in slide.layers.indices {
            switch slide.layers[index].kind {
            case .game: slide.layers[index].name = template.displayName
            case .music: slide.layers[index].name = template.displayName + " · Backing Track"
            default: break
            }
        }
        slide.notes = "After the first beat, press a controller button or J, K, or L to start. Press R to replay the slide."
        return slide
    }
}

extension EditorStore {
    func setAudienceLanguage(_ language: StageCueLanguage, on source: UUID) {
        guard player == nil, source == pageID, var game = page.game, game.typeID == ClapGameModule().id,
              !(page.layers.first(where: { $0.kind == .game })?.locked ?? true) else { return }
        // 直接更改单个 JSON 字段，避免在单纯切换提示语时重写旧谱面或未知的扩展字段。
        guard case var .object(settings) = game.settings, gameModule?.cueLanguage(in: game) != language else { return }
        if language == .chinese { settings.removeValue(forKey: "cueLanguage") }
        else { settings["cueLanguage"] = .string(language.rawValue) }
        game.settings = .object(settings)
        updatePage(L("更改观众提示语言", "Change Audience Cues")) { $0.game = game }
    }
}
