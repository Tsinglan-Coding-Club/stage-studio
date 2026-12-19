import SwiftUI
import AVFoundation
import Accelerate

/// 时间轴中的零时长沿用播放语义：媒体用素材余长，其余图层保持到页面结束。
enum TimelineEditing {
    static func length(_ layer: StageLayer, page: StagePage, durations: [UUID: Double]) -> Double {
        if layer.duration > 0 { return layer.duration }
        if let id = layer.assetID, let duration = durations[id], duration > layer.trimStart {
            return duration - layer.trimStart
        }
        return max(1, page.advanceAt - layer.start, (layer.keyframes.map(\.time).max() ?? 0))
    }
    static func editable(_ layer: StageLayer, page: StagePage) -> Bool {
        !layer.locked && !(page.game != nil && page.musicLayer?.id == layer.id)
    }
    static func moved(_ layer: StageLayer, delta: Double) -> StageLayer {
        var result = layer
        result.start = min(86400, max(0, layer.start + delta))
        return result
    }
    static func leadingRange(_ layer: StageLayer, length: Double) -> ClosedRange<Double> {
        let lower = layer.kind.isMedia ? -min(layer.start, layer.trimStart) : -layer.start
        return lower...max(0, min(length - 0.1, 86400 - layer.start))
    }
    static func resized(_ layer: StageLayer, length: Double, delta: Double, leading: Bool) -> StageLayer {
        guard delta != 0 else { return layer }
        var result = layer
        if leading {
            // 左侧剪辑同步素材入点，保留片段末尾与关键帧在页面中的时刻。
            let range = leadingRange(layer, length: length)
            let shift = max(range.lowerBound, min(range.upperBound, delta))
            guard shift != 0 else { return layer }
            result.start += shift
            result.duration = min(86400, length - shift)
            if layer.kind.isMedia { result.trimStart += shift }
            result.keyframes = layer.keyframes.filter { $0.time >= shift }.map {
                var frame = $0; frame.time -= shift; return frame
            }
        } else {
            result.duration = min(86400, max(0.1, length + delta))
        }
        return result
    }
}

/// 同一个目标供工具栏、动画检查器和实际命令使用，避免“添加”意外删除起点帧。
enum TimelineKeyframeTarget: Equatable {
    case locateStart, add, remove(UUID)

    init(layer: StageLayer, time: Double) {
        guard time >= layer.start else { self = .locateStart; return }
        let local = time - layer.start
        if let nearest = layer.keyframes.min(by: { abs($0.time - local) < abs($1.time - local) }),
           abs(nearest.time - local) <= 0.015 {
            self = .remove(nearest.id)
        } else { self = .add }
    }
    var title: String {
        switch self { case .locateStart: return L("定位到起点", "Go to Start"); case .add: return L("添加", "Add"); case .remove: return L("删除", "Delete") }
    }
    var hint: String {
        switch self {
        case .locateStart: return L("播放头在图层之前，点按定位到图层起点", "The playhead is before this layer. Click to go to its start")
        case .add: return L("在播放头添加关键帧", "Add a keyframe at the playhead")
        case .remove: return L("删除当前位置的关键帧", "Delete the keyframe at the playhead")
        }
    }
    var icon: String {
        switch self { case .locateStart: return "arrow.right.to.line"; case .add: return "diamond"; case .remove: return "diamond.fill" }
    }
    var frameID: UUID? { if case .remove(let id) = self { return id }; return nil }
}

/// 只生成当前视口中的刻度；工程时长不影响每次绘制的工作量。
extension TimelineEditing {
    static let initialScale = 54.0
    static let labelWidth = 156.0
    static let rowHeight = 40.0
    static let rulerHeight = 28.0
    static let trackHeight = 27.0
    enum Track: Equatable {
        case subtitles, cues
        var title: String { self == .subtitles ? L("字幕", "Subtitles") : L("舞台提示", "Stage Cues") }
        var icon: String { self == .subtitles ? "captions.bubble" : "flag.fill" }
        func nearestID(on page: StagePage, at time: Double) -> UUID? {
            switch self {
            case .subtitles:
                guard let track = page.subtitleTrack else { return nil }
                if let active = track.overlapping(from: time, to: time.nextUp).last { return active.id }
                return track.items.min { abs($0.start - time) < abs($1.start - time) }?.id
            case .cues:
                return page.stageCues?.min { abs($0.time - time) < abs($1.time - time) }?.id
            }
        }
    }
    static func tracks(_ page: StagePage) -> [Track] {
        var result: [Track] = []
        if page.subtitleTrack?.items.isEmpty == false { result.append(.subtitles) }
        if page.stageCues?.isEmpty == false { result.append(.cues) }
        return result
    }
    static func layerTop(_ page: StagePage) -> Double {
        rulerHeight + Double(tracks(page).count) * trackHeight
    }
    static func extent(_ page: StagePage, durations: [UUID: Double]) -> Double {
        let mediaEnd = page.layers.map { $0.start + length($0, page: page, durations: durations) }.max() ?? 0
        return max(20, page.advanceAt, mediaEnd, page.subtitleTrack?.endTime ?? 0, page.stageCues?.last?.time ?? 0) + 4
    }
    enum Item {
        case subtitle(SubtitleCue), cue(StageCue, count: Int)

        init?(_ hit: Hit, in page: StagePage) {
            guard let id = hit.itemID else { return nil }
            if hit.track == .subtitles, let item = page.subtitleTrack?.items.first(where: { $0.id == id }) {
                self = .subtitle(item)
            } else if hit.track == .cues, let cue = page.stageCues?.first(where: { $0.id == id }) {
                self = .cue(cue, count: page.stageCueStatus(at: cue.time).currentGroup.count)
            } else { return nil }
        }
        var start: Double {
            switch self { case .subtitle(let item): return item.start; case .cue(let cue, _): return cue.time }
        }
        func anchor(_ part: Part) -> Double {
            if part == .trailing, case .subtitle(let item) = self { return item.end }
            return start
        }
        func snappedDelta(_ delta: Double, for part: Part) -> Double {
            guard delta != 0 else { return 0 }
            let base = anchor(part)
            return ((base + delta) * 10).rounded() / 10 - base
        }
        var detail: String {
            switch self {
            case .subtitle(let item):
                return CaptionTiming.display(item.start) + " – " + CaptionTiming.display(item.end) + "  " + item.text
            case .cue(let cue, let count):
                if count > 1 {
                    return CaptionTiming.display(cue.time) + L(" · 同时移动 \(count) 条提示  ", " · Move \(count) cues together  ") + cue.title
                }
                return CaptionTiming.display(cue.time) + L(" · 提前 \(cue.leadTime) 秒  ", " · \(cue.leadTime) s lead  ") + cue.title
            }
        }
        /// 每一帧从手势开始时的数组计算，同刻提示拖出去又拖回时仍按原顺序排列。
        func apply(_ part: Part, delta: Double, original: StagePage, to page: inout StagePage) -> Double {
            switch self {
            case .subtitle(let item):
                guard var track = original.subtitleTrack, let i = track.items.firstIndex(where: { $0.id == item.id }) else { return start }
                let edit: SubtitleCue.Edit = part == .leading ? .start : part == .trailing ? .end : .move
                let result = item.adjusted(edit, delta: delta)
                track.items[i] = result
                page.subtitleTrack = track
                return part == .trailing ? result.end : result.start
            case .cue(let cue, _):
                guard var cues = original.stageCues else { return start }
                let result = delta == 0 ? cue.time : CaptionTiming.snapped(cue.time + delta)
                for i in original.stageCueStatus(at: cue.time).currentGroup.indices { cues[i].time = result }
                cues.sort { $0.time < $1.time }
                page.stageCues = cues
                return result
            }
        }
    }
    /// 整组公用一个受限位移，最早或最晚的对象抵达边界时保留相互间距。
    static func movedStarts(_ starts: [UUID: Double], delta: Double) -> [UUID: Double] {
        guard let first = starts.values.min(), let last = starts.values.max() else { return [:] }
        let shift = min(86400 - last, max(-first, delta))
        return starts.mapValues { min(86400, max(0, $0 + shift)) }
    }
    enum Part: Equatable {
        case label, readOnly, move, leading, trailing, frame(UUID, movable: Bool), scrub
        var pointer: StudioPointer {
            switch self {
            case .label, .readOnly, .frame(_, false): return .pointingHand
            case .move, .frame(_, true): return .openHand
            case .leading, .trailing: return .resizeHorizontal
            case .scrub: return .scrub
            }
        }
    }
    struct Hit: Equatable {
        let part: Part
        var layerID: UUID? = nil
        var track: Track? = nil
        var itemID: UUID? = nil
    }
    static func clip(_ layer: StageLayer, row: Int, length: Double, scale: Double, top: Double = rulerHeight) -> CGRect {
        CGRect(x: labelWidth + layer.start * scale, y: top + Double(row) * rowHeight + 6,
               width: max(5, length * scale), height: 28)
    }
    static func subtitleRect(_ item: SubtitleCue, scale: Double) -> CGRect {
        CGRect(x: labelWidth + item.start * scale, y: rulerHeight + 3,
               width: max(5, (item.end - item.start) * scale), height: trackHeight - 6)
    }

