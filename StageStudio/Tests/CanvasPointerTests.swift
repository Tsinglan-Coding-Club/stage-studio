import AppKit
import SwiftUI

/// 用离屏原生窗口保留真实的翻转、偏移、文本子视图和事件坐标系。不移动系统鼠标。
@MainActor private final class PointerCanvasFixture {
    private final class Root: NSView { override var isFlipped: Bool { true } }
    let editor: EditorStore
    let window: NSWindow
    let view: StageCanvasView
    var scale: CGFloat { view.bounds.width / 2560 }

    init(_ layers: [StageLayer], selected: UUID?, scale: CGFloat = 0.5) throws {
        let editor = try EditorStore.blank()
        self.editor = editor
        for layer in layers { editor.addLayer(layer) }
        editor.selectLayer(selected)
        let frame = CGSize(width: 2560*scale, height: 800*scale)
        let content = CGRect(x: 0, y: 0, width: frame.width+100, height: frame.height+80)
        window = NSWindow(contentRect: content, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        view = StageCanvasView(canvas: StageCanvas(frameData: editor.assets.editFrame(editor.page), selection: selected,
            interactive: true, select: { editor.selectLayer($0) }, edit: editor.editLayer,
            transform: { editor.changePose($0, pose: $1, final: $2) }, remove: editor.removeLayer, editor: editor))
        window.contentView = Root(frame: content)
        window.contentView!.addSubview(view)
        view.frame = CGRect(origin: CGPoint(x: 51, y: 36), size: frame)
        view.layoutSubtreeIfNeeded()
        view.updateTrackingAreas()
    }
    func close() {
        editor.finishInlineText()
        window.contentView = nil
        window.close()
    }
    func sync() {
        var next = view.canvas
        next.selection = editor.layerID
        next.frameData = editor.assets.editFrame(editor.page, time: editor.playhead)
        view.prepareForUpdate(next)
        view.canvas = next
        view.syncOverlays()
    }
    func point(_ pose: StageTransform, _ x: CGFloat, _ y: CGFloat) -> CGPoint {
        let p = CanvasGeometry.world(CGPoint(x: x, y: y), in: pose)
        return CGPoint(x: p.x * scale, y: p.y * scale)
    }
    func event(_ type: NSEvent.EventType, at p: CGPoint, flags: NSEvent.ModifierFlags = [], count: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: count, pressure: 1)!
    }
    func hit(_ p: CGPoint) -> NSView? { view.hitTest(view.convert(p, to: view.superview)) }
    func move(_ p: CGPoint, _ flags: NSEvent.ModifierFlags = []) {
        view.mouseMoved(with: event(.mouseMoved, at: p, flags: flags))
    }
    func down(_ p: CGPoint, _ flags: NSEvent.ModifierFlags = [], count: Int = 1) {
        view.mouseDown(with: event(.leftMouseDown, at: p, flags: flags, count: count))
    }
    func drag(_ p: CGPoint, _ flags: NSEvent.ModifierFlags = []) {
        view.mouseDragged(with: event(.leftMouseDragged, at: p, flags: flags))
    }
    func up(_ p: CGPoint, _ flags: NSEvent.ModifierFlags = []) {
        view.mouseUp(with: event(.leftMouseUp, at: p, flags: flags))
    }
}

@MainActor func runCanvasPointerTests() throws {
    let pose = StageTransform(x: 1280, y: 398, width: 800, height: 240, rotation: 27)
    var title = StageLayer(kind: .text, name: "标题", transform: pose, text: "主音归来", fontSize: 76, bold: false)
    title.textDetails = TextDetails(anchor: .middle, autoHeight: false)
    try checkCanvasControls(title)
    try checkPointerText(title)
    try checkPointerOcclusion(title)
    try checkPointerMove(title)
    try checkPointerResize(title)
    try checkResizeConstraints(title)
    try checkPointerSurface()
}

