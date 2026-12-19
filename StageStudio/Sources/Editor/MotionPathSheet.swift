import AppKit
import SwiftUI

/// 面板持有草稿。选段、拖杆、预览和取消均不写入文稿。
struct MotionPathEdit {
    private let document: UUID
    private let pageID: UUID
    let source: StageLayer
    let initial: MotionPathDraft

    init?(model: EditorStore) {
        guard let layer = model.layer, MotionPathSheet.canEdit(layer), model.canStructure,
              !model.hasMultipleLayers, !model.editingGame, !model.showPageBrowser else { return nil }
        document = model.documentID
        pageID = model.pageID
        source = layer
        let length = TimelineEditing.length(layer, page: model.page, durations: model.assets.durations)
        initial = MotionPathDraft(layer: layer, length: length, playhead: model.playhead)
    }

    func current(in model: EditorStore) -> Bool {
        model.documentID == document && model.pageID == pageID && model.layer == source
            && model.activeSheet == .motionPath && model.canStructure
            && !model.hasMultipleLayers && !model.editingGame && !model.showPageBrowser
    }

    @discardableResult func apply(_ draft: MotionPathDraft, to model: EditorStore) -> Bool {
        guard current(in: model), draft.layer.id == source.id, draft.valid,
              let i = model.page.layers.firstIndex(where: { $0.id == source.id }) else { return false }
        guard draft.layer != initial.layer else { return true }
        let updated = draft.layer
        model.updatePage(L("编辑运动路径与曲线", "Edit Motion Path and Easing")) { page in
            page.layers[i].transform = updated.transform
            page.layers[i].keyframes = updated.keyframes
        }
        return true
    }
}

enum MotionPathHandle: CaseIterable, Hashable {
    case start, end, first, second
    var title: String {
        switch self {
        case .start: return L("起点", "Start")
        case .end: return L("终点", "End")
        case .first: return L("控制点 1", "Control 1")
        case .second: return L("控制点 2", "Control 2")
        }
    }
    var mark: String {
        switch self { case .start: return "A"; case .end: return "B"; case .first: return "1"; case .second: return "2" }
    }
    var color: Color {
        switch self { case .start, .first: return Color(hex: "#08776D"); case .end, .second: return StudioStyle.accent }
    }
}

struct MotionPathDraft {
    private(set) var layer: StageLayer
    private(set) var index: Int
    private(set) var time: Double
    private let length: Double
    private static let gap = 0.01

