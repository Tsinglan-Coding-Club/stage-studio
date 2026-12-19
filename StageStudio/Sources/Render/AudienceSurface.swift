import AppKit
import SpriteKit
import Metal
import QuartzCore

/// 主线程合成；最多一个纹理上传，上传中只保留最新输入帧。
final class AudienceSurface: NSView {
    weak var monitor: ProgramMonitor?
    private var currentFrame: RenderFrame?
    private var stretchOutput = false
    private var spriteView: SKView?
    private let blackoutCover = NSView()
    private var needsFreshView = false
    private var blackoutEpoch = 0
    private var coverAnimationEpoch = 0
    private var uploadRetries = 0
    #if STUDIO_TEST
    var testUpload: ((@escaping () -> Void) -> Void)?
    var testUploadResult: ((@escaping (Bool) -> Void) -> Void)?
    var testCoverVisible: Bool { !blackoutCover.isHidden }
    #endif
    private let scene = SKScene()
    private let sprite = SKSpriteNode()
    private var bitmap: NSBitmapImageRep?
    private var cachedImage: NSImage?
    private var texture: SKMutableTexture?
    private var uploading = false
    private var generation = 0
    private var renderedGeneration = -1
    private var signature: Signature?
    private(set) var rasterizationCount = 0
    private struct Signature: Equatable {
        var page: StagePage
        var editing: Bool
        var blackout: Bool
        var progress: Double
        var previous: ObjectIdentifier?
        var images: [UUID: ObjectIdentifier]
        var poses: [StageTransform?]
        var subtitles: [UUID]
        var size: CGSize
        var stretch: Bool
    }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        if MTLCreateSystemDefaultDevice() != nil { installSpriteView() }
        blackoutCover.wantsLayer = true
        blackoutCover.layer?.backgroundColor = NSColor.black.cgColor
        blackoutCover.layer?.opacity = 0
        blackoutCover.frame = bounds
        blackoutCover.autoresizingMask = [.width, .height]
        blackoutCover.isHidden = true
        addSubview(blackoutCover)

    }
    private func installSpriteView() {
        spriteView?.presentScene(nil)
        spriteView?.removeFromSuperview()
        let view = SKView(frame: bounds)
        view.autoresizingMask = [.width, .height]
        view.ignoresSiblingOrder = true
        view.preferredFramesPerSecond = 60
        scene.backgroundColor = .black
        scene.scaleMode = .resizeFill
        if sprite.parent == nil { scene.addChild(sprite) }
        view.presentScene(scene)
        addSubview(view, positioned: .below, relativeTo: blackoutCover.superview == nil ? nil : blackoutCover)
        spriteView = view
    }
    private func setCover(_ visible: Bool, fadeDuration: Double = 0) {
        coverAnimationEpoch += 1
        let epoch = coverAnimationEpoch
        guard let layer = blackoutCover.layer else {
            blackoutCover.isHidden = !visible
            return
        }
        if fadeDuration <= 0 {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.removeAllAnimations()
            layer.opacity = visible ? 1 : 0
            blackoutCover.isHidden = !visible
            CATransaction.commit()
            return
        }
        let target: Float = visible ? 1 : 0
        let from: Float = blackoutCover.isHidden ? 0 : (layer.presentation()?.opacity ?? layer.opacity)
        if visible {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            blackoutCover.isHidden = false
            layer.opacity = from
            CATransaction.commit()
        }
        guard abs(from - target) > 0.001 else {
            if !visible { blackoutCover.isHidden = true }
            return
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.coverAnimationEpoch == epoch else { return }
            if !visible && self.currentFrame?.blackout == false {
                self.blackoutCover.isHidden = true
            }
        }
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = from
        anim.toValue = target
        anim.duration = fadeDuration
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.removeAnimation(forKey: "blackoutFade")
        layer.opacity = target
        layer.add(anim, forKey: "blackoutFade")
        CATransaction.commit()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func present(_ frame: RenderFrame, stretch: Bool) {
        precondition(Thread.isMainThread)
        let wasBlackout = currentFrame?.blackout == true
        currentFrame = frame; stretchOutput = stretch; generation += 1
        if frame.blackout {
            monitor?.commit(self, frame: frame, bitmap: nil)
            if !wasBlackout {
                setCover(true, fadeDuration: frame.blackoutFadeDuration)
                blackoutEpoch += 1; uploadRetries = 0
                needsFreshView = spriteView != nil
                signature = nil
            }
            return
        }
        updateOutput()
    }
    override func layout() {
        super.layout()
        generation += 1; updateOutput()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        generation += 1; updateOutput()
    }
    private func updateOutput() {
        guard let currentFrame, !currentFrame.blackout, !uploading, bounds.width > 0, bounds.height > 0 else { return }
        var frame = currentFrame
        let scale = window?.backingScaleFactor ?? 1
        let size = StageRenderer.pixelSize(CGSize(width: bounds.width*scale, height: bounds.height*scale))
        // 闭包没有值相等语义；图片身份也纳入缓存，替换素材立即刷新。
        var images: [UUID: NSImage] = [:]
        for layer in frame.page.layers where layer.kind == .image {
            if let id = layer.assetID { images[id] = frame.image(id) }
        }
        frame.image = { images[$0] }
        let poses: [StageTransform?] = frame.page.layers.map { layer in
            if layer.hidden || layer.kind.isAudio { return nil }
            if !frame.editing && (frame.time < layer.start || (layer.duration > 0 && frame.time >= layer.start+layer.duration)) { return nil }
            return layer.playbackPose(at: frame.time, includeMotion: !frame.editing)
        }
        let key = Signature(page: frame.page, editing: frame.editing, blackout: frame.blackout,
                            progress: frame.transitionProgress, previous: frame.previous.map(ObjectIdentifier.init),
                            images: images.mapValues(ObjectIdentifier.init), poses: poses,
                            subtitles: frame.page.subtitleTrack?.active(at: frame.time).map(\.id) ?? [],
                            size: size, stretch: stretchOutput)
        let dynamic = !frame.blackout && frame.page.layers.contains { !$0.hidden && ($0.kind == .video || $0.kind == .game || $0.kind == .visualizer) }
        guard dynamic || key != signature else {
            renderedGeneration = generation
            monitor?.commit(self, frame: frame, bitmap: bitmap, reused: true)
            return
        }
        monitor?.began(self, at: CACurrentMediaTime())
        if bitmap?.pixelsWide != Int(size.width) || bitmap?.pixelsHigh != Int(size.height) {
            bitmap = StageRenderer.makeBitmap(size: size)
            cachedImage = NSImage(size: size); cachedImage?.addRepresentation(bitmap!)
            texture = nil
        }
        guard let bitmap else { return }
        StageRenderer.render(frame, into: bitmap, stretch: stretchOutput)
        cachedImage?.recache()
        rasterizationCount += 1; signature = key; renderedGeneration = generation
        guard spriteView != nil else {
            needsDisplay = true
            // 降级视图本身同步显示当前位图，不能先撤掉遮幕。
            displayIfNeeded()
            setCover(false, fadeDuration: frame.blackoutFadeDuration)
            monitor?.commit(self, frame: frame, bitmap: bitmap)
            return
        }
        if texture == nil {
            texture = SKMutableTexture(size: size)
            texture?.filteringMode = .linear
            sprite.texture = texture
        }
        sprite.size = bounds.size
        sprite.position = CGPoint(x: bounds.midX, y: bounds.midY)
        scene.size = bounds.size
        // 上传闭包可能异步执行。快照隔离下一帧写入；纹理与大位图跨帧复用。
        let bytes = Data(bytes: bitmap.bitmapData!, count: bitmap.bytesPerRow*bitmap.pixelsHigh)
        let rowBytes = bitmap.bytesPerRow, height = bitmap.pixelsHigh
        uploading = true
        let completesRecovery = needsFreshView
        let uploadEpoch = blackoutEpoch
        let complete = { [weak self] (copied: Bool) in
            guard let self else { return }
            self.uploading = false
            let stillVisible = uploadEpoch == self.blackoutEpoch && self.currentFrame?.blackout == false
            if !copied {
                self.signature = nil
                if stillVisible {
                    self.monitor?.failed(self)
                    if self.renderedGeneration == self.generation, self.uploadRetries < 2 {
                        // 暂停/静帧时没有下一次时钟更新。有限重试避免永久失败时忙循环。
                        self.uploadRetries += 1
                        let ticket = self.generation
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                            guard let self, self.generation == ticket, self.signature == nil else { return }
                            self.updateOutput()
                        }
                    }
                }
            }
            if copied && stillVisible {
                self.uploadRetries = 0
                self.monitor?.commit(self, frame: frame, bitmap: bitmap)
            }
            if copied && completesRecovery && self.needsFreshView && uploadEpoch == self.blackoutEpoch && self.currentFrame?.blackout == false {
                // 新 SKView 从未显示过遮幕前的 drawable，先显示黑底再绘制新纹理。
                self.installSpriteView()
                self.needsFreshView = false
                self.setCover(false, fadeDuration: self.currentFrame?.blackoutFadeDuration ?? 0)
            }
            if self.renderedGeneration != self.generation { self.updateOutput() }
        }
        #if STUDIO_TEST
        if let testUploadResult { testUploadResult(complete); return }
        if let testUpload {
            testUpload { complete(true) }
            return
        }
        #endif
        texture?.modifyPixelData { pointer, length in
            let copied = pointer != nil && length >= bytes.count
            if let pointer, copied {
                bytes.withUnsafeBytes { source in
                    Self.copyTextureRows(from: source.baseAddress!, to: pointer, rowBytes: rowBytes, height: height)
                }
            }
            DispatchQueue.main.async { complete(copied) }
        }
    }
    /// 将左上原点的 RGBA 位图转为 SpriteKit 的纹理行顺序。
    static func copyTextureRows(from source: UnsafeRawPointer, to destination: UnsafeMutableRawPointer, rowBytes: Int, height: Int) {
        for y in 0..<height {
            destination.advanced(by: y*rowBytes).copyMemory(from: source.advanced(by: (height-1-y)*rowBytes), byteCount: rowBytes)
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        guard spriteView == nil else { return }
        NSColor.black.setFill(); bounds.fill()
        cachedImage?.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
    }
}
