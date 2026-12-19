import AppKit

extension StageLayer {
    /// 旧文稿保存的是等比适配的外框。只读选择、移动和旋转时保留原稿，
    /// 让手柄和检查器以裁切后的图像实际占用的矩形为准。
    func imageSelectionPose(_ raw: StageTransform, size: CGSize?) -> StageTransform {
        guard kind == .image, stretchImage != true, let size, size.width > 0, size.height > 0,
              size.width.isFinite, size.height.isFinite, crop.valid else { return raw }
        let source = MediaCropGeometry.rect(crop)
        let full = MediaCropGeometry.fullImageRect(source: source, image: size, pose: raw)
        let visible = MediaCropGeometry.displayRect(source: source, full: full)
        var fitted = raw
        fitted.width = max(1, min(raw.width, visible.width))
        fitted.height = max(1, min(raw.height, visible.height))
        return fitted
    }
    func legacyImageSize(_ image: (UUID) -> NSImage?) -> CGSize? {
        guard kind == .image, stretchImage != true, let assetID else { return nil }
        return image(assetID)?.size
    }
    /// 首次主动调整尺寸时，一并保持其他关键帧原有的画面尺寸，避免在别的时刻突然填满旧留白。
    mutating func beginImageStretch(size: CGSize?) {
        guard kind == .image, stretchImage != true else { return }
        if !keyframes.isEmpty, let size, size.width > 0, size.height > 0,
           size.width.isFinite, size.height.isFinite, crop.valid {
            // 旧图在每一时刻先插值外框，再以较紧的一边等比适配。
            // 若区段内改变了限制边，单独转换两端会使中间的画面缩小。
            let source = MediaCropGeometry.rect(crop)
            let aspect = size.width * source.width / (size.height * source.height)
            func slack(_ t: StageTransform) -> Double { t.width - aspect * t.height }
            var start = transform, previous = 0.0
            var frames: [LayerKeyframe] = []
            for var end in keyframes.sorted(by: { $0.time < $1.time }) {
                let a = slack(start), b = slack(end.transform)
                if end.time > previous, (a < 0 && b > 0) || (a > 0 && b < 0) {
                    let progress = a / (a - b)
                    let fraction = end.curve?.time(atProgress: progress) ?? progress
                    let cut = previous + (end.time - previous) * fraction
                    if cut - previous > 1e-9, end.time - cut > 1e-9,
                       let split = end.splitSegment(from: start, previous: previous, at: cut) {
                        frames.append(split)
                    }
                }
                frames.append(end)
                previous = end.time
                start = end.transform
            }
            keyframes = frames
        }
        transform = imageSelectionPose(transform, size: size)
        for i in keyframes.indices {
            keyframes[i].transform = imageSelectionPose(keyframes[i].transform, size: size)
        }
        stretchImage = true
    }
}

