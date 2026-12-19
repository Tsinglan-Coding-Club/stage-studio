import AppKit

func runRenderTests() throws {
    func pixel(_ image: NSImage, _ x: Int, _ y: Int) -> NSColor {
        let rep = image.representations.first as! NSBitmapImageRep
        return rep.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
    }
    func red(_ color: NSColor) -> Bool { color.redComponent > 0.8 && color.greenComponent < 0.2 }
    func green(_ color: NSColor) -> Bool { color.greenComponent > 0.8 && color.redComponent < 0.2 }
    var game = StageLayer(kind: .game, name: "测试")
    game.transform = .full
    var page = StagePage(background: "#000000", layers: [game])
    var frame = RenderFrame(page: page)
    frame.drawGame = { c in
        c.setFillColor(NSColor.red.cgColor); c.fill(CGRect(x: 0, y: 0, width: 1280, height: 400))
        c.setFillColor(NSColor.green.cgColor); c.fill(CGRect(x: 1280, y: 400, width: 1280, height: 400))
    }
    let source = StageRenderer.image(frame, width: 256)
    try expect(red(pixel(source, 20, 20)), "游戏绘制保持左上原点")
    try expect(green(pixel(source, 230, 60)), "游戏绘制保持底部位置")
    let asset = UUID()
    var imageLayer = StageLayer(kind: .image, name: "裁切", assetID: asset)
    imageLayer.transform = .full
    imageLayer.crop = StageCrop(left: 0.5, top: 0.5, right: 0, bottom: 0)
    page.layers = [imageLayer]
    frame = RenderFrame(page: page, image: { _ in source })
    let cropped = StageRenderer.image(frame, width: 256)
    try expect(green(pixel(cropped, 128, 40)), "裁切正确选择右下象限")
    var movie = imageLayer
    movie.kind = .video
    let decoded = (source.representations[0] as! NSBitmapImageRep).cgImage!
    func movieImage() -> NSImage {
        let frame = RenderFrame(page:StagePage(background:"#000000", layers:[movie]),video: { id in
            id == movie.id ? decoded : nil
        })
        return StageRenderer.image(frame,width:256)
    }
    try expect(green(pixel(movieImage(),128,40)), "解码视频的右下裁切和静图一致")
    movie.crop = StageCrop(left:0, top:0, right:0.5, bottom:0.5)
    try expect(red(pixel(movieImage(),128,40)), "解码视频的左上裁切不颠倒")
    movie.crop = StageCrop()
    let upright = movieImage()
    try expect(red(pixel(upright,20,20)) && green(pixel(upright,230,60)), "视频使用舞台顶端原点")
    movie.transform.rotation = 180
    movie.transform.opacity = 0.5
    let faded = pixel(movieImage(),20,20)
    try expect(abs(faded.greenComponent - 0.5)<0.05 && faded.redComponent<0.1, "旋转和半透明视频保留颜色与坐标")
    imageLayer.crop = StageCrop()
    imageLayer.transform = StageTransform(x: 1280, y: 400, width: 1280, height: 400, rotation: 180)
    page.layers = [imageLayer]; frame.page = page
    let rotated = StageRenderer.image(frame, width: 256)
    try expect(green(pixel(rotated, 80, 25)), "旋转围绕图层中心")
    imageLayer.start = 10; imageLayer.entrance = .fade; imageLayer.duration = 1
    imageLayer.keyframes = [LayerKeyframe(time: 2, transform: .full)]
    page.layers = [imageLayer]; frame.page = page; frame.time = 0
    try expect(pixel(StageRenderer.image(frame, width: 256), 80, 25).greenComponent < 0.1, "演出隐藏未到时间的图层")
    frame.editing = true
    try expect(green(pixel(StageRenderer.image(frame, width: 256), 80, 25)), "编辑忽略入场和时间隐藏")
    frame.time = 12
    try expect(red(pixel(StageRenderer.image(frame, width: 256), 20, 20)), "编辑支持关键帧拖动")
    frame.blackout = true
    try expect(pixel(StageRenderer.image(frame, width: 256), 20, 20).redComponent < 0.1, "遮幕覆盖全部图层")
    var transition = RenderFrame(page: StagePage(background: "#00FF00", transition: .dissolve), previous: StageRenderer.image(RenderFrame(page: StagePage(background: "#FF0000")), width: 256), transitionProgress: 0.5)
    let mixed = pixel(StageRenderer.image(transition, width: 256), 128, 40)
    try expect(abs(mixed.redComponent-0.5) < 0.05 && abs(mixed.greenComponent-0.5) < 0.05, "叠化以完整页面合成")
    transition.transitionProgress = 0.25
    transition.page.layers = [game]
    transition.drawGame = { c in
        c.setFillColor(NSColor.blue.cgColor); c.fill(StageRenderer.nativeRect)
    }
    let layered = pixel(StageRenderer.image(transition,width:256),128,40)
    try expect(abs(layered.redComponent-0.75)<0.05 && abs(layered.blueComponent-0.25)<0.05 && layered.greenComponent<0.05,
               "叠化不会重复累计底色与前景的不透明度")
    transition.page.layers = []
    transition.page.background = "#00FF0080"
    let translucent = pixel(StageRenderer.image(transition,width:256),128,40)
    try expect(abs(translucent.redComponent-0.875)<0.05 && abs(translucent.greenComponent-0.125)<0.05,
               "透明底色保留原页透出比例")
    transition.page.background = "#00FF00"
    transition.transitionProgress = 0.5
    transition.page.transition = .dip
    try expect(pixel(StageRenderer.image(transition, width: 256), 128, 40).greenComponent < 0.05, "淡黑转场中点为黑")
    transition.transitionProgress = 0.75
    let lifting = pixel(StageRenderer.image(transition,width:256),128,40)
    try expect(abs(lifting.greenComponent-0.5)<0.05 && lifting.redComponent<0.05, "淡黑后半段逐步还原新页")
    try expect(StageRenderer.nativeRect(in: CGSize(width: 800, height: 800)).height == 250, "原生输出保持 32:10")
    try expect(StageRenderer.nativeRect(in: CGSize(width: 800, height: 800), stretch: true).height == 800, "补偿输出填满信号")
    let signal = StageRenderer.image(RenderFrame(page: StagePage(background: "#000000", layers: [game]), drawGame: { c in
        c.setFillColor(NSColor.red.cgColor); c.fill(CGRect(x: 0, y: 0, width: 1280, height: 400))
        c.setFillColor(NSColor.green.cgColor); c.fill(CGRect(x: 1280, y: 400, width: 1280, height: 400))
    }), size: CGSize(width: 1920, height: 1080), stretch: true)
    let signalRep = signal.representations.first as! NSBitmapImageRep
    try expect(signalRep.pixelsWide == 1920 && signalRep.pixelsHigh == 1080, "补偿直接合成 1920×1080 信号")
    try expect(red(pixel(signal, 400, 200)) && green(pixel(signal, 1500, 900)), "16:9 补偿信号方向正确")
    // 模拟大屏将整帧非等比拉满 32:10，不经过图片图层的等比适配。
    let restored = StageRenderer.image(RenderFrame(page: StagePage(background: "#000000", layers: [game]), drawGame: { _ in
        signal.draw(in: StageRenderer.nativeRect, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
    }), width: 256)
    try expect(red(pixel(restored, 120, 30)) && green(pixel(restored, 140, 50)), "16:9 信号拉满后恢复 32:10 位置和方向")
    try expect(pixel(restored, 140, 30).redComponent < 0.1 && pixel(restored, 120, 50).greenComponent < 0.1, "还原后象限边界正确")
    let fit = StageRenderer.image(RenderFrame(page: StagePage(background: "#FF0000")), size: CGSize(width: 1920, height: 1080), stretch: false)
    try expect(pixel(fit, 960, 10).redComponent < 0.1 && red(pixel(fit, 960, 540)), "原生信号保留黑边")
    try expect(StageRenderer.pixelSize(CGSize(width: 7680, height: 4320)) == CGSize(width: 3840, height: 2160), "观众信号最多 4K")
    let surface = AudienceSurface(frame: NSRect(x: 0, y: 0, width: 320, height: 180))
    let staticFrame = RenderFrame(page: StagePage(background: "#FF0000"))
    surface.present(staticFrame, stretch: true)
    for tick in 1...20 {
        var next = staticFrame; next.time = Double(tick)
        surface.present(next, stretch: true)
    }
    try expect(surface.rasterizationCount == 1, "静态页面忽略时钟变化并复用像素")
    var performanceFrame = frame
    performanceFrame.blackout = false; performanceFrame.editing = true
    for size in [CGSize(width: 1920, height: 1080), CGSize(width: 3840, height: 2160)] {
        let reusable = StageRenderer.makeBitmap(size: size)
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<5 { StageRenderer.render(performanceFrame, into: reusable, stretch: true) }
        print(String(format: "%.0f×%.0f offscreen image/keyframe composition: %.2f ms/frame (5 frames, reused bitmap)", size.width, size.height, (ProcessInfo.processInfo.systemUptime-start)*200))
    }

}
