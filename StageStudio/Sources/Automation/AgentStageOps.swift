import AppKit
import Foundation

/// Staging asset session that never mutates the live PackageStore until commit.
final class AgentAssetSession {
    let base: StudioAssets
    let stagingStore: PackageStore
    let stagingAssets: StudioAssets
    private(set) var addedAssets: [StudioAsset] = []
    private var addedIDs = Set<UUID>()

    init(base: StudioAssets) throws {
        self.base = base
        self.stagingStore = try PackageStore()
        self.stagingAssets = StudioAssets(store: stagingStore)
    }

    func url(for id: UUID) -> URL? {
        stagingAssets.url(id) ?? base.url(id)
    }

    func duration(for id: UUID) -> Double? {
        if stagingAssets.url(id) != nil { return stagingAssets.duration(id) }
        return base.duration(id)
    }

    func musicDuration(on page: StagePage) -> Double? {
        guard let id = page.musicLayer?.assetID else { return nil }
        return duration(for: id)
    }

    func image(for id: UUID) -> NSImage? {
        if stagingAssets.url(id) != nil { return stagingAssets.image(id) }
        return base.image(id)
    }

    func register(_ asset: StudioAsset, in project: inout StageProject) {
        if addedIDs.insert(asset.id).inserted {
            addedAssets.append(asset)
        }
        if !project.assets.contains(where: { $0.id == asset.id }) {
            project.assets.append(asset)
        }
    }

    func ingestSVG(_ markup: String, name: String, into project: inout StageProject) throws -> StudioAsset {
        let asset = try AgentSVGSanitizer.ingestSVG(markup, name: name, into: stagingAssets)
        register(asset, in: &project)
        return asset
    }

    func ingestShape(_ shape: StudioShape, fill: String, outline: String, weight: Double,
                     into project: inout StageProject) throws -> StudioAsset {
        let svgData = shape.svg(fill: fill, outline: outline, weight: weight)
        let markup = String(decoding: svgData, as: UTF8.self)
        return try ingestSVG(markup, name: shape.title, into: &project)
    }

    func ingestLocalFile(_ url: URL, kind: LayerKind, into project: inout StageProject) throws -> StudioAsset {
        let asset = try stagingAssets.importFile(url, as: kind)
        register(asset, in: &project)
        return asset
    }

    func mergeInto(_ target: PackageStore) throws -> [StudioAsset] {
        guard !addedAssets.isEmpty else { return [] }
        return try target.mergeAssets(from: stagingStore, assets: addedAssets)
    }
}

struct AgentTransactionOutcome {
    let summary: String
    let dryRun: Bool
    let beforeProject: StageProject
    let afterProject: StageProject
    let assetSession: AgentAssetSession
    let createdIDs: [String: String]
    let warnings: [String]
    let touchedPageIDs: Set<UUID>
    let changes: ProjectVersionChanges

    func responseJSON(status: String) -> JSONValue {
        .object([
            "status": .string(status),
            "summary": .string(summary),
            "dryRun": .bool(dryRun),
            "createdIDs": .object(createdIDs.mapValues(JSONValue.string)),
            "touchedSlideIDs": .array(touchedPageIDs.map { .string($0.uuidString) }.sorted { $0.stringValue! < $1.stringValue! }),
            "changes": AgentFormatting.changesJSON(changes),
            "warnings": .array(warnings.map(JSONValue.string))
        ])
    }
}

/// Transactional stage & structure editing engine shared by headless MCP and live bridge.
enum AgentStageOps {

    static func apply(
        ops: [JSONValue],
        summary: String,
        dryRun: Bool,
        project sourceProject: StageProject,
        assets sourceAssets: StudioAssets,
        currentPageID: UUID?,
        mediaPolicy: AgentMediaPolicy
    ) throws -> AgentTransactionOutcome {
        guard !ops.isEmpty else {
            throw AgentError.invalid(L("ops 操作列表不能为空。", "The ops array cannot be empty."))
        }
        var project = sourceProject
        let session = try AgentAssetSession(base: sourceAssets)
        var resolver = AgentTargetResolver()
        var activePageID = currentPageID.flatMap { project.locate($0) != nil ? $0 : nil } ?? project.pages.first?.id
        var warnings: [String] = []

        for (stepIndex, rawOp) in ops.enumerated() {
            guard let op = rawOp.objectValue, let type = op.string("op") else {
                throw AgentError.invalid(L("第 \(stepIndex + 1) 步缺少 op 字段。", "Operation #\(stepIndex + 1) is missing 'op'."))
            }
            do {
                try execute(op: type, args: op, project: &project, session: session,
                            resolver: &resolver, currentPageID: &activePageID,
                            mediaPolicy: mediaPolicy, warnings: &warnings)
            } catch let error as AgentError {
                throw AgentError(code: error.code, message: L("第 \(stepIndex + 1) 步 (\(type))：\(error.message)",
                                                              "Op #\(stepIndex + 1) (\(type)): \(error.message)"))
            } catch {
                throw AgentError.validation(L("第 \(stepIndex + 1) 步 (\(type))：\(error.localizedDescription)",
                                              "Op #\(stepIndex + 1) (\(type)): \(error.localizedDescription)"))
            }
        }

        do {
            try project.validateStructure()
        } catch {
            throw AgentError.validation(L("整批修改校验失败（已回滚）：\(error.localizedDescription)",
                                          "Batch validation failed (rolled back): \(error.localizedDescription)"))
        }

        let createdIDs = resolver.tempIDs.mapValues(\.uuidString)
        let touched = AgentFormatting.touchedPages(from: sourceProject, to: project)
        let changes = ProjectVersionChanges(current: sourceProject, version: project)
        return AgentTransactionOutcome(
            summary: summary.isEmpty ? L("AI 舞台编辑（\(ops.count) 步）", "AI stage edit (\(ops.count) ops)") : summary,
            dryRun: dryRun,
            beforeProject: sourceProject,
            afterProject: project,
            assetSession: session,
            createdIDs: createdIDs,
            warnings: warnings,
            touchedPageIDs: touched,
            changes: changes
        )
    }

    // MARK: - Dispatch

