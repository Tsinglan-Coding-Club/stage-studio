import AppKit
import Foundation
import UniformTypeIdentifiers

struct RhythmJudgmentSample: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var page: Int
    var pageTime: Double
    var bar: Int?
    var trackBar: Int? = nil
    var player: Int
    var kind: String
    var errorMS: Double?
    var hostOffset: Double
}

/// 仅驻留在本机内存。播放线程记录事件与单调时间，不进行文件写入或音频设备查询。
final class PerformanceLog: Identifiable {
    struct Row: Codable, Equatable {
        let offset: Double
        let page: Int
        let pageTime: Double
        let category: String
        let note: String
    }
    struct ArchivedIntervals: Codable, Equatable {
        var count: Int
        var over50: Int
        var maximum: Double
        var p50: Int?
        var p95: Int?
        var summary: String
    }
    struct Intervals {
        // 毫秒级分桶统计，避免在长场次中保留所有刷新时间。
        private var bins = Array(repeating:0,count:2001)
        private var previous: Double?
        private(set) var count=0
        private(set) var over50=0
        private(set) var maximum=0.0
        mutating func mark(_ seconds: Double) {
            guard seconds.isFinite else {return}
            defer { previous=seconds }
            guard let last=previous,seconds>last else {return}
            let ms=(seconds-last)*1000
            guard ms.isFinite else{return}
            count+=1
            bins[Int(min(2000,ms.rounded()))]+=1
            if ms>50+0.000001 {over50+=1}
            maximum=max(ms,maximum)
        }
        mutating func resetAnchor() {previous=nil}
        func percentile(_ p:Double) -> Int? {
            guard count>0,p.isFinite,(0...1).contains(p) else{return nil}
            let n=max(1,Int(ceil(Double(count)*p)))
            var total=0
            for (ms,value) in bins.enumerated() {total+=value;if total>=n{return ms}}
            return nil
        }
        var summary: String {
            guard let median=percentile(0.5), let p95=percentile(0.95) else {return "没有足够的连续时钟样本"}
            func value(_ n:Int)->String {n==2000 ? "≥2000":String(n)}
            return "\(count) 个间隔，P50 \(value(median)) ms，P95 \(value(p95)) ms，最长 \(String(format:"%.2f",maximum)) ms，超过 50 ms 共 \(over50) 次"
        }
        var archived: ArchivedIntervals {
            ArchivedIntervals(count: count, over50: over50, maximum: maximum,
                              p50: percentile(0.5), p95: percentile(0.95), summary: summary)
        }
    }
    private struct PageTimingHint {
        let map: RhythmTempoMap
        let beatsPerBar: Int
        func estimateBar(at pageTime: Double) -> Int? {
            guard pageTime.isFinite else { return nil }
            let beat = map.beat(atTime: pageTime)
            guard beat >= 0 else { return nil }
            return 1 + Int(floor((beat + 1e-8) / Double(beatsPerBar)))
        }
    }
    struct ArchiveRecord: Codable, Equatable {
        var id: UUID
        var title: String
        var silent: Bool
        var startDate: Date
        var pageTitles: [String]
        var pageIDs: [UUID]? = nil
        var rows: [Row]
        var judgments: [RhythmJudgmentSample]
        var skipped: Int
        var accepted: Int
        var rejected: Int
        var intervals: ArchivedIntervals
        var systemVersion: String
    }

    let id: UUID
    let title: String
    let silent: Bool
    let startDate: Date
    private let start: Double
    private let capacity: Int
    private(set) var rows: [Row] = []
    private(set) var judgments: [RhythmJudgmentSample] = []
    private(set) var skipped = 0
    private(set) var finished = false
    private(set) var intervals = Intervals()
    private(set) var archivedIntervals: ArchivedIntervals?
    private(set) var accepted = 0
    private(set) var rejected = 0
    private(set) var isArchivedCopy = false
    private var lastRouting = ""
    private var lastDevices = ""
    let pageTitles: [String]
    let pageIDs: [UUID]?
    private let pageHints: [Int: PageTimingHint]
    private let systemVersion: String

    var effectiveIntervals: ArchivedIntervals { archivedIntervals ?? intervals.archived }

    init(project:StageProject,silent:Bool,start:Double,capacity:Int=60000) {
        self.id = UUID()
        self.start = start
        self.title = project.title
        self.silent = silent
        self.startDate = Date()
        self.pageTitles = project.pages.map(\.name)
        self.pageIDs = project.pages.map(\.id)
        self.capacity = max(1, capacity)
        self.systemVersion = ProcessInfo.processInfo.operatingSystemVersionString
        var hints: [Int: PageTimingHint] = [:]
        for (idx, page) in project.pages.enumerated() {
            if let game = page.game, let cfg = try? game.settings.read(RhythmConfig.self),
               let map = try? RhythmTempoMap(bpm: cfg.bpm, firstBeat: cfg.firstBeat + cfg.offsetMS / 1000, points: cfg.tempoPoints) {
                hints[idx] = PageTimingHint(map: map, beatsPerBar: max(1, cfg.beatsPerBar))
            }
        }
        self.pageHints = hints
    }