    /// 同刻提示共享一面旗，标题止于下一面旗之前。绘制和点击共用同一段范围。
    struct Marker {
        let cue: StageCue
        let count: Int
        let x: Double
        let width: Double
    }
    static func markers(_ cues: [StageCue], from left: Double, to right: Double, scale: Double) -> [Marker] {
        let maxWidth = 142.0
        var first = 0, last = cues.count
        while first < last {
            let mid = (first + last) / 2
            if labelWidth + cues[mid].time * scale < left - maxWidth { first = mid + 1 }
            else { last = mid }
        }
        var result: [Marker] = []
        while first < cues.count {
            let cue = cues[first]
            let x = labelWidth + cue.time * scale
            guard x <= right + 5 else { break }
            var next = first + 1
            while next < cues.count, cues[next].time == cue.time { next += 1 }
            let space = next < cues.count ? (cues[next].time - cue.time) * scale - 5 : maxWidth
            let width = min(maxWidth, max(5, space), Double(cue.text.prefix(16).count) * 11 + (next > first + 1 ? 46 : 21))
            if x + width >= left { result.append(Marker(cue: cue, count: next - first, x: x, width: width)) }
            first = next
        }
        return result
    }
    private static func trackHit(_ point: CGPoint, track: Track, page: StagePage, scale: Double) -> Hit {
        switch track {
        case .subtitles:
            // 先命中最上方的字幕。缩小时，极短的字幕仍有至少 5 点的可选区域。
            let t = (point.x - labelWidth) / scale
            let candidates = page.subtitleTrack?.overlapping(from: max(0, t - 5 / scale), to: t + 1 / scale) ?? []
            for item in candidates.reversed() {
                let rect = subtitleRect(item, scale: scale)
                guard rect.contains(point) else { continue }
                let grip = rect.width >= 18 ? min(5, rect.width / 4) : 0
                let part: Part = point.x < rect.minX + grip ? .leading : point.x >= rect.maxX - grip ? .trailing : .move
                return Hit(part: part, track: track, itemID: item.id)
            }
        case .cues:
            let candidates = markers(page.stageCues ?? [], from: point.x, to: point.x, scale: scale)
            if let nearest = candidates.min(by: { abs($0.x - point.x) < abs($1.x - point.x) }) {
                return Hit(part: .move, track: track, itemID: nearest.cue.id)
            }
        }
        return Hit(part: .scrub)
    }
    static func hit(_ point: CGPoint, visible: CGRect, page: StagePage, scale: Double, durations: [UUID: Double]) -> Hit? {
        guard visible.contains(point), scale > 0 else { return nil }
        let label = point.x < visible.minX + labelWidth
        if point.y < visible.minY + rulerHeight { return label ? nil : Hit(part: .scrub) }
        let trackRows = tracks(page)
        let top = rulerHeight + Double(trackRows.count) * trackHeight
        if point.y < top {
            let track = trackRows[Int((point.y - rulerHeight) / trackHeight)]
            return label ? Hit(part: .label, track: track) : trackHit(point, track: track, page: page, scale: scale)
        }
        let row = Int((point.y - top) / rowHeight)
        let index = page.layers.count - row - 1
        guard page.layers.indices.contains(index) else { return label ? nil : Hit(part: .scrub) }
        let layer = page.layers[index]
        if label { return Hit(part: .label, layerID: layer.id) }
        let canEdit = editable(layer, page: page)
        let length = length(layer, page: page, durations: durations)
        let rect = clip(layer, row: row, length: length, scale: scale, top: top)
        // 菱形在片段下沿，重叠时取最近的帧，保留上半部的剪辑把手。
        if abs(point.y - (rect.maxY - 5)) <= 7 {
            let local = (point.x - rect.minX) / scale
            if let frame = layer.keyframes.min(by: { abs($0.time - local) < abs($1.time - local) }),
               abs(frame.time - local) * scale <= 8 {
                let movable = canEdit && frameRange(layer, frame: frame, length: length) != nil
                return Hit(part: .frame(frame.id, movable: movable), layerID: layer.id)
            }
        }
        guard rect.insetBy(dx: canEdit ? -5 : 0, dy: 0).contains(point) else { return Hit(part: .scrub) }
        guard canEdit else { return Hit(part: .readOnly, layerID: layer.id) }
        // 短片段把手向外延伸，中央至少留一半给平移，绝不按检测顺序抢占右端。
        let inset = min(6, rect.width / 4)
        if point.x <= rect.minX + inset && leadingRange(layer, length: length) == 0...0 {
            return rect.contains(point) ? Hit(part: .move, layerID: layer.id) : Hit(part: .scrub)
        }
        let part: Part = point.x <= rect.minX + inset ? .leading : point.x >= rect.maxX - inset ? .trailing : .move
        return Hit(part: part, layerID: layer.id)
    }
    static func ticks(offset: Double, width: Double, scale: Double, step: Double) -> [Double] {
        guard scale > 0, step > 0, width > 0 else { return [] }
        let first = floor(max(0, offset) / scale / step) * step
        let last = max(first, (offset + width) / scale)
        return Array(stride(from: first, through: last, by: step))
    }
    private static func frameRange(_ layer: StageLayer, frame: LayerKeyframe, length: Double) -> ClosedRange<Double>? {
        var lower = 0.0, upper = min(86400, max(length, frame.time))
        for other in layer.keyframes where other.id != frame.id {
            if other.time < frame.time { lower = max(lower, other.time + 0.01) }
            else { upper = min(upper, other.time - 0.01) }
        }
        return upper - lower > 1e-9 ? lower...upper : nil
    }
    static func keyframeMoved(_ layer: StageLayer, id: UUID, delta: Double, length: Double, snap: Bool) -> StageLayer {
        guard delta != 0, let frame = layer.keyframes.first(where: { $0.id == id }),
              let range = frameRange(layer, frame: frame, length: length) else { return layer }
        let proposed = frame.time + delta
        let value = min(range.upperBound, max(range.lowerBound, snap ? (proposed * 10).rounded() / 10 : proposed))
        var result = layer
        if let i = result.keyframes.firstIndex(where: { $0.id == id }) { result.keyframes[i].time = value }
        result.keyframes.sort { $0.time < $1.time }
        return result
    }
}