    private static func execute(
        op type: String,
        args: [String: JSONValue],
        project: inout StageProject,
        session: AgentAssetSession,
        resolver: inout AgentTargetResolver,
        currentPageID: inout UUID?,
        mediaPolicy: AgentMediaPolicy,
        warnings: inout [String]
    ) throws {
        switch type {
        // Structure
        case "rename_show":
            guard let title = args.string("title")?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
                throw AgentError.invalid("title is required")
            }
            project.title = title

        case "add_act":
            guard project.kind == .show else { throw AgentError.invalid(L("仅演出工程支持新增幕。", "Only shows support adding acts.")) }
            let actName = args.string("name") ?? L("第 \(project.acts.count + 1) 幕", "Act \(project.acts.count + 1)")
            let sceneName = args.string("sceneName") ?? L("场景 1", "Scene 1")
            let slideName = args.string("slideName") ?? L("空白页", "Blank Slide")
            let page = StagePage(name: slideName)
            let scene = StageScene(name: sceneName, pages: [page])
            let act = ShowAct(name: actName, scenes: [scene])
            let idx = args.int("at").map { max(0, min(project.acts.count, $0 - 1)) } ?? project.acts.count
            project.acts.insert(act, at: idx)
            try resolver.register(args.string("tempID"), id: act.id)
            try resolver.register(args.string("sceneTempID"), id: scene.id)
            try resolver.register(args.string("slideTempID"), id: page.id)
            currentPageID = page.id

        case "add_scene":
            guard project.kind == .show else { throw AgentError.invalid(L("仅演出工程支持新增场景。", "Only shows support adding scenes.")) }
            let actIndex = resolveActIndex(args["act"], in: project) ?? max(0, project.acts.count - 1)
            let sceneName = args.string("name") ?? L("场景 \(project.acts[actIndex].scenes.count + 1)", "Scene \(project.acts[actIndex].scenes.count + 1)")
            let slideName = args.string("slideName") ?? L("空白页", "Blank Slide")
            let page = StagePage(name: slideName)
            let scene = StageScene(name: sceneName, pages: [page])
            project.acts[actIndex].scenes.append(scene)
            try resolver.register(args.string("tempID"), id: scene.id)
            try resolver.register(args.string("slideTempID"), id: page.id)
            currentPageID = page.id

        case "add_slide":
            guard project.kind == .show else { throw AgentError.invalid(L("仅演出工程支持新增页面。", "Only shows support adding slides.")) }
            var page: StagePage
            if let gameTemplate = args.string("gameTemplate") {
                let moduleID = args.string("gameTypeID") ?? ClapGameModule.typeID
                let module = try GameRegistry.standard.require(moduleID)
                guard let template = module.templates.first(where: { $0.id == gameTemplate }) else {
                    throw AgentError.notFound(L("找不到游戏模板 \(gameTemplate)。", "Game template \(gameTemplate) not found."))
                }
                let (built, media) = try ExampleShow.makeGame(module, template: template, assets: session.stagingAssets)
                page = try module.localizeNewSlide(built, template: template)
                for item in media { session.register(item, in: &project) }
            } else if let copyRef = args["duplicateOf"] {
                let srcID = try resolver.resolveSlideID(copyRef, in: project, currentPageID: currentPageID)
                guard let srcLoc = project.locate(srcID) else { throw AgentError.notFound("Source slide not found") }
                page = project[srcLoc].copied()
            } else if let layoutName = args.string("layout"),
                      let layout = SlideLayout.allCases.first(where: { $0.rawValue == layoutName || $0.englishName.caseInsensitiveCompare(layoutName) == .orderedSame }) {
                page = layout.page()
            } else {
                page = StagePage(name: args.string("name") ?? L("空白页", "Blank Slide"))
            }
            if let name = args.string("name") { page.name = name }
            if let bg = args.string("background") { page.background = try AgentFormatting.normalizedHex(bg) }
            if let masterRef = args["master"] {
                page.masterID = try resolver.resolveMasterID(masterRef, in: project)
            }
            if let transition = args.string("transition"), let kind = TransitionKind(rawValue: transition) {
                page.transition = kind
            }
            if let td = args.double("transitionDuration") { page.transitionDuration = max(0, min(60, td)) }
            if let notes = args.string("notes") { page.notes = notes }

            if let afterRef = args["afterSlide"], let loc = project.locate(try resolver.resolveSlideID(afterRef, in: project, currentPageID: currentPageID)) {
                project.acts[loc.act].scenes[loc.scene].pages.insert(page, at: loc.page + 1)
            } else if let sceneRef = args["scene"], let (a, s) = resolveSceneLocation(sceneRef, in: project, resolver: resolver) {
                project.acts[a].scenes[s].pages.append(page)
            } else if let cur = currentPageID, let loc = project.locate(cur) {
                project.acts[loc.act].scenes[loc.scene].pages.insert(page, at: loc.page + 1)
            } else {
                let a = project.acts.count - 1
                let s = project.acts[a].scenes.count - 1
                project.acts[a].scenes[s].pages.append(page)
            }
            try resolver.register(args.string("tempID"), id: page.id)
            currentPageID = page.id

        case "move_slides":
            guard project.kind == .show else { throw AgentError.invalid("Only shows support moving slides") }
            guard let refs = args.array("slides"), !refs.isEmpty else { throw AgentError.invalid("slides array required") }
            let targetIDs = try refs.map { try resolver.resolveSlideID($0, in: project, currentPageID: currentPageID) }
            let destLoc: (Int, Int)
            if let sceneRef = args["toScene"], let loc = resolveSceneLocation(sceneRef, in: project, resolver: resolver) {
                destLoc = loc
            } else {
                destLoc = (project.acts.count - 1, project.acts[project.acts.count - 1].scenes.count - 1)
            }
            var moved: [StagePage] = []
            for id in targetIDs {
                if let loc = project.locate(id) {
                    moved.append(project.acts[loc.act].scenes[loc.scene].pages.remove(at: loc.page))
                }
            }
            var insertIdx = project.acts[destLoc.0].scenes[destLoc.1].pages.count
            if let beforeRef = args["beforeSlide"] {
                let beforeID = try resolver.resolveSlideID(beforeRef, in: project, currentPageID: currentPageID)
                if let found = project.acts[destLoc.0].scenes[destLoc.1].pages.firstIndex(where: { $0.id == beforeID }) {
                    insertIdx = found
                }
            }
            for (offset, p) in moved.enumerated() {
                project.acts[destLoc.0].scenes[destLoc.1].pages.insert(p, at: insertIdx + offset)
            }

        case "delete_slides":
            guard project.kind == .show else { throw AgentError.invalid("Only shows support deleting slides") }
            guard let refs = args.array("slides"), !refs.isEmpty else { throw AgentError.invalid("slides array required") }
            let removeSet = Set(try refs.map { try resolver.resolveSlideID($0, in: project, currentPageID: currentPageID) })
            guard removeSet.count < project.pages.count else {
                throw AgentError.validation(L("演出中至少须保留 1 个页面。", "A show must keep at least 1 slide."))
            }
            for a in project.acts.indices {
                for s in project.acts[a].scenes.indices {
                    project.acts[a].scenes[s].pages.removeAll { removeSet.contains($0.id) }
                }
                project.acts[a].scenes.removeAll { $0.pages.isEmpty }
            }
            project.acts.removeAll { $0.scenes.isEmpty }
            if let cur = currentPageID, project.locate(cur) == nil { currentPageID = project.pages.first?.id }

        case "rename_structure":
            guard let name = args.string("name"), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AgentError.invalid("name is required")
            }
            if let id = try? resolver.resolveUUID(args["target"]) {
                var renamed = false
                for a in project.acts.indices {
                    if project.acts[a].id == id { project.acts[a].name = name; renamed = true; break }
                    for s in project.acts[a].scenes.indices {
                        if project.acts[a].scenes[s].id == id { project.acts[a].scenes[s].name = name; renamed = true; break }
                        if let p = project.acts[a].scenes[s].pages.firstIndex(where: { $0.id == id }) {
                            project.acts[a].scenes[s].pages[p].name = name; renamed = true; break
                        }
                    }
                    if renamed { break }
                }
                if !renamed { throw AgentError.notFound("Structure target not found") }
            } else {
                throw AgentError.invalid("target UUID or @tempID is required")
            }

