import Foundation

/// Pure Swift MCP stdio JSON-RPC 2.0 server with live-bridge proxy + headless fallback.
final class AgentMCPServer {
    static let protocolVersion = "2024-11-05"
    static let serverName = "stage-studio"

    private let bridgeClient: AgentBridgeClient
    private let mediaPolicy: AgentMediaPolicy
    private let versionsRootOverride: URL?

    // Headless state (lazy)
    private var headlessProject: StageProject?
    private var headlessAssets: StudioAssets?
    private var headlessURL: URL?
    private var headlessHistory: [AgentHistoryEntry] = []

    init(bridgeClient: AgentBridgeClient = AgentBridgeClient(),
         mediaPolicy: AgentMediaPolicy = AgentMediaPolicy(),
         versionsRootOverride: URL? = nil) {
        self.bridgeClient = bridgeClient
        self.mediaPolicy = mediaPolicy
        self.versionsRootOverride = versionsRootOverride
    }

    // MARK: - Stdio Loop

    func runStdio() {
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard let data = trimmed.data(using: .utf8),
                  let request = try? JSONDecoder().decode(JSONRPCRequest.self, from: data) else {
                let err = JSONRPCResponse.failure(id: .null, code: -32700, message: "Parse error")
                emit(err)
                continue
            }
            if let response = handleRequest(request) {
                emit(response)
            }
        }
    }

    private func emit(_ response: JSONRPCResponse) {
        guard var data = try? JSONEncoder().encode(response) else { return }
        data.append(0x0A)
        FileHandle.standardOutput.write(data)
    }

    // MARK: - Request Dispatch (Testable directly without pipes)

    func handleRequest(_ request: JSONRPCRequest) -> JSONRPCResponse? {
        // Notifications carry no `id` and expect no reply.
        guard let id = request.id else { return nil }
        let params = request.params?.objectValue ?? [:]

        switch request.method {
        case "initialize":
            return .success(id: id, result: .object([
                "protocolVersion": .string(Self.protocolVersion),
                "capabilities": .object([
                    "tools": .object(["listChanged": .bool(false)]),
                    "resources": .object(["subscribe": .bool(false), "listChanged": .bool(false)]),
                    "prompts": .object(["listChanged": .bool(false)])
                ]),
                "serverInfo": .object([
                    "name": .string(Self.serverName),
                    "version": .string(AgentBridgeServer.appVersion)
                ])
            ]))

        case "ping":
            return .success(id: id, result: .object([:]))

        case "tools/list":
            return .success(id: id, result: .object([
                "tools": .array(Self.toolDefinitions.map(\.json))
            ]))

        case "tools/call":
            guard let toolName = params.string("name") else {
                return .failure(id: id, code: -32602, message: "Missing tool name")
            }
            let args = params.object("arguments") ?? [:]
            let result = callTool(name: toolName, arguments: args)
            return .success(id: id, result: result.json)

        case "resources/list":
            return .success(id: id, result: .object([
                "resources": .array(Self.resourceDefinitions.map(\.json))
            ]))

        case "resources/read":
            guard let uri = params.string("uri") else {
                return .failure(id: id, code: -32602, message: "Missing resource uri")
            }
            do {
                let text = try readResource(uri: uri)
                return .success(id: id, result: .object([
                    "contents": .array([
                        .object([
                            "uri": .string(uri),
                            "mimeType": .string(uri.hasSuffix("design-system") ? "text/markdown" : "application/json"),
                            "text": .string(text)
                        ])
                    ])
                ]))
            } catch {
                return .failure(id: id, code: -32002, message: error.localizedDescription)
            }

        case "prompts/list":
            return .success(id: id, result: .object([
                "prompts": .array(Self.promptDefinitions.map(\.json))
            ]))

        case "prompts/get":
            guard let name = params.string("name") else {
                return .failure(id: id, code: -32602, message: "Missing prompt name")
            }
            let args = params.object("arguments") ?? [:]
            guard let result = getPrompt(name: name, arguments: args) else {
                return .failure(id: id, code: -32602, message: "Unknown prompt: \(name)")
            }
            return .success(id: id, result: result)

        default:
            return .failure(id: id, code: -32601, message: "Method not found: \(request.method)")
        }
    }

    // MARK: - Tool Routing (Live Bridge Proxy vs Headless)

    private func shouldProxyToLive(arguments: [String: JSONValue]) -> Bool {
        if arguments.string("projectPath") != nil { return false }
        return bridgeClient.activeDiscovery != nil
    }

    func callTool(name: String, arguments: [String: JSONValue]) -> MCPToolResult {
        if name == "studio_status" {
            if bridgeClient.activeDiscovery != nil,
               let resp = try? bridgeClient.send(AgentBridgeRequest(tool: name, arguments: .object(arguments))),
               resp.ok {
                return resp.toMCPResult()
            }
            return .json(headlessStatus())
        }

        if name == "list_catalog" {
            return .json(AgentInspection.listCatalog())
        }

        if shouldProxyToLive(arguments: arguments) {
            do {
                let response = try bridgeClient.send(AgentBridgeRequest(tool: name, arguments: .object(arguments)))
                return response.toMCPResult()
            } catch let error as AgentError {
                return .error(error)
            } catch {
                return .error(.bridge(error.localizedDescription))
            }
        }

        return callHeadless(name: name, arguments: arguments)
    }

    // MARK: - Headless Execution

    private func callHeadless(name: String, arguments: [String: JSONValue]) -> MCPToolResult {
        do {
            if let explicitPath = arguments.string("projectPath") {
                let normalized = URL(fileURLWithPath: explicitPath).standardizedFileURL.path
                if headlessURL?.path != normalized {
                    try loadHeadless(path: explicitPath)
                }
            }
            switch name {
            case "manage_document":
                return try handleHeadlessDocument(arguments)

            case "list_agent_history":
                return .json(.object([
                    "entries": .array(headlessHistory.map { e in
                        .object([
                            "id": .string(e.id.uuidString),
                            "tool": .string(e.tool),
                            "summary": .string(e.summary),
                            "status": .string(e.status.rawValue),
                            "changedSlides": .int(e.changedSlides),
                            "addedAssets": .int(e.addedAssets)
                        ])
                    })
                ]))

            case "discard_pending_proposal":
                return .error(.notFound("No pending proposals exist in headless mode."))

            case "get_show_outline":
                let (project, assets) = try ensureHeadlessLoaded()
                return .json(AgentInspection.getShowOutline(project: project, assets: assets))

            case "get_slide_detail":
                let (project, assets) = try ensureHeadlessLoaded()
                let pageID = try AgentTargetResolver().resolveSlideID(arguments["slide"], in: project, currentPageID: project.pages.first?.id)
                return .json(try AgentInspection.getSlideDetail(project: project, pageID: pageID, assets: assets))

            case "get_game_detail":
                let (project, assets) = try ensureHeadlessLoaded()
                let pageID = try AgentTargetResolver().resolveSlideID(arguments["slide"], in: project, currentPageID: project.pages.first?.id)
                return .json(try AgentInspection.getGameDetail(project: project, pageID: pageID, assets: assets))

            case "analyze_slide_layout":
                let (project, assets) = try ensureHeadlessLoaded()
                let pageID = try AgentTargetResolver().resolveSlideID(arguments["slide"], in: project, currentPageID: project.pages.first?.id)
                return .json(try AgentInspection.analyzeSlideLayout(project: project, pageID: pageID, assets: assets))

            case "run_preflight":
                let (project, assets) = try ensureHeadlessLoaded()
                return .json(AgentInspection.runPreflight(project: project, assets: assets))

            case "analyze_audio_beat":
                let (project, assets) = try ensureHeadlessLoaded()
                let pageID = try AgentTargetResolver().resolveSlideID(arguments["slide"], in: project, currentPageID: project.pages.first?.id)
                return .json(try AgentInspection.analyzeAudioBeat(project: project, pageID: pageID, assets: assets))

            case "render_slide":
                let (project, assets) = try ensureHeadlessLoaded()
                let pageID = try AgentTargetResolver().resolveSlideID(arguments["slide"], in: project, currentPageID: project.pages.first?.id)
                let overlays = Set((arguments.array("overlays") ?? []).compactMap(\.stringValue))
                let out = try AgentRenderer.renderSlide(
                    project: project, pageID: pageID, assets: assets,
                    time: arguments.double("time") ?? 0,
                    width: arguments.int("width") ?? 1280,
                    overlays: overlays,
                    simulate1080p: arguments.bool("simulate1080p") ?? false,
                    editing: arguments.bool("editing") ?? false,
                    gameState: arguments.string("gameState"),
                    gameEvent: arguments.string("gameEvent"),
                    gameEventTime: arguments.double("gameEventTime") ?? 0,
                    selectedPlayer: arguments.int("selectedPlayer") ?? 0
                )
                return .json(out.metadata, extraBlocks: [.image(base64: out.base64, mimeType: "image/png")])

            case "render_storyboard":
                let (project, assets) = try ensureHeadlessLoaded()
                let resolver = AgentTargetResolver()
                let slideIDs = try arguments.array("slides")?.map {
                    try resolver.resolveSlideID($0, in: project, currentPageID: project.pages.first?.id)
                }
                let times = arguments.array("times")?.compactMap(\.doubleValue)
                let fromID = try arguments["fromSlide"].map { try resolver.resolveSlideID($0, in: project, currentPageID: project.pages.first?.id) }
                let toID = try arguments["toSlide"].map { try resolver.resolveSlideID($0, in: project, currentPageID: project.pages.first?.id) }
                let out = try AgentRenderer.renderStoryboard(
                    project: project, assets: assets, slideIDs: slideIDs, times: times,
                    fromSlideID: fromID, toSlideID: toID,
                    transitionProgress: arguments.double("transitionProgress") ?? 0.5,
                    columns: arguments.int("columns") ?? 2,
                    tileWidth: arguments.int("tileWidth") ?? 800
                )
                return .json(out.metadata, extraBlocks: [.image(base64: out.base64, mimeType: "image/png")])

            case "edit_stage":
                let (project, assets) = try ensureHeadlessLoaded()
                let outcome = try AgentStageOps.apply(
                    ops: arguments.array("ops") ?? [],
                    summary: arguments.string("summary") ?? "",
                    dryRun: arguments.bool("dryRun") ?? false,
                    project: project, assets: assets,
                    currentPageID: project.pages.first?.id,
                    mediaPolicy: mediaPolicy
                )
                return try commitHeadless(outcome, tool: name, saveTo: arguments.string("saveTo"))

            case "edit_game_design":
                let (project, assets) = try ensureHeadlessLoaded()
                let outcome = try AgentGameOps.applyGameDesign(
                    slideRef: arguments["slide"],
                    ops: arguments.array("ops") ?? [],
                    summary: arguments.string("summary") ?? "",
                    dryRun: arguments.bool("dryRun") ?? false,
                    project: project, assets: assets,
                    currentPageID: project.pages.first?.id
                )
                return try commitHeadless(outcome, tool: name, saveTo: arguments.string("saveTo"))

            case "edit_rhythm_score":
                let (project, assets) = try ensureHeadlessLoaded()
                let isInspect = arguments.string("inspectMIDIPath") != nil
                let (outcome, extra) = try AgentGameOps.applyRhythmScore(
                    slideRef: arguments["slide"], args: arguments,
                    summary: arguments.string("summary") ?? "",
                    dryRun: arguments.bool("dryRun") ?? false,
                    project: project, assets: assets,
                    currentPageID: project.pages.first?.id,
                    mediaPolicy: mediaPolicy
                )
                if isInspect { return .json(extra) }
                let result = try commitHeadless(outcome, tool: name, saveTo: arguments.string("saveTo"))
                if let extraObj = extra.objectValue, !extraObj.isEmpty {
                    var payload = outcome.responseJSON(status: outcome.dryRun ? "dry_run" : "applied").objectValue ?? [:]
                    for (k, v) in extraObj { payload[k] = v }
                    return .json(.object(payload))
                }
                return result

            case "apply_stage_macro":
                let (project, assets) = try ensureHeadlessLoaded()
                guard let macro = arguments.string("macro") else {
                    throw AgentError.invalid("macro field is required")
                }
                let outcome = try AgentMacros.apply(
                    macro: macro, args: arguments,
                    summary: arguments.string("summary") ?? "",
                    dryRun: arguments.bool("dryRun") ?? false,
                    project: project, assets: assets,
                    currentPageID: project.pages.first?.id
                )
                return try commitHeadless(outcome, tool: name, saveTo: arguments.string("saveTo"))

            case "create_version_snapshot":
                let (project, assets) = try ensureHeadlessLoaded()
                let snapshotName = arguments.string("name") ?? L("MCP 快照", "MCP Snapshot")
                let store = try ProjectVersions(for: project, root: versionsRootOverride)
                let created = try store.create(project, assets: assets.store, named: snapshotName)
                return .json(.object([
                    "versionID": .string(created.id.uuidString),
                    "name": .string(created.name),
                    "pageCount": .int(created.pageCount)
                ]))

            default:
                return .error(.invalid("Unknown tool: \(name)"))
            }
        } catch let error as AgentError {
            return .error(error)
        } catch {
            return .error(error)
        }
    }

    private func ensureHeadlessLoaded() throws -> (StageProject, StudioAssets) {
        if let p = headlessProject, let a = headlessAssets { return (p, a) }
        let store = try PackageStore()
        let assets = StudioAssets(store: store)
        let blank = StageProject()
        headlessProject = blank
        headlessAssets = assets
        headlessURL = nil
        return (blank, assets)
    }

    private func loadHeadless(path: String) throws {
        let url = try mediaPolicy.validateReadablePackage(path)
        let store = try PackageStore()
        let project = try store.open(url)
        let assets = StudioAssets(store: store)
        assets.prime(project)
        headlessProject = project
        headlessAssets = assets
        headlessURL = url
    }

    private func commitHeadless(_ outcome: AgentTransactionOutcome, tool: String, saveTo: String?) throws -> MCPToolResult {
        if outcome.dryRun {
            return .json(outcome.responseJSON(status: "dry_run"))
        }
        guard let assets = headlessAssets else { throw AgentError.io("No headless asset pool.") }
        _ = try outcome.assetSession.mergeInto(assets.store)
        headlessProject = outcome.afterProject
        assets.prime(outcome.afterProject)
        var payload = outcome.responseJSON(status: "applied").objectValue ?? [:]
        if let saveTo {
            let dest = try mediaPolicy.validateWritablePackagePath(saveTo, expectedExtension: outcome.afterProject.kind.fileExtension)
            try assets.store.save(outcome.afterProject.pruned(), to: dest)
            headlessURL = dest
            payload["savedPath"] = .string(dest.path)
        }
        headlessHistory.insert(AgentHistoryEntry(tool: tool, summary: outcome.summary, status: .applied,
                                                 changedSlides: outcome.touchedPageIDs.count,
                                                 addedAssets: outcome.assetSession.addedAssets.count), at: 0)
        return .json(.object(payload))
    }

    private func handleHeadlessDocument(_ args: [String: JSONValue]) throws -> MCPToolResult {
        let action = args.string("action") ?? "info"
        switch action {
        case "new":
            let store = try PackageStore()
            let assets = StudioAssets(store: store)
            let sample = args.string("sample")
            let project: StageProject
            if sample == "tonic" {
                project = try ExampleShow.make(assets: assets)
            } else if sample == "tonic_en" {
                project = try ExampleShow.makeEnglish(assets: assets)
            } else if sample == "sparks" {
                project = try ExampleShow.makeSparks(assets: assets, english: false)
            } else if sample == "sparks_en" {
                project = try ExampleShow.makeSparks(assets: assets, english: true)
            } else {
                var blank = StageProject()
                if let title = args.string("title") { blank.title = title }
                project = blank
            }
            headlessProject = project
            headlessAssets = assets
            headlessURL = nil
            return .json(.object(["title": .string(project.title), "slideCount": .int(project.pages.count)]))

        case "open":
            guard let path = args.string("path") else { throw AgentError.invalid("path required") }
            try loadHeadless(path: path)
            return .json(.object([
                "opened": .string(path),
                "title": .string(headlessProject?.title ?? ""),
                "slideCount": .int(headlessProject?.pages.count ?? 0)
            ]))

        case "save":
            let (project, assets) = try ensureHeadlessLoaded()
            let targetURL: URL
            if let path = args.string("path") {
                targetURL = try mediaPolicy.validateWritablePackagePath(path, expectedExtension: project.kind.fileExtension)
            } else if let current = headlessURL {
                targetURL = current
            } else {
                throw AgentError.invalid("path required for unsaved headless document")
            }
            if FileManager.default.fileExists(atPath: targetURL.path) {
                let versions = try ProjectVersions(for: project, root: versionsRootOverride)
                _ = try? versions.create(project, assets: assets.store, named: L("MCP 保存前副本", "Before MCP Save"), isSafetyCopy: true)
            }
            try assets.store.save(project.pruned(), to: targetURL)
            headlessURL = targetURL
            return .json(.object(["savedPath": .string(targetURL.path)]))

        case "export_copy":
            let (project, assets) = try ensureHeadlessLoaded()
            guard let path = args.string("path") else { throw AgentError.invalid("path required") }
            let targetURL = try mediaPolicy.validateWritablePackagePath(path, expectedExtension: project.kind.fileExtension)
            try assets.store.export(project.pruned(), to: targetURL)
            return .json(.object(["exportedPath": .string(targetURL.path)]))

        default:
            return .json(headlessStatus())
        }
    }

    private func headlessStatus() -> JSONValue {
        .object([
            "runtime": .string("headless"),
            "version": .string(AgentBridgeServer.appVersion),
            "mode": .string("headless"),
            "loadedTitle": headlessProject.map { .string($0.title) } ?? .null,
            "loadedPath": headlessURL.map { .string($0.path) } ?? .null,
            "slideCount": .int(headlessProject?.pages.count ?? 0)
        ])
    }

    // MARK: - Resources

    private func readResource(uri: String) throws -> String {
        switch uri {
        case "stage://guide/design-system":
            if let url = AgentCollaborationCoordinator.bundledSkillURL(),
               let text = try? String(contentsOf: url, encoding: .utf8) {
                return text
            }
            return "Stage Studio 2560x800 (32:10) ultra-wide stage. Origin top-left; transform x/y are layer centers. Keep text >= 28pt inside 5% safe zone (128..2432, 40..760)."

        case "stage://catalog/all":
            return try AgentInspection.listCatalog().prettyString()

        case "stage://live/context":
            let res = callTool(name: "studio_status", arguments: [:])
            return res.content.compactMap { if case let .text(t) = $0 { return t }; return nil }.joined(separator: "\n")

        case "stage://live/outline":
            let res = callTool(name: "get_show_outline", arguments: [:])
            return res.content.compactMap { if case let .text(t) = $0 { return t }; return nil }.joined(separator: "\n")

        default:
            throw AgentError.notFound("Unknown resource URI: \(uri)")
        }
    }

    // MARK: - Prompts

    private func getPrompt(name: String, arguments: [String: JSONValue]) -> JSONValue? {
        guard let def = Self.promptDefinitions.first(where: { $0.name == name }) else { return nil }
        let topic = arguments.string("topic") ?? arguments.string("theme") ?? "Opening Act"
        let instructions: String
        switch name {
        case "design_stage_act":
            instructions = "Design a cohesive 32:10 (2560x800) act for theme '\(topic)'. Start with get_show_outline and list_catalog, create shared SlideMaster + ShowTextStyle via edit_stage using @tempIDs, craft pure geometric SVG artwork, render every slide via render_slide and render_storyboard, run analyze_slide_layout and fix warnings until clean."
        case "polish_slide_layout":
            instructions = "Inspect the current slide with get_slide_detail, run analyze_slide_layout, render with overlays ['safeArea','grid','layerBounds'], refine spacing/contrast/typography (>= 28pt) via edit_stage, then re-render to verify."
        case "choreograph_magic_move":
            instructions = "Inspect consecutive slides, pair shared visual motifs via apply_stage_macro (pair_magic_move), add motion keyframes/curves and stage cues via edit_stage, and verify continuity using render_storyboard with fromSlide/toSlide at transitionProgress 0.5."
        case "compose_clap_game":
            instructions = "Inspect the game slide with get_game_detail, run analyze_audio_beat if a backing track exists, design rhythmic phrases using ScoreToken syntax via edit_rhythm_score, tune visuals/actions/policies via edit_game_design, and preview hit animations using render_slide (gameState='playing', gameEvent='hit')."
        default:
            return nil
        }
        return .object([
            "description": .string(def.description),
            "messages": .array([
                .object([
                    "role": .string("user"),
                    "content": .object(["type": .string("text"), "text": .string(instructions)])
                ])
            ])
        ])
    }

    // MARK: - Catalog Definitions (18 Tools · 4 Resources · 4 Prompts)

    private static func schema(_ properties: [String: JSONValue] = [:], required: [String] = []) -> JSONValue {
        var obj: [String: JSONValue] = [
            "type": .string("object"),
            "properties": .object(properties)
        ]
        if !required.isEmpty { obj["required"] = .array(required.map(JSONValue.string)) }
        return .object(obj)
    }
    private static func prop(_ type: String, _ description: String) -> JSONValue {
        .object(["type": .string(type), "description": .string(description)])
    }

    static let toolDefinitions: [MCPToolDefinition] = [
        .init(name: "studio_status",
              description: "Return Stage Studio runtime mode (live bridge vs headless), open documents, active slide/layer, safe-zone masks, draft conflicts, and pending proposals.",
              inputSchema: schema()),
        .init(name: "get_show_outline",
              description: "Return a compact Act/Scene/Slide outline, masters, text styles, asset inventory, and preflight counts.",
              inputSchema: schema(["projectPath": prop("string", "Optional absolute path to a .stageshow/.stagegame file (uses headless mode).")])),
        .init(name: "get_slide_detail",
              description: "Return detailed layers (both center x/y and bounding rect left/top/right/bottom), keyframes, triggers, subtitles, stage cues, and notes for one slide.",
              inputSchema: schema([
                "slide": prop("string", "UUID, 1-based index, 'current', or unique slide title."),
                "projectPath": prop("string", "Optional headless .stageshow/.stagegame path.")
              ])),
        .init(name: "get_game_detail",
              description: "Return interactive game visuals, objects, actions, value bindings, settlement policies, difficulty versions, and Clap Rhythm score in ScoreToken syntax.",
              inputSchema: schema([
                "slide": prop("string", "Target game slide (UUID, 1-based index, 'current', or title)."),
                "projectPath": prop("string", "Optional headless package path.")
              ])),
        .init(name: "list_catalog",
              description: "List built-in slide layouts, shapes, transitions, motions, visualizer styles, layout presets, game modules/templates, local templates, and recommended fonts.",
              inputSchema: schema()),
        .init(name: "render_slide",
              description: "Render a slide offscreen to PNG via StageRenderer and return image content plus file path. Supports overlays ('safeArea','grid','layerBounds') and game event simulation.",
              inputSchema: schema([
                "slide": prop("string", "Target slide."),
                "time": prop("number", "Page timestamp in seconds (default 0)."),
                "width": prop("integer", "Output width 320-2560 (default 1280)."),
                "overlays": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("Optional overlays: safeArea, grid, layerBounds, noSubtitles.")]),
                "simulate1080p": prop("boolean", "Sample through 1920x1080 first to check theater scaling."),
                "gameState": prop("string", "Optional game preview state (e.g. 'playing', 'waiting', 'result')."),
                "gameEvent": prop("string", "Optional game event to simulate (e.g. 'hit', 'unison')."),
                "gameEventTime": prop("number", "Seconds since simulated game event."),
                "selectedPlayer": prop("integer", "Highlighted player index (0-2)."),
                "projectPath": prop("string", "Optional headless package path.")
              ])),
        .init(name: "render_storyboard",
              description: "Render a multi-slide contact sheet, a single-slide motion strip across timestamps, or a transition/Magic Move midpoint between two slides.",
              inputSchema: schema([
                "slides": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("Optional list of slides (up to 12).")]),
                "times": .object(["type": .string("array"), "items": .object(["type": .string("number")]), "description": .string("Timestamps for single-slide motion strip.")]),
                "fromSlide": prop("string", "Transition midpoint start slide."),
                "toSlide": prop("string", "Transition midpoint end slide."),
                "transitionProgress": prop("number", "0.0-1.0 progress for midpoint render (default 0.5)."),
                "columns": prop("integer", "Grid columns 1-4 (default 2)."),
                "tileWidth": prop("integer", "Tile width 320-1280 (default 800)."),
                "projectPath": prop("string", "Optional headless package path.")
              ])),
        .init(name: "analyze_slide_layout",
              description: "Run deterministic 32:10 stage layout lint: out-of-bounds, safe zones/venue masks, text overlaps/overflow, small font (<28pt), WCAG contrast, and unpaired magicKey.",
              inputSchema: schema([
                "slide": prop("string", "Target slide."),
                "projectPath": prop("string", "Optional headless package path.")
              ])),
        .init(name: "run_preflight",
              description: "Run full show preflight checks across all slides, media references, transitions, and game durations.",
              inputSchema: schema(["projectPath": prop("string", "Optional headless package path.")])),
        .init(name: "edit_stage",
              description: "Apply an atomic transactional batch of stage edits (structure, masters, text styles, rich text, shapes, sanitized inline SVG, media, visualizer, align/distribute, motion/keyframes/triggers, SRT subtitles, stage cues). Supports @tempID refs and dryRun.",
              inputSchema: schema([
                "ops": .object(["type": .string("array"), "items": .object(["type": .string("object")]), "description": .string("Ordered operations array; each object must include 'op'.")]),
                "summary": prop("string", "Human-readable summary for the single undo entry / review proposal."),
                "dryRun": prop("boolean", "Validate and diff without applying changes."),
                "projectPath": prop("string", "Optional headless package path."),
                "saveTo": prop("string", "Optional destination path in headless mode.")
              ], required: ["ops"])),
        .init(name: "edit_game_design",
              description: "Apply atomic edits to a game slide's visual template, objects, custom SVG slots, actions, value bindings, settlement policies, effect volume, and difficulty versions.",
              inputSchema: schema([
                "slide": prop("string", "Target game slide."),
                "ops": .object(["type": .string("array"), "items": .object(["type": .string("object")]), "description": .string("Ordered game design operations.")]),
                "summary": prop("string", "Summary for undo / proposal."),
                "dryRun": prop("boolean", "Validate without committing."),
                "projectPath": prop("string", "Optional headless package path."),
                "saveTo": prop("string", "Optional headless save path.")
              ], required: ["ops"])),
        .init(name: "edit_rhythm_score",
              description: "Edit Clap Rhythm rules, tempo map, melody notes, player phrases (native ScoreToken syntax like '4 8 8 r4 | 2~ 2'), or inspect/import/export Standard MIDI (.mid) while preserving unknown JSON fields.",
              inputSchema: schema([
                "slide": prop("string", "Target Clap Rhythm game slide."),
                "playerCount": prop("integer", "1-3 players (auto-adapts visual layout)."),
                "bars": prop("integer", "Formal round bar count (0 = full track)."),
                "bpm": prop("number", "Initial tempo BPM."),
                "beatsPerBar": prop("integer", "Beats per bar (1-32)."),
                "firstBeat": prop("number", "First beat timestamp in seconds."),
                "windowMS": prop("number", "Judgement window in ms."),
                "maxMistakes": prop("integer", "Maximum mistakes allowed."),
                "simultaneousStart": prop("boolean", "All players start together."),
                "cueLanguage": prop("string", "'zh' or 'en' audience cue language."),
                "tempoPoints": .object(["type": .string("array"), "items": .object(["type": .string("object")])]),
                "melody": .object(["type": .string("array"), "items": .object(["type": .string("object")])]),
                "players": .object(["type": .string("array"), "items": .object(["type": .string("object")])]),
                "copyMelodyOnsets": .object(["type": .string("object")]),
                "inspectMIDIPath": prop("string", "Inspect a local .mid file without editing."),
                "importMIDI": .object(["type": .string("object")]),
                "exportMIDIPath": prop("string", "Export score to a local .mid file."),
                "summary": prop("string", "Undo / proposal summary."),
                "dryRun": prop("boolean", "Validate without applying."),
                "projectPath": prop("string", "Optional headless package path."),
                "saveTo": prop("string", "Optional headless save path.")
              ])),
        .init(name: "apply_stage_macro",
              description: "Run high-level design macros atomically: 'apply_palette_theme', 'pair_magic_move', or 'apply_stage_layout' (game_plus_visualizer, hero_title_asymmetric, dialogue_bottom_safe, three_zone_showcase, safe_center_callout).",
              inputSchema: schema([
                "macro": prop("string", "Macro name."),
                "summary": prop("string", "Undo / proposal summary."),
                "dryRun": prop("boolean", "Validate without applying."),
                "slide": prop("string", "Target slide for layout macro."),
                "slides": .object(["type": .string("array"), "items": .object(["type": .string("string")])]),
                "fromSlide": prop("string", "Start slide for pair_magic_move."),
                "toSlide": prop("string", "End slide for pair_magic_move."),
                "preset": prop("string", "Preset name for apply_stage_layout."),
                "title": prop("string", "Optional title for layout preset."),
                "subtitle": prop("string", "Optional subtitle for layout preset."),
                "background": prop("string", "Hex color for palette theme."),
                "primaryColor": prop("string", "Hex color for palette theme."),
                "accentColor": prop("string", "Hex color for palette theme."),
                "textColor": prop("string", "Hex color for palette theme."),
                "projectPath": prop("string", "Optional headless package path."),
                "saveTo": prop("string", "Optional headless save path.")
              ], required: ["macro"])),
        .init(name: "analyze_audio_beat",
              description: "Run automatic constant-tempo beat analysis on the target slide's music track and return suggested BPM and firstBeat candidates.",
              inputSchema: schema([
                "slide": prop("string", "Target slide with a music track."),
                "projectPath": prop("string", "Optional headless package path.")
              ])),
        .init(name: "create_version_snapshot",
              description: "Save a named ProjectVersions safety snapshot of the current show or game without modifying the active file.",
              inputSchema: schema([
                "name": prop("string", "Single-line snapshot name."),
                "projectPath": prop("string", "Optional headless package path.")
              ])),
        .init(name: "manage_document",
              description: "Manage documents: in headless mode supports 'new', 'open', 'save', 'export_copy'; in live mode supports 'export_copy' and 'open_in_tab'.",
              inputSchema: schema([
                "action": prop("string", "One of: info, new, open, save, export_copy, open_in_tab."),
                "path": prop("string", "Absolute path to .stageshow or .stagegame."),
                "sample": prop("string", "Optional sample for 'new': tonic, tonic_en, sparks, sparks_en."),
                "title": prop("string", "Optional title for 'new'.")
              ], required: ["action"])),
        .init(name: "list_agent_history",
              description: "List recent AI collaboration actions, diffs, and proposal statuses in this session.",
              inputSchema: schema()),
        .init(name: "discard_pending_proposal",
              description: "Discard an unapplied review proposal (by proposalID or latest for the active document) without touching user edits.",
              inputSchema: schema([
                "proposalID": prop("string", "Optional UUID of the pending proposal.")
              ]))
    ]

    static let resourceDefinitions: [MCPResourceDefinition] = [
        .init(uri: "stage://guide/design-system", name: "Stage Studio Design Guide",
              description: "32:10 stage coordinates, safe zones, typography minimums, SVG rules, and ScoreToken syntax.",
              mimeType: "text/markdown"),
        .init(uri: "stage://live/context", name: "Workspace Context",
              description: "Live workspace or headless document status snapshot.", mimeType: "application/json"),
        .init(uri: "stage://live/outline", name: "Show Outline",
              description: "Act/scene/slide outline, masters, text styles, and preflight summary.", mimeType: "application/json"),
        .init(uri: "stage://catalog/all", name: "Stage Studio Catalog",
              description: "Layouts, shapes, transitions, visualizer styles, game modules/templates, and fonts.", mimeType: "application/json")
    ]

    static let promptDefinitions: [MCPPromptDefinition] = [
        .init(name: "design_stage_act",
              description: "Design a cohesive 32:10 act with master, styles, SVG artwork, and visual self-review.",
              arguments: [.init(name: "theme", description: "Story or act theme.", required: true)]),
        .init(name: "polish_slide_layout",
              description: "Audit and polish alignment, contrast, safe zones, and typography on the active slide.",
              arguments: []),
        .init(name: "choreograph_magic_move",
              description: "Pair motifs across consecutive slides with Magic Move and verify the midpoint frame.",
              arguments: []),
        .init(name: "compose_clap_game",
              description: "Analyze backing-track tempo and author Clap Rhythm parts, actions, and policies.",
              arguments: [])
    ]
}
