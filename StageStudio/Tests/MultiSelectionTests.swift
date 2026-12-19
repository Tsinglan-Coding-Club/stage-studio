import AppKit

@MainActor func runMultiSelectionTests() throws {
    let first = StageLayer(kind: .text, name: "甲", transform: .init(x: 320, y: 210, width: 180, height: 100),
                           text: "甲", fontSize: 40, textDetails: .init(anchor: .middle, autoHeight: false))
    let second = StageLayer(kind: .text, name: "乙", transform: .init(x: 870, y: 420, width: 240, height: 120),
                            text: "乙", fontSize: 48, textDetails: .init(anchor: .middle, autoHeight: false))
    let third = StageLayer(kind: .text, name: "丙", transform: .init(x: 1810, y: 650, width: 200, height: 130),
                           text: "丙", fontSize: 52)
    try checkLayerSelection(first, second, third)
    try checkSelectionTransforms(first, second)
    try checkSelectionCopies(first, second)
    try checkSelectionClipboard(first)
    try checkSelectionPointer(first, second, third)
}

@MainActor private func checkSelectionClipboard(_ original: StageLayer) throws {
    let source = try PackageStore()
    let artwork = try source.ingest(StudioResources.artwork("finale"))
    var text = original
    let style = ShowTextStyle(name: "舞台字", from: text)
    style.apply(to: &text)
    let picture = StageLayer(kind: .image, name: "图", assetID: artwork.id)
    let other = picture.copied()
    var project = StageProject()
    project.assets = [artwork]
    project.showDesign = ShowDesign(textStyles: [style])
    project.acts[0].scenes[0].pages[0].layers = [text, picture, other]
    let model = try EditorStore(project: project, assets: StudioAssets(store: source))
    model.selectAllLayers()
    model.copySelection()
    try expect(model.copiedLayers?.media == [artwork] && !model.dirty, "同一图片被多个图层引用，剪贴板仅保留一份素材")
    model.pasteSelection()
    try expect(model.page.layers.count == 6 && model.page.layers[3].textStyleID == style.id &&
               model.project.assets.count == 1, "同文稿粘贴保留样式引用和素材去重")
    model.undo()
    let target = try EditorStore.blank()
    target.copiedLayers = model.copiedLayers
    let before = target.state
    try target.pasteCopiedLayers()
    try expect(target.page.layers.count == 3 && target.selectedLayerIDs.count == 3 &&
               target.page.layers[0].textStyleID == nil && target.page.layers[0].characterFormat == text.characterFormat,
               "跨文稿粘贴保留文字外观，解除原全局样式引用")
    guard let imported = target.project.assets.first, let file = target.assets.store.url(for: imported.id) else {
        throw StudioError.invalid("跨文稿图片缺失")
    }
    try expect(target.project.assets.count == 1 && target.page.layers.suffix(2).allSatisfy { $0.assetID == imported.id } &&
               (try PackageStore.digest(file)) == artwork.sha256, "跨文稿导入一次并重映射所有共用图片，素材散列一致")
    try target.project.validateStructure()
    target.undo()
    try expect(target.state == before && !target.dirty, "跨文稿粘贴的对象及素材登记一起撤销")
}

@MainActor private func selectionEditor(_ layers: [StageLayer], game: GameDocument? = nil) throws -> EditorStore {
    var project = StageProject()
    project.acts[0].scenes[0].pages = [StagePage(layers: layers, game: game), StagePage()]
    return try EditorStore(project: project, assets: StudioAssets(store: PackageStore()))
}

