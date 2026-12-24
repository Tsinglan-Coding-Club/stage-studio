import Foundation

// MARK: - Bridge Mode & Errors

enum AgentBridgeMode: String, Codable, CaseIterable, Identifiable {
    case off
    case readOnly
    case review
    case liveApply

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return L("关闭", "Off")
        case .readOnly: return L("只读", "Read-Only")
        case .review: return L("审阅模式", "Review")
        case .liveApply: return L("实时协作", "Live Apply")
        }
    }

    var shortTitle: String {
        switch self {
        case .off: return L("关闭", "Off")
        case .readOnly: return L("只读", "Read")
        case .review: return L("审阅", "Review")
        case .liveApply: return L("实时", "Live")
        }
    }

    var summary: String {
        switch self {
        case .off:
            return L("不监听本地桥接套接字，现场演出零额外开销。", "Does not listen on any local bridge socket.")
        case .readOnly:
            return L("允许 Agent 查询结构、渲染预览与运行预检，禁止任何修改。", "Allows inspection, rendering, and preflight only. Blocks all edits.")
        case .review:
            return L("Agent 修改进入待审阅提案，核对对比图后再应用到工程。", "Stages edits as proposals with before/after previews before applying.")
        case .liveApply:
            return L("修改直接写入画布（单步 ⌘Z 可撤销），首次编辑前自动保留安全版本。", "Applies edits directly as single-step ⌘Z undo entries with an automatic session safety version.")
        }
    }

    var allowsWrites: Bool { self == .review || self == .liveApply }
}

enum AgentErrorCode: String, Codable {
    case showRunning = "SHOW_RUNNING"
    case busyUserEditing = "BUSY_USER_EDITING"
    case toolDraftConflict = "TOOL_DRAFT_CONFLICT"
    case permissionDenied = "PERMISSION_DENIED"
    case validationFailed = "VALIDATION_FAILED"
    case notFound = "NOT_FOUND"
    case invalidArgument = "INVALID_ARGUMENT"
    case svgRejected = "SVG_REJECTED"
    case ioError = "IO_ERROR"
    case bridgeUnavailable = "BRIDGE_UNAVAILABLE"
}

struct AgentError: LocalizedError, Equatable {
    let code: AgentErrorCode
    let message: String

    var errorDescription: String? { "[\(code.rawValue)] \(message)" }

    static func showRunning(_ detail: String = L("演出或排练正在进行，已拒绝外部协作请求。", "A show or rehearsal is running. External agent requests are blocked.")) -> AgentError {
        .init(code: .showRunning, message: detail)
    }
    static func busy(_ detail: String = L("用户正在编辑或拖动对象，请稍后重试。", "The user is actively editing or dragging. Try again shortly.")) -> AgentError {
        .init(code: .busyUserEditing, message: detail)
    }
    static func draftConflict(_ detail: String = L("目标页面存在未应用的工具草稿，已阻止外部覆盖。", "An unapplied tool draft is open for this slide. Refusing to overwrite it.")) -> AgentError {
        .init(code: .toolDraftConflict, message: detail)
    }
    static func denied(_ detail: String) -> AgentError {
        .init(code: .permissionDenied, message: detail)
    }
    static func validation(_ detail: String) -> AgentError {
        .init(code: .validationFailed, message: detail)
    }
    static func notFound(_ detail: String) -> AgentError {
        .init(code: .notFound, message: detail)
    }
    static func invalid(_ detail: String) -> AgentError {
        .init(code: .invalidArgument, message: detail)
    }
    static func svg(_ detail: String) -> AgentError {
        .init(code: .svgRejected, message: detail)
    }
    static func io(_ detail: String) -> AgentError {
        .init(code: .ioError, message: detail)
    }
    static func bridge(_ detail: String) -> AgentError {
        .init(code: .bridgeUnavailable, message: detail)
    }
}

// MARK: - JSONValue Convenience Helpers