        case "update_slide":
            let pageID = try resolver.resolveSlideID(args["slide"], in: project, currentPageID: currentPageID)
            guard let loc = project.locate(pageID) else { throw AgentError.notFound("Slide not found") }
            var page = project[loc]
            if let name = args.string("name") { page.name = name }
            if let bg = args.string("background") { page.background = try AgentFormatting.normalizedHex(bg) }
            if let tr = args.string("transition") {
                guard let kind = TransitionKind(rawValue: tr) else { throw AgentError.invalid("Unknown transition: \(tr)") }
                page.transition = kind
            }
            if let td = args.double("transitionDuration") { page.transitionDuration = max(0, min(60, td)) }
            if let dir = args.string("transitionDirection"), let d = TransitionDirection(rawValue: dir) {
                page.transitionDirection = d
            }
            if let ease = args.string("transitionEasing"), let e = TransitionEasing(rawValue: ease) {
                page.transitionEasing = e
            }
            if let adv = args.string("advance"), let mode = AdvanceMode(rawValue: adv) { page.advance = mode }
            if let advAt = args.double("advanceAt") { page.advanceAt = max(0, min(86400, advAt)) }
            if let notes = args.string("notes") { page.notes = notes }
            if let mix = args.double("mixVolume") { page.mixVolume = max(0, min(1, mix)) }
            if let masterRef = args["master"] {
                if case .null = masterRef { page.masterID = nil; page.masterOptions = nil }
                else { page.masterID = try resolver.resolveMasterID(masterRef, in: project) }
            }
            project[loc] = page