    init(layer: StageLayer, length: Double, playhead: Double) {
        var sorted = layer
        sorted.keyframes.sort { $0.time < $1.time }
        self.layer = sorted
        self.length = min(86400, max(0.001, length))
        let local = max(0, playhead - layer.start)
        let frames = sorted.keyframes
        index = frames.firstIndex { $0.time > 0 && $0.time >= local - 1e-9 } ?? max(0, frames.count - 1)
        let end = max(self.length, frames.last?.time ?? 0)
        time = min(end, local)
    }
    var valid: Bool {
        layer.transform.valid && layer.keyframes.allSatisfy { (0...86400).contains($0.time) && $0.transform.valid && $0.motionValid }
    }
    var frame: LayerKeyframe? { layer.keyframes.indices.contains(index) ? layer.keyframes[index] : nil }
    var previousTime: Double { index > 0 ? layer.keyframes[index - 1].time : 0 }
    var previousPose: StageTransform { index > 0 ? layer.keyframes[index - 1].transform : layer.transform }
    var hasSegment: Bool { (frame?.time ?? 0) > previousTime }
    var playLength: Double { max(length, layer.keyframes.last?.time ?? 0) }
    var lastTime: Double { layer.keyframes.last?.time ?? 0 }
    var limit: Double { layer.duration > 0 ? layer.duration : 86400 }
    var curve: LayerCurve { frame?.curve ?? .linear }
    var canAppend: Bool { lastTime + Self.gap <= limit }
    var canInsert: Bool {
        time >= Self.gap && time <= limit && !layer.keyframes.contains { abs($0.time - time) < Self.gap - 1e-9 }
    }
    var timeRange: ClosedRange<Double> {
        guard let frame else { return 0...0 }
        let lower = min(frame.time, previousTime + Self.gap)
        let next = index + 1
        let upper = layer.keyframes.indices.contains(next) ? min(limit, layer.keyframes[next].time - Self.gap) : limit
        return lower...max(frame.time, upper)
    }
    var segmentFraction: Double? {
        guard let frame, hasSegment, time >= previousTime, time <= frame.time else { return nil }
        return (time - previousTime) / (frame.time - previousTime)
    }
    mutating func seek(_ value: Double) {
        if value.isFinite { time = max(0, min(playLength, value)) }
    }
    mutating func select(_ newIndex: Int) {
        guard layer.keyframes.indices.contains(newIndex) else { return }
        index = newIndex
        time = layer.keyframes[index].time
    }
    mutating func retime(_ value: Double) {
        guard frame != nil, value.isFinite else { return }
        let range = timeRange
        time = min(range.upperBound, max(range.lowerBound, value))
        layer.keyframes[index].time = time
    }
    @discardableResult mutating func insert() -> Bool {
        guard canInsert, let id = layer.insertMotionKeyframe(at: time),
              let newIndex = layer.keyframes.firstIndex(where: { $0.id == id }) else { return false }
        select(newIndex)
        return true
    }
    /// 给尚未设置移动的图层一个可直接拖拽的终点，也可从已有末帧接一段。
    mutating func appendMove() {
        guard canAppend else { return }
        let nextTime = min(limit, lastTime + 1)
        guard layer.insertMotionKeyframe(at: nextTime) != nil else { return }
        select(layer.keyframes.count - 1)
        let x = layer.keyframes[index].transform.x
        layer.keyframes[index].transform.x = x + (x <= 1280 ? 320 : -320)
    }
    mutating func remove() {
        guard frame != nil else { return }
        layer.keyframes.remove(at: index)
        index = max(0, min(index, layer.keyframes.count - 1))
        time = frame?.time ?? 0
    }
    mutating func setCurve(_ value: LayerCurve) {
        let adjusted = value.editable
        guard hasSegment, adjusted.valid, let frame else { return }
        layer.keyframes[index].curve = adjusted == .linear ? nil : adjusted
        if time <= previousTime || time >= frame.time {
            time = previousTime + (frame.time - previousTime) * 0.4
        }
    }
    mutating func bend(_ enabled: Bool) {
        guard hasSegment, let frame, (frame.path != nil) != enabled else { return }
        guard enabled else { layer.keyframes[index].path = nil; return }
        let a = previousPose, b = frame.transform
        let dx = b.x - a.x, dy = b.y - a.y, distance = hypot(dx, dy)
        let lift = min(260, max(135, distance / 3))
        let horizontal = abs(dx) >= abs(dy)
        let x = horizontal ? 0 : (a.x + b.x < 2560 ? lift : -lift)
        let y = horizontal ? (a.y + b.y < 800 ? lift : -lift) : 0
        let loop = distance < 50 ? 210.0 : 0
        layer.keyframes[index].path = LayerPath(dx1: dx/3 + x + loop, dy1: dy/3 + y,
                                                 dx2: -dx/3 + x - loop, dy2: -dy/3 + y)
    }
    func location(_ handle: MotionPathHandle) -> CGPoint? {
        guard let frame else { return nil }
        let a = CGPoint(x: previousPose.x, y: previousPose.y)
        let b = CGPoint(x: frame.transform.x, y: frame.transform.y)
        switch handle {
        case .start: return hasSegment ? a : nil
        case .end: return b
        case .first: return hasSegment ? frame.path?.controls(from: a, to: b).0 : nil
        case .second: return hasSegment ? frame.path?.controls(from: a, to: b).1 : nil
        }
    }
    mutating func move(_ handle: MotionPathHandle, to point: CGPoint) {
        guard let frame, location(handle) != nil, point.x.isFinite, point.y.isFinite else { return }
        let x = min(1_000_000, max(-1_000_000, Double(point.x)))
        let y = min(1_000_000, max(-1_000_000, Double(point.y)))
        switch handle {
        case .start:
            if index == 0 {
                layer.transform.x = x
                layer.transform.y = y
            } else {
                layer.keyframes[index-1].transform.x = x
                layer.keyframes[index-1].transform.y = y
            }
            time = previousTime
        case .end:
            layer.keyframes[index].transform.x = x
            layer.keyframes[index].transform.y = y
            time = frame.time
        case .first:
            let origin = previousPose
            layer.keyframes[index].path?.dx1 = x - origin.x
            layer.keyframes[index].path?.dy1 = y - origin.y
            time = previousTime + (frame.time - previousTime) / 3
        case .second:
            layer.keyframes[index].path?.dx2 = x - frame.transform.x
            layer.keyframes[index].path?.dy2 = y - frame.transform.y
            time = previousTime + (frame.time - previousTime) * 2 / 3
        }
    }
}

struct MotionPathSheet: View {
    @ObservedObject var model: EditorStore
    @State private var edit: MotionPathEdit?
    @Environment(\.dismiss) private var dismiss

    init(model: EditorStore) {
        self.model = model
        _edit = State(initialValue: MotionPathEdit(model: model))
    }
    nonisolated static func canEdit(_ layer: StageLayer?) -> Bool {
        guard let layer else { return false }
        return !layer.locked && !layer.kind.isAudio && layer.kind != .game
    }
    var body: some View {
        if let edit {
            MotionPathEditor(model: model, edit: edit)
        } else {
            VStack(spacing: 17) {
                Text(L("请选中未锁定的文字、图片或视频图层。", "Select an unlocked text, image or video layer."))
                Button(L("关闭", "Close")) { model.closeEditingTool(dismiss) }.keyboardShortcut(.cancelAction)
            }.padding(24)
        }
    }
}

private struct MotionPathEditor: View {
    let model: EditorStore
    let edit: MotionPathEdit
    @State private var draft: MotionPathDraft
    @State private var background = true
    @State private var guides = true
    @State private var playback: Preview?
    @Environment(\.dismiss) private var dismiss

