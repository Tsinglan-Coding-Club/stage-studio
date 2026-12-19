import Foundation
import CoreGraphics

enum StudioError: LocalizedError, Equatable {
    case invalid(String)
    var errorDescription: String? { if case .invalid(let reason) = self { return reason }; return nil }
}

/// 游戏设置保留为 JSON 值。未安装的游戏也能随工程读取、搬移和保存。
enum JSONValue: Codable, Equatable {
    case object([String: JSONValue]), array([JSONValue]), string(String), number(Decimal), verbatimNumber(String), bool(Bool), null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Decimal.self) { self = try OpaqueGameJSON.number(from: decoder, decimal: value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if (try? decoder.unkeyedContainer()) != nil { self = .array(try container.decode([JSONValue].self)) }
        else if (try? decoder.container(keyedBy: JSONKey.self)) != nil { self = .object(try container.decode([String: JSONValue].self)) }
        else { self = try OpaqueGameJSON.number(from: decoder, decimal: nil) }
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .object(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .verbatimNumber(value): try container.encode(OpaqueGameJSON.placeholder(value, for: encoder))
        case let .bool(value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
    static func storing<T: Encodable>(_ value: T) throws -> JSONValue {
        try OpaqueGameJSON.decode(JSONValue.self, from: JSONEncoder().encode(value))
    }
    func read<T: Decodable>(_ type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: OpaqueGameJSON.encode(self, formatting: []))
    }
}

enum ProjectKind: String, Codable {
    case show, game
    var fileExtension: String { self == .show ? "stageshow" : "stagegame" }
}
struct StudioAsset: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var path: String
    var sha256: String
}

enum LayerKind: String, Codable, CaseIterable {
    case text, image, video, music, sound, game, visualizer
    var title: String {
        switch self {
        case .text: return L("文字", "Text")
        case .image: return L("图片", "Image")
        case .video: return L("视频", "Video")
        case .music: return L("音乐", "Music")
        case .sound: return L("音效", "Sound")
        case .game: return L("游戏", "Game")
        case .visualizer: return L("可视化", "Visualizer")
        }
    }
    var icon: String {
        switch self {
        case .text: return "textformat"
        case .image: return "photo"
        case .video: return "film"
        case .music: return "music.note"
        case .sound: return "waveform"
        case .game: return "gamecontroller.fill"
        case .visualizer: return "waveform.path.ecg"
        }
    }
    var isAudio: Bool { self == .music || self == .sound }
    var isMedia: Bool { self == .video || isAudio }
}
enum StageAlignment: String, Codable, CaseIterable { case left, center, right }
enum TextAnchor: String, Codable, CaseIterable { case top, middle, bottom }

/// 文本范围与 AppKit 共用 UTF-16 坐标。仅记录与文本框默认字符样式不同的部分。
struct CharacterFormat: Codable, Equatable {
    var fontName = ""
    var fontSize = 100.0
    var color = "#FFFFFF"
    var bold = false
    var italic = false
    var underline = false
    var strikethrough = false
    var tracking = 0.0
    var valid: Bool {
        (1...4096).contains(fontSize) && (-512...512).contains(tracking)
            && fontName.utf8.count <= 1024 && color.utf8.count <= 10
    }
}
struct CharacterSpan: Codable, Equatable {
    var location: Int
    var length: Int
    var format: CharacterFormat
}
struct TextDetails: Codable, Equatable {
    var italic = false
    var underline = false
    var strikethrough = false
    var tracking = 0.0
    var lineHeight = 1.0
    var anchor: TextAnchor = .top
    var autoHeight = true
    var spans: [CharacterSpan] = []
    func valid(for text: String) -> Bool {
        let count = text.utf16.count
        guard spans.count <= 65536, (0.5...5).contains(lineHeight), (-512...512).contains(tracking) else { return false }
        var end = 0
        for span in spans {
            guard span.format.valid, span.location >= end, span.length > 0, span.length <= count,
                  span.location <= count - span.length else { return false }
            end = span.location + span.length
        }
        return true
    }
}
enum TransitionKind: String, Codable, CaseIterable {
    case cut, dissolve, push, dip, wipe, cover, reveal, split, curtain, iris, zoom, blinds, magicMove
}
enum TransitionDirection: String, Codable, CaseIterable { case left, right, up, down }
enum TransitionEasing: String, Codable, CaseIterable { case linear, easeIn, easeOut, easeInOut }
enum Motion: String, Codable, CaseIterable { case none, fade, rise, slide, zoom }
enum AdvanceMode: String, Codable, CaseIterable { case manual, time, musicPosition, musicEnd, gameResult }
enum GameResult: String, Codable, CaseIterable {
    case success, failure, unstarted, aborted
    var title: String {
        switch self {
        case .success: return L("成功", "Success")
        case .failure: return L("失败", "Failure")
        case .unstarted: return L("未开局", "Not Started")
        case .aborted: return L("人工中止", "Aborted")
        }
    }
    /// 默认演出文字和操作员的语言设置彼此独立。文稿中的自定义结算文字始终优先。
    var audienceTitle: String {
        switch self {
        case .success: return "成功"
        case .failure: return "失败"
        case .unstarted: return "未开局"
        case .aborted: return "人工中止"
        }
    }
}
enum ResultAction: String, Codable, CaseIterable { case inherit, hold, next, retry, jump, waitForClap, retryRound, endShow }
enum ResultScreen: String, Codable, CaseIterable { case score, stage, black, picture, lastFrame, transition }
enum ResultAudio: String, Codable, CaseIterable { case keep, stop, fade, naturalEnd, switchMusic }
enum ResultTiming: String, Codable, CaseIterable { case immediate, delay, musicEnd, manual, musicMarker, nextClap }

struct Settlement: Codable, Equatable {
    var screen: ResultScreen = .score
    var message = ""
    var pictureID: UUID?
    var audio: ResultAudio = .keep
    var timing: ResultTiming = .delay
    var delay = 3.0
    var action: ResultAction = .inherit
    var destination: UUID?
    var fadeDuration = 1.25
    var musicID: UUID?
    var musicVolume = 1.0
    var resultSoundID: UUID?
    var resultVolume = 0.8
    var markerTime = 0.0
    var markerTrackID: UUID?
    var allowClapRestart = false
    var retryLimit = 3
    var exhaustedAction: ResultAction = .hold
    var exhaustedDestination: UUID?
    /// 0 表示不额外限制等待；曲尾仍报告未能开局。
    var startupTimeout = 0.0

    static var liveDefault: Settlement { Settlement(screen: .lastFrame, timing: .manual, action: .hold) }
    static var independentDefault: Settlement {
        Settlement(screen: .lastFrame, timing: .nextClap, action: .retryRound, allowClapRestart: true)
    }
}
extension Settlement {
    enum CodingKeys: String, CodingKey {
        case screen, message, pictureID, audio, timing, delay, action, destination
        case fadeDuration, musicID, musicVolume, resultSoundID, resultVolume, markerTime, markerTrackID
        case allowClapRestart, retryLimit, exhaustedAction, exhaustedDestination, startupTimeout
    }
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        screen = try c.decodeIfPresent(ResultScreen.self, forKey: .screen) ?? screen
        message = try c.decodeIfPresent(String.self, forKey: .message) ?? message
        pictureID = try c.decodeIfPresent(UUID.self, forKey: .pictureID)
        audio = try c.decodeIfPresent(ResultAudio.self, forKey: .audio) ?? audio
        timing = try c.decodeIfPresent(ResultTiming.self, forKey: .timing) ?? timing
        delay = try c.decodeIfPresent(Double.self, forKey: .delay) ?? delay
        action = try c.decodeIfPresent(ResultAction.self, forKey: .action) ?? action
        destination = try c.decodeIfPresent(UUID.self, forKey: .destination)
        fadeDuration = try c.decodeIfPresent(Double.self, forKey: .fadeDuration) ?? fadeDuration
        musicID = try c.decodeIfPresent(UUID.self, forKey: .musicID)
        musicVolume = try c.decodeIfPresent(Double.self, forKey: .musicVolume) ?? musicVolume
        resultSoundID = try c.decodeIfPresent(UUID.self, forKey: .resultSoundID)
        resultVolume = try c.decodeIfPresent(Double.self, forKey: .resultVolume) ?? resultVolume
        markerTime = try c.decodeIfPresent(Double.self, forKey: .markerTime) ?? markerTime
        markerTrackID = try c.decodeIfPresent(UUID.self, forKey: .markerTrackID)
        allowClapRestart = try c.decodeIfPresent(Bool.self, forKey: .allowClapRestart) ?? allowClapRestart
        retryLimit = try c.decodeIfPresent(Int.self, forKey: .retryLimit) ?? retryLimit
        exhaustedAction = try c.decodeIfPresent(ResultAction.self, forKey: .exhaustedAction) ?? exhaustedAction
        exhaustedDestination = try c.decodeIfPresent(UUID.self, forKey: .exhaustedDestination)
        startupTimeout = try c.decodeIfPresent(Double.self, forKey: .startupTimeout) ?? startupTimeout
    }
}
struct FlightPath: Codable, Equatable {
    var controlX = 0.50
    var controlY = -0.35
    var duration = 0.55
    var strength = 1.0
}

