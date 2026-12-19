import AppKit
import SwiftUI

/// 编辑器只提供 32:10 舞台本身；外部负责留白、阴影和缩放。
struct StageCanvas: NSViewRepresentable {
    var frameData: RenderFrame
    var selection: UUID?
    var interactive: Bool
    var select: (UUID?) -> Void
    var edit: (UUID) -> Void
    var transform: (UUID, StageTransform, Bool) -> Void
    var remove: (UUID) -> Void
    var editor: EditorStore? = nil

    func makeNSView(context: Context) -> StageCanvasView { StageCanvasView(canvas: self) }
    func updateNSView(_ view: StageCanvasView, context: Context) {
        view.prepareForUpdate(self)
        view.canvas = self
        view.syncOverlays()
        view.refreshPointer()
        view.needsDisplay = true
    }
}

/// 变换计算独立于鼠标事件，可用设计坐标验证旋转和固定锚点。
enum CanvasGeometry {
    /// 逐次累计相邻采样之间的有符号小角度。越过 atan2 的 ±π 分界不会给关键帧多写一圈。
    struct Rotation {
        private var last: CGPoint?
        private var degrees = 0.0
        mutating func offset(from start: CGPoint, to point: CGPoint, center: CGPoint) -> Double {
            let a = last ?? start
            let u = CGPoint(x: a.x-center.x, y: a.y-center.y), v = CGPoint(x: point.x-center.x, y: point.y-center.y)
            guard hypot(v.x,v.y) > 0.001 else { return degrees }
            degrees += atan2(u.x*v.y-u.y*v.x, u.x*v.x+u.y*v.y) * 180 / .pi
            last = point
            return degrees
        }
    }
    static func rotate(_ p: CGPoint, degrees: Double) -> CGPoint {
        let a = degrees * .pi / 180
        let c = CGFloat(cos(a)), s = CGFloat(sin(a))
        return CGPoint(x: p.x * c - p.y * s, y: p.x * s + p.y * c)
    }
    static func local(_ p: CGPoint, in t: StageTransform) -> CGPoint {
        rotate(CGPoint(x: p.x - t.x, y: p.y - t.y), degrees: -t.rotation)
    }
    static func world(_ p: CGPoint, in t: StageTransform) -> CGPoint {
        let q = rotate(p, degrees: t.rotation)
        return CGPoint(x: q.x + t.x, y: q.y + t.y)
    }
    static func contains(_ p: CGPoint, in t: StageTransform) -> Bool {
        let q = local(p, in: t)
        return abs(q.x) <= t.width / 2 && abs(q.y) <= t.height / 2
    }
    static func extent(_ t: StageTransform) -> CGRect {
        let points = [CGPoint(x: -t.width/2, y: -t.height/2), CGPoint(x: t.width/2, y: -t.height/2), CGPoint(x: t.width/2, y: t.height/2), CGPoint(x: -t.width/2, y: t.height/2)].map { world($0, in: t) }
        return CGRect(x: points.map(\.x).min()!, y: points.map(\.y).min()!, width: points.map(\.x).max()! - points.map(\.x).min()!, height: points.map(\.y).max()! - points.map(\.y).min()!)
    }
    static func resize(_ t: StageTransform, handle: CGPoint, delta: CGPoint, proportional: Bool) -> StageTransform {
        let d = rotate(delta, degrees: -t.rotation)
        var w = handle.x == 0 ? t.width : max(1, min(51200, t.width + d.x * handle.x))
        var h = handle.y == 0 ? t.height : max(1, min(51200, t.height + d.y * handle.y))
        if proportional {
            let ratio = t.width / t.height
            if handle.x == 0 { w = h * ratio }
            else if handle.y == 0 { h = w / ratio }
            else if abs(w / t.width - 1) >= abs(h / t.height - 1) { h = w / ratio }
            else { w = h * ratio }
            let minimumScale = max(1 / t.width, 1 / t.height)
            let maximumScale = min(51200 / t.width, 51200 / t.height)
            let factor = max(minimumScale, min(maximumScale, w / t.width))
            w = t.width * factor; h = t.height * factor
        }
        let shift = rotate(CGPoint(x: (w - t.width) * handle.x / 2, y: (h - t.height) * handle.y / 2), degrees: t.rotation)
        var result = t
        result.width = w; result.height = h
        result.x += shift.x; result.y += shift.y
        return result
    }
    /// 文字自动增高时，竖向手柄以对边为锚点。单独改变宽度时沿用作者设置的段落锚点。
    static func fitText(_ layer: StageLayer, from original: StageTransform, proposed: StageTransform,
                        handle: CGPoint, proportional: Bool, minimumRatio: inout CGFloat?) -> StageTransform {
        guard layer.kind == .text, layer.keyframes.isEmpty, layer.textDetails?.autoHeight != false else { return proposed }
        var fitted = layer
        fitted.transform = proposed
        StageTextLayout.fitHeight(&fitted)
        guard fitted.transform.height > proposed.height else { return proposed }
        if !proportional && handle.y == 0 { return fitted.transform }
        var width = proposed.width, height = fitted.transform.height
        if proportional {
            // 每次拖动仅在首次触及最小高度时求一次等比边界，防止换行后比例跳动。
            if minimumRatio == nil {
                var lower = proposed.width/original.width
                let limit = 51200 / max(original.width, original.height)
                var upper = min(limit, height/original.height)
                for _ in 0..<16 where (upper-lower) * max(original.width, original.height) > 0.05 {
                    let middle = (lower+upper)/2
                    let needed = StageTextLayout.height(layer, width: middle*original.width)+1
                    if needed > middle*original.height { lower = middle } else { upper = middle }
                }
                minimumRatio = upper
            }
            if let ratio = minimumRatio {
                width = original.width*ratio
                height = min(51200, max(original.height*ratio, StageTextLayout.height(layer, width: width)+1))
            }
        }
        let offset = rotate(CGPoint(x: (width-original.width)*handle.x/2, y: (height-original.height)*handle.y/2),
                            degrees: original.rotation)
        var result = original
        result.width = width; result.height = height
        result.x += offset.x; result.y += offset.y
        return result
    }
    static func snap(_ t: StageTransform, neighbors: [StageTransform], tolerance: Double) -> (StageTransform, [Double], [Double]) {
        let r = extent(t)
        let xs: [Double] = [0.0, 1280, 2560] + neighbors.flatMap { (t: StageTransform) -> [Double] in let r = extent(t); return [Double(r.minX), Double(r.midX), Double(r.maxX)] }
        let ys: [Double] = [0.0, 400, 800] + neighbors.flatMap { (t: StageTransform) -> [Double] in let r = extent(t); return [Double(r.minY), Double(r.midY), Double(r.maxY)] }
        func nearest(_ values: [Double], _ targets: [Double]) -> (Double, [Double]) {
            var best = tolerance + 1, shift = 0.0, guide: [Double] = []
            for value in values { for target in targets {
                let d = target - value
                if abs(d) <= tolerance && abs(d) < best { best = abs(d); shift = d; guide = [target] }
            } }
            return (shift, guide)
        }
        let x = nearest([r.minX, r.midX, r.maxX], xs), y = nearest([r.minY, r.midY, r.maxY], ys)
        var result = t; result.x += x.0; result.y += y.0
        return (result, x.1, y.1)
    }
}

