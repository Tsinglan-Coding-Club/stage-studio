import Foundation

/// 两条轨道都用页面秒数。编辑和 SRT 交换以毫秒为最小单位，放映查询使用原始时钟。
enum CaptionTiming {
    static let limit = 86_400.0
    static let itemLimit = 20_000
    static func milliseconds(_ seconds: Double) -> Int {
        guard seconds.isFinite else { return 0 }
        return Int((min(limit, max(0, seconds)) * 1000).rounded())
    }
    static func snapped(_ seconds: Double) -> Double { Double(milliseconds(seconds)) / 1000 }
    static func display(_ seconds: Double, srt: Bool = false) -> String {
        let ms = milliseconds(seconds)
        let body = String(format: "%02d:%02d", ms / 60_000 % 60, ms / 1000 % 60)
        let hours = srt || ms >= 3_600_000 ? String(format: "%02d:", ms / 3_600_000) : ""
        return hours + body + (srt ? "," : ".") + String(format: "%03d", ms % 1000)
    }
}

struct SubtitleCue: Codable, Equatable, Identifiable {
    var id = UUID()
    var start = 0.0
    var end = 3.0
    var text: String

    static func validText(_ text: String) -> Bool {
        guard !text.isEmpty, text.utf8.count <= 4096, !text.utf8.contains(0), !text.utf8.contains(13) else { return false }
        // SRT 以空行分段。不能让导出后重新导入时把同一条字幕拆开。
        return text.split(separator: "\n", omittingEmptySubsequences: false).allSatisfy {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && CaptionSRT.range(String($0)) == nil
        }
    }
    var validTiming: Bool {
        (0...CaptionTiming.limit).contains(start) && (0...CaptionTiming.limit).contains(end)
        && end - start >= 0.001 - 1e-9
        && CaptionTiming.milliseconds(start) < CaptionTiming.milliseconds(end)
    }
    enum Edit { case move, start, end }
    func adjusted(_ edit: Edit, delta: Double) -> Self {
        guard delta.isFinite, delta != 0 else { return self }
        var result = self
        let first = CaptionTiming.milliseconds(start)
        let last = max(first + 1, CaptionTiming.milliseconds(end))
        let maximum = CaptionTiming.milliseconds(CaptionTiming.limit)
        let shift = Int((max(-CaptionTiming.limit, min(CaptionTiming.limit, delta)) * 1000).rounded())
        switch edit {
        case .move:
            let offset = min(maximum - last, max(-first, shift))
            result.start = Double(first + offset) / 1000
            result.end = Double(last + offset) / 1000
        case .start: result.start = Double(max(0, min(last - 1, first + shift))) / 1000
        case .end: result.end = Double(min(maximum, max(first + 1, last + shift))) / 1000
        }
        return result
    }
}

struct SubtitleStyle: Codable, Equatable {
    enum Position: String, Codable, CaseIterable {
        case top, center, bottom
        var title: String {
            switch self {
            case .top: return L("顶部", "Top")
            case .center: return L("居中", "Center")
            case .bottom: return L("底部", "Bottom")
            }
        }
    }
    var position: Position = .bottom
    var fontSize = 58.0
    var bold = true
    var color = "#FFFFFF"
    var background = "#000000"
    var backgroundOpacity = 0.68
    var margin = 48.0
    var valid: Bool {
        func hex(_ text: String) -> Bool {
            text.utf8.count == 7 && text.first == "#" && text.dropFirst().allSatisfy { $0.isASCII && $0.isHexDigit }
        }
        return hex(color) && hex(background) && (16...150).contains(fontSize)
            && (0...1).contains(backgroundOpacity) && (0...240).contains(margin)
    }
}

struct SubtitleTrack: Codable, Equatable {
    var items: [SubtitleCue] {
        didSet {
            if !zip(items, items.dropFirst()).allSatisfy({ $0.start <= $1.start }) {
                items.sort { $0.start < $1.start }
            }
            rebuildIndex()
        }
    }
    var style: SubtitleStyle
    var enabled: Bool
    /// 线段树只在编辑或加载后生成，不写入文稿。按各区间的最晚结束时间剪枝，
    /// 这样一条长字幕横跨许多短字幕时，定位到曲尾也无需逐条回看。
    private var latestEnd: [Double] = []
    var endTime: Double { latestEnd.first ?? 0 }

