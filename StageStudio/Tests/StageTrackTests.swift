import AppKit
import SwiftUI

@MainActor func runStageTrackTests() throws {
    try verifyStageTrackGeometry()
    try verifyStageTrackGestures()
}

@MainActor func verifyStageTrackGeometry() throws {
    let width = TimelineEditing.labelWidth
    let ruler = TimelineEditing.rulerHeight
    let h = TimelineEditing.trackHeight
    let scale = TimelineEditing.initialScale
    let layer = StageLayer(kind: .text, name: "序曲", start: 1, duration: 5)
    var page = StagePage(layers: [layer])
    let visible = CGRect(x: 0, y: 0, width: 840, height: 235)
    func hit(_ time: Double, _ y: Double, viewport: CGRect? = nil) -> TimelineEditing.Hit? {
        TimelineEditing.hit(CGPoint(x: width + time * scale, y: ruler + y),
                            visible: viewport ?? visible, page: page, scale: scale, durations: [:])
    }
    try expect(TimelineEditing.tracks(page).isEmpty && hit(3, 15)?.layerID == layer.id, "旧稿不预留空白行")
    page.subtitleTrack = SubtitleTrack()
    page.stageCues = []
    try expect(TimelineEditing.layerTop(page) == ruler, "清空内容后恢复原轨道布局")

    let long = SubtitleCue(start: 1, end: 92, text: "长字幕")
    let short = SubtitleCue(start: 2, end: 4, text: "叠加字幕")
    page.subtitleTrack = SubtitleTrack(items: [short, long], enabled: false)
    try expect(TimelineEditing.tracks(page) == [.subtitles], "未启用的字幕仍可重新编排")
    try expect(TimelineEditing.extent(page, durations: [:]) == 96, "总时长覆盖起点靠前但结束最晚的字幕")
    try expect(hit(3, h / 2)?.itemID == short.id && hit(5, h / 2)?.itemID == long.id, "重叠区域与绘制顺序一致")
    try expect(TimelineEditing.Track.subtitles.nearestID(on: page, at: 5) == long.id, "点击轨名优先编辑当前时刻仍在显示的字幕")
    try expect(hit(2.02, h / 2)?.part == .leading && hit(3.98, h / 2)?.part == .trailing, "字幕两端可单独修剪")
    try expect(hit(0.2, h / 2)?.part == .scrub, "字幕空处只定位")
    try expect(hit(3, h + 15)?.layerID == layer.id, "加字幕后原图层绘制和点击同步下移")
    let first = StageCue(time: 3, text: "就位")
    let second = StageCue(time: 3, text: "灯光")
    let later = StageCue(time: 5, text: "开始")
    let last = StageCue(time: 110, text: "谢幕")
    page.stageCues = [first, second, later, last]
    try expect(TimelineEditing.tracks(page) == [.subtitles, .cues], "字幕和提示各自占一行")
    try expect(TimelineEditing.extent(page, durations: [:]) == 114, "最晚的提示时间扩展可滚动范围")
    let marks = TimelineEditing.markers(page.stageCues ?? [], from: width, to: visible.maxX, scale: scale)
    try expect(marks.count == 2 && marks.first?.count == 2, "同刻提示合为一面旗，视口外不绘制")
    try expect(hit(3, h * 1.5)?.itemID == first.id && hit(3.25, h * 1.5)?.itemID == first.id, "点击旗或其标题都可定位")
    try expect(hit(4.8, h * 1.5)?.part == .scrub && hit(5, h * 1.5)?.itemID == later.id, "提示之间的留白可用于定位")
    try expect(hit(3, 2 * h + 15)?.layerID == layer.id, "两条新轨道不拦截图层手势")
    let viewport = CGRect(x: 100, y: 20, width: 600, height: 170)
    let label = hit(0, 1.5 * h, viewport: viewport)
    try expect(label?.part == .label && label?.track == .cues, "横向滚动后轨名仍固定在左侧")
    try expect(hit(3, 12, viewport: viewport)?.part == .scrub, "纵向滚动后顶端标尺覆盖轨道")
    guard let subtitleHit = hit(3, h / 2), let subtitle = TimelineEditing.Item(subtitleHit, in: page),
          let cueHit = hit(3, h * 1.5), let cue = TimelineEditing.Item(cueHit, in: page) else {
        throw StudioError.invalid("未找到时间轴字幕或提示。")
    }
    var changed = page
    let time = subtitle.apply(.move, delta: -4, original: page, to: &changed)
    try expect(time == 0 && changed.subtitleTrack?.items.first?.id == short.id &&
               changed.subtitleTrack?.items.first?.end == 2, "移动字幕保留时长且以原始快照排序")
    let end = subtitle.apply(.trailing, delta: -8, original: page, to: &changed)
    try expect(end == 2.001 && changed.subtitleTrack?.items.last?.start == 2, "修剪保留最小一毫秒")
    let exact = TimelineEditing.Item.subtitle(SubtitleCue(start: 1.037, end: 2.069, text: "毫秒"))
    try expect(abs(exact.snappedDelta(0.08, for: .move) - 0.063) < 1e-9 &&
               abs(exact.snappedDelta(0.08, for: .trailing) - 0.031) < 1e-9 &&
               exact.snappedDelta(0, for: .move) == 0, "导入的毫秒时间按所拖端点吸附，零位移保持原值")
    _ = cue.apply(.move, delta: 4, original: page, to: &changed)
    try expect(changed.stageCues?.map(\.time) == [5, 7, 7, 110] &&
               changed.stageCues?.map(\.id) == [later.id, first.id, second.id, last.id], "同刻提示一起移动，保留顺序和引用")
    _ = cue.apply(.move, delta: 0, original: page, to: &changed)
    try expect(changed.stageCues == page.stageCues, "拖回原处完整恢复同刻提示顺序")
    page.subtitleTrack = nil
    try expect(TimelineEditing.tracks(page) == [.cues] && hit(3, h / 2)?.itemID == first.id,
               "只有提示时紧贴标尺且无空字幕行")
    let id1 = UUID(), id2 = UUID()
    let starts = [id1: 3.0, id2: 8.0]
    try expect(TimelineEditing.movedStarts(starts, delta: -10) == [id1: 0, id2: 5], "组移动受最早起点限制")
    try expect(TimelineEditing.movedStarts(starts, delta: 90_000) == [id1: 86_395, id2: 86_400], "组移动受最晚起点限制")
}

