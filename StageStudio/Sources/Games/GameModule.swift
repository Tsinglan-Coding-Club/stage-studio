import AppKit
import SwiftUI

typealias GameDrawing = (CGContext) -> Void

struct GameTemplate: Identifiable {
    let id: String
    let name: String
    let detail: String
    let musicFile: String?
    var englishName: String?
    var englishDetail: String?
    var offersVisuals = false
    // 练习模板可以共用配乐文件，在新工程中采用独立的素材名称。
    var musicDisplayName: String?

    // 名称写入新建页面，模板库单独显示本地化文案。
    var displayName: String { L(name, englishName ?? name) }
    var displayDetail: String { L(detail, englishDetail ?? detail) }
    var searchKeywords: String { [name, detail, englishName, englishDetail].compactMap { $0 }.joined(separator: " ") }
}
struct GameSlot: Identifiable {
    let id: String
    let logName: String
    private let englishName: String?

    init(id: String, name: String, englishName: String? = nil) {
        self.id = id
        self.logName = name
        self.englishName = englishName
    }

    var name: String { L(logName, englishName ?? logName) }
    var searchKeywords: String { [id, logName, englishName].compactMap { $0 }.joined(separator: " ") }
}
struct GameSignal: Equatable {
    var name: String
    var time: Double
    var player: Int?
    var detail: String?
    var errorMS: Double? = nil
    var bar: Int? = nil
}
struct GamePresentation {
    var status: String
    var score = ""
    /// 观众画面与日志不跟随操作台语言。符号或纯数字成绩可直接沿用 score。
    var originalScore: String?
    var audienceScore: String { originalScore ?? score }
    var feedback: String?
    var result: GameResult?
    var draw: GameDrawing
    var playerStatuses: [String] = []
    var positionLabel: String?
    var waitingForStart = false
}
/// 类型把已经换算好的选段交给宿主。音频文件位置和连续的排练时钟使用秒，独立于帧率。
struct GameExcerpt: Equatable {
    let startTime: Double
    let endTime: Double
    let preparationSeconds: Double
    let playingSeconds: Double
    let cycleSeconds: Double
    let rate: Double
    let repeatCount: Int
    var elapsedAtEnd: Double? {
        guard repeatCount > 0 else { return nil }
        return Double(repeatCount - 1) * cycleSeconds + preparationSeconds + playingSeconds
    }
}
struct GameRun {
    let runtime: GameRuntime
    /// 仅局部排练可改变起点。正常进页和人工重试都从 0 开始。
    var startTime: Double = 0
    var excerpt: GameExcerpt?
}
struct GameContext {
    var musicDuration: Double?
    var localInputOffsetMS = 0.0
    var selectedPlayer = 0
    var previewState: String?
    var image: (UUID) -> NSImage?
}
struct GameEditorContext {
    var music: URL?
    var tool = 0
    var localInputOffsetMS = 0.0
    var apply: (GameDocument) -> Void
    var tryExcerpt: ((GameDocument) -> Void)? = nil
    var musicTitle: String?
    var changeMusic: (() -> Void)?
    var isActive = true
    var submissionID: UUID?
    var scoreReviewTarget: ScoreReviewTarget?
    var onDirtyChange: ((Bool) -> Void)?
    var onRecoveryChange: ((RhythmConfig, Int, String, String) -> Void)?
    var onClose: (() -> Void)?
}

/// 每次进页创建新实例。输入和时钟使用同一页的媒体秒数；宿主排他地消费事件。
protocol GameRuntime: AnyObject {
    var playerCount: Int { get }
    var presentation: GamePresentation { get }
    func advance(to seconds: Double)
    func press(player: Int, at seconds: Double)
    func drainSignals() -> [GameSignal]
}