@MainActor private func checkCanvasControls(_ item: StageLayer) throws {
    let handles: [(CGFloat,CGFloat)] = [(-1,-1),(0,-1),(1,-1),(1,0),(1,1),(0,1),(-1,1),(-1,0)]
    let directions: [StudioPointer] = [.resizeNWSE,.resizeVertical,.resizeNESW,.resizeHorizontal]
    for index in [-9,-2,-1,0,1,2,3,4,9] {
        let angle = Double(index)*45
        var layer = item; layer.transform.rotation = angle
        layer.transform.width = 488
        let pose = layer.transform
        for scale in [0.15, 0.30, 0.90] {
            let fixture = try PointerCanvasFixture([layer], selected: layer.id, scale: scale)
            defer { fixture.close() }
            let view = fixture.view
            for (i,h) in handles.enumerated() {
                let p = fixture.point(pose, h.0*pose.width/2, h.1*pose.height/2)
                let expected = directions[((i+index)%4+4)%4]
                fixture.move(p)
                try expect(view.displayedPointer == expected, "拉伸方向应随旋转变化，角度 \(angle)，比例 \(scale)，手柄 \(i)")
                fixture.down(p)
                view.updatePointer(at: .zero, modifiers: [])
                try expect(view.displayedPointer == expected, "按下后越过空白仍保持拉伸方向")
                fixture.up(p)
            }
            let rotate = fixture.point(pose, 0, -pose.height/2-24/scale)
            fixture.move(rotate)
            try expect(view.displayedPointer == .rotate && view.toolTip?.contains("15°") == true, "旋转把手距上边固定 24 个屏幕点")
            fixture.move(.init(x: -1, y: 0))
            try expect(view.displayedPointer == nil && view.toolTip == nil, "移出画布释放指针和说明")
            try expect(fixture.editor.layer == layer && fixture.editor.inlineText == nil, "未拖动控制点不会修改文本、尺寸和选择")
        }
    }
    try expect(StudioPointer.resize(direction: .zero) == .arrow &&
               StudioPointer.resize(direction: CGPoint(x: 1, y: 0), rotation: .nan) == .arrow, "退化方向不能产生无效光标")
    for type in StudioPointer.allCases {
        let cursor = type.cursor, size = cursor.image.size
        try expect(size.width > 0 && size.height > 0 && CGRect(origin: .zero, size: size).contains(cursor.hotSpot),
                   "每种指针的热点都位于可见图像范围内")
    }
    let tiny = StageLayer(kind: .image, name: "小图", transform: .init(x: 1100, y: 380, width: 20, height: 20))
    let fixture = try PointerCanvasFixture([tiny], selected: tiny.id)
    defer { fixture.close() }
    fixture.move(fixture.point(tiny.transform, 10, 0))
    try expect(fixture.view.displayedPointer == .resizeHorizontal, "小框手柄的热区重叠时取最近手柄")
    let center = fixture.point(tiny.transform, 0, 0)
    fixture.move(center)
    try expect(fixture.view.displayedPointer == .move, "十点宽小框中央仍有移动入口")
    fixture.down(center)
    let end = CGPoint(x: center.x+12, y: center.y)
    fixture.drag(end, .option); fixture.up(end)
    try expect(fixture.editor.layer?.transform.x == tiny.transform.x+24 &&
               fixture.editor.layer?.transform.width == tiny.transform.width, "从小框中心拖动不误拉伸")
    var tinyText = tiny; tinyText.kind = .text; tinyText.text = "字"; tinyText.fontSize = 12
    let textFixture = try PointerCanvasFixture([tinyText], selected: tinyText.id)
    defer { textFixture.close() }
    textFixture.move(center)
    try expect(textFixture.view.displayedPointer == .text, "十点宽文字框中央仍提示文字编辑")
    textFixture.down(center); textFixture.up(center)
    try expect(textFixture.editor.inlineText?.id == tinyText.id, "小框文字可直接点进编辑")
}

