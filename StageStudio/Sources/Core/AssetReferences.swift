import Foundation
import UniformTypeIdentifiers

enum ResourceKind: String, CaseIterable {
    case image = "图片", video = "视频", audio = "音频"

    var englishName: String {
        switch self {
        case .image: return "Image"
        case .video: return "Video"
        case .audio: return "Audio"
        }
    }
    var title: String { L(rawValue, englishName) }

    init?(filename: String) {
        // 离线或 LaunchServices 未注册时，系统可能只返回 dyn.*。扩展名只选解码器，入库仍须解码成功。
        let ext = (filename as NSString).pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "svg", "heic", "heif", "tif", "tiff", "webp", "bmp", "gif", "avif": self = .image; return
        case "wav", "wave", "aif", "aiff", "aifc", "caf", "flac", "m4a", "mp3", "aac", "ogg", "opus": self = .audio; return
        case "mp4", "mov", "m4v", "mpg", "mpeg", "avi", "webm", "mkv": self = .video; return
        default: break
        }
        guard let type = UTType(filenameExtension: ext) else { return nil }
        if type.conforms(to: .image) { self = .image }
        else if type.conforms(to: .audio) { self = .audio }
        else if type.conforms(to: .movie) || type.conforms(to: .video) { self = .video }
        else { return nil }
    }
    var layer: LayerKind {
        switch self { case .image: return .image; case .video: return .video; case .audio: return .music }
    }
}

extension StudioAsset {
    var resourceKind: ResourceKind? { ResourceKind(filename: path) ?? ResourceKind(filename: name) }
}

/// 每个可写位置独立标识。同一张图在同一序列重复出现时仍可只换其中一帧。
struct AssetReference: Identifiable {
    enum PolicyField: String {
        case picture = "备用画面", music = "结算音乐", sound = "结果音效"
        var englishName: String {
            switch self {
            case .picture: return "Backup Image"
            case .music: return "Outcome Music"
            case .sound: return "Outcome Sound"
            }
        }
        var title: String { L(rawValue, englishName) }
    }
    enum Site: Hashable {
        case layer(UUID), image(String), sound(String), frame(String, Int)
        case policy(String, PolicyField), backup, privateAsset(UUID)
        case history(Int, Bool, Int)
    }
    struct ID: Hashable {
        var page: UUID?
        var site: Site
    }
    let id: ID
    let location: String
    let title: String
    let kind: ResourceKind?
    var effects: [String] = []
    var actions: [GameAction] = []
    var readOnly: String?
    var keywords = ""
    func matches(_ term: String) -> Bool {
        summary.localizedCaseInsensitiveContains(term) || keywords.localizedCaseInsensitiveContains(term)
    }
    var editable: Bool { readOnly == nil && kind != nil }
    var summary: String { ([location, title] + effects).joined(separator: " · ") }
}

private extension StageLayer {
    var rawMediaKeywords: String {
        switch kind {
        case .music: return "音乐 Music"
        case .sound: return "音效 Sound"
        default: return kind.rawValue
        }
    }
}

struct AssetReferences {
    private var uses: [UUID: [AssetReference]] = [:]
    subscript(_ id: UUID) -> [AssetReference] { uses[id] ?? [] }

    init(_ project: StageProject) {
        var number = 0
        let registered = Set(project.assets.map(\.id))
        for act in project.acts {
            for scene in act.scenes {
                for page in scene.pages {
                    number += 1
                    let path = String(format: "%02d", number) + "  " + [act.name, scene.name, page.name].joined(separator: " / ")
                    index(page, at: path, registered: registered)
                }
            }
        }
        for (id, ref) in project.masterAssetReferences { uses[id, default: []].append(ref) }
        if let id = project.backupAssetID {
            uses[id, default: []].append(.init(id: .init(page: nil, site: .backup), location: L("全剧", "Entire Show"), title: L("演出备用画面", "Show Backup Image"), kind: .image, keywords: "演出备用画面 Show Backup Image"))
        }
        // 快照是历史事实。同一版本内多个槽位合并在同一条历史下，只展示，不参与重定向。
        for (index, record) in (project.trackReplacementHistory ?? []).enumerated() {
            for before in [true, false] {
                for (p, page) in (before ? record.before : record.after).enumerated() {
                    let label = L("换曲历史 · ", "Track History · ") + record.title + (before ? L(" · 更换前", " · Before") : L(" · 更换后", " · After"))
                    for id in page.assetIDs(in: registered) {
                        uses[id, default: []].append(.init(id: .init(page: nil, site: .history(index, before, p)),
                            location: label, title: page.name, kind: nil, readOnly: L("历史快照", "History snapshot"), keywords: "换曲历史 Track History"))
                    }
                }
            }
        }
    }