extension JSONValue {
    var objectValue: [String: JSONValue]? {
        if case let .object(value) = self { return value }
        return nil
    }
    var arrayValue: [JSONValue]? {
        if case let .array(value) = self { return value }
        return nil
    }
    var stringValue: String? {
        if case let .string(value) = self { return value }
        return nil
    }
    var boolValue: Bool? {
        if case let .bool(value) = self { return value }
        return nil
    }
    var doubleValue: Double? {
        switch self {
        case let .number(decimal):
            let value = NSDecimalNumber(decimal: decimal).doubleValue
            return value.isFinite ? value : nil
        case let .verbatimNumber(raw):
            let value = Double(raw)
            return value?.isFinite == true ? value : nil
        default:
            return nil
        }
    }
    var intValue: Int? {
        guard let value = doubleValue, value.isFinite, value == value.rounded(),
              value >= Double(Int.min), value <= Double(Int.max) else { return nil }
        return Int(value)
    }
    static func int(_ value: Int) -> JSONValue { .number(Decimal(value)) }
    static func double(_ value: Double) -> JSONValue {
        if !value.isFinite { return .null }
        let rounded = (value * 10000).rounded() / 10000
        return .number(Decimal(string: String(format: "%g", rounded)) ?? Decimal(rounded))
    }
    static func exactDouble(_ value: Double) -> JSONValue {
        guard value.isFinite else { return .null }
        return .number(Decimal(string: "\(value)") ?? Decimal(value))
    }
    func prettyString() throws -> String {
        let data = try OpaqueGameJSON.encode(self, formatting: [.prettyPrinted, .sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }
    func compactString() throws -> String {
        let data = try OpaqueGameJSON.encode(self, formatting: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }
    static func fromData(_ data: Data) throws -> JSONValue {
        try OpaqueGameJSON.decode(JSONValue.self, from: data)
    }
}

extension Dictionary where Key == String, Value == JSONValue {
    func string(_ key: String) -> String? { self[key]?.stringValue }
    func bool(_ key: String) -> Bool? { self[key]?.boolValue }
    func double(_ key: String) -> Double? { self[key]?.doubleValue }
    func int(_ key: String) -> Int? { self[key]?.intValue }
    func object(_ key: String) -> [String: JSONValue]? { self[key]?.objectValue }
    func array(_ key: String) -> [JSONValue]? { self[key]?.arrayValue }
    func uuid(_ key: String) -> UUID? { string(key).flatMap(UUID.init(uuidString:)) }
}

// MARK: - MCP JSON-RPC 2.0 Models

enum JSONRPCID: Codable, Equatable, Hashable {
    case string(String)
    case integer(Int)
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let i = try? container.decode(Int.self) { self = .integer(i) }
        else if let s = try? container.decode(String.self) { self = .string(s) }
        else { throw DecodingError.typeMismatch(JSONRPCID.self, .init(codingPath: decoder.codingPath, debugDescription: "Invalid JSON-RPC id")) }
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(s): try container.encode(s)
        case let .integer(i): try container.encode(i)
        case .null: try container.encodeNil()
        }
    }
}

struct JSONRPCRequest: Codable {
    var jsonrpc = "2.0"
    var id: JSONRPCID?
    var method: String
    var params: JSONValue?
}

struct JSONRPCError: Codable, Equatable {
    var code: Int
    var message: String
    var data: JSONValue?
}

struct JSONRPCResponse: Codable {
    var jsonrpc = "2.0"
    var id: JSONRPCID
    var result: JSONValue?
    var error: JSONRPCError?

    static func success(id: JSONRPCID, result: JSONValue) -> Self {
        Self(id: id, result: result, error: nil)
    }
    static func failure(id: JSONRPCID, code: Int, message: String, data: JSONValue? = nil) -> Self {
        Self(id: id, result: nil, error: JSONRPCError(code: code, message: message, data: data))
    }
}

struct MCPToolDefinition: Equatable {
    let name: String
    let description: String
    let inputSchema: JSONValue

    var json: JSONValue {
        .object([
            "name": .string(name),
            "description": .string(description),
            "inputSchema": inputSchema
        ])
    }
}

enum MCPContentBlock: Equatable {
    case text(String)
    case image(base64: String, mimeType: String)

    var json: JSONValue {
        switch self {
        case let .text(text):
            return .object(["type": .string("text"), "text": .string(text)])
        case let .image(data, mime):
            return .object(["type": .string("image"), "data": .string(data), "mimeType": .string(mime)])
        }
    }
}

struct MCPToolResult: Equatable {
    let content: [MCPContentBlock]
    let isError: Bool