@MainActor private func checkPointerText(_ title: StageLayer) throws {
    let pose = title.transform
    let f = try PointerCanvasFixture([title], selected: nil)
    defer { f.close() }
    let view = f.view, editor = f.editor
    let text = f.point(pose, -94, 0), blank = f.point(pose, 315, 45)
    let border = f.point(pose, 394, -48), handle = f.point(pose, 396, 118)
    let before = editor.state
    try expect(f.window.acceptsMouseMovedEvents && view.trackingAreas.contains(where: {
        $0.options.contains([.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .inVisibleRect, .activeInKeyWindow])
    }), "可见编辑区域订阅完整原生鼠标与光标事件")
    f.move(blank)
    try expect(view.displayedPointer == .move, "文字的横向留白可拖移整框")
    f.move(f.point(pose, 0, -92))
    try expect(view.displayedPointer == .move, "垂直锚点以上的留白可拖移整框")
    f.move(text)
    try expect(view.displayedPointer == .text && view.toolTip?.contains("插入点") == true, "未选中文本的实际字行提示原位插入")
    try expect(editor.state == before && editor.inlineText == nil && f.window.firstResponder !== view,
               "悬停不能修改文稿、选区或焦点")
    f.down(text); f.sync()
    f.drag(CGPoint(x: text.x+1, y: text.y+1)); f.up(text)
    try expect(editor.inlineText?.id == title.id && editor.layer == title, "单击字行轻微抖动仍进入编辑且不移动")
    f.sync()
    guard let input = view.textHost?.input, let request = editor.inlineText else { throw StudioError.invalid("未创建原生编辑框") }
    input.focus(request, pose: pose)
    try expect(f.window.firstResponder === input && input.selectedRange().length == 0 && input.selectedRange().location == 1,
               "旋转文字内单击按字形位置落到第一字之后")
    try expect(f.hit(text) === input && f.hit(blank) === input, "编辑时内区交给 NSTextView 负责原生拖选")
    try expect(f.hit(border) === view && f.hit(handle) === view, "编辑时无论框内外，边和手柄均交给画布")
    input.setMarkedText("yin", selectedRange: .init(location: 3, length: 0), replacementRange: .init(location: NSNotFound, length: 0))
    let marked = input.markedRange(), selection = input.selectedRange(), content = input.string
    f.move(handle)
    try expect(view.displayedPointer == .resizeVertical, "输入法候选期间可观察旋转手柄反馈")
    f.move(border)
    try expect(view.displayedPointer == .move, "编辑中的边缘仍然提示整框移动")
    f.move(text)
    try expect(view.displayedPointer == .text && view.toolTip == nil && f.window.firstResponder === input,
               "移回原生文字时恢复 I 形且没有悬浮提示遮挡选字")
    try expect(input.hasMarkedText() && input.markedRange() == marked && input.selectedRange() == selection &&
               input.string == content && editor.layer == title, "悬停和命中测试不能提交、丢失或挪动中文候选")
    input.insertText("音", replacementRange: marked)
    try expect(editor.layer?.text == "主音音归来", "候选在原插入点仅提交一次")
    editor.finishInlineText(cancel: true); f.sync()
    f.down(blank); f.up(blank)
    try expect(editor.inlineText == nil && editor.layer == title, "大块空白单击只选框")
    f.down(blank, count: 2)
    try expect(editor.inlineText?.id == title.id, "保留双击空白进入文字编辑")
    editor.finishInlineText(cancel: true); f.sync()
    view.canvas.interactive = false
    f.move(text); f.down(text); f.up(text)
    try expect(view.displayedPointer == nil && editor.inlineText == nil && editor.layer == title, "预览画布不提示或触发编辑")
    var multi = title
    multi.text = "主音归来\n剧"; multi.alignment = .right; multi.textDetails?.anchor = .bottom
    let lines = StageTextLayout.lineRects(multi, size: CGSize(width: 800, height: 460))
    try expect(lines.count == 2 && lines[1].minX > lines[0].minX && lines[1].maxY > 450 && lines[0].minY > 200,
               "多行文字沿用与绘制一致的右对齐和底部锚点")
    multi.text = ""
    try expect(StageTextLayout.lineRects(multi, size: pose.rect.size) == [CGRect(origin: .zero, size: pose.rect.size)],
               "空文本框内部仍保留输入入口")
}

