import Foundation

/// 只索引文稿中可编辑的文字。素材名、路径、类型私有数据与历史版本均不参与。
enum ShowTextSearch {
    enum Scope: CaseIterable {
        case all, text, pageNames, notes, subtitles, cues, outcomes
    }

    enum Field: Hashable {
        case name, notes, layer(UUID), masterLayer(UUID), subtitle(UUID), cue(UUID), outcome(GameResult)
    }

    struct Target: Hashable {
        let pageID: UUID
        let field: Field
    }

    struct Match: Identifiable {
        struct ID: Hashable {
            let target: Target
            let range: NSRange
        }
        let id: ID
        let pageNumber: Int
        let pageName: String
        let detail: String
        let locked: Bool
        fileprivate let source: NSString

        /// 只为屏幕上的行截取上下文，避免从表情、组合音标或代理对中间切断。
        var context: (before: String, match: String, after: String) {
            let text = source
            let range = id.range, end = NSMaxRange(range)
            let left = max(0, range.location - 24)
            let right = min(text.length, end + 36)
            let bounds = text.rangeOfComposedCharacterSequences(for: NSRange(location: left, length: right-left))
            func part(_ range: NSRange) -> String {
                text.substring(with: range).components(separatedBy: .newlines).joined(separator: " ↵ ")
            }
            return ((bounds.location > 0 ? "…" : "") + part(NSRange(location: bounds.location, length: range.location-bounds.location)),
                    part(range),
                    part(NSRange(location: end, length: NSMaxRange(bounds)-end)) + (NSMaxRange(bounds) < text.length ? "…" : ""))
        }
    }

    struct Report: Equatable {
        var replaced = 0
        var locked = 0
        var invalid = 0
        var stale = 0
        var unchanged = 0
    }

    /// 非隔离的异步入口让大批字幕检索离开界面线程，沿用调用方任务的取消信号。
    static func search(in project: StageProject, query: String, matchCase: Bool,
                       scope: Scope, pageIDs: Set<UUID>?) async -> [Match] {
        matches(in: project, query: query, matchCase: matchCase, scope: scope, pageIDs: pageIDs)
    }

    static func matches(in project: StageProject, query: String, matchCase: Bool = false,
                        scope: Scope = .all, pageIDs: Set<UUID>? = nil) -> [Match] {
        guard !query.isEmpty, !Task.isCancelled else { return [] }
        let options: NSString.CompareOptions = matchCase ? [] : [.caseInsensitive]
        var results = [Match]()
        for (index, page) in project.pages.enumerated() where pageIDs?.contains(page.id) != false {
            if Task.isCancelled { return [] }
            func scan(_ field: Field, _ source: String, detail: String = "", locked: Bool = false) {
                let text = source as NSString
                var start = 0
                while start < text.length {
                    if Task.isCancelled { return }
                    let range = text.range(of: query, options: options, range: NSRange(location: start, length: text.length-start))
                    guard range.location != NSNotFound, range.length > 0 else { break }
                    start = NSMaxRange(range)
                    guard text.rangeOfComposedCharacterSequences(for: range) == range else { continue }
                    let target = Target(pageID: page.id, field: field)
                    results.append(Match(id: .init(target: target, range: range), pageNumber: index+1,
                                         pageName: page.name, detail: detail, locked: locked, source: text))
                }
            }
            if scope == .all || scope == .pageNames { scan(.name, page.name) }
            if scope == .all || scope == .text {
                if page.masterOptions?.layers != false, let master = project.master(for: page) {
                    for layer in master.layers where layer.kind == .text {
                        scan(.masterLayer(layer.id), layer.text, detail: master.name, locked: true)
                    }
                }
                for layer in page.layers where layer.kind == .text {
                    scan(.layer(layer.id), layer.text, detail: layer.name, locked: layer.locked)
                }
            }
            if scope == .all || scope == .notes { scan(.notes, page.notes) }
            if scope == .all || scope == .subtitles {
                for (i, line) in (page.subtitleTrack?.items ?? []).enumerated() {
                    if Task.isCancelled { return [] }
                    scan(.subtitle(line.id), line.text, detail: "#\(i+1)")
                }
            }
            if scope == .all || scope == .cues {
                for (i, cue) in (page.stageCues ?? []).enumerated() {
                    if Task.isCancelled { return [] }
                    scan(.cue(cue.id), cue.text, detail: "#\(i+1)")
                }
            }
            if scope == .all || scope == .outcomes, let game = page.game {
                let locked = page.layers.contains { $0.kind == .game && $0.locked }
                for result in GameResult.allCases {
                    if let message = game.policies[result.rawValue]?.message {
                        scan(.outcome(result), message, locked: locked)
                    }
                }
            }
        }
        return results
    }

    /// 一次使用原字符串的全部选区。新文字继承命中首字样式，未命中的格式不经过字体和颜色转换。
    private struct Patch {
        var text = ""
        var spans = [CharacterSpan]()
        var count = 0

