import Foundation

@MainActor func runNotePointerTests() throws {
    let axis = MelodyAxis(size: CGSize(width: 900, height: MelodyAxis.height), first: 4, span: 8)
    let layout = ScoreMelodyLayout(grid: axis, middlePitch: 64, accidental: 0, snap: 8)
    let note = RhythmMelodyNote(beat: .init(numerator: 5), duration: .init(numerator: 1), midiPitch: 64)
    let rect = layout.pianoRect(note)
    func hit(_ x: Double, _ y: Double, write: Bool = false, seek: Bool = true) -> ScoreMelodyLayout.Target? {
        layout.target(at: CGPoint(x:x,y:y), notes: [note], writing: write, canSeek: seek)
    }
    try expect(hit(rect.midX,rect.midY) == .note(note.id,resizing:false), "卷帘中央可移动")
    try expect(hit(rect.maxX-2,rect.midY) == .note(note.id,resizing:true), "卷帘右缘改时值")
    try expect(hit(rect.maxX-2,rect.midY)?.pointer == .resizeHorizontal, "时值横向调整")
    try expect(hit(rect.maxX-2,rect.midY+9) == .marquee, "相邻空行不借用时值手柄")
    let head = layout.staffRect(note)
    try expect(hit(head.maxX-1,head.midY)?.pointer == .move, "谱头只移动")
    try expect(hit(rect.midX,rect.midY,write:true) == .write(beat:5.5,pitch:64), "铅笔覆盖已有音符并吸附")
    try expect(hit(axis.right-1,187,write:true) == .write(beat:11.5,pitch:60), "谱面最右端写入可见的最后一格")
    try expect(hit(axis.left-20,rect.midY,write:true) == .key(64), "铅笔在琴键上仍是试听")
    try expect(hit(axis.left,10)?.pointer == .scrub && hit(axis.left,86,seek:false) == nil, "有速度图才可定位")
    try expect(hit(axis.left,340) == nil && hit(axis.right,150) == nil && hit(20,150) == nil, "分谱参照区、右缘和谱号不接管")
    let notes = [RhythmNote(), RhythmNote(denominator:8,isRest:true)]
    let piano = ScorePartLayout(notes:notes,meter:4,width:478,piano:true)
    try expect(piano.target(at:51) == nil && piano.target(at:52)?.index == 0, "第一音左界")
    try expect(piano.target(at:150)?.pointer == .resizeHorizontal, "分谱卷帘时值区")
    try expect(piano.target(at:152) == .init(index:1,resizing:false), "菜单和手势在边界命中后一音")
    try expect(piano.target(at:202) == nil, "未填满的区域不命中前音")
    let staff = ScorePartLayout(notes:notes,meter:4,width:478)
    let grid = ScorePartLayout(notes:notes,meter:4,width:465,grid:true)
    try expect(staff.target(at:151)?.pointer == .resizeVertical && grid.target(at:151)?.pointer == .resizeVertical,
               "节奏谱和网格不显示改时值的手柄")
    let tiny = ScorePartLayout(notes:notes,meter:4,width:20,piano:true)
    try expect(tiny.target(at:52) == nil, "折叠后不命中")
    let marker = ScoreJoinEditing.target(x:200,width:600,bars:24,join:9,simultaneous:false)
    try expect(marker?.pointer == .openHand && marker?.bar == 9, "可抓取当前入场标记")
    let lane = ScoreJoinEditing.target(x:406,width:600,bars:24,join:9,simultaneous:false)
    try expect(lane?.pointer == .pointingHand && lane?.bar == 17, "轨道显示整小节落点")
    try expect(ScoreJoinEditing.target(x:0,width:600,bars:24,join:1,simultaneous:true) == nil, "同时开始不提示可拖动")
}