struct GameDocument: Codable, Equatable {
    var typeID: String
    var templateID: String
    var settings: JSONValue
    var images: [String: UUID] = [:]
    /// 原始矢量随文档走，用户的替换图只覆盖指定槽位。移除覆盖即可还原原图。
    var templateImages: [String: UUID]?
    var allImageIDs: Set<UUID> { Set(images.values).union((templateImages ?? [:]).values) }
    func imageID(_ slot: String) -> UUID? { images[slot] ?? templateImages?[slot] }
    var hiddenSlots: Set<String> = []
    var sounds: [String: UUID] = [:]
    var flight = FlightPath()
    var policies: [String: Settlement] = [:]
    var effectVolume = 0.8
    var visuals: GameVisuals?
    var typeVersion: Int?
    /// 类型私有素材由宿主登记，移除该类型后也能验证、复制和找回。
    var assetDependencies: Set<UUID>?
    var extraFields: [String: JSONValue] = [:]
    var dataVersion: Int { typeVersion ?? 1 }

    func policy(for result: GameResult, independent: Bool = false) -> Settlement {
        policies[result.rawValue] ?? (independent ? .independentDefault : .liveDefault)
    }
    var referencedAssets: Set<UUID> {
        allImageIDs.union(visuals?.references ?? []).union(sounds.values).union(policies.values.compactMap(\.pictureID)).union(policies.values.compactMap(\.musicID)).union(policies.values.compactMap(\.resultSoundID)).union(assetDependencies ?? [])
    }
}