@MainActor private func checkPointerMove(_ title: StageLayer) throws {
    var front = title; front.transform.rotation = 0
    let back = StageLayer(kind: .image, name: "底图", transform: front.transform)
    var transparent = back.copied(); transparent.transform.opacity = 0
    var locked = back.copied(); locked.locked = true
    var hidden = back.copied(); hidden.hidden = true
    let sound = StageLayer(kind: .music, name: "音乐", transform: front.transform)
    let f = try PointerCanvasFixture([back, front, transparent, locked, hidden, sound], selected: front.id)
    defer { f.close() }
    let p = f.point(front.transform, 0, 0), end = CGPoint(x: p.x+55, y: p.y+3)
    f.move(p)
    try expect(f.view.displayedPointer == .text, "隐藏、锁定、透明和音频图层不拦截文字命中")
    f.move(p,.option)
    try expect(f.view.displayedPointer == .pointingHand && f.view.toolTip?.contains("底图") == true &&
               f.editor.layerID == front.id, "按住 ⌥ 预告可选下层但不提前切换")
    f.down(p,.option)
    try expect(f.editor.layerID == front.id, "按下期间不抢选底图")
    f.up(p,.option); f.sync()
    try expect(f.editor.layerID == back.id && f.editor.inlineText == nil, "⌥ 单击穿透且不进入文字编辑")
    f.down(p,.option); f.up(p,.option); f.sync()
    try expect(f.editor.layerID == front.id, "⌥ 再次单击循环回最上可操作层")
    f.down(p,.option); f.drag(end,.option); f.sync()
    try expect(f.editor.layer?.transform.x == 1390 && f.editor.layer?.transform.y == 404 &&
               f.editor.page.layers.first == back && f.view.displayedPointer == .closedHand, "⌥ 拖动仍移动按下时选中层并绕过吸附")
    f.view.mouseExited(with: f.event(.mouseMoved, at: .init(x: -1, y: -1)))
    try expect(f.view.displayedPointer == .closedHand, "越界拖动时不被其他悬停指针替换")
    f.up(.init(x: -1, y: -1))
    try expect(f.view.displayedPointer == nil && f.editor.undoTitle == "调整图层", "框外松手即清除抓手")
    f.editor.undo(); f.sync()
    try expect(f.editor.layer == front && f.editor.redoTitle != nil, "一步撤销返回拖动前")
    for syncBeforeRelease in [true, false] {
        f.down(p); f.drag(end, .option)
        try expect(f.editor.activeGestureID != nil, "第一次位置变化启动文稿手势")
        f.editor.undo()
        if syncBeforeRelease { f.sync() }
        f.drag(.init(x: end.x+10, y: end.y)); f.up(end); f.sync()
        try expect(f.editor.layer == front && f.editor.redoTitle != nil && f.editor.activeGestureID == nil,
                   "拖动中撤销，迟到的拖动及松手均不得复写旧变换")
        f.editor.redo(); f.sync()
        try expect(f.editor.layer?.transform.x == 1390, "拖动中撤销后仍能重做上一预览位置")
        f.editor.undo(); f.sync()
    }
    f.down(p); f.drag(end,.shift); f.sync()
    try expect(f.editor.layer?.transform.x == 1390 && f.editor.layer?.transform.y == 398, "⇧ 水平移动时不能被舞台中心跨轴吸附")
    f.view.cancelOperation(nil); f.sync(); f.up(end)
    try expect(f.editor.layer == front && f.editor.redoTitle != nil && f.editor.inlineText == nil,
               "Esc 丢弃本次拖动，迟到的松手不提交也不清空重做")
    f.down(p); f.drag(end)
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: f.window)
    f.sync(); f.up(end)
    try expect(f.editor.layer == front && f.view.displayedPointer == nil, "失焦还原变换并释放持有的光标")
    var animated = front
    animated.keyframes = [LayerKeyframe(time: 2, transform: front.transform)]
    f.editor.updateLayer(animated); f.editor.playhead = 1; f.sync()
    f.down(p); f.drag(end); f.sync()
    try expect(f.editor.layer?.keyframes.count == 2, "拖动带动画对象时预览新增关键帧")
    f.view.cancelOperation(nil); f.sync()
    try expect(f.editor.layer == animated, "撤销未完成手势同时删除预览中创建的关键帧")
}