@MainActor private func checkLayerSelection(_ a: StageLayer, _ b: StageLayer, _ c: StageLayer) throws {
    var locked = a.copied()
    locked.locked = true
    var hidden = b.copied()
    hidden.hidden = true
    let model = try selectionEditor([a, b, c, locked, hidden])
    let original = model.project
    model.selectLayers([a.id, b.id, locked.id, hidden.id, UUID()], primary: b.id)
    try expect(model.selectedLayerIDs == [a.id, b.id] && model.state.additionalLayerIDs == [a.id],
               "主对象与附选对象分开记录，跳过锁定、隐藏及不属于本页的编号")
    model.inspector = .layers
    model.selectLayerRow(c.id, modifiers: [.shift])
    try expect(model.layerID == c.id && model.state.additionalLayerIDs == [a.id, b.id] && model.inspector == .layers,
               "列表增选时继续显示图层面板")
    model.selectLayerRow(c.id, modifiers: [.command])
    try expect(model.layerID == b.id && model.selectedLayerIDs == [a.id, b.id], "移除主对象时选择层序靠前的剩余对象")
    model.selectLayerRow(locked.id, modifiers: [.command])
    try expect(model.selectedLayerIDs == [a.id, b.id], "修饰键不能将锁定图层加入批量操作")
    model.selectLayer(b.id)
    try expect(!model.hasMultipleLayers && model.selectedLayerIDs == [b.id], "点选相同主对象也会退出多选")
    model.selectAllLayers()
    try expect(model.selectedLayerIDs == [a.id, b.id, c.id] && model.project == original && !model.dirty && model.undoTitle == nil,
               "全选不修改文稿也不增加撤销步骤")
    let selection = model.state
    var changed = b
    changed.locked = true
    model.updateLayer(changed)
    try expect(model.selectedLayerIDs == [a.id, c.id], "锁定选中对象会自动移出多选")
    model.undo()
    try expect(model.state == selection, "撤销锁定同步恢复整组选区")
    model.arrangeSelectedLayers(.left)
    let left = model.page.layers.prefix(3).map { CanvasGeometry.extent($0.transform).minX }
    try expect(Set(left).count == 1 && model.page.layers[3] == locked && model.page.layers[4] == hidden, "左对齐保持未选对象不变")
    model.undo()
    model.arrangeSelectedLayers(.horizontalSpacing)
    let rects = model.page.layers.prefix(3).map { CanvasGeometry.extent($0.transform) }
    try expect(rects[1].minX - rects[0].maxX == rects[2].minX - rects[1].maxX &&
               model.page.layers[0] == a && model.page.layers[2] == c, "横向等间距扣除不同对象自身宽度，首尾固定")
    model.undo()
    model.arrangeSelectedLayers(.verticalCenters)
    try expect(model.page.layers[1].transform.y == (a.transform.y + c.transform.y) / 2, "纵向中心均分")
    model.undo()
    model.selectLayers([a.id, c.id])
    model.orderSelectedLayers(front: true)
    try expect(model.page.layers.suffix(2).map(\.id) == [a.id, c.id], "整组置顶保留组内层序")
    model.undo()
    model.selectPage(model.project.pages[1].id)
    try expect(model.selectedLayerIDs.isEmpty && !model.hasMultipleLayers && model.project == original && !model.dirty,
               "切页不会带入其他页面的选区")
    let rotated = StageTransform(x: 400, y: 300, width: 200, height: 40, rotation: 45)
    let outer = CanvasGeometry.extent(rotated)
    try expect(!MultiLayerLayout.intersects(.init(x: outer.minX, y: outer.maxY - 5, width: 5, height: 5), pose: rotated),
               "框选不误中旋转包围盒的空角")
    try expect(MultiLayerLayout.intersects(.init(x: 398, y: 298, width: 4, height: 4), pose: rotated),
               "位于旋转图层内的框选可以命中")
    try expect(!StageLayer(kind: .music, name: "音乐").canJoinLayerSelection, "声音轨不参与画布选区")
}