    static func json(_ value: JSONValue, extraBlocks: [MCPContentBlock] = []) -> Self {
        let text = (try? value.prettyString()) ?? "{}"
        return Self(content: [.text(text)] + extraBlocks, isError: false)
    }
    static func text(_ text: String, extraBlocks: [MCPContentBlock] = []) -> Self {
        Self(content: [.text(text)] + extraBlocks, isError: false)
    }
    static func error(_ error: AgentError) -> Self {
        let payload: JSONValue = .object([
            "error": .object([
                "code": .string(error.code.rawValue),
                "message": .string(error.message)
            ])
        ])
        let text = (try? payload.prettyString()) ?? error.message
        return Self(content: [.text(text)], isError: true)
    }
    static func error(_ error: Error) -> Self {
        if let agent = error as? AgentError { return .error(agent) }
        return .error(.validation(error.localizedDescription))
    }

    var json: JSONValue {
        .object([
            "content": .array(content.map(\.json)),
            "isError": .bool(isError)
        ])
    }
}

struct MCPResourceDefinition: Equatable {
    let uri: String
    let name: String
    let description: String
    let mimeType: String

    var json: JSONValue {
        .object([
            "uri": .string(uri),
            "name": .string(name),
            "description": .string(description),
            "mimeType": .string(mimeType)
        ])
    }
}

struct MCPPromptDefinition: Equatable {
    struct Argument: Equatable {
        let name: String
        let description: String
        let required: Bool
    }
    let name: String
    let description: String
    let arguments: [Argument]

    var json: JSONValue {
        .object([
            "name": .string(name),
            "description": .string(description),
            "arguments": .array(arguments.map {
                .object([
                    "name": .string($0.name),
                    "description": .string($0.description),
                    "required": .bool($0.required)
                ])
            })
        ])
    }
}

// MARK: - Media Path Policy

struct AgentMediaPolicy: Codable, Equatable {
    /// Empty means allow any regular non-symlink local file readable by the current user.
    var allowedDirectories: [String] = []

    var restrictsFolders: Bool { !allowedDirectories.isEmpty }

    func validateReadableFile(_ rawPath: String) throws -> URL {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.hasPrefix("/"), !trimmed.contains("\0") else {
            throw AgentError.invalid(L("路径须为本地绝对路径。", "Path must be an absolute local file path."))
        }
        let url = URL(fileURLWithPath: trimmed).standardizedFileURL
        do {
            try PackageStore.safeComponents(url)
        } catch {
            throw AgentError.denied(error.localizedDescription)
        }
        var st = stat()
        guard Darwin.lstat(url.path, &st) == 0, (st.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            throw AgentError.notFound(L("找不到本地普通文件：\(url.path)", "Local regular file not found: \(url.path)"))
        }
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw AgentError.denied(L("没有读取权限：\(url.path)", "File is not readable: \(url.path)"))
        }
        if !allowedDirectories.isEmpty {
            let resolved = url.path
            let allowed = allowedDirectories.contains { folder in
                let base = URL(fileURLWithPath: folder).standardizedFileURL.path
                return resolved.hasPrefix(base.hasSuffix("/") ? base : base + "/")
            }
            guard allowed else {
                throw AgentError.denied(L("文件路径不在已授权的素材目录内：\(url.path)",
                                          "File path is outside the allowed media folders: \(url.path)"))
            }
        }
        return url
    }