/// 舞台为 2560×800 设计坐标，原点左上。位置均指图层中心。
struct StageTransform: Codable, Equatable {
    var x = 1280.0
    var y = 400.0
    var width = 960.0
    var height = 200.0
    var rotation = 0.0
    var opacity = 1.0
    static let full = StageTransform(width: 2560, height: 800)
    var rect: CGRect { CGRect(x: x - width/2, y: y - height/2, width: width, height: height) }
    var valid: Bool {
        [x, y, rotation].allSatisfy { $0.isFinite && abs($0) <= 1_000_000 } &&
        (1...51200).contains(width) && (1...51200).contains(height) && (0...1).contains(opacity)
    }
    func interpolated(to other: StageTransform, fraction: Double) -> StageTransform {
        func blend(_ a: Double, _ b: Double) -> Double { a + (b - a) * max(0, min(1, fraction)) }
        return StageTransform(x: blend(x, other.x), y: blend(y, other.y),
                              width: blend(width, other.width), height: blend(height, other.height),
                              rotation: blend(rotation, other.rotation), opacity: blend(opacity, other.opacity))
    }
}
struct LayerKeyframe: Codable, Equatable, Identifiable {
    var id = UUID()
    var time: Double
    var transform: StageTransform
    /// 指向本关键帧的区段。空值保留线性插值与直线。
    var curve: LayerCurve?
    var path: LayerPath?
}
struct StageCrop: Codable, Equatable {
    var left = 0.0, top = 0.0, right = 0.0, bottom = 0.0
    var valid: Bool {
        [left, right, top, bottom].allSatisfy { (0...1).contains($0) } &&
        left + right < 0.9999 && top + bottom < 0.9999
    }
}
struct LayerGroup: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var collapsed = false
}

