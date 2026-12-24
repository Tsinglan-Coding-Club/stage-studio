import AppKit
import Foundation

/// Strict offline SVG validator and package ingester for agent-authored artwork.
enum AgentSVGSanitizer {
    static let maxByteSize = 2 * 1024 * 1024 // 2 MB

    private static let forbiddenTags: Set<String> = [
        "script", "foreignobject", "iframe", "object", "embed",
        "image", "audio", "video", "animate", "animatetransform",
        "animatemotion", "set", "handler", "a"
    ]

    private static let dangerousURISchemes = [
        "http:", "https:", "file:", "ftp:", "javascript:", "vbscript:", "data:"
    ]

    /// Validates an inline SVG string without resolving external entities or scripts.
    /// Returns normalized UTF-8 data when safe and rasterizable.
    static func validate(_ rawMarkup: String) throws -> Data {
        let trimmed = rawMarkup.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AgentError.svg(L("SVG 内容为空。", "SVG markup is empty."))
        }
        guard let data = trimmed.data(using: .utf8), data.count <= maxByteSize else {
            throw AgentError.svg(L("SVG 大小超过 2 MB 上限或编码无效。", "SVG exceeds the 2 MB limit or has invalid UTF-8."))
        }
        let lowered = trimmed.lowercased()
        if lowered.contains("<!doctype") || lowered.contains("<!entity") {
            throw AgentError.svg(L("出于安全原因，禁止包含 DOCTYPE 或 ENTITY 声明。", "DOCTYPE and ENTITY declarations are not allowed in SVG."))
        }
        if lowered.contains("@import") {
            throw AgentError.svg(L("出于安全原因，禁止在 SVG 中使用 @import。", "@import is not allowed in SVG."))
        }

        let delegate = SVGValidatorDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        let parsed = parser.parse()
        if let reason = delegate.rejection {
            throw AgentError.svg(reason)
        }
        if !parsed {
            let line = parser.lineNumber
            let detail = parser.parserError?.localizedDescription ?? L("XML 解析失败", "XML parse error")
            throw AgentError.svg(L("SVG 第 \(line) 行格式无效：\(detail)", "Invalid SVG XML at line \(line): \(detail)"))
        }
        guard delegate.rootTag == "svg" else {
            throw AgentError.svg(L("SVG 根节点必须是 <svg>。", "SVG root element must be <svg>."))
        }
        guard delegate.hasValidDimensions else {
            throw AgentError.svg(L("SVG 必须包含有效的 viewBox 或正数 width/height。", "SVG must declare a valid viewBox or positive width/height."))
        }

