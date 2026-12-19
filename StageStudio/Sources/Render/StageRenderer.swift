import AppKit

struct RenderFrame {
    var page: StagePage
    var time: Double = 0
    var editing = false
    var image: (UUID) -> NSImage? = { _ in nil }
    var video: (UUID) -> CGImage? = { _ in nil }
    var drawGame: ((CGContext) -> Void)?
    var previous: NSImage?
    var transitionProgress = 1.0
    var blackout = false
    var blackoutFadeDuration: Double = 0
    var visualizerSpectrum: AudioSpectrumSnapshot? = nil
    var visualizerSpectra: [UUID: AudioSpectrumSnapshot] = [:]
    var visualizerFrame: ((UUID) -> CGImage?)? = nil
    var magicMove: MagicMoveSnapshot?
    var program: ProgramStamp?
}

/// 所有输出共用左上原点的设计坐标。调用者提供翻转的 CGContext。
enum StageRenderer {
    static let nativeSize = CGSize(width: 2560, height: 800)
    static let nativeRect = CGRect(origin: .zero, size: nativeSize)
    static func nativeRect(in size: CGSize, stretch: Bool = false) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .zero }
        if stretch { return CGRect(origin: .zero, size: size) }
        let scale = min(size.width / nativeSize.width, size.height / nativeSize.height)
        let result = CGSize(width: nativeSize.width * scale, height: nativeSize.height * scale)
        return CGRect(x: (size.width-result.width)/2, y: (size.height-result.height)/2, width: result.width, height: result.height)
    }
    static func color(_ hex: String) -> NSColor {
        let value = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard let n = UInt64(value, radix: 16), value.count == 6 || value.count == 8 else { return .white }
        let rgb = value.count == 8 ? n >> 8 : n
        return NSColor(srgbRed: CGFloat((rgb >> 16) & 255)/255, green: CGFloat((rgb >> 8) & 255)/255,
                       blue: CGFloat(rgb & 255)/255, alpha: value.count == 8 ? CGFloat(n & 255)/255 : 1)
    }
    static func draw(_ frame: RenderFrame, in context: CGContext, size: CGSize, stretch: Bool = false) {
        guard size.width > 0, size.height > 0 else { return }
        context.saveGState()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.restoreGraphicsState(); context.restoreGState() }
        context.setFillColor(NSColor.black.cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        guard !frame.blackout else { return }
        let viewport = nativeRect(in: size, stretch: stretch)
        context.clip(to: viewport)
        context.translateBy(x: viewport.minX, y: viewport.minY)
        context.scaleBy(x: viewport.width/nativeSize.width, y: viewport.height/nativeSize.height)
        guard !frame.editing, frame.page.transition != .cut, frame.page.transitionDuration > 0,
              frame.transitionProgress.isFinite, frame.transitionProgress < 1, let previous = frame.previous else {
            drawPage(frame, context)
            return
        }
        if drawMagicMove(frame, in: context) { return }
        drawTransition(frame.page, from: previous, progress: frame.transitionProgress, in: context) {
            drawPage(frame, context)
        }
    }
    static func drawPage(_ frame: RenderFrame, _ c: CGContext, poseOverrides: [UUID: StageTransform] = [:], scaleOverrides: [UUID: Double] = [:]) {
        c.setFillColor(color(frame.page.background).cgColor); c.fill(nativeRect)
        for layer in frame.page.layers where !layer.hidden && !layer.kind.isAudio {
            if !frame.editing && (frame.time < layer.start || (layer.duration > 0 && frame.time >= layer.start + layer.duration)) { continue }
            let pose = poseOverrides[layer.id] ?? layer.playbackPose(at: frame.time, includeMotion: !frame.editing)
            guard pose.width > 0, pose.height > 0, pose.opacity > 0 else { continue }
            c.saveGState()
            c.translateBy(x: pose.x, y: pose.y); c.rotate(by: pose.rotation * .pi / 180)
            let scale = scaleOverrides[layer.id] ?? (frame.editing ? 1 : layer.beatRenderScale)
            if scale != 1 { c.scaleBy(x: scale, y: scale) }
            let rect = CGRect(x: -pose.width/2, y: -pose.height/2, width: pose.width, height: pose.height)
            // 只有半透明的组合对象才需要离屏群组。全不透明时直接绘制，
            // 避免为每一行字幕和每一张底图分配整幅 4K 中间结果。
            let isolated = pose.opacity < 1
            if isolated {
                c.setAlpha(pose.opacity)
                // 使用图层边界限制临时缓冲，片头多行字幕同时渐显也无需反复复制整屏。
                c.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
            }
            switch layer.kind {
            case .text:
                StageTextLayout.draw(layer, in: rect, context: c)
            case .image:
                if let id = layer.assetID, let image = frame.image(id) { drawMedia(image, crop: layer.crop, in: rect, stretch: layer.stretchImage == true) }
            case .video:
                if let cg = frame.video(layer.id) { drawVideo(cg, crop: layer.crop, in: rect, context: c) }
            case .game:
                let area = gameArea(size:rect.size, crop:layer.crop)
                let crop = layer.crop
                let visible = CGRect(x: rect.minX+area.minX+area.width*crop.left, y: rect.minY+area.minY+area.height*crop.top,
                                     width:area.width*(1-crop.left-crop.right),height:area.height*(1-crop.top-crop.bottom))
                c.clip(to:visible.intersection(rect))
                c.translateBy(x:rect.minX+area.minX,y:rect.minY+area.minY)
                c.scaleBy(x:area.width/nativeSize.width,y:area.height/nativeSize.height)
                frame.drawGame?(c)
            case .visualizer:
                let config = layer.visualizer ?? VisualizerConfig()
                let snapshot = frame.visualizerSpectra[layer.id] ?? frame.visualizerSpectrum ?? .silent(bandCount: config.barCount)
                let external = frame.visualizerFrame?(layer.id)
                VisualizerRenderer.draw(config: config, snapshot: snapshot, externalFrame: external,
                                        time: frame.time, in: rect, context: c)
            case .music, .sound: break
            }
            if isolated { c.endTransparencyLayer() }
            c.restoreGState()
        }
        if let track = frame.page.subtitleTrack {
            drawSubtitles(track, at: frame.time, in: c)
        }
    }
    /// 视频已解码为 CGImage。直接绘制，避免每帧跨 NSImage 表示创建和转换栅格。
    private static func drawVideo(_ image: CGImage, crop: StageCrop, in rect: CGRect, context c: CGContext) {
        guard crop.valid else { return }
        let width = Double(image.width), height = Double(image.height)
        let w = width*(1-crop.left-crop.right), h = height*(1-crop.top-crop.bottom)
        let scale = min(rect.width/w, rect.height/h)
        let target = CGRect(x: rect.midX - w*scale/2, y: rect.midY - h*scale/2, width: w*scale, height: h*scale)
        c.clip(to: target)
        c.translateBy(x: target.minX - width*crop.left*scale, y: target.maxY + height*crop.bottom*scale)
        c.scaleBy(x: scale, y: -scale)
        c.interpolationQuality = .medium
        c.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    /// 游戏裁切只取游戏自身的完整画板。图层变换、外层字幕、底色或其他媒体都不烘焙到素材中。
    static func gameImage(_ frame: RenderFrame) -> NSImage? {
        guard let draw = frame.drawGame else { return nil }
        let bitmap = makeBitmap(size: nativeSize)
        guard let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        let c = graphics.cgContext
        NSGraphicsContext.saveGraphicsState()
        c.saveGState()
        defer { c.restoreGState(); NSGraphicsContext.restoreGraphicsState() }
        c.clear(nativeRect)
        c.translateBy(x: 0, y: nativeSize.height); c.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext:c, flipped:true)
        draw(c)
        let image = NSImage(size: nativeSize)
        image.addRepresentation(bitmap)
        return image
    }
    static func gameArea(size: CGSize, crop: StageCrop) -> CGRect {
        guard crop.valid, crop != StageCrop() else { return CGRect(origin:.zero,size:size) }
        let w = 1-crop.left-crop.right, h = 1-crop.top-crop.bottom
        let scale = min(size.width/(nativeSize.width*w),size.height/(nativeSize.height*h))
        let total = CGSize(width:nativeSize.width*scale,height:nativeSize.height*scale)
        let x: CGFloat = (size.width-total.width*CGFloat(w))/2 - total.width*CGFloat(crop.left)
        let y: CGFloat = (size.height-total.height*CGFloat(h))/2 - total.height*CGFloat(crop.top)
        return CGRect(x:x,y:y,width:total.width,height:total.height)
    }
    /// 先裁切原始素材。图片按编辑框拉伸，旧稿及视频仍可等比适配。
    private static func drawMedia(_ image: NSImage, crop: StageCrop, in rect: CGRect, stretch: Bool = false) {
        let size = image.size
        guard size.width > 0, size.height > 0, crop.valid else { return }
        // NSImage 的源矩形仍使用底部原点，respectFlipped 只影响目标方向。
        let source = CGRect(x: size.width*crop.left, y: size.height*crop.bottom,
                            width: size.width*(1-crop.left-crop.right), height: size.height*(1-crop.top-crop.bottom))
        let scale = min(rect.width/source.width, rect.height/source.height)
        let target = CGRect(x: rect.midX-source.width*scale/2, y: rect.midY-source.height*scale/2,
                            width: source.width*scale, height: source.height*scale)
        image.draw(in: stretch ? rect : target, from: source, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
    }
    static func image(_ frame: RenderFrame, width: Int = 1280) -> NSImage {
        let w = max(1, min(8192, width))
        return image(frame, size: CGSize(width: w, height: max(1, Int((Double(w)*800/2560).rounded()))), stretch: true)
    }
    /// 输出实际信号像素；补偿模式直接在目标比例绘制，避免先生成超宽位图。
    static func image(_ frame: RenderFrame, size: CGSize, stretch: Bool) -> NSImage {
        let pixels = pixelSize(size)
        let bitmap = makeBitmap(size: pixels)
        render(frame, into: bitmap, stretch: stretch)
        let image = NSImage(size: pixels); image.addRepresentation(bitmap)
        return image
    }
    static func pixelSize(_ size: CGSize) -> CGSize {
        let w = size.width.isFinite ? max(1, size.width) : 1
        let h = size.height.isFinite ? max(1, size.height) : 1
        let scale = min(1, 3840/w, 2160/h)
        return CGSize(width: max(1, floor(w*scale)), height: max(1, floor(h*scale)))
    }
    static func makeBitmap(size: CGSize) -> NSBitmapImageRep {
        NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                         bytesPerRow: Int(size.width)*4, bitsPerPixel: 32)!
    }
    static func render(_ frame: RenderFrame, into bitmap: NSBitmapImageRep, stretch: Bool) {
        let c = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
        c.saveGState()
        c.translateBy(x: 0, y: CGFloat(bitmap.pixelsHigh)); c.scaleBy(x: 1, y: -1)
        draw(frame, in: c, size: CGSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh), stretch: stretch)
        c.restoreGState()
    }
}
