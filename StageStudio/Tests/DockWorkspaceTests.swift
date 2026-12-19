import AppKit
import SwiftUI

@MainActor func runDockWorkspaceTests() throws {
    try checkDockGeometry()
    try checkDockCombinations()
    try checkWorkspaceArchive()
    try checkWorkspaceState()
    try checkDockMouseInput()
}

private func checkDockGeometry() throws {
    let layout = DockLayout()
    let window = EditorLayout(size: CGSize(width: 1100, height: 680))
    let size = CGSize(width: 1100, height: 565)
    func measure(_ item: DockLayout) -> DockGeometry {
        DockGeometry(size: size, layout: item, editor: window)
    }
    let geo = measure(layout)
    try expect(geo.frames[.navigator]?.width == window.navigatorWidth &&
               geo.frames[.inspector]?.width == window.inspectorWidth &&
               geo.frames[.timeline]?.height == window.trackHeight(nil), "首次启动保留两侧栏和时间轴尺寸")
    try expect(geo.canvas.width > 600 && geo.canvas.height > 200 &&
               geo.frames[.notes]!.maxY < geo.frames[.timeline]!.minY, "默认备注位于时间轴上方，紧凑窗口留出舞台")
    let start = CGPoint(x: 15, y: 12)
    func drag(_ target: CGPoint, force: Bool = false) -> DockMove {
        DockMove(panel: .navigator, start: start, point: target, forceFloat: force)
    }
    for (point, edge) in [(CGPoint(x: 3, y: 120), DockEdge.left), (CGPoint(x: 1095, y: 250), .right),
                          (CGPoint(x: 450, y: 8), .top), (CGPoint(x: 460, y: 560), .bottom)] {
        try expect(geo.destination(drag(point)) == edge && geo.moved(drag(point))[.navigator].edge == edge,
                   "四边停靠命中与实际落点一致")
    }

    let top = geo.moved(drag(CGPoint(x: 950, y: 120)))
    let bottom = geo.moved(drag(CGPoint(x: 950, y: 475)))
    try expect(top.visible(at: .right).map(\.id) == [.navigator, .inspector] &&
               bottom.visible(at: .right).map(\.id) == [.inspector, .navigator], "在面板上半部或下半部插入")
    let right = measure(top)
    let split = right.resized(.split(.navigator, .inspector), by: CGSize(width: 0, height: 34))
    let changed = measure(split)
    try expect(abs(changed.frames[.navigator]!.height - right.frames[.navigator]!.height - 34) < 0.001 &&
               abs(changed.frames[.inspector]!.height - right.frames[.inspector]!.height + 34) < 0.001,
               "同栏调整分隔线时邻接面板分享高度")
    var reordered = split
    reordered.reorder(.navigator, by: 1)
    try expect(reordered.visible(at: .right).map(\.id) == [.inspector, .navigator], "排序菜单可代替拖放")
    reordered.resetSize(.split(.inspector, .navigator))
    try expect(reordered.visible(at: .right).allSatisfy { $0.share == nil }, "复位拆分比例")
    let taller = geo.resized(.height(.timeline), by: CGSize(width: 0, height: -45))
    let wider = geo.resized(.column(.right), by: CGSize(width: -40, height: 0))
    try expect(measure(taller).canvas.height == geo.canvas.height - 45 &&
               measure(wider).canvas.width == geo.canvas.width - 40, "上下、左右分隔线按画布侧的方向调整尺寸")
    let huge = geo.resized(.column(.left), by: CGSize(width: 20000, height: 0))
    try expect(measure(huge).canvas.width >= 470, "拖过边界也不能占满舞台")
    var squeezed = layout
    squeezed.leftWidth = 900
    squeezed.rightWidth = 900
    squeezed[.notes].height = 450
    squeezed[.timeline].height = 450
    let small = measure(squeezed)
    let narrowed = measure(small.resized(.column(.left), by: CGSize(width: -20, height: 0)))
    try expect(abs(narrowed.canvas.width - small.canvas.width - 20) < 0.01 &&
               abs(narrowed.frames[.inspector]!.width - small.frames[.inspector]!.width) < 0.01,
               "窗口缩小后拖窄一侧，另一侧不会突然增宽")
    let shorter = measure(small.resized(.height(.notes), by: CGSize(width: 0, height: 20)))
    try expect(abs(shorter.canvas.height - small.canvas.height - 20) < 0.01 &&
               abs(shorter.frames[.timeline]!.height - small.frames[.timeline]!.height) < 0.01,
               "窗口缩小后调整备注高度，时间轴不跳动")

    let floating = geo.moved(drag(CGPoint(x: 410, y: 150)))
    let floatGeo = measure(floating)
    try expect(floating[.navigator].edge == .floating && floatGeo.canvas.width > geo.canvas.width, "拖到画布让出原侧栏")
    try expect(floatGeo.destination(drag(floatGeo.labelPosition(for: .left))) == .left,
               "空靠边区域可直接拖到标签上")
    try expect(floatGeo.frames[.navigator]?.origin == CGPoint(x: 395, y: size.height - 465 - 7), "浮窗在工作区下沿回收")
    let back = floatGeo.moved(DockMove(panel: .navigator, start: CGPoint(x: 410, y: 105),
                                       point: CGPoint(x: 4, y: 200), forceFloat: false))
    try expect(back[.navigator].edge == .left && measure(back).canvas == geo.canvas, "浮动面板可拖回原侧栏")
    let forced = geo.moved(drag(CGPoint(x: -200, y: -300), force: true))
    try expect(forced[.navigator].edge == .floating && measure(forced).frames[.navigator]?.origin == CGPoint(x: 7, y: 7),
               "按住 ⌥ 强制浮动，指针越界时保持标题可见")
    let enlarged = floatGeo.resized(.floating(.navigator), by: CGSize(width: 200, height: 500))
    try expect(measure(enlarged).frames[.navigator]!.width == 428 &&
               measure(enlarged).frames[.navigator]!.maxY <= size.height, "浮动面板拖角缩放不超出窗口")
    var hidden = layout
    for id in DockPanel.allCases { hidden[id].visible = false }
    try expect(measure(hidden).canvas == CGRect(origin: .zero, size: size) && measure(hidden).dividers.isEmpty,
               "隐藏所有面板完全释放舞台")
    var collapsed = layout
    collapsed.timelineCollapsed = true
    try expect(measure(collapsed).frames[.timeline]?.height == 38, "折叠时仍保留时间轴工具条")
    try expect(measure(floating.forPreview()).frames.keys.sorted(by: { $0.rawValue < $1.rawValue }) == [.inspector],
               "页面预览不显示浮窗、备注、时间轴")
}

