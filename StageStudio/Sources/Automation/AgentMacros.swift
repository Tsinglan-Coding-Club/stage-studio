import Foundation

/// High-level stage design macros executed atomically through the shared validator.
enum AgentMacros {
    static let presetNames = [
        "game_plus_visualizer",
        "hero_title_asymmetric",
        "dialogue_bottom_safe",
        "three_zone_showcase",
        "safe_center_callout"
    ]

    static func apply(
        macro: String,
        args: [String: JSONValue],
        summary: String,
        dryRun: Bool,
        project sourceProject: StageProject,
        assets sourceAssets: StudioAssets,
        currentPageID: UUID?
    ) throws -> AgentTransactionOutcome {
        var project = sourceProject
        let session = try AgentAssetSession(base: sourceAssets)
        let resolver = AgentTargetResolver()
        var warnings: [String] = []
        var touched = Set<UUID>()

        switch macro {
        case "apply_palette_theme":
            let bg = try args.string("background").map(AgentFormatting.normalizedHex)
            let primary = try args.string("primaryColor").map(AgentFormatting.normalizedHex)
            let accent = try args.string("accentColor").map(AgentFormatting.normalizedHex)
            let textColor = try args.string("textColor").map(AgentFormatting.normalizedHex)
            let scopeSlides: Set<UUID>
            if let refs = args.array("slides") {
                scopeSlides = Set(try refs.map { try resolver.resolveSlideID($0, in: project, currentPageID: currentPageID) })
            } else {
                scopeSlides = Set(project.pages.map(\.id))
            }
            if let bg, var design = project.design {
                let targetMasters = Set(project.pages.filter { scopeSlides.contains($0.id) }.compactMap(\.masterID))
                for i in design.masters.indices where scopeSlides.count == project.pages.count || targetMasters.contains(design.masters[i].id) {
                    design.masters[i].background = bg
                }
                project.design = design
            }
            if let textColor, var design = project.design {
                for i in design.textStyles.indices {
                    design.textStyles[i].format.color = textColor
                    project.updateTextStyle(design.textStyles[i])
                }
            }
            for a in project.acts.indices {
                for s in project.acts[a].scenes.indices {
                    for p in project.acts[a].scenes[s].pages.indices where scopeSlides.contains(project.acts[a].scenes[s].pages[p].id) {
                        var page = project.acts[a].scenes[s].pages[p]
                        if let bg { page.background = bg }
                        if let textColor {
                            for li in page.layers.indices where page.layers[li].kind == .text && page.layers[li].textStyleID == nil {
                                page.layers[li].color = textColor
                            }
                            page.subtitleTrack?.style.color = textColor
                        }
                        if let bg {
                            page.subtitleTrack?.style.background = bg
                        }
                        if primary != nil || accent != nil {
                            for li in page.layers.indices where page.layers[li].kind == .visualizer {
                                if let primary { page.layers[li].visualizer?.primaryHex = primary }
                                if let accent { page.layers[li].visualizer?.secondaryHex = accent }
                            }
                        }
                        project.acts[a].scenes[s].pages[p] = page
                        touched.insert(page.id)
                    }
                }
            }

        case "pair_magic_move":
            let fromID = try resolver.resolveSlideID(args["fromSlide"], in: project, currentPageID: currentPageID)
            let toID = try resolver.resolveSlideID(args["toSlide"], in: project, currentPageID: currentPageID)
            guard let fromLoc = project.locate(fromID), let toLoc = project.locate(toID) else {
                throw AgentError.notFound("Source or destination slide not found.")
            }
            var fromPage = project[fromLoc]
            var toPage = project[toLoc]
            var pairedCount = 0
            if let explicitPairs = args.array("pairs") {
                for raw in explicitPairs {
                    guard let obj = raw.objectValue,
                          let key = obj.string("magicKey"), !key.isEmpty else { continue }
                    let srcLayerID = try resolver.resolveLayerID(obj["fromLayer"], in: fromPage)
                    let dstLayerID = try resolver.resolveLayerID(obj["toLayer"], in: toPage)
                    if let si = fromPage.layers.firstIndex(where: { $0.id == srcLayerID }),
                       let di = toPage.layers.firstIndex(where: { $0.id == dstLayerID }) {
                        fromPage.layers[si].magicKey = key
                        toPage.layers[di].magicKey = key
                        pairedCount += 1
                    }
                }
            } else {
                // Auto-pair layers sharing the exact same non-audio name
                for si in fromPage.layers.indices where !fromPage.layers[si].kind.isAudio {
                    let name = fromPage.layers[si].name
                    if let di = toPage.layers.firstIndex(where: { !$0.kind.isAudio && $0.name == name }) {
                        let key = fromPage.layers[si].magicKey ?? "mm_\(name.prefix(16))_\(pairedCount + 1)"
                        fromPage.layers[si].magicKey = key
                        toPage.layers[di].magicKey = key
                        pairedCount += 1
                    }
                }
            }
            toPage.transition = .magicMove
            toPage.transitionDuration = max(0.1, min(10, args.double("duration") ?? 1.2))
            toPage.transitionEasing = args.string("easing").flatMap(TransitionEasing.init(rawValue:)) ?? .easeInOut
            project[fromLoc] = fromPage
            project[toLoc] = toPage
            touched.formUnion([fromID, toID])
            if pairedCount == 0 {
                warnings.append(L("未找到可配对的图层；已开启神奇移动转场。", "No matching layers found to pair; Magic Move transition was enabled."))
            }

        case "apply_stage_layout":
            let pageID = try resolver.resolveSlideID(args["slide"], in: project, currentPageID: currentPageID)
            guard let loc = project.locate(pageID) else { throw AgentError.notFound("Slide not found.") }
            let preset = args.string("preset") ?? "hero_title_asymmetric"
            var page = project[loc]
            let title = args.string("title") ?? page.name
            let subtitle = args.string("subtitle") ?? ""
            let accent = try AgentFormatting.normalizedHex(args.string("accentColor") ?? "#FFE8B0")
            let bodyColor = try AgentFormatting.normalizedHex(args.string("textColor") ?? "#EAEFF7")

            switch preset {
            case "game_plus_visualizer":
                if let gi = page.layers.firstIndex(where: { $0.kind == .game }) {
                    page.layers[gi].transform = StageTransform(x: 920, y: 400, width: 1760, height: 740)
                }
                let visPose = StageTransform(x: 2170, y: 400, width: 660, height: 640)
                if let vi = page.layers.firstIndex(where: { $0.kind == .visualizer }) {
                    page.layers[vi].transform = visPose
                } else {
                    var cfg = VisualizerConfig(style: .spectrumBars, barCount: 24, primaryHex: accent, secondaryHex: "#5BD6FF")
                    cfg.sourceTrackID = page.musicLayer?.id
                    var vis = StageLayer(kind: .visualizer, name: L("同屏可视化", "Co-Screen Visualizer"), transform: visPose)
                    vis.visualizer = cfg
                    page.layers.append(vis)
                }

            case "hero_title_asymmetric":
                let heading = makeText(title, name: L("主标题", "Hero Title"), x: 880, y: 360, width: 1320, size: 144, color: accent, align: .left, bold: true)
                page.layers.append(heading)
                if !subtitle.isEmpty {
                    let sub = makeText(subtitle, name: L("副标题", "Subtitle"), x: 880, y: 525, width: 1280, size: 48, color: bodyColor, align: .left, bold: false)
                    page.layers.append(sub)
                }

            case "dialogue_bottom_safe":
                let line = makeText(title, name: L("剧情主句", "Dialogue Line"), x: 1280, y: 630, width: 2040, size: 58, color: bodyColor, align: .center, bold: false)
                page.layers.append(line)

            case "three_zone_showcase":
                let items = args.array("labels")?.compactMap(\.stringValue) ?? ["01", "02", "03"]
                for i in 0..<3 {
                    let x = 512.0 + Double(i) * 768.0
                    let card = try session.ingestShape(.round, fill: "#1C2E4A", outline: accent, weight: 3, into: &project)
                    var bgLayer = StageLayer(kind: .image, name: "Zone \(i + 1)", assetID: card.id,
                                             transform: StageTransform(x: x, y: 410, width: 640, height: 480))
                    bgLayer.stretchImage = true
                    page.layers.append(bgLayer)
                    let labelText = items.indices.contains(i) ? items[i] : "0\(i + 1)"
                    page.layers.append(makeText(labelText, name: "Label \(i + 1)", x: x, y: 410, width: 560, size: 56, color: bodyColor, align: .center, bold: true))
                }

            case "safe_center_callout":
                let pill = try session.ingestShape(.round, fill: "#16243D", outline: accent, weight: 4, into: &project)
                var card = StageLayer(kind: .image, name: L("聚焦底板", "Callout Card"), assetID: pill.id,
                                      transform: StageTransform(x: 1280, y: 400, width: 1840, height: 440))
                card.stretchImage = true
                page.layers.append(card)
                page.layers.append(makeText(title, name: L("聚焦标题", "Callout Title"), x: 1280, y: subtitle.isEmpty ? 400 : 350, width: 1680, size: 112, color: accent, align: .center, bold: true))
                if !subtitle.isEmpty {
                    page.layers.append(makeText(subtitle, name: L("聚焦说明", "Callout Subtitle"), x: 1280, y: 490, width: 1580, size: 44, color: bodyColor, align: .center, bold: false))
                }

            default:
                throw AgentError.invalid("Unknown layout preset '\(preset)'. Available: \(presetNames.joined(separator: ", "))")
            }

            project[loc] = page
            touched.insert(pageID)

        default:
            throw AgentError.invalid("Unknown macro: \(macro)")
        }

        try project.validateStructure()
        let changes = ProjectVersionChanges(current: sourceProject, version: project)
        return AgentTransactionOutcome(
            summary: summary.isEmpty ? L("AI 设计宏 · \(macro)", "AI macro · \(macro)") : summary,
            dryRun: dryRun,
            beforeProject: sourceProject,
            afterProject: project,
            assetSession: session,
            createdIDs: [:],
            warnings: warnings,
            touchedPageIDs: touched,
            changes: changes
        )
    }

    private static func makeText(_ text: String, name: String, x: Double, y: Double, width: Double,
                                 size: Double, color: String, align: StageAlignment, bold: Bool) -> StageLayer {
        var layer = StageLayer(
            kind: .text, name: name,
            transform: StageTransform(x: x, y: y, width: width, height: size * 1.55),
            text: text, color: color, fontSize: size, bold: bold, alignment: align
        )
        layer.textDetails = TextDetails(anchor: .middle)
        StageTextLayout.fitHeight(&layer)
        return layer
    }
}