    func validateReadablePackage(_ rawPath: String) throws -> URL {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.hasPrefix("/"), !trimmed.contains("\0") else {
            throw AgentError.invalid(L("工程路径须为本地绝对路径。", "Package path must be an absolute local path."))
        }
        let url = URL(fileURLWithPath: trimmed).standardizedFileURL
        let ext = url.pathExtension.lowercased()
        guard ["stageshow", "stagegame"].contains(ext) else {
            throw AgentError.invalid(L("工程扩展名须为 .stageshow 或 .stagegame。", "Document extension must be .stageshow or .stagegame."))
        }
        do {
            try PackageStore.safeComponents(url)
        } catch {
            throw AgentError.denied(error.localizedDescription)
        }
        var st = stat()
        guard Darwin.lstat(url.path, &st) == 0, (st.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else {
            throw AgentError.notFound(L("找不到本地工程包目录：\(url.path)", "Local document package directory not found: \(url.path)"))
        }
        let manifest = url.appendingPathComponent("manifest.json")
        var mst = stat()
        guard Darwin.lstat(manifest.path, &mst) == 0, (mst.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              FileManager.default.isReadableFile(atPath: manifest.path) else {
            throw AgentError.notFound(L("工程包缺少可读的 manifest.json：\(url.path)", "Document package is missing a readable manifest.json: \(url.path)"))
        }
        if !allowedDirectories.isEmpty {
            let resolved = url.path
            let allowed = allowedDirectories.contains { folder in
                let base = URL(fileURLWithPath: folder).standardizedFileURL.path
                return resolved.hasPrefix(base.hasSuffix("/") ? base : base + "/")
            }
            guard allowed else {
                throw AgentError.denied(L("工程路径不在已授权的目录内：\(url.path)",
                                          "Package path is outside the allowed folders: \(url.path)"))
            }
        }
        return url
    }

    func validateWritablePackagePath(_ rawPath: String, expectedExtension: String? = nil) throws -> URL {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.hasPrefix("/"), !trimmed.contains("\0") else {
            throw AgentError.invalid(L("目标路径须为本地绝对路径。", "Destination path must be an absolute local path."))
        }
        let url = URL(fileURLWithPath: trimmed).standardizedFileURL
        let ext = url.pathExtension.lowercased()
        guard ["stageshow", "stagegame"].contains(ext) else {
            throw AgentError.invalid(L("工程扩展名须为 .stageshow 或 .stagegame。", "Document extension must be .stageshow or .stagegame."))
        }
        if let expectedExtension, ext != expectedExtension.lowercased() {
            throw AgentError.invalid(L("工程类型与扩展名不匹配（需要 .\(expectedExtension)）。",
                                       "Document kind does not match extension (expected .\(expectedExtension))."))
        }
        do {
            try PackageStore.safeComponents(url)
        } catch {
            throw AgentError.denied(error.localizedDescription)
        }
        return url
    }
}

// MARK: - Target Resolver

struct AgentTargetResolver {
    var tempIDs: [String: UUID] = [:]

    mutating func register(_ temp: String?, id: UUID) throws {
        guard let temp, !temp.isEmpty else { return }
        guard temp.hasPrefix("@"), temp.count >= 2, temp.count <= 64 else {
            throw AgentError.invalid(L("临时引用须以 @ 开头（如 @hero_bg）。", "Temporary references must start with @ (e.g. @hero_bg)."))
        }
        tempIDs[temp] = id
    }

    func resolveUUID(_ ref: JSONValue?) throws -> UUID {
        guard let raw = ref?.stringValue else {
            throw AgentError.invalid(L("缺少对象编号。", "Missing object identifier."))
        }
        if raw.hasPrefix("@") {
            guard let id = tempIDs[raw] else {
                throw AgentError.notFound(L("找不到临时引用 \(raw)。", "Unknown temporary reference \(raw)."))
            }
            return id
        }
        guard let id = UUID(uuidString: raw) else {
            throw AgentError.invalid(L("无效的对象编号：\(raw)", "Invalid identifier: \(raw)"))
        }
        return id
    }

    func resolveSlideID(_ ref: JSONValue?, in project: StageProject, currentPageID: UUID?) throws -> UUID {
        guard let ref else {
            if let currentPageID, project.locate(currentPageID) != nil { return currentPageID }
            if let first = project.pages.first { return first.id }
            throw AgentError.notFound(L("工程中没有页面。", "The show contains no slides."))
        }
        if let index = ref.intValue {
            let pages = project.pages
            guard pages.indices.contains(index - 1) else {
                throw AgentError.notFound(L("页码 \(index) 超出范围（共 \(pages.count) 页）。",
                                            "Slide index \(index) out of range (total \(pages.count))."))
            }
            return pages[index - 1].id
        }
        if let text = ref.stringValue {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased() == "current" {
                guard let currentPageID, project.locate(currentPageID) != nil else {
                    throw AgentError.notFound(L("当前没有选中的页面。", "No active slide is selected."))
                }
                return currentPageID
            }
            if trimmed.hasPrefix("@") {
                guard let id = tempIDs[trimmed], project.locate(id) != nil else {
                    throw AgentError.notFound(L("找不到页面临时引用 \(trimmed)。", "Unknown slide temp ref \(trimmed)."))
                }
                return id
            }
            if let uuid = UUID(uuidString: trimmed) {
                guard project.locate(uuid) != nil else {
                    throw AgentError.notFound(L("找不到页面 \(trimmed)。", "Slide \(trimmed) not found."))
                }
                return uuid
            }
            let matches = project.pages.filter { $0.name == trimmed }
            if matches.count == 1 { return matches[0].id }
            if matches.count > 1 {
                throw AgentError.invalid(L("存在多个名为「\(trimmed)」的页面，请改用 UUID 或页码。",
                                           "Multiple slides named “\(trimmed)”. Use a UUID or 1-based slide index."))
            }
            throw AgentError.notFound(L("找不到名为「\(trimmed)」的页面。", "No slide named “\(trimmed)”."))
        }
        throw AgentError.invalid(L("无法解析页面引用。", "Invalid slide reference."))
    }

    func resolveLayerID(_ ref: JSONValue?, in page: StagePage) throws -> UUID {
        guard let text = ref?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            throw AgentError.invalid(L("缺少图层引用。", "Missing layer reference."))
        }
        if text.hasPrefix("@") {
            guard let id = tempIDs[text], page.layers.contains(where: { $0.id == id }) else {
                throw AgentError.notFound(L("当前页找不到图层临时引用 \(text)。", "Unknown layer temp ref \(text) on this slide."))
            }
            return id
        }
        if let uuid = UUID(uuidString: text) {
            guard page.layers.contains(where: { $0.id == uuid }) else {
                throw AgentError.notFound(L("当前页找不到图层 \(text)。", "Layer \(text) not found on this slide."))
            }
            return uuid
        }
        let matches = page.layers.filter { $0.name == text }
        if matches.count == 1 { return matches[0].id }
        if matches.count > 1 {
            throw AgentError.invalid(L("当前页有多个名为「\(text)」的图层，请使用 UUID。",
                                       "Multiple layers named “\(text)” on this slide. Use a UUID."))
        }
        throw AgentError.notFound(L("当前页找不到图层「\(text)」。", "Layer “\(text)” not found on this slide."))
    }

    func resolveMasterID(_ ref: JSONValue?, in project: StageProject) throws -> UUID {
        guard let text = ref?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            throw AgentError.invalid(L("缺少母版引用。", "Missing master reference."))
        }
        let masters = project.design?.masters ?? []
        if text.hasPrefix("@"), let id = tempIDs[text], masters.contains(where: { $0.id == id }) { return id }
        if let uuid = UUID(uuidString: text), masters.contains(where: { $0.id == uuid }) { return uuid }
        let matches = masters.filter { $0.name == text }
        if matches.count == 1 { return matches[0].id }
        throw AgentError.notFound(L("找不到母版「\(text)」。", "Master “\(text)” not found."))
    }