    init(items: [SubtitleCue] = [], style: SubtitleStyle = SubtitleStyle(), enabled: Bool = true) {
        self.items = items.sorted { $0.start < $1.start }
        self.style = style
        self.enabled = enabled
        rebuildIndex()
    }
    private enum CodingKeys: CodingKey { case items, style, enabled }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(items: try values.decode([SubtitleCue].self, forKey: .items),
                  style: try values.decodeIfPresent(SubtitleStyle.self, forKey: .style) ?? SubtitleStyle(),
                  enabled: try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? true)
    }
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.enabled == rhs.enabled && lhs.style == rhs.style && lhs.items == rhs.items
    }
    private mutating func rebuildIndex() {
        guard !items.isEmpty else { latestEnd = []; return }
        latestEnd = Array(repeating: 0, count: 4 * items.count)
        _ = index(0, items.count, 0)
    }
    private mutating func index(_ first: Int, _ last: Int, _ node: Int) -> Double {
        if last - first == 1 { latestEnd[node] = items[first].end }
        else {
            let mid = (first + last) / 2
            let left = index(first, mid, node * 2 + 1)
            let right = index(mid, last, node * 2 + 2)
            latestEnd[node] = max(left, right)
        }
        return latestEnd[node]
    }
    /// 左闭右开。相接的字幕在交界时刻只显示下一条，交叠的字幕按起点顺序叠排。
    func active(at time: Double) -> [SubtitleCue] {
        guard enabled, time.isFinite, time >= 0 else { return [] }
        return overlapping(from: time, to: time.nextUp)
    }
    /// 时间轴需要显示已静音的字幕，区间查询不受 enabled 影响。
    func overlapping(from start: Double, to end: Double) -> [SubtitleCue] {
        guard !items.isEmpty, start < end, start < endTime else { return [] }
        var visible: [SubtitleCue] = []
        func collect(_ first: Int, _ last: Int, _ node: Int) {
            guard latestEnd[node] > start, items[first].start < end else { return }
            if last - first == 1 { visible.append(items[first]); return }
            let mid = (first + last) / 2
            collect(first, mid, node * 2 + 1)
            collect(mid, last, node * 2 + 2)
        }
        collect(0, items.count, 0)
        return visible
    }
    func validate() throws {
        guard style.valid, items.count <= CaptionTiming.itemLimit else {
            throw StudioError.invalid(L("字幕样式无效或超过 20,000 条。", "Invalid subtitle style or more than 20,000 subtitles."))
        }
        for (index, item) in items.enumerated() {
            guard item.validTiming else {
                throw StudioError.invalid(L("第 \(index + 1) 条字幕起止时间无效。", "Invalid timing in subtitle \(index + 1)."))
            }
            guard SubtitleCue.validText(item.text) else {
                throw StudioError.invalid(L("第 \(index + 1) 条字幕不能有空行或时间码，且须在 4096 字节内。",
                                            "Subtitle \(index + 1) must have text, no blank lines or timing lines, and at most 4096 bytes."))
            }
        }
    }
}

struct StageCue: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case general, cast, props, lighting, sound, video
        var title: String {
            switch self {
            case .general: return L("通用", "General")
            case .cast: return L("演员", "Cast")
            case .props: return L("道具", "Props")
            case .lighting: return L("灯光", "Lighting")
            case .sound: return L("音响", "Sound")
            case .video: return L("画面", "Video")
            }
        }
    }
    var id = UUID()
    var time = 0.0
    var text: String
    var leadTime = 5.0
    var kind: Kind = .general
    var title: String { kind == .general ? text : "〔\(kind.title)〕\(text)" }
    static func validText(_ text: String) -> Bool {
        text.utf8.count <= 1024 && !text.utf8.contains(0) && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var valid: Bool {
        (0...CaptionTiming.limit).contains(time) && (0...3600).contains(leadTime) && Self.validText(text)
    }
}