    private struct Preview {
        let started: Double
        let offset: Double
        let end: Double
    }
    init(model: EditorStore, edit: MotionPathEdit) {
        self.model = model
        self.edit = edit
        _draft = State(initialValue: edit.initial)
    }
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private var current: Bool { edit.current(in: model) }
    private var playing: Bool { playback != nil }

    private func play(segment: Bool) {
        let end = segment ? draft.frame?.time ?? 0 : draft.lastTime
        let start = segment ? draft.previousTime : (draft.time >= end ? 0 : draft.time)
        guard end > start else { return }
        draft.seek(start)
        playback = Preview(started: now, offset: start, end: end)
    }
    private func seek(_ value: Double) {
        playback = nil
        draft.seek(value)
    }
    private func previewFrame() -> RenderFrame {
        var item = draft.layer
        item.hidden = false
        var page = model.page
        if background, let index = page.layers.firstIndex(where: { $0.id == item.id }) {
            page.layers[index] = item
        } else {
            page = StagePage(background: "#182534", layers: [item])
        }
        return model.assets.editFrame(model.project.resolvedPage(page), time: item.start + draft.time)
    }
    var body: some View {
        VStack(spacing: 0) {
            header
            Line()
            ScrollView {
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        MotionPathStage(frame: previewFrame(), draft: draft, guides: guides) { handle, point in
                            playback = nil
                            draft.move(handle, to: point)
                        }.aspectRatio(model.toolTab == nil ? 2.74 : 3.05, contentMode: .fit)
                            .frame(minHeight: 198, maxHeight: model.toolTab == nil ? 198 : 540)
                        transport
                        lineEditor
                    }.frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 13) {
                        frameControls
                        if draft.hasSegment {
                            Line()
                            MotionTimingEditor(curve: draft.curve, progress: draft.segmentFraction) { curve in
                                playback = nil
                                draft.setCurve(curve)
                            }
                        } else { startPrompt }
                    }.padding(15).frame(width: 313, alignment: .leading)
                        .background(StudioStyle.panel, in: RoundedRectangle(cornerRadius: 9))
                }.padding(.horizontal, 19).padding(.vertical, 14)
            }
            Line()
            footer
        }
        .font(.system(size: 12.5)).studioToolSize(model: model, width: 922, height: 624).studioPanel()
        .onChange(of: model.toolIsActive) { _, active in if !active { playback = nil } }
        .onChange(of: draft.layer) { _, layer in
            if let tab = model.toolTab, let index = tab.source.layers.firstIndex(where: { $0.id == layer.id }) {
                var page = tab.source
                page.layers[index] = layer
                tab.checkpoint(page)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .studioSubmitTool)) { event in
            if event.object as? EditorStore === model && model.toolIsActive { applyDraft() }
        }
        .task(id: playback?.started) {
            while let run = playback, !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 16_666_667) } catch { return }
                guard !Task.isCancelled, playback?.started == run.started, current else { return }
                let time = run.offset + (now - run.started)
                draft.seek(min(run.end, time))
                if time >= run.end { playback = nil }
            }
        }
        .onDisappear { playback = nil }
    }
    private var header: some View {
        HStack(spacing: 14) {
            Text(L("运动路径与曲线", "Motion Path & Easing")).font(.system(size: 17, weight: .semibold))
            Line(vertical: true).frame(height: 17)
            Label(edit.source.name, systemImage: edit.source.kind.icon)
                .lineLimit(1).truncationMode(.middle).foregroundStyle(StudioStyle.muted).help(edit.source.name)
            Spacer()
            Toggle(L("整页背景", "Show Slide"), isOn: $background)
                .help(L("关闭后只看当前图层。", "Turn off to isolate this layer."))
            Toggle(L("路径与控制杆", "Show Path"), isOn: $guides)
                .help(L("隐藏辅助线以查看动画。", "Hide guides to see the animation."))
            Button(L("复原", "Revert")) {
                playback = nil
                draft = edit.initial
            }.buttonStyle(StudioButtonStyle(compact: true)).disabled(draft.layer == edit.initial.layer)
                .help(L("放弃本次面板内的所有修改。", "Undo all changes made in this panel."))
        }.toggleStyle(.checkbox).padding(.horizontal, 19).frame(height: 53).background(StudioStyle.panel)
    }
    private var transport: some View {
        HStack(spacing: 6) {
            GlyphButton(icon: "backward.end.fill", hint: L("回到图层起点", "Rewind to layer start")) { seek(0) }
            GlyphButton(icon: playing ? "pause.fill" : "play.fill",
                        hint: playing ? L("暂停", "Pause") : L("预览全部路径", "Play Entire Path"), active: playing) {
                if playing { playback = nil } else { play(segment: false) }
            }.disabled(draft.lastTime <= 0)
            VStack(spacing: 0) {
                Slider(value: Binding(get: { draft.time }, set: seek), in: 0...draft.playLength,
                       onEditingChanged: { if $0 { playback = nil } })
                    .accessibilityLabel(L("图层局部时间", "Layer time"))
                    .help(L("拖动预览，时间从图层开始算起。", "Drag to preview. Time is relative to the layer start."))
                MotionKeyframeStrip(draft: $draft) { playback = nil }.frame(height: 15)
            }
            NumericBox(label: L("时间", "Time"), value: Binding(get: { draft.time }, set: seek),
                       range: 0...draft.playLength, suffix: L("秒", "s"), digits: 3).frame(width: 119)
            Button(L("播放本段", "Play Segment")) { play(segment: true) }
                .buttonStyle(StudioButtonStyle(compact: true)).disabled(!draft.hasSegment)
        }
    }
    private var frameControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                SectionHeader(name: L("目标关键帧", "Destination Keyframe"), icon: "diamond.fill")
                Spacer()
                GlyphButton(icon: "chevron.left", hint: L("上一关键帧", "Previous Keyframe"), size: 23) {
                    playback = nil
                    draft.select(draft.index - 1)
                }.disabled(draft.index == 0)
                GlyphButton(icon: "chevron.right", hint: L("下一关键帧", "Next Keyframe"), size: 23) {
                    playback = nil
                    draft.select(draft.index + 1)
                }.disabled(draft.index + 1 >= draft.layer.keyframes.count)
            }
            if let frame = draft.frame {
                HStack(spacing: 7) {
                    Picker(L("关键帧", "Keyframe"), selection: Binding(get: { draft.index }, set: { index in
                        playback = nil
                        draft.select(index)
                    })) {
                        ForEach(Array(draft.layer.keyframes.enumerated()), id: \.element.id) { index, frame in
                            Text("#\(index + 1)   " + studioTime(frame.time)).tag(index)
                        }
                    }.labelsHidden().frame(maxWidth: .infinity)
                    NumericBox(label: L("到达", "At"), value: Binding(get: { draft.frame?.time ?? frame.time }, set: { value in
                        playback = nil
                        draft.retime(value)
                    }), range: draft.timeRange, suffix: L("秒", "s"), digits: 3).frame(width: 119)
                        .help(L("相对图层起点。不能跨越相邻关键帧。", "Relative to layer start. Cannot cross an adjacent keyframe."))
                    GlyphButton(icon: "trash", hint: L("移除目标关键帧", "Remove Destination Keyframe"), size: 21) {
                        playback = nil
                        draft.remove()
                    }
                }
                if draft.hasSegment {
                    let seconds = String(format: "%.3f", frame.time - draft.previousTime)
                    let span = "\(studioTime(draft.previousTime))  →  \(studioTime(frame.time))   ·   \(seconds)" + L(" 秒", " s")
                    Text(span)
                        .monospacedDigit().foregroundStyle(StudioStyle.muted)
                }
            }
        }
    }
    private var startPrompt: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(L("添加一段移动，然后在舞台上拖动起点 A 和终点 B。还可以拖动播放头，在指定时刻插入关键帧。",
                   "Add a move, then drag start A and end B on the stage. To insert a keyframe at a specific time, move the playhead."))
                .fixedSize(horizontal: false, vertical: true).lineSpacing(3).foregroundStyle(StudioStyle.muted)
            Button(L("添加一段移动", "Add a Move")) { appendMove() }
                .buttonStyle(StudioButtonStyle(primary: true, compact: true)).disabled(!draft.canAppend)
                .help(appendHint)
        }
    }
    private var appendHint: String {
        L("在路径末尾向左或向右移动 320，默认用时 1 秒，可拖动终点调整。",
          "Append a 320-unit horizontal move lasting up to 1 s. Drag its endpoint to adjust.")
    }
    private func appendMove() {
        playback = nil
        guides = true
        draft.appendMove()
    }
    private var lineEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Line()
            HStack(spacing: 8) {
                SectionHeader(name: L("运动路径", "Motion Path"), icon: "point.topleft.down.curvedto.point.bottomright.up")
                if draft.hasSegment {
                    Picker(L("路径类型", "Path Type"), selection: Binding(get: { draft.frame?.path != nil }, set: { value in
                        playback = nil
                        guides = true
                        draft.bend(value)
                    })) {
                        Text(L("直线", "Straight")).tag(false)
                        Text(L("曲线", "Curved")).tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 146)
                }
                Spacer(minLength: 3)
                Button(L("在此加点", "Insert Here")) {
                    playback = nil
                    guides = true
                    draft.insert()
                }.buttonStyle(StudioButtonStyle(compact: true)).disabled(!draft.canInsert)
                    .help(L("在播放头添加关键帧，与相邻关键帧至少间隔 0.01 秒。", "Insert at the playhead, at least 0.01 s from adjacent keyframes."))
                Button(L("追加移动", "Add Move")) { appendMove() }
                    .buttonStyle(StudioButtonStyle(compact: true)).disabled(!draft.canAppend).help(appendHint)
            }
            if draft.frame != nil {
                HStack(alignment: .top, spacing: 15) {
                    VStack(spacing: 7) {
                        pointRow(.start)
                        pointRow(.end)
                    }
                    if draft.frame?.path != nil && draft.hasSegment {
                        VStack(spacing: 7) {
                            pointRow(.first)
                            pointRow(.second)
                        }
                    } else {
                        Text(L("位置为图层中心的舞台坐标。修改共享端点也会改变相邻路径。",
                               "Positions use the layer’s center. Moving a shared endpoint also changes the adjoining segment."))
                            .studioText().frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if draft.hasSegment {
                    Text(L("拖动 A、B 调整位置。选择曲线后，拖动 1、2 调整弯度。",
                           "Drag A and B to move the endpoints. Choose Curved and drag 1 and 2 to bend the path.")).studioText()
                }
            }
        }
    }
    @ViewBuilder private func pointRow(_ handle: MotionPathHandle) -> some View {
        if let point = draft.location(handle) {
            HStack(spacing: 6) {
                Text(handle.mark).font(.system(size: 12, weight: .bold)).foregroundStyle(handle.color).frame(width: 15)
                    .help(handle.title)
                NumericBox(label: "X", value: coordinate(handle, point, true)).accessibilityLabel(handle.title + " X")
                NumericBox(label: "Y", value: coordinate(handle, point, false)).accessibilityLabel(handle.title + " Y")
            }
        }
    }
    private func coordinate(_ handle: MotionPathHandle, _ point: CGPoint, _ horizontal: Bool) -> Binding<Double> {
        Binding(get: {
            let p = draft.location(handle) ?? point
            return horizontal ? p.x : p.y
        }, set: { value in
            guard var p = draft.location(handle) else { return }
            playback = nil
            if horizontal { p.x = value } else { p.y = value }
            draft.move(handle, to: p)
        })
    }
    private func applyDraft() {
        playback = nil
        if edit.apply(draft, to: model) { model.closeEditingTool(dismiss, apply: true) }
    }
    private var footer: some View {
        HStack(spacing: 10) {
            if !current || !draft.valid {
                Text(L("图层已变化或参数无效。请取消后重新打开。", "The layer changed or contains invalid values. Cancel and reopen."))
                    .foregroundStyle(StudioStyle.danger)
            } else if draft.layer.hidden {
                Text(L("此图层已隐藏，编辑期间临时显示。", "This hidden layer is visible only in this preview."))
                    .foregroundStyle(StudioStyle.amber)
            } else if draft.lastTime > draft.limit {
                Text(L("部分关键帧超出图层时长，放映时无法看到。", "Some keyframes fall beyond the layer duration and won’t appear during playback."))
                    .foregroundStyle(StudioStyle.amber)
            } else {
                Text(L("静音预览关键帧，视频使用封面。完成后可一次撤销。", "Muted keyframe preview with video posters. Undo all changes in one step."))
                    .foregroundStyle(StudioStyle.muted)
            }
            Spacer()
            Button(L("取消", "Cancel")) { model.closeEditingTool(dismiss) }.buttonStyle(StudioButtonStyle()).keyboardShortcut(.cancelAction)
            Button(L("完成", "Done")) {
                playback = nil
                NSApp.keyWindow?.makeFirstResponder(nil)
                applyDraft()
            }.buttonStyle(StudioButtonStyle(primary: true)).keyboardShortcut(.defaultAction).disabled(!current || !draft.valid)
        }.font(.system(size: 12)).padding(.horizontal, 19).frame(height: 55).background(StudioStyle.panel)
    }
}