struct StageLayer: Codable, Equatable, Identifiable {
    var id = UUID()
    var kind: LayerKind
    var name: String
    var assetID: UUID?
    var transform = StageTransform()
    var crop = StageCrop()
    /// nil 保留旧工程的等比适配；true 将裁切后的图片铺满对象框。
    var stretchImage: Bool?
    var locked = false
    var hidden = false
    var text = ""
    var color = "#FFFFFF"
    var fontSize = 100.0
    var fontName = ""
    var bold = true
    var alignment: StageAlignment = .center
    var start = 0.0
    var duration = 0.0
    var trimStart = 0.0
    var loop = false
    var volume = 1.0
    var fadeIn = 0.0
    var fadeOut = 0.0
    var entrance: Motion = .none
    var exit: Motion = .none
    var motionDuration = 0.6
    var keyframes: [LayerKeyframe] = []
    // 旧工程没有该字段，默认继承整框的字号、颜色和字重。
    var textDetails: TextDetails?
    var loopStart: Double?
    var loopEnd: Double?
    var loopPasses: Int?
    var continueMusic: Bool?
    var musicFirstBeat: Double?
    var musicBPM: Double?
    var mix: ChannelMix?
    var textStyleID: UUID?
    var magicKey: String?
    var magicOriginID: UUID?
    var animationTrigger: AnimationTrigger?
    var beatMotion: BeatMotion?
    var groupID: UUID?
    var visualizer: VisualizerConfig?
    var continueAcrossPages: Bool {
        get { continueMusic ?? false }
        set { continueMusic = newValue }
    }
    var loopCount: Int {
        get { loopPasses ?? 0 }
        set { loopPasses = newValue }
    }
    var characterFormat: CharacterFormat {
        get {
            let d = textDetails ?? TextDetails()
            return CharacterFormat(fontName: fontName, fontSize: fontSize, color: color, bold: bold, italic: d.italic,
                                   underline: d.underline, strikethrough: d.strikethrough, tracking: d.tracking)
        }
        set {
            fontName = newValue.fontName; fontSize = newValue.fontSize; color = newValue.color; bold = newValue.bold
            var d = textDetails ?? TextDetails()
            d.italic = newValue.italic; d.underline = newValue.underline
            d.strikethrough = newValue.strikethrough; d.tracking = newValue.tracking
            textDetails = d == TextDetails() ? nil : d
        }
    }

    /// 关键帧使用图层局部时间；第一帧前从静态姿态开始，最后一帧后保持。
    func pose(at pageTime: Double, includeMotion: Bool = true) -> StageTransform {
        let t = max(0, pageTime - start)
        var result = transform
        var previous = 0.0
        for frame in keyframes.sorted(by: { $0.time < $1.time }) {
            if frame.time > t {
                result = frame.interpolated(from: result, fraction: (t - previous) / (frame.time - previous))
                break
            }
            result = frame.transform
            previous = frame.time
        }
        guard includeMotion, motionDuration > 0 else { return result }
        func apply(_ motion: Motion, progress p: Double, direction: Double) {
            guard motion != .none, p < 1 else { return }
            let u = max(0, p), s = 1 - u * u * (3 - 2 * u)
            result.opacity *= 1 - s
            switch motion {
            case .rise: result.y += direction * 100 * s
            case .slide: result.x -= direction * 180 * s
            case .zoom: result.width *= 1 - s * 0.25; result.height *= 1 - s * 0.25
            case .fade, .none: break
            }
        }
        apply(entrance, progress: t / motionDuration, direction: 1)
        if duration > 0 { apply(exit, progress: (duration - t) / motionDuration, direction: -1) }
        return result
    }

    func copied() -> Self {
        var copy = self
        copy.id = UUID()
        copy.magicKey = nil
        copy.magicOriginID = nil
        copy.keyframes = keyframes.map { var item = $0; item.id = UUID(); return item }
        return copy
    }
}