final class StageCanvasView: PointerTrackingView {
    var canvas: StageCanvas
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { canvas.interactive }
    private let accent = NSColor(srgbRed: 0.06, green: 0.52, blue: 1, alpha: 1)
    private(set) var textHost: SlideTextHost?
    private(set) var maskEditor: MediaCropView?
    private var maskID: UUID?
    private var maskScale: CGFloat = 0
    private var maskPose: StageTransform?
    private var stagedEvent: NSEvent?
    private var usesEnglish = StudioLanguage.isEnglish
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { syncOverlays() }
    }
    override func layout() {
        super.layout()
        syncOverlays()
        refreshPointer()
    }
    func syncOverlays() {
        if usesEnglish != StudioLanguage.isEnglish {
            usesEnglish = StudioLanguage.isEnglish
            setAccessibilityLabel(L("舞台画布", "Canvas"))
            textHost?.input.refreshLanguage()
            maskEditor?.refreshLanguage()
            hovered = nil
        }
        guard canvas.interactive, let editor = canvas.editor else {
            textHost?.removeFromSuperview(); textHost = nil
            maskEditor?.removeFromSuperview(); maskEditor = nil; maskID = nil
            return
        }
        if let request = editor.inlineText, let layer = selected, layer.id == request.id,
           !layer.locked, layer.kind == .text, bounds.width > 1, bounds.height > 1 {
            if textHost?.input.item.id != layer.id || textHost?.input !== editor.inlineView {
                textHost?.removeFromSuperview()
                let host = SlideTextHost(model: editor, item: layer)
                textHost = host; editor.inlineView = host.input; addSubview(host)
            }
            let t = pose(layer)
            textHost?.position(item: layer, pose: t, scale: scale, origin: origin)
            if let input = textHost?.input {
                DispatchQueue.main.async { [weak self, weak input] in
                    guard let self, let input, self.textHost?.input === input else { return }
                    input.focus(request, pose: t)
                    if let event = self.stagedEvent { self.stagedEvent = nil; input.keyDown(with: event) }
                }
            }
        } else {
            textHost?.removeFromSuperview(); textHost = nil
            if editor.inlineText == nil { stagedEvent = nil }
        }
        if let id = editor.activeCrop, let layer = selected, layer.id == id,
           !layer.locked, bounds.width > 1, bounds.height > 1 {
            let t = pose(layer)
            if maskID != id || maskEditor !== editor.cropView {
                maskEditor?.removeFromSuperview()
                let source: NSImage?
                if layer.kind == .game {
                    source = StageRenderer.gameImage(canvas.frameData)
                } else if let asset = layer.assetID {
                    source = layer.kind == .video ? editor.assets.poster(asset).map { NSImage(cgImage: $0, size: .zero) } : editor.assets.image(asset)
                } else { source = nil }
                guard let source else { return }
                let view = MediaCropView(frame: bounds, layer: layer, image: source, pose: t, scale: scale) { [weak self, weak editor] crop in
                    editor?.finishCrop(id: id, result: crop)
                    if let self { self.window?.makeFirstResponder(self) }
                }
                maskEditor = view; editor.cropView = view; maskID = id; maskPose = t; maskScale = scale
                addSubview(view)
            }
            if let maskEditor {
                maskEditor.frame = CGRect(origin: origin, size: CGSize(width: 2560 * scale, height: 800 * scale))
                maskEditor.bounds = StageRenderer.nativeRect
                if maskScale != scale || maskPose != t {
                    maskEditor.update(pose: t, scale: scale); maskScale = scale; maskPose = t
                }
            }
        } else {
            maskEditor?.removeFromSuperview(); maskEditor = nil; maskID = nil
        }
    }
    private enum Mode: Equatable {
        case move, text, nativeText, resize(CGPoint), rotate, cycle(UUID)
        func pointer(rotation: Double) -> StudioPointer {
            switch self {
            case .move: return .move
            case .text, .nativeText: return .text
            case .resize(let h): return .resize(direction: h, rotation: rotation)
            case .rotate: return .rotate
            case .cycle: return .pointingHand
            }
        }
    }
    private struct Hit: Equatable {
        var id: UUID
        var mode: Mode
        var pointer: StudioPointer
        var toggling = false
        var groupEdge = false
    }
    private var hovered: Hit? {
        didSet {
            guard oldValue != hovered else { return }
            needsDisplay = true
            let hint = hovered.flatMap { hit -> String? in
                guard let layer = canvas.frameData.page.layers.first(where: { $0.id == hit.id }) else { return nil }
                let name = layer.name.isEmpty ? layer.kind.title : layer.name
                if hit.toggling {
                    return canvas.editor?.selectedLayerIDs.contains(hit.id) == true
                        ? L("从选区移除「\(name)」", "Remove “\(name)” from the selection")
                        : L("将「\(name)」加入选区", "Add “\(name)” to the selection")
                }
                if let group = activeGroup, group.ids.contains(hit.id) {
                    if hit.mode == .move {
                        return L("拖动移动所选对象，⇧ 或 ⌘ 单击增减选区", "Drag the selection. ⇧-click or ⌘-click to add or remove objects")
                    }
                }
                switch hit.mode {
                case .nativeText: return nil
                case .text: return L("单击定位插入点，拖动移动文字框", "Click to place the cursor or drag to move the text box")
                case .resize: return L("拖动调整大小，按住 ⇧ 等比缩放", "Drag to resize. Hold ⇧ to keep proportions")
                case .rotate: return L("拖动旋转，按住 ⇧ 以 15° 为单位旋转", "Drag to rotate. Hold ⇧ for 15° increments")
                case .cycle: return L("单击选中「\(name)」，拖动当前图层可暂时关闭吸附", "Click to select “\(name)” or drag the current layer without snapping")
                case .move:
                    switch layer.kind {
                    case .text: return L("拖动移动文字框，双击编辑文字", "Drag to move the text box or double-click to edit")
                    case .image, .video: return L("拖动移动「\(name)」，双击裁切", "Drag “\(name)” to move or double-click to crop")
                    case .game: return L("拖动移动「\(name)」，双击编辑游戏", "Drag “\(name)” to move or double-click to edit the game")
                    case .visualizer: return L("拖动移动「\(name)」", "Drag “\(name)” to move")
                    default: return nil
                    }
                }
            }
            if toolTip != hint { toolTip = hint }
            canvas.editor?.pointerHint.set(hint, from: self)
        }
    }
    private var textLines: (layer: StageLayer, size: CGSize, lines: [CGRect])?
    private struct Gesture {
        var id: UUID
        var start: CGPoint
        var original: StageTransform
        var current: StageTransform
        var mode: Mode
        var dragging = false
        var changed = false
        var sessionID: UUID?
        var rotation = CanvasGeometry.Rotation()
        var minimumRatio: CGFloat?
        var resizeOrigin: StageTransform?
        var group: MultiLayerLayout?
        var toggleOnClick: UUID?
        var isolateOnClick: UUID?
    }
    private struct Marquee {
        let pageID: UUID
        let time: Double
        let start: CGPoint
        let initial: Set<UUID>
        let additive: Bool
        var rect: CGRect?
        var preview: Set<UUID> = []
    }
    private var marquee: Marquee?
    private var gesture: Gesture?
    private var spacePanning = false
    private var panStart: (window: CGPoint, scrollOrigin: CGPoint)?
    private var guidesX: [Double] = [], guidesY: [Double] = []
    private let handles: [CGPoint] = [CGPoint(x: -1, y: -1), CGPoint(x: 0, y: -1), CGPoint(x: 1, y: -1), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1), CGPoint(x: -1, y: 1), CGPoint(x: -1, y: 0)]
    init(canvas: StageCanvas) { self.canvas = canvas; super.init(frame: .zero); setAccessibilityLabel(L("舞台画布", "Canvas")) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private var scale: CGFloat { max(0.0001, min(bounds.width / 2560, bounds.height / 800)) }
    private var origin: CGPoint { CGPoint(x: (bounds.width - 2560 * scale)/2, y: (bounds.height - 800 * scale)/2) }
    private func design(_ p: CGPoint) -> CGPoint {
        return CGPoint(x: (p.x - origin.x)/scale, y: (p.y - origin.y)/scale)
    }
    private func design(_ event: NSEvent) -> CGPoint { design(convert(event.locationInWindow, from: nil)) }
    private func pose(_ layer: StageLayer) -> StageTransform {
        if let g = gesture {
            if let group = g.group, let original = group.poses[layer.id] {
                return group.transformedPose(original, to: g.current)
            }
            if g.id == layer.id { return g.current }
        }
        return layer.pose(at: canvas.frameData.time, includeMotion: false)
    }
    private var selected: StageLayer? { canvas.frameData.page.layers.first { $0.id == canvas.selection && !$0.hidden && !$0.kind.isAudio } }
    private func selectionPose(_ layer: StageLayer) -> StageTransform {
        let raw = pose(layer)
        if let gesture, gesture.group?.ids.contains(layer.id) == true { return raw }
        return layer.imageSelectionPose(raw, size: layer.legacyImageSize(canvas.frameData.image))
    }
    private var activeGroup: MultiLayerLayout? { gesture?.group ?? canvas.editor?.selectionLayout }
    private func groupBox(_ group: MultiLayerLayout) -> StageTransform {
        if let g = gesture, g.group != nil { return g.current }
        return group.box
    }

    /// 命中测试沿用渲染的裁切及拉伸模式；透明像素不截走后方字幕的编辑操作。
    private func containsContent(_ p: CGPoint, layer: StageLayer, pose t: StageTransform) -> Bool {
        let q = CanvasGeometry.local(p, in: t)
        guard abs(q.x) <= t.width/2, abs(q.y) <= t.height/2 else { return false }
        let source = MediaCropGeometry.rect(layer.crop)
        switch layer.kind {
        case .image:
            guard let asset = layer.assetID, let image = canvas.frameData.image(asset) else { return true }
            let full = MediaCropGeometry.fullImageRect(source: source, image: image.size, pose: t, stretch: layer.stretchImage == true)
            guard MediaCropGeometry.displayRect(source: source, full: full).contains(q) else { return false }
            return image.hitTest(CGRect(x: q.x-0.5, y: q.y-0.5, width: 1, height: 1),
                                 withDestinationRect: full, context: nil, hints: nil, flipped: true)
        case .video:
            guard let poster = canvas.frameData.video(layer.id) else { return true }
            let size = CGSize(width: poster.width, height: poster.height)
            let full = MediaCropGeometry.fullImageRect(source: source, image: size, pose: t)
            return MediaCropGeometry.displayRect(source: source, full: full).contains(q)
        case .game:
            let full = StageRenderer.gameArea(size: t.rect.size, crop: layer.crop)
            return MediaCropGeometry.displayRect(source: source, full: full)
                .contains(CGPoint(x: q.x+t.width/2, y: q.y+t.height/2))
        case .text, .visualizer: return true
        case .music, .sound: return false
        }
    }

    // 画布、原生文本子视图和鼠标按下共用命中顺序。热区随屏幕点缩放，和舞台设计点无关。
    private func hit(_ point: CGPoint, modifiers: NSEvent.ModifierFlags) -> Hit? {
        guard canvas.interactive, maskEditor == nil, bounds.contains(point) else { return nil }
        let p = design(point)
        let group = activeGroup
        let toggling = canvas.editor != nil && !modifiers.intersection([.shift, .command]).isEmpty
        func result(_ layer: StageLayer, _ mode: Mode) -> Hit {
            if toggling, mode == .move || mode == .text {
                return Hit(id: layer.id, mode: .move, pointer: .pointingHand, toggling: true)
            }
            return Hit(id: layer.id, mode: mode, pointer: mode.pointer(rotation: pose(layer).rotation))
        }
        func edge(_ q: CGPoint, _ t: StageTransform) -> Bool {
            let dx = t.width/2 - abs(q.x), dy = t.height/2 - abs(q.y)
            let tolerance = min(3.5 / scale, min(t.width, t.height) / 5)
            return min(dx, dy) >= -tolerance && min(dx, dy) <= tolerance
        }
        if let layer = selected, !layer.locked {
            let t = group.map(groupBox) ?? selectionPose(layer), q = CanvasGeometry.local(p, in: t), radius = 8 / scale
            if group == nil, hypot(q.x, q.y + t.height/2 + 24/scale) <= radius { return result(layer, .rotate) }
            func distance(_ h: CGPoint) -> CGFloat { hypot(q.x - h.x*t.width/2, q.y - h.y*t.height/2) }
            let inside = abs(q.x) < t.width/2 && abs(q.y) < t.height/2
            let gripRadius = inside ? min(radius, 0.36 * min(t.width,t.height)) : radius
            if let h = handles.min(by: { distance($0) < distance($1) }), distance(h) <= gripRadius {
                return Hit(id: layer.id, mode: .resize(h), pointer: .resize(direction: h, rotation: t.rotation))
            }
            if let host = textHost, host.input.item.id == layer.id, CanvasGeometry.contains(p, in: t) {
                let inner = host.input.convert(point, from: self)
                return result(layer, !edge(q, t) && host.input.bounds.contains(inner) ? .nativeText : .move)
            }
            if edge(q, t) && !modifiers.contains(.option) && !toggling {
                return Hit(id: layer.id, mode: .move, pointer: .move, groupEdge: group != nil)
            }
        }
        let candidates = canvas.frameData.page.layers.reversed().lazy.filter { layer in
            guard !layer.hidden, !layer.locked, !layer.kind.isAudio else { return false }
            let t = self.pose(layer)
            return (t.opacity > 0 || layer.id == self.canvas.selection || group?.ids.contains(layer.id) == true)
                && self.containsContent(p, layer: layer, pose: t)
        }
        guard let first = candidates.first else { return nil }
        if modifiers.contains(.option) {
            let hits = Array(candidates)
            let current = hits.firstIndex(where: { $0.id == canvas.selection })
                ?? hits.firstIndex(where: { group?.ids.contains($0.id) == true })
            if let i = current, hits.count > 1 {
                // 按住 ⌥ 单击穿透，实际开始拖动时仍移动已选对象。
                return result(hits[(i+1) % hits.count], toggling ? .move : .cycle(hits[i].id))
            }
            return result(first, .move)
        }
        if toggling || group?.ids.contains(first.id) == true { return result(first, .move) }
        if first.kind == .text {
            let t = pose(first), q = CanvasGeometry.local(p, in: t)
            if first.id != canvas.selection || !edge(q, t) {
                let size = t.rect.size
                if textLines?.layer != first || textLines?.size != size {
                    textLines = (first, size, StageTextLayout.lineRects(first, size: size))
                }
                let inner = CGPoint(x: q.x + t.width/2, y: q.y + t.height/2)
                if textLines?.lines.contains(where: { $0.insetBy(dx: -1.5/scale, dy: 0).contains(inner) }) == true {
                    return result(first, .text)
                }
            }
        }
        return result(first, .move)
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let view = super.hitTest(point) else { return nil }
        guard let host = textHost, view === host || view.isDescendant(of: host) else { return view }
        // 原生选字区域不能遮掉边框或八个手柄。拖选开始后 AppKit 自己追踪越界的选区。
        let local = convert(point, from: superview)
        return hit(local, modifiers: [])?.mode == .nativeText ? host.input : self
    }
    private func drawMotionPath(for layer: StageLayer, in c: CGContext) {
        let frames = layer.keyframes.sorted { $0.time < $1.time }
        let points = [CGPoint(x: layer.transform.x, y: layer.transform.y)] + frames.map { CGPoint(x: $0.transform.x, y: $0.transform.y) }
        guard points.count >= 2 else { return }
        let path = NSBezierPath()
        path.move(to: points[0])
        for i in 1..<points.count {
            path.line(to: points[i])
        }
        c.saveGState()
        accent.withAlphaComponent(0.75).setStroke()
        c.setLineWidth(1.5 / scale)
        c.setLineDash(phase: 0, lengths: [6 / scale, 4 / scale])
        path.stroke()
        c.setLineDash(phase: 0, lengths: [])
        let radius = 4.5 / scale
        for frame in frames {
            let p = CGPoint(x: frame.transform.x, y: frame.transform.y)
            let diamond = NSBezierPath()
            diamond.move(to: CGPoint(x: p.x, y: p.y - radius))
            diamond.line(to: CGPoint(x: p.x + radius, y: p.y))
            diamond.line(to: CGPoint(x: p.x, y: p.y + radius))
            diamond.line(to: CGPoint(x: p.x - radius, y: p.y))
            diamond.close()
            NSColor.white.setFill(); diamond.fill()
            accent.setStroke(); diamond.lineWidth = 1.2 / scale; diamond.stroke()
        }
        c.restoreGState()
    }
    override func pointer(at point: CGPoint, modifiers: NSEvent.ModifierFlags) -> StudioPointer? {
        if spacePanning { return panStart == nil ? .openHand : .closedHand }
        return hit(point, modifiers: modifiers)?.pointer
    }
    override func hoverChanged(at point: CGPoint?, modifiers: NSEvent.ModifierFlags) -> StudioPointer? {
        hovered = point.flatMap { hit($0, modifiers: modifiers) }
        return hovered?.pointer
    }
    func prepareForUpdate(_ next: StageCanvas) {
        if next.frameData.page.id != canvas.frameData.page.id || !next.interactive {
            textLines = nil; hovered = nil
            if marquee != nil { clearGesture(); endPointerDrag(with: nil) }
            finishGesture()
        } else if let box = marquee, !isCurrent(box) {
            clearGesture(); endPointerDrag(with: nil)
        } else if let g = gesture, !isCurrent(g) || !next.frameData.page.layers.contains(where: { $0.id == g.id && !$0.hidden && !$0.locked }) {
            discardGesture(); endPointerDrag(with: nil)
        }
    }
    private func isCurrent(_ g: Gesture) -> Bool {
        guard let editor = canvas.editor else { return true }
        guard editor.player == nil, editor.pageID == canvas.frameData.page.id, editor.layerID == g.id,
              let layer = editor.layer, !layer.locked, !layer.hidden else { return false }
        if let group = g.group {
            guard !editor.editingGame, editor.playhead == group.time, editor.selectedLayerIDs == group.ids else { return false }
            if !g.changed { return editor.page.layers.filter { group.ids.contains($0.id) } == group.layers }
        } else if editor.hasMultipleLayers { return false }
        if g.changed { return g.sessionID != nil && editor.activeGestureID == g.sessionID }
        return layer.pose(at: editor.playhead, includeMotion: false) == g.original
    }
    private func isCurrent(_ box: Marquee) -> Bool {
        guard let editor = canvas.editor else { return false }
        return canvas.interactive && editor.player == nil && !editor.editingGame && editor.pageID == box.pageID
            && editor.playhead == box.time && editor.selectedLayerIDs == box.initial
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        var frame = canvas.frameData
        if let editor = canvas.editor { frame.page = editor.project.resolvedPage(frame.page) }
        if let id = textHost?.input.item.id ?? maskID, let index = frame.page.layers.firstIndex(where: { $0.id == id }) {
            frame.page.layers[index].hidden = true
        }
        StageRenderer.draw(frame, in: c, size: bounds.size)
        if maskEditor != nil { return }
        guard canvas.interactive else { return }
        c.saveGState(); c.translateBy(x: origin.x, y: origin.y); c.scaleBy(x: scale, y: scale)
        accent.withAlphaComponent(0.65).setStroke(); c.setLineWidth(1 / scale)
        c.setLineDash(phase: 0, lengths: [4 / scale, 3 / scale])
        for x in guidesX { c.move(to: CGPoint(x: x, y: 0)); c.addLine(to: CGPoint(x: x, y: 800)) }
        for y in guidesY { c.move(to: CGPoint(x: 0, y: y)); c.addLine(to: CGPoint(x: 2560, y: y)) }
        c.strokePath(); c.setLineDash(phase: 0, lengths: [])
        let group = activeGroup
        func outline(_ layer: StageLayer, primary: Bool = false) {
            let t = selectionPose(layer)
            c.saveGState()
            c.translateBy(x: t.x, y: t.y); c.rotate(by: t.rotation * .pi / 180)
            let rect = CGRect(x: -t.width/2, y: -t.height/2, width: t.width, height: t.height)
            NSColor.white.withAlphaComponent(0.7).setStroke()
            c.setLineWidth(2.5/scale); c.stroke(rect)
            accent.withAlphaComponent(0.85).setStroke()
            c.setLineWidth((primary ? 1.8 : 1)/scale); c.stroke(rect)
            c.restoreGState()
        }
        if let box = marquee, let rect = box.rect {
            for layer in frame.page.layers where box.preview.contains(layer.id) { outline(layer) }
            accent.withAlphaComponent(0.11).setFill()
            c.fill(rect)
            accent.setStroke()
            c.stroke(rect)
            c.restoreGState()
            return
        }
        if let hovered, gesture == nil, hovered.id != canvas.selection, group?.ids.contains(hovered.id) != true,
           let layer = frame.page.layers.first(where: { $0.id == hovered.id && $0.canJoinLayerSelection }) {
            outline(layer)
        }
        if let group {
            for layer in frame.page.layers where group.ids.contains(layer.id) {
                outline(layer, primary: layer.id == canvas.selection)
            }
        }
        if let layer = selected {
            if group == nil, layer.keyframes.count >= 2, !layer.kind.isAudio {
                drawMotionPath(for: layer, in: c)
            }
            let t = group.map(groupBox) ?? selectionPose(layer)
            c.translateBy(x: t.x, y: t.y); c.rotate(by: t.rotation * .pi / 180)
            accent.withAlphaComponent(layer.locked ? 0.45 : 0.9).setStroke()
            if layer.locked || group != nil { c.setLineDash(phase: 0, lengths: [5 / scale, 4 / scale]) }
            c.stroke(CGRect(x: -t.width/2, y: -t.height/2, width: t.width, height: t.height))
            c.setLineDash(phase: 0, lengths: [])
            if layer.locked {
                let font = NSFont.systemFont(ofSize: 12 / scale, weight: .medium)
                (L("已锁定", "Locked") as NSString).draw(at: CGPoint(x: -t.width/2 + 6/scale, y: -t.height/2 + 6/scale), withAttributes: [.font: font, .foregroundColor: accent])
            } else {
                if group == nil {
                    c.move(to: CGPoint(x: 0, y: -t.height/2)); c.addLine(to: CGPoint(x: 0, y: -t.height/2 - 24/scale)); c.strokePath()
                }
                let active = gesture?.mode ?? (hovered?.id == layer.id ? hovered?.mode : nil)
                for h in handles {
                    let hot = active == .resize(h)
                    let radius = min((hot ? 4.5 : 3.5)/scale, max(1.25/scale, min(t.width,t.height)*0.18))
                    let r = CGRect(x: h.x*t.width/2 - radius, y: h.y*t.height/2 - radius, width: 2*radius, height: 2*radius)
                    (hot ? accent : NSColor.white).setFill()
                    (hot ? NSColor.white : accent).setStroke()
                    c.fill(r); c.stroke(r)
                }
                if group == nil {
                    let hot = active == .rotate
                    let radius = (hot ? 5.5 : 4) / scale
                    let r = CGRect(x: -radius, y: -t.height/2 - 24/scale - radius, width: 2*radius, height: 2*radius)
                    (hot ? accent : NSColor.white).setFill()
                    (hot ? NSColor.white : accent).setStroke()
                    c.fillEllipse(in: r); c.strokeEllipse(in: r)
                }
            }
        }
        c.restoreGState()
    }
    override func mouseDown(with event: NSEvent) {
        guard canvas.interactive, maskEditor == nil else { return }
        if spacePanning, let scroll = enclosingScrollView {
            panStart = (event.locationInWindow, scroll.contentView.bounds.origin)
            beginPointerDrag(.closedHand)
            return
        }
        if gesture != nil || marquee != nil { finishGesture() }
        let local = convert(event.locationInWindow, from: nil)
        if event.clickCount == 1, let editor = canvas.editor, let layer = selected, layer.keyframes.count >= 2, !layer.kind.isAudio {
            let p = design(local)
            let radius = 8 / scale
            if let hitFrame = layer.keyframes.first(where: { hypot($0.transform.x - p.x, $0.transform.y - p.y) <= radius }),
               abs((layer.start + hitFrame.time) - editor.playhead) > 0.015 {
                editor.playhead = layer.start + hitFrame.time
                return
            }
        }
        if event.clickCount == 2, let editor = canvas.editor, let layer = selected, layer.keyframes.count >= 2, MotionPathSheet.canEdit(layer), !layer.locked {
            let p = design(local)
            let radius = 9 / scale
            if layer.keyframes.contains(where: { hypot($0.transform.x - p.x, $0.transform.y - p.y) <= radius }) {
                ProductionTool.motionPath.perform(in: editor)
                return
            }
        }
        let target = hit(local, modifiers: event.modifierFlags)
        if target?.mode == .nativeText { return }
        // 只有实际离开文字编辑区域的点击才结束原生输入法会话。
        if canvas.editor?.inlineText != nil { canvas.editor?.finishInlineText() }
        window?.makeFirstResponder(self)
        let p = design(local)
        guard let target else {
            hovered = nil
            guard let editor = canvas.editor else { canvas.select(nil); needsDisplay = true; return }
            marquee = Marquee(pageID: editor.pageID, time: editor.playhead, start: p,
                               initial: editor.selectedLayerIDs, additive: !event.modifierFlags.intersection([.shift, .command]).isEmpty)
            beginPointerDrag(.crosshair)
            return
        }
        let dragID: UUID
        if case let .cycle(current) = target.mode { dragID = current }
        else { dragID = target.id }
        guard let layer = canvas.frameData.page.layers.first(where: { $0.id == dragID && !$0.hidden && !$0.locked }) else { return }
        let alreadySelected = canvas.editor?.selectedLayerIDs.contains(layer.id) ?? (canvas.selection == layer.id)
        if target.toggling && !alreadySelected { canvas.editor?.toggleLayerSelection(layer.id) }
        else if !alreadySelected { canvas.select(layer.id) }
        if !target.toggling, !target.groupEdge, event.clickCount == 2, !event.modifierFlags.contains(.option),
           target.mode == .move || target.mode == .text {
            if layer.kind == .text { editText(layer.id, at: p) }
            else { canvas.edit(layer.id) }
            return
        }
        let group = activeGroup
        let t = group?.box ?? pose(layer)
        let id = group == nil ? layer.id : (canvas.editor?.layerID ?? layer.id)
        hovered = target
        gesture = Gesture(id: id, start: p, original: t, current: t, mode: target.mode, group: group)
        if group == nil, case .resize = target.mode, layer.kind == .image, layer.stretchImage != true {
            gesture?.resizeOrigin = layer.imageSelectionPose(t, size: layer.legacyImageSize(canvas.frameData.image))
        }
        if target.toggling && alreadySelected {
            // ⇧ 按下后也可能开始限制方向的移动。等松手才决定是否从选区移除。
            gesture?.toggleOnClick = layer.id
        } else if !target.toggling, !target.groupEdge, group != nil, target.mode == .move {
            gesture?.isolateOnClick = layer.id
        }
        beginPointerDrag(target.pointer)
        needsDisplay = true
    }
    private func editText(_ id: UUID, at point: CGPoint) {
        if let editor = canvas.editor { editor.editText(id, point: point) }
        else { canvas.edit(id) }
    }
    private func updateMarquee(_ event: NSEvent) {
        guard var box = marquee, let editor = canvas.editor, isCurrent(box) else {
            clearGesture(); endPointerDrag(with: event); return
        }
        let p = design(event)
        let dx = p.x - box.start.x, dy = p.y - box.start.y
        guard box.rect != nil || hypot(dx, dy) * scale >= 3 else { return }
        let rect = CGRect(x: box.start.x, y: box.start.y, width: dx, height: dy).standardized
        var ids = Set<UUID>()
        for item in editor.page.layers where item.canJoinLayerSelection {
            let t = item.imageSelectionPose(item.pose(at: box.time, includeMotion: false),
                                            size: item.legacyImageSize(canvas.frameData.image))
            if t.opacity > 0 && MultiLayerLayout.intersects(rect, pose: t) { ids.insert(item.id) }
        }
        if box.additive {
            let eligible = editor.page.layers.filter(\.canJoinLayerSelection).map(\.id)
            ids.formUnion(box.initial.intersection(eligible))
        }
        box.rect = rect
        box.preview = ids
        marquee = box
        editor.pointerHint.set(L("框选 \(ids.count) 个对象    ·    Esc 取消", "Selecting \(ids.count) objects    ·    Esc to cancel"), from: self)
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        if let pan = panStart, let scroll = enclosingScrollView {
            let dx = event.locationInWindow.x - pan.window.x
            let dy = event.locationInWindow.y - pan.window.y
            let doc = scroll.documentView?.bounds.size ?? .zero
            let vis = scroll.contentView.bounds.size
            let nx = max(0, min(max(0, doc.width - vis.width), pan.scrollOrigin.x - dx))
            let ny = max(0, min(max(0, doc.height - vis.height), pan.scrollOrigin.y + (scroll.documentView?.isFlipped == true ? dy : -dy)))
            scroll.contentView.scroll(to: CGPoint(x: nx, y: ny))
            scroll.reflectScrolledClipView(scroll.contentView)
            return
        }
        if marquee != nil { updateMarquee(event); return }
        guard canvas.interactive, var g = gesture else { return }
        guard isCurrent(g) else { discardGesture(); endPointerDrag(with: event); return }
        let p = design(event), d = CGPoint(x: p.x - g.start.x, y: p.y - g.start.y)
        if !g.dragging {
            let minimum: CGFloat
            switch g.mode {
            case .resize, .rotate: minimum = 1
            default: minimum = 3
            }
            guard hypot(d.x, d.y)*scale >= minimum else { return }
            g.dragging = true
            switch g.mode {
            case .move, .cycle, .text: beginPointerDrag(.closedHand)
            default: break
            }
        }
        let shift = event.modifierFlags.contains(.shift)
        var t = g.original
        guidesX = []; guidesY = []
        switch g.mode {
        case .move, .text, .cycle:
            let horizontal = !shift || abs(d.x) >= abs(d.y)
            let vertical = !shift || abs(d.y) > abs(d.x)
            if horizontal { t.x += d.x }
            if vertical { t.y += d.y }
            if !event.modifierFlags.contains(.option) {
                let neighbors = canvas.frameData.page.layers.filter {
                    $0.id != g.id && g.group?.ids.contains($0.id) != true && !$0.hidden && !$0.kind.isAudio
                }
                    .map { selectionPose($0) }.filter { $0.opacity > 0 }
                var visible = t
                if g.group == nil, let item = selected {
                    visible = item.imageSelectionPose(t, size: item.legacyImageSize(canvas.frameData.image))
                }
                let snapped = CanvasGeometry.snap(visible, neighbors: neighbors, tolerance: 5/scale)
                if horizontal { t.x = snapped.0.x; guidesX = snapped.1 }
                if vertical { t.y = snapped.0.y; guidesY = snapped.2 }
            }
        case let .resize(handle):
            if let group = g.group {
                t = group.resized(handle: handle, delta: d, proportional: shift)
                break
            }
            t = CanvasGeometry.resize(g.resizeOrigin ?? t, handle: handle, delta: d, proportional: shift)
            if let layer = selected, layer.id == g.id, layer.kind == .text {
                t = CanvasGeometry.fitText(layer, from: g.original, proposed: t, handle: handle,
                                           proportional: shift, minimumRatio: &g.minimumRatio)
            }
        case .rotate:
            t.rotation += g.rotation.offset(from: g.start, to: p, center: CGPoint(x: t.x, y: t.y))
            if shift { t.rotation = (t.rotation / 15).rounded() * 15 }
        case .nativeText: return
        }
        gesture = g
        if t != g.current && (g.group != nil || t.valid) {
            if let group = g.group {
                guard canvas.editor?.transformSelectedLayers(group, to: t, final: false) == true else { return }
            } else if g.resizeOrigin != nil, let editor = canvas.editor {
                editor.changePose(g.id, pose: t, final: false, sizingImage: true)
            } else {
                canvas.transform(g.id, t, false)
            }
            gesture?.changed = true
            gesture?.current = t
            gesture?.sessionID = canvas.editor?.activeGestureID
            let hint: String
            switch g.mode {
            case .rotate: hint = String(format: L("旋转  %.1f°", "Rotation  %.1f°"), t.rotation)
            case .resize: hint = String(format: L("宽  %.1f    高  %.1f", "W  %.1f    H  %.1f"), t.width, t.height)
            default: hint = String(format: L("中心  X  %.1f    Y  %.1f", "Center  X  %.1f    Y  %.1f"), t.x, t.y)
            }
            canvas.editor?.pointerHint.set(hint + L("    ·    Esc 取消", "    ·    Esc to cancel"), from: self)
        }
        needsDisplay = true
    }
    private func clearGesture() {
        gesture = nil; marquee = nil; guidesX = []; guidesY = []; hovered = nil
        canvas.editor?.pointerHint.set(nil, from: self)
        needsDisplay = true
    }
    func finishGesture(with event: NSEvent? = nil) {
        if marquee != nil {
            if let event { updateMarquee(event) }
            guard let box = marquee else { return }
            clearGesture()
            if event != nil, isCurrent(box), let editor = canvas.editor {
                if box.rect != nil {
                    editor.selectLayers(box.preview, primary: box.additive ? editor.layerID : nil)
                } else if !box.additive { canvas.select(nil) }
            }
            endPointerDrag(with: event)
            return
        }
        guard let g = gesture else { return }
        guard isCurrent(g) else { discardGesture(); endPointerDrag(with: event); return }
        clearGesture()
        if g.changed {
            if let group = g.group { canvas.editor?.transformSelectedLayers(group, to: g.current, final: true) }
            else { canvas.transform(g.id, g.current, true) }
        } else if !g.dragging, let event, canvas.interactive {
            let p = design(event)
            if hypot(p.x-g.start.x, p.y-g.start.y)*scale < 3 {
                if let id = g.toggleOnClick { canvas.editor?.toggleLayerSelection(id) }
                else if let id = g.isolateOnClick { canvas.select(id) }
                switch g.mode {
                case .text: editText(g.id, at: g.start)
                case .cycle:
                    if let target = hit(convert(event.locationInWindow, from: nil), modifiers: [.option]) {
                        canvas.select(target.id)
                    }
                default: break
                }
            }
        }
        endPointerDrag(with: event)
    }
    private func discardGesture() {
        if marquee != nil { clearGesture(); return }
        guard let g = gesture else { return }
        clearGesture()
        if g.changed {
            if let editor = canvas.editor { if let id = g.sessionID { editor.cancelCanvasGesture(id) } }
            else { canvas.transform(g.id, g.original, true) }
        }
    }
    override func pointerInteractionCancelled() { discardGesture() }
    override func cancelOperation(_ sender: Any?) {
        if gesture != nil || marquee != nil { discardGesture(); endPointerDrag(with: nil) }
        else { canvas.select(nil) }
    }
    override func selectAll(_ sender: Any?) {
        guard canvas.interactive, gesture == nil, marquee == nil, let editor = canvas.editor,
              editor.inlineText == nil, editor.activeCrop == nil else { return }
        editor.selectAllLayers()
    }
    override func mouseUp(with event: NSEvent) {
        if panStart != nil {
            panStart = nil
            endPointerDrag(with: event)
            refreshPointer()
            return
        }
        finishGesture(with: event)
    }
    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.option), let editor = canvas.editor, abs(event.scrollingDeltaY) > 0.01 {
            let step = event.scrollingDeltaY > 0 ? 0.08 : -0.08
            editor.zoom = StageViewport.zoomLevel(editor.zoom + step)
            return
        }
        super.scrollWheel(with: event)
    }
    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 && spacePanning {
            spacePanning = false
            panStart = nil
            refreshPointer()
            return
        }
        super.keyUp(with: event)
    }
    override func keyDown(with event: NSEvent) {
        guard canvas.interactive else { super.keyDown(with: event); return }
        if event.keyCode == 49, canvas.editor?.inlineText == nil, canvas.editor?.activeCrop == nil, gesture == nil, marquee == nil {
            if !spacePanning { spacePanning = true; refreshPointer() }
            return
        }
        if event.keyCode == 53 { cancelOperation(self); return }
        guard gesture == nil, marquee == nil else { return }
        if event.keyCode == 48 {
            let items = canvas.frameData.page.layers.reversed().filter { !$0.hidden && !$0.locked && !$0.kind.isAudio }
            if !items.isEmpty {
                let back = event.modifierFlags.contains(.shift)
                let index = items.firstIndex { $0.id == canvas.selection } ?? (back ? 0 : -1)
                canvas.select(items[(index + (back ? -1 : 1) + items.count) % items.count].id)
            }
            return
        }
        let amount = event.modifierFlags.contains(.shift) ? 10.0 : 1.0
        if let editor = canvas.editor, editor.hasMultipleLayers {
            switch event.keyCode {
            case 51, 117: editor.removeSelectedLayers()
            case 123: editor.moveSelectedLayers(dx: -amount, dy: 0)
            case 124: editor.moveSelectedLayers(dx: amount, dy: 0)
            case 125: editor.moveSelectedLayers(dx: 0, dy: amount)
            case 126: editor.moveSelectedLayers(dx: 0, dy: -amount)
            default: super.keyDown(with: event)
            }
            return
        }
        guard let layer = selected, !layer.locked else { super.keyDown(with: event); return }
        if event.keyCode == 51 || event.keyCode == 117 { canvas.remove(layer.id); return }
        var t = pose(layer)
        switch event.keyCode {
        case 123: t.x -= amount
        case 124: t.x += amount
        case 125: t.y += amount
        case 126: t.y -= amount
        case 36, 76: canvas.edit(layer.id); return
        default:
            if layer.kind == .text, let editor = canvas.editor,
               event.modifierFlags.intersection([.command, .control, .function]).isEmpty,
               let chars = event.characters, !chars.isEmpty, chars.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
                stagedEvent = event
                editor.editText(layer.id, selectAll: true)
                return
            }
            super.keyDown(with: event); return
        }
        canvas.transform(layer.id, t, true)
    }
}