    fileprivate init(archived record: ArchiveRecord) {
        self.id = record.id
        self.title = record.title
        self.silent = record.silent
        self.startDate = record.startDate
        self.start = 0
        self.capacity = max(1, record.rows.count)
        self.rows = record.rows
        // 早期归档只有按原曲时间推算的 bar，没有页面 ID 和正式段起点。
        self.judgments = record.pageIDs == nil ? record.judgments.map { sample in
            var legacy = sample
            legacy.trackBar = legacy.trackBar ?? legacy.bar
            legacy.bar = nil
            return legacy
        } : record.judgments
        self.skipped = record.skipped
        self.finished = true
        self.archivedIntervals = record.intervals
        self.accepted = record.accepted
        self.rejected = record.rejected
        self.isArchivedCopy = true
        self.pageTitles = record.pageTitles
        self.pageIDs = record.pageIDs
        self.pageHints = [:]
        self.systemVersion = record.systemVersion
    }

    fileprivate func makeArchiveRecord() -> ArchiveRecord {
        ArchiveRecord(id: id, title: title, silent: silent, startDate: startDate,
                      pageTitles: pageTitles, pageIDs: pageIDs, rows: rows, judgments: judgments,
                      skipped: skipped, accepted: accepted, rejected: rejected,
                      intervals: effectiveIntervals, systemVersion: systemVersion)
    }

    func currentPageIndex(for recordedIndex: Int, in project: StageProject) -> Int? {
        if let pageIDs {
            guard pageIDs.indices.contains(recordedIndex) else { return nil }
            return project.pages.firstIndex { $0.id == pageIDs[recordedIndex] }
        }
        // 旧归档没有稳定 ID，不猜测改序后的页面。
        return nil
    }

    func recordJudgment(player: Int, kind: String, errorMS: Double?, bar: Int?,
                        at host: Double, page: Int, time: Double) {
        guard !finished, host.isFinite, time.isFinite else { return }
        if judgments.count >= capacity { return }
        let resolvedBar = bar.flatMap { $0 > 0 ? $0 : nil }
        judgments.append(RhythmJudgmentSample(page: page, pageTime: time, bar: resolvedBar,
                                              trackBar: pageHints[page]?.estimateBar(at: time),
                                              player: max(0, min(2, player)), kind: kind,
                                              errorMS: errorMS, hostOffset: max(0, host - start)))
    }

    func record(_ category:String,detail:String="",at host:Double,page:Int,time:Double, parseLegacyJudgment: Bool = true) {
        guard !finished, host.isFinite, time.isFinite else {return}
        if parseLegacyJudgment, category == "游戏事件", judgments.count < capacity,
           let parsed = Self.parseJudgment(detail: detail) {
            recordJudgment(player: parsed.player, kind: parsed.kind, errorMS: parsed.errorMS,
                           bar: nil, at: host, page: page, time: time)
        }
        if rows.count>=capacity {skipped+=1;return}
        rows.append(Row(offset:max(0,host-start),page:page,pageTime:time,category:category,note:detail))
    }

    private static func parseJudgment(detail: String) -> (player: Int, kind: String, errorMS: Double?)? {
        let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var player = 0
        var body = trimmed
        for (idx, prefix) in ["A  ", "B  ", "C  "].enumerated() {
            if trimmed.hasPrefix(prefix) {
                player = idx
                body = String(trimmed.dropFirst(prefix.count))
                break
            }
        }
        let kind: String
        var rest = ""
        if body.hasPrefix("拍掌命中") { kind = "hit"; rest = String(body.dropFirst("拍掌命中".count)) }
        else if body.hasPrefix("漏拍") { kind = "miss"; rest = String(body.dropFirst("漏拍".count)) }
        else if body.hasPrefix("错拍或多拍") { kind = "extra"; rest = String(body.dropFirst("错拍或多拍".count)) }
        else { return nil }
        let cleaned = rest.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "ms", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let errorMS = cleaned.isEmpty ? nil : Double(cleaned)
        return (player, kind, errorMS?.isFinite == true ? errorMS : nil)
    }