/// 上方原生滑块用于定位，下方菱形用于直接改时。拖动末帧时固定时间比例。
private struct MotionKeyframeStrip: View {
    @Binding var draft: MotionPathDraft
    let pause: () -> Void
    private struct Drag {
        let index: Int?
        let time: Double
        let length: Double
    }
    @State private var drag: Drag?

    private func hit(_ x: CGFloat, scale: Double) -> Int? {
        let frames = draft.layer.keyframes
        func distance(_ index: Int) -> Double { abs(8 + frames[index].time * scale - x) }
        guard let index = frames.indices.min(by: { distance($0) < distance($1) }),
              distance(index) <= 7 else { return nil }
        return index
    }
    var body: some View {
        GeometryReader { geo in
            let length = drag?.length ?? draft.playLength
            let scale = max(1, Double(geo.size.width) - 16) / length
            Canvas { context, size in
                let y = size.height / 2
                if let frame = draft.frame {
                    let start = draft.previousTime
                    let segment = CGRect(x: 8 + start * scale, y: y - 1, width: (frame.time - start) * scale, height: 2)
                    context.fill(Path(segment), with: .color(StudioStyle.accent.opacity(0.45)))
                }
                for (i, frame) in draft.layer.keyframes.enumerated() {
                    let x = 8 + frame.time * scale
                    let r: CGFloat = i == draft.index ? 5.5 : 4
                    var mark = Path()
                    mark.move(to: CGPoint(x: x, y: y - r))
                    mark.addLine(to: CGPoint(x: x + r, y: y))
                    mark.addLine(to: CGPoint(x: x, y: y + r))
                    mark.addLine(to: CGPoint(x: x - r, y: y))
                    mark.closeSubpath()
                    context.fill(mark, with: .color(i == draft.index ? StudioStyle.accent : StudioStyle.faint))
                }
            }
            .contentShape(Rectangle())
            .studioPointer(drag: drag == nil ? nil : .resizeHorizontal) { point, _ in
                hit(point.x, scale: scale) == nil ? .scrub : .resizeHorizontal
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                if drag == nil {
                    pause()
                    let index = hit(value.startLocation.x, scale: scale)
                    if let index { draft.select(index) }
                    drag = Drag(index: index, time: draft.time, length: length)
                }
                guard let drag else { return }
                if let index = drag.index {
                    if draft.index == index && value.translation.width != 0 {
                        draft.retime(drag.time + value.translation.width / scale)
                    }
                } else {
                    draft.seek((value.location.x - 8) / scale)
                }
            }.onEnded { _ in drag = nil })
            .help(L("单击菱形选择关键帧，左右拖动调整时间。", "Click a diamond to select a keyframe. Drag it to change its time."))
        }
    }
}

