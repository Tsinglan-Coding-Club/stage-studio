import SwiftUI

/// 写谱工具共用的声部颜色。深浅背景分别控制对比度，和舞台的游戏皮肤互不影响。
enum ScorePartPalette {
    static let ink = [
        StudioStyle.adaptive("#A62D27", "#FFA69B"),
        StudioStyle.adaptive("#00625A", "#79E1D4"),
        StudioStyle.adaptive("#82500A", "#FFD08B")
    ]
    static let fill = [
        StudioStyle.adaptive("#FFE5E0", "#502E31"),
        StudioStyle.adaptive("#D6F5F0", "#193E3F"),
        StudioStyle.adaptive("#FFEDCE", "#483721")
    ]
}

/// 选中音块使用实色。浅色音块上的小字和拖拽手柄始终使用深色墨迹，反之亦然。
struct ScoreBlockStyle {
    let rest: Bool
    let highlighted: Bool
    var fill: Color {
        if rest { return StudioStyle.white.opacity(highlighted ? 0.18 : 0.09) }
        return highlighted ? StudioStyle.actionFill : StudioStyle.adaptive("#C9DDFB", "#264977")
    }
    var label: Color {
        rest || !highlighted ? StudioStyle.white : Color.white
    }
    var border: Color {
        rest ? StudioStyle.muted.opacity(0.5) : StudioStyle.accent.opacity(highlighted ? 1 : 0.62)
    }
}

struct ScoreRhythmGrid:View {
    let notes:[RhythmNote]
    let meter:Int
    let selected:Int?
    let playBeat:Double?
    let select:(Int)->Void
    let rest:(Int,Bool)->Void
    var cursorBeat:Double?=nil
    var inputDenominator=4
    var inputDots=0
    var write:((Double,Bool)->Void)?=nil
    private let blue = StudioStyle.accent
    @State private var hover: Int?
    @GestureState private var preview: (index: Int, rest: Bool)?
    var body:some View {GeometryReader {geo in
        let layout = ScorePartLayout(notes: notes, meter: meter, width: geo.size.width, grid: true)
        Canvas {context,size in draw(context:context,size:size,layout:layout)}.background(StudioStyle.surface,in:RoundedRectangle(cornerRadius:5)).overlay(RoundedRectangle(cornerRadius:5).stroke(StudioStyle.line)).contentShape(Rectangle())
        .studioPointer(drag: preview != nil ? .resizeVertical : nil) { point, _ in write != nil ? .pencil:layout.target(at:point.x)?.pointer }
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): hover = layout.target(at:point.x)?.index
            case .ended: hover = nil
            }
        }
        .onTapGesture(count:2) {point in guard write == nil else{return};if let i=layout.target(at:point.x)?.index {select(i);rest(i,!notes[i].isRest)}}
        .onTapGesture {point in handleTap(point,size:geo.size,layout:layout)}
        .gesture(DragGesture(minimumDistance:5)
            .updating($preview) { value, state, _ in
                if write == nil,let i = layout.target(at:value.startLocation.x)?.index { state = (i,value.location.y>92) }
            }
            .onEnded {value in guard write == nil else{return};if let i=layout.target(at:value.startLocation.x)?.index {select(i);rest(i,value.location.y>92)}})
        .accessibilityLabel(L("节奏网格", "Rhythm Grid"))
        .help(L("点选目标；上下拖动在拍掌与休止之间切换。双击切换休止，时间与原谱一致。", "Click to select a note. Drag up or down, or double-click, to switch between clap and rest without changing the timing."))
    }}
    private func handleTap(_ point:CGPoint,size:CGSize,layout:ScorePartLayout) {
        if let write {
            let raw=(point.x-52)/max(1,size.width-65)*Double(meter)
            let beat=ScoreInputSnap.beat(raw,meter:meter,denominator:inputDenominator,dots:inputDots)
            write(beat,point.y>92)
        } else if let i=layout.target(at:point.x)?.index {select(i)}
    }
    private func draw(context:GraphicsContext,size:CGSize,layout:ScorePartLayout) {
            let width=size.width-65
            context.draw(Text(L("拍掌", "Clap")).font(.caption).foregroundColor(StudioStyle.muted),at:CGPoint(x:24,y:65))
            context.draw(Text(L("休止", "Rest")).font(.caption).foregroundColor(StudioStyle.muted),at:CGPoint(x:24,y:120))
            for cell in 0...(meter*4) {let x=52+Double(cell)/Double(meter*4)*width;var line=Path();line.move(to:CGPoint(x:x,y:28));line.addLine(to:CGPoint(x:x,y:147));context.stroke(line,with:.color(StudioStyle.white.opacity(cell%4==0 ? 0.25:0.10)),lineWidth:1);if cell%4==0 && cell<meter*4 {context.draw(Text("\(cell/4+1)").font(.caption).foregroundColor(StudioStyle.muted),at:CGPoint(x:x+7,y:15))}}
            for column in layout.columns {
                let i = column.id, note = notes[i]
                let active = (preview?.index ?? hover) == i
                let rect = CGRect(x:column.start+2,y:note.isRest ? 102:47,width:max(1,column.width-4),height:35)
                if active {
                    context.fill(Path(CGRect(x:column.start,y:28,width:column.width,height:119)),with:.color(blue.opacity(0.06)))
                    let destination = CGRect(x:rect.minX,y:note.isRest ? 47:102,width:rect.width,height:35)
                    let moving = preview.map { $0.rest != note.isRest } ?? false
                    context.stroke(Path(roundedRect:destination,cornerRadius:4),with:.color(blue.opacity(moving ? 0.95 : 0.42)),style:StrokeStyle(lineWidth:moving ? 1.5:1,dash:[3,3]))
                }
                let style = ScoreBlockStyle(rest: note.isRest, highlighted: selected == i)
                let block = Path(roundedRect:rect,cornerRadius:4)
                context.fill(block,with:.color(style.fill))
                context.stroke(block,with:.color(style.border),lineWidth:0.8)
                if selected==i {context.stroke(Path(roundedRect:rect.insetBy(dx:-1,dy:-1),cornerRadius:5),with:.color(blue),lineWidth:1.5)}
                if column.width>30 {context.draw(Text("\(note.isRest ? "r":"")\(note.denominator)\(String(repeating:"·",count:note.dots))").font(.system(size:10)).foregroundColor(style.label),at:CGPoint(x:rect.midX,y:rect.midY))}
            }
            if let cursorBeat {let x=52+cursorBeat/Double(meter)*width;var p=Path();p.move(to:CGPoint(x:x,y:22));p.addLine(to:CGPoint(x:x,y:152));context.stroke(p,with:.color(blue),lineWidth:2.5)}
            if let playBeat,playBeat>=0,playBeat<=Double(meter){let x=52+playBeat/Double(meter)*width;var p=Path();p.move(to:CGPoint(x:x,y:25));p.addLine(to:CGPoint(x:x,y:150));context.stroke(p,with:.color(StudioStyle.danger),lineWidth:1.5)}
    }

}