@MainActor private func checkSelectionTransforms(_ source: StageLayer, _ b: StageLayer) throws {
    var a = source
    var end = a.transform
    end.x += 300
    end.y += 50
    end.rotation = 25
    let path = LayerPath(dx1: 40, dy1: -60, dx2: -15, dy2: 80)
    a.keyframes = [.init(time: 2, transform: end, curve: .easeInOut, path: path)]
    a.textDetails?.spans = [CharacterSpan(location: 0, length: 1, format: CharacterFormat(fontSize: 58, tracking: 2))]
    let model = try selectionEditor([a, b])
    model.playhead = 1
    model.selectLayers([a.id, b.id], primary: a.id)
    let before = model.state
    guard let group = model.selectionLayout else { throw StudioError.invalid("创建多选变换失败") }
    var target = group.box
    target.x += 25
    model.transformSelectedLayers(group, to: target, final: false)
    target.x += 30
    target.y -= 10
    model.transformSelectedLayers(group, to: target, final: false)
    model.transformSelectedLayers(group, to: target, final: true)
    let moved = model.page.layers[0]
    try expect(moved.transform.x == a.transform.x + 55 && moved.transform.y == a.transform.y - 10 &&
               model.page.layers[1].transform.x == b.transform.x + 55, "连续预览按手势起点平移所有对象")
    try expect(moved.keyframes.count == 1 && moved.keyframes[0].id == a.keyframes[0].id &&
               moved.keyframes[0].transform.x == end.x + 55 && moved.keyframes[0].transform.y == end.y - 10 &&
               moved.keyframes[0].path == path, "平移不补帧，关键帧与路径相对控制杆保留")
    model.undo()
    try expect(model.state == before && model.undoTitle == nil && model.redoTitle != nil, "多次预览一次撤销")
    let size = group.resized(handle: .init(x: 1, y: 1), delta: .init(x: group.box.width, y: 0), proportional: true)
    try expect(!group.requiresProportionalScale && abs(size.rect.minX - group.box.rect.minX) < 1e-7 &&
               abs(size.rect.minY - group.box.rect.minY) < 1e-7 && abs(size.height - group.box.height * 2) < 1e-7,
               "含旋转的关键帧避免斜切，缩放固定对角")
    model.transformSelectedLayers(group, to: size, final: false)
    guard let session = model.activeGestureID else { throw StudioError.invalid("组合手势没有建立") }
    let scaled = model.page.layers[0]
    try expect(scaled.keyframes[0].path == path.scaled(x: 2, y: 2) && scaled.keyframes[0].curve == .easeInOut &&
               scaled.keyframes[0].transform.width == end.width * 2, "运动路径控制杆与尺寸同步缩放，时间曲线不变")
    try expect(scaled.fontSize == a.fontSize * 2 && scaled.textDetails?.spans.first?.format.fontSize == 116 &&
               scaled.textDetails?.spans.first?.format.tracking == 4, "字号、混合字形与字距一起缩放")
    for time in [0.0, 0.2, 0.7, 1.0, 1.6, 2.0] {
        let expected = group.transformedPose(a.pose(at: time, includeMotion: false), to: size)
        let actual = scaled.pose(at: time, includeMotion: false)
        try expect(hypot(actual.x - expected.x, actual.y - expected.y) < 1e-7, "缩放后整段曲线路径保持相对位置")
    }
    try model.project.validateStructure()
    model.cancelCanvasGesture(session)
    try expect(model.state == before && model.redoTitle != nil && model.activeGestureID == nil, "取消组合变换保留原有重做记录")
    model.arrangeSelectedLayers(.top)
    let top = model.page.layers.map { CanvasGeometry.extent($0.pose(at: 1, includeMotion: false)).minY }
    try expect(abs(top[0] - top[1]) < 1e-7 && model.page.layers[0].keyframes.count == 1, "对齐参考当前播放头的旋转边界")
}

@MainActor private func checkSelectionCopies(_ source: StageLayer, _ b: StageLayer) throws {
    var a = source
    a.keyframes = [.init(time: 1, transform: b.transform, curve: .easeOut,
                         path: .init(dx1: 1, dy1: 2, dx2: -4, dy2: 0))]
    let model = try selectionEditor([a, b])
    model.selectLayers([a.id, b.id], primary: a.id)
    let before = model.state
    model.duplicateSelection()
    let copies = Array(model.page.layers.suffix(2))
    try expect(model.page.layers.count == 4 && model.layerID == copies[0].id &&
               model.selectedLayerIDs == Set(copies.map(\.id)) && model.selectedLayerIDs.isDisjoint(with: [a.id, b.id]),
               "制作副本同时选中新对象，主对象和层序保持一致")
    let key = copies[0].keyframes.first
    try expect(key?.id != a.keyframes[0].id && key?.transform.x == b.transform.x + 36 &&
               key?.curve == .easeOut && key?.path == a.keyframes[0].path, "副本关键帧编号独立并整体偏移")
    try model.project.validateStructure()
    model.undo()
    try expect(model.state == before, "一次撤销多对象副本")
    model.copySelection()
    model.pasteSelection()
    try expect(model.page.layers.count == 4 && model.layer?.keyframes.first?.transform.y == b.transform.y + 32 &&
               model.selectedLayerIDs.count == 2, "复制粘贴整组且包含关键帧位移")
    let pasted = model.state
    model.removeSelectedLayers()
    try expect(model.page.layers == [a, b] && model.selectedLayerIDs.isEmpty, "删除只影响所选副本")
    model.undo()
    try expect(model.state == pasted, "撤销删除同时还原对象与多选")
    model.undo()
    try expect(model.state == before && model.undoTitle == nil, "复制操作本身不污染历史")
    let game = StageLayer(kind: .game, name: "互动", transform: .full)
    let gameModel = try selectionEditor([game, a, b], game: GameDocument(typeID: "test", templateID: "demo", settings: .object([:])))
    gameModel.selectLayers([game.id, a.id, b.id], primary: game.id)
    let all = gameModel.state
    gameModel.duplicateSelection()
    try expect(gameModel.page.layers.count == 5 && gameModel.page.layers.filter { $0.kind == .game } == [game],
               "多选含游戏时只复制普通对象")
    gameModel.undo()
    gameModel.removeSelectedLayers()
    try expect(gameModel.page.layers == [game] && gameModel.layerID == game.id, "批量删除保留唯一游戏实例")
    try gameModel.project.validateStructure()
    gameModel.undo()
    try expect(gameModel.state == all, "混合选区删除也能一步撤销")
}