struct StagePage: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String = L("空白页", "Blank Slide")
    var background = "#122235"
    /// 从底到顶。游戏与文字、视频共用同一个图层顺序和变换。
    var layers: [StageLayer] = []
    var game: GameDocument?
    var transition: TransitionKind = .cut
    var transitionDuration = 0.6
    /// 旧工程未携带方向和曲线，沿用向左、线性。
    var transitionDirection: TransitionDirection? = nil
    var transitionEasing: TransitionEasing? = nil
    var advance: AdvanceMode = .manual
    var advanceAt = 8.0
    var notes = ""
    var advanceTrackID: UUID?
    var masterID: UUID?
    var masterOptions: MasterInheritance?
    var mixVolume: Double?
    var subtitleTrack: SubtitleTrack?
    var stageCues: [StageCue]?
    var difficultySet: DifficultySet?
    var layerGroups: [LayerGroup]?
    private var stageGroups: [LayerGroup]? { layerGroups }
    var assetIDs: Set<UUID> {
        Set(layers.compactMap(\.assetID)).union(game?.referencedAssets ?? [])
    }
    var musicLayer: StageLayer? {
        if game == nil, let target = advanceTrackID { return layers.first { $0.id == target && $0.kind == .music && !$0.hidden } }
        return layers.first { $0.kind == .music && !$0.hidden }
    }

    func copied(remapping assets: [UUID: UUID] = [:], standalone: Bool = false) -> Self {
        var copy = self
        copy.id = UUID()
        copy.copyCaptionTracks(standalone: false)
        let cueIDs = Dictionary(zip((stageCues ?? []).map(\.id), (copy.stageCues ?? []).map(\.id)), uniquingKeysWith: { a, _ in a })
        var groupIDMap: [UUID: UUID] = [:]
        if let groups = stageGroups {
            copy.layerGroups = groups.map { group in
                let newID = UUID()
                groupIDMap[group.id] = newID
                return LayerGroup(id: newID, name: group.name, collapsed: group.collapsed)
            }
        }
        copy.layers = layers.map { layer in
            var clone = layer.copied()
            clone.magicOriginID = layer.magicOriginID ?? layer.id
            clone.magicKey = layer.magicKey
            if let gid = clone.groupID { clone.groupID = groupIDMap[gid] }
            if let cue = clone.animationTrigger?.cueID { clone.animationTrigger?.cueID = cueIDs[cue] ?? cue }
            if layer.id == advanceTrackID { copy.advanceTrackID = clone.id }
            if let id = clone.assetID { clone.assetID = assets[id] ?? id }
            return clone
        }
        let layerIDMap = Dictionary(zip(layers.map(\.id), copy.layers.map(\.id)), uniquingKeysWith: { a, _ in a })
        for i in copy.layers.indices {
            if let src = copy.layers[i].visualizer?.sourceTrackID, let mapped = layerIDMap[src] {
                copy.layers[i].visualizer?.sourceTrackID = mapped
            }
        }
        if var game = game {
            game.remapPrivateAssets(assets)
            game.visuals?.remap(assets)
            game.images = game.images.mapValues { assets[$0] ?? $0 }
            game.templateImages = game.templateImages?.mapValues { assets[$0] ?? $0 }
            game.sounds = game.sounds.mapValues { assets[$0] ?? $0 }
            for (key, var policy) in game.policies {
                if let marker = policy.markerTrackID, let i = layers.firstIndex(where: { $0.id == marker }) { policy.markerTrackID = copy.layers[i].id }
                if let id = policy.pictureID { policy.pictureID = assets[id] ?? id }
                if let id = policy.musicID { policy.musicID = assets[id] ?? id }
                if let id = policy.resultSoundID { policy.resultSoundID = assets[id] ?? id }
                if policy.exhaustedDestination == self.id { policy.exhaustedDestination = copy.id }
                else if standalone, policy.exhaustedDestination != nil {
                    policy.exhaustedDestination = nil
                    if policy.exhaustedAction == .jump { policy.exhaustedAction = .hold }
                }
                if policy.destination == self.id { policy.destination = copy.id }
                else if standalone, policy.destination != nil {
                    policy.destination = nil
                    if policy.action == .jump { policy.action = .hold }
                }
                game.policies[key] = policy
            }
            copy.game = game
        }
        return copy
    }
}
struct StageScene: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = L("场景 1", "Scene 1")
    var pages: [StagePage] = [StagePage()]
}
struct ShowAct: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = L("第一幕", "Act 1")
    var scenes: [StageScene] = [StageScene()]
}
struct PageLocation: Equatable {
    let act: Int
    let scene: Int
    let page: Int
}
struct StageProject: Codable, Equatable, Identifiable {
    var id = UUID()
    var version = 1
    var kind = ProjectKind.show
    var title = L("未命名演出", "Untitled Show")
    var acts: [ShowAct] = [ShowAct()]
    var assets: [StudioAsset] = []
    var backupAssetID: UUID?
    var trackReplacementHistory: [TrackReplacementRecord]?
    var libraryAssetIDs: Set<UUID>?
    var design: ShowDesign?
    var pages: [StagePage] { acts.flatMap(\.scenes).flatMap(\.pages) }
    func assetIDs(for page: StagePage) -> Set<UUID> {
        resolvedPage(page).assetIDs(in: Set(assets.map(\.id)))
    }
    var referencedAssets: Set<UUID> {
        let registered = Set(assets.map(\.id))
        var result = pages.reduce(into: Set([backupAssetID].compactMap { $0 })) { $0.formUnion($1.assetIDs(in: registered)) }
        result.formUnion(libraryAssetIDs ?? [])
        result.formUnion(design?.assetIDs ?? [])
        for record in trackReplacementHistory ?? [] {
            for page in record.before + record.after { result.formUnion(page.assetIDs(in: registered)) }
        }
        return result
    }