        guard let image = NSImage(data: data), image.isValid, image.size.width > 0, image.size.height > 0 else {
            throw AgentError.svg(L("SVG 无法被系统光栅化为有效图像。", "SVG could not be rasterized as a valid image."))
        }
        return data
    }

    /// Validates, writes to a private temp file, and ingests the SVG into `assets`.
    static func ingestSVG(_ markup: String, name: String, into assets: StudioAssets) throws -> StudioAsset {
        let data = try validate(markup)
        let safeStem = sanitizedFilename(name)
        let tempDir = try AgentFormatting.tempDirectory(subfolder: "svg")
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let file = tempDir.appendingPathComponent(safeStem + ".svg")
        try data.write(to: file, options: .atomic)
        return try assets.importFile(file, as: .image)
    }

    private static func sanitizedFilename(_ raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ".svg", with: "", options: [.caseInsensitive, .anchored, .backwards])
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .filter { !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) }
        let limited = String(cleaned.prefix(60)).trimmingCharacters(in: .whitespacesAndNewlines)
        return limited.isEmpty ? "stage-vector" : limited
    }

    private final class SVGValidatorDelegate: NSObject, XMLParserDelegate {
        var rootTag: String?
        var rejection: String?
        var hasValidDimensions = false
        private var depth = 0
        private var elementCount = 0
        private var inStyleElement = false

        func parser(_ parser: XMLParser, didStartElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?,
                    attributes attributeDict: [String: String]) {
            guard rejection == nil else { return }
            depth += 1
            elementCount += 1
            if elementCount > 5000 || depth > 64 {
                rejection = L("SVG 元素过多或嵌套过深。", "SVG contains too many elements or excessive nesting.")
                parser.abortParsing()
                return
            }
            let local = elementName.split(separator: ":").last.map { String($0).lowercased() } ?? elementName.lowercased()
            if rootTag == nil {
                rootTag = local
                if local != "svg" {
                    rejection = L("SVG 根节点必须是 <svg>，收到 <\(elementName)>。", "SVG root must be <svg>, got <\(elementName)>.")
                    parser.abortParsing()
                    return
                }
                checkRootDimensions(attributeDict)
            }
            if forbiddenTags.contains(local) {
                rejection = L("SVG 不允许包含 <\(elementName)> 标签。", "Forbidden SVG element: <\(elementName)>.")
                parser.abortParsing()
                return
            }
            if local == "style" { inStyleElement = true }

            for (rawKey, rawValue) in attributeDict {
                let key = rawKey.lowercased()
                let valueLower = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if key.hasPrefix("on") {
                    rejection = L("SVG 不允许包含事件属性 \(rawKey)。", "Forbidden event attribute in SVG: \(rawKey).")
                    parser.abortParsing()
                    return
                }
                if key == "href" || key == "xlink:href" || key == "src" {
                    // Only same-document fragment references (e.g. #grad1) are allowed.
                    if !valueLower.isEmpty && !valueLower.hasPrefix("#") {
                        rejection = L("SVG 仅允许文档内 # 引用，不允许 \(rawKey)=\"\(rawValue)\"。",
                                      "Only internal #fragment references are allowed in SVG (\(rawKey)).")
                        parser.abortParsing()
                        return
                    }
                }
                if key == "style" || key == "filter" || key == "fill" || key == "stroke" || key == "clip-path" || key == "mask" {
                    if let bad = findDangerousValue(valueLower) {
                        rejection = L("SVG 属性 \(rawKey) 含不安全引用：\(bad)", "Unsafe reference in SVG attribute \(rawKey): \(bad)")
                        parser.abortParsing()
                        return
                    }
                }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard rejection == nil, inStyleElement else { return }
            if let bad = findDangerousValue(string.lowercased()) {
                rejection = L("SVG 样式含不安全引用：\(bad)", "Unsafe reference in SVG <style>: \(bad)")
                parser.abortParsing()
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?) {
            depth = max(0, depth - 1)
            let local = elementName.split(separator: ":").last.map { String($0).lowercased() } ?? elementName.lowercased()
            if local == "style" { inStyleElement = false }
        }

        func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String,
                    publicID: String?, systemID: String?) {
            rejection = L("SVG 不允许外部实体声明。", "External entities are forbidden in SVG.")
            parser.abortParsing()
        }

        private func checkRootDimensions(_ attrs: [String: String]) {
            if let vb = attrs.first(where: { $0.key.lowercased() == "viewbox" })?.value {
                let parts = vb.split(whereSeparator: { $0.isWhitespace || $0 == "," }).compactMap(Double.init)
                if parts.count == 4, parts.allSatisfy(\.isFinite), parts[2] > 0, parts[3] > 0 {
                    hasValidDimensions = true
                    return
                }
            }
            func dimension(_ name: String) -> Double? {
                guard let raw = attrs.first(where: { $0.key.lowercased() == name })?.value else { return nil }
                let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "px", with: "", options: .caseInsensitive)
                guard let v = Double(cleaned), v.isFinite, v > 0 else { return nil }
                return v
            }
            if dimension("width") != nil && dimension("height") != nil {
                hasValidDimensions = true
            }
        }

        private func findDangerousValue(_ lower: String) -> String? {
            if lower.contains("@import") { return "@import" }
            if lower.contains("expression(") { return "expression(" }
            let compact = lower.replacingOccurrences(of: " ", with: "")
                .replacingOccurrences(of: "\"", with: "")
                .replacingOccurrences(of: "'", with: "")
            if compact.contains("url(") {
                for scheme in dangerousURISchemes {
                    if compact.contains("url(" + scheme) { return scheme }
                }
                if compact.contains("url(//") { return "//" }
            }
            for scheme in dangerousURISchemes where scheme == "javascript:" || scheme == "vbscript:" {
                if compact.contains(scheme) { return scheme }
            }
            return nil
        }
    }
}
