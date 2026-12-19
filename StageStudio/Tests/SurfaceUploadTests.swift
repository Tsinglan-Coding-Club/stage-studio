import AppKit
import SpriteKit
import Metal

/// 离屏读回真实 SpriteKit/Metal 输出，不创建窗口或连接外屏。
@MainActor func runSurfaceUploadTests() throws {
    guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
        throw NSError(domain: "SurfaceUploadTests: Metal 不可用", code: 1)
    }
    // 人工延迟上传回调，确定遮幕不依赖旧纹理完成。
    let surface = AudienceSurface(frame: NSRect(x: 0, y: 0, width: 64, height: 32))
    var completions: [() -> Void] = []
    surface.testUpload = { completions.append($0) }
    let live = RenderFrame(page: StagePage(background: "#FF0000"))
    surface.present(live, stretch: true)
    try expect(completions.count == 1 && surface.rasterizationCount == 1, "旧帧上传在途")
    var blackout = live
    blackout.blackout = true
    surface.present(blackout, stretch: true)
    try expect(surface.testCoverVisible, "在途上传期间立即遮幕")
    for tick in 0..<20 {
        blackout.time = Double(tick)
        blackout.transitionProgress = Double(tick) / 20
        blackout.page.background = tick.isMultiple(of: 2) ? "#0000FF" : "#00FF00"
        surface.present(blackout, stretch: tick.isMultiple(of: 2))
    }
    try expect(surface.rasterizationCount == 1 && completions.count == 1, "遮幕期间不重复合成或上传")
    var restored = live
    restored.page.background = "#00FF00"
    surface.present(restored, stretch: true)
    try expect(surface.testCoverVisible && completions.count == 1, "恢复时等待旧上传，继续遮盖")
    completions.removeFirst()()
    try expect(surface.testCoverVisible && completions.count == 1 && surface.rasterizationCount == 2, "旧上传完成后合成恢复帧，仍不露出旧画面")
    surface.present(blackout, stretch: true)
    surface.present(restored, stretch: true)
    completions.removeFirst()()
    try expect(surface.testCoverVisible && completions.count == 1, "再次遮幕使先前恢复上传失效")
    completions.removeFirst()()
    try expect(!surface.testCoverVisible, "新恢复帧上传后撤幕")
    var next = live
    next.page.background = "#0000FF"
    surface.present(next, stretch: true)
    surface.present(blackout, stretch: true)
    completions.removeFirst()()
    let countWhileBlack = surface.rasterizationCount
    for tick in 0..<20 {
        blackout.transitionProgress = Double(tick) / 20
        blackout.page.background = tick.isMultiple(of: 2) ? "#FF0000" : "#00FF00"
        surface.present(blackout, stretch: true)
    }
    try expect(surface.testCoverVisible && completions.isEmpty && surface.rasterizationCount == countWhileBlack, "旧上传完成后黑场仍不合成")
    let width = 64, height = 32
    let size = CGSize(width: width, height: height)
    let bitmap = StageRenderer.makeBitmap(size: size)
    let texture = SKMutableTexture(size: size)
    texture.filteringMode = .nearest
    let scene = SKScene(size: size)
    scene.backgroundColor = .black
    let sprite = SKSpriteNode(texture: texture, size: size)
    sprite.position = CGPoint(x: width/2, y: height/2)
    scene.addChild(sprite)
    let renderer = SKRenderer(device: device)
    renderer.scene = scene
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
    descriptor.usage = [.renderTarget, .shaderRead]
    descriptor.storageMode = .shared
    guard let target = device.makeTexture(descriptor: descriptor) else { throw NSError(domain: "SurfaceUploadTests: 纹理创建失败", code: 2) }
    func sample(_ frame: RenderFrame, stretch: Bool, x: Int, y: Int) throws -> [UInt8] {
        StageRenderer.render(frame, into: bitmap, stretch: stretch)
        let data = Data(bytes: bitmap.bitmapData!, count: bitmap.bytesPerRow * height)
        var finished = false
        var copied = false
        texture.modifyPixelData { pointer, length in
            if let pointer, length >= data.count {
                data.withUnsafeBytes { AudienceSurface.copyTextureRows(from: $0.baseAddress!, to: pointer, rowBytes: bitmap.bytesPerRow, height: height) }
                copied = true
            }
            finished = true
        }
        let deadline = Date().addingTimeInterval(3)
        while !finished && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.001)) }
        try expect(finished && copied, "纹理上传完成且缓冲区足够")
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        guard let command = queue.makeCommandBuffer() else { throw NSError(domain: "SurfaceUploadTests: 命令创建失败", code: 3) }
        renderer.update(atTime: 0)
        renderer.render(withViewport: CGRect(origin: .zero, size: size), commandBuffer: command, renderPassDescriptor: pass)
        command.commit(); command.waitUntilCompleted()
        try expect(command.status == .completed, "Metal 离屏渲染完成")
        var result = [UInt8](repeating: 0, count: width*height*4)
        target.getBytes(&result, bytesPerRow: width*4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let offset = (y*width+x)*4
        return Array(result[offset..<offset+4])
    }
    var game = StageLayer(kind: .game, name: "方向测试")
    game.transform = .full
    let frame = RenderFrame(page: StagePage(background: "#000000", layers: [game]), drawGame: { c in
        c.setFillColor(NSColor.red.cgColor); c.fill(CGRect(x: 0, y: 0, width: 1280, height: 400))
        c.setFillColor(NSColor.blue.cgColor); c.fill(CGRect(x: 1280, y: 400, width: 1280, height: 400))
    })
    let red = try sample(frame, stretch: true, x: 8, y: 8)
    let blue = try sample(frame, stretch: true, x: 56, y: 24)
    try expect(red[0] > 240 && red[2] < 15 && blue[2] > 240 && blue[0] < 15, "上传保留上下方向及红蓝通道")
    let edge = try sample(RenderFrame(page: StagePage(background: "#00FF00")), stretch: false, x: 32, y: 1)
    try expect(edge[0] < 15 && edge[1] < 15 && edge[2] < 15, "等比输出清除黑边")
    let green = try sample(RenderFrame(page: StagePage(background: "#00FF00")), stretch: true, x: 32, y: 1)
    try expect(green[1] > 240 && green[0] < 15, "拉伸填满信号且连续帧更新")
    let black = try sample(RenderFrame(page: frame.page, blackout: true), stretch: true, x: 8, y: 8)
    try expect(black[0] < 15 && black[1] < 15 && black[2] < 15, "黑场覆盖上一帧")
    let backup = try sample(RenderFrame(page: StagePage(background: "#0000FF")), stretch: true, x: 8, y: 8)
    try expect(backup[2] > 240 && backup[0] < 15, "黑场后备用画面更新")
}
