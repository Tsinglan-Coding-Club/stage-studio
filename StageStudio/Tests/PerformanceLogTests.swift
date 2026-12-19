import Foundation

@MainActor func runPerformanceLogTests() throws {
    let editor=try EditorStore.example()
    var now=100.0
    let p=editor.project.pages[3]
    let transport=SilentTransport(clock:{now})
    let player=try ShowPlayer(project:editor.project,assets:editor.assets,start:p.id,mode:.show,
                              silent:true,automated:false,factory:{transport},clock:{now})
    editor.player=player
    guard let log=player.log else{throw StudioError.invalid("未开始放映记录")}
    player.logRoute("本机预览",output:true)
    player.logRoute("本机预览",output:true)
    player.logRoute("断线保护",output:true)
    try expect(log.rows.filter{$0.category=="观众输出"}.count==2,"只记录发生过的输出变化")
    now+=0.4
    player.press(player:0,hostTime:now)
    now+=0.04
    player.tick()
    now+=0.016
    player.tick()
    player.press(player:1,hostTime:now-0.05)
    try expect(log.accepted==1 && log.rejected==1,"经过输入闸门与过期事件分开记录")
    try expect(log.rows.contains{$0.category=="游戏事件"},"放映记录含真实运行信号")
    player.toggleBlackout();player.toggleBackup()
    player.toggleManual();player.togglePause()
    now+=250
    player.tick()
    player.togglePause()
    now+=0.05;player.tick()
    now+=0.016;player.tick()
    try expect(log.intervals.count==2 && log.intervals.percentile(0.95)==16,"软件刷新间隔剔除暂停")
    player.next()
    now+=1;player.tick()
    try expect(log.intervals.maximum<17,"不将切页计入连续时钟的间隔")
    editor.endPlayback()
    try expect(log.finished && editor.lastPerformance === log,"结束后只留一次场次记录")
    try expect(log.rows.filter{$0.category=="进入页面"}.map(\.page)==[3,4],"记录稳定的放映顺序")
    let before=log.csv()
    player.record("迟到的记录")
    try expect(log.csv()==before,"停止时冻结报表")
    let csv=String(decoding:before,as:UTF8.self)
    for key in ["时间","放映时钟更新间隔","紧急遮幕","手动接管","暂停","继续","使用备用画面","结束放映","实测"] {
        try expect(csv.contains(key),"导出包含"+key)
    }
    let trial=try ShowPlayer(project:editor.project,assets:editor.assets,start:p.id,mode:.page,silent:true,automated:false)
    editor.player=trial;editor.endPlayback()
    try expect(trial.log==nil && editor.lastPerformance===log,"试玩不会覆盖上一次放映")
    var dangerous=editor.project;dangerous.title=" =1+2,\"换行\"\n中文"
    let bounded=PerformanceLog(project:dangerous,silent:true,start:0,capacity:2)
    bounded.record("记录",detail:"@B",at:0,page:0,time:0)
    bounded.record("重复",at:1,page:0,time:1)
    bounded.finish(at:2,page:0,time:2)
    let report=String(decoding:bounded.csv(),as:UTF8.self)
    try expect(bounded.rows.count==2 && bounded.skipped==1 && report.contains("省略 1 条"),"放映明细有上限并显示省略量")
    try expect(report.contains("\"' =1+2,\"\"换行\"\"\n中文\"") && report.contains("\"'@B\""),"安全处理公式前缀、引号及换行")
    var stats=PerformanceLog.Intervals()
    try expect(stats.percentile(0.5)==nil,"没有样本不会伪造百分位")
    stats.mark(0)
    for tick in 1...100 {stats.mark(Double(tick)*0.017)}
    stats.mark(2.0)
    try expect(stats.over50==1 && stats.percentile(0.95)==17 && stats.percentile(1)==300,"统计 P95 和异常间隔")
}
