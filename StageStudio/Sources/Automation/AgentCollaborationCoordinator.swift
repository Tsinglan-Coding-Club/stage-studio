import AppKit
import Combine
import Foundation

/// Owns the live AF_UNIX bridge, collaboration policy, review proposals, and session history.
@MainActor
final class AgentCollaborationCoordinator: ObservableObject {
    static let allowedDirsDefaultsKey = "StageStudio.agentAllowedMediaDirs.v1"

    weak var tabs: StudioTabs?
    @Published private(set) var mode: AgentBridgeMode = .off
    /// Enabling collaboration defaults to Live Apply per Stage Studio 1.7 product decision.
    @Published var preferredActiveMode: AgentBridgeMode = .liveApply
    @Published var mediaPolicy: AgentMediaPolicy
    @Published private(set) var pendingProposals: [AgentProposal] = []
    @Published private(set) var history: [AgentHistoryEntry] = []
    @Published private(set) var bridgeError: String?

    let socketURL: URL
    let discoveryURL: URL
    private var server: AgentBridgeServer?
    private var sessionSafetyBackedUpDocs = Set<UUID>()
    private let versionsRootOverride: URL?

    var isEnabled: Bool { mode != .off }
    var activeSocketPath: String? { server?.activeSocketPath }

    init(tabs: StudioTabs?,
         socketURL: URL = AgentBridgeServer.defaultSocketURL,
         discoveryURL: URL = AgentBridgeServer.defaultDiscoveryURL,
         versionsRootOverride: URL? = nil,
         defaults: UserDefaults = .standard) {
        self.tabs = tabs
        self.socketURL = socketURL
        self.discoveryURL = discoveryURL
        self.versionsRootOverride = versionsRootOverride
        let dirs = defaults.stringArray(forKey: Self.allowedDirsDefaultsKey) ?? []
        self.mediaPolicy = AgentMediaPolicy(allowedDirectories: dirs)
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            setMode(preferredActiveMode == .off ? .liveApply : preferredActiveMode)
        } else {
            setMode(.off)
        }
    }

    func setMode(_ newMode: AgentBridgeMode) {
        bridgeError = nil
        if newMode != .off { preferredActiveMode = newMode }
        if newMode == .off {
            server?.stop()
            server = nil
            mode = .off
            return
        }
        do {
            if let server, server.isRunning {
                server.updateMode(newMode)
            } else {
                let bridge = AgentBridgeServer { [weak self] request in
                    guard let self else {
                        return AgentBridgeResponse(id: request.id, ok: false,
                                                   errorCode: AgentErrorCode.bridgeUnavailable.rawValue,
                                                   errorMessage: "Bridge closed.")
                    }
                    let sem = DispatchSemaphore(value: 0)
                    var out: AgentBridgeResponse!
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            out = self.handle(request)
                        }
                        sem.signal()
                    }
                    _ = sem.wait(timeout: .now() + 25.0)
                    return out ?? AgentBridgeResponse(id: request.id, ok: false,
                                                      errorCode: AgentErrorCode.busyUserEditing.rawValue,
                                                      errorMessage: "Main thread timeout.")
                }
                try bridge.start(mode: newMode, socketURL: socketURL, discoveryURL: discoveryURL)
                server = bridge
            }
            mode = newMode
        } catch {
            bridgeError = error.localizedDescription
            mode = .off
            server?.stop()
            server = nil
        }
    }

    func stop() {
        server?.stop()
        server = nil
        mode = .off
    }

    func saveMediaPolicy(to defaults: UserDefaults = .standard) {
        defaults.set(mediaPolicy.allowedDirectories, forKey: Self.allowedDirsDefaultsKey)
    }

    func addAllowedDirectory(_ url: URL) {
        let path = url.standardizedFileURL.path
        guard !mediaPolicy.allowedDirectories.contains(path) else { return }
        mediaPolicy.allowedDirectories.append(path)
        saveMediaPolicy()
    }

    func removeAllowedDirectory(_ path: String) {
        mediaPolicy.allowedDirectories.removeAll { $0 == path }
        saveMediaPolicy()
    }

    func clearAllowedDirectories() {
        mediaPolicy.allowedDirectories.removeAll()
        saveMediaPolicy()
    }

    // MARK: - Proposals

    func proposals(for documentID: UUID) -> [AgentProposal] {
        pendingProposals.filter { $0.documentID == documentID }
    }

    func applyProposal(_ proposalID: UUID) {
        guard let index = pendingProposals.firstIndex(where: { $0.id == proposalID }),
              let tabs else { return }
        let proposal = pendingProposals[index]
        guard let doc = tabs.documents.first(where: { $0.documentID == proposal.documentID }) else {
            pendingProposals.remove(at: index)
            return
        }
        guard doc.player == nil else {
            doc.issue = AgentError.showRunning().message
            return
        }
        do {
            try createSafetyBackupIfNeeded(for: doc)
            if !proposal.newAssets.isEmpty {
                _ = try doc.assets.store.mergeAssets(from: proposal.stagingStore, assets: proposal.newAssets)
            }
            let finalProject = proposal.proposedProject
            try finalProject.validateStructure()
            let summary = proposal.summary
            doc.edit(summary) { snapshot in
                snapshot.project = finalProject
                if snapshot.project.locate(snapshot.pageID) == nil, let first = snapshot.project.pages.first {
                    snapshot.pageID = first.id
                    snapshot.layerID = nil
                }
            }
            doc.assets.prime(doc.project)
            doc.normalizeInspector()
            doc.showInfo(L("已应用 AI 提案「\(summary)」，可按 ⌘Z 撤销", "Applied AI proposal “\(summary)”. Press ⌘Z to undo."))
            pendingProposals.remove(at: index)
            updateHistoryStatus(proposalID: proposalID, status: .applied)
        } catch {
            doc.issue = error.localizedDescription
        }
    }

    func openProposalAsCopy(_ proposalID: UUID) {
        guard let index = pendingProposals.firstIndex(where: { $0.id == proposalID }),
              let tabs else { return }
        let proposal = pendingProposals[index]
        do {
            let pool = try PackageStore()
            let baseAssets = tabs.documents.first(where: { $0.documentID == proposal.documentID })?.assets.store
            let existingIDs = Set(proposal.baseProject.assets.map(\.id))
            let reused = proposal.proposedProject.assets.filter { existingIDs.contains($0.id) }
            if let baseAssets, !reused.isEmpty {
                _ = try pool.mergeAssets(from: baseAssets, assets: reused)
            }
            if !proposal.newAssets.isEmpty {
                _ = try pool.mergeAssets(from: proposal.stagingStore, assets: proposal.newAssets)
            }
            var copy = proposal.proposedProject
            copy.id = UUID()
            copy.title += L(" · AI 副本", " · AI Copy")
            let editor = try EditorStore(project: copy, assets: StudioAssets(store: pool))
            editor.markRecovered()
            tabs.add(editor)
            pendingProposals.remove(at: index)
            updateHistoryStatus(proposalID: proposalID, status: .applied)
        } catch {
            tabs.document.issue = error.localizedDescription
        }
    }

    func discardProposal(_ proposalID: UUID) {
        pendingProposals.removeAll { $0.id == proposalID }
        updateHistoryStatus(proposalID: proposalID, status: .discarded)
    }

    // MARK: - Live Bridge Request Handling

    func handle(_ request: AgentBridgeRequest) -> AgentBridgeResponse {
        guard mode != .off else {
            return failure(request.id, .permissionDenied, L("AI 协作桥接已关闭。", "AI collaboration bridge is off."))
        }
        guard let tabs else {
            return failure(request.id, .bridgeUnavailable, L("编辑器窗口不可用。", "Editor window is unavailable."))
        }
        let doc = tabs.document
        let args = request.arguments.objectValue ?? [:]

        // Hard guard: never interfere during show or rehearsal playback.
        if (tabs.focused.player != nil || doc.player != nil) && request.tool != "studio_status" && request.tool != "list_agent_history" {
            return failure(request.id, .showRunning, AgentError.showRunning().message)
        }

        do {
            switch request.tool {
            case "studio_status":
                return ok(request.id, liveStatus(tabs: tabs))

            case "list_catalog":
                return ok(request.id, AgentInspection.listCatalog())

            case "list_agent_history":
                return ok(request.id, historyJSON())

            case "get_show_outline":
                return ok(request.id, AgentInspection.getShowOutline(project: doc.project, assets: doc.assets))

            case "get_slide_detail":
                let resolver = AgentTargetResolver()
                let pageID = try resolver.resolveSlideID(args["slide"], in: doc.project, currentPageID: doc.pageID)
                return ok(request.id, try AgentInspection.getSlideDetail(project: doc.project, pageID: pageID, assets: doc.assets))

            case "get_game_detail":
                let resolver = AgentTargetResolver()
                let pageID = try resolver.resolveSlideID(args["slide"], in: doc.project, currentPageID: doc.pageID)
                return ok(request.id, try AgentInspection.getGameDetail(project: doc.project, pageID: pageID, assets: doc.assets))

            case "analyze_slide_layout":
                let resolver = AgentTargetResolver()
                let pageID = try resolver.resolveSlideID(args["slide"], in: doc.project, currentPageID: doc.pageID)
                return ok(request.id, try AgentInspection.analyzeSlideLayout(project: doc.project, pageID: pageID,
                                                                             assets: doc.assets, guides: doc.stageGuides))

            case "run_preflight":
                return ok(request.id, AgentInspection.runPreflight(project: doc.project, assets: doc.assets))

            case "analyze_audio_beat":
                let resolver = AgentTargetResolver()
                let pageID = try resolver.resolveSlideID(args["slide"], in: doc.project, currentPageID: doc.pageID)
                return ok(request.id, try AgentInspection.analyzeAudioBeat(project: doc.project, pageID: pageID, assets: doc.assets))

            case "render_slide":
                let resolver = AgentTargetResolver()
                let pageID = try resolver.resolveSlideID(args["slide"], in: doc.project, currentPageID: doc.pageID)
                let overlays = Set((args.array("overlays") ?? []).compactMap(\.stringValue))
                let out = try AgentRenderer.renderSlide(
                    project: doc.project, pageID: pageID, assets: doc.assets,
                    time: args.double("time") ?? 0,
                    width: args.int("width") ?? 1280,
                    overlays: overlays, guides: doc.stageGuides,
                    simulate1080p: args.bool("simulate1080p") ?? false,
                    editing: args.bool("editing") ?? false,
                    gameState: args.string("gameState"),
                    gameEvent: args.string("gameEvent"),
                    gameEventTime: args.double("gameEventTime") ?? 0,
                    selectedPlayer: args.int("selectedPlayer") ?? 0
                )
                return AgentBridgeResponse(id: request.id, ok: true, result: out.metadata,
                                           text: try out.metadata.prettyString(),
                                           images: [.init(base64: out.base64, mimeType: "image/png")])

            case "render_storyboard":
                let resolver = AgentTargetResolver()
                let slideIDs = try args.array("slides")?.map {
                    try resolver.resolveSlideID($0, in: doc.project, currentPageID: doc.pageID)
                }
                let times = args.array("times")?.compactMap(\.doubleValue)
                let fromID = try args["fromSlide"].map { try resolver.resolveSlideID($0, in: doc.project, currentPageID: doc.pageID) }
                let toID = try args["toSlide"].map { try resolver.resolveSlideID($0, in: doc.project, currentPageID: doc.pageID) }
                let out = try AgentRenderer.renderStoryboard(
                    project: doc.project, assets: doc.assets,
                    slideIDs: slideIDs, times: times,
                    fromSlideID: fromID, toSlideID: toID,
                    transitionProgress: args.double("transitionProgress") ?? 0.5,
                    columns: args.int("columns") ?? 2,
                    tileWidth: args.int("tileWidth") ?? 800
                )
                return AgentBridgeResponse(id: request.id, ok: true, result: out.metadata,
                                           text: try out.metadata.prettyString(),
                                           images: [.init(base64: out.base64, mimeType: "image/png")])

            case "edit_stage":
                try requireWriteMode()
                let ops = args.array("ops") ?? []
                let summary = args.string("summary") ?? ""
                let dryRun = args.bool("dryRun") ?? false
                let outcome = try AgentStageOps.apply(ops: ops, summary: summary, dryRun: dryRun,
                                                      project: doc.project, assets: doc.assets,
                                                      currentPageID: doc.pageID, mediaPolicy: mediaPolicy)
                return try commitOrPropose(outcome, tool: request.tool, in: doc, tabs: tabs, requestID: request.id)

            case "edit_game_design":
                try requireWriteMode()
                let ops = args.array("ops") ?? []
                let summary = args.string("summary") ?? ""
                let dryRun = args.bool("dryRun") ?? false
                let outcome = try AgentGameOps.applyGameDesign(slideRef: args["slide"], ops: ops, summary: summary,
                                                               dryRun: dryRun, project: doc.project,
                                                               assets: doc.assets, currentPageID: doc.pageID)
                return try commitOrPropose(outcome, tool: request.tool, in: doc, tabs: tabs, requestID: request.id)

            case "edit_rhythm_score":
                let isInspectOnly = args.string("inspectMIDIPath") != nil
                if !isInspectOnly { try requireWriteMode() }
                let (outcome, extra) = try AgentGameOps.applyRhythmScore(
                    slideRef: args["slide"], args: args,
                    summary: args.string("summary") ?? "",
                    dryRun: args.bool("dryRun") ?? false,
                    project: doc.project, assets: doc.assets,
                    currentPageID: doc.pageID, mediaPolicy: mediaPolicy
                )
                if isInspectOnly { return ok(request.id, extra) }
                let resp = try commitOrPropose(outcome, tool: request.tool, in: doc, tabs: tabs, requestID: request.id)
                if let baseObj = resp.result?.objectValue, let extraObj = extra.objectValue, !extraObj.isEmpty {
                    var merged = baseObj
                    for (k, v) in extraObj { merged[k] = v }
                    let val = JSONValue.object(merged)
                    return AgentBridgeResponse(id: request.id, ok: true, result: val, text: try val.prettyString())
                }
                return resp

            case "apply_stage_macro":
                try requireWriteMode()
                guard let macro = args.string("macro") else {
                    throw AgentError.invalid("macro field is required")
                }
                let outcome = try AgentMacros.apply(
                    macro: macro, args: args,
                    summary: args.string("summary") ?? "",
                    dryRun: args.bool("dryRun") ?? false,
                    project: doc.project, assets: doc.assets,
                    currentPageID: doc.pageID
                )
                return try commitOrPropose(outcome, tool: request.tool, in: doc, tabs: tabs, requestID: request.id)

            case "create_version_snapshot":
                try requireWriteMode()
                let name = args.string("name") ?? L("AI 协作存点", "AI Checkpoint")
                let store = try ProjectVersions(for: doc.project, root: versionsRootOverride)
                let version = try store.create(doc.project, assets: doc.assets.store, named: name)
                recordHistory(tool: request.tool, summary: L("创建版本存点：\(name)", "Saved version: \(name)"),
                              status: .applied, changedSlides: 0, addedAssets: 0)
                return ok(request.id, .object([
                    "versionID": .string(version.id.uuidString),
                    "name": .string(version.name),
                    "pageCount": .int(version.pageCount)
                ]))

            case "manage_document":
                let action = args.string("action") ?? "info"
                switch action {
                case "export_copy":
                    guard let path = args.string("path") else { throw AgentError.invalid("path required") }
                    let ext = doc.project.kind.fileExtension
                    let url = try mediaPolicy.validateWritablePackagePath(path, expectedExtension: ext)
                    try doc.assets.store.export(doc.project.pruned(), to: url)
                    return ok(request.id, .object(["exportedPath": .string(url.path)]))
                case "open_in_tab":
                    try requireWriteMode()
                    guard let path = args.string("path") else { throw AgentError.invalid("path required") }
                    let url = try mediaPolicy.validateReadablePackage(path)
                    _ = try tabs.open(url, allowRepair: false)
                    return ok(request.id, .object(["opened": .string(url.path)]))
                default:
                    throw AgentError.denied(L("实时模式下不自动覆盖磁盘原稿；请使用 export_copy 或由操作员按 ⌘S 保存。",
                                                        "In live mode, disk files are not overwritten silently. Use export_copy or press ⌘S."))
                }

            case "discard_pending_proposal":
                if let id = args.uuid("proposalID") {
                    guard pendingProposals.contains(where: { $0.id == id }) else {
                        throw AgentError.notFound("Pending proposal not found.")
                    }
                    discardProposal(id)
                    return ok(request.id, .object(["discarded": .string(id.uuidString)]))
                }
                if let latest = pendingProposals.last(where: { $0.documentID == doc.documentID }) {
                    discardProposal(latest.id)
                    return ok(request.id, .object(["discarded": .string(latest.id.uuidString)]))
                }
                throw AgentError.notFound("No pending proposal to discard.")

            default:
                return failure(request.id, .invalidArgument, "Unknown tool: \(request.tool)")
            }
        } catch let error as AgentError {
            recordHistory(tool: request.tool, summary: error.message, status: .failed, changedSlides: 0, addedAssets: 0)
            return failure(request.id, error.code, error.message)
        } catch {
            recordHistory(tool: request.tool, summary: error.localizedDescription, status: .failed, changedSlides: 0, addedAssets: 0)
            return failure(request.id, .validationFailed, error.localizedDescription)
        }
    }

    private func requireWriteMode() throws {
        guard mode.allowsWrites else {
            throw AgentError.denied(L("当前 AI 协作处于只读模式，请在协作面板切换到“实时协作”或“审阅模式”。",
                                      "AI collaboration is in Read-Only mode. Switch to Live Apply or Review to edit."))
        }
    }

    private func commitOrPropose(_ outcome: AgentTransactionOutcome, tool: String,
                                 in doc: EditorStore, tabs: StudioTabs,
                                 requestID: UUID) throws -> AgentBridgeResponse {
        if outcome.dryRun {
            return ok(requestID, outcome.responseJSON(status: "dry_run"))
        }

        // Protect unapplied tool drafts on any touched slide.
        let conflictingTool = tabs.tools.first { toolTab in
            toolTab.owner === doc && toolTab.dirty && outcome.touchedPageIDs.contains(toolTab.source.id)
        }
        if let conflictingTool {
            throw AgentError.draftConflict(L("页面「\(conflictingTool.source.name)」有未应用的工具草稿（\(conflictingTool.kind.title)），请先应用或关闭草稿。",
                                             "Slide “\(conflictingTool.source.name)” has an unapplied \(conflictingTool.kind.title) draft."))
        }

        let isUserBusy = doc.activeGestureID != nil || doc.inlineText != nil || doc.hasComposition(in: tabs.window?.firstResponder)

        if mode == .review {
            let proposal = AgentProposal(
                documentID: doc.documentID,
                summary: outcome.summary,
                toolName: tool,
                createdAt: Date(),
                baseProject: outcome.beforeProject,
                proposedProject: outcome.afterProject,
                stagingStore: outcome.assetSession.stagingStore,
                newAssets: outcome.assetSession.addedAssets,
                changes: outcome.changes,
                touchedPageIDs: outcome.touchedPageIDs,
                warnings: outcome.warnings
            )
            pendingProposals.append(proposal)
            recordHistory(tool: tool, summary: outcome.summary, status: .pending,
                          changedSlides: outcome.touchedPageIDs.count,
                          addedAssets: outcome.assetSession.addedAssets.count,
                          proposalID: proposal.id)
            var payload = outcome.responseJSON(status: "proposed").objectValue ?? [:]
            payload["proposalID"] = .string(proposal.id.uuidString)
            return ok(requestID, .object(payload))
        }

        // Live Apply mode
        if isUserBusy {
            throw AgentError.busy()
        }
        try createSafetyBackupIfNeeded(for: doc)
        _ = try outcome.assetSession.mergeInto(doc.assets.store)
        let after = outcome.afterProject
        doc.edit(outcome.summary) { snapshot in
            snapshot.project = after
            if snapshot.project.locate(snapshot.pageID) == nil, let first = snapshot.project.pages.first {
                snapshot.pageID = first.id
                snapshot.layerID = nil
            }
        }
        doc.assets.prime(doc.project)
        doc.normalizeInspector()
        doc.showInfo(L("AI 已应用「\(outcome.summary)」，按 ⌘Z 可撤销", "AI applied “\(outcome.summary)”. Press ⌘Z to undo."))
        recordHistory(tool: tool, summary: outcome.summary, status: .applied,
                      changedSlides: outcome.touchedPageIDs.count,
                      addedAssets: outcome.assetSession.addedAssets.count)
        return ok(requestID, outcome.responseJSON(status: "applied"))
    }

    private func createSafetyBackupIfNeeded(for doc: EditorStore) throws {
        guard !sessionSafetyBackedUpDocs.contains(doc.documentID) else { return }
        sessionSafetyBackedUpDocs.insert(doc.documentID)
        let versions = try ProjectVersions(for: doc.project, root: versionsRootOverride)
        let label = L("AI 协作前安全副本", "Before AI Session")
        _ = try? versions.create(doc.project, assets: doc.assets.store, named: label, isSafetyCopy: true)
    }

    private func recordHistory(tool: String, summary: String, status: AgentHistoryEntry.Status,
                               changedSlides: Int, addedAssets: Int, proposalID: UUID? = nil) {
        history.insert(AgentHistoryEntry(tool: tool, summary: summary, status: status,
                                         changedSlides: changedSlides, addedAssets: addedAssets,
                                         proposalID: proposalID), at: 0)
        if history.count > 50 { history.removeLast(history.count - 50) }
    }

    private func updateHistoryStatus(proposalID: UUID, status: AgentHistoryEntry.Status) {
        if let idx = history.firstIndex(where: { $0.proposalID == proposalID }) {
            history[idx].status = status
        }
    }

    private func liveStatus(tabs: StudioTabs) -> JSONValue {
        let doc = tabs.document
        let guide = doc.stageGuides
        return .object([
            "runtime": .string("live"),
            "version": .string(AgentBridgeServer.appVersion),
            "mode": .string(mode.rawValue),
            "socketPath": activeSocketPath.map(JSONValue.string) ?? .null,
            "isPlaying": .bool(tabs.focused.player != nil || doc.player != nil),
            "restrictsMediaFolders": .bool(mediaPolicy.restrictsFolders),
            "allowedDirectories": .array(mediaPolicy.allowedDirectories.map(JSONValue.string)),
            "openDocuments": .array(tabs.documents.map { d in
                .object([
                    "id": .string(d.documentID.uuidString),
                    "title": .string(d.project.title),
                    "kind": .string(d.project.kind.rawValue),
                    "filePath": d.fileURL.map { .string($0.path) } ?? .null,
                    "dirty": .bool(d.dirty),
                    "active": .bool(d === doc)
                ])
            }),
            "activeSlide": .object([
                "id": .string(doc.pageID.uuidString),
                "index": .int(doc.pageIndex + 1),
                "name": .string(doc.page.name),
                "selectedLayerID": doc.layerID.map { .string($0.uuidString) } ?? .null,
                "playhead": .double(doc.playhead)
            ]),
            "stageGuides": .object([
                "safeArea5": .bool(doc.safeArea),
                "safeArea10": .bool(guide.safeArea10),
                "edgeMaskEnabled": .bool(guide.edgeMask.enabled),
                "edgeMask": .object([
                    "left": .double(guide.edgeMask.left), "right": .double(guide.edgeMask.right),
                    "top": .double(guide.edgeMask.top), "bottom": .double(guide.edgeMask.bottom)
                ])
            ]),
            "dirtyToolDrafts": .array(tabs.tools.filter { $0.dirty }.map { t in
                .object([
                    "title": .string(t.title),
                    "sourceSlideID": .string(t.source.id.uuidString)
                ])
            }),
            "pendingProposalCount": .int(pendingProposals.count)
        ])
    }

    private func historyJSON() -> JSONValue {
        .object([
            "entries": .array(history.map { entry in
                .object([
                    "id": .string(entry.id.uuidString),
                    "tool": .string(entry.tool),
                    "summary": .string(entry.summary),
                    "status": .string(entry.status.rawValue),
                    "changedSlides": .int(entry.changedSlides),
                    "addedAssets": .int(entry.addedAssets),
                    "proposalID": entry.proposalID.map { .string($0.uuidString) } ?? .null
                ])
            })
        ])
    }

    private func ok(_ id: UUID, _ value: JSONValue) -> AgentBridgeResponse {
        AgentBridgeResponse(id: id, ok: true, result: value, text: (try? value.prettyString()) ?? "{}")
    }

    private func failure(_ id: UUID, _ code: AgentErrorCode, _ message: String) -> AgentBridgeResponse {
        AgentBridgeResponse(id: id, ok: false, errorCode: code.rawValue, errorMessage: message)
    }

    // MARK: - User Helpers (MCP Config, Skill Export, Context Brief)

    func executablePath() -> String {
        Bundle.main.executableURL?.path ?? "/Applications/Stage Studio.app/Contents/MacOS/StageStudio"
    }

    func mcpConfigJSON() -> String {
        let bin = executablePath()
        let config: JSONValue = .object([
            "mcpServers": .object([
                "stage-studio": .object([
                    "command": .string(bin),
                    "args": .array([.string("--mcp")])
                ])
            ])
        ])
        return (try? config.prettyString()) ?? ""
    }

    nonisolated static func bundledSkillURL() -> URL? {
        let bundled = StudioResources.root.appendingPathComponent("AgentSkill/SKILL.md")
        return FileManager.default.isReadableFile(atPath: bundled.path) ? bundled : nil
    }

    func exportSkill() -> URL? {
        guard let source = Self.bundledSkillURL() else { return nil }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "SKILL.md"
        panel.title = L("导出 Stage Studio Agent Skill", "Export Stage Studio Agent Skill")
        guard panel.runModal() == .OK, let dest = panel.url else { return nil }
        do {
            let data = try Data(contentsOf: source)
            try data.write(to: dest, options: .atomic)
            return dest
        } catch {
            tabs?.document.issue = error.localizedDescription
            return nil
        }
    }

    func copyContextBrief(for doc: EditorStore) -> String {
        let outline = (try? AgentInspection.getShowOutline(project: doc.project, assets: doc.assets).prettyString()) ?? "{}"
        let slide = (try? AgentInspection.getSlideDetail(project: doc.project, pageID: doc.pageID, assets: doc.assets).prettyString()) ?? "{}"
        let renderPath = (try? AgentRenderer.renderSlide(project: doc.project, pageID: doc.pageID, assets: doc.assets,
                                                         overlays: ["safeArea", "layerBounds"]).fileURL.path) ?? ""
        let text = """
        # Stage Studio Context (2560 × 800 · 32:10)
        Rendered slide PNG: \(renderPath)

        ## Current Slide
        ```json
        \(slide)
        ```

        ## Show Outline
        ```json
        \(outline)
        ```
        """
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        return text
    }
}