/// 只用于操作员界面。当前一组保留到下一时刻，不发指令，也不维护单独的计时器。
struct StageCueStatus {
    let currentGroup: ArraySlice<StageCue>
    let nextGroup: ArraySlice<StageCue>
    let remaining: Double?
    var current: StageCue? { currentGroup.first }
    var next: StageCue? { nextGroup.first }
    var currentText: String? { currentGroup.isEmpty ? nil : currentGroup.map(\.title).joined(separator: " · ") }
    var nextText: String? { nextGroup.isEmpty ? nil : nextGroup.map(\.title).joined(separator: " · ") }
    var isWarning: Bool {
        guard let remaining else { return false }
        return nextGroup.contains { $0.leadTime > 0 && remaining <= $0.leadTime + 1e-9 }
    }
    init(_ sorted: [StageCue], at time: Double) {
        guard time.isFinite, !sorted.isEmpty else {
            currentGroup = []; nextGroup = []; remaining = nil
            return
        }
        let split = Self.boundary(sorted, time, inclusive: true)
        let start = split == 0 ? 0 : Self.boundary(sorted, sorted[split - 1].time, inclusive: false)
        let end = split == sorted.count ? split : Self.boundary(sorted, sorted[split].time, inclusive: true)
        currentGroup = sorted[start..<split]
        nextGroup = sorted[split..<end]
        remaining = nextGroup.first.map { max(0, $0.time - time) }
    }
    static func visible(_ sorted: [StageCue], in range: ClosedRange<Double>) -> ArraySlice<StageCue> {
        let first = boundary(sorted, range.lowerBound, inclusive: false)
        let last = boundary(sorted, range.upperBound, inclusive: true)
        return sorted[first..<last]
    }
    private static func boundary(_ sorted: [StageCue], _ limit: Double, inclusive: Bool) -> Int {
        var first = 0, last = sorted.count
        while first < last {
            let mid = (first + last) / 2
            let stamp = sorted[mid].time
            if stamp < limit || (inclusive && stamp == limit) { first = mid + 1 } else { last = mid }
        }
        return first
    }
}

extension StagePage {
    func stageCueStatus(at time: Double) -> StageCueStatus { StageCueStatus(stageCues ?? [], at: time) }

    func validateCaptionTracks(reserve: (UUID) throws -> Void) throws {
        if let track = subtitleTrack {
            try track.validate()
            for item in track.items { try reserve(item.id) }
        }
        guard let cues = stageCues else { return }
        guard cues.count <= CaptionTiming.itemLimit else {
            throw StudioError.invalid(L("舞台提示超过 20,000 条。", "More than 20,000 stage cues."))
        }
        var previous = 0.0
        for (index, cue) in cues.enumerated() {
            try reserve(cue.id)
            guard cue.valid, cue.time >= previous else {
                throw StudioError.invalid(L("第 \(index + 1) 条舞台提示的时间、顺序或文字无效。",
                                            "Invalid time, order or text in stage cue \(index + 1)."))
            }
            previous = cue.time
        }
    }

    mutating func copyCaptionTracks(standalone: Bool) {
        if standalone { subtitleTrack = nil; stageCues = nil; return }
        if let items = subtitleTrack?.items {
            subtitleTrack?.items = items.map { var copy = $0; copy.id = UUID(); return copy }
        }
        stageCues = stageCues?.map { var copy = $0; copy.id = UUID(); return copy }
    }
}

/// 纯文本 SRT。先解析、校验整份输入，成功后由面板一次替换或合并，错误不会清空草稿。
enum CaptionSRT {
    static let byteLimit = 8 * 1024 * 1024

