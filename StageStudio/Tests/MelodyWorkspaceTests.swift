import Foundation

func runMelodyWorkspaceTests() throws {
    var config=RhythmConfig(bpm:120,firstBeat:0.4,offsetMS:100)
    config.tempoPoints=[RhythmTempoPoint(beat:32,bpm:150)]
    config.players=[
        RhythmPlayerConfig(phrase:[[RhythmNote(),RhythmNote(isRest:true),RhythmNote(),RhythmNote(tieToNext:true)]]),
        RhythmPlayerConfig(joinBar:2,phraseSourcePlayer:0)
    ]
    let reference=MelodyReference(config:config,peaks:[0,0.5,1,0.25],duration:20,formalStartBar:3,seek:{_ in})
    try expect(reference.onsets(player:0,range:8..<16)==[8,10,11,14,15],"跨小节延音不重复起拍")
    try expect(reference.onsets(player:1,range:8..<16)==[12,14,15],"共享谱保留独立加入拍")
    try expect(reference.onsets(player:0,range:12..<16)==[14,15],"窗口左缘保留上一拍延音")
    try expect(reference.peak(from:4,to:11)==1 && reference.peak(from:20,to:21)==0,"跨采样峰值及音频边界")
    for width in [660.0,975.0] {
        let axis=MelodyAxis(size:CGSize(width:width,height:410),first:28,span:8)
        let beat=axis.beat(axis.x(32))
        try expect(abs(beat-32)<1e-9 && reference.tempoMap?.time(atBeat:beat)==16.5,"位置与原曲首拍、偏移及变速图对齐")
    }
}
