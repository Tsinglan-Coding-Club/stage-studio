import SwiftUI

/// 播放头、悬停和选择都不会改变排版。长谱只实例化可见谱行的绘图与手势。
private final class ScorePageCache: ObservableObject {
    private var page: ScorePageLayout?
    private var width = 0.0, zoom = 0.0
    func layout(parts: [ScorePageLayout.Part], meter: Int, width: Double, zoom: Double) -> ScorePageLayout {
        if let page, self.width == width, self.zoom == zoom, page.meter == meter, page.parts == parts { return page }
        let fresh = ScorePageLayout(parts: parts, meter: meter, width: width, zoom: zoom)
        page = fresh
        self.width = width
        self.zoom = zoom
        return fresh
    }
}

struct ScorePageState {
    let player, bar: Int
    let selected: Int?
    let range: ClosedRange<Int>?
    let play: ScorePosition?
    let input: RhythmNote?
    let cursor: Double
    let zoom: Double
}

enum ScorePageAction {
    case select(ScorePageLayout.Hit, extend: Bool)
    case write(ScorePageLayout.Hit)
    case pitch(ScorePageLayout.Hit, Int)
    case range(Int, Int)
}

struct ScorePage<MenuContent: View>: View {
    let parts: [ScorePageLayout.Part]
    let meter: Int
    let state: ScorePageState
    let perform: (ScorePageAction) -> Void
    @ViewBuilder let menu: (Int, Int, Int?) -> MenuContent
    @StateObject private var cache = ScorePageCache()
    @State private var dragRange: ClosedRange<Int>?

    var body: some View {
        GeometryReader { geo in
            let width = max(120, floor(geo.size.width) - 30)
            let page = cache.layout(parts: parts, meter: meter, width: width, zoom: state.zoom)
            let system = page.systemID(for: state.bar)
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(page.systems) { row in
                            let view = ScoreSystemView(page: page, row: row, state: state, perform: perform, menu: menu, dragRange: $dragRange)
                            Group {
                                if row.width > width + 1 {
                                    ScrollView(.horizontal) { view }.frame(width: width)
                                } else {
                                    view
                                }
                            }.id(row.id)
                        }
                    }
                    .padding(.vertical, 10)
                    .frame(width: width, alignment: .topLeading)
                    .frame(minHeight: max(0, geo.size.height - 20), alignment: .topLeading)
                    .padding(.horizontal, 7)
                    .background(StudioStyle.surface)
                    .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                    .padding(.vertical, 9)
                }
                .onChange(of: system, initial: true) { _, row in
                    if let row { proxy.scrollTo(row) }
                }
            }
        }
        .background(StudioStyle.base)
        .accessibilityLabel(L("连续乐谱", "Continuous score"))
    }
}

private struct ScoreSystemView<MenuContent: View>: View {
    typealias Hit = ScorePageLayout.Hit
    typealias Staff = ScorePageLayout.Staff
    let page: ScorePageLayout
    let row: ScorePageLayout.System
    let state: ScorePageState
    let perform: (ScorePageAction) -> Void
    @ViewBuilder let menu: (Int, Int, Int?) -> MenuContent
    @Binding var dragRange: ClosedRange<Int>?
    @State private var hover: Hit?
    @GestureState private var drag: DragGesture.Value?
    private var s: Double { row.spacing }
    private var ensemble: Bool { page.parts.count > 1 }
    private let ink = StudioStyle.adaptive("#171B21", "#F4F5F7")
    private let accent = StudioStyle.accent

    private func hit(_ point: CGPoint) -> Hit? { row.hit(point, parts: page.parts) }