/// 裁切矩形采用素材左上原点的相对坐标；提交时转换为工程的四边留量。
enum MediaCropGeometry {
    static let minimum = 0.0002
    static func rect(_ crop: StageCrop) -> CGRect {
        CGRect(x: crop.left, y: crop.top, width: 1-crop.left-crop.right, height: 1-crop.top-crop.bottom)
    }
    static func crop(_ rect: CGRect) -> StageCrop {
        StageCrop(left: max(0, Double(rect.minX)), top: max(0, Double(rect.minY)), right: max(0, Double(1-rect.maxX)), bottom: max(0, Double(1-rect.maxY)))
    }
    static func rotate(_ point: CGPoint, _ degrees: Double) -> CGPoint {
        let a = degrees * .pi / 180, c = CGFloat(cos(degrees * .pi / 180))
        let s = CGFloat(sin(a))
        return CGPoint(x: point.x*c-point.y*s, y: point.x*s+point.y*c)
    }
    static func local(_ point: CGPoint, pose: StageTransform) -> CGPoint {
        rotate(CGPoint(x: point.x-pose.x, y: point.y-pose.y), -pose.rotation)
    }
    /// 与 StageRenderer.drawMedia 共用语义：先裁切，再按图层模式拉伸或等比适配。
    static func fullImageRect(source: CGRect, image: CGSize, pose: StageTransform, stretch: Bool = false) -> CGRect {
        guard image.width > 0, image.height > 0 else { return .zero }
        let k = min(pose.width/(image.width*source.width), pose.height/(image.height*source.height))
        let w = stretch ? pose.width/source.width : image.width*k
        let h = stretch ? pose.height/source.height : image.height*k
        return CGRect(x: -source.width*w/2-source.minX*w, y: -source.height*h/2-source.minY*h, width: w, height: h)
    }
    static func displayRect(source: CGRect, full: CGRect) -> CGRect {
        CGRect(x: full.minX+source.minX*full.width, y: full.minY+source.minY*full.height,
               width: source.width*full.width, height: source.height*full.height)
    }
    static func pan(_ source: CGRect, delta: CGPoint) -> CGRect {
        CGRect(x: max(0, min(1-source.width, source.minX-delta.x)), y: max(0, min(1-source.height, source.minY-delta.y)), width: source.width, height: source.height)
    }
    static func resize(_ source: CGRect, handle: CGPoint, delta: CGPoint, proportional: Bool) -> CGRect {
        var l = Double(source.minX), r = Double(source.maxX), t = Double(source.minY), b = Double(source.maxY)
        if handle.x < 0 { l = max(0, min(r-minimum, l+delta.x)) }
        if handle.x > 0 { r = min(1, max(l+minimum, r+delta.x)) }
        if handle.y < 0 { t = max(0, min(b-minimum, t+delta.y)) }
        if handle.y > 0 { b = min(1, max(t+minimum, b+delta.y)) }
        if proportional && handle.x != 0 && handle.y != 0 {
            // 固定对角，以较大的缩放变化为准，并限制在原始素材内。
            let ax = handle.x < 0 ? source.maxX : source.minX
            let ay = handle.y < 0 ? source.maxY : source.minY
            let sx = (r-l)/source.width, sy = (b-t)/source.height
            var k = abs(sx-1) > abs(sy-1) ? sx : sy
            let limitX = (handle.x < 0 ? ax : 1-ax)/source.width
            let limitY = (handle.y < 0 ? ay : 1-ay)/source.height
            k = max(max(minimum/source.width, minimum/source.height), min(k, min(limitX, limitY)))
            let w = source.width*k, h = source.height*k
            l = handle.x < 0 ? ax-w : ax; r = l+w
            t = handle.y < 0 ? ay-h : ay; b = t+h
        }
        return CGRect(x: l, y: t, width: r-l, height: b-t)
    }
}