private func checkDockCombinations() throws {
    for size in [CGSize(width: 1080, height: 525), CGSize(width: 1600, height: 930), CGSize(width: 640, height: 310)] {
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01)
        let editor = EditorLayout(size: size)
        let valid = (0..<625).allSatisfy { index in
            var layout = DockLayout()
            var remaining = index
            for panel in DockPanel.allCases {
                layout[panel].edge = DockEdge.allCases[remaining % 5]
                layout[panel].floatingFrame = CGRect(x: -900, y: 7000, width: 1600, height: 988)
                layout[panel].height = 400
                remaining /= 5
            }
            layout.leftWidth = 800
            layout.rightWidth = 900
            let geo = DockGeometry(size: size, layout: layout, editor: editor)
            var docked = [geo.canvas]
            guard geo.canvas.width > 200, geo.canvas.height > 100, bounds.contains(geo.canvas) else { return false }
            for panel in DockPanel.allCases {
                guard let frame = geo.frames[panel], bounds.contains(frame), frame.width > 0, frame.height > 0 else { return false }
                if layout[panel].edge == .floating { continue }
                if docked.contains(where: { $0.intersects(frame.insetBy(dx: 0.01, dy: 0.01)) }) { return false }
                docked.append(frame)
            }
            return true
        }
        try expect(valid, "窗口 \(size) 的 625 种停靠组合均保留舞台，不重叠，浮窗可回收")
    }
}

private func checkWorkspaceArchive() throws {
    var state = WorkspaceLayoutArchive()
    let original = state.current
    guard let first = state.save("  Editing  ") else { throw StudioError.invalid("无法保存工作区布局") }
    try expect(state.saved.first?.name == "Editing" && state.save("eDITING") == nil && state.save(" \n ") == nil &&
               state.save(String(repeating: "x", count: 49)) == nil, "布局名去空白、校验长度、忽略大小写去重")
    state.current.move(.notes, to: .floating)
    state.current[.notes].floatingFrame = CGRect(x: 440, y: 210, width: 360, height: 180)
    state.current[.inspector].visible = false
    let second = state.save("校对")!
    try expect(!state.rename(second, to: "Editing") && state.rename(second, to: "排练") &&
               state.saved.last?.id == second, "重命名保留布局编号并拒绝重复")
    let custom = state.current
    state.load(first)
    try expect(state.current == original, "命名布局是独立快照")
    state.load(second)
    state.overwrite(first)
    state.remove(second)
    try expect(state.current == custom && state.saved.count == 1 && state.saved.first?.layout == custom,
               "替换与删除保留当前布局和其他命名快照")
    let data = try JSONEncoder().encode(state)
    try expect(try JSONDecoder().decode(WorkspaceLayoutArchive.self, from: data).normalized() == state, "布局完整往返")
    state.current.items = [DockItem(.notes), DockItem(.notes)]
    state.current[.notes].height = -.infinity
    state.current.leftWidth = -90
    let repaired = state.normalized()
    try expect(Set(repaired.current.items.map(\.id)).count == 4 && repaired.current.items.count == 4 &&
               repaired.current[.notes].height == nil && repaired.current.leftWidth == nil, "修复缺失、重复面板及无效尺寸")
}