/// 重叠的端点或控制点仍可分别抓取。位置偏移只用于绘制，不写回坐标。
private struct MotionKnob: Identifiable {
    let id: MotionPathHandle
    let value: CGPoint
    let anchor: CGPoint
    let center: CGPoint

    static func layout(_ handles: [MotionPathHandle], size: CGSize, value: (MotionPathHandle) -> CGPoint?,
                       map: (CGPoint) -> CGPoint) -> [MotionKnob] {
        var result = [MotionKnob]()
        let offsets: [CGPoint] = [.zero, .init(x: 24, y: 0), .init(x: -24, y: 0),
                                  .init(x: 0, y: 24), .init(x: 0, y: -24),
                                  .init(x: 24, y: 24), .init(x: -24, y: -24),
                                  .init(x: 24, y: -24), .init(x: -24, y: 24)]
        for key in handles {
            guard let p = value(key) else { continue }
            let anchor = map(p)
            var center = anchor
            let available = CGRect(origin: .zero, size: size).insetBy(dx: 10, dy: 10)
            for offset in offsets {
                let candidate = CGPoint(x: anchor.x + offset.x, y: anchor.y + offset.y)
                guard available.contains(candidate) else { continue }
                let crowded = result.contains { existing in
                    let deltaX = existing.center.x - candidate.x
                    let deltaY = existing.center.y - candidate.y
                    return deltaX * deltaX + deltaY * deltaY < 441
                }
                if !crowded { center = candidate; break }
            }
            result.append(MotionKnob(id: key, value: p, anchor: anchor, center: center))
        }
        return result
    }
}