    private mutating func index(_ page: StagePage, at path: String, registered: Set<UUID>) {
        // 只为查询建立双语别名，原始页面、图层和素材名称仍按文稿显示。
        let module = page.game.flatMap { game in
            GameRegistry.standard.module(game.typeID).flatMap { game.dataVersion <= $0.version ? $0 : nil }
        }
        let template = module?.templates.first { $0.id == page.game?.templateID }
        let pageKeywords = [module?.searchKeywords, template?.id, template?.searchKeywords].compactMap { $0 }.joined(separator: " ")
        func add(_ asset: UUID, _ site: AssetReference.Site, _ label: String, _ kind: ResourceKind?,
                 _ effects: [String] = [], actions: [GameAction] = [], lock: String? = nil, keywords: String = "") {
            uses[asset, default: []].append(.init(id: .init(page: page.id, site: site), location: path,
                title: label, kind: kind, effects: effects, actions: actions, readOnly: lock, keywords: pageKeywords + " " + keywords))
        }
        let policies = (page.game?.policies ?? [:]).sorted { $0.key < $1.key }
        func outcome(_ key: String) -> String { GameResult(rawValue: key)?.title ?? key }
        for layer in page.layers {
            guard let asset = layer.assetID else { continue }
            var effects: [String] = []
            if layer.kind == .music {
                if layer.id == page.musicLayer?.id {
                    if page.advance == .musicEnd { effects.append(L("曲终翻页", "Advance at end of track")) }
                    if page.advance == .musicPosition { effects.append(L("音乐标记翻页", "Advance at music marker")) }
                    if page.game != nil { effects.append(L("游戏主伴奏", "Game backing track")) }
                }
                for (key, rule) in policies where [.musicEnd, .musicMarker].contains(rule.timing)
                    && (rule.markerTrackID ?? page.musicLayer?.id) == layer.id {
                    effects.append(outcome(key) + " → " + rule.timing.title)
                }
            }
            let kind: ResourceKind? = layer.kind.isAudio ? .audio : layer.kind == .video ? .video : layer.kind == .image ? .image : nil
            add(asset, .layer(layer.id), layer.kind.title + " · " + layer.name, kind, effects,
                lock: layer.locked ? L("图层已锁定", "Layer locked") : nil, keywords: layer.rawMediaKeywords)
        }
        guard let game = page.game else { return }
        for id in game.privateAssetIDs(in: registered) {
            add(id, .privateAsset(id), L("游戏专属素材 · ", "Game asset · ") + game.typeID, nil, lock: L("请在对应类型的游戏编辑器中修改", "Edit this asset in its game editor."))
        }
        let visuals = game.visuals ?? module?.defaultVisuals(for: game) ?? GameVisuals()
        let gameLock = page.layers.first(where: { $0.kind == .game })?.locked == true
        let unavailable = module == nil ? L("请先安装兼容的游戏类型", "Install a compatible game type first.") : nil
        func lock(_ object: String) -> String? {
            unavailable ?? ((gameLock || visuals.object(object)?.locked == true) ? L("图层已锁定", "Layer locked") : nil)
        }
        let events = module?.events ?? []
        let gameSlots = module?.slots ?? []
        let metrics = module?.metrics ?? []
        func event(_ id: String) -> String { events.first { $0.id == id }?.name ?? id }
        func name(_ id: String) -> String { visuals.object(id)?.name ?? gameSlots.first { $0.id == id }?.name ?? id }
        func keywords(_ actions: [GameAction], target: String? = nil, event: String? = nil) -> String {
            var terms = [String]()
            if let target { terms += ["游戏图层 Game layer", gameSlots.first { $0.id == target }?.searchKeywords ?? target] }
            if let event { terms += ["事件音效 Event sound", events.first { $0.id == event }?.searchKeywords ?? event] }
            for action in actions {
                terms.append(events.first { $0.id == action.event }?.searchKeywords ?? action.event)
                terms.append(action.motion.searchKeywords)
            }
            return terms.joined(separator: " ")
        }
        func details(_ actions: [GameAction]) -> [String] {
            actions.map { action in
                event(action.event) + " → " + name(action.target) + " · " + action.motion.title + (action.enabled ? "" : L("（停用）", " (disabled)"))
            }
        }
        for (slot,id) in game.templateImages ?? [:] where game.images[slot] != nil && game.images[slot] != id {
            add(id,.image(slot),L("模板原图 · ", "Template original · ") + name(slot),.image,lock:L("恢复默认外观时使用", "Used to restore the default appearance"), keywords: "模板原图 Template original " + keywords([], target: slot))
        }
        let slots = (game.templateImages ?? [:]).merging(game.images,uniquingKeysWith:{ _,custom in custom })
        for (slot, id) in slots.sorted(by: { $0.key < $1.key }) {
            let actions = visuals.actions.filter { $0.target == slot }
            var effects = details(actions)
            var search = keywords(actions, target: slot)
            for binding in visuals.bindings where binding.target == slot {
                let slot = metrics.first { $0.id == binding.metric }
                let metric = slot?.name ?? binding.metric
                search += " " + (slot?.searchKeywords ?? binding.metric)
                effects.append(metric + " → " + binding.property.title + (binding.enabled ? "" : L("（停用）", " (disabled)")))
            }
            add(id, .image(slot), L("游戏图层 · ", "Game layer · ") + name(slot), .image, effects, actions: actions, lock: lock(slot), keywords: search)
        }
        for (key, id) in game.sounds.sorted(by: { $0.key < $1.key }) {
            let actions = visuals.actions.filter { $0.event == key }
            add(id, .sound(key), L("事件音效 · ", "Event sound · ") + event(key), .audio, details(actions), actions: actions,
                lock: unavailable ?? (gameLock ? L("图层已锁定", "Layer locked") : nil), keywords: keywords(actions, event: key))
        }
        for object in game.visuals?.objects ?? [] where !object.frames.isEmpty {
            let actions = visuals.actions.filter { $0.target == object.id }
            let effects = details(actions)
            for (i, id) in object.frames.enumerated() {
                add(id, .frame(object.id, i), L("\(object.name) · 第 \(i+1) 帧", "\(object.name) · Frame \(i+1)"), .image, effects, actions: actions, lock: lock(object.id),
                    keywords: "帧 Frame " + keywords(actions, target: object.id))
            }
        }
        for (key, rule) in policies {
            func policy(_ asset: UUID?, _ field: AssetReference.PolicyField) {
                guard let asset else { return }
                add(asset, .policy(key, field), outcome(key) + " · " + field.title, field == .picture ? .image : .audio,
                    [rule.timing.title + " → " + rule.action.title], keywords: field.rawValue + " " + field.englishName)
            }
            policy(rule.pictureID, .picture); policy(rule.musicID, .music); policy(rule.resultSoundID, .sound)
        }
    }
}