@MainActor private func checkPointerOcclusion(_ title: StageLayer) throws {
    var cover = StageLayer(kind: .image, name: "透明前景", assetID: UUID(), transform: title.transform)
    let f = try PointerCanvasFixture([title, cover], selected: nil)
    defer { f.close() }
    let image = NSImage(size: .init(width: 200, height: 200))
    image.lockFocus()
    NSColor.clear.setFill(); NSRect(x: 0, y: 0, width: 200, height: 200).fill(using: .copy)
    NSColor.red.setFill(); NSRect(x: 100, y: 0, width: 100, height: 200).fill()
    image.unlockFocus()
    f.view.canvas.frameData.image = { _ in image }
    let left = f.point(title.transform, -60, 0), right = f.point(title.transform, 40, 0)
    f.move(left)
    try expect(f.view.displayedPointer == .text, "旋转前景图的透明部分不挡后方文字")
    f.move(right)
    try expect(f.view.displayedPointer == .move && f.view.toolTip?.contains("透明前景") == true, "不透明部分可选中前景")
    f.move(f.point(title.transform, 140, 0))
    try expect(f.view.displayedPointer == .text, "等比适配后的素材框留白可穿透")
    cover.crop.left = 0.5
    f.view.canvas.frameData.page.layers[1] = cover
    f.move(f.point(title.transform, -30, 0))
    try expect(f.view.displayedPointer == .move, "裁去透明半边后正确命中居中的可见内容")
    cover.crop.left = 0; cover.crop.right = 0.5
    f.view.canvas.frameData.page.layers[1] = cover
    f.move(right)
    try expect(f.view.displayedPointer == .text, "裁去不透明部分后鼠标指示文字编辑")
    f.down(right); f.up(right)
    try expect(f.editor.inlineText?.id == title.id, "点在透明处编辑的是指针预告的同一段文字")
}

@MainActor private func checkPointerResize(_ title: StageLayer) throws {
    var layer = title
    layer.textDetails = TextDetails(anchor: .top)
    layer.text = "主音归来 · 文字框随排版增高"
    let f = try PointerCanvasFixture([layer], selected: layer.id)
    defer { f.close() }
    let origin = layer.transform
    let right = f.point(origin, origin.width/2, 0), end = f.point(origin, origin.width/2 - 540, 0)
    f.down(right); f.drag(end); f.sync()
    guard let resized = f.editor.layer?.transform else { throw StudioError.invalid("缩放时丢失文字图层") }
    try expect(resized.height > origin.height && abs(resized.width-260) < 0.01, "拖窄旋转文字即时自动增高")
    let actual = f.point(resized, resized.width/2, resized.height/2)
    try expect(f.view.pointer(at: actual, modifiers: []) == .resizeVertical, "拖动中的手柄与自动增高后的版面一致")
    let fixed = f.point(origin, -origin.width/2, -origin.height/2), after = f.point(resized, -resized.width/2, -resized.height/2)
    try expect(hypot(after.x-fixed.x, after.y-fixed.y) < 0.001, "文字自动增高后左上锚点不动")
    f.up(end); f.sync()
    try expect(f.view.pointer(at: actual, modifiers: []) == .resizeVertical && f.editor.layer?.transform == resized,
               "松手后选框、手柄和已写入的版面一致")
    f.editor.undo(); f.sync()
    try expect(f.editor.layer == layer, "一次撤销恢复文字变换")
    let rotate = f.point(origin, 0, -origin.height/2-24/f.scale)
    let toward = f.point(origin, origin.height/2+24/f.scale, 0)
    f.down(rotate); f.drag(toward, .shift)
    try expect(f.editor.layer?.transform.rotation == 120 && f.view.displayedPointer == .rotate, "⇧ 拖动旋转把手以 15 度吸附")
    f.up(toward)
    let t = StageTransform(x: 1280, y: 398, width: 600, height: 160, rotation: 45)
    let box = CanvasGeometry.extent(t)
    var image = StageLayer(kind: .image, name: "斜图", transform: t)
    f.view.canvas.selection = nil
    f.view.canvas.frameData.page.layers = [image]
    f.move(CGPoint(x: (box.minX+1)*f.scale, y: (box.minY+1)*f.scale))
    try expect(f.view.displayedPointer == nil, "旋转后的轴对齐包围盒空角不提示可移动")
    image.locked = true
    f.view.canvas.frameData.page.layers = [image]
    f.move(f.point(t, 0, 0))
    try expect(f.view.displayedPointer == nil, "没有可选下层的锁定图不显示可拖提示")
}