/// 全舞台覆盖层。宿主隐藏正在编辑的图层，负责外部视口的缩放与位置。
final class MediaCropView: PointerTrackingView {
    private let stretch: Bool
    private let image: NSImage
    private var pose: StageTransform
    private var zoom: CGFloat
    private var completion: ((StageCrop?) -> Void)?
    private(set) var currentCrop: StageCrop
    private var source: CGRect { MediaCropGeometry.rect(currentCrop) }
    private struct Drag {
        var start: CGPoint
        var source: CGRect
        var full: CGRect
        var handle: CGPoint? // nil 表示移动图像
    }
    private var drag: Drag?
    private let marks = NSColor(srgbRed: 0.65, green: 0.77, blue: 0.9, alpha: 1)
    private let handles = [CGPoint(x: -1, y: -1), CGPoint(x: 0, y: -1), CGPoint(x: 1, y: -1), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1), CGPoint(x: -1, y: 1), CGPoint(x: -1, y: 0)]
    private enum Target: Equatable { case resize(CGPoint), pan, fullImage, outside }
    private var hover: Target?
    private let hint = NSTextField(labelWithString: "")
    private let applyButton = NSButton(title: "", target: nil, action: nil)
    private let cancelButton = NSButton(title: "", target: nil, action: nil)
    private let resetButton = NSButton(title: "", target: nil, action: nil)
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(frame: NSRect, layer: StageLayer, image: NSImage, pose: StageTransform, scale: CGFloat, complete: @escaping (StageCrop?) -> Void) {
        stretch = layer.kind == .image && layer.stretchImage == true
        self.image = image; self.pose = pose; zoom = max(0.01, scale)
        currentCrop = layer.crop.valid ? layer.crop : StageCrop()
        completion = complete
        super.init(frame: frame)
        refreshLanguage()
        hint.textColor = .white; hint.alignment = .center
        hint.wantsLayer = true; hint.layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.9).cgColor
        hint.layer?.cornerRadius = 6
        for button in [applyButton, cancelButton, resetButton] {
            button.bezelStyle = .rounded; button.target = self
            addSubview(button)
        }
        applyButton.action = #selector(applyAction); cancelButton.action = #selector(cancelAction); resetButton.action = #selector(resetAction)
        addSubview(hint)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func refreshLanguage() {
        setAccessibilityLabel(L("裁切图像", "Crop image"))
        applyButton.title = L("完成", "Done")
        applyButton.toolTip = L("完成裁切（回车）", "Apply crop (Return)")
        cancelButton.title = L("取消", "Cancel")
        cancelButton.toolTip = L("取消裁切（Esc）", "Cancel crop (Esc)")
        resetButton.title = L("还原", "Reset")
        resetButton.toolTip = L("还原为完整图像", "Reset to the full image")
        updateHint()
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { window?.makeFirstResponder(self) } }
    func update(pose: StageTransform, scale: CGFloat) {
        self.pose = pose; zoom = max(0.01, scale); drag = nil
        needsLayout = true; needsDisplay = true; endPointerDrag(with: nil)
    }
    func commit() {
        guard currentCrop.valid else { return }
        finish(currentCrop)
    }
    func cancel() { finish(nil) }
    func reset() { drag = nil; currentCrop = StageCrop(); needsDisplay = true; endPointerDrag(with: nil) }
    private func finish(_ result: StageCrop?) {
        guard let callback = completion else { return }
        completion = nil; drag = nil; endPointerDrag(with: nil)
        callback(result)
    }
    @objc private func applyAction() { commit() }
    @objc private func cancelAction() { cancel() }
    @objc private func resetAction() { reset() }
    override func layout() {
        super.layout()
        let s = 1/zoom, buttonWidth = max(0, min(76*s, (bounds.width-24*s)/3)), gap = 6*s
        let total = 3*buttonWidth+2*gap
        let x = bounds.midX-total/2, y = max(8*s, bounds.maxY-46*s)
        for (i, button) in [resetButton, cancelButton, applyButton].enumerated() {
            button.frame = CGRect(x: x+CGFloat(i)*(buttonWidth+gap), y: y, width: buttonWidth, height: 30*s)
            button.font = .systemFont(ofSize: 13*s)
        }
        hint.font = .systemFont(ofSize: 12*s)
        let width = max(0, min(bounds.width-16*s, 580*s))
        hint.frame = CGRect(x: bounds.midX-width/2, y: max(4*s, y-28*s), width: width, height: 22*s)
        hint.isHidden = y < 28*s
        updateHint()
    }
    private var full: CGRect {
        guard let d = drag else { return MediaCropGeometry.fullImageRect(source: source, image: image.size, pose: pose, stretch: stretch) }
        guard d.handle == nil else { return d.full }
        return d.full.offsetBy(dx: (d.source.minX-source.minX)*d.full.width, dy: (d.source.minY-source.minY)*d.full.height)
    }
    private var cropRect: CGRect { MediaCropGeometry.displayRect(source: source, full: full) }
    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.saveGState(); c.translateBy(x: pose.x, y: pose.y); c.rotate(by: pose.rotation * .pi/180)
        let f = full, r = cropRect
        image.draw(in: f, from: .zero, operation: .sourceOver, fraction: 0.28, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
        c.saveGState(); c.clip(to: r)
        image.draw(in: f, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
        c.restoreGState()
        c.setLineWidth(3/zoom); c.setStrokeColor(NSColor.black.withAlphaComponent(0.65).cgColor); c.stroke(r)
        c.setLineWidth(1/zoom); c.setStrokeColor(marks.cgColor); c.stroke(r)
        // 三分辅助线仅在操作时出现。
        if drag != nil {
            c.setStrokeColor(NSColor.white.withAlphaComponent(0.3).cgColor)
            for fraction in [1.0/3, 2.0/3] {
                c.move(to: CGPoint(x: r.minX+r.width*fraction, y: r.minY)); c.addLine(to: CGPoint(x: r.minX+r.width*fraction, y: r.maxY))
                c.move(to: CGPoint(x: r.minX, y: r.minY+r.height*fraction)); c.addLine(to: CGPoint(x: r.maxX, y: r.minY+r.height*fraction))
            }
            c.strokePath()
        }
        let active = drag?.handle ?? (drag == nil ? hoveredHandle : nil)
        if let h = active, h.x == 0 || h.y == 0 {
            let p = handlePoint(h, rect: r)
            c.setStrokeColor(NSColor.controlAccentColor.cgColor); c.setLineWidth(2/zoom)
            c.move(to: CGPoint(x: h.x == 0 ? r.minX : p.x, y: h.y == 0 ? r.minY : p.y))
            c.addLine(to: CGPoint(x: h.x == 0 ? r.maxX : p.x, y: h.y == 0 ? r.maxY : p.y))
            c.strokePath()
        }
        for h in handles {
            let p = handlePoint(h, rect: r), length = 12/zoom
            c.setStrokeColor(NSColor.black.withAlphaComponent(0.8).cgColor); c.setLineWidth(5/zoom)
            func mark() {
                if h.x != 0 && h.y != 0 {
                    c.move(to: CGPoint(x: p.x-h.x*length, y: p.y)); c.addLine(to: p); c.addLine(to: CGPoint(x: p.x, y: p.y-h.y*length))
                } else if h.x == 0 {
                    c.move(to: CGPoint(x: p.x-length/2, y: p.y)); c.addLine(to: CGPoint(x: p.x+length/2, y: p.y))
                } else {
                    c.move(to: CGPoint(x: p.x, y: p.y-length/2)); c.addLine(to: CGPoint(x: p.x, y: p.y+length/2))
                }
                c.strokePath()
            }
            mark(); c.setLineWidth((h == active ? 4 : 3)/zoom)
            c.setStrokeColor((h == active ? NSColor.white : marks).cgColor); mark()
        }
        c.restoreGState()
    }
    private func handlePoint(_ h: CGPoint, rect: CGRect) -> CGPoint { CGPoint(x: rect.midX+h.x*rect.width/2, y: rect.midY+h.y*rect.height/2) }
    private func eventPoint(_ event: NSEvent) -> CGPoint { MediaCropGeometry.local(convert(event.locationInWindow, from: nil), pose: pose) }
    private var hoveredHandle: CGPoint? {
        if case .resize(let handle) = hover { return handle }
        return nil
    }
    private func target(at point: CGPoint) -> Target? {
        guard completion != nil, bounds.contains(point) else { return nil }
        if needsLayout { layoutSubtreeIfNeeded() }
        guard !subviews.contains(where: { !$0.isHidden && $0.frame.contains(point) }) else { return nil }
        let p = MediaCropGeometry.local(point, pose: pose), r = cropRect
        // 先取最近的可见把手，再命中整条边。窄裁切框中间留出平移区。
        let radius = min(9/zoom, min(r.width,r.height)*0.4)
        var nearest: CGPoint?, distance = radius
        for h in handles {
            let q = handlePoint(h, rect: r), d = hypot(p.x-q.x,p.y-q.y)
            if d <= distance { nearest = h; distance = d }
        }
        if let nearest { return .resize(nearest) }
        if r.insetBy(dx:-5/zoom,dy:-5/zoom).contains(p) {
            let x = p.x < r.midX ? -1.0 : 1.0, y = p.y < r.midY ? -1.0 : 1.0
            let dx = abs(abs(p.x-r.midX)-r.width/2), dy = abs(abs(p.y-r.midY)-r.height/2)
            let nearX = dx <= min(5/zoom,r.width*0.35)
            let nearY = dy <= min(5/zoom,r.height*0.35)
            if nearX || nearY { return .resize(CGPoint(x:nearX ? x : 0, y:nearY ? y : 0)) }
        }
        guard r.contains(p) else { return .outside }
        return source.width < 1 || source.height < 1 ? .pan : .fullImage
    }
    override func pointer(at point: CGPoint, modifiers: NSEvent.ModifierFlags) -> StudioPointer? {
        pointer(for: target(at:point))
    }
    private func pointer(for target: Target?) -> StudioPointer? {
        switch target {
        case .resize(let h): return .resize(direction:h,rotation:pose.rotation)
        case .pan: return .openHand
        case .outside,.fullImage: return .arrow
        case nil: return nil
        }
    }
    override func hoverChanged(at point: CGPoint?, modifiers: NSEvent.ModifierFlags) -> StudioPointer? {
        guard drag == nil else { return displayedPointer }
        let next = point.flatMap { target(at:$0) }
        guard next != hover else { return pointer(for: next) }
        hover = next; needsDisplay = true
        updateHint()
        return pointer(for: next)
    }
    private func updateHint() {
        let message: String
        switch hover {
        case .resize(let h) where h.x != 0 && h.y != 0:
            message = L("拖动角点裁切 · Shift 保持比例", "Drag corner to crop · ⇧ keeps proportions")
        case .resize: message = L("拖动这条边裁切", "Drag this edge to crop")
        case .pan: message = L("拖动图像移位", "Drag to reposition the image")
        case .fullImage: message = L("先拖动边框裁切再移位", "Crop an edge before repositioning")
        case .outside: message = L("点按框外完成裁切", "Click outside to apply crop")
        case nil: message = L("拖动边框裁切 · Shift 拖角保持比例", "Drag to crop · ⇧-drag a corner to keep proportions")
        }
        let shortcuts = L(" · 回车完成 · Esc 取消", " · Return to apply · Esc to cancel")
        let value = bounds.width * zoom < 490 ? message : message + shortcuts
        if hint.stringValue != value {
            hint.stringValue = value
            hint.toolTip = message + shortcuts
        }
    }
    override func mouseDown(with event: NSEvent) {
        guard completion != nil else { return }
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        guard let hit = target(at:point) else { return }
        if event.clickCount > 1 { commit(); return }
        _ = hoverChanged(at:point,modifiers:event.modifierFlags)
        let handle: CGPoint?
        switch hit {
        case .outside: commit(); return
        case .fullImage: return
        case .resize(let h): handle = h
        case .pan: handle = nil
        }
        drag = Drag(start: eventPoint(event), source: source, full: full, handle: handle)
        beginPointerDrag(handle.map { .resize(direction:$0,rotation:pose.rotation) } ?? .closedHand)
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let d = drag else { return }
        let p = eventPoint(event)
        let delta = CGPoint(x: (p.x-d.start.x)/d.full.width, y: (p.y-d.start.y)/d.full.height)
        let rect: CGRect
        if let h = d.handle { rect = MediaCropGeometry.resize(d.source, handle: h, delta: delta, proportional: event.modifierFlags.contains(.shift)) }
        else {
            rect = MediaCropGeometry.pan(d.source, delta: delta)

        }
        let crop = MediaCropGeometry.crop(rect)
        if crop.valid { currentCrop = crop }
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) { drag = nil; needsDisplay = true; endPointerDrag(with:event) }
    override func pointerInteractionCancelled() {
        if let drag { currentCrop = MediaCropGeometry.crop(drag.source) }
        drag = nil; needsDisplay = true
    }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: commit()
        case 53: cancel()
        default: super.keyDown(with: event)
        }
    }
}
