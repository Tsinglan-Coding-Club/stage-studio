import Foundation

@MainActor func runAgentMCPBridgeTests() throws {
    let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("StageStudio-MCPTest-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    // 1. Headless MCP JSON-RPC protocol checks (no live bridge)
    let deadDiscovery = tempRoot.appendingPathComponent("missing-live.json")
    let mcp = AgentMCPServer(bridgeClient: AgentBridgeClient(discoveryURL: deadDiscovery),
                             versionsRootOverride: tempRoot.appendingPathComponent("versions"))

    let initResp = mcp.handleRequest(JSONRPCRequest(id: .integer(1), method: "initialize", params: nil))
    try expect(initResp?.result?.objectValue?.object("serverInfo")?.string("name") == "stage-studio", "MCP initialize 应返回 serverInfo")

    let toolsResp = mcp.handleRequest(JSONRPCRequest(id: .integer(2), method: "tools/list", params: nil))
    let tools = toolsResp?.result?.objectValue?.array("tools") ?? []
    try expect(tools.count == 18, "MCP 应暴露 18 个工具，实际 \(tools.count)")

    let resourcesResp = mcp.handleRequest(JSONRPCRequest(id: .integer(3), method: "resources/list", params: nil))
    try expect((resourcesResp?.result?.objectValue?.array("resources")?.count ?? 0) == 4, "MCP 应暴露 4 个资源")

    let guideResp = mcp.handleRequest(JSONRPCRequest(id: .integer(4), method: "resources/read", params: .object(["uri": .string("stage://guide/design-system")])))
    try expect((guideResp?.result?.objectValue?.array("contents")?.first?.objectValue?.string("text")?.count ?? 0) > 50, "设计规范资源应可读")

    let promptsResp = mcp.handleRequest(JSONRPCRequest(id: .integer(5), method: "prompts/list", params: nil))
    try expect((promptsResp?.result?.objectValue?.array("prompts")?.count ?? 0) == 4, "MCP 应暴露 4 个提示模板")

    // Headless create, edit, save, reopen
    let saveURL = tempRoot.appendingPathComponent("Headless.stageshow")
    _ = mcp.callTool(name: "manage_document", arguments: ["action": .string("new"), "title": .string("无头演出")])
    let editRes = mcp.callTool(name: "edit_stage", arguments: [
        "summary": .string("Add hero text"),
        "ops": .array([
            .object(["op": .string("add_text_layer"), "slide": .int(1), "text": .string("Hello MCP")])
        ]),
        "saveTo": .string(saveURL.path)
    ])
    try expect(!editRes.isError && FileManager.default.fileExists(atPath: saveURL.appendingPathComponent("manifest.json").path), "无头 MCP 应成功编辑并保存 .stageshow")

    let reopenMCP = AgentMCPServer(bridgeClient: AgentBridgeClient(discoveryURL: deadDiscovery),
                                   versionsRootOverride: tempRoot.appendingPathComponent("versions2"))
    let openRes = reopenMCP.callTool(name: "manage_document", arguments: ["action": .string("open"), "path": .string(saveURL.path)])
    try expect(!openRes.isError, "无头 MCP 应能重新打开已保存的 .stageshow 目录包")
    let outlineRes = reopenMCP.callTool(name: "get_show_outline", arguments: ["projectPath": .string(saveURL.path)])
    try expect(!outlineRes.isError, "get_show_outline(projectPath:) 应能读取 .stageshow 目录包")

    // 2. Live AF_UNIX Bridge + Coordinator checks
    let doc = try EditorStore.blank()
    doc.renameProject("实时协作测试")
    let tabs = StudioTabs(doc)
    let socketURL = URL(fileURLWithPath: "/tmp/ss-test-\(getuid())-\(UUID().uuidString.prefix(8)).sock")
    let discoveryURL = tempRoot.appendingPathComponent("live.json")
    let versionsRoot = tempRoot.appendingPathComponent("live-versions")
    let coordinator = AgentCollaborationCoordinator(tabs: tabs, socketURL: socketURL, discoveryURL: discoveryURL, versionsRootOverride: versionsRoot)
    tabs.agentCoordinator = coordinator
    defer { coordinator.stop() }

    // Enabling defaults to Live Apply
    coordinator.setEnabled(true)
    try expect(coordinator.mode == .liveApply && coordinator.activeSocketPath == socketURL.path, "开启协作应默认进入实时协作模式")

    // Helper: run bridge request on background queue while pumping MainRunLoop
    let client = AgentBridgeClient(discoveryURL: discoveryURL, timeoutSeconds: 5.0)
    func sendViaBridge(_ tool: String, _ args: [String: JSONValue]) throws -> AgentBridgeResponse {
        final class Box: @unchecked Sendable { var value: Result<AgentBridgeResponse, Error>? }
        let box = Box()
        let req = AgentBridgeRequest(tool: tool, arguments: .object(args))
        DispatchQueue.global().async {
            do { box.value = .success(try client.send(req)) }
            catch { box.value = .failure(error) }
        }
        let deadline = Date().addingTimeInterval(5)
        while box.value == nil && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        guard let result = box.value else { throw AgentError.bridge("Test bridge call timed out") }
        return try result.get()
    }

    // Live status
    let statusResp = try sendViaBridge("studio_status", [:])
    try expect(statusResp.ok && statusResp.result?.objectValue?.string("runtime") == "live", "实时桥接 studio_status 应返回 live")

    // Live apply commits directly and is undoable in ONE ⌘Z step
    let applyResp = try sendViaBridge("edit_stage", [
        "summary": .string("AI 插入标题"),
        "ops": .array([
            .object(["op": .string("add_text_layer"), "slide": .int(1), "text": .string("实时标题")])
        ])
    ])
    try expect(applyResp.ok && doc.page.layers.count == 1 && doc.page.layers[0].text == "实时标题", "实时协作应直接写入画布")
    doc.undo()
    try expect(doc.page.layers.isEmpty, "单步 ⌘Z 应撤销整批 AI 修改")

    // Read-only blocks writes
    coordinator.setMode(.readOnly)
    let roResp = try sendViaBridge("edit_stage", [
        "ops": .array([.object(["op": .string("add_text_layer"), "slide": .int(1), "text": .string("禁止")])])
    ])
    try expect(!roResp.ok && roResp.errorCode == AgentErrorCode.permissionDenied.rawValue, "只读模式应拦截写入")

    // Review mode stages proposal; apply / discard works
    coordinator.setMode(.review)
    let revResp = try sendViaBridge("edit_stage", [
        "summary": .string("审阅标题提案"),
        "ops": .array([.object(["op": .string("add_text_layer"), "slide": .int(1), "text": .string("待审阅")])])
    ])
    try expect(revResp.ok && revResp.result?.objectValue?.string("status") == "proposed", "审阅模式应返回 proposed")
    try expect(doc.page.layers.isEmpty && coordinator.proposals(for: doc.documentID).count == 1, "提案未应用前不应修改当前文稿")
    let proposalID = coordinator.proposals(for: doc.documentID)[0].id
    coordinator.applyProposal(proposalID)
    try expect(doc.page.layers.count == 1 && doc.page.layers[0].text == "待审阅" && coordinator.pendingProposals.isEmpty, "应用提案应写入画布并清空队列")

    // Tool draft conflict protection
    coordinator.setMode(.liveApply)
    try tabs.edit(.captions, in: doc)
    if let toolTab = tabs.tools.first {
        toolTab.markDirty(true)
        let conflictResp = try sendViaBridge("edit_stage", [
            "ops": .array([.object(["op": .string("update_slide"), "slide": .int(1), "notes": .string("冲突")])])
        ])
        try expect(!conflictResp.ok && conflictResp.errorCode == AgentErrorCode.toolDraftConflict.rawValue, "有未应用工具草稿时应阻止覆盖来源页")
        toolTab.markDirty(false)
        tabs.close(toolTab.id)
    }

    // SHOW_RUNNING hard block
    let dummyPlayer = try ShowPlayer(project: doc.project, assets: doc.assets, start: doc.pageID, mode: .page, silent: true, automated: true)
    doc.player = dummyPlayer
    defer { dummyPlayer.stop(); doc.player = nil }
    let runningResp = try sendViaBridge("edit_stage", [
        "ops": .array([.object(["op": .string("update_slide"), "slide": .int(1), "notes": .string("放映中")])])
    ])
    dummyPlayer.stop()
    doc.player = nil
    try expect(!runningResp.ok && runningResp.errorCode == AgentErrorCode.showRunning.rawValue, "放映期间必须硬拒绝外部写入")

    // Ensure session auto-created a ProjectVersions safety copy
    let versionStore = try ProjectVersions(for: doc.project, root: versionsRoot)
    let catalog = try versionStore.catalog()
    try expect(catalog.versions.contains { $0.isSafetyCopy }, "实时协作首次写入前应自动保留安全版本副本")
}
