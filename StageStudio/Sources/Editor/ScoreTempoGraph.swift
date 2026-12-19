import SwiftUI

struct ScoreTempoAxis {
    enum Target: Equatable {
        case point(Int), add(RhythmTempoPoint), occupied
    }
    let points: [RhythmTempoPoint]
    let size: CGSize
    let base, extent, ceiling: Double

    init(points: [RhythmTempoPoint], bpm: Double, size: CGSize) {
        self.points = points
        self.size = size
        base = bpm.isFinite ? bpm : 90
        extent = max(16, (points.map(\.beat).filter(\.isFinite).max() ?? 0) + 4)
        ceiling = max(180, min(660, max(base, points.map(\.bpm).filter(\.isFinite).max() ?? base) + 40))
    }
    func location(_ point: RhythmTempoPoint) -> CGPoint {
        CGPoint(x:26 + point.beat / extent * (size.width - 40),
                y:size.height - 24 - (point.bpm - 1) / (ceiling - 1) * (size.height - 42))
    }
    private func snapped(_ cursor: CGPoint) -> RhythmTempoPoint {
        let beat = (cursor.x - 26) / max(1, size.width - 40) * extent
        let bpm = 1 + (size.height - 24 - cursor.y) / max(1, size.height - 42) * (ceiling - 1)
        return RhythmTempoPoint(beat:max(0, (beat * 4).rounded() / 4), bpm:min(600, max(1, bpm)))
    }
    func target(at cursor: CGPoint) -> Target? {
        guard size.width > 40, size.height > 42, cursor.x.isFinite, cursor.y.isFinite else {return nil}
        var distance = 9.0
        var hit: Int?
        for i in points.indices {
            let p = location(points[i])
            let d = hypot(p.x - cursor.x, p.y - cursor.y)
            if d <= distance {distance = d; hit = i}
        }
        if let hit {return .point(hit)}
        guard cursor.x >= 26, cursor.x <= size.width - 14,
              cursor.y >= 18, cursor.y <= size.height - 24 else {return nil}
        let candidate = snapped(cursor)
        if points.contains(where:{abs($0.beat - candidate.beat) < 0.001}) {return .occupied}
        return .add(candidate)
    }
    func moved(from origin: CGPoint, to cursor: CGPoint) -> (index: Int, point: RhythmTempoPoint)? {
        guard case .point(let i) = target(at:origin) else {return nil}
        let center = location(points[i])
        var point = snapped(CGPoint(x:center.x + (cursor.x - origin.x), y:center.y + (cursor.y - origin.y)))
        if cursor.x == origin.x {point.beat = points[i].beat}
        if cursor.y == origin.y {point.bpm = points[i].bpm}
        point.rampToNext = points[i].rampToNext
        if points.indices.contains(where:{$0 != i && abs(points[$0].beat - point.beat) < 0.001}) {
            point.beat = points[i].beat
        }
        return (i, point)
    }
}

/// 拖动只从已保存的速度点开始。默认速度画成空心圈，双击可添加显式速度点。
struct ScoreTempoGraph: View {
    @Binding var points: [RhythmTempoPoint]
    @Binding var bpm: Double
    @State private var hover: CGPoint?
    @GestureState private var drag: DragGesture.Value?
    private let blue = StudioStyle.accent

