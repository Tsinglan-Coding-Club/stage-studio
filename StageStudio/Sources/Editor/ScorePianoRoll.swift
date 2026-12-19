import SwiftUI

struct ScorePianoRoll: View {
    let notes:[RhythmNote]; let beats:Int; let selected:Int?; let accent:Color
    let playBeat:Double?
    let select:(Int)->Void
    let change:(Int,Int?,Int?)->Void
    let insert:(Int?)->Void
    var cursorBeat:Double?=nil
    var inputDenominator=4
    var inputDots=0
    var write:((Double,Int?)->Void)?=nil
    @State private var hover: ScorePartLayout.Target?
    @State private var dragIndex:Int?
    @State private var dragDelta=CGSize.zero
    @State private var resizing=false
    @State private var pitchCenter=60
    private var centerPitch:Int {pitchCenter}
    private func x(_ beat:Double,_ width:Double)->Double { 52+beat/Double(max(1,beats))*(width-78) }
    var body:some View { GeometryReader { geo in
        let layout = ScorePartLayout(notes: notes, meter: beats, width: geo.size.width, piano: true)
        Canvas { c,size in draw(context:c,size:size) }
        .overlay(alignment:.topLeading) {
            // Each menu captures its own note, even if the pointer leaves while the menu is open.
            ForEach(layout.columns) { column in
                let width = max(0, min(column.end, geo.size.width) - column.start)
                if width > 0 {
                    Color.clear.frame(width:width,height:geo.size.height).contentShape(Rectangle())
                        .contextMenu { noteMenu(column.id) }.offset(x:column.start)
                }
            }
        }
        .contentShape(Rectangle())
        .studioPointer(drag: dragIndex == nil ? nil : (resizing ? .resizeHorizontal : .resizeVertical)) { point, _ in
            if write != nil {return .pencil}
            return layout.target(at:point.x)?.pointer ?? .pencil
        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): hover = layout.target(at:point.x)
            case .ended: hover = nil
            }
        }
        .gesture(DragGesture(minimumDistance:2).onChanged {value in
            guard write == nil else{return}
            if dragIndex == nil, let target = layout.target(at:value.startLocation.x) {
                dragIndex = target.index
                resizing = target.resizing
                select(target.index)
            }
            dragDelta=value.translation
        }.onEnded {value in
            defer{dragIndex=nil;dragDelta = .zero;resizing=false}
            guard let index=dragIndex,notes.indices.contains(index) else{return}
            if resizing {let target=ScoreToken.length(notes[index])+Double(value.translation.width)/(geo.size.width-78)*Double(beats);change(index,nil,ScoreEditing.denominator(for:target,dots:notes[index].dots))}
            else {change(index,ScoreEditing.pitch(notes[index].midiPitch,verticalDelta:value.translation.height,pixelsPerSemitone:8),nil)}
        })
        .onTapGesture(count:2) {point in if write != nil {return};if let index=layout.target(at:point.x)?.index {select(index);change(index,nil,notes[index].denominator<64 ? notes[index].denominator*2:notes[index].denominator)}else{insert(min(127,max(0,centerPitch-Int(((point.y-geo.size.height/2)/8).rounded()))))}}
        .onTapGesture {point in if write != nil {writePoint(point,size:geo.size);return};if let index=layout.target(at:point.x)?.index {select(index)}}
        .onAppear {let pitches=notes.map(\.midiPitch).sorted();pitchCenter=pitches.isEmpty ? 60:pitches[pitches.count/2]}
        .help(L("上下拖动调整音高，拖右边缘调整时值。双击音符缩短一半，双击空白使用工具栏时值添加音符。", "Drag vertically for pitch or drag the right edge for duration. Double-click a note to halve it, or empty space to insert the toolbar value."))
    } }
    private func writePoint(_ point:CGPoint,size:CGSize) {
        let raw=(point.x-52)/max(1,size.width-78)*Double(beats)
        let beat=ScoreInputSnap.beat(raw,meter:beats,denominator:inputDenominator,dots:inputDots)
        let offset=Int(((point.y-size.height/2)/8).rounded())
        let pitch = min(127,max(0,centerPitch-offset))
        write?(beat,pitch)
    }
    private func draw(context c:GraphicsContext,size:CGSize) {
            let mid=size.height/2
            for pitch in max(0,centerPitch-24)...min(127,centerPitch+24) { let y=mid-Double(pitch-centerPitch)*8; if y>=0 && y<size.height { var p=Path();p.move(to:CGPoint(x:30,y:y));p.addLine(to:CGPoint(x:size.width-16,y:y)); if [1,3,6,8,10].contains(pitch%12) {c.fill(Path(CGRect(x:30,y:y-4,width:size.width-46,height:8)),with:.color(StudioStyle.white.opacity(0.055)))}
                    c.stroke(p,with:.color(StudioStyle.white.opacity(pitch%12==0 ? 0.26:0.09)),lineWidth:1); if pitch%12==0 {c.draw(Text("C\(pitch/12-1)").font(.system(size:9)).foregroundColor(StudioStyle.muted),at:CGPoint(x:16,y:y))} } }
            for beat in 0...max(1,beats) { let xx=x(Double(beat),size.width);var p=Path();p.move(to:CGPoint(x:xx,y:16));p.addLine(to:CGPoint(x:xx,y:size.height-16));c.stroke(p,with:.color(StudioStyle.white.opacity(beat==0 || beat==beats ? 0.33:0.12)),lineWidth:1);if beat<beats {c.draw(Text("\(beat+1)").font(.system(size:10)).foregroundColor(StudioStyle.muted),at:CGPoint(x:xx,y:10))} }
            var beat=0.0
            for (i,originalNote) in notes.enumerated() {
                var n=originalNote
                if dragIndex==i {if resizing {n.denominator=ScoreEditing.denominator(for:ScoreToken.length(n)+Double(dragDelta.width)/(size.width-78)*Double(beats),dots:n.dots)}else{n.midiPitch=ScoreEditing.pitch(n.midiPitch,verticalDelta:dragDelta.height,pixelsPerSemitone:8)}}
                let xx=x(beat,size.width);let width=ScoreToken.length(n)/Double(max(1,beats))*(size.width-78);let sounding=playBeat.map{$0>=beat && $0<beat+ScoreToken.length(originalNote)} ?? false
                let hovering = dragIndex == nil && hover?.index == i
                if selected==i || hovering {
                    let rect = CGRect(x:xx,y:25,width:width,height:size.height-42)
                    c.fill(Path(roundedRect:rect,cornerRadius:4),with:.color(accent.opacity(selected==i ? 0.09:0.05)))
                    if selected==i {c.stroke(Path(roundedRect:rect,cornerRadius:4),with:.color(accent.opacity(0.45)),lineWidth:1)}
                }
                let y = mid-Double(n.midiPitch-centerPitch)*8
                    let inset = min(2, width * 0.08)
                    let rect = CGRect(x:xx+inset,y:y-7,width:max(1,width-2*inset),height:14)
                    let style = ScoreBlockStyle(rest:n.isRest, highlighted:selected==i || sounding)
                    let block = Path(roundedRect:rect,cornerRadius:3)
                    c.fill(block, with:.color(style.fill))
                    c.stroke(block, with:.color(style.border), lineWidth: 0.8)
                    if width>34 {c.draw(Text(n.isRest ? L("休止", "Rest"):ScoreEditing.pitchName(n.midiPitch)).font(.system(size:9,weight:.medium)).foregroundColor(style.label),at:CGPoint(x:xx+min(width/2,28),y:y))}
                    if selected==i || hovering {
                        let hot = hovering && hover?.resizing == true || dragIndex == i && resizing
                        let edge = xx + width - min(5, width * 0.18)
                        c.fill(Path(CGRect(x:edge-0.75,y:y-4,width:1.5,height:8)),with:.color(style.label))
                        if hot {
                            c.fill(Path(CGRect(x:xx+width-2,y:25,width:2,height:size.height-42)),with:.color(accent.opacity(0.7)))
                        }
                    }
                beat += ScoreToken.length(originalNote)
            }
            if let cursorBeat {let xx=x(cursorBeat,size.width);var cursor=Path();cursor.move(to:CGPoint(x:xx,y:20));cursor.addLine(to:CGPoint(x:xx,y:size.height-12));c.stroke(cursor,with:.color(accent),lineWidth:2.5);c.draw(Text("✎").foregroundColor(accent),at:CGPoint(x:xx+7,y:19))}
            if let playBeat,playBeat>=0,playBeat<=Double(beats) {var playhead=Path();let xx=x(playBeat,size.width);playhead.move(to:CGPoint(x:xx,y:21));playhead.addLine(to:CGPoint(x:xx,y:size.height-12));c.stroke(playhead,with:.color(StudioStyle.danger),lineWidth:1.5)}
    }
    @ViewBuilder private func noteMenu(_ index: Int) -> some View {
        let note = notes[index]
        Button(L("升高半音", "Raise by a Semitone")) { change(index,note.midiPitch+1,nil) }.disabled(note.midiPitch>=127)
        Button(L("降低半音", "Lower by a Semitone")) { change(index,note.midiPitch-1,nil) }.disabled(note.midiPitch<=0)
        Button(L("缩短一半", "Halve Duration")) { change(index,nil,note.denominator*2) }.disabled(note.denominator>=64)
        Button(L("延长一倍", "Double Duration")) { change(index,nil,note.denominator/2) }.disabled(note.denominator<=1)
    }
}