private struct MotionKnobView: View {
    let knob: MotionKnob
    let units: CGSize
    let moved: (CGPoint) -> Void
    var ended: () -> Void = {}
    @State private var origin: CGPoint?
    @State private var hovered = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            if knob.anchor != knob.center {
                Path { path in
                    path.move(to: knob.anchor)
                    path.addLine(to: knob.center)
                }.stroke(knob.id.color, lineWidth: 1.5).allowsHitTesting(false)
            }
            Text(knob.id.mark).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(knob.id.color, in: Circle())
                .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.5))
                .shadow(color: .black.opacity(0.4), radius: 1.5, y: 1)
                .scaleEffect(hovered || origin != nil ? 1.16 : 1)
                .frame(width: 22, height: 22).contentShape(Circle())
                .onHover { hovered = $0 }
                .studioPointer(origin == nil ? .openHand : .closedHand)
                .help(L("拖动", "Drag ") + knob.id.title)
                .accessibilityLabel(knob.id.title)
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let base = origin ?? knob.value
                        origin = base
                        moved(CGPoint(x: base.x + drag.translation.width * units.width,
                                      y: base.y + drag.translation.height * units.height))
                    }.onEnded { _ in
                        origin = nil
                        ended()
                    })
                .position(knob.center)
        }
    }
}

/// 舞台留出可操作的画外区域，按当前段的范围取景。拖动时锁定比例，避免镜头跟着控制杆跳动。
private struct MotionProjection {
    let origin: CGPoint
    let scale: CGFloat
    init(size: CGSize, draft: MotionPathDraft) {
        var area = StageRenderer.nativeRect
        for handle in MotionPathHandle.allCases {
            guard let p = draft.location(handle) else { continue }
            area = area.union(CGRect(origin: p, size: CGSize(width: 0.001, height: 0.001)))
        }
        let scale = max(1e-9, min((size.width - 44) / area.width, (size.height - 42) / area.height))
        self.scale = scale
        origin = CGPoint(x: size.width/2 - area.midX * scale, y: size.height/2 - area.midY * scale)
    }
    func project(_ point: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + point.x * scale, y: origin.y + point.y * scale)
    }
    func project(_ pose: StageTransform) -> CGPoint { project(CGPoint(x: pose.x, y: pose.y)) }
    var stage: CGRect {
        CGRect(origin: origin, size: CGSize(width: StageRenderer.nativeSize.width * scale,
                                           height: StageRenderer.nativeSize.height * scale))
    }
}

private struct MotionFrameView: NSViewRepresentable {
    let frame: RenderFrame
    final class Monitor: NSView {
        var frameData: RenderFrame?
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            guard let frameData, let context = NSGraphicsContext.current?.cgContext else { return }
            StageRenderer.draw(frameData, in: context, size: bounds.size)
        }
    }
    func makeNSView(context: Context) -> Monitor { Monitor() }
    func updateNSView(_ view: Monitor, context: Context) {
        view.frameData = frame
        view.needsDisplay = true
    }
}