@MainActor private func checkWorkspaceState() throws {
    let suite = "org.muxu.tests.dock." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = try EditorStore.blank()
    let initial = model.state
    let workspace = model.workspace
    workspace.connect(to: model, defaults: defaults)
    workspace.update(in: model) { $0.timelineCollapsed = true }
    model.showTimeline = true
    try expect(!workspace.archive.current.timelineCollapsed, "动画检查器可直接展开已折叠的时间轴")
    model.showInspector = false
    model.showNotes = false
    workspace.update(in: model) { layout in
        layout.move(.timeline, to: .floating)
        layout[.timeline].floatingFrame = CGRect(x: 172, y: 60, width: 755, height: 312)
    }
    var draft = workspace.snapshot(in: model)
    draft.save("剪辑")
    try expect(workspace.archive.saved.isEmpty, "管理面板取消前不写入半成品")
    workspace.apply(draft, in: model)
    let restored = try EditorStore.blank()
    restored.workspace.connect(to: restored, defaults: defaults)
    try expect(restored.workspace.archive == draft && !restored.showInspector && !restored.showNotes &&
               restored.showTimeline, "下次启动恢复上次浮动几何、显示状态及命名布局")
    model.restoreDefaultWorkspace()
    try expect(model.showInspector && model.showNotes && workspace.archive.current == DockLayout() &&
               workspace.archive.saved == draft.saved, "复位仍保留已命名的布局")
    workspace.undo(in: model)
    try expect(workspace.archive == draft && !model.showNotes && workspace.canRedo, "独立撤销同步工具栏的显示状态")
    workspace.redo(in: model)
    try expect(model.showNotes && workspace.archive.current == DockLayout(), "重做布局")
    model.editingGame = true
    model.requestWorkspaceLayouts()
    workspace.update(in: model) { $0.move(.navigator, to: .right) }
    try expect(model.activeSheet == nil && workspace.archive.current == DockLayout(), "编辑游戏时不接收舞台面板命令")
    model.editingGame = false
    try expect(initial == model.state && !model.dirty && model.undoTitle == nil,
               "布局更改不写入演出文稿、编辑选区及文稿撤销记录")
    defaults.set(Data([0, 255, 10]), forKey: WorkspaceLayouts.preferenceKey)
    let clean = try EditorStore.blank()
    clean.workspace.connect(to: clean, defaults: defaults)
    try expect(clean.workspace.archive == WorkspaceLayoutArchive(), "本机偏好损坏仍可使用标准布局打开")
}

/// 直接向离屏的 SwiftUI 宿主派发鼠标事件。覆盖真实手柄和分隔线，避免只测试排列算法。
@MainActor private func checkDockMouseInput() throws {
    let model = try EditorStore.blank()
    model.workspace.connect(to: model, defaults: nil)
    let size = CGSize(width: 1130, height: 618)
    let layout = EditorLayout(size: CGSize(width: 1130, height: 735))
    let view = NSHostingView(rootView: DockWorkspace(model: model, layout: layout).frame(width: size.width, height: size.height))
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    defer { window.contentView = nil; window.close() }
    func settle() {
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        view.layoutSubtreeIfNeeded()
    }
    func geometry() -> DockGeometry {
        DockGeometry(size: size, layout: model.workspace.archive.current, editor: layout)
    }
    func send(_ type: NSEvent.EventType, _ point: CGPoint) throws {
        let location = view.convert(point, to: nil)
        guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 1, clickCount: 1, pressure: 1) else {
            throw StudioError.invalid("无法生成面板测试鼠标事件")
        }
        switch type {
        case .leftMouseDown: view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        case .leftMouseUp: view.mouseUp(with: event)
        default: break
        }
        settle()
    }
    func drag(_ a: CGPoint, _ b: CGPoint) throws {
        let before = model.workspace.archive
        try send(.leftMouseDown, a)
        for factor in [0.15, 0.53, 1.0] {
            try send(.leftMouseDragged, CGPoint(x: a.x + factor * (b.x - a.x), y: a.y + factor * (b.y - a.y)))
        }
        try expect(model.workspace.archive == before, "悬停预览不写入布局历史")
        try send(.leftMouseUp, b)
    }
    settle()
    guard let bar = geometry().dividers.first(where: { $0.id == .column(.left) }) else {
        throw StudioError.invalid("导航栏缺少可拖动分隔线")
    }
    try drag(CGPoint(x: bar.frame.midX, y: 230), CGPoint(x: bar.frame.midX + 40, y: 230))
    try expect(model.workspace.archive.current.leftWidth == layout.navigatorWidth + 40, "实际拖动侧栏分隔线")
    try drag(CGPoint(x: 18, y: 12), CGPoint(x: 460, y: 200))
    guard let rect = geometry().frames[.navigator] else { throw StudioError.invalid("导航器浮动后丢失") }
    try expect(model.workspace.archive.current[.navigator].edge == .floating && rect.minX > 0, "实际拖动导航器到舞台上浮动")
    try drag(CGPoint(x: rect.minX + 18, y: rect.minY + 11), CGPoint(x: 1120, y: 200))
    try expect(model.workspace.archive.current.visible(at: .right).map(\.id) == [.navigator, .inspector],
               "浮窗拖回检查器上方停靠")
}