    var body: some View {
        Canvas { context, _ in draw(context) }
            .frame(width: row.width, height: row.height)
            .overlay(alignment: .topLeading) {
                ForEach(row.staves) { staff in
                    ForEach(row.measures) { bar in
                        if let part = page.parts.first(where: { $0.player == staff.id }), part.bars.indices.contains(bar.id) {
                            let note = hover?.bar == bar.id && hover?.player == staff.id ? hover?.note : nil
                            Color.clear.frame(width: bar.width, height: staff.bottom - staff.top)
                                .contentShape(Rectangle())
                                .contextMenu { menu(staff.id, bar.id, note) }
                                .accessibilityElement()
                                .accessibilityLabel(L("玩家 \(staff.id + 1) 第 \(bar.id + 1) 小节", "Player \(staff.id + 1), bar \(bar.id + 1)"))
                                .accessibilityAction {
                                    if let target = hit(CGPoint(x: bar.x(0), y: staff.middle)) { perform(.select(target, extend: false)) }
                                }
                                .offset(x: bar.left, y: staff.top)
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .studioPointer(drag: drag == nil ? nil : .resizeVertical) { point, _ in
                guard let target = hit(point) else { return .arrow }
                if state.input != nil && target.player == state.player && !target.header { return .pencil }
                return target.note == nil ? .pointingHand : .resizeVertical
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): hover = hit(point)
                case .ended: hover = nil
                }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .updating($drag) { value, drag, _ in drag = value }
                .onChanged { value in
                    guard let start = hit(value.startLocation), start.player == state.player,
                          start.header || state.input == nil, start.note == nil || abs(value.translation.width) > 12,
                          let end = page.dragEnd(from: row, at: value.location), end.player == start.player,
                          end.bar != start.bar else { dragRange = nil; return }
                    dragRange = min(start.bar, end.bar)...max(start.bar, end.bar)
                }
                .onEnded { value in
                    defer { dragRange = nil }
                    guard let start = hit(value.startLocation) else { return }
                    let shift = NSEvent.modifierFlags.contains(.shift)
                    if shift || start.player != state.player {
                        perform(.select(start, extend: shift))
                    } else if !start.header, state.input != nil {
                        perform(.write(start))
                    } else if (start.note == nil || abs(value.translation.width) > 12),
                              let end = page.dragEnd(from: row, at: value.location), end.bar != start.bar, end.player == start.player {
                        perform(.range(start.bar, end.bar))
                    } else if let pitch = dragPitch(value, start) {
                        perform(.pitch(start, pitch))
                    } else {
                        perform(.select(start, extend: false))
                    }
                })
            .onChange(of: drag == nil) { _, ended in if ended { dragRange = nil } }
    }

    private func dragPitch(_ value: DragGesture.Value, _ start: Hit) -> Int? {
        guard dragRange == nil, abs(value.translation.height) >= 4, let index = start.note, state.input == nil,
              let part = page.parts.first(where: { $0.player == start.player }),
              part.bars.indices.contains(start.bar), part.bars[start.bar].indices.contains(index) else { return nil }
        let note = part.bars[start.bar][index]
        guard !note.isRest else { return nil }
        return ScoreEditing.pitch(note.midiPitch, verticalDelta: value.translation.height, pixelsPerSemitone: s * 0.42)
    }

    private func draw(_ c: GraphicsContext) {
        if ensemble { drawUnisons(c) }
        for (staff, part) in zip(row.staves, page.parts) {
            let active = state.player == staff.id
            let staffInk = active ? ink : ink.opacity(0.72)
            let extent = staff.pitched ? 2.0 : 1.1
            let top = staff.middle - extent * s, bottom = staff.middle + extent * s
            let lastX = row.measures.last(where: { part.bars.indices.contains($0.id) })?.right
            guard let lastX else { continue }
            let lines = staff.pitched ? -2...2 : 0...0
            for i in lines {
                let y = staff.middle + Double(i) * s
                line(c, row.left, y, lastX, y, staffInk.opacity(0.62), s * 0.085)
            }
            if ensemble {
                let name = Text(["A","B","C"][staff.id]).font(.system(size: 13, weight: .semibold))
                    .foregroundColor(active ? accent : StudioStyle.muted)
                c.draw(name, at: CGPoint(x: row.left / 2, y: staff.middle))
            }
            drawClef(c, staff: staff, ink: staffInk)
            line(c, row.left, top, row.left, bottom, staffInk, s * 0.12)
            for (column, bar) in row.measures.enumerated() where part.bars.indices.contains(bar.id) {
                let current = active && state.bar == bar.id
                let notes = part.bars[bar.id]
                let valid = abs(notes.reduce(0) { $0 + $1.beats } - Double(page.meter)) < 1e-8
                if active && (dragRange ?? state.range)?.contains(bar.id) == true {
                    let rect = CGRect(x: bar.left, y: staff.top + 1.9*s, width: bar.width, height: staff.bottom - staff.top - 2.25*s)
                    c.fill(Path(rect), with: .color(accent.opacity(0.12)))
                    c.stroke(Path(rect), with: .color(accent.opacity(0.7)), lineWidth: 1.2)
                }
                if !ensemble || staff.id == page.parts.first(where: { $0.bars.indices.contains(bar.id) })?.player {
                    let color = !valid ? StudioStyle.danger : state.bar == bar.id ? accent : StudioStyle.faint
                    let label = Text("\(bar.id + 1)").font(.system(size: min(14, max(10, s)), weight: state.bar == bar.id ? .bold : .regular)).foregroundColor(color)
                    c.draw(label, at: CGPoint(x: bar.left + 0.4*s, y: staff.top + 1.1*s), anchor: .leading)
                }
                if !valid {
                    line(c, bar.left+2, bottom+s, bar.right-2, bottom+s, StudioStyle.danger, 1.5)
                }
                let final = bar.id + 1 == part.bars.count
                if final { line(c, bar.right - 0.52*s, top, bar.right - 0.52*s, bottom, staffInk, s * 0.13) }
                line(c, bar.right, top, bar.right, bottom, staffInk, s * (final ? 0.36 : 0.115))
                var display = notes
                if let drag, let target = hit(drag.startLocation), target.player == staff.id, target.bar == bar.id,
                   let index = target.note, let pitch = dragPitch(drag, target) {
                    display[index].midiPitch = pitch
                    display[index].pitched = true
                    c.draw(Text(ScoreEditing.pitchName(pitch)).font(.caption.bold()).foregroundColor(accent),
                           at: CGPoint(x: bar.x(target.beat), y: staff.top + s))
                }
                let continuation = bar.id > 0 && part.bars[bar.id-1].last?.tieToNext == true
                let layout = ScoreEngraving(notes: display, pitched: staff.pitched, middleY: staff.middle, spacing: s,
                                            positions: bar.centers(notes), continuing: continuation)
                let hot = hover?.player == staff.id && hover?.bar == bar.id ? hover : nil
                let selected = current ? state.selected : nil
                let highlighted = selected ?? (state.input == nil ? hot?.note : nil)
                let fromPrevious = column == 0 && continuation
                let next = row.measures.indices.contains(column + 1) ? row.measures[column+1].x(0) : bar.right
                let nextY = part.bars.indices.contains(bar.id + 1) ? part.bars[bar.id + 1].first.map {
                    ScoreEngraving.y(for: $0, pitched: staff.pitched, middleY: staff.middle, spacing: s)
                } : nil
                layout.draw(context: c, ink: staffInk, selected: highlighted, accent: accent,
                            leadingTie: fromPrevious ? bar.left : nil, trailingX: next, nextY: nextY)
                if active {
                    if let input = state.input {
                        if current {
                            let x = min(bar.right - 2, bar.x(state.cursor) - 0.9*s)
                            line(c, x, staff.middle-4.1*s, x, staff.middle + (staff.pitched ? 3.8 : 2.0)*s, accent, 2)
                        }
                        if let hot, !hot.header {
                            let beat = ScoreInputSnap.beat(hot.beat, meter: page.meter, denominator: input.denominator, dots: input.dots)
                            var ghost = input
                            if let pitch = hot.pitch { ghost.midiPitch = pitch; ghost.pitched = true }
                            let preview = ScoreEngraving(notes: [ghost], pitched: staff.pitched, middleY: staff.middle,
                                                         spacing: s, positions: [bar.x(beat)])
                            preview.draw(context: c, ink: accent.opacity(0.64))
                        }
                    }
                    if let play = state.play, play.sourceBar == bar.id {
                        let x = bar.x(play.beatInBar)
                        line(c, x, staff.middle-4.4*s, x, staff.middle+2.5*s, StudioStyle.teal, 2)
                    }
                }
            }
        }
    }

    private func drawClef(_ c: GraphicsContext, staff: Staff, ink: Color) {
        let code = staff.pitched ? 0xE050 : 0xE069
        let bounds = ScoreMusicFont.bounds(code, spacing: s)
        let origin = row.left + 1.9*s - bounds.midX
        c.fill(ScoreMusicFont.path(code, x: origin, y: staff.middle + (staff.pitched ? s : 0), spacing: s), with: .color(ink))
        guard row.id == 0 else { return }
        let center = CGPoint(x: row.left + (page.meter >= 10 ? 5.55 : 4.9)*s, y: staff.middle)
        ScoreMusicFont.drawMeter(page.meter, in: c, center: center, spacing: s, ink: ink)
    }

    private func drawUnisons(_ c: GraphicsContext) {
        guard let top = row.staves.first?.middle, let bottom = row.staves.last?.middle else { return }
        for bar in row.measures {
            var onsets: Set<Double>?
            for part in page.parts {
                let attacks = ScoreEnsembleOnsets.beats(in: part.bars, bar: bar.id)
                onsets = onsets?.intersection(attacks) ?? attacks
            }
            for beat in onsets ?? [] {
                let x = bar.x(beat)
                var path = Path()
                path.move(to: CGPoint(x:x,y:top - 3.8*s))
                path.addLine(to: CGPoint(x:x,y:bottom + 1.2*s))
                c.stroke(path, with: .color(StudioStyle.amber.opacity(0.46)), style: StrokeStyle(lineWidth: 1.2, dash: [3,3]))
            }
        }
    }

    private func line(_ context: GraphicsContext, _ x: Double, _ y: Double, _ endX: Double, _ endY: Double, _ color: Color, _ width: Double) {
        var path = Path()
        path.move(to: CGPoint(x: x, y: y))
        path.addLine(to: CGPoint(x: endX, y: endY))
        context.stroke(path, with: .color(color), lineWidth: width)
    }
}
