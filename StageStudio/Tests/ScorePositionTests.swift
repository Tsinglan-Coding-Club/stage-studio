import Foundation

@MainActor func runScorePositionTests() throws {
    var part=RhythmPlayerConfig(joinBar:3,phrase:(1...4).map {i in [RhythmNote(denominator:1,midiPitch:60+i)]},
                                 repeatPhrase:true,repeatStartBar:2,repeatEndBar:3,repeatCount:2,
                                 nextPhrase:[[RhythmNote(denominator:1,midiPitch:65)]])
    func position(_ index:Int, simultaneous:Bool=false) -> ScorePosition? {
        ScorePosition(songBeat:Double(index*4)+0.5,meter:4,formalStartBar:3,roundLength:13,player:part,simultaneous:simultaneous)
    }
    try expect(position(1)==nil && position(2)?.label=="还有 2 小节加入","预备和本人的等候分开")
    try expect(position(2,simultaneous:true)?.sourceBar==0,"同时开始")
    try expect(position(4)?.originalBar==5 && position(4)?.formalBar==3 && position(4)?.beatInBar==0.5,"绝对、正式与玩家乐句位置")
    for count in [0,1,2,3] {
        part.repeatCount=count
        let actual=try part.expandedPhrase(bars:11,beatsPerBar:4)
        for (i,bar) in actual.enumerated() {
            let p=position(i+4)
            let source = p?.sourceBar.map { part.phrase[$0] } ?? p?.nextBar.map { part.nextPhrase[$0] }
            try expect(source==bar,"光标按判定实际展开定位，重复 \(count) 次的第 \(i+1) 小节")
        }
    }
    part.repeatPhrase=false
    try expect(position(8)?.nextBar==0 && position(9)?.sourceBar==nil && position(9)?.nextBar==nil,"接续与结束")
    try expect(position(15)?.label=="本轮结束","超过正式段不重放")
    let peaks=ScoreWaveformReader.visiblePeaks([0,0,0.9,0.05,0,0.6],duration:6,start:2,span:4,pixels:2)
    try expect(peaks==[0.9,0.6],"压缩波形时保留瞬态")
    try expect(ScoreWaveformReader.visiblePeaks([1],duration:2,start:2,span:4,pixels:2).isEmpty,"空选区边界")
    let simple=EnsembleTemplate.makeScore(relay:false)
    let relay=EnsembleTemplate.makeScore(relay:true)
    try expect(simple.simultaneousStart && !relay.simultaneousStart,"两种入场预设均显式存储")
    try expect(simple.melodyAttackOnsets.prefix(4).map(\.value)==[0,1,1.5,3],"引子第一小节示范四次起音")
    for (i,bar) in HotpotLead.bars.enumerated() {
        let notes = simple.melody.filter { Int(floor($0.beat.value/4))==i }
        try expect(notes.count==bar.count && zip(notes,bar).allSatisfy { n,e in
            n.midiPitch==e.midi && n.beat.value==Double(i*8+e.slot)/2 && n.duration.value==Double(e.length)/2 &&
            e.slot+e.length<=8
        },"程序配乐与教学谱第 \(i+1) 小节同源")
    }
    let editor = try EditorStore.example()
    editor.selectPage(editor.project.pages[3].id)
    editor.openGameTool(1)
    editor.requestScoreMusicChange()
    editor.activeSheet=nil
    editor.sheetDidClose()
    try expect(editor.activeSheet == .replaceMusic && editor.replacementTrack == editor.page.musicLayer?.id,"谱面关闭后定位本页伴奏")
    editor.activeSheet=nil
    editor.sheetDidClose()
    try expect(editor.activeSheet==nil,"换曲请求只消费一次")
    editor.openGameTool(0)
    editor.requestScoreMusicChange()
    editor.selectPage(editor.project.pages[1].id)
    editor.activeSheet=nil
    editor.sheetDidClose()
    try expect(editor.activeSheet==nil,"过期的换曲请求绝不改变随后选中的页面")
}