    var body: some View {GeometryReader {geo in
        let axis = ScoreTempoAxis(points:points, bpm:bpm, size:geo.size)
        let target = (drag?.startLocation ?? hover).flatMap {axis.target(at:$0)}
        let move = drag.flatMap {axis.moved(from:$0.startLocation,to:$0.location)}
        Canvas {context,size in
            var displayed = points
            if let move {displayed[move.index] = move.point; displayed.sort {$0.beat < $1.beat}}
            let implicit = displayed.isEmpty || displayed[0].beat > 0
            if implicit {displayed.insert(RhythmTempoPoint(beat:0,bpm:axis.base),at:0)}
            for value in [60.0,120.0,180.0] where value<axis.ceiling {
                let y=axis.location(RhythmTempoPoint(beat:0,bpm:value)).y
                var line=Path()
                line.move(to:CGPoint(x:26,y:y));line.addLine(to:CGPoint(x:size.width-12,y:y))
                context.stroke(line,with:.color(StudioStyle.line),lineWidth:1)
                context.draw(Text("\(Int(value))").font(.system(size:8)).foregroundColor(StudioStyle.muted),at:CGPoint(x:12,y:y))
            }
            let step = max(4, ceil(axis.extent * 22 / max(1,size.width-40) / 4) * 4)
            for value in stride(from:0.0, through:axis.extent, by:step) {
                let x=axis.location(RhythmTempoPoint(beat:value,bpm:20)).x
                context.draw(Text(String(format:"%.0f",value)).font(.system(size:8)).foregroundColor(StudioStyle.muted),at:CGPoint(x:x,y:size.height-10))
            }
            var path=Path()
            for i in displayed.indices {
                let point=displayed[i]
                guard point.beat.isFinite, point.bpm.isFinite else {continue}
                let p=axis.location(point)
                if i==0 {path.move(to:p)}
                else if displayed[i-1].rampToNext {path.addLine(to:p)}
                else {path.addLine(to:CGPoint(x:p.x,y:axis.location(displayed[i-1]).y));path.addLine(to:p)}
            }
            if let last=displayed.last {path.addLine(to:CGPoint(x:size.width-12,y:axis.location(last).y))}
            context.stroke(path,with:.color(blue),lineWidth:1.5)
            for (i,point) in displayed.enumerated() where point.beat.isFinite && point.bpm.isFinite {
                let p=axis.location(point)
                let marker=Path(ellipseIn:CGRect(x:p.x-3.5,y:p.y-3.5,width:7,height:7))
                context.fill(marker,with:.color(i == 0 && implicit ? StudioStyle.surface : blue))
                context.stroke(marker,with:.color(blue),lineWidth:1)
            }
            if let target {
                let label: String
                switch target {
                case .point(let i):
                    let note = move?.point ?? points[i]
                    let p = axis.location(note)
                    context.stroke(Path(ellipseIn:CGRect(x:p.x-7,y:p.y-7,width:14,height:14)),with:.color(blue),lineWidth:1.5)
                    label = String(format:L("%@ %.2f 拍 · %.1f BPM", "%@ beat %.2f · %.1f BPM"), move == nil ? L("拖动", "Drag point at") : L("移到", "Move to"), note.beat, note.bpm)
                case .add(let note):
                    let p = axis.location(note)
                    context.stroke(Path(ellipseIn:CGRect(x:p.x-4,y:p.y-4,width:8,height:8)),with:.color(blue),lineWidth:1.5)
                    label = String(format:L("双击添加 %.2f 拍 · %.1f BPM", "Double-click to add at beat %.2f · %.1f BPM"),note.beat,note.bpm)
                case .occupied: label = L("此拍已有速度点", "This beat already has a tempo point")
                }
                let text = context.resolve(Text(label).font(.system(size:10,weight:.medium).monospacedDigit()).foregroundColor(blue))
                let available = CGSize(width:max(1,size.width-18),height:size.height)
                let measured = text.measure(in:available)
                let width = min(available.width,ceil(measured.width))
                let height = ceil(measured.height)
                let below = (drag?.location.y ?? hover?.y ?? 0) < size.height/2
                let rect = CGRect(x:(size.width-width)/2,y:below ? size.height-21-height : 4,width:width,height:height)
                context.fill(Path(roundedRect:rect.insetBy(dx:-5,dy:-2),cornerRadius:4),with:.color(StudioStyle.surface.opacity(0.98)))
                context.draw(text,in:rect)
            }
        }
        .background(StudioStyle.surface,in:RoundedRectangle(cornerRadius:5)).overlay(RoundedRectangle(cornerRadius:5).stroke(StudioStyle.line))
        .contentShape(Rectangle())
        .onContinuousHover {phase in switch phase {case .active(let p): hover=p; case .ended: hover=nil}}
        .onDisappear {hover=nil}
        .studioPointer(drag: move == nil ? nil : .closedHand) {point,_ in
            switch axis.target(at:drag?.startLocation ?? point) {
            case .point: return drag == nil ? .openHand : .closedHand
            case .add: return .crosshair
            case .occupied, nil: return nil
            }
        }
        .gesture(DragGesture(minimumDistance:2)
            .updating($drag) {value,state,_ in state=value}
            .onEnded {value in
                guard let change=axis.moved(from:value.startLocation,to:value.location) else {return}
                var updated=points
                updated[change.index]=change.point
                points=updated.sorted {$0.beat<$1.beat}
            })
        .onTapGesture(count:2) {point in
            guard case .add(let newPoint)=axis.target(at:point) else {return}
            points=(points+[newPoint]).sorted {$0.beat<$1.beat}
        }
        .accessibilityLabel(L("速度图", "Tempo Map"))
        .help(L("双击空白添加速度点，拖动实心点调整拍位与速度。空心圈表示默认速度。", "Double-click an empty area to add a tempo point. Drag a solid point to change its beat and tempo. The open circle shows the default tempo."))
    }}
}