    func resolveTextStyleID(_ ref: JSONValue?, in project: StageProject) throws -> UUID {
        guard let text = ref?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            throw AgentError.invalid(L("缺少文字样式引用。", "Missing text style reference."))
        }
        let styles = project.design?.textStyles ?? []
        if text.hasPrefix("@"), let id = tempIDs[text], styles.contains(where: { $0.id == id }) { return id }
        if let uuid = UUID(uuidString: text), styles.contains(where: { $0.id == uuid }) { return uuid }
        let matches = styles.filter { $0.name == text }
        if matches.count == 1 { return matches[0].id }
        throw AgentError.notFound(L("找不到文字样式「\(text)」。", "Text style “\(text)” not found."))
    }
}

// MARK: - Review Proposal & Audit History

struct AgentProposal: Identifiable {
    let id = UUID()
    let documentID: UUID
    let summary: String
    let toolName: String
    let createdAt: Date
    let baseProject: StageProject
    let proposedProject: StageProject
    let stagingStore: PackageStore
    let newAssets: [StudioAsset]
    let changes: ProjectVersionChanges
    let touchedPageIDs: Set<UUID>
    let warnings: [String]
}

struct AgentHistoryEntry: Codable, Identifiable, Equatable {
    enum Status: String, Codable {
        case applied, pending, discarded, failed, readOnly
        var title: String {
            switch self {
            case .applied: return L("已应用", "Applied")
            case .pending: return L("待审阅", "Pending")
            case .discarded: return L("已放弃", "Discarded")
            case .failed: return L("已拦截", "Blocked")
            case .readOnly: return L("只读", "Read")
            }
        }
    }
    var id = UUID()
    var timestamp = Date()
    var tool: String
    var summary: String
    var status: Status
    var changedSlides: Int = 0
    var addedAssets: Int = 0
    var proposalID: UUID? = nil
}