        init(source: NSString, spans original: [CharacterSpan], ranges: [NSRange], replacement: String) {
            let inserted = replacement.utf16.count
            var cursor = 0, spanIndex = 0, outputLength = 0
            func style(_ format: CharacterFormat, at location: Int, length: Int) {
                guard length > 0 else { return }
                if let last = spans.last, last.location + last.length == location, last.format == format {
                    spans[spans.count-1].length += length
                } else {
                    spans.append(CharacterSpan(location: location, length: length, format: format))
                }
            }
            func copy(until end: Int) {
                guard cursor < end else { return }
                text += source.substring(with: NSRange(location: cursor, length: end-cursor))
                while spanIndex < original.count, original[spanIndex].location < end {
                    let span = original[spanIndex], lower = max(cursor, span.location)
                    let upper = span.location + span.length
                    style(span.format, at: outputLength + lower-cursor, length: min(upper, end)-lower)
                    if upper > end { break }
                    spanIndex += 1
                }
                outputLength += end-cursor
                cursor = end
            }
            for range in ranges {
                copy(until: range.location)
                if spanIndex < original.count, original[spanIndex].location <= cursor {
                    style(original[spanIndex].format, at: outputLength, length: inserted)
                }
                text += replacement
                outputLength += inserted
                cursor = NSMaxRange(range)
                while spanIndex < original.count, original[spanIndex].location + original[spanIndex].length <= cursor {
                    spanIndex += 1
                }
                count += 1
            }
            copy(until: source.length)
        }
    }

    @discardableResult
    static func replace(_ matches: [Match], with replacement: String, in project: inout StageProject) -> Report {
        var report = Report()
        guard !matches.isEmpty else { return report }
        var pending = [Target: [Match]]()
        for hit in matches {
            if hit.locked { report.locked += 1 }
            else { pending[hit.id.target, default: []].append(hit) }
        }
        guard !pending.isEmpty else { return report }
        let pageIDs = Set(pending.keys.map(\.pageID))
        for ai in project.acts.indices {
            for si in project.acts[ai].scenes.indices {
                for pi in project.acts[ai].scenes[si].pages.indices {
                    let location = PageLocation(act: ai, scene: si, page: pi)
                    var page = project[location]
                    let pageID = page.id
                    guard pageIDs.contains(pageID) else { continue }
                    let previous = report.replaced
                    func patch(_ field: Field, _ current: String, locked: Bool = false,
                               spans: [CharacterSpan] = [], valid: (String) -> Bool = { _ in true }) -> Patch? {
                        guard let hits = pending.removeValue(forKey: Target(pageID: pageID, field: field)),
                              let first = hits.first else { return nil }
                        guard !locked else { report.locked += hits.count; return nil }
                        // 规范等价的字符串也可能有不同的 UTF-16 偏移，必须核对原始编码。
                        let source = first.source
                        guard current.utf16.elementsEqual((source as String).utf16) else { report.stale += hits.count; return nil }
                        var ranges = [NSRange](), end = 0
                        for hit in hits.sorted(by: { $0.id.range.location < $1.id.range.location }) {
                            let range = hit.id.range
                            guard range.location >= end, range.length > 0, NSMaxRange(range) <= source.length,
                                  hit.source === source || (hit.source as String).utf16.elementsEqual((source as String).utf16)
                            else { report.stale += 1; continue }
                            end = NSMaxRange(range)
                            if source.substring(with: range) == replacement { report.unchanged += 1 }
                            else { ranges.append(range) }
                        }
                        guard !ranges.isEmpty else { return nil }
                        let result = Patch(source: source, spans: spans, ranges: ranges, replacement: replacement)
                        guard valid(result.text) else { report.invalid += result.count; return nil }
                        report.replaced += result.count
                        return result
                    }
                    if let value = patch(.name, page.name) { page.name = value.text }
                    if let value = patch(.notes, page.notes) { page.notes = value.text }
                    for i in page.layers.indices where page.layers[i].kind == .text {
                        var layer = page.layers[i]
                        guard let value = patch(.layer(layer.id), layer.text, locked: layer.locked,
                                                spans: layer.textDetails?.spans ?? []) else { continue }
                        layer.text = value.text
                        layer.textDetails?.spans = value.spans
                        StageTextLayout.fitHeight(&layer)
                        guard layer.textDetails?.valid(for: layer.text) != false, layer.transform.valid else {
                            report.replaced -= value.count; report.invalid += value.count; continue
                        }
                        page.layers[i] = layer
                    }
                    if var items = page.subtitleTrack?.items {
                        var changed = false
                        for i in items.indices {
                            if let value = patch(.subtitle(items[i].id), items[i].text, valid: SubtitleCue.validText) {
                                items[i].text = value.text
                                changed = true
                            }
                        }
                        if changed { page.subtitleTrack?.items = items }
                    }
                    if var cues = page.stageCues {
                        var changed = false
                        for i in cues.indices {
                            if let value = patch(.cue(cues[i].id), cues[i].text, valid: StageCue.validText) {
                                cues[i].text = value.text
                                changed = true
                            }
                        }
                        if changed { page.stageCues = cues }
                    }
                    if page.game != nil {
                        let locked = page.layers.contains { $0.kind == .game && $0.locked }
                        for result in GameResult.allCases {
                            if let current = page.game?.policies[result.rawValue]?.message,
                               let value = patch(.outcome(result), current, locked: locked) {
                                page.game?.policies[result.rawValue]?.message = value.text
                            }
                        }
                    }
                    if report.replaced > previous { project[location] = page }
                }
            }
        }
        report.stale += pending.values.reduce(0) { $0 + $1.count }
        return report
    }
}