    func sample(at now: Double) { if !finished { intervals.mark(now) } }
    func resetInterval() { intervals.resetAnchor() }
    func input(accepted:Bool) {if !finished {if accepted {self.accepted+=1} else {rejected+=1}}}
    func change(_ value:String,routing:Bool,at host:Double,page:Int,time:Double) {
        if routing {
            guard lastRouting != value else {return};lastRouting=value
        } else {
            guard lastDevices != value else {return};lastDevices=value
        }
        record(routing ? "观众输出":"输入设备",detail:value,at:host,page:page,time:time)
    }
    func finish(at host:Double,page:Int,time:Double) {
        guard !finished else{return}
        record("结束放映",at:host,page:page,time:time)
        finished=true
    }
    func csv() -> Data {
        // CSV 的非数值字段只作为文本导出，防止页面名被表格软件当作公式。
        func text(_ value:String) -> String {
            let lead = value.trimmingCharacters(in:.whitespacesAndNewlines).first
            let safe = (lead.map { "=+-@".contains($0) } ?? false) ? "'" + value:value
            return "\"" + safe.replacingOccurrences(of:"\"",with:"\"\"") + "\""
        }
        func seconds(_ value:Double) -> String {String(format:"%.6f",locale:Locale(identifier:"en_US_POSIX"),value)}
        var lines = ["场次秒数,页码,页面,页面秒数,类别,内容"]
        func header(_ name:String,_ value:String) { lines.append(",,,,"+text(name)+","+text(value)) }
        header("演出",title)
        header("开始时间",ISO8601DateFormatter().string(from:startDate))
        header("系统",systemVersion)
        header("声音模式",silent ? "静音模拟":"启用媒体输出")
        header("放映时钟更新间隔",effectiveIntervals.summary)
        header("输入队列","已接收 \(accepted) 次，已拒绝过期或重复输入 \(rejected) 次")
        header("测量范围","时钟间隔不含暂停和切页间隔。硬件掉帧、音频欠载、输入漏重报、按键至声卡、耳位及屏幕延迟须另行实测。")
        if skipped>0 {header("超出容量","保留前 \(capacity) 条，省略 \(skipped) 条明细。汇总仍包含全场统计。")}
        for row in rows {
            let title = pageTitles.indices.contains(row.page) ? pageTitles[row.page]:""
            lines.append([seconds(row.offset),String(row.page+1),text(title),seconds(row.pageTime),text(row.category),text(row.note)].joined(separator:","))
        }
        return Data(("\u{FEFF}"+lines.joined(separator:"\r\n")+"\r\n").utf8)
    }
}

/// 将最近的演出／排练日志自动归档到 Application Support/Stage Studio/放映记录。
enum ShowLogArchive {
    static var defaultDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return StudioProduct.Folder.logs.url(in: support)
    }

    static func save(_ log: PerformanceLog) {
        save(log, in: defaultDirectory)
    }

    static func save(_ log: PerformanceLog, in directory: URL, limit: Int = 30) {
        guard !log.isArchivedCopy else { return }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withDashSeparatorInDate, .withColonSeparatorInTime]
            let stamp = formatter.string(from: log.startDate).replacingOccurrences(of: ":", with: "-")
            let filename = "\(stamp)-\(log.id.uuidString).json"
            let url = directory.appendingPathComponent(filename)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(log.makeArchiveRecord())
            try data.write(to: url, options: .atomic)
            clearOldIfNeeded(in: directory, limit: limit)
        } catch {
            // 归档失败不影响演出退出流程。
        }
    }

    static func loadHistory() -> [PerformanceLog] {
        loadHistory(in: defaultDirectory)
    }

    static func loadHistory(in directory: URL) -> [PerformanceLog] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey],
                                                     options: [.skipsHiddenFiles]) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let records = urls.filter { $0.pathExtension.lowercased() == "json" }.compactMap { url -> PerformanceLog.ArchiveRecord? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? decoder.decode(PerformanceLog.ArchiveRecord.self, from: data)
        }
        return records.sorted { $0.startDate > $1.startDate }.map { PerformanceLog(archived: $0) }
    }

    static func clearOldIfNeeded(limit: Int = 30) {
        clearOldIfNeeded(in: defaultDirectory, limit: limit)
    }

    static func clearOldIfNeeded(in directory: URL, limit: Int = 30) {
        guard limit >= 0 else { return }
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey],
                                                     options: [.skipsHiddenFiles]) else { return }
        let jsonFiles = urls.filter { $0.pathExtension.lowercased() == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        guard jsonFiles.count > limit else { return }
        for old in jsonFiles.dropFirst(limit) {
            try? fm.removeItem(at: old)
        }
    }
}

extension EditorStore {
    func exportLastPerformance() {
        guard player == nil,let report=lastPerformance else{return}
        let panel=NSSavePanel()
        panel.title=L("导出上次放映记录", "Export Last Show Log")
        panel.allowedContentTypes=[.commaSeparatedText]
        panel.nameFieldStringValue=report.title.replacingOccurrences(of:"/",with:"／")+" · 放映记录.csv"
        panel.message=L("导出上一次排练或演出的流程、输入、结果与软件计时。", "Export slide changes, inputs, outcomes and software timing from the last rehearsal or show.")
        guard panel.runModal() == .OK, let url=panel.url else{return}
        self.report {
            try report.csv().write(to:url,options:.atomic)
            info=L("已导出上次放映记录", "Last show log exported")
        }
    }
    func logInputRoute() {
        guard let player, player.log != nil,let hub else{return}
        let detail=hub.assignments.players.enumerated().map { i,slot in
            let label=["A","B","C"][i]
            let value = slot.keyboard ? "键盘" : slot.deviceID==nil ? "手柄断开" : "手柄"
            return label+" "+value
        }.joined(separator:" / ")
        player.logRoute(detail,output:false)
    }
}