private struct MotionPathStage: View {
    let frame: RenderFrame
    let draft: MotionPathDraft
    let guides: Bool
    let moved: (MotionPathHandle, CGPoint) -> Void
    @State private var frozen: MotionProjection?

    var body: some View {
        GeometryReader { geo in
            let projection = frozen ?? MotionProjection(size: geo.size, draft: draft)
            let stage = projection.stage
            let knobs = MotionKnob.layout(MotionPathHandle.allCases, size: geo.size,
                                          value: draft.location, map: projection.project)
            ZStack(alignment: .topLeading) {
                Color(hex: "#303B49")
                MotionFrameView(frame: frame)
                    .frame(width: stage.width, height: stage.height)
                    .overlay(Rectangle().stroke(.white.opacity(0.3), lineWidth: 1))
                    .position(x: stage.midX, y: stage.midY).allowsHitTesting(false)
                    .accessibilityLabel(L("静音路径预览", "Muted motion preview"))
                if guides {
                    Canvas { context, _ in
                        draw(&context, projection)
                    }.allowsHitTesting(false)
                    ForEach(knobs) { knob in
                        MotionKnobView(knob: knob, units: CGSize(width: 1 / projection.scale, height: 1 / projection.scale),
                                       moved: { point in
                            frozen = projection
                            moved(knob.id, point)
                        }, ended: { frozen = nil })
                    }
                }
            }
        }.clipShape(RoundedRectangle(cornerRadius: 7))
    }
    private func draw(_ context: inout GraphicsContext, _ map: MotionProjection) {
        var previous = draft.layer.transform
        var previousTime = 0.0
        for (i, frame) in draft.layer.keyframes.enumerated() {
            defer { previous = frame.transform; previousTime = frame.time }
            guard frame.time > previousTime else { continue }
            let a = map.project(previous), b = map.project(frame.transform)
            var path = Path()
            path.move(to: a)
            if let bend = frame.path {
                let controls = bend.controls(from: CGPoint(x: previous.x, y: previous.y),
                                             to: CGPoint(x: frame.transform.x, y: frame.transform.y))
                let first = map.project(controls.0), second = map.project(controls.1)
                path.addCurve(to: b, control1: first, control2: second)
                if i == draft.index {
                    var rods = Path()
                    rods.move(to: a)
                    rods.addLine(to: first)
                    rods.move(to: b)
                    rods.addLine(to: second)
                    context.stroke(rods, with: .color(.black.opacity(0.5)), lineWidth: 3)
                    context.stroke(rods, with: .color(.white), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            } else { path.addLine(to: b) }
            context.stroke(path, with: .color(.black.opacity(0.48)), lineWidth: i == draft.index ? 5 : 2.5)
            if i == draft.index {
                context.stroke(path, with: .color(Color(hex: "#75E9FF")), lineWidth: 2.5)
            } else {
                context.stroke(path, with: .color(.white.opacity(0.8)), style: StrokeStyle(lineWidth: 1.3, dash: [4, 4]))
                context.fill(Path(ellipseIn: CGRect(x: b.x-3, y: b.y-3, width: 6, height: 6)), with: .color(.white))
            }
        }
        let pose = draft.layer.pose(at: draft.layer.start + draft.time, includeMotion: false)
        let center = map.project(pose)
        let mark = Path(ellipseIn: CGRect(x: center.x-5, y: center.y-5, width: 10, height: 10))
        context.fill(mark, with: .color(Color(hex: "#FFCC4E")))
        context.stroke(mark, with: .color(.black.opacity(0.7)), lineWidth: 1.5)
    }
}

private struct MotionTimingEditor: View {
    let curve: LayerCurve
    let progress: Double?
    let change: (LayerCurve) -> Void
    private var presets: [(String, LayerCurve)] {
        [(L("线性", "Linear"), .linear), (L("缓入", "Ease In"), .easeIn), (L("缓出", "Ease Out"), .easeOut),
         (L("缓入缓出", "Ease In & Out"), .easeInOut), (L("平滑", "Smooth"), .smooth)]
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                SectionHeader(name: L("动画曲线", "Easing"), icon: "chart.xyaxis.line")
                Spacer()
                Picker(L("缓动预设", "Easing Preset"), selection: Binding(get: {
                    presets.firstIndex { $0.1 == curve } ?? -1
                }, set: { i in
                    if presets.indices.contains(i) { change(presets[i].1) }
                })) {
                    if !presets.contains(where: { $0.1 == curve }) {
                        Text(L("自定", "Custom")).tag(-1)
                    }
                    ForEach(presets.indices, id: \.self) { i in Text(presets[i].0).tag(i) }
                }.labelsHidden().frame(width: 148)
            }
            MotionTimingGraph(curve: curve, progress: progress, change: change).frame(height: 166)
            numericRow(.first, \.x1, \.y1)
            numericRow(.second, \.x2, \.y2)
            if curve.subdivided == true {
                Text(L("X 是时间，Y 是进度。拆段后控制杆可伸出坐标框，以保留原来的速度变化。",
                       "X is time and Y is progress. After a split, handles may extend past the axes to preserve the original timing.")).studioText()
            } else {
                Text(L("横轴 X 是已用时间，纵轴 Y 是动画进度。拖动两个控制点或输入 0 到 1 之间的数值。",
                       "X is elapsed time and Y is progress. Drag the two controls or enter values from 0 to 1.")).studioText()
            }
        }
    }
    private func numericRow(_ handle: MotionPathHandle, _ x: WritableKeyPath<LayerCurve, Double>,
                            _ y: WritableKeyPath<LayerCurve, Double>) -> some View {
        HStack(spacing: 7) {
            Text(handle.mark).fontWeight(.bold).foregroundStyle(handle.color).frame(width: 16)
            NumericBox(label: "X" + handle.mark, value: field(x), range: 0...1, digits: 4)
            NumericBox(label: "Y" + handle.mark, value: field(y), range: 0...1, digits: 4)
        }
    }
    private func field(_ key: WritableKeyPath<LayerCurve, Double>) -> Binding<Double> {
        Binding(get: { curve[keyPath: key] }, set: { value in
            var copy = curve
            copy[keyPath: key] = value
            change(copy)
        })
    }
}