extension StageProject {
    var unusedResources: [StudioAsset] {
        var document = self
        document.libraryAssetIDs = nil
        let dependencies = document.referencedAssets
        return assets.filter { !dependencies.contains($0.id) }
    }

    /// 只从文档移除登记。素材池保留不可变文件，供撤销、粘贴和运行中的快照使用。
    func removingResources(_ ids: Set<UUID>) throws -> Self {
        guard !ids.isEmpty, ids.isSubset(of: Set(assets.map(\.id))) else { throw StudioError.invalid(L("素材已移除。", "The asset has been removed.")) }
        var next = self
        next.libraryAssetIDs?.subtract(ids)
        guard next.referencedAssets.isDisjoint(with: ids) else { throw StudioError.invalid(L("素材仍有引用，须先替换或解除关联。", "This asset is in use. Replace or unlink all references first.")) }
        next.assets.removeAll { ids.contains($0.id) }
        try next.validateStructure()
        return next
    }

    /// 先重查每处地址、锁和时间范围。任一冲突都不提交，旧素材仍可从库中取回。
    func replacingResource(_ source: UUID, with target: UUID, at selection: Set<AssetReference.ID>,
                           duration: Double?) throws -> Self {
        let stale = StudioError.invalid(L("引用已变化或已锁定，请重新选择。", "References have changed or are locked. Select them again."))
        guard source != target, !selection.isEmpty, assets.contains(where: { $0.id == source }),
              let replacement = assets.first(where: { $0.id == target }), let kind = replacement.resourceKind else { throw stale }
        let refs = AssetReferences(self)[source].filter { selection.contains($0.id) }
        guard refs.count == selection.count, refs.allSatisfy(\.editable) else { throw stale }
        guard refs.allSatisfy({ $0.kind == kind }) else { throw StudioError.invalid(L("替换素材的媒体类型不匹配。", "The replacement must have the same media type.")) }
        var next = self
        for ref in refs {
            if ref.id.site == .backup { next.backupAssetID = target; continue }
            guard let pageID = ref.id.page, let location = next.locate(pageID) else { throw stale }
            var page = next[location]
            switch ref.id.site {
            case .layer(let id):
                guard let index = page.layers.firstIndex(where: { $0.id == id }) else { throw stale }
                let layer = page.layers[index]
                if layer.kind.isMedia {
                    guard let duration, duration.isFinite, duration > 0 else { throw StudioError.invalid(L("无法读取目标媒体的时长。", "Can’t read the duration of the replacement file.")) }
                    var issues = TrackReplacementPlan.conflicts(page: page, layer: layer, duration: duration)
                    if page.musicLayer?.id == id {
                        if page.advance == .musicPosition && page.advanceAt > duration { issues.append(L("自动翻页标记超出曲尾", "The slide advance marker is past the end of the track.")) }
                        if let game = page.game, let module = GameRegistry.standard.module(game.typeID) {
                            issues += module.musicReplacementConcerns(game, duration: duration)
                        }
                    }
                    for rule in page.game?.policies.values ?? [:].values where rule.timing == .musicMarker &&
                        (rule.markerTrackID ?? page.musicLayer?.id) == id && rule.markerTime > duration {
                        issues.append(L("结算标记超出曲尾", "The outcome marker is past the end of the track."))
                    }
                    if !issues.isEmpty { throw StudioError.invalid(page.name + " · " + issues.joined(separator: L("、", ", "))) }
                }
                page.layers[index].assetID = target
                if layer.kind == .image { page.layers[index].stretchImage = true }
                if layer.name == assets.first(where: { $0.id == source })?.name { page.layers[index].name = replacement.name }
            case .image(let key): page.game?.images[key] = target
            case .sound(let key): page.game?.sounds[key] = target
            case .frame(let key, let i):
                guard let index = page.game?.visuals?.objects.firstIndex(where: { $0.id == key }) else { throw stale }
                page.game?.visuals?.objects[index].frames[i] = target
            case .policy(let key, let field):
                switch field {
                case .picture: page.game?.policies[key]?.pictureID = target
                case .music: page.game?.policies[key]?.musicID = target
                case .sound: page.game?.policies[key]?.resultSoundID = target
                }
            case .backup, .history, .privateAsset: throw stale
            }
            next[location] = page
        }
        next.libraryAssetIDs = (libraryAssetIDs ?? []).union([source, target])
        try next.validateStructure()
        return next
    }
}