struct TimelineCommands {
    var expanded: Bool
    var toggle: () -> Void
    var preview: () -> Void
    var configureAdvance: () -> Void
}

struct LayerTimeline: View {
    let page: StagePage
    let selection: UUID?
    let time: Double
    let durations: [UUID: Double]
    let select: (UUID?) -> Void
    let seek: (Double) -> Void
    let update: (StageLayer, Bool) -> Void
    let toggleKeyframe: (UUID) -> Void
    var commands: TimelineCommands? = nil
    var assetURL: (UUID) -> URL? = { _ in nil }
    var editor: EditorStore? = nil
    var dockControls: AnyView? = nil
    @State private var scale = TimelineEditing.initialScale
    @State private var snap = true
    @State private var snapToBeats = true
    @State private var editingTime = false
    @State private var destination = 0.0
    private var expanded: Bool { commands?.expanded ?? true }
    private var selectedLayer: StageLayer? { page.layers.first { $0.id == selection } }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                toolbar(width: geo.size.width).frame(height: 38)
            }.frame(height: 38)
            if expanded {
                Divider()
                TimelineScrollArea(page: page, selection: selection, time: time, durations: durations,
                                   scale: scale, snap: snap, snapToBeats: snapToBeats, select: select, seek: seek, update: update, assetURL: assetURL, editor: editor)
            }
        }
        .font(.system(size: 12)).foregroundStyle(StudioStyle.white)
        .background(StudioStyle.surface).tint(StudioStyle.accent)
    }
    private func toolbar(width: CGFloat) -> some View {
        let available = width - (dockControls == nil ? 0 : 52)
        let narrow = available < 775
        return HStack(spacing: narrow ? 5 : 9) {
            if let dockControls { dockControls }
            if let commands {
                Button(action: commands.toggle) {
                    HStack(spacing: 6) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .semibold))
                        if available >= 330 { Text(L("时间轴", "Timeline")).font(.system(size: 13, weight: .semibold)) }
                    }.frame(minWidth: 22, minHeight: 26).contentShape(Rectangle())
                }.studioPointer(.pointingHand).help(expanded ? L("收起时间轴", "Collapse timeline") : L("展开时间轴", "Expand timeline"))
                    .accessibilityLabel(expanded ? L("收起时间轴", "Collapse timeline") : L("展开时间轴", "Expand timeline"))
            } else {
                Text(L("时间轴", "Timeline")).fontWeight(.semibold)
            }
            if !narrow {
                let count = page.layers.count + TimelineEditing.tracks(page).count
                Text(L("\(count) 轨", count == 1 ? "1 track" : "\(count) tracks")).foregroundStyle(StudioStyle.faint).monospacedDigit()
            }
            if let editor, editor.project.kind == .show {
                GlyphButton(icon: "captions.bubble", hint: L("添加或编辑字幕和舞台提示", "Add or edit subtitles and stage cues"), size: 24) {
                    editor.captionCueID = nil
                    editor.openCaptionTracks()
                }
            }
            if available < 576 {
                ScrollView(.horizontal, showsIndicators: false) {
                    tools(narrow: true).fixedSize(horizontal: true, vertical: false)
                }
            } else { tools(narrow: narrow) }
        }.buttonStyle(.plain).lineLimit(1).padding(.horizontal, narrow ? 8 : 16)
    }
    private func tools(narrow: Bool) -> some View {
        HStack(spacing: narrow ? 5 : 9) {
            Line(vertical: true).frame(height: 15).padding(.horizontal, 3)
            GlyphButton(icon: "backward.end.fill", hint: L("播放头回到开头", "Move the playhead to the start"), size: 23) { seek(0) }
            if let editor {
                let auditionPlaying = editor.timelineAudition.playing
                GlyphButton(icon: auditionPlaying ? "pause.fill" : "headphones",
                            hint: auditionPlaying ? L("停止就地试听", "Stop inline audition") : L("就地有声试听（不切全屏）", "Inline audio audition"),
                            active: auditionPlaying, size: 24) {
                    editor.timelineAudition.toggle(editor: editor)
                }
            }
            if let commands {
                let hint = page.game == nil ? L("从播放头预览", "Preview from the playhead") : L("从零试玩", "Playtest from the start")
                Button(action: commands.preview) {
                    Image(systemName: "play.fill").foregroundStyle(StudioStyle.accent).frame(width: 22, height: 23)
                        .contentShape(Rectangle())
                }.studioPointer(.pointingHand).help(hint).accessibilityLabel(hint)
            }
            Button {
                destination = time; editingTime = true
            } label: {
                Text(studioTime(time)).font(.system(size: 12.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(StudioStyle.accent)
            }.studioPointer(.pointingHand).help(L("定位到指定时间", "Go to a specific time")).popover(isPresented: $editingTime, arrowEdge: .top) {
                HStack {
                    NumericBox(label: L("定位", "Time"), value: $destination, range: 0...86400, suffix: L("秒", "s")).frame(width: 150)
                    Button(L("前往", "Go")) {
                        seek(destination); editingTime = false
                    }.buttonStyle(StudioButtonStyle(compact: true)).keyboardShortcut(.defaultAction)
                }.padding(14)
            }
            Spacer(minLength: 4)
            if expanded {
                GlyphButton(icon: "align.horizontal.center", hint: L("吸附至 0.1 秒或边缘", "Snap to 0.1 s or edges"), active: snap, size: 24) { snap.toggle() }
                GlyphButton(icon: "metronome", hint: L("显示并吸附音乐拍点网格", "Show and snap to music beat grid"), active: snapToBeats, size: 24) { snapToBeats.toggle() }
                let layer = selectedLayer
                let target = layer.flatMap { item -> TimelineKeyframeTarget? in
                    guard !item.kind.isAudio, TimelineEditing.editable(item, page: page) else { return nil }
                    return TimelineKeyframeTarget(layer: item, time: time)
                }
                let reason = layer == nil ? L("请先选择图层", "Select a layer first") : layer?.locked == true ? L("请先解锁图层", "Unlock this layer first") : L("音轨不支持关键帧", "Audio tracks do not support keyframes")
                GlyphButton(icon: target?.icon ?? "diamond", hint: target?.hint ?? reason, active: target?.frameID != nil, size: 24) {
                    if let id = selection { toggleKeyframe(id) }
                }.disabled(target == nil)
                Line(vertical: true).frame(height: 15)
                HStack(spacing: 3) {
                    GlyphButton(icon: "minus.magnifyingglass", hint: L("缩小时间轴", "Zoom out of the timeline"), size: 23) { scale = max(6, scale - 12) }.disabled(scale <= 6)
                    if !narrow {
                        Slider(value: $scale, in: 6...100).controlSize(.small).frame(width: 68)
                            .help(L("时间轴缩放", "Timeline zoom")).accessibilityLabel(L("时间轴缩放", "Timeline zoom"))
                    }
                    GlyphButton(icon: "plus.magnifyingglass", hint: L("放大时间轴", "Zoom in on the timeline"), size: 23) { scale = min(100, scale + 12) }.disabled(scale >= 100)
                }
            }
            if let commands {
                Line(vertical: true).frame(height: 15).padding(.horizontal, 3)
                Button(action: commands.configureAdvance) {
                    Text(advanceSummary).monospacedDigit().foregroundStyle(StudioStyle.accent)
                }.studioPointer(.pointingHand).help(advanceSummary + "\n" + L("在页面检查器中设置翻页方式", "Set slide advance in the Slide inspector"))
            }
        }
    }
    private var advanceSummary: String {
        switch page.advance {
        case .manual: return L("手动翻页", "Manual advance")
        case .time: return L("停留 \(studioTime(page.advanceAt)) 后翻页", "After \(studioTime(page.advanceAt))")
        case .musicPosition: return L("音乐到 \(studioTime(page.advanceAt)) 时翻页", "Music at \(studioTime(page.advanceAt))")
        case .musicEnd: return L("音乐结束时翻页", "When music ends")
        case .gameResult: return L("按游戏结算推进", "Game outcome")
        }
    }
}

private struct TimelineScrollArea: NSViewRepresentable {
    let page: StagePage
    let selection: UUID?
    let time: Double
    let durations: [UUID: Double]
    let scale: Double
    let snap: Bool
    var snapToBeats: Bool = true
    let select: (UUID?) -> Void
    let seek: (Double) -> Void
    let update: (StageLayer, Bool) -> Void
    let assetURL: (UUID) -> URL?
    let editor: EditorStore?

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.backgroundColor = StudioStyle.nsSurface
        let document = TimelineDocumentView()
        scroll.documentView = document
        scroll.contentView.postsBoundsChangedNotifications = true
        document.observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak document] _ in
            document?.needsDisplay = true
            document?.refreshWaveforms()
            document?.refreshPointer()
        }
        updateNSView(scroll, context: context)
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let document = scroll.documentView as? TimelineDocumentView else { return }
        let previous = document.model
        document.model = self
        document.setAccessibilityLabel(L("图层时间轴", "Layer timeline"))
        let subtitleCount = page.subtitleTrack?.items.count ?? 0
        let cueCount = page.stageCues?.count ?? 0
        document.setAccessibilityValue(L("\(page.layers.count) 个图层，\(subtitleCount) 条字幕，\(cueCount) 条舞台提示",
                                         "\(page.layers.count) layers, \(subtitleCount) subtitles, \(cueCount) stage cues"))
        document.setAccessibilityHelp(L("单击定位，拖动调整时间。双击字幕或舞台提示可编辑详细内容。",
                                        "Click to seek or drag to retime. Double-click a subtitle or stage cue to edit its details."))
        scroll.backgroundColor = StudioStyle.nsSurface
        document.extent = max(TimelineEditing.extent(page, durations: durations), time)
        document.setFrameSize(NSSize(width: max(scroll.contentSize.width, TimelineEditing.labelWidth + document.extent * scale + 8),
                                     height: max(scroll.contentSize.height, TimelineEditing.layerTop(page) + Double(page.layers.count) * TimelineEditing.rowHeight)))
        if previous?.time != time || previous?.scale != scale {
            document.revealPlayhead()
        }
        document.needsDisplay = true
        document.refreshWaveforms()
        document.refreshPointer()
    }
    static func dismantleNSView(_ scroll: NSScrollView, coordinator: ()) {
        (scroll.documentView as? TimelineDocumentView)?.cancelWaveforms()
    }
}