@MainActor private func checkResizeConstraints(_ title: StageLayer) throws {
    var layer = title
    layer.textDetails = TextDetails(anchor: .top)
    layer.transform.rotation = -89
    let start = layer.transform
    let f = try PointerCanvasFixture([layer], selected: layer.id)
    defer { f.close() }
    let rotate = f.point(start, 0, -start.height/2-24/f.scale)
    var target = start; target.rotation = -91
    let pastBoundary = f.point(target, 0, -start.height/2-24/f.scale)
    f.down(rotate); f.drag(pastBoundary); f.up(pastBoundary)
    try expect(abs((f.editor.layer?.transform.rotation ?? 0)+91) < 0.0001,
               "旋转跨过负横轴只改变两度，不会向关键帧多写一圈")
    f.editor.undo(); f.sync()
    for h in [CGPoint(x: 0, y: -1), .init(x: 0, y: 1), .init(x: -1, y: -1), .init(x: 1, y: 1)] {
        let begin = f.point(start, h.x*start.width/2, h.y*start.height/2)
        let near = f.point(start, -h.x*start.width*0.44, -h.y*start.height*0.44)
        for flags: NSEvent.ModifierFlags in [[], [.shift]] {
            f.down(begin); f.drag(near, flags); f.sync()
            guard let result = f.editor.layer?.transform else { throw StudioError.invalid("自动高度缩放丢失选中图层") }
            let a = f.point(start, -h.x*start.width/2, -h.y*start.height/2)
            let b = f.point(result, -h.x*result.width/2, -h.y*result.height/2)
            try expect(hypot(a.x-b.x,a.y-b.y) < 0.001, "文字高度触底时对边或对角必须固定")
            try expect(result.height >= StageTextLayout.height(layer, width: result.width), "缩小后仍要完整容纳文字内容")
            if flags.contains(.shift) {
                try expect(abs(result.width/result.height - start.width/start.height) < 0.001, "自动增高和按住 ⇧ 等比约束应同时满足")
            }
            f.view.cancelOperation(nil); f.sync()
            try expect(f.editor.layer == layer, "取消约束缩放后还原起始图层")
        }
    }
}

@MainActor private func checkPointerSurface() throws {
    let size = CGSize(width: 240, height: 60)
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.contentView = nil; window.close() }
    let root = HStack(spacing: 0) {
        Color.blue.frame(width: 120, height: 60).studioPointer { point,_ in point.x < 75 ? .openHand : .resizeHorizontal }
        Color.orange.frame(width: 120, height: 60).studioPointer(.pencil).disabled(true)
    }
    let hosting = NSHostingView(rootView: root)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.04))
    func surfaces(_ root: NSView) -> [StudioPointerSurface] {
        if let view = root as? StudioPointerSurface { return [view] }
        return root.subviews.flatMap(surfaces)
    }
    let found = surfaces(hosting).sorted { $0.convert(.zero as CGPoint,to:hosting).x < $1.convert(.zero as CGPoint,to:hosting).x }
    try expect(found.count == 2, "SwiftUI 真实宿主保留非拦截的指针区域")
    guard found.count == 2 else { return }
    let p = CGPoint(x: 8, y: 16)
    found[0].updatePointer(at: p, modifiers: [])
    try expect(found[0].displayedPointer == .openHand && found[0].hitTest(p) == nil, "透明指针区域识别主体且不拦截点击")
    found[0].updatePointer(at: CGPoint(x: 115, y: 16), modifiers: [])
    try expect(found[0].displayedPointer == .resizeHorizontal, "同一 SwiftUI 区域内随位置切换手柄")
    found[0].setDragPointer(.resizeHorizontal)
    found[0].updatePointer(at: CGPoint(x: -43, y: -8), modifiers: [])
    try expect(found[0].displayedPointer == .resizeHorizontal, "SwiftUI 手势离开热区后保留抓住时的拉伸方向")
    found[0].setDragPointer(nil)
    found[0].updatePointer(at: p, modifiers: [])
    try expect(found[0].displayedPointer == .openHand, "松手后不再保留上一个拉伸方向")
    found[1].updatePointer(at: p, modifiers: [])
    try expect(found[1].displayedPointer == nil, "禁用的 SwiftUI 控件不显示写入指针")
}