private struct MotionTimingGraph: View {
    let curve: LayerCurve
    let progress: Double?
    let change: (LayerCurve) -> Void
    @State private var frozen: CGRect?

    private func unitRect(_ size: CGSize) -> CGRect {
        let left = max(0, -curve.x2), right = max(0, curve.x1 - 1)
        let top = max(0, curve.y1 - 1), bottom = max(0, -curve.y2)
        let width = max(1, size.width - 48) / (1 + left + right)
        let height = max(1, size.height - 38) / (1 + top + bottom)
        return CGRect(x: 32 + width * left, y: 13 + height * top, width: width, height: height)
    }

    var body: some View {
        GeometryReader { geo in
            let area = frozen ?? unitRect(geo.size)
            let controls = MotionKnob.layout([.first, .second], size: geo.size, value: { handle in
                handle == .first ? CGPoint(x: curve.x1, y: curve.y1) : CGPoint(x: curve.x2, y: curve.y2)
            }, map: { p in CGPoint(x: area.minX + area.width * p.x, y: area.maxY - area.height * p.y) })
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    draw(&context, area)
                }.allowsHitTesting(false)
                ForEach(controls) { knob in
                    MotionKnobView(knob: knob, units: CGSize(width: 1 / area.width, height: -1 / area.height), moved: { p in
                        frozen = area
                        var next = curve
                        // 已切分的控制杆在边框以外时仍可独立调节另一轴。
                        let x = min(max(1, knob.value.x), max(min(0, knob.value.x), Double(p.x)))
                        let y = min(max(1, knob.value.y), max(min(0, knob.value.y), Double(p.y)))
                        if knob.id == .first { next.x1 = x; next.y1 = y }
                        else { next.x2 = x; next.y2 = y }
                        change(next)
                    }, ended: { frozen = nil })
                }
            }
        }.background(StudioStyle.surface, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioStyle.line).allowsHitTesting(false))
    }
    private func draw(_ context: inout GraphicsContext, _ area: CGRect) {
        func point(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: area.minX + x * area.width, y: area.maxY - y * area.height)
        }
        var grid = Path()
        for i in 0...4 {
            let value = Double(i) / 4
            grid.move(to: point(value, 0))
            grid.addLine(to: point(value, 1))
            grid.move(to: point(0, value))
            grid.addLine(to: point(1, value))
        }
        context.stroke(grid, with: .color(StudioStyle.line), lineWidth: 0.8)
        let a = point(0,0), b = point(1,1)
        let c = point(curve.x1, curve.y1), d = point(curve.x2, curve.y2)
        var rods = Path()
        rods.move(to: a)
        rods.addLine(to: c)
        rods.move(to: b)
        rods.addLine(to: d)
        context.stroke(rods, with: .color(StudioStyle.muted), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        var path = Path()
        path.move(to: a)
        path.addCurve(to: b, control1: c, control2: d)
        context.stroke(path, with: .color(StudioStyle.accent), lineWidth: 2.5)
        if let progress {
            let p = point(progress, curve.progress(at: progress))
            var cursor = Path()
            cursor.move(to: point(progress, 0))
            cursor.addLine(to: p)
            context.stroke(cursor, with: .color(StudioStyle.amber), lineWidth: 1)
            context.fill(Path(ellipseIn: CGRect(x: p.x-4, y: p.y-4, width: 8, height: 8)), with: .color(StudioStyle.amber))
        }
        let labels = [("1", CGPoint(x: 14, y: area.minY)), ("Y", CGPoint(x: 14, y: area.midY)),
                      ("0", CGPoint(x: area.minX - 10, y: area.maxY + 10)),
                      ("X", CGPoint(x: area.midX, y: area.maxY + 12)), ("1", CGPoint(x: area.maxX, y: area.maxY + 12))]
        for (label, position) in labels {
            context.draw(Text(label).font(.system(size: 10)).foregroundColor(StudioStyle.faint), at: position)
        }
    }
}