protocol GameModule {
    func localizeNewSlide(_ original: StagePage, template: GameTemplate) throws -> StagePage
    func cueLanguage(in game: GameDocument) -> StageCueLanguage
    var availableToAuthors: Bool { get }
    var inputHelp: String { get }
    var searchKeywords: String { get }
    var defaultPageNotes: String { get }
    var version: Int { get }
    func authorPanel(model: EditorStore) -> AnyView
    func builtInImage(_ slot: String) -> NSImage?
    func builtInImageURL(_ slot: String) -> URL?
    func triggerLead(_ action: GameAction, in visuals: GameVisuals, player: Int) -> Double
    func trajectory(game: GameDocument, object: GameObject, action: GameAction) -> (CGPoint,CGPoint,CGPoint)?
    var metrics: [GameSlot] { get }
    var states: [GameSlot] { get }
    func defaultVisuals(for game: GameDocument) -> GameVisuals
    func musicUsesWholeSong(_ game: GameDocument) -> Bool
    func settingMusicWholeSong(_ game: GameDocument, enabled: Bool) throws -> GameDocument
    func musicFirstBeat(_ game: GameDocument) -> Double
    func settingMusicFirstBeat(_ game: GameDocument, seconds: Double) throws -> GameDocument
    func musicReplacementConcerns(_ game: GameDocument, duration: Double) -> [String]
    var id: String { get }
    var name: String { get }
    var icon: String { get }
    var templates: [GameTemplate] { get }
    var slots: [GameSlot] { get }
    var events: [GameSlot] { get }
    var editorTitle: String { get }
    var requiresMusic: Bool { get }
    var pressSound: String? { get }
    var supportsFlight: Bool { get }
    func makeDocument(template: String) throws -> GameDocument
    func describe(_ game: GameDocument) -> String
    func validation(_ game: GameDocument, duration: Double?) throws
    func validation(_ game: GameDocument, duration: Double?, local: Bool) throws
    func replacingMusic(_ game: GameDocument, rebuild: Bool) throws -> GameDocument
    func run(_ game: GameDocument, context: GameContext, local: Bool) throws -> GameRun
    func restart(_ game: GameDocument, context: GameContext, at seconds: Double) throws -> GameRun
    func illustration(_ game: GameDocument, context: GameContext, event: String?, time: Double) -> GameDrawing
    func editor(for game: GameDocument, context: GameEditorContext) throws -> AnyView
}
extension GameModule {
    func localizeNewSlide(_ original: StagePage, template: GameTemplate) throws -> StagePage { original }
    func cueLanguage(in game: GameDocument) -> StageCueLanguage { .chinese }
    func validation(_ game: GameDocument, duration: Double?, local: Bool) throws {
        try validation(game,duration:duration)
    }
    var availableToAuthors: Bool { true }
    var inputHelp: String { L("使用设备面板分配的输入。", "Use the inputs assigned in Devices & Output.") }
    var searchKeywords: String { name }
    var defaultPageNotes: String { inputHelp }
    var version: Int { 1 }
    func authorPanel(model: EditorStore) -> AnyView { AnyView(EmptyView()) }
    func builtInImage(_ slot: String) -> NSImage? { nil }
    func builtInImageURL(_ slot: String) -> URL? { nil }
    func triggerLead(_ action: GameAction, in visuals: GameVisuals, player: Int) -> Double { 0 }
    func trajectory(game: GameDocument, object: GameObject, action: GameAction) -> (CGPoint,CGPoint,CGPoint)? { nil }
    var metrics: [GameSlot] { [] }
    var states: [GameSlot] { [] }
    func defaultVisuals(for game: GameDocument) -> GameVisuals { GameVisuals() }
    func musicUsesWholeSong(_ game: GameDocument) -> Bool { false }
    func settingMusicWholeSong(_ game: GameDocument, enabled: Bool) throws -> GameDocument { game }
    func musicFirstBeat(_ game: GameDocument) -> Double { 0 }
    func settingMusicFirstBeat(_ game: GameDocument, seconds: Double) throws -> GameDocument { game }
    func musicReplacementConcerns(_ game: GameDocument, duration: Double) -> [String] {
        do { try validation(game, duration: duration); return [] }
        catch { return [error.localizedDescription] }
    }
    func restart(_ game: GameDocument, context: GameContext, at seconds: Double) throws -> GameRun {
        let fresh = try run(game, context: context, local: false)
        let origin = seconds - fresh.startTime
        return GameRun(runtime: RelativeGameRuntime(runtime: fresh.runtime, origin: origin), startTime: seconds)
    }
    var supportsFlight: Bool { false }
    var requiresMusic: Bool { false }
    var pressSound: String? { nil }
    var slots: [GameSlot] { [] }
    func replacingMusic(_ game: GameDocument, rebuild: Bool) throws -> GameDocument { game }
}
struct GameRegistry {
    let modules: [GameModule]
    // 正式模块只在此登记；测试目标在同一列表后追加验证用类型。
    static let builtInModules: [GameModule] = [ClapGameModule()]
    #if STUDIO_TEST
    static var standard = GameRegistry(modules: builtInModules + [StarGameModule(), ColorCueModule()])
    #else
    static let standard = GameRegistry(modules: builtInModules)
    #endif
    func module(_ id: String) -> GameModule? { modules.first { $0.id == id } }
    func require(_ id: String) throws -> GameModule {
        guard let module = module(id) else {
            throw StudioError.invalid(L("缺少游戏类型「\(id)」。原始设置已保留，可安装对应类型后重开，或从控制台跳过本页。",
                                        "Game type “\(id)” is missing. Your settings are preserved. Install the game type and reopen the show, or skip this slide in the Show Console."))
        }
        return module
    }
}

enum GameTypography {
    static func center(_ text: String, y: Double, size: CGFloat, color: NSColor, width: CGFloat = 2200) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let face = NSFont.systemFont(ofSize: size, weight: .bold)
        let font = NSFont(descriptor: face.fontDescriptor.withDesign(.rounded) ?? face.fontDescriptor, size: size) ?? face
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
        (text as NSString).draw(in: CGRect(x: (2560 - width) / 2, y: y, width: width, height: size * 1.55), withAttributes: attributes)
    }
}


/// 复用音乐位置时，无独立音乐时钟的游戏仍从自己的时间零点重新运行。
private final class RelativeGameRuntime: GameRuntime {
    let runtime: GameRuntime
    let origin: Double
    init(runtime: GameRuntime, origin: Double) { self.runtime = runtime; self.origin = origin }
    var playerCount: Int { runtime.playerCount }
    var presentation: GamePresentation { runtime.presentation }
    func advance(to seconds: Double) { runtime.advance(to: max(0, seconds - origin)) }
    func press(player: Int, at seconds: Double) {
        guard seconds >= origin else { return }
        runtime.press(player: player, at: seconds - origin)
    }
    func drainSignals() -> [GameSignal] {
        runtime.drainSignals().map { value in var item = value; item.time += origin; return item }
    }
}