    func locate(_ pageID: UUID) -> PageLocation? {
        for (i, act) in acts.enumerated() {
            for (j, scene) in act.scenes.enumerated() {
                if let index = scene.pages.firstIndex(where: { $0.id == pageID }) {
                    return PageLocation(act: i, scene: j, page: index)
                }
            }
        }
        return nil
    }
    subscript(_ location: PageLocation) -> StagePage {
        get { acts[location.act].scenes[location.scene].pages[location.page] }
        set { acts[location.act].scenes[location.scene].pages[location.page] = newValue }
    }
    func pruned() -> Self {
        var copy = self
        let ids = referencedAssets
        copy.assets.removeAll { !ids.contains($0.id) }
        return copy
    }
    func standalone(page: StagePage) throws -> Self {
        guard page.game != nil else { throw StudioError.invalid(L("请选择游戏页。", "Select a game slide.")) }
        var game = page.copied(standalone: true)
        game.notes = ""
        game.masterID = nil; game.masterOptions = nil
        game.subtitleTrack = nil; game.stageCues = nil
        let musicID = game.musicLayer?.id
        game.layers.removeAll { $0.kind != .game && $0.id != musicID }
        for i in game.layers.indices {
            game.layers[i].textStyleID = nil
            // 独立游戏不依赖原剧中的舞台指令、演出员手动显现或片间匹配。
            game.layers[i].animationTrigger = nil
            game.layers[i].magicKey = nil; game.layers[i].magicOriginID = nil
        }
        game.advance = .manual; game.advanceTrackID = nil; game.advanceAt = 0
        game.transition = .cut; game.transitionDirection = nil; game.transitionEasing = nil
        game.transitionDuration = 0.6; game.background = "#0E1D31"
        let ids = assetIDs(for: game)
        return StageProject(kind: .game, title: page.name,
                            acts: [ShowAct(name: L("游戏", "Game"), scenes: [StageScene(name: L("独立游戏", "Standalone Game"), pages: [game])])],
                            assets: assets.filter { ids.contains($0.id) })
    }
    func validateStructure() throws {
        guard version == 1 else { throw StudioError.invalid(L("此工程需要其他版本的 \(StudioProduct.name)，文件未更改。", "This show requires another version of \(StudioProduct.name). The file is unchanged.")) }
        guard !acts.isEmpty, !pages.isEmpty, pages.count <= 10_000 else { throw StudioError.invalid(L("工程页数无效。", "Invalid slide count.")) }
        if kind == .game && (pages.count != 1 || pages.first?.game == nil) {
            throw StudioError.invalid(L("独立游戏文件须包含一个游戏页。", "A standalone game must contain exactly one game slide."))
        }
        var ids: Set<UUID> = []
        func reserve(_ id: UUID) throws {
            guard ids.insert(id).inserted else { throw StudioError.invalid(L("工程包含重复的对象编号。", "Duplicate object IDs in the show.")) }
        }
        try reserve(id)
        for asset in assets { try reserve(asset.id) }
        for act in acts {
            try reserve(act.id)
            for scene in act.scenes { try reserve(scene.id) }
        }
        let presentAssets = Set(assets.map(\.id))
        if let libraryAssetIDs, !libraryAssetIDs.isSubset(of: presentAssets) { throw StudioError.invalid(L("素材库引用了未登记的素材。", "The asset library refers to an unregistered item.")) }
        if let backupAssetID, !presentAssets.contains(backupAssetID) { throw StudioError.invalid(L("备用画面未登记。", "The standby image is not registered.")) }
        for page in pages {
            try reserve(page.id)
            try page.validateCaptionTracks(reserve: reserve)
            func require(_ value: Bool, _ issue: String) throws {
                guard value else { throw StudioError.invalid("「\(page.name)」\(issue)") }
            }
            try require((0...1).contains(page.mixVolume ?? 1), L("本页混音音量无效。", "Invalid slide mix volume."))
            try require(page.assetIDs.isSubset(of: presentAssets), L("有素材未登记。", "An asset is not registered."))
            try require(page.layers.filter { $0.kind == .game }.count == (page.game == nil ? 0 : 1), L("游戏图层与游戏数据不匹配。", "The game layer and game data do not match."))
            try require((0...86400).contains(page.advanceAt) && (0...60).contains(page.transitionDuration), L("翻页或转场时间无效。", "Invalid advance or transition timing."))
            if let game = page.game {
                try require((game.visuals?.valid ?? true) && game.dataVersion > 0, L("游戏图层、动画、数值绑定或类型版本无效。", "Invalid game layers, animations, bindings, or version."))
                try require((0...1).contains(game.effectVolume) && (0.05...10).contains(game.flight.duration)
                            && (-5...5).contains(game.flight.controlX) && (-5...5).contains(game.flight.controlY)
                            && (0...5).contains(game.flight.strength), L("游戏动画参数无效。", "Invalid game animation settings."))
                for policy in game.policies.values {
                    try require([policy.delay, policy.fadeDuration, policy.markerTime, policy.startupTimeout].allSatisfy { (0...86400).contains($0) }, L("结算时长无效。", "Invalid outcome timing."))
                    try require((0...1).contains(policy.musicVolume) && (0...1).contains(policy.resultVolume), L("结算音量无效。", "Invalid outcome volume."))
                    try require((0...100).contains(policy.retryLimit), L("自动重试次数须在 0～100 之间。", "The automatic retry limit must be between 0 and 100."))
                    try require(![ResultAction.retry, .retryRound].contains(policy.exhaustedAction), L("重试用尽后不能再次自动重试。", "The fallback action cannot trigger another automatic retry."))
                }
            }
            for group in page.layerGroups ?? [] {
                try reserve(group.id)
            }
            let validGroupIDs = Set((page.layerGroups ?? []).map(\.id))
            for layer in page.layers {
                try reserve(layer.id)
                if let gid = layer.groupID {
                    try require(validGroupIDs.contains(gid), L("图层引用了不存在的编组。", "Layer references a missing group."))
                }
                try require((-1...1).contains(layer.mix?.pan ?? 0) && (layer.musicBPM.map { (1...1000).contains($0) } ?? true),
                            L("声像或速度无效。", "Invalid pan or tempo."))
                try require((layer.animationTrigger?.valid ?? true) && (layer.beatMotion?.valid ?? true),
                            L("动画触发或节拍设置无效。", "Invalid animation trigger or beat settings."))
                try require(layer.visualizer?.valid ?? true,
                            L("“\(layer.name)”可视化设置无效。", "Invalid visualizer settings for “\(layer.name)”."))
                try require(layer.transform.valid && layer.crop.valid && (1...4096).contains(layer.fontSize), L("“\(layer.name)”尺寸或裁切无效。", "Invalid size or crop for “\(layer.name)”."))
                try require((0...99999).contains(layer.loopCount) && [layer.loopStart, layer.loopEnd].compactMap { $0 }.allSatisfy { (0...86400).contains($0) }, L("“\(layer.name)”循环参数无效。", "Invalid loop settings for “\(layer.name)”."))
                try require(layer.textDetails?.valid(for: layer.text) ?? true, L("“\(layer.name)”文字格式或选区无效。", "Invalid text formatting or range in “\(layer.name)”."))
                try require([layer.start, layer.duration, layer.trimStart, layer.fadeIn, layer.fadeOut, layer.motionDuration].allSatisfy { (0...86400).contains($0) } && (0...1).contains(layer.volume), L("“\(layer.name)”时间或音量无效。", "Invalid timing or volume for “\(layer.name)”."))
                try require(layer.assetID != nil || [.game, .text, .visualizer].contains(layer.kind), L("“\(layer.name)”没有文件。", "“\(layer.name)” has no file."))
                for frame in layer.keyframes {
                    try reserve(frame.id)
                    try require((0...86400).contains(frame.time) && frame.transform.valid && frame.motionValid, L("关键帧无效。", "Invalid keyframe."))
                }
            }
        }
        try validateDesign(reserving: reserve)
    }
}