    private static func stamp(_ input: String) -> Double? {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        guard (10...12).contains(trimmed.utf8.count) else { return nil }
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 2, parts[1].count == 2 else { return nil }
        let tail = parts[2].split(omittingEmptySubsequences: false, whereSeparator: { $0 == "," || $0 == "." })
        guard tail.count == 2, tail[0].count == 2, (1...3).contains(tail[1].count),
              [parts[0], parts[1], tail[0], tail[1]].allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let hours = Int(parts[0]), let minutes = Int(parts[1]), minutes < 60,
              let seconds = Int(tail[0]), seconds < 60, let fraction = Int(tail[1]) else { return nil }
        let ms = fraction * [0, 100, 10, 1][tail[1].count]
        let total = Double(((hours * 60 + minutes) * 60 + seconds) * 1000 + ms) / 1000
        return total <= CaptionTiming.limit ? total : nil
    }
    fileprivate static func range(_ input: String) -> (start: Double, end: Double)? {
        guard input.contains("-->") else { return nil }
        let parts = input.components(separatedBy: "-->")
        guard parts.count == 2, let start = stamp(parts[0]), let end = stamp(parts[1]) else { return nil }
        return (start, end)
    }
    static func read(_ url: URL) throws -> [SubtitleCue] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try parse(handle.read(upToCount: byteLimit + 1) ?? Data())
    }
    static func parse(_ data: Data) throws -> [SubtitleCue] {
        guard data.count <= byteLimit else {
            throw StudioError.invalid(L("SRT 文件超过 8 MB，请分成多个页面。", "SRT files are limited to 8 MB. Split the file across slides."))
        }
        let utf16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        guard var input = String(data: data, encoding: utf16 ? .utf16 : .utf8), !input.utf8.contains(0) else {
            throw StudioError.invalid(L("无法读取字幕编码。请使用 UTF-8 或带 BOM 的 UTF-16。", "Save subtitles as UTF-8 or UTF-16 with a byte order mark."))
        }
        if input.first == "\u{FEFF}" { input.removeFirst() }
        input = input.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = input.split(separator: "\n", omittingEmptySubsequences: false)
        func clean(_ i: Int) -> String { lines[i].trimmingCharacters(in: .whitespaces) }
        func issue(_ index: Int, _ reason: String) -> StudioError {
            .invalid(L("SRT 第 \(index + 1) 行 · \(reason)", "SRT line \(index + 1) · \(reason)"))
        }
        var i = 0, items: [SubtitleCue] = []
        while i < lines.count {
            if clean(i).isEmpty { i += 1; continue }
            if clean(i).utf8.allSatisfy({ (48...57).contains($0) }) { i += 1 }
            guard i < lines.count, let timing = range(clean(i)) else {
                throw issue(min(i, lines.count - 1), L("请检查时间码，格式为 00:00:01,000 --> 00:00:03,000。",
                                                         "Use a timing line like 00:00:01,000 --> 00:00:03,000."))
            }
            guard timing.end > timing.start else {
                throw issue(i, L("结束时间须晚于开始时间。", "End time must be later than start time."))
            }
            i += 1
            let first = i
            while i < lines.count, !clean(i).isEmpty {
                if range(clean(i)) != nil {
                    throw issue(i, L("请用空行分隔相邻字幕。", "Separate subtitles with a blank line."))
                }
                i += 1
            }
            let text = lines[first..<i].joined(separator: "\n")
            guard SubtitleCue.validText(text) else {
                throw issue(first, L("请填写字幕文字，每条最多 4096 字节。", "Enter subtitle text of up to 4096 bytes."))
            }
            guard items.count < CaptionTiming.itemLimit else {
                throw issue(first, L("每页最多 20,000 条字幕。", "A slide can contain up to 20,000 subtitles."))
            }
            items.append(SubtitleCue(start: timing.start, end: timing.end, text: text))
        }
        guard !items.isEmpty else { throw StudioError.invalid(L("文件中没有字幕。", "The file has no subtitles.")) }
        return items.sorted { $0.start < $1.start }
    }
    static func export(_ track: SubtitleTrack) throws -> Data {
        try track.validate()
        guard !track.items.isEmpty else { throw StudioError.invalid(L("没有可导出的字幕。", "There are no subtitles to export.")) }
        var result = Data()
        for (i, item) in track.items.enumerated() {
            let timing = CaptionTiming.display(item.start, srt: true) + " --> " + CaptionTiming.display(item.end, srt: true)
            let block = "\(i + 1)\n\(timing)\n\(item.text)\n\n"
            result.append(contentsOf: block.utf8)
        }
        return result
    }
}
