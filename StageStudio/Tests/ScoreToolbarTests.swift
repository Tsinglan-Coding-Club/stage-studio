import AppKit
import SwiftUI

@MainActor func runScoreToolbarTests() throws {
    for (key,value) in [("1",64),("2",32),("3",16),("4",8),("5",4),("6",2),("7",1)] {
        try expect(ScoreInputShortcut.denominator(key)==value,"谱面快捷键 \(key) 对应 1/\(value)")
    }
    try expect(ScoreInputShortcut.denominator("0")==nil && ScoreInputShortcut.denominator("x")==nil,"休止键不会冒充时值")
    try expect(ScoreInputShortcut.pitch("A")==69 && ScoreInputShortcut.pitch("c")==60,"大小写音名输入")
    try expect(ScoreDurationPalette.values == [1,2,4,8,16,32,64],"全部已有时值直接可见")
    try expect(ScoreInputSnap.beat(0.13,meter:4,denominator:4,dots:0)==0.25,"粗时值保留原十六分吸附")
    try expect(ScoreInputSnap.beat(0.125,meter:4,denominator:32,dots:0)==0.125,"三十二分音符可点击细分")
    try expect(ScoreInputSnap.beat(0.0625,meter:4,denominator:64,dots:0)==0.0625,"六十四分音符可点击细分")
    for denominator in ScoreDurationPalette.values {for dots in 0...3 {
        let length=RhythmNote(denominator:denominator,dots:dots).beats
        if length<4 {try expect(ScoreInputSnap.beat(length,meter:4,denominator:denominator,dots:dots)==length,"附点输入可以点击下一起音")}
        let end=ScoreInputSnap.beat(4,meter:4,denominator:denominator,dots:dots)
        let step=ScoreInputSnap.ticks(denominator:denominator,dots:dots)
        try expect(end<4 && Int((end*128).rounded())%step==0,"末端夹值仍落在所选细分网格")
    }}
    try expect(ScoreInputSnap.beat(4,meter:4,denominator:4,dots:0)==3.75,"粗网格末端不错误落在最后六十四分拍位")
    try expect(ScoreInputSnap.beat(-2,meter:4,denominator:64,dots:3)==0,"谱面左边界吸附")
    var recoveryState=ScoreRecoveryRehearsal()
    let recoveryBase=RhythmConfig()
    let validRange=RhythmRehearsalConfig(startBeat:RhythmFraction(numerator:4),endBeat:RhythmFraction(numerator:12),repeatCount:3)
    let validBackup=recoveryState.applying(to:recoveryBase,dirty:true,candidate:validRange)
    let invalidBackup=recoveryState.applying(to:recoveryBase,dirty:true,candidate:nil)
    try expect(validBackup.rehearsal==validRange && invalidBackup==validBackup,"有效A/B后输入非法区间不会清掉上次备份")
    var changedBase=recoveryBase;changedBase.bpm=147
    let mergedBackup=recoveryState.applying(to:changedBase,dirty:true,candidate:nil)
    try expect(mergedBackup.bpm==147 && mergedBackup.rehearsal==validRange,"非法区间保留最后有效排练设置并合并其他改动")
    try expect(recoveryState.applying(to:recoveryBase,dirty:false,candidate:nil)==recoveryBase,"主动还原基线允许恢复原稿")
    let original=[(0..<4).map{RhythmNote(midiPitch:60+$0)}]
    let replaced=try ScoreOverwrite.write(original,bar:0,beat:1,note:RhythmNote(denominator:8,midiPitch:72),meter:4)
    try expect(replaced.bars[0].reduce(0){$0+$1.beats}==4,"满小节覆盖保持拍数")
    try expect(replaced.bars[0].map(\.midiPitch)==[60,72,60,62,63] && replaced.bars[0][2].isRest,"短音覆盖后余拍休止，下游音不移动")
    try expect(replaced.bar==0 && replaced.beat==1.5,"输入光标按实际时值推进")
    let long=try ScoreOverwrite.write(original,bar:0,beat:1,note:RhythmNote(denominator:2,midiPitch:74),meter:4)
    try expect(long.bars[0].count==3 && long.bars[0][2].midiPitch==63,"长音覆盖同区间并保留后续拍位")
    let across=try ScoreOverwrite.write(original,bar:0,beat:3,note:RhythmNote(denominator:2,midiPitch:75),meter:4)
    try expect(across.bars.count==2 && across.bars[0].last?.tieToNext==true && across.bars[1][0].midiPitch==75,"跨小节长音拆分延音并创建完整下一小节")
    try expect(across.bars.allSatisfy{abs($0.reduce(0){$0+$1.beats}-4)<1e-9},"跨小节写入不超拍")
    let continued=try ScoreOverwrite.write(across.bars,bar:across.bar,beat:across.beat,note:RhythmNote(denominator:8),meter:4)
    try expect(continued.beat==1.5,"连续输入使用上次写入光标")
    try checkClapTiesAfterEditing()
    let dotted=try ScoreOverwrite.write(original,bar:0,beat:0,note:RhythmNote(denominator:8,dots:1),meter:4)
    try expect(dotted.bars[0][1].isRest && dotted.bars[0][1].denominator==16 && dotted.bars[0][2].midiPitch==61,"附点覆盖精确补齐剩余十六分休止")
    var rejected=false
    do {_ = try ScoreOverwrite.write([[RhythmNote(denominator:64,dots:3)]],bar:0,beat:0,note:RhythmNote(denominator:64),meter:4)}catch{rejected=true}
    try expect(rejected,"不能表示的极短尾部整次拒绝而非丢音")
    let phrase=original,next=[[RhythmNote(denominator:2)]]
    try expect(!ScoreOverwrite.hasPending(main:ScoreToken.text(phrase),next:ScoreToken.text(next),phrase:phrase,nextPhrase:next),"已应用文字允许撤销")
    try expect(ScoreOverwrite.hasPending(main:"8 8 4 4 4",next:ScoreToken.text(next),phrase:phrase,nextPhrase:next),"未应用主乐句先保护后撤销")
    try expect(ScoreOverwrite.hasPending(main:ScoreToken.text(phrase),next:"not a note",phrase:phrase,nextPhrase:next),"无法解析的接续文字也保留")
    var history=ScoreUndoHistory();let before=RhythmConfig();var after=before;after.bpm=144
    history.record(before)
    try expect(history.undo(current:after,pendingText:true)==nil && history.canUndo && !history.canRedo,"未提交文字阻止撤销且不推进历史栈")
    try expect(history.undo(current:after)==before && history.canRedo,"处理文字后仍可撤销原图形编辑")
    try expect(history.redo(current:before,pendingText:true)==nil && history.canRedo && !history.canUndo,"未提交文字阻止重做且保留原分支")
    try expect(history.redo(current:before)==after,"处理文字后重做仍恢复正确版本")
    let previous=StudioLanguage.current
    defer {StudioLanguage.current=previous}
    for english in [false,true] {
        StudioLanguage.current=english ? .english:.chinese
        let palette=NSHostingView(rootView:ScoreDurationPalette(value:8,choose:{_ in}))
        let size=palette.fittingSize
        try expect(size.width<=300 && size.height<=50,"双语时值栏适合窄窗口")
    }
    var applied=0,closed=0
    var recovery:[(RhythmConfig,Int,String,String)]=[]
    let config=RhythmConfig()
    func tool(active:Bool,workspace:Int=0)->ScoreEditor {
        ScoreEditor(config:config,musicURL:nil,initialWorkspace:workspace,isActive:active,onClose:{closed += 1},onRecoveryChange:{recovery.append(($0,$1,$2,$3))},onApply:{_ in applied += 1})
    }
    let size=CGSize(width:1080,height:600)
    let host=NSHostingView(rootView:tool(active:true).frame(width:size.width,height:size.height))
    let window=NSWindow(contentRect:CGRect(origin:.zero,size:size),styleMask:.borderless,backing:.buffered,defer:false)
    window.isReleasedWhenClosed=false
    defer {window.contentView=nil;window.close()}
    window.contentView=host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until:Date().addingTimeInterval(0.1))
    try expect(!recovery.isEmpty && recovery.last?.2 == "4 4 4 4" && recovery.last?.3 == "", "恢复回调带有当前玩家与未提交文本通道")
    NotificationCenter.default.post(name:Notification.Name("StageStudioSubmitTool"),object:nil)
    RunLoop.main.run(until:Date().addingTimeInterval(0.05))
    try expect(applied==1 && closed==1,"当前乐谱标签接收保存通知并应用草稿")
    host.rootView=tool(active:false,workspace:1).frame(width:size.width,height:size.height)
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until:Date().addingTimeInterval(0.1))
    NotificationCenter.default.post(name:Notification.Name("StageStudioSubmitTool"),object:nil)
    RunLoop.main.run(until:Date().addingTimeInterval(0.05))
    try expect(applied==1 && closed==1,"非当前标签不处理保存通知")

    if let directory=ProcessInfo.processInfo.environment["STUDIO_SCORE_SNAPSHOTS"] {
        let folder=URL(fileURLWithPath:directory,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        for english in [false,true] {
            StudioLanguage.current=english ? .english:.chinese
            for workspace in [0,1] {
                for size in [CGSize(width:1080,height:600),CGSize(width:1170,height:725),CGSize(width:1440,height:860)] {
                    let root=ScoreEditor(config:EnsembleTemplate.makeScore(relay:false),musicURL:nil,initialWorkspace:workspace,onClose:{},onApply:{_ in})
                    let view=NSHostingView(rootView:root.frame(width:size.width,height:size.height).environment(\.locale,StudioLanguage.current.locale))
                    window.setContentSize(size);window.contentView=view;view.layoutSubtreeIfNeeded()
                    RunLoop.main.run(until:Date().addingTimeInterval(0.08))
                    guard let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds) else {throw StudioError.invalid("无法渲染乐谱")}
                    view.cacheDisplay(in:view.bounds,to:rep)
                    guard let png=rep.representation(using:.png,properties:[:]) else {throw StudioError.invalid("无法写出乐谱")}
                    try png.write(to:folder.appendingPathComponent("score-\(english ? "en":"zh")-\(workspace)-\(Int(size.width)).png"))
                    try expect(rep.pixelsWide>=Int(size.width) && png.count>12000,"双语标签页在目标窗口尺寸完整渲染")
                }
            }
        }
    }

}