/// 向真实滚动文档投送离屏事件，不启动放映、媒体或设备。
@MainActor private func verifyStageTrackGestures() throws {
    let editor = try EditorStore.blank()
    let back = StageLayer(kind: .text, name: "甲", start: 1, duration: 7)
    let front = StageLayer(kind: .text, name: "乙", start: 2, duration: 7)
    let subtitle = SubtitleCue(start: 1, end: 3, text: "序曲")
    let cue = StageCue(time: 4, text: "进场")
    editor.updatePage {
        $0.layers = [back, front]
        $0.subtitleTrack = SubtitleTrack(items: [subtitle])
        $0.stageCues = [cue]
    }
    let original = editor.page
    let timeline = LayerTimeline(page: original, selection: nil, time: 0, durations: [:],
                                 select: { editor.selectLayer($0) }, seek: { editor.playhead = $0 },
                                 update: { editor.updateLayer($0, final: $1) },
                                 toggleKeyframe: editor.toggleKeyframe, editor: editor)
    let size = CGSize(width: 880, height: 260)
    let view = NSHostingView(rootView: timeline.frame(width: size.width, height: size.height))
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    defer { window.contentView = nil; window.close() }
    view.layoutSubtreeIfNeeded()
    func find(in parent: NSView) -> NSView? {
        if let scroll = parent as? NSScrollView, let doc = scroll.documentView, doc.frame.width > size.width { return doc }
        return parent.subviews.lazy.compactMap { find(in: $0) }.first
    }
    guard let doc = find(in: view) else { throw StudioError.invalid("无法定位字幕和舞台提示时间轴。") }
    func mouse(_ type: NSEvent.EventType, _ seconds: Double, _ y: Double, flags: NSEvent.ModifierFlags = [], clicks: Int = 1) throws -> NSEvent {
        let x = TimelineEditing.labelWidth + seconds * TimelineEditing.initialScale
        let point = CGPoint(x: x, y: TimelineEditing.rulerHeight + y)
        guard let result = NSEvent.mouseEvent(with: type, location: doc.convert(point, to: nil), modifierFlags: flags,
                                               timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                               eventNumber: 1, clickCount: clicks, pressure: 1) else {
            throw StudioError.invalid("无法产生时间轴鼠标事件。")
        }
        return result
    }
    let h = TimelineEditing.trackHeight
    doc.mouseDown(with: try mouse(.leftMouseDown, 2, h / 2))
    try expect(editor.playhead == 1, "单击字幕定位到起点")
    doc.mouseDragged(with: try mouse(.leftMouseDragged, 3, h / 2))
    doc.mouseDragged(with: try mouse(.leftMouseDragged, 4, h / 2))
    try expect(editor.page.subtitleTrack?.items.first?.start == 3 && editor.activeGestureID != nil, "中途实时预览字幕位置")
    doc.mouseUp(with: try mouse(.leftMouseUp, 4, h / 2))
    try expect(editor.activeGestureID == nil && editor.playhead == 3, "松手提交且播放头跟随")
    editor.undo()
    try expect(editor.page == original, "字幕连续拖动一次撤销")
    editor.playhead = 2
    doc.mouseDown(with: try mouse(.leftMouseDown, 4, h * 1.5))
    doc.mouseDragged(with: try mouse(.leftMouseDragged, 6, h * 1.5))
    try expect(editor.page.stageCues?.first?.time == 6 && editor.playhead == 6, "提示标记可直接移动")
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
    doc.mouseUp(with: try mouse(.leftMouseUp, 6, h * 1.5))
    try expect(editor.activeGestureID == nil && editor.page == original && editor.playhead == 2 && editor.redoTitle != nil,
               "失焦撤回提示预览和播放头，保留重做链")
    let frontY = 2 * h + 14, backY = frontY + TimelineEditing.rowHeight
    doc.mouseDown(with: try mouse(.leftMouseDown, -1, frontY))
    doc.mouseDown(with: try mouse(.leftMouseDown, -1, backY, flags: .command))
    try expect(editor.selectedLayerIDs == [front.id, back.id], "修饰键点选轨名形成多选")
    doc.mouseDown(with: try mouse(.leftMouseDown, 4, frontY))
    doc.mouseDragged(with: try mouse(.leftMouseDragged, 2, frontY))
    doc.mouseUp(with: try mouse(.leftMouseUp, 2, frontY))
    try expect(editor.page.layers.map(\.start) == [0, 1] && editor.selectedLayerIDs.count == 2, "多选片段按共同限幅平移")
    editor.undo()
    try expect(editor.page == original, "多选移动一次撤销")
    doc.mouseDown(with: try mouse(.leftMouseDown, 4, 1.5 * h))
    editor.updatePage { $0.stageCues = nil }
    doc.mouseDragged(with: try mouse(.leftMouseDragged, 7, 1.5 * h))
    doc.mouseUp(with: try mouse(.leftMouseUp, 7, 1.5 * h))
    try expect(editor.page.stageCues == nil && editor.activeGestureID == nil, "按下到第一次位移之间已失效的提示不能复活")
    editor.undo()
    doc.mouseDown(with: try mouse(.leftMouseDown, 4, 1.5 * h, clicks: 2))
    try expect(editor.playhead == 4 && editor.activeSheet == .captions && editor.captionCueID == cue.id,
               "双击提示打开对应条目的编辑器")
    editor.activeSheet = nil
}
