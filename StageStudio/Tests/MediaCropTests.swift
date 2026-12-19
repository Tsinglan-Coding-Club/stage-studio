import AppKit

func runMediaCropTests() throws {
    let initial = StageCrop(left: 0.1, top: 0.2, right: 0.3, bottom: 0.1)
    let source = MediaCropGeometry.rect(initial)
    let roundTrip = MediaCropGeometry.crop(source)
    try expect(abs(roundTrip.left-initial.left) < 0.00001 && abs(roundTrip.top-initial.top) < 0.00001 && abs(roundTrip.bottom-initial.bottom) < 0.00001, "素材裁切四边往返")
    let pose = StageTransform(x: 600, y: 400, width: 400, height: 300, rotation: 30)
    let full = MediaCropGeometry.fullImageRect(source: source, image: CGSize(width: 800, height: 400), pose: pose)
    let display = MediaCropGeometry.displayRect(source: source, full: full)
    let factor = min(400/(800*source.width), 300/(400*source.height))
    try expect(abs(display.width-source.width*800*factor) < 0.00001 && abs(display.midX) < 0.00001 && abs(display.midY) < 0.00001, "适配预览须匹配 StageRenderer 的先裁后适配")
    let p = MediaCropGeometry.rotate(CGPoint(x: 25, y: 60), pose.rotation)
    let local = MediaCropGeometry.local(CGPoint(x: p.x+pose.x, y: p.y+pose.y), pose: pose)
    try expect(abs(local.x-25) < 0.00001 && abs(local.y-60) < 0.00001, "旋转裁切须逆变换鼠标位置")
    let moved = MediaCropGeometry.pan(source, delta: CGPoint(x: 2, y: -2))
    try expect(moved.minX == 0 && abs(moved.maxY-1) < 0.00001 && moved.size == source.size, "移动图像保持裁切尺寸并限制素材边界")
    let resized = MediaCropGeometry.resize(source, handle: CGPoint(x: -1, y: -1), delta: CGPoint(x: 3, y: 3), proportional: false)
    try expect(MediaCropGeometry.crop(resized).valid && resized.width >= 0.00019 && resized.height >= 0.00019, "裁切不允许穿过相对边")
    let ratio = MediaCropGeometry.resize(source, handle: CGPoint(x: 1, y: 1), delta: CGPoint(x: 0.1, y: 0.03), proportional: true)
    try expect(abs(ratio.width/ratio.height-source.width/source.height) < 0.00001 && ratio.maxX <= 1 && ratio.maxY <= 1, "Shift 固定对角并保持素材比例")

    let image = NSImage(size: CGSize(width: 800, height: 400))
    image.lockFocus(); NSColor.systemRed.setFill(); NSRect(x: 0, y: 0, width: 800, height: 400).fill(); image.unlockFocus()
    var layer = StageLayer(kind: .image, name: "裁切测试"); layer.crop = initial
    var results: [StageCrop?] = []
    let view = MediaCropView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800), layer: layer, image: image, pose: pose, scale: 1, complete: { results.append($0) })
    view.layoutSubtreeIfNeeded()
    // 离屏绘制同时覆盖翻转图像、遮罩、旋转裁切标记和操作提示。
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    view.draw(view.bounds); NSGraphicsContext.restoreGraphicsState()
    func event(_ type: NSEvent.EventType, _ point: CGPoint, clicks: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: CGPoint(x: point.x, y: 800-point.y), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }
    view.mouseDown(with: event(.leftMouseDown, CGPoint(x: 600, y: 400)))
    let delta = MediaCropGeometry.rotate(CGPoint(x: 20, y: 0), pose.rotation)
    view.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: 600+delta.x, y: 400+delta.y)))
    view.mouseUp(with: event(.leftMouseUp, CGPoint(x: 600+delta.x, y: 400+delta.y)))
    try expect(view.currentCrop.left < initial.left && view.currentCrop.valid && results.isEmpty, "原生拖图像只更改预览，尚不提交")
    view.commit(); view.commit(); view.cancel()
    try expect(results.count == 1 && results[0] != nil, "确认回调仅执行一次")
    var cancelled = false
    let cancelledView = MediaCropView(frame: view.frame, layer: layer, image: image, pose: pose, scale: 0.5, complete: { cancelled = $0 == nil })
    cancelledView.reset()
    try expect(cancelledView.currentCrop == StageCrop(), "还原移除素材裁切")
    cancelledView.cancel()
    try expect(cancelled, "取消只回传 nil")
    var outsideResult: StageCrop?
    let edgeView = MediaCropView(frame: view.frame, layer: layer, image: image, pose: pose, scale: 1,
                                 complete: { outsideResult = $0 })
    let edge = MediaCropGeometry.rotate(CGPoint(x: display.maxX, y: display.midY), pose.rotation)
    let edgePoint = CGPoint(x: pose.x+edge.x, y: pose.y+edge.y)
    edgeView.mouseDown(with: event(.leftMouseDown, edgePoint))
    let inward = MediaCropGeometry.rotate(CGPoint(x: -25, y: 0), pose.rotation)
    let end = CGPoint(x: edgePoint.x+inward.x, y: edgePoint.y+inward.y)
    edgeView.mouseDragged(with: event(.leftMouseDragged, end))
    edgeView.mouseUp(with: event(.leftMouseUp, end))
    try expect(edgeView.currentCrop.right > initial.right && outsideResult == nil, "原生旋转边柄向内拖动增加右侧裁切")
    edgeView.update(pose: pose, scale: 0.5)
    edgeView.mouseDown(with: event(.leftMouseDown, CGPoint(x: 10, y: 10)))
    try expect(outsideResult?.valid == true, "点击遮罩外部确认裁切")

    // 非对称素材逐点核对，避免上下裁切颠倒或确认后素材跳位。
    let art = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 80, pixelsHigh: 40, bitsPerSample: 8,
                              samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    for y in 0..<40 { for x in 0..<80 {
        art.setColor(NSColor(deviceRed: CGFloat(x)/80, green: CGFloat(y)/40, blue: x < 40 ? 0.2 : 0.8, alpha: 1), atX: x, y: y)
    } }
    let asymmetric = NSImage(cgImage: art.cgImage!, size: CGSize(width: 80, height: 40))
    let id = UUID(); layer.assetID = id; layer.transform = pose
    let page = StagePage(background: "#000000", layers: [layer])
    let renderFrame = RenderFrame(page: page, editing: true, image: { _ in asymmetric })
    let expected = StageRenderer.makeBitmap(size: CGSize(width: 2560, height: 800))
    StageRenderer.render(renderFrame, into: expected, stretch: true)
    let overlay = MediaCropView(frame: CGRect(x: 0, y: 0, width: 2560, height: 800), layer: layer,
                                image: asymmetric, pose: pose, scale: 1, complete: { _ in })
    let actual = StageRenderer.makeBitmap(size: CGSize(width: 2560, height: 800))
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: actual)!.cgContext
    context.translateBy(x: 0, y: 800); context.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    overlay.draw(overlay.bounds)
    NSGraphicsContext.restoreGraphicsState()
    for x in [-60.0, 0, 60] { for y in [-40.0, 0, 40] {
        let offset = MediaCropGeometry.rotate(CGPoint(x: x, y: y), pose.rotation)
        let px = Int(pose.x+offset.x), py = Int(pose.y+offset.y)
        let a = actual.colorAt(x: px, y: py)!.usingColorSpace(.deviceRGB)!
        let b = expected.colorAt(x: px, y: py)!.usingColorSpace(.deviceRGB)!
        try expect(abs(a.redComponent-b.redComponent) < 0.025 && abs(a.greenComponent-b.greenComponent) < 0.025 && abs(a.blueComponent-b.blueComponent) < 0.025,
                   "旋转和非对称裁切预览必须与正式渲染像素一致")
    } }

}