/// 既检查谱面，也用正式引擎核对实际要求玩家拍掌的时刻。第一小节按从零起算的局部拍位比较。
private func checkClapTiesAfterEditing() throws {
    typealias Note = RhythmNote
    let part = [[Note(denominator: 2, isRest: true), Note(isRest: true), Note(tieToNext: true)],
                [Note(), Note(), Note(denominator: 2, isRest: true)]]
    func targets(_ phrase: [[Note]]) throws -> [Double] {
        let config = RhythmConfig(playerCount: 1, bars: phrase.count, bpm: 60, firstBeat: 0,
                                  players: [RhythmPlayerConfig(phrase: phrase, repeatPhrase: false)])
        let engine = try RhythmEngine(config: config, duration: 100)
        engine.press(player: 0, at: 0)
        return engine.snapshot.players[0].targets.filter(\.requiresAttack).map { $0.beat - 8 }
    }
    try expect(try targets(part) == [3, 5], "跨小节延音不产生额外起音")
    let short = try ScoreOverwrite.write(part, bar: 0, beat: 3, note: Note(denominator: 8), meter: 4).bars
    try expect(try targets(short) == [3, 5] && short[1][0].isRest, "缩短跨小节音不会在小节线多出拍掌")
    let erase = try ScoreOverwrite.edit(part, bar: 0, index: 2, note: Note(isRest: true), meter: 4)
    try expect(try targets(erase) == [5] && erase[1][0].isRest, "删除起音时延续段也留作休止")
    let tail = try ScoreOverwrite.edit(part, bar: 1, index: 0, note: Note(isRest: true), meter: 4)
    try expect(try targets(tail) == [3, 5] && !tail[0][2].tieToNext, "删除延续段解除前一小节的接线")
    let shifted = try ScoreOverwrite.edit(part, bar: 1, index: 0, note: Note(midiPitch: 62, pitched: true), meter: 4)
    try expect(try targets(shifted) == [3, 5] && shifted[0].last?.midiPitch == 62 && shifted[1][1] == part[1][1],
               "延音升降音同时修改前一段，保留其后独立音")
    let longer = [part[0], [Note(denominator: 1, tieToNext: true)], part[1]]
    let three = try ScoreOverwrite.write(longer, bar: 0, beat: 3.5, note: Note(denominator: 8), meter: 4).bars
    try expect(try targets(three) == [3, 3.5, 9] && three[1][0].isRest && three[2][0].isRest, "截断三小节连音不出现新的尾部目标")
    let repeatTie = [[Note(), Note(), Note(), Note(tieToNext: true)]]
    let middle = try ScoreOverwrite.write(repeatTie, bar: 0, beat: 1, note: Note(denominator: 8), meter: 4)
    try expect(middle.bars[0].last?.tieToNext == true, "无关编辑不解除乐句末尾通往循环起点的延音")
    var rejected = false
    do { _ = try ScoreOverwrite.edit(part, bar: 1, index: 1, note: Note(tieToNext: true), meter: 4) }
    catch { rejected = true }
    try expect(rejected, "不能将起音连到后方的休止")
}
