import Foundation

@MainActor func runAudioPointerTests() throws {
    func wave(start: Double = 10, duration: Double = 30, a: Double = 11, b: Double = 16,
              looping: Bool = false, selecting: Bool = false, anchors: [Double] = []) -> ScoreWaveAxis {
        ScoreWaveAxis(duration:duration, start:start, span:10, width:500,
                      anchors:anchors.enumerated().map {RhythmWaveformAnchor(beat:.init(numerator:$0.offset),time:$0.element)},
                      a:a,b:b,looping:looping,selecting:selecting)
    }
    try expect(wave(duration:0).target(at:0) == nil, "未载入音乐时波形不接管指针")
    try expect(wave().target(at:50) == .seek, "选区关闭时原 A 点只定位")
    let selection = wave(selecting:true)
    try expect(selection.target(at:50) == .start && selection.target(at:300) == .end, "拖选模式下可操作两个可见手柄")
    try expect(selection.target(at:58) == .select, "距手柄恰好 8 点时拖选新区间")
    try expect(selection.target(at:58)?.pointer == .crosshair, "拖选指针")
    try expect(selection.newRange(from:100,to:102) == nil, "单击或过短拖选保留旧区间")
    try expect(selection.newRange(from:250,to:100) == 12...15, "反向拖选按原曲时间排序")
    try expect(selection.position(.start,from:56,to:66) == 11.2, "拖动保留抓取偏移")
    try expect(selection.position(.end,from:300,to:0) == 11.01, "A、B 不交叉")
    let clipped = wave(a:9.99,b:20.01,looping:true,anchors:[9.95,20.05])
    try expect(clipped.target(at:0) == .seek && clipped.target(at:500) == .seek, "缩放后屏外端点和定位点不抢占窗口边缘")
    let crowded = wave(looping:true,anchors:[10.92,11,12])
    try expect(crowded.target(at:50) == .anchor(1), "密集定位点取最近者且优先于端点")
    try expect(crowded.position(.anchor(1),from:50,to:300) == 11.999, "定位点不能越过下一点")
    try expect(wave(a:11,b:11.1,looping:true).target(at:55) == .end, "短选区可抓到更近的 B 点")

    func replacement(_ beat: Double, editable: Bool = true) -> ReplacementWaveAxis {
        ReplacementWaveAxis(editable:editable,beat:beat,trackDuration:5,duration:10,width:500)
    }
    try expect(replacement(2,editable:false).target(at:100) == .seek, "原版首拍只定位")
    try expect(replacement(2).target(at:111) == .beat && replacement(2).target(at:112) == .seek, "新版首拍命中半径 11 点")
    try expect(replacement(5).target(at:100) == .reset && replacement(-1).target(at:100) == .reset, "首拍在曲尾或负值时提示重新指定")
    try expect(replacement(5).target(at:251) == nil, "等时对照的曲尾空白不能重设首拍")
    try expect(replacement(5).seconds(at:150,for:.reset) == 3, "等时对照沿用共同时间刻度")
    try expect(replacement(5).seconds(at:500,for:.beat) == 4.999, "首拍限制在短曲曲尾前")
    try expect(replacement(5).seconds(at:500,for:.seek) == 5, "试听定位可到曲尾")

    let size = CGSize(width:240,height:130)
    let empty = ScoreTempoAxis(points:[],bpm:100,size:size)
    let base = empty.location(.init(beat:0,bpm:100))
    try expect(empty.moved(from:base,to:.zero) == nil, "空心默认速度点不能误拖")
    guard case .add(let newPoint) = empty.target(at:base) else {try expect(false,"默认点允许双击添加");return}
    try expect(newPoint.beat == 0, "双击零拍可建立速度点")
    let points = [RhythmTempoPoint(beat:4,bpm:110,rampToNext:true),RhythmTempoPoint(beat:8,bpm:90)]
    let tempo = ScoreTempoAxis(points:points,bpm:100,size:size)
    let first = tempo.location(points[0]), second = tempo.location(points[1])
    try expect(tempo.target(at:first) == .point(0), "速度点命中")
    let edge = CGPoint(x:first.x+6,y:first.y)
    let vertical = tempo.moved(from:edge,to:CGPoint(x:edge.x,y:edge.y-10))
    try expect(vertical?.point.beat == 4, "从速度点边缘上下拖动，不改变原拍位")
    let blank = CGPoint(x:first.x+20,y:first.y)
    try expect(tempo.moved(from:blank,to:second) == nil, "空白拖动不改最近点")
    try expect(tempo.target(at:CGPoint(x:first.x,y:20)) == .occupied, "同拍位提示已有速度点")
    try expect(tempo.target(at:CGPoint(x:0,y:0)) == nil, "坐标边栏无添加手势")
    let move = tempo.moved(from:first,to:second)
    try expect(move?.point.beat == 4 && move?.point.rampToNext == true, "碰撞预览保留原拍位及渐变属性")
}