// MARK: - Bridge Wire Protocol

struct AgentBridgeDiscovery: Codable, Equatable {
    let socketPath: String
    let pid: Int32
    let mode: AgentBridgeMode
    let version: String
    let startedAt: Date
}

struct AgentBridgeRequest: Codable {
    var id: UUID = UUID()
    var tool: String
    var arguments: JSONValue
    var resourceURI: String? = nil
}

struct AgentBridgeResponse: Codable {
    var id: UUID
    var ok: Bool
    var result: JSONValue?
    var text: String?
    var images: [ImagePayload]?
    var errorCode: String?
    var errorMessage: String?

    struct ImagePayload: Codable {
        var base64: String
        var mimeType: String
    }

    func toMCPResult() -> MCPToolResult {
        if !ok {
            let code = errorCode.flatMap(AgentErrorCode.init(rawValue:)) ?? .validationFailed
            return .error(AgentError(code: code, message: errorMessage ?? L("桥接调用失败。", "Bridge call failed.")))
        }
        var blocks: [MCPContentBlock] = []
        if let text {
            blocks.append(.text(text))
        } else if let result, let pretty = try? result.prettyString() {
            blocks.append(.text(pretty))
        }
        for img in images ?? [] {
            blocks.append(.image(base64: img.base64, mimeType: img.mimeType))
        }
        if blocks.isEmpty { blocks.append(.text("{}")) }
        return MCPToolResult(content: blocks, isError: false)
    }
}

// MARK: - Shared Color & Diff Utilities

enum AgentFormatting {
    static func isValidHexColor(_ raw: String) -> Bool {
        let s = raw.hasPrefix("#") ? raw.dropFirst() : raw[...]
        return (s.count == 6 || s.count == 8) && s.utf8.allSatisfy {
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }
    }

    static func normalizedHex(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        let normalized = "#" + body.uppercased()
        guard isValidHexColor(normalized) else {
            throw AgentError.invalid(L("颜色值无效：\(raw)（请使用 #RRGGBB 或 #RRGGBBAA）。",
                                       "Invalid color: \(raw) (use #RRGGBB or #RRGGBBAA)."))
        }
        return normalized
    }

    static func changesJSON(_ changes: ProjectVersionChanges) -> JSONValue {
        .object([
            "addedSlides": .array(changes.added.map { .object(["id": .string($0.id.uuidString), "name": .string($0.name)]) }),
            "removedSlides": .array(changes.removed.map { .object(["id": .string($0.id.uuidString), "name": .string($0.name)]) }),
            "editedSlides": .array(changes.edited.map { .object(["id": .string($0.id.uuidString), "name": .string($0.name)]) }),
            "reordered": .bool(changes.reordered),
            "changedSettings": .bool(changes.changedSettings),
            "addedAssets": .int(changes.addedAssets),
            "removedAssets": .int(changes.removedAssets),
            "editedAssets": .int(changes.editedAssets)
        ])
    }

    static func touchedPages(from before: StageProject, to after: StageProject) -> Set<UUID> {
        let oldMap = Dictionary(uniqueKeysWithValues: before.pages.map { ($0.id, $0) })
        let newMap = Dictionary(uniqueKeysWithValues: after.pages.map { ($0.id, $0) })
        var touched = Set<UUID>()
        for (id, page) in oldMap where newMap[id] != page { touched.insert(id) }
        for (id, page) in newMap where oldMap[id] != page { touched.insert(id) }
        return touched
    }

    static func tempDirectory(subfolder: String) throws -> URL {
        let base = URL(fileURLWithPath: "/tmp/stage-studio-\(getuid())", isDirectory: true)
            .appendingPathComponent(subfolder, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return base
    }
}