/// 原生滚动文档。标尺与图层标题使用 visibleRect 绘制在视口边缘，不依赖异步滚动偏移同步。
private final class TimelineDocumentView: PointerTrackingView {
    var model: TimelineScrollArea?
    var extent = 24.0
    var observer: NSObjectProtocol?
    private let waveformQueue: OperationQueue = { let queue = OperationQueue(); queue.maxConcurrentOperationCount = 1; queue.qualityOfService = .utility; return queue }()
    private var waveformJobs: [URL: TimelineWaveformOperation] = [:]
    private var waveforms: [URL: TimelinePeaks] = [:]
    private var waveformOrder: [URL] = []
    private var waveformGeneration = UUID()
    private let labelWidth = TimelineEditing.labelWidth
    private let rowHeight = TimelineEditing.rowHeight
    private let rulerHeight = TimelineEditing.rulerHeight
    func revealPlayhead() {
        guard let model, drag == nil, let scroll = enclosingScrollView else { return }
        let visible = visibleRect
        let width = visible.width - labelWidth
        let position = model.time * model.scale
        guard width > 0, position < visible.minX || position > visible.minX + width - 6 else { return }
        let x = max(0, min(bounds.width - visible.width, position - width * 0.32))
        scroll.contentView.scroll(to: CGPoint(x: x, y: visible.minY))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
    private struct Drag {
        let hit: TimelineEditing.Hit
        let origin: CGPoint
        let base: StageLayer?
        let time: Double
        let original: StagePage
        let documentID: UUID?
        let item: TimelineEditing.Item?
        let starts: [UUID: Double]
        var sessionID: UUID?
    }
    private var drag: Drag?
    private var changed = false
    private var hover: TimelineEditing.Hit?
    private var scrubX: CGFloat?
    private var highlighted: TimelineEditing.Hit? { drag?.hit ?? hover }
    private func hit(at point: CGPoint) -> TimelineEditing.Hit? {
        guard let model else { return nil }
        let hit = TimelineEditing.hit(point, visible: visibleRect, page: model.page, scale: model.scale, durations: model.durations)
        if hit?.part == .scrub, point.x > labelWidth + extent * model.scale { return nil }
        return hit
    }
    override func pointer(at point: CGPoint, modifiers: NSEvent.ModifierFlags) -> StudioPointer? {
        hit(at: point)?.part.pointer
    }
    override func hoverChanged(at point: CGPoint?, modifiers: NSEvent.ModifierFlags) -> StudioPointer? {
        let next = point.flatMap { hit(at: $0) }
        let x = next?.part == .scrub ? point?.x : nil
        if hover != next || x != scrubX {
            hover = next; scrubX = x; needsDisplay = true
            if let model {
                var help: String?
                if let next, let track = next.track {
                    if let item = TimelineEditing.Item(next, in: model.page) {
                        help = item.detail + "\n" + L("单击定位，拖动调整时间，双击编辑", "Click to seek, drag to retime, double-click to edit")
                    } else { help = L("编辑", "Edit ") + track.title }
                } else if next?.part == .label {
                    help = L("按住 ⌘ 或 ⇧ 点选多个图层", "Hold ⌘ or ⇧ to select multiple layers")
                }
                toolTip = help
                model.editor?.pointerHint.set(help?.replacingOccurrences(of: "\n", with: "  "), from: self)
            }
        }
        return next?.part.pointer
    }
    private func hint(_ model: TimelineScrollArea) -> String? {
        guard let hit = highlighted else { return nil }
        if hit.part == .scrub {
            let time = drag == nil ? scrubTime(scrubX ?? labelWidth, scale: model.scale) : model.time
            return L("定位  ", "Seek  ") + studioTime(time)
        }
        if let track = hit.track {
            guard let item = TimelineEditing.Item(hit, in: model.page) else { return L("编辑", "Edit ") + track.title }
            let action = hit.part == .trailing ? L("结束", "End") : hit.part == .leading ? L("开始", "Start") : L("移动", "Move")
            return action + "  " + CaptionTiming.display(item.anchor(hit.part))
        }
        guard let layer = model.page.layers.first(where: { $0.id == hit.layerID }) else { return nil }
        let length = TimelineEditing.length(layer, page: model.page, durations: model.durations)
        switch hit.part {
        case .label: return L("选择  ", "Select  ") + layer.name
        case .readOnly: return layer.locked ? L("已锁定 · 可选择", "Locked · Select only") : L("游戏主音乐 · 固定起点", "Game music · Fixed start")
        case .move: return L("移动  ", "Move  ") + studioTime(layer.start)
        case .leading: return L("起点  ", "Start  ") + studioTime(layer.start)
        case .trailing: return L("时长  ", "Duration  ") + studioTime(length)
        case .frame(let id, let movable):
            guard let frame = layer.keyframes.first(where: { $0.id == id }) else { return nil }
            return (movable ? L("移动关键帧  ", "Keyframe  ") : L("定位  ", "Seek  ")) + studioTime(layer.start + frame.time)
        case .scrub: return nil
        }
    }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }
    deinit { waveformQueue.cancelAllOperations(); if let observer { NotificationCenter.default.removeObserver(observer) } }
    private var rows: [StageLayer] { Array(model?.page.layers.reversed() ?? []) }
    private var blue: NSColor { StudioStyle.nsAccent }
    private var hairline: NSColor { StudioStyle.nsLine }
    private static let videoColor = StudioStyle.adaptiveNSColor("#7553A5", "#C6A7F5")
    private func color(_ layer: StageLayer) -> NSColor {
        layer.kind.isAudio ? StudioStyle.nsTeal : layer.kind == .video ? Self.videoColor : layer.kind == .visualizer ? StudioStyle.nsAmber : blue
    }
    private func fill(_ rect: NSRect, _ color: NSColor) { color.setFill(); rect.fill() }
    private func text(_ value: String, rect: NSRect, size: Double = 11, color: NSColor = .labelColor, weight: NSFont.Weight = .regular) {
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
        (value as NSString).draw(in: rect, withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: paragraph])
    }
    private func symbol(_ name: String, rect: NSRect, color: NSColor) {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11, weight: .regular)) else { return }
        image.lockFocus(); color.set(); NSRect(origin: .zero, size: image.size).fill(using: .sourceAtop); image.unlockFocus()
        image.draw(in: rect)
    }
    private func line(_ from: NSPoint, _ to: NSPoint, color: NSColor, width: Double = 1) {
        let path = NSBezierPath(); path.move(to: from); path.line(to: to); path.lineWidth = width; color.setStroke(); path.stroke()
    }
    private func diamond(_ point: NSPoint, selected: Bool) {
        let path = NSBezierPath(); path.move(to: NSPoint(x: point.x, y: point.y - 5)); path.line(to: NSPoint(x: point.x + 5, y: point.y)); path.line(to: NSPoint(x: point.x, y: point.y + 5)); path.line(to: NSPoint(x: point.x - 5, y: point.y)); path.close()
        (selected ? blue : StudioStyle.nsSurface).setFill(); path.fill(); blue.setStroke(); path.lineWidth = 1.2; path.stroke()
    }
    private func drawTracks(_ tracks: [TimelineEditing.Track], model: TimelineScrollArea, body: CGRect, labels: Bool) {
        let height = TimelineEditing.trackHeight
        let left = labels ? body.minX - labelWidth : body.minX
        let width = labels ? labelWidth : body.width
        for (index, track) in tracks.enumerated() {
            let y = rulerHeight + Double(index) * height
            guard y + height >= body.minY && y <= body.maxY else { continue }
            let disabled = track == .subtitles && model.page.subtitleTrack?.enabled == false
            let tint = disabled ? StudioStyle.nsFaint : track == .subtitles ? StudioStyle.nsTeal : StudioStyle.nsAmber
            let hovered = highlighted?.track == track
            fill(CGRect(x: left, y: y, width: width, height: height), tint.withAlphaComponent(hovered ? 0.09 : 0.035))
            if labels {
                let count = track == .subtitles ? model.page.subtitleTrack?.items.count : model.page.stageCues?.count
                symbol(disabled ? "eye.slash" : track.icon, rect: CGRect(x: left + 12, y: y + 6, width: 14, height: 14), color: tint)
                text(track.title, rect: CGRect(x: left + 34, y: y + 6, width: 74, height: 16), color: tint, weight: .semibold)
                text(String(count ?? 0), rect: CGRect(x: left + 110, y: y + 7, width: 30, height: 14), size: 10, color: StudioStyle.nsMuted)
                symbol("chevron.right", rect: CGRect(x: left + 141, y: y + 9, width: 7, height: 9), color: StudioStyle.nsFaint)
            } else if track == .subtitles, let subtitles = model.page.subtitleTrack {
                let start = max(0, (body.minX - labelWidth - 5) / model.scale)
                let end = (body.maxX - labelWidth) / model.scale
                for item in subtitles.overlapping(from: start, to: end) {
                    let rect = TimelineEditing.subtitleRect(item, scale: model.scale)
                    let active = highlighted?.itemID == item.id
                    let playing = !disabled && item.start <= model.time && model.time < item.end
                    let path = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
                    // 相交字幕依起点顺序堆放，让上面的标题仍有实底可读。
                    StudioStyle.nsSurface.setFill(); path.fill()
                    tint.withAlphaComponent(active ? 0.26 : playing ? 0.19 : 0.10).setFill(); path.fill()
                    tint.withAlphaComponent(active || playing ? 0.95 : 0.48).setStroke(); path.stroke()
                    let titleX = max(rect.minX, body.minX) + 7
                    if rect.maxX > titleX + 14 {
                        let title = item.text.replacingOccurrences(of: "\n", with: "  ")
                        text(title, rect: CGRect(x: titleX, y: y + 6, width: rect.maxX - titleX - 6, height: 16), color: tint,
                             weight: playing ? .semibold : .regular)
                    }
                    if active && rect.width >= 18 {
                        for x in [rect.minX + 1, rect.maxX - 4] {
                            fill(CGRect(x: x, y: y + 7, width: 3, height: 13), tint)
                        }
                    }
                }
            } else if track == .cues, let cues = model.page.stageCues {
                for marker in TimelineEditing.markers(cues, from: body.minX, to: body.maxX, scale: model.scale) {
                    let x = marker.x
                    if highlighted?.itemID == marker.cue.id {
                        let leadX = max(labelWidth, x - marker.cue.leadTime * model.scale)
                        fill(CGRect(x: leadX, y: y + 22, width: x - leadX, height: 2), tint.withAlphaComponent(0.65))
                        fill(CGRect(x: x - 3, y: y + 3, width: marker.width + 3, height: height - 6), tint.withAlphaComponent(0.16))
                    }
                    line(CGPoint(x: x, y: y + 6), CGPoint(x: x, y: y + 22), color: tint, width: 1.6)
                    let flag = NSBezierPath()
                    flag.move(to: CGPoint(x: x, y: y + 5)); flag.line(to: CGPoint(x: x + 9, y: y + 9))
                    flag.line(to: CGPoint(x: x, y: y + 14)); flag.close(); tint.setFill(); flag.fill()
                    if marker.width > 22 {
                        let count = marker.count > 1 ? "×\(marker.count)  " : ""
                        let title = marker.cue.title.replacingOccurrences(of: "\n", with: "  ")
                        text(count + title, rect: CGRect(x: x + 12, y: y + 6, width: marker.width - 12, height: 16), color: tint)
                    }
                }
            }
            let edge = y + height - 0.5
            line(CGPoint(x: left, y: edge), CGPoint(x: left + width, y: edge), color: hairline)
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let model else { return }
        refreshWaveforms()
        let visible = visibleRect
        fill(visible, StudioStyle.nsSurface)
        let body = NSRect(x: visible.minX + labelWidth, y: visible.minY + rulerHeight, width: max(0, visible.width - labelWidth), height: max(0, visible.height - rulerHeight))
        // 主刻度与播放头共用分秒格式；次刻度落在 0.1 秒吸附网格上。
        let step = model.scale >= 52 ? 1.0 : model.scale >= 26 ? 2.0 : model.scale >= 10.4 ? 5.0 : 10.0
        let ticks = TimelineEditing.ticks(offset: visible.minX, width: body.width, scale: model.scale, step: step)
        NSGraphicsContext.saveGraphicsState(); body.clip()
        for tick in ticks {
            let x = labelWidth + tick * model.scale
            line(NSPoint(x: x, y: body.minY), NSPoint(x: x, y: visible.maxY), color: hairline.withAlphaComponent(0.45))
        }
        if model.snapToBeats {
            let visStart = max(0, (body.minX - labelWidth) / model.scale)
            let visEnd = (body.maxX - labelWidth) / model.scale
            for beatLine in TimelineBeatGrid.lines(for: model.page, visibleStart: visStart, visibleEnd: visEnd) {
                let x = labelWidth + beatLine.time * model.scale
                let color = beatLine.isBarLine ? blue.withAlphaComponent(0.26) : blue.withAlphaComponent(0.11)
                line(NSPoint(x: x, y: body.minY), NSPoint(x: x, y: visible.maxY), color: color, width: beatLine.isBarLine ? 1.1 : 0.7)
                if beatLine.isBarLine {
                    text("M\(beatLine.bar)", rect: NSRect(x: x + 2, y: body.minY + 1, width: 28, height: 12), size: 9, color: blue.withAlphaComponent(0.65), weight: .semibold)
                }
            }
        }
        let layers = rows
        let trackRows = TimelineEditing.tracks(model.page)
        let top = TimelineEditing.layerTop(model.page)
        let selected = model.editor?.selectedLayerIDs ?? Set([model.selection].compactMap { $0 })
        drawTracks(trackRows, model: model, body: body, labels: false)
        for (index, layer) in layers.enumerated() {
            let y = top + Double(index) * rowHeight
            guard y + rowHeight >= body.minY && y <= body.maxY else { continue }
            if selected.contains(layer.id) { fill(NSRect(x: body.minX, y: y, width: body.width, height: rowHeight), blue.withAlphaComponent(0.05)) }
            let length = TimelineEditing.length(layer, page: model.page, durations: model.durations)
            let clip = TimelineEditing.clip(layer, row: index, length: length, scale: model.scale, top: top)
            let part = highlighted?.layerID == layer.id ? highlighted?.part : nil
            let hovered = part != nil && part != .label
            if clip.intersects(body) {
                let path = NSBezierPath(roundedRect: clip, xRadius: 4, yRadius: 4)
                color(layer).withAlphaComponent((layer.hidden ? 0.06 : 0.12) + (hovered ? 0.09 : 0)).setFill(); path.fill()
                (selected.contains(layer.id) ? blue : color(layer).withAlphaComponent(0.45)).setStroke(); path.lineWidth = 1; path.stroke()
                let entranceWidth = layer.entrance != .none || layer.fadeIn > 0 ? min(clip.width / 2, max(layer.fadeIn, layer.motionDuration) * model.scale) : 0
                let titleX = max(clip.minX + 10 + (clip.width - entranceWidth > 42 ? entranceWidth : 0), body.minX + 8)
                if layer.kind.isAudio, let id = layer.assetID, let url = model.assetURL(id), let peaks = waveforms[url], !peaks.values.isEmpty {
                    drawWaveform(peaks, layer: layer, clip: clip, visible: body, scale: model.scale)
                } else {
                    text(layer.name, rect: NSRect(x: titleX, y: y + 11, width: max(0, clip.maxX - titleX - 10), height: 16), color: color(layer))
                }
                if entranceWidth > 0 {
                    let fade = NSBezierPath()
                    fade.move(to: NSPoint(x: clip.minX, y: clip.maxY - 1))
                    fade.line(to: NSPoint(x: clip.minX + entranceWidth, y: clip.minY + 1))
                    fade.line(to: NSPoint(x: clip.minX + entranceWidth, y: clip.maxY - 1))
                    fade.close()
                    color(layer).withAlphaComponent(0.15).setFill()
                    fade.fill()
                }
                if layer.exit != .none || layer.fadeOut > 0 {
                    let w = min(clip.width / 2, max(layer.fadeOut, layer.motionDuration) * model.scale)
                    line(NSPoint(x: clip.maxX - w, y: clip.minY), NSPoint(x: clip.maxX, y: clip.maxY), color: color(layer).withAlphaComponent(0.6))
                }
                if (selected.contains(layer.id) || hovered) && TimelineEditing.editable(layer, page: model.page) {
                    for leading in [true, false] {
                        if leading && TimelineEditing.leadingRange(layer, length: length) == 0...0 { continue }
                        let active = part == (leading ? .leading : .trailing)
                        let x = leading ? clip.minX : clip.maxX
                        let w = min(active ? 6 : 4, clip.width * 0.5)
                        fill(NSRect(x: x - w / 2, y: y + (active ? 7 : 10), width: w, height: active ? 16 : 12),
                             blue.withAlphaComponent(active ? 1 : 0.72))
                    }
                }
            }
            let selectedFrame = model.selection == layer.id ? TimelineKeyframeTarget(layer: layer, time: model.time).frameID : nil
            for frame in layer.keyframes {
                let x = labelWidth + (layer.start + frame.time) * model.scale
                if x >= body.minX - 6 && x <= body.maxX + 6 {
                    if case .frame(let id, _) = part, id == frame.id {
                        blue.withAlphaComponent(0.25).setFill()
                        NSBezierPath(ovalIn: CGRect(x: x - 8, y: y + 21, width: 16, height: 16)).fill()
                    }
                    diamond(NSPoint(x: x, y: y + 29), selected: frame.id == selectedFrame)
                }
            }
            line(NSPoint(x: body.minX, y: y + rowHeight - 0.5), NSPoint(x: visible.maxX, y: y + rowHeight - 0.5), color: hairline)
        }
        let playX = labelWidth + max(0, model.time) * model.scale
        if let x = scrubX, drag == nil {
            line(CGPoint(x: x, y: body.minY), CGPoint(x: x, y: visible.maxY), color: blue.withAlphaComponent(0.52))
        }
        let cursor = StudioStyle.nsDanger
        line(NSPoint(x: playX, y: body.minY), NSPoint(x: playX, y: visible.maxY), color: cursor, width: 1.3)
        NSGraphicsContext.restoreGraphicsState()
        // 标题列固定横向；行坐标与内容完全一致。
        fill(NSRect(x: visible.minX, y: body.minY, width: labelWidth, height: body.height), StudioStyle.nsPanel)
        NSGraphicsContext.saveGraphicsState()
        NSRect(x: visible.minX, y: body.minY, width: labelWidth, height: body.height).clip()
        drawTracks(trackRows, model: model, body: body, labels: true)
        for (index, layer) in layers.enumerated() {
            let y = top + Double(index) * rowHeight
            guard y + rowHeight >= body.minY && y <= body.maxY else { continue }
            if selected.contains(layer.id) { fill(NSRect(x: visible.minX, y: y, width: labelWidth, height: rowHeight), blue.withAlphaComponent(0.13)) }
            if highlighted?.layerID == layer.id { fill(NSRect(x: visible.minX, y: y, width: labelWidth, height: rowHeight), blue.withAlphaComponent(0.06)) }
            symbol(layer.kind.icon, rect: NSRect(x: visible.minX + 12, y: y + 12, width: 14, height: 14), color: color(layer))
            text(layer.name, rect: NSRect(x: visible.minX + 34, y: y + 7, width: 100, height: 15), color: layer.hidden ? .secondaryLabelColor : .labelColor, weight: .medium)
            let subtitle = layer.kind.title + (model.page.game != nil && model.page.musicLayer?.id == layer.id ? L(" · 从零播放", " · From start") : "")
            text(subtitle, rect: NSRect(x: visible.minX + 34, y: y + 23, width: 110, height: 13), size: 9, color: .secondaryLabelColor)
            if layer.locked || layer.hidden { symbol(layer.locked ? "lock.fill" : "eye.slash", rect: NSRect(x: visible.minX + 137, y: y + 12, width: 11, height: 11), color: .secondaryLabelColor) }
            line(NSPoint(x: visible.minX, y: y + rowHeight - 0.5), NSPoint(x: body.minX, y: y + rowHeight - 0.5), color: hairline)
        }
        NSGraphicsContext.restoreGraphicsState()
        fill(NSRect(x: visible.minX, y: visible.minY, width: visible.width, height: rulerHeight), StudioStyle.nsField)
        let feedback = hint(model)
        text(feedback ?? L("图层 / 素材", "Layers / Assets"), rect: NSRect(x: visible.minX + 12, y: visible.minY + 7, width: labelWidth - 20, height: 16),
             size: feedback == nil ? 10 : 11, color: feedback == nil ? .secondaryLabelColor : blue, weight: .medium)
        NSGraphicsContext.saveGraphicsState()
        NSRect(x: body.minX, y: visible.minY, width: body.width, height: rulerHeight).clip()
        for tick in ticks {
            let x = labelWidth + tick * model.scale
            let seconds = Int(tick.rounded())
            let label = String(format: "%02d:%02d", seconds / 60, seconds % 60)
            let labelRect = NSRect(x: x + 4, y: visible.minY + 2, width: step * model.scale - 6, height: 15)
            text(label, rect: labelRect, size: 10, color: .secondaryLabelColor)
            line(NSPoint(x: x, y: visible.minY + 20), NSPoint(x: x, y: body.minY), color: .tertiaryLabelColor)
            let divisions = step == 2 ? 4 : 5
            for sub in 1..<divisions {
                let minor = x + Double(sub) * step * model.scale / Double(divisions)
                line(NSPoint(x: minor, y: body.minY - 4), NSPoint(x: minor, y: body.minY), color: .quaternaryLabelColor)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        if playX >= body.minX && playX < body.maxX {
            let top = body.minY - 12
            let marker = NSBezierPath()
            marker.move(to: NSPoint(x: playX - 5, y: top))
            marker.line(to: NSPoint(x: playX + 5, y: top))
            marker.line(to: NSPoint(x: playX + 5, y: top + 7))
            marker.line(to: NSPoint(x: playX, y: top + 12))
            marker.line(to: NSPoint(x: playX - 5, y: top + 7))
            marker.close()
            cursor.setFill(); marker.fill()
            line(NSPoint(x: playX, y: top + 10), NSPoint(x: playX, y: body.minY), color: cursor, width: 1.3)
        }
        line(NSPoint(x: body.minX, y: visible.minY), NSPoint(x: body.minX, y: visible.maxY), color: hairline)
        line(NSPoint(x: visible.minX, y: body.minY - 0.5), NSPoint(x: visible.maxX, y: body.minY - 0.5), color: hairline)
        if layers.isEmpty && trackRows.isEmpty { text(L("插入图层后，在这里编排时间与动画", "Add a layer to edit timing and animation here"), rect: NSRect(x: body.minX + 20, y: body.minY + 24, width: max(0, body.width - 40), height: 20), color: .secondaryLabelColor) }
    }

    func cancelWaveforms() {
        waveformGeneration = UUID(); waveformQueue.cancelAllOperations(); waveformJobs.removeAll()
    }
    func refreshWaveforms() {
        guard let model else { return }
        let visible = visibleRect
        let top = TimelineEditing.layerTop(model.page)
        let wanted = Set(rows.enumerated().compactMap { index, layer -> URL? in
            let y = top + Double(index) * rowHeight
            guard layer.kind.isAudio, y + rowHeight >= visible.minY + rulerHeight, y <= visible.maxY,
                  let id = layer.assetID else { return nil }
            let x = labelWidth + layer.start * model.scale
            let end = x + TimelineEditing.length(layer, page: model.page, durations: model.durations) * model.scale
            guard end >= visible.minX + labelWidth, x <= visible.maxX else { return nil }
            return model.assetURL(id)
        })
        for (url, job) in waveformJobs where !wanted.contains(url) { job.cancel(); waveformJobs.removeValue(forKey: url) }
        for url in wanted where waveforms[url] == nil && waveformJobs[url] == nil {
            let generation = waveformGeneration
            let operation = TimelineWaveformOperation(url: url)
            operation.onComplete = { [weak self, weak operation] result in
                guard let self, let operation, !operation.isCancelled, self.waveformGeneration == generation,
                      self.waveformJobs[url] === operation else { return }
                self.waveformJobs.removeValue(forKey: url)
                // 失败也缓存空结果，避免每次重绘再次解码。
                self.waveforms[url] = result ?? TimelinePeaks(values: [], duration: 0)
                self.waveformOrder.append(url)
                while self.waveformOrder.count > 8 { self.waveforms.removeValue(forKey: self.waveformOrder.removeFirst()) }
                self.needsDisplay = true
            }
            waveformJobs[url] = operation; waveformQueue.addOperation(operation)
        }
    }
    private func drawWaveform(_ peaks: TimelinePeaks, layer: StageLayer, clip: NSRect, visible: NSRect, scale: Double) {
        let first = max(clip.minX, visible.minX), last = min(clip.maxX, visible.maxX)
        guard peaks.duration > 0, last > first else { return }
        let path = NSBezierPath(); path.lineWidth = 1.25
        for x in stride(from: first, through: last, by: 2) {
            var sourceTime = layer.trimStart + (x - clip.minX) / scale
            if layer.loop { sourceTime.formTruncatingRemainder(dividingBy: peaks.duration) }
            guard sourceTime >= 0, sourceTime < peaks.duration else { continue }
            let index = min(peaks.values.count - 1, Int(sourceTime / peaks.duration * Double(peaks.values.count)))
            let amplitude = Double(peaks.values[index]) * 12
            path.move(to: NSPoint(x: x, y: clip.midY - amplitude)); path.line(to: NSPoint(x: x, y: clip.midY + amplitude))
        }
        color(layer).withAlphaComponent(layer.hidden ? 0.3 : 0.9).setStroke(); path.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let model, let hit = hit(at: point) else { return }
        window?.makeFirstResponder(self)
        if let editor = model.editor {
            guard editor.pageID == model.page.id, editor.player == nil, editor.activeSheet == nil else { return }
            editor.finishDirectEditing()
        }
        let page = model.editor?.page ?? model.page
        let initialTime = model.editor?.playhead ?? model.time
        let layer = page.layers.first { $0.id == hit.layerID }
        let item = TimelineEditing.Item(hit, in: page)
        var starts: [UUID: Double] = [:]
        if let track = hit.track {
            if let item { model.seek(item.start) }
            guard let editor = model.editor, editor.project.kind == .show else { return }
            if hit.part == .label || event.clickCount >= 2 {
                editor.captionCueID = hit.itemID ?? track.nearestID(on: page, at: initialTime)
                editor.openCaptionTracks()
                return
            }
            guard item != nil else { return }
        } else if let layer {
            if let editor = model.editor {
                let selection = editor.selectedLayerIDs
                if !event.modifierFlags.intersection([.command, .shift]).isEmpty {
                    editor.selectLayerRow(layer.id, reveal: editor.inspector != .animation, modifiers: event.modifierFlags)
                    needsDisplay = true
                    return
                }
                if hit.part == .move, selection.count > 1, selection.contains(layer.id) {
                    for candidate in page.layers where selection.contains(candidate.id) && candidate.canJoinLayerSelection &&
                        TimelineEditing.editable(candidate, page: page) {
                        starts[candidate.id] = candidate.start
                    }
                }
            }
            if starts.count < 2 { model.select(layer.id) }
        }
        switch hit.part {
        case .label, .readOnly: return
        case .frame(let id, let movable):
            guard let layer, let frame = layer.keyframes.first(where: { $0.id == id }) else { return }
            model.seek(layer.start + frame.time)
            guard movable else { return }
        case .scrub: model.seek(scrubTime(point.x, scale: model.scale))
        default: break
        }
        drag = Drag(hit: hit, origin: point, base: layer, time: initialTime, original: page,
                    documentID: model.editor?.documentID, item: item, starts: starts)
        changed = false
        needsDisplay = true
    }
    private func scrubTime(_ x: Double, scale: Double) -> Double {
        max(0, min(extent, (x - labelWidth) / scale))
    }
    private func apply(_ point: NSPoint, final: Bool) {
        guard let model, let drag else { return }
        if let editor = model.editor {
            // 在第一次位移之前也可能切页或撤销。不能用旧轨道覆盖新文稿。
            guard editor.pageID == drag.original.id, editor.documentID == drag.documentID,
                  editor.player == nil, editor.activeSheet == nil, drag.sessionID == editor.activeGestureID,
                  drag.sessionID != nil || drag.hit.part == .scrub || editor.page == drag.original else {
                if let id = drag.sessionID, editor.activeGestureID == id { editor.cancelCanvasGesture(id) }
                self.drag = nil; changed = false; endPointerDrag(with: nil)
                return
            }
        }
        if drag.hit.part == .scrub { model.seek(scrubTime(point.x, scale: model.scale)); return }
        let delta = (point.x - drag.origin.x) / model.scale
        let bypassSnap = (NSApp.currentEvent?.modifierFlags.contains(.option) == true)
        var snapped = model.snap && !bypassSnap ? (delta * 10).rounded() / 10 : delta
        if !bypassSnap && model.snapToBeats && drag.hit.part == .move, let base = drag.base {
            let threshold = 6.0 / max(1, model.scale)
            if let magnet = TimelineBeatGrid.nearestSnap(to: base.start + delta, in: model.page, excludingLayer: base.id, durations: model.durations, threshold: threshold) {
                snapped = magnet - base.start
            }
        }
        if let editor = model.editor, let loc = editor.project.locate(drag.original.id) {
            if let item = drag.item {
                var time = item.start
                let shift = model.snap ? item.snappedDelta(delta, for: drag.hit.part) : delta
                let subtitle = drag.hit.track == .subtitles
                editor.edit(subtitle ? L("调整字幕时间", "Retime Subtitle") : L("移动舞台提示", "Move Stage Cues"), final: final) { snapshot in
                    time = item.apply(drag.hit.part, delta: shift, original: drag.original, to: &snapshot.project[loc])
                }
                if !final { self.drag?.sessionID = editor.activeGestureID }
                model.seek(time)
                return
            }
            if drag.starts.count > 1 {
                let starts = TimelineEditing.movedStarts(drag.starts, delta: snapped)
                editor.edit(L("移动所选片段", "Move Selected Clips"), final: final) { snapshot in
                    var layers = snapshot.project[loc].layers
                    for i in layers.indices {
                        if let start = starts[layers[i].id] { layers[i].start = start }
                    }
                    snapshot.project[loc].layers = layers
                }
                if !final { self.drag?.sessionID = editor.activeGestureID }
                return
            }
        }
        guard let base = drag.base, let current = model.page.layers.first(where: { $0.id == base.id }),
              TimelineEditing.editable(current, page: model.page) else { return }
        let length = TimelineEditing.length(base, page: model.page, durations: model.durations)
        let result: StageLayer
        switch drag.hit.part {
        case .move: result = TimelineEditing.moved(base, delta: snapped)
        case .leading, .trailing:
            result = TimelineEditing.resized(base, length: length, delta: snapped, leading: drag.hit.part == .leading)
        case .frame(let id, true):
            result = TimelineEditing.keyframeMoved(base, id: id, delta: delta, length: length, snap: model.snap)
            if let frame = result.keyframes.first(where: { $0.id == id }) { model.seek(result.start + frame.time) }
        default: return
        }
        // 手势期间原始快照不变；宿主在最终回调建立一次撤销记录。
        model.update(result, final)
        if !final { self.drag?.sessionID = model.editor?.activeGestureID }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let point = convert(event.locationInWindow, from: nil)
        if !changed {
            guard abs(point.x - drag.origin.x) > 1 else { return }
            switch drag.hit.part {
            case .move, .frame: beginPointerDrag(.closedHand)
            default: beginPointerDrag(drag.hit.part.pointer)
            }
            changed = true
        }
        apply(point, final: false)
    }
    override func mouseUp(with event: NSEvent) {
        guard let current = drag else { return }
        if changed { apply(convert(event.locationInWindow, from: nil), final: true) }
        else if current.starts.count > 1 { model?.select(current.hit.layerID) }
        drag = nil; changed = false
        endPointerDrag(with: event)
        needsDisplay = true
    }
    override func pointerInteractionCancelled() {
        guard let drag else { return }
        self.drag = nil
        if let editor = model?.editor, editor.documentID != drag.documentID || editor.pageID != drag.original.id {
            changed = false
            return
        }
        if let editor = model?.editor, let sessionID = drag.sessionID {
            guard editor.activeGestureID == sessionID else { changed = false; return }
            editor.cancelCanvasGesture(sessionID)
        } else if changed, let base = drag.base, let model,
           let current = model.page.layers.first(where: { $0.id == base.id }),
           TimelineEditing.editable(current, page: model.page) { model.update(base, true) }
        if drag.item != nil { model?.seek(drag.time) }
        switch drag.hit.part {
        case .scrub, .frame: model?.seek(drag.time)
        default: break
        }
        changed = false
        needsDisplay = true
    }
    override func keyDown(with event: NSEvent) {
        guard event.keyCode == 53, drag != nil else { super.keyDown(with: event); return }
        pointerInteractionCancelled()
        endPointerDrag(with: nil)
    }
}

struct TimelinePeaks {
    var values: [Float]
    var duration: Double
    static func accumulate(_ samples: UnsafePointer<Float>, count: Int, offset: Int64, total: Int64, into peaks: inout [Float]) {
        guard total > 0, offset >= 0, offset < total, count > 0, !peaks.isEmpty else { return }
        // 逐区间用 Accelerate 求绝对峰值，长音轨无需为每一个采样反复计算下标。
        let samplesPerPeak = Double(total) / Double(peaks.count)
        let end = min(Int64(count), total - offset)
        var start: Int64 = 0
        while start < end {
            let index = min(peaks.count - 1, Int(Double(offset + start) / samplesPerPeak))
            let nextBoundary = ceil(Double(index + 1) * samplesPerPeak)
            let next = max(start + 1, Int64(min(Double(end), nextBoundary - Double(offset))))
            var amplitude: Float = 0
            vDSP_maxmgv(samples.advanced(by: Int(start)), 1, &amplitude, vDSP_Length(next - start))
            if amplitude.isFinite { peaks[index] = max(peaks[index], min(1, amplitude)) }
            start = next
        }
    }
}

private final class TimelineWaveformOperation: Operation, @unchecked Sendable {
    let url: URL
    var onComplete: ((TimelinePeaks?) -> Void)?
    init(url: URL) { self.url = url }
    override func main() {
        var result: TimelinePeaks?
        defer {
            let output = result
            if !isCancelled { DispatchQueue.main.async { [weak self] in self?.onComplete?(output) } }
        }
        guard !isCancelled, let file = try? AVAudioFile(forReading: url), file.length > 0,
              file.processingFormat.channelCount <= 32,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8192) else { return }
        var peaks = Array(repeating: Float(0), count: min(4096, Int(file.length)))
        while file.framePosition < file.length {
            guard !isCancelled else { return }
            let offset = file.framePosition
            do { try file.read(into: buffer, frameCount: AVAudioFrameCount(min(8192, file.length - offset))) } catch { return }
            guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { return }
            for channel in 0..<Int(buffer.format.channelCount) {
                TimelinePeaks.accumulate(channels[channel], count: Int(buffer.frameLength), offset: offset, total: file.length, into: &peaks)
            }
        }
        result = TimelinePeaks(values: peaks, duration: Double(file.length) / file.processingFormat.sampleRate)
    }
}
