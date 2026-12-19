import AppKit
import Foundation
import UniformTypeIdentifiers

/// 仅驻留在本机内存。播放线程记录事件与单调时间，不进行文件写入或音频设备查询。
final class PerformanceLog {
    struct Row {
        let offset: Double
        let page: Int
        let pageTime: Double
        let category: String
        let note: String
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
    }
    let title: String
    let silent: Bool
    private let start: Double
    private let startDate = Date()
    private let capacity: Int
    private(set) var rows: [Row]=[]
    private(set) var skipped=0
    private(set) var finished=false
    private(set) var intervals=Intervals()
    private(set) var accepted=0
    private(set) var rejected=0
    private var lastRouting = ""
    private var lastDevices = ""
    private let pageTitles:[String]
    init(project:StageProject,silent:Bool,start:Double,capacity:Int=60000) {
        self.start=start
        self.title=project.title
        self.silent=silent
        self.pageTitles=project.pages.map(\.name)
        self.capacity=max(1,capacity)
    }
    func record(_ category:String,detail:String="",at host:Double,page:Int,time:Double) {
        guard !finished, host.isFinite, time.isFinite else {return}
        if rows.count>=capacity {skipped+=1;return}
        rows.append(Row(offset:max(0,host-start),page:page,pageTime:time,category:category,note:detail))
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
        header("系统",ProcessInfo.processInfo.operatingSystemVersionString)
        header("声音模式",silent ? "静音模拟":"启用媒体输出")
        header("放映时钟更新间隔",intervals.summary)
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