/// 离屏原生事件，鼠标点位以舞台设计坐标传入，不移动系统指针。
@MainActor private func checkSelectionPointer(_ a: StageLayer, _ b: StageLayer, _ c: StageLayer) throws {
    var locked = b.copied()
    locked.locked = true
    var hidden = a.copied()
    hidden.hidden = true
    var invisible = b.copied()
    invisible.transform.opacity = 0
    let model = try selectionEditor([a, b, c, hidden, locked, invisible])
    let scale = 0.5
    let size = CGSize(width: 2560 * scale, height: 800 * scale)
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let canvas = StageCanvas(frameData: model.assets.editFrame(model.page), selection: nil, interactive: true,
                             select: { model.selectLayer($0) }, edit: model.editLayer,
                             transform: { model.changePose($0, pose: $1, final: $2) }, remove: model.removeLayer, editor: model)
    let view = StageCanvasView(canvas: canvas)
    window.contentView = NSView(frame: CGRect(origin: .zero, size: size))
    window.contentView?.addSubview(view)
    view.frame = CGRect(origin: .zero, size: size)
    defer { model.finishInlineText(cancel: true); window.contentView = nil; window.close() }
    func sync() {
        var next = view.canvas
        next.selection = model.layerID
        next.frameData = model.assets.editFrame(model.page, time: model.playhead)
        view.prepareForUpdate(next)
        view.canvas = next
        view.syncOverlays()
    }
    func point(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * scale, y: p.y * scale) }
    func send(_ type: NSEvent.EventType, _ p: CGPoint, _ flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.mouseEvent(with: type, location: view.convert(point(p), to: nil), modifierFlags: flags,
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                       context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        switch type {
        case .leftMouseDown: view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        case .leftMouseUp: view.mouseUp(with: event)
        default: view.mouseMoved(with: event)
        }
        sync()
    }
    func click(_ p: CGPoint, _ flags: NSEvent.ModifierFlags) {
        send(.leftMouseDown, p, flags)
        send(.leftMouseUp, p, flags)
    }
    let p = CGPoint(x: a.transform.x, y: a.transform.y)
    let q = CGPoint(x: b.transform.x, y: b.transform.y)
    let blank = CGPoint(x: 80, y: 60)
    let far = CGPoint(x: 1100, y: 560)
    let clean = model.state
    send(.leftMouseDown, blank)
    send(.leftMouseDragged, far)
    try expect(view.displayedPointer == .crosshair && model.state == clean && !model.dirty && model.undoTitle == nil,
               "框选预览留在画布，未发布文稿或选区变更")
    view.cancelOperation(nil)
    send(.leftMouseUp, far)
    try expect(model.state == clean, "Esc 取消框选，迟到的松手不会改动选区")
    send(.leftMouseDown, far)
    send(.leftMouseDragged, blank)
    send(.leftMouseUp, blank)
    try expect(model.selectedLayerIDs == [a.id, b.id] && !model.dirty && model.undoTitle == nil,
               "反向拖框选中两个可见对象，跳过隐藏、锁定和零不透明度对象")
    click(q, [.command])
    try expect(model.selectedLayerIDs == [a.id] && model.inlineText == nil, "⌘ 单击字行移出选区而不编辑文字")
    click(q, [.shift])
    try expect(model.selectedLayerIDs == [a.id, b.id] && model.layerID == b.id && model.inlineText == nil,
               "⇧ 单击添加文字图层并设为主对象")
    let pair = model.state
    let end = CGPoint(x: p.x + 72, y: p.y + 34)
    send(.leftMouseDown, p)
    send(.leftMouseDragged, end, [.option])
    send(.leftMouseUp, end, [.option])
    try expect(model.page.layers[0].transform.x == a.transform.x + 72 && model.page.layers[1].transform.y == b.transform.y + 34 &&
               model.page.layers[2] == c && model.page.layers[4] == locked, "从次选对象拖动整组，不误动锁定对象")
    model.undo()
    sync()
    try expect(model.state == pair && model.undoTitle == nil, "拖动一次只提交一步撤销")
    send(.leftMouseDown, p, [.shift])
    send(.leftMouseDragged, end, [.option, .shift])
    try expect(model.page.layers[0].transform.y == a.transform.y && model.page.layers[1].transform.x == b.transform.x + 72,
               "在选区内按住 ⇧ 开始拖动可限制移动方向")
    view.cancelOperation(nil)
    send(.leftMouseUp, end)
    try expect(model.state == pair && model.redoTitle != nil, "取消移动保留选区与重做")
    guard let box = model.selectionLayout?.box else { throw StudioError.invalid("丢失框选结果") }
    let handle = CGPoint(x: box.rect.maxX, y: box.rect.maxY)
    let resized = CGPoint(x: handle.x + box.width * 0.25, y: handle.y + box.height * 0.25)
    try expect(view.pointer(at: point(handle), modifiers: []) == .resizeNWSE, "组合包围框命中统一拉伸手柄")
    send(.leftMouseDown, handle)
    send(.leftMouseDragged, resized, [.shift])
    send(.leftMouseUp, resized)
    try expect(model.page.layers[0].transform.width == a.transform.width * 1.25 &&
               model.page.layers[1].transform.height == b.transform.height * 1.25 &&
               model.selectionLayout?.box.rect.minX == box.rect.minX, "组合手柄等比缩放并固定对角")
    model.undo()
    sync()
    send(.leftMouseDown, p)
    send(.leftMouseDragged, end, [.option])
    model.undo()
    send(.leftMouseDragged, far)
    send(.leftMouseUp, far)
    try expect(model.state == pair && model.activeGestureID == nil, "拖动中撤销后不受后续鼠标事件影响")
    send(.leftMouseDown, .init(x: 1500, y: 500), [.command])
    send(.leftMouseDragged, .init(x: 2100, y: 770), [.command])
    send(.leftMouseUp, .init(x: 2100, y: 770), [.command])
    try expect(model.selectedLayerIDs == [a.id, b.id, c.id], "⌘ 拖框增选")
    click(blank, [])
    try expect(model.selectedLayerIDs.isEmpty && model.redoTitle != nil, "空白单击清除选区，保留重做")
    let under = a.copied()
    model.addLayer(under)
    model.selectLayer(under.id)
    sync()
    click(p, [.command, .option])
    try expect(model.selectedLayerIDs == [under.id, a.id] && model.inlineText == nil, "⌥⌘ 单击穿透重叠对象并增选")
    model.editText(a.id)
    sync()
    guard let input = view.textHost?.input, let request = model.inlineText else { throw StudioError.invalid("无法开始文字编辑") }
    input.focus(request, pose: a.transform)
    input.setMarkedText("jia", selectedRange: .init(location: 3, length: 0), replacementRange: .init(location: NSNotFound, length: 0))
    let marked = input.markedRange()
    let beforeHover = model.state
    view.updatePointer(at: point(q), modifiers: [.shift])
    view.selectAll(nil)
    try expect(input.hasMarkedText() && input.markedRange() == marked && model.state == beforeHover && window.firstResponder === input,
               "多选悬停与画布全选不能截获中文候选和原生焦点")
}
