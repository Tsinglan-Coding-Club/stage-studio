import AppKit
import SwiftUI

@MainActor func runScoreEngravingTests() throws {
    // 检查发行资源中的实际轮廓，缺字体时不能用空白记谱通过测试。
    let codes = [0xE050,0xE069,0xE0A2,0xE0A3,0xE0A4,0xE0A7,0xE0A8,0xE0A9,0xE1E7,
                 0xE240,0xE241,0xE242,0xE243,0xE244,0xE245,0xE246,0xE247,
                 0xE261,0xE262,0xE4E3,0xE4E4,0xE4E5,0xE4E6,0xE4E7,0xE4E8,0xE4E9]
    for code in codes {
        let bounds = ScoreMusicFont.bounds(code,spacing:10)
        let path = ScoreMusicFont.path(code,x:100,y:80,spacing:10)
        try expect(!path.isEmpty && bounds.width>0 && bounds.height>0,"Bravura 字形 \(code) 有实际轮廓")
        let larger = ScoreMusicFont.bounds(code,spacing:20)
        try expect(abs(larger.width-bounds.width*2)<0.001 && abs(larger.height-bounds.height*2)<0.001,"音乐轮廓随谱间距等比缩放")
        try expect(abs(path.boundingRect.midX-(100+bounds.midX))<0.001 && abs(path.boundingRect.midY-(80+bounds.midY))<0.001,"音乐轮廓原点与界限一致")
    }
    func layout(_ notes:[RhythmNote], pitched:Bool=false) -> ScoreEngraving {
        ScoreEngraving(notes:notes.map { var n = $0; n.pitched = pitched; return n },pitched:pitched,middleY:100,spacing:10,positions:notes.indices.map{50+Double($0)*40})
    }
    // 截图中的附点八分加十六分必须共用主杠，第二层使用短杠，不能出现独立符尾。
    let dotted = layout([RhythmNote(denominator:8,dots:1),RhythmNote(denominator:16),RhythmNote()])
    try expect(dotted.items.map(\.beat)==[0,0.75,1],"附点八分与十六分保留正确起拍")
    try expect(dotted.items[0].beamGroup != nil && dotted.items[0].beamGroup==dotted.items[1].beamGroup && dotted.items[2].beamGroup==nil,"附点八分加十六分连杠且四分音独立")
    try expect(ScoreEngraving.flagCount(8)==1 && ScoreEngraving.flagCount(16)==2,"混合时值保留不同符杠层数")
    try expect(dotted.items.allSatisfy{!$0.stemDown},"单线节奏谱符干朝上")
    let pairs = layout(Array(repeating:RhythmNote(denominator:8),count:4))
    try expect(pairs.items[0].beamGroup==pairs.items[1].beamGroup && pairs.items[2].beamGroup==pairs.items[3].beamGroup && pairs.items[1].beamGroup != pairs.items[2].beamGroup,"八分音符按四分拍分组")
    let rests = layout([RhythmNote(denominator:16),RhythmNote(denominator:16,isRest:true),RhythmNote(denominator:8)])
    try expect(rests.items.allSatisfy{$0.beamGroup==nil},"休止符断开符杠且孤立短音保留符尾")
    let high = layout([RhythmNote(denominator:8,midiPitch:83),RhythmNote(denominator:8,midiPitch:76)],pitched:true)
    let low = layout([RhythmNote(denominator:8,midiPitch:48),RhythmNote(denominator:8,midiPitch:60)],pitched:true)
    for (engraving,down) in [(high,true),(low,false)] {
        try expect(engraving.items.allSatisfy{$0.stemDown==down},"同组音符统一符干方向")
        for item in engraving.items {
            try expect(abs(item.stemTip-item.y)>=30-0.001,"倾斜符杠仍保留最小符干长度")
            try expect(down ? item.stemTip>item.y : item.stemTip<item.y,"符干向谱外延伸")
        }
        let first=engraving.items[0],last=engraving.items[1]
        try expect(abs((last.stemTip-first.stemTip)/(last.x-first.x))<=0.18001,"符杠斜率受限")
    }
    try expect(ScoreEngraving.pitchY(60,middleY:100,spacing:10)==130,"中央 C 位于下加一线")
    try expect(ScoreEngraving.pitchY(64,middleY:100,spacing:10)==120,"E4 位于五线谱最下线")
    try expect(ScoreEngraving.pitchY(77,middleY:100,spacing:10)==80,"F5 位于五线谱最上线")
    try expect(ScoreEngraving.pitchY(81,middleY:100,spacing:10)==70,"A5 位于上加一线")
    try expect(ScoreEngraving.y(for:RhythmNote(midiPitch:90),pitched:false,middleY:100,spacing:10)==100,"无音高谱不使用 MIDI 高度")
    let altered = layout([61,61,60,73,72].map{RhythmNote(midiPitch:$0)},pitched:true)
    try expect(altered.items.map(\.accidental)==[0xE262,nil,0xE261,0xE262,0xE261],"变音同小节沿用，变化时还原，各八度独立")
    let fresh = layout([RhythmNote(midiPitch:61)],pitched:true)
    try expect(fresh.items[0].accidental==0xE262,"新小节重置临时变音状态")
    let tie = ScoreEngraving(notes: [RhythmNote(midiPitch: 61, pitched: true)], pitched: true, middleY: 100,
                             positions: [50], continuing: true)
    try expect(tie.items.first?.accidental == nil, "跨小节延音不重复升号")
    for below in [true,false] {
        let path=ScoreEngraving.tiePath(from:CGPoint(x:10,y:100),to:CGPoint(x:400,y:100),spacing:10,below:below)
        let bounds=path.boundingRect
        try expect(!path.isEmpty && bounds.width==390 && bounds.height>0 && bounds.height<20,"长延音保持有限弧高并采用闭合渐细轮廓")
        try expect(below ? bounds.minY>=100 : bounds.maxY<=100,"延音位于选定谱侧")
    }
    // 实际 Canvas 经过字体、混合连杠、跨小节和断行延音的完整绘制入口。
    let view=NSHostingView(rootView:Canvas { context,_ in
        var upper = context
        upper.translateBy(x: 0, y: -45)
        dotted.draw(context:upper,ink:.black,selected:1,accent:.blue)
        let tied=layout([RhythmNote(denominator:2,tieToNext:true)])
        tied.draw(context:context,ink:.black,leadingTie:10,trailingX:360,nextY:100)
        var lower = context
        lower.translateBy(x: 0, y: 100)
        high.draw(context:lower,ink:.black)
    }.frame(width:420,height:240).background(Color.white))
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 420, height: 240),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.contentView = nil; window.close() }
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    guard let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw StudioError.invalid("记谱绘制无法生成位图") }
    view.cacheDisplay(in:view.bounds,to:rep)
    try expect(rep.pixelsWide>=420 && rep.pixelsHigh>=240,"记谱 Canvas 完成实际位图绘制")
    if let directory=ProcessInfo.processInfo.environment["STUDIO_SCORE_SNAPSHOTS"],let data=rep.representation(using:.png,properties:[:]) {
        let folder=URL(fileURLWithPath:directory,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try data.write(to:folder.appendingPathComponent("engraving-regression.png"))
    }
}