        // Design System: Masters & Text Styles
        case "upsert_master":
            var master: SlideMaster
            if let ref = args["master"], let existingID = try? resolver.resolveMasterID(ref, in: project),
               let existing = project.design?.masters.first(where: { $0.id == existingID }) {
                master = existing
            } else {
                guard let name = args.string("name"), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw AgentError.invalid("name is required for a new master")
                }
                master = SlideMaster(name: name)
            }
            if let name = args.string("name") { master.name = name }
            if let bg = args.string("background") { master.background = try AgentFormatting.normalizedHex(bg) }
            if let clear = args.bool("clearLayers"), clear { master.layers.removeAll() }
            if let svg = args.string("backgroundSVG") {
                let asset = try session.ingestSVG(svg, name: master.name + " bg", into: &project)
                var layer = StageLayer(kind: .image, name: args.string("backgroundName") ?? master.name,
                                       assetID: asset.id, transform: .full, locked: true)
                layer.stretchImage = true
                master.layers.insert(layer, at: 0)
            }
            if let extras = args.array("layers") {
                for item in extras {
                    guard let obj = item.objectValue else { continue }
                    let kind = obj.string("kind") ?? "text"
                    if kind == "svg", let svg = obj.string("svg") {
                        let name = obj.string("name") ?? "Master SVG"
                        let asset = try session.ingestSVG(svg, name: name, into: &project)
                        var layer = StageLayer(kind: .image, name: name, assetID: asset.id,
                                               transform: parseTransform(obj["transform"], default: .full), locked: true)
                        layer.stretchImage = true
                        master.layers.append(layer)
                    } else if kind == "text" {
                        var layer = try buildTextLayer(from: obj, project: project, resolver: resolver)
                        layer.locked = true
                        layer.keyframes = []
                        layer.entrance = .none
                        layer.exit = .none
                        layer.start = 0
                        layer.duration = 0
                        master.layers.append(layer)
                    }
                }
            }
            var design = project.showDesign
            if let idx = design.masters.firstIndex(where: { $0.id == master.id }) {
                design.masters[idx] = master
            } else {
                design.masters.append(master)
            }
            project.showDesign = design
            try resolver.register(args.string("tempID"), id: master.id)

        case "apply_master":
            let masterID = try resolver.resolveMasterID(args["master"], in: project)
            let slideIDs = try resolveSlideSet(args["slides"] ?? args["slide"], in: project, resolver: resolver, currentPageID: currentPageID)
            let options = MasterInheritance(background: args.bool("inheritBackground") ?? true,
                                            layers: args.bool("inheritLayers") ?? true)
            _ = project.applyMaster(masterID, to: slideIDs, inheriting: options)

        case "detach_master":
            let slideIDs = try resolveSlideSet(args["slides"] ?? args["slide"], in: project, resolver: resolver, currentPageID: currentPageID)
            _ = project.detachMasters(from: slideIDs, keepAppearance: args.bool("keepAppearance") ?? true)

        case "delete_master":
            let masterID = try resolver.resolveMasterID(args["master"], in: project)
            project.showDesign.masters.removeAll { $0.id == masterID }
            for a in project.acts.indices {
                for s in project.acts[a].scenes.indices {
                    for p in project.acts[a].scenes[s].pages.indices where project.acts[a].scenes[s].pages[p].masterID == masterID {
                        project.acts[a].scenes[s].pages[p].masterID = nil
                        project.acts[a].scenes[s].pages[p].masterOptions = nil
                    }
                }
            }

        case "upsert_text_style":
            var style: ShowTextStyle
            if let ref = args["style"], let existingID = try? resolver.resolveTextStyleID(ref, in: project),
               let existing = project.design?.textStyles.first(where: { $0.id == existingID }) {
                style = existing
            } else {
                guard let name = args.string("name"), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw AgentError.invalid("name is required for a new text style")
                }
                style = ShowTextStyle(name: name)
            }
            if let name = args.string("name") { style.name = name }
            if let fontName = args.string("fontName") { style.format.fontName = fontName }
            if let fontSize = args.double("fontSize") { style.format.fontSize = max(1, min(4096, fontSize)) }
            if let color = args.string("color") { style.format.color = try AgentFormatting.normalizedHex(color) }
            if let bold = args.bool("bold") { style.format.bold = bold }
            if let italic = args.bool("italic") { style.format.italic = italic }
            if let underline = args.bool("underline") { style.format.underline = underline }
            if let tracking = args.double("tracking") { style.format.tracking = max(-512, min(512, tracking)) }
            if let align = args.string("alignment"), let a = StageAlignment(rawValue: align) { style.alignment = a }
            if let anchor = args.string("anchor"), let an = TextAnchor(rawValue: anchor) { style.anchor = an }
            if let lh = args.double("lineHeight") { style.lineHeight = max(0.5, min(5, lh)) }

            var design = project.showDesign
            if design.textStyles.contains(where: { $0.id == style.id }) {
                project.updateTextStyle(style)
            } else {
                design.textStyles.append(style)
                project.showDesign = design
            }
            try resolver.register(args.string("tempID"), id: style.id)

        case "bind_text_style":
            let pageID = try resolver.resolveSlideID(args["slide"], in: project, currentPageID: currentPageID)
            guard let loc = project.locate(pageID) else { throw AgentError.notFound("Slide not found") }
            let layerID = try resolver.resolveLayerID(args["layer"], in: project[loc])
            if let styleRef = args["style"], !(styleRef == .null) {
                let styleID = try resolver.resolveTextStyleID(styleRef, in: project)
                _ = project.bindTextStyle(styleID, to: [layerID])
            } else {
                _ = project.bindTextStyle(nil, to: [layerID])
            }

        case "delete_text_style":
            let styleID = try resolver.resolveTextStyleID(args["style"], in: project)
            project.deleteTextStyle(styleID)

        // Layers & Media
        case "add_text_layer":
            let pageID = try resolver.resolveSlideID(args["slide"], in: project, currentPageID: currentPageID)
            guard let loc = project.locate(pageID) else { throw AgentError.notFound("Slide not found") }
            let layer = try buildTextLayer(from: args, project: project, resolver: resolver)
            project[loc].layers.append(layer)
            try resolver.register(args.string("tempID"), id: layer.id)

        case "add_shape_layer":
            let pageID = try resolver.resolveSlideID(args["slide"], in: project, currentPageID: currentPageID)
            guard let loc = project.locate(pageID) else { throw AgentError.notFound("Slide not found") }
            let rawShape = args.string("shape") ?? "rectangle"
            guard let shape = StudioShape.allCases.first(where: {
                $0.rawValue == rawShape || $0.englishName.caseInsensitiveCompare(rawShape) == .orderedSame
            }) else {
                throw AgentError.invalid(L("未知形状：\(rawShape)。", "Unknown shape: \(rawShape)."))
            }
            let fill = try AgentFormatting.normalizedHex(args.string("fill") ?? "#3A74DC")
            let outline = try AgentFormatting.normalizedHex(args.string("stroke") ?? "#18324F")
            let weight = max(0, min(28, args.double("strokeWidth") ?? 0))
            let asset = try session.ingestShape(shape, fill: fill, outline: outline, weight: weight, into: &project)
            let defaultTransform = StageTransform(width: shape.size.width, height: shape.size.height)
            var layer = StageLayer(kind: .image, name: args.string("name") ?? shape.title,
                                   assetID: asset.id, transform: parseTransform(args["transform"], default: defaultTransform))
            layer.stretchImage = true
            layer.magicKey = args.string("magicKey")
            if let op = args.double("start") { layer.start = max(0, op) }
            if let dur = args.double("duration") { layer.duration = max(0, dur) }
            project[loc].layers.append(layer)
            try resolver.register(args.string("tempID"), id: layer.id)

        case "add_svg_layer":
            let pageID = try resolver.resolveSlideID(args["slide"], in: project, currentPageID: currentPageID)
            guard let loc = project.locate(pageID) else { throw AgentError.notFound("Slide not found") }
            guard let svg = args.string("svg") else { throw AgentError.invalid("svg markup is required") }
            let name = args.string("name") ?? "Vector Art"
            let asset = try session.ingestSVG(svg, name: name, into: &project)
            let defaultTransform = StageTransform(x: 1280, y: 400, width: 1280, height: 400)
            var layer = StageLayer(kind: .image, name: name, assetID: asset.id,
                                   transform: parseTransform(args["transform"], default: defaultTransform))
            layer.stretchImage = args.bool("stretchImage") ?? true
            layer.locked = args.bool("locked") ?? false
            layer.hidden = args.bool("hidden") ?? false
            layer.magicKey = args.string("magicKey")
            applyTimingAndMotion(args: args, to: &layer)
            if let z = args.int("zIndex"), (0...project[loc].layers.count).contains(z) {
                project[loc].layers.insert(layer, at: z)
            } else {
                project[loc].layers.append(layer)
            }
            try resolver.register(args.string("tempID"), id: layer.id)

        case "import_media_layer":
            let pageID = try resolver.resolveSlideID(args["slide"], in: project, currentPageID: currentPageID)
            guard let loc = project.locate(pageID) else { throw AgentError.notFound("Slide not found") }
            guard let rawPath = args.string("path") else { throw AgentError.invalid("path is required") }
            guard let kindRaw = args.string("kind"), let kind = LayerKind(rawValue: kindRaw),
                  [.image, .video, .music, .sound].contains(kind) else {
                throw AgentError.invalid("kind must be image, video, music, or sound")
            }
            let fileURL = try mediaPolicy.validateReadableFile(rawPath)
            let asset = try session.ingestLocalFile(fileURL, kind: kind, into: &project)
            let defaultTransform: StageTransform = kind == .image || kind == .video ? .full : StageTransform()
            var layer = StageLayer(kind: kind, name: args.string("name") ?? asset.name,
                                   assetID: asset.id, transform: parseTransform(args["transform"], default: defaultTransform))
            if kind == .image { layer.stretchImage = args.bool("stretchImage") ?? true }
            if let vol = args.double("volume") { layer.volume = max(0, min(1, vol)) }
            if let loop = args.bool("loop") { layer.loop = loop }
            if let trim = args.double("trimStart") { layer.trimStart = max(0, trim) }
            if let fadeIn = args.double("fadeIn") { layer.fadeIn = max(0, fadeIn) }
            if let fadeOut = args.double("fadeOut") { layer.fadeOut = max(0, fadeOut) }
            if let cont = args.bool("continueAcrossPages") { layer.continueAcrossPages = cont }
            applyTimingAndMotion(args: args, to: &layer)
            project[loc].layers.append(layer)
            try resolver.register(args.string("tempID"), id: layer.id)

        case "add_visualizer_layer":
            let pageID = try resolver.resolveSlideID(args["slide"], in: project, currentPageID: currentPageID)
            guard let loc = project.locate(pageID) else { throw AgentError.notFound("Slide not found") }
            let style = args.string("style").flatMap(VisualizerStyle.init(rawValue:)) ?? .spectrumBars
            var config = VisualizerConfig(style: style)
            if let bars = args.int("barCount") { config.barCount = max(8, min(64, bars)) }
            if let smooth = args.double("smoothing") { config.smoothing = max(0, min(0.95, smooth)) }
            if let gain = args.double("gain") { config.gain = max(0.1, min(4.0, gain)) }
            if let primary = args.string("primaryHex") { config.primaryHex = try AgentFormatting.normalizedHex(primary) }
            if let secondary = args.string("secondaryHex") { config.secondaryHex = try AgentFormatting.normalizedHex(secondary) }
            if let reactive = args.bool("reactiveToBeats") { config.reactiveToBeats = reactive }
            if let musicID = project[loc].musicLayer?.id { config.sourceTrackID = musicID }
            let defaultPose = StageTransform(x: 1280, y: 560, width: 1680, height: 320)
            var layer = StageLayer(kind: .visualizer, name: args.string("name") ?? L("可视化", "Visualizer"),
                                   transform: parseTransform(args["transform"], default: defaultPose))
            layer.visualizer = config
            applyTimingAndMotion(args: args, to: &layer)
            project[loc].layers.append(layer)
            try resolver.register(args.string("tempID"), id: layer.id)

        case "update_layer":
            let pageID = try resolver.resolveSlideID(args["slide"], in: project, currentPageID: currentPageID)
            guard let loc = project.locate(pageID) else { throw AgentError.notFound("Slide not found") }
            let layerID = try resolver.resolveLayerID(args["layer"], in: project[loc])
            guard let idx = project[loc].layers.firstIndex(where: { $0.id == layerID }) else { throw AgentError.notFound("Layer not found") }
            var layer = project[loc].layers[idx]
            if let name = args.string("name") { layer.name = name }
            if let t = args["transform"] { layer.transform = parseTransform(t, default: layer.transform) }
            if let hidden = args.bool("hidden") { layer.hidden = hidden }
            if let locked = args.bool("locked") { layer.locked = locked }
            if let key = args["magicKey"] { layer.magicKey = key.stringValue }
            if let text = args.string("text"), layer.kind == .text {
                layer.text = text
                if layer.textDetails?.autoHeight != false { StageTextLayout.fitHeight(&layer, force: true) }
            }
            if let color = args.string("color"), layer.kind == .text { layer.color = try AgentFormatting.normalizedHex(color) }
            if let size = args.double("fontSize"), layer.kind == .text {
                layer.fontSize = max(1, min(4096, size))
                if layer.textDetails?.autoHeight != false { StageTextLayout.fitHeight(&layer, force: true) }
            }
            if let fontName = args.string("fontName"), layer.kind == .text { layer.fontName = fontName }
            if let bold = args.bool("bold"), layer.kind == .text { layer.bold = bold }
            if let align = args.string("alignment"), let a = StageAlignment(rawValue: align), layer.kind == .text { layer.alignment = a }
            if let vol = args.double("volume") { layer.volume = max(0, min(1, vol)) }
            if let loop = args.bool("loop") { layer.loop = loop }
            if let cont = args.bool("continueAcrossPages") { layer.continueAcrossPages = cont }
            if let vis = args.object("visualizer"), layer.kind == .visualizer {
                var config = layer.visualizer ?? VisualizerConfig()
                if let s = vis.string("style"), let style = VisualizerStyle(rawValue: s) { config.style = style }
                if let bars = vis.int("barCount") { config.barCount = max(8, min(64, bars)) }
                if let smooth = vis.double("smoothing") { config.smoothing = max(0, min(0.95, smooth)) }
                if let gain = vis.double("gain") { config.gain = max(0.1, min(4, gain)) }
                if let p = vis.string("primaryHex") { config.primaryHex = try AgentFormatting.normalizedHex(p) }
                if let sec = vis.string("secondaryHex") { config.secondaryHex = try AgentFormatting.normalizedHex(sec) }
                if let r = vis.bool("reactiveToBeats") { config.reactiveToBeats = r }
                layer.visualizer = config
            }
            applyTimingAndMotion(args: args, to: &layer)
            if let spans = args.array("spans"), layer.kind == .text {
                try applyRichSpans(spans, to: &layer)
            }
            project[loc].layers[idx] = layer

        case "reorder_layers":
            let pageID = try resolver.resolveSlideID(args["slide"], in: project, currentPageID: currentPageID)
            guard let loc = project.locate(pageID) else { throw AgentError.notFound("Slide not found") }
            guard let orderRefs = args.array("order") else { throw AgentError.invalid("order array required") }
            let orderedIDs = try orderRefs.map { try resolver.resolveLayerID($0, in: project[loc]) }
            let byID = Dictionary(uniqueKeysWithValues: project[loc].layers.map { ($0.id, $0) })
            var rebuilt: [StageLayer] = []
            var seen = Set<UUID>()
            for id in orderedIDs where seen.insert(id).inserted {
                if let layer = byID[id] { rebuilt.append(layer) }
            }
            for layer in project[loc].layers where !seen.contains(layer.id) {
                rebuilt.append(layer)
            }
            project[loc].layers = rebuilt

        case "group_layers":
            let pageID = try resolver.resolveSlideID(args["slide"], in: project, currentPageID: currentPageID)
            guard let loc = project.locate(pageID) else { throw AgentError.notFound("Slide not found") }
            guard let refs = args.array("layers"), !refs.isEmpty else { throw AgentError.invalid("layers array required") }
            let ids = Set(try refs.map { try resolver.resolveLayerID($0, in: project[loc]) })
            let group = LayerGroup(name: args.string("name") ?? L("编组 \((project[loc].layerGroups?.count ?? 0) + 1)",
                                                                 "Group \((project[loc].layerGroups?.count ?? 0) + 1)"))
            var groups = project[loc].layerGroups ?? []
            groups.append(group)
            project[loc].layerGroups = groups
            for i in project[loc].layers.indices where ids.contains(project[loc].layers[i].id) {
                project[loc].layers[i].groupID = group.id
            }
            try resolver.register(args.string("tempID"), id: group.id)

        case "ungroup_layers":
            let pageID = try resolver.resolveSlideID(args["slide"], in: project, currentPageID: currentPageID)
            guard let loc = project.locate(pageID) else { throw AgentError.notFound("Slide not found") }
            let groupID = try resolver.resolveUUID(args["group"])
            for i in project[loc].layers.indices where project[loc].layers[i].groupID == groupID {
                project[loc].layers[i].groupID = nil
            }
            project[loc].layerGroups?.removeAll { $0.id == groupID }
            if project[loc].layerGroups?.isEmpty == true { project[loc].layerGroups = nil }

        case "delete_layers":
            let pageID = try resolver.resolveSlideID(args["slide"], in: project, currentPageID: currentPageID)
            guard let loc = project.locate(pageID) else { throw AgentError.notFound("Slide not found") }
            guard let refs = args.array("layers"), !refs.isEmpty else { throw AgentError.invalid("layers array required") }
            let ids = Set(try refs.map { try resolver.resolveLayerID($0, in: project[loc]) })
            if project[loc].layers.contains(where: { ids.contains($0.id) && $0.kind == .game }) {
                throw AgentError.validation(L("不能直接删除游戏图层；请改用 delete_slides。",
                                              "Cannot delete the game layer directly; use delete_slides instead."))
            }
            project[loc].layers.removeAll { ids.contains($0.id) }
            let activeGroups = Set(project[loc].layers.compactMap(\.groupID))
            project[loc].layerGroups?.removeAll { !activeGroups.contains($0.id) }
            if project[loc].layerGroups?.isEmpty == true { project[loc].layerGroups = nil }

        // Layout & Choreography
        case "arrange_layers":
            let pageID = try resolver.resolveSlideID(args["slide"], in: project, currentPageID: currentPageID)
            guard let loc = project.locate(pageID) else { throw AgentError.notFound("Slide not found") }
            guard let refs = args.array("layers"), !refs.isEmpty else { throw AgentError.invalid("layers array required") }
            let ids = try refs.map { try resolver.resolveLayerID($0, in: project[loc]) }
            let action = args.string("action") ?? "horizontalCenter"
            if action == "fit_to_stage" || action == "fitToStage" {
                let inset = max(0, min(300, args.double("inset") ?? 0))
                let pose = StageTransform(x: 1280, y: 400, width: 2560 - inset * 2, height: 800 - inset * 2)
                for i in project[loc].layers.indices where ids.contains(project[loc].layers[i].id) {
                    project[loc].layers[i].transform = pose
                }
            } else {
                guard let arrangement = MultiLayerArrangement.allCases.first(where: { String(describing: $0) == action }) else {
                    throw AgentError.invalid("Unknown arrange action: \(action)")
                }
                guard ids.count >= arrangement.minimumCount else {
                    throw AgentError.invalid("Arrangement \(action) requires at least \(arrangement.minimumCount) layers.")
                }
                applyArrangement(arrangement, ids: Set(ids), to: &project[loc])
            }

        case "set_layer_motion":
            let pageID = try resolver.resolveSlideID(args["slide"], in: project, currentPageID: currentPageID)
            guard let loc = project.locate(pageID) else { throw AgentError.notFound("Slide not found") }
            let layerID = try resolver.resolveLayerID(args["layer"], in: project[loc])
            guard let idx = project[loc].layers.firstIndex(where: { $0.id == layerID }) else { throw AgentError.notFound("Layer not found") }
            var layer = project[loc].layers[idx]
            applyTimingAndMotion(args: args, to: &layer)
            if let key = args["magicKey"] { layer.magicKey = key.stringValue }
            if let keyframes = args.array("keyframes") {
                layer.keyframes = try keyframes.map { raw in
                    guard let obj = raw.objectValue, let t = obj.double("time") else {
                        throw AgentError.invalid("Each keyframe requires numeric time.")
                    }
                    let pose = parseTransform(obj["transform"], default: layer.transform)
                    var curve: LayerCurve?
                    if let c = obj.object("curve") {
                        curve = LayerCurve(x1: c.double("x1") ?? 1/3, y1: c.double("y1") ?? 1/3,
                                           x2: c.double("x2") ?? 2/3, y2: c.double("y2") ?? 2/3)
                    } else if let cname = obj.string("curve") {
                        switch cname {
                        case "linear": curve = .linear
                        case "easeIn": curve = .easeIn
                        case "easeOut": curve = .easeOut
                        case "easeInOut": curve = .easeInOut
                        case "smooth": curve = .smooth
                        default: break
                        }
                    }
                    var path: LayerPath?
                    if let p = obj.object("path") {
                        path = LayerPath(dx1: p.double("dx1") ?? 0, dy1: p.double("dy1") ?? 0,
                                         dx2: p.double("dx2") ?? 0, dy2: p.double("dy2") ?? 0)
                    }
                    return LayerKeyframe(time: max(0, min(86400, t)), transform: pose, curve: curve, path: path)
                }.sorted { $0.time < $1.time }
            }
            if let beat = args.object("beatMotion") {
                let effect = beat.string("effect").flatMap(BeatMotion.Effect.init(rawValue:)) ?? .scale
                let interval = beat.string("interval").flatMap(BeatMotion.Interval.init(rawValue:)) ?? .beat
                layer.beatMotion = BeatMotion(effect: effect,
                                              strength: max(0, min(2, beat.double("strength") ?? 0.3)),
                                              interval: interval,
                                              accent: beat.bool("accent") ?? false)
            } else if case .null = args["beatMotion"] {
                layer.beatMotion = nil
            }
            if let trig = args.object("animationTrigger") {
                let kind = trig.string("kind").flatMap(AnimationTrigger.Kind.init(rawValue:)) ?? .timeline
                var cueID: UUID?
                if let cueRef = trig["cueID"] { cueID = try resolver.resolveUUID(cueRef) }
                layer.animationTrigger = AnimationTrigger(
                    kind: kind,
                    step: max(1, min(9999, trig.int("step") ?? 1)),
                    musicTime: max(0, trig.double("musicTime") ?? 0),
                    cueID: cueID,
                    event: trig.string("event") ?? "hit",
                    player: trig.int("player"),
                    delay: max(0, trig.double("delay") ?? 0),
                    retrigger: trig.string("retrigger").flatMap(AnimationTrigger.Retrigger.init(rawValue:)) ?? .once
                )
            } else if case .null = args["animationTrigger"] {
                layer.animationTrigger = nil
            }
            project[loc].layers[idx] = layer

        // Captions & Stage Cues
        case "set_subtitles":
            let pageID = try resolver.resolveSlideID(args["slide"], in: project, currentPageID: currentPageID)
            guard let loc = project.locate(pageID) else { throw AgentError.notFound("Slide not found") }
            if args.bool("clear") == true {
                project[loc].subtitleTrack = nil
                return
            }
            var track = project[loc].subtitleTrack ?? SubtitleTrack()
            if let enabled = args.bool("enabled") { track.enabled = enabled }
            if let styleObj = args.object("style") {
                if let pos = styleObj.string("position"), let p = SubtitleStyle.Position(rawValue: pos) { track.style.position = p }
                if let fs = styleObj.double("fontSize") { track.style.fontSize = max(16, min(150, fs)) }
                if let bold = styleObj.bool("bold") { track.style.bold = bold }
                if let c = styleObj.string("color") { track.style.color = try AgentFormatting.normalizedHex(c) }
                if let bg = styleObj.string("background") { track.style.background = try AgentFormatting.normalizedHex(bg) }
                if let op = styleObj.double("backgroundOpacity") { track.style.backgroundOpacity = max(0, min(1, op)) }
                if let m = styleObj.double("margin") { track.style.margin = max(0, min(240, m)) }
            }
            if let srt = args.string("srt") {
                guard let data = srt.data(using: .utf8) else { throw AgentError.invalid("Invalid SRT UTF-8") }
                track.items = try CaptionSRT.parse(data)
            } else if let items = args.array("items") {
                track.items = try items.map { raw in
                    guard let obj = raw.objectValue,
                          let start = obj.double("start"),
                          let end = obj.double("end"),
                          let text = obj.string("text") else {
                        throw AgentError.invalid("Each subtitle item needs start, end, and text.")
                    }
                    return SubtitleCue(start: start, end: end, text: text)
                }
            }
            try track.validate()
            project[loc].subtitleTrack = track

        case "set_stage_cues":
            let pageID = try resolver.resolveSlideID(args["slide"], in: project, currentPageID: currentPageID)
            guard let loc = project.locate(pageID) else { throw AgentError.notFound("Slide not found") }
            if args.bool("clear") == true {
                project[loc].stageCues = nil
                return
            }
            guard let rawCues = args.array("cues") else { throw AgentError.invalid("cues array required") }
            var cues: [StageCue] = try rawCues.map { raw in
                guard let obj = raw.objectValue,
                      let time = obj.double("time"),
                      let text = obj.string("text") else {
                    throw AgentError.invalid("Each stage cue requires time and text.")
                }
                let kind = obj.string("kind").flatMap(StageCue.Kind.init(rawValue:)) ?? .general
                let cue = StageCue(time: max(0, time), text: text,
                                   leadTime: max(0, obj.double("leadTime") ?? 5.0), kind: kind)
                try resolver.register(obj.string("tempID"), id: cue.id)
                return cue
            }
            cues.sort { $0.time < $1.time }
            project[loc].stageCues = cues.isEmpty ? nil : cues

        default:
            throw AgentError.invalid(L("未知的 edit_stage 操作：\(type)。", "Unknown edit_stage op: \(type)."))
        }
    }

    // MARK: - Helpers

    static func parseTransform(_ value: JSONValue?, default base: StageTransform) -> StageTransform {
        guard let obj = value?.objectValue else { return base }
        var t = base
        if let x = obj.double("x") { t.x = x }
        if let y = obj.double("y") { t.y = y }
        if let w = obj.double("width") { t.width = max(1, w) }
        if let h = obj.double("height") { t.height = max(1, h) }
        if let r = obj.double("rotation") { t.rotation = r }
        if let o = obj.double("opacity") { t.opacity = max(0, min(1, o)) }
        // Optional top-left convenience positioning: if `left`/`top` given, derive center x/y.
        if let left = obj.double("left") { t.x = left + t.width / 2 }
        if let top = obj.double("top") { t.y = top + t.height / 2 }
        return t
    }

    static func applyTimingAndMotion(args: [String: JSONValue], to layer: inout StageLayer) {
        if let start = args.double("start") { layer.start = max(0, start) }
        if let dur = args.double("duration") { layer.duration = max(0, dur) }
        if let ent = args.string("entrance"), let m = Motion(rawValue: ent) { layer.entrance = m }
        if let ex = args.string("exit"), let m = Motion(rawValue: ex) { layer.exit = m }
        if let md = args.double("motionDuration") { layer.motionDuration = max(0, min(60, md)) }
    }

    private static func buildTextLayer(from args: [String: JSONValue], project: StageProject,
                                       resolver: AgentTargetResolver) throws -> StageLayer {
        guard let text = args.string("text") else { throw AgentError.invalid("text is required") }
        let fontSize = max(1, min(4096, args.double("fontSize") ?? 96))
        let defaultPose = StageTransform(x: 1280, y: 400, width: 1400, height: fontSize * 1.55)
        var layer = StageLayer(
            kind: .text,
            name: args.string("name") ?? String(text.prefix(24)).replacingOccurrences(of: "\n", with: " "),
            transform: parseTransform(args["transform"], default: defaultPose),
            text: text,
            color: try AgentFormatting.normalizedHex(args.string("color") ?? "#FFFFFF"),
            fontSize: fontSize,
            fontName: args.string("fontName") ?? "",
            bold: args.bool("bold") ?? true,
            alignment: args.string("alignment").flatMap(StageAlignment.init(rawValue:)) ?? .center
        )
        var details = layer.textDetails ?? TextDetails(anchor: .middle)
        if let italic = args.bool("italic") { details.italic = italic }
        if let underline = args.bool("underline") { details.underline = underline }
        if let tracking = args.double("tracking") { details.tracking = max(-512, min(512, tracking)) }
        if let lh = args.double("lineHeight") { details.lineHeight = max(0.5, min(5, lh)) }
        if let anchor = args.string("anchor"), let an = TextAnchor(rawValue: anchor) { details.anchor = an }
        if let autoH = args.bool("autoHeight") { details.autoHeight = autoH }
        layer.textDetails = details
        if let styleRef = args["textStyle"] {
            let styleID = try resolver.resolveTextStyleID(styleRef, in: project)
            if let style = project.design?.textStyles.first(where: { $0.id == styleID }) {
                style.apply(to: &layer, linked: true)
            }
        }
        if let spans = args.array("spans") {
            try applyRichSpans(spans, to: &layer)
        }
        applyTimingAndMotion(args: args, to: &layer)
        if let key = args.string("magicKey") { layer.magicKey = key }
        if layer.textDetails?.autoHeight != false { StageTextLayout.fitHeight(&layer) }
        return layer
    }

    private static func applyRichSpans(_ rawSpans: [JSONValue], to layer: inout StageLayer) throws {
        let attributed = NSMutableAttributedString(attributedString: StageTextLayout.attributed(layer))
        let nsText = layer.text as NSString
        for raw in rawSpans {
            guard let obj = raw.objectValue else { continue }
            let range: NSRange
            if let sub = obj.string("match"), !sub.isEmpty {
                range = nsText.range(of: sub)
                guard range.location != NSNotFound else {
                    throw AgentError.notFound(L("在文本中找不到匹配子串「\(sub)」。", "Substring “\(sub)” not found in text."))
                }
            } else if let loc = obj.int("location"), let len = obj.int("length"),
                      loc >= 0, len > 0, loc + len <= nsText.length {
                range = NSRange(location: loc, length: len)
            } else {
                throw AgentError.invalid("Each span requires 'match' or valid UTF-16 'location'+'length'.")
            }
            let color = try obj.string("color").map(AgentFormatting.normalizedHex)
            let updated = StageTextLayout.applying({ fmt in
                if let c = color { fmt.color = c }
                if let s = obj.double("fontSize") { fmt.fontSize = max(1, min(4096, s)) }
                if let f = obj.string("fontName") { fmt.fontName = f }
                if let b = obj.bool("bold") { fmt.bold = b }
                if let i = obj.bool("italic") { fmt.italic = i }
                if let u = obj.bool("underline") { fmt.underline = u }
                if let st = obj.bool("strikethrough") { fmt.strikethrough = st }
                if let tr = obj.double("tracking") { fmt.tracking = max(-512, min(512, tr)) }
            }, to: attributed, range: range, layer: layer)
            attributed.setAttributedString(updated)
        }
        StageTextLayout.store(attributed, in: &layer)
    }

    private static func applyArrangement(_ arrangement: MultiLayerArrangement, ids: Set<UUID>, to page: inout StagePage) {
        let indices = page.layers.indices.filter { ids.contains(page.layers[$0].id) && !page.layers[$0].locked }
        guard indices.count >= arrangement.minimumCount else { return }
        let rects = indices.map { CanvasGeometry.extent(page.layers[$0].transform) }
        guard let first = rects.first else { return }
        let bounds = rects.dropFirst().reduce(first) { $0.union($1) }

        switch arrangement {
        case .left:
            for (i, r) in zip(indices, rects) { page.layers[i].transform.x += bounds.minX - r.minX }
        case .right:
            for (i, r) in zip(indices, rects) { page.layers[i].transform.x += bounds.maxX - r.maxX }
        case .horizontalCenter:
            for (i, r) in zip(indices, rects) { page.layers[i].transform.x += bounds.midX - r.midX }
        case .top:
            for (i, r) in zip(indices, rects) { page.layers[i].transform.y += bounds.minY - r.minY }
        case .bottom:
            for (i, r) in zip(indices, rects) { page.layers[i].transform.y += bounds.maxY - r.maxY }
        case .verticalCenter:
            for (i, r) in zip(indices, rects) { page.layers[i].transform.y += bounds.midY - r.midY }
        case .horizontalSpacing:
            let sorted = zip(indices, rects).sorted { $0.1.midX < $1.1.midX }
            let totalWidth = sorted.reduce(0.0) { $0 + $1.1.width }
            let gap = (bounds.width - totalWidth) / Double(sorted.count - 1)
            var cursor = bounds.minX
            for (i, r) in sorted {
                page.layers[i].transform.x += (cursor + r.width / 2) - r.midX
                cursor += r.width + gap
            }
        case .verticalSpacing:
            let sorted = zip(indices, rects).sorted { $0.1.midY < $1.1.midY }
            let totalHeight = sorted.reduce(0.0) { $0 + $1.1.height }
            let gap = (bounds.height - totalHeight) / Double(sorted.count - 1)
            var cursor = bounds.minY
            for (i, r) in sorted {
                page.layers[i].transform.y += (cursor + r.height / 2) - r.midY
                cursor += r.height + gap
            }
        case .horizontalCenters:
            let sorted = zip(indices, rects).sorted { $0.1.midX < $1.1.midX }
            let start = sorted.first!.1.midX, end = sorted.last!.1.midX
            let step = (end - start) / Double(sorted.count - 1)
            for (n, pair) in sorted.enumerated() {
                page.layers[pair.0].transform.x += (start + Double(n) * step) - pair.1.midX
            }
        case .verticalCenters:
            let sorted = zip(indices, rects).sorted { $0.1.midY < $1.1.midY }
            let start = sorted.first!.1.midY, end = sorted.last!.1.midY
            let step = (end - start) / Double(sorted.count - 1)
            for (n, pair) in sorted.enumerated() {
                page.layers[pair.0].transform.y += (start + Double(n) * step) - pair.1.midY
            }
        }
    }

    private static func resolveActIndex(_ ref: JSONValue?, in project: StageProject) -> Int? {
        guard let ref else { return nil }
        if let i = ref.intValue, project.acts.indices.contains(i - 1) { return i - 1 }
        if let s = ref.stringValue {
            if let uuid = UUID(uuidString: s), let i = project.acts.firstIndex(where: { $0.id == uuid }) { return i }
            return project.acts.firstIndex(where: { $0.name == s })
        }
        return nil
    }

    private static func resolveSceneLocation(_ ref: JSONValue, in project: StageProject,
                                             resolver: AgentTargetResolver) -> (Int, Int)? {
        if let uuid = try? resolver.resolveUUID(ref) {
            for a in project.acts.indices {
                if let s = project.acts[a].scenes.firstIndex(where: { $0.id == uuid }) { return (a, s) }
            }
        }
        if let name = ref.stringValue {
            for a in project.acts.indices {
                if let s = project.acts[a].scenes.firstIndex(where: { $0.name == name }) { return (a, s) }
            }
        }
        return nil
    }

    private static func resolveSlideSet(_ ref: JSONValue?, in project: StageProject,
                                        resolver: AgentTargetResolver, currentPageID: UUID?) throws -> Set<UUID> {
        guard let ref else {
            return Set([try resolver.resolveSlideID(nil, in: project, currentPageID: currentPageID)])
        }
        if let arr = ref.arrayValue {
            return Set(try arr.map { try resolver.resolveSlideID($0, in: project, currentPageID: currentPageID) })
        }
        if ref.stringValue?.lowercased() == "all" {
            return Set(project.pages.map(\.id))
        }
        return Set([try resolver.resolveSlideID(ref, in: project, currentPageID: currentPageID)])
    }
}
