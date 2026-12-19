import Foundation
import AppKit

/// 可选的实时软件联排，始终把应用音频总线置零。不开窗，不接管显示器或系统音量。
@MainActor enum MutedDressCheck {
    static func run(folder:URL, english:Bool = false) throws {
        let fm=FileManager.default
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        let editor=try EditorStore.example(english:english)
        let url=folder.appendingPathComponent("移机样本-\(UUID().uuidString).stageshow")
        defer {try? fm.removeItem(at:url)}
        try editor.save(to:url)
        try editor.open(url)
        guard let game=editor.project.pages[3].game else {throw StudioError.invalid("找不到第 4 页游戏")}
        let config=try game.settings.read(RhythmConfig.self)
        let engine=try RhythmEngine(config:config,duration:101)
        let map=engine.tempoMap
        engine.press(player:0,at:map.firstBeat)
        guard let formal=engine.snapshot.formalStart else {throw StudioError.invalid("未能得到正式拍位")}
        let formalBeat=map.beat(atTime:formal)
        let route=AudioDeviceProfile.read()
        print("实时静音联排 | \(ProcessInfo.processInfo.operatingSystemVersionString) | \(route?.name ?? "未识别音频输出") | \(route?.formatDescription ?? "")")
        for pass in 1...2 {
            var events=[(time:Double,player:Int)]()
            for (p,lane) in engine.snapshot.players.enumerated() {
                for note in lane.targets where note.requiresAttack {
                    if pass==2, p==1, abs(note.beat-formalBeat-89)<1e-7 {continue}
                    events.append((note.time,p))
                }
            }
            events.sort { $0.time == $1.time ? $0.player<$1.player:$0.time<$1.time }
            let show=try ShowPlayer(project:editor.project,assets:editor.assets,start:editor.project.pages[0].id,
                                    mode:.show,initialVolume:0)
            defer {show.stop()}
            let bitmap=StageRenderer.makeBitmap(size:CGSize(width:1920,height:1080))
            var composed=0,drawTime=0.0,peak=0.0,clips=0
            var durations = Array(repeating:[Double](),count:5)
            var gaps = Array(repeating:PerformanceLog.Intervals(),count:5)
            var firstGaps = Array(repeating:0.0,count:5)
            var previousCallback:Double?
            var lastRaster = -Double.infinity
            var pageVisits=[Int](), firing=false,trigger=0
            var lastOutcome:Double?
            let start=ProcessInfo.processInfo.systemUptime
            show.record("验证模式","真实时钟，音频总线为零，脚本输入，1920×1080 离屏输出")
            show.onFrame={frame in
                autoreleasepool {
                    let now=ProcessInfo.processInfo.systemUptime
                    let index=show.index
                    // 主放映日志按页重置采样。另记跨页最后一次到第一次回调的完整间隔。
                    if let previousCallback, index>0, firstGaps[index]==0 {
                        firstGaps[index]=(now-previousCallback)*1000
                    }
                    previousCallback=now
                    gaps[index].mark(now)
                    // 不等待显示器垂直同步。以 30 帧为目标采样 CPU 合成，独立于放映时钟。
                    if now-lastRaster>=1.0/30.0-0.002 {
                        lastRaster=now
                        StageRenderer.render(frame,into:bitmap,stretch:true)
                        let duration=ProcessInfo.processInfo.systemUptime-now
                        durations[index].append(duration)
                        drawTime+=duration;peak=max(peak,duration);composed+=1
                        if frame.page.layers.contains(where:{$0.kind == .video}) {clips+=1}
                    }
                }
            }
            while ProcessInfo.processInfo.systemUptime-start<105 {
                RunLoop.main.run(until:Date(timeIntervalSinceNow:0.002))
                if let warning=show.warmupWarning {throw StudioError.invalid(warning)}
                if let error=show.error {throw StudioError.invalid(error)}
                guard show.volume==0, (show.musicStatus?.gain ?? 0)==0 else {show.stop();throw StudioError.invalid("未保持静音")}
                if pageVisits.last != show.index {
                    pageVisits.append(show.index)
                    print("第 \(pass) 遍 · 进入 \(show.index+1) · \(show.page.name) · 音轨秒数 \(show.musicTime ?? 0)")
                    fflush(stdout)
                }
                if show.index==0 && show.time>=6.0 {show.next()}
                else if show.index==2 && show.time>=1.0 {show.next()}
                else if show.index==3,show.canReceive,let source=show.musicTime {
                    if !firing,source>=map.firstBeat {
                        show.press(player:0,hostTime:ProcessInfo.processInfo.systemUptime)
                        firing=true
                    }
                    if firing {
                        let now=ProcessInfo.processInfo.systemUptime
                        while trigger<events.count && events[trigger].time<=source {
                            let item=events[trigger]
                            // 还原事件原始接收时间，主循环合成时输入可以先到达。
                            show.press(player:item.player,hostTime:now-max(0,source-item.time));trigger+=1
                        }
                    }
                }
                if show.index==3,let result=show.flow.outcome {
                    guard result.result == .success else {throw StudioError.invalid("结果不应失败")}
                    if lastOutcome==nil {lastOutcome=show.time}
                    if show.time-(lastOutcome ?? show.time)>=1 {show.next()}
                }
                if show.index==4 && show.time>=2 {break}
            }
            show.stop()
            for index in durations.indices where !durations[index].isEmpty {
                let sorted=durations[index].sorted()
                let p95=sorted[Int(ceil(Double(sorted.count)*0.95))-1]*1000
                let p50=sorted[sorted.count/2]*1000
                if index>0 { print(String(format:"第 %d → %d 页 · 跨页回调间隔 %.2f ms",index,index+1,firstGaps[index])) }
                print(String(format:"第 %d 页 · 合成 P50 %.2f, P95 %.2f ms",index+1,p50,p95)+" · 刷新 "+gaps[index].summary)
            }
            guard let log=show.log else {throw StudioError.invalid("缺少放映记录")}
            let target=folder.appendingPathComponent("第\(pass)遍.csv")
            try log.csv().write(to:target,options:.atomic)
            let hit=log.rows.filter{$0.category=="游戏事件" && $0.note.contains("拍掌命中")}.count
            let misses=log.rows.filter{$0.category=="游戏事件" && $0.note.contains("漏拍")}.count
            let startCount=log.rows.filter{$0.category=="游戏事件" && $0.note.contains("开局")}.count
            let settlements=log.rows.filter{$0.category=="游戏结果"}.count
            print("第 \(pass) 遍 · 送入 \(trigger) 个正式拍掌，命中 \(hit)，漏拍 \(misses)，启动 \(startCount)，结算 \(settlements)；\(log.intervals.summary)")
            print(String(format:"CPU 离屏合成 %d 帧（视频页 %d），均值 %.3f ms，最大 %.3f ms，整遍 %.3f 秒",
                         composed,clips,drawTime*1000/Double(max(1,composed)),peak*1000,ProcessInfo.processInfo.systemUptime-start))
            fflush(stdout)
            try expect(pageVisits==[0,1,2,3,4] && lastOutcome != nil && clips>100,"五页连续放映与视频自动推进")
            try expect(trigger==events.count && hit==trigger && misses==pass-1 && settlements==1 && startCount==1,
                       "输入无漏重报、第二遍指定 B 漏拍、每遍只结算一次")
            try expect(log.rejected==0 && log.accepted==trigger+1 && log.skipped==0,"放映记录和实际判定对账")
        }
    }
}
