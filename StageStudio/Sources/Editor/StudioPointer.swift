import AppKit
import SwiftUI

/// 状态栏单独观察操作提示。鼠标移动不发布文稿变更，也不会重新布局整个编辑器。
final class StudioPointerHint: ObservableObject {
    @Published private(set) var text: String?
    private weak var source: NSView?
    private var pending: String?
    private var scheduled = false

    func set(_ value: String?, from view: NSView) {
        if value == nil && source !== view { return }
        source = value == nil ? nil : view
        pending = value
        guard !scheduled, text != pending else { return }
        scheduled = true
        // updateNSView 也可在视口缩放、切换图层时重新命中，等当前布局完成后再发布。
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduled = false
            let value = self.source == nil ? nil : self.pending
            if self.text != value { self.text = value }
        }
    }
}
struct StudioStatusHint: View {
    @ObservedObject var hint: StudioPointerHint
    let fallback: String
    var body: some View {
        Text(hint.text ?? fallback)
            .foregroundStyle(hint.text == nil ? StudioStyle.muted : StudioStyle.accent)
            .lineLimit(1).truncationMode(.middle).help(hint.text ?? fallback)
    }
}

/// 编辑器统一使用屏幕点。斜向箭头以屏幕左上为原点，跟随对象的实际旋转。
enum StudioPointer: CaseIterable, Equatable {
    case arrow, text, openHand, closedHand, pointingHand, crosshair, forbidden
    case move, rotate, resizeHorizontal, resizeVertical, resizeNWSE, resizeNESW, pencil, scrub

    static func resize(direction: CGPoint, rotation: Double = 0) -> StudioPointer {
        guard direction.x.isFinite, direction.y.isFinite, rotation.isFinite,
              direction != .zero else { return .arrow }
        let x = direction.x, y = direction.y
        let angle = atan2(y, x) + rotation.truncatingRemainder(dividingBy: 360) * .pi / 180
        let sector = Int((angle * 4 / .pi).rounded())
        return [.resizeHorizontal, .resizeNWSE, .resizeVertical, .resizeNESW][(sector % 4 + 4) % 4]
    }

    var cursor: NSCursor {
        switch self {
        case .arrow: return .arrow
        case .text: return .iBeam
        case .openHand: return .openHand
        case .closedHand: return .closedHand
        case .pointingHand: return .pointingHand
        case .crosshair: return .crosshair
        case .forbidden: return .operationNotAllowed
        default: return Self.artwork[self] ?? .arrow
        }
    }

    /// 旧版 SDK 没有公开的斜向缩放、平移和旋转光标。用矢量路径保持 Retina 清晰度。
    private static let artwork: [StudioPointer:NSCursor] = {
        let types: [StudioPointer] = [.move,.rotate,.resizeHorizontal,.resizeVertical,.resizeNWSE,.resizeNESW,.pencil,.scrub]
        return Dictionary(uniqueKeysWithValues: types.map { type in
            let image = NSImage(size: NSSize(width: 28, height: 28), flipped: true) { _ in
                let path = NSBezierPath()
                path.lineJoinStyle = .round; path.lineCapStyle = .round
                func line(_ x: Double, _ y: Double, _ u: Double, _ v: Double) {
                    path.move(to: NSPoint(x:x,y:y)); path.line(to: NSPoint(x:u,y:v))
                }
                func doubleArrow(_ x:Double, _ y:Double, _ length:Double, head:Double = 4) {
                    let size = hypot(x,y), dx = x/size, dy = y/size
                    line(14-dx*length,14-dy*length,14+dx*length,14+dy*length)
                    for sign in [-1.0,1.0] {
                        let tx=14+dx*length*sign, ty=14+dy*length*sign
                        for side in [-1.0,1.0] {
                            line(tx,ty,tx-dx*sign*head+dy*side*head*0.84,ty-dy*sign*head-dx*side*head*0.84)
                        }
                    }
                }
                switch type {
                case .resizeHorizontal: doubleArrow(1,0,10)
                case .resizeVertical: doubleArrow(0,1,10)
                case .resizeNWSE: doubleArrow(1,1,11.5)
                case .resizeNESW: doubleArrow(1,-1,11.5)
                case .move: doubleArrow(1,0,11,head:3.4); doubleArrow(0,1,11,head:3.4)
                case .scrub:
                    doubleArrow(1,0,10,head:3.2); line(14,5,14,23)
                case .rotate:
                    path.move(to: .init(x:20,y:20))
                    path.curve(to: .init(x:5,y:14), controlPoint1: .init(x:14,y:26), controlPoint2: .init(x:5,y:22))
                    path.curve(to: .init(x:22,y:10), controlPoint1: .init(x:5,y:4), controlPoint2: .init(x:17,y:2))
                    line(22,10,21,4); line(22,10,16,10)
                case .pencil:
                    path.move(to: .init(x:4,y:24))
                    for point in [CGPoint(x:5.5,y:18.5),.init(x:19,y:5),.init(x:23,y:9),.init(x:9.5,y:22.5)] { path.line(to:point) }
                    path.close(); line(16.5,7.5,20.5,11.5); line(6,18,10,22)
                default: return false
                }
                NSColor.white.setStroke(); path.lineWidth = 4.1; path.stroke()
                NSColor.black.setStroke(); path.lineWidth = 2.0; path.stroke()
                return true
            }
            let center = NSPoint(x:14,y:14)
            return (type, NSCursor(image:image,hotSpot:type == .pencil ? NSPoint(x:4,y:24) : center))
        })
    }()
}

/// 每个区域只决定自己负责的操作。切换视图、失焦或结束拖动时不操作全局光标栈。
class PointerTrackingView: NSView {
    private var area: NSTrackingArea?
    private var inside = false
    private var held: StudioPointer?
    private(set) var displayedPointer: StudioPointer?
    private static weak var owner: PointerTrackingView?
    private static weak var region: PointerTrackingView?
    private static weak var draggingView: PointerTrackingView?
    private static var flagsMonitor: Any?

    func pointer(at point: CGPoint, modifiers: NSEvent.ModifierFlags) -> StudioPointer? { nil }
    /// 同一鼠标位置的高亮、提示和指针共用一次命中，尤其避免重复采样透明图片。
    func hoverChanged(at point: CGPoint?, modifiers: NSEvent.ModifierFlags) -> StudioPointer? {
        point.flatMap { pointer(at: $0, modifiers: modifiers) }
    }
    func pointerInteractionCancelled() {}

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if area == nil {
            let a = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow,.inVisibleRect,
                .cursorUpdate,.mouseEnteredAndExited,.mouseMoved], owner: self)
            addTrackingArea(a); area = a
        }
        refreshPointer()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        window.acceptsMouseMovedEvents = true
        let center = NotificationCenter.default
        center.addObserver(self,selector:#selector(resignPointer),name:NSWindow.didResignKeyNotification,object:window)
        center.addObserver(self,selector:#selector(becomeKey),name:NSWindow.didBecomeKeyNotification,object:window)
        if Self.flagsMonitor == nil {
            Self.flagsMonitor = NSEvent.addLocalMonitorForEvents(matching:.flagsChanged) { event in
                if let active = PointerTrackingView.region, active.window === (event.window ?? NSApp.keyWindow) {
                    active.refreshPointer(modifiers:event.modifierFlags)
                }
                return event
            }
        }
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let old = window, newWindow !== old {
            let center = NotificationCenter.default
            center.removeObserver(self,name:NSWindow.didResignKeyNotification,object:old)
            center.removeObserver(self,name:NSWindow.didBecomeKeyNotification,object:old)
            resignPointer()
        }
        super.viewWillMove(toWindow:newWindow)
    }
    @objc private func becomeKey() { refreshPointer() }
    @objc private func resignPointer() {
        if held != nil || inside { pointerInteractionCancelled() }
        held = nil
        if Self.draggingView === self { Self.draggingView = nil }
        leave()
    }

    func beginPointerDrag(_ pointer: StudioPointer) {
        held = pointer
        if window?.isKeyWindow == true { Self.draggingView = self }
        apply(pointer)
    }
    func endPointerDrag(with event: NSEvent?) {
        held = nil
        if Self.draggingView === self { Self.draggingView = nil }
        if let event { track(event) } else { refreshPointer() }
    }
    func refreshPointer() { refreshPointer(modifiers:NSEvent.modifierFlags) }
    private func refreshPointer(modifiers: NSEvent.ModifierFlags) {
        guard let window, window.isKeyWindow, window.isVisible, !isHiddenOrHasHiddenAncestor else {
            if held == nil && (inside || displayedPointer != nil) { leave() }
            return
        }
        let location = window.mouseLocationOutsideOfEventStream
        updatePointer(at:convert(location,from:nil),modifiers:modifiers)
    }
    private func track(_ event:NSEvent) {
        updatePointer(at:convert(event.locationInWindow,from:nil),modifiers:event.modifierFlags)
    }
    func updatePointer(at point:CGPoint,modifiers:NSEvent.ModifierFlags) {
        if let other = Self.draggingView, other !== self { return }
        if let held { apply(held); return }
        guard visibleRect.contains(point), !isHiddenOrHasHiddenAncestor else { leave(); return }
        inside = true
        // 即使按下 ⌥ 后暂时没有命中对象，原地松开修饰键仍要重新判定所在区域。
        if window?.isKeyWindow == true { Self.region = self }
        apply(hoverChanged(at:point,modifiers:modifiers))
    }
    private func apply(_ pointer:StudioPointer?) {
        let previous = displayedPointer
        displayedPointer = pointer
        if let pointer, window?.isKeyWindow == true {
            Self.owner = self
            if NSCursor.current !== pointer.cursor { pointer.cursor.set() }
        } else if Self.owner === self {
            Self.owner = nil
            if let previous, NSCursor.current === previous.cursor { NSCursor.arrow.set() }
        }
    }
    private func leave() {
        if Self.region === self { Self.region = nil }
        if inside { inside = false; _ = hoverChanged(at:nil,modifiers:[]) }
        apply(nil)
    }
    override func mouseEntered(with event:NSEvent) { track(event) }
    override func mouseMoved(with event:NSEvent) { track(event) }
    override func cursorUpdate(with event:NSEvent) { track(event) }
    override func mouseExited(with event:NSEvent) {
        if let held { apply(held) } else { leave() }
    }
}

/// 只观察鼠标的透明背景。点击、拖放、滚动和辅助功能继续归原来的 SwiftUI 控件。
final class StudioPointerSurface: PointerTrackingView {
    var resolve: (CGPoint,CGSize) -> StudioPointer? = { _,_ in nil }
    private var drag: StudioPointer?
    func setDragPointer(_ pointer: StudioPointer?) {
        guard pointer != drag else { return }
        drag = pointer
        if let pointer { beginPointerDrag(pointer) }
        else { endPointerDrag(with: nil) }
    }
    override func pointerInteractionCancelled() { drag = nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
    override func pointer(at point:CGPoint,modifiers:NSEvent.ModifierFlags) -> StudioPointer? {
        resolve(point,bounds.size)
    }
}
private struct StudioPointerOverlay: NSViewRepresentable {
    @Environment(\.isEnabled) var enabled
    let drag: StudioPointer?
    let resolve: (CGPoint,CGSize) -> StudioPointer?
    func makeNSView(context:Context) -> StudioPointerSurface {
        let surface = StudioPointerSurface(frame:.zero)
        surface.setAccessibilityElement(false)
        return surface
    }
    func updateNSView(_ view:StudioPointerSurface,context:Context) {
        if enabled { view.resolve = resolve } else { view.resolve = { _,_ in nil } }
        view.setDragPointer(enabled ? drag : nil)
        view.refreshPointer()
    }
}
extension View {
    func studioPointer(_ value:StudioPointer, dragging: Bool = false) -> some View {
        studioPointer(drag: dragging ? value : nil) { _,_ in value }
    }
    func studioPointer(drag: StudioPointer? = nil, _ resolve:@escaping (CGPoint,CGSize) -> StudioPointer?) -> some View {
        background(StudioPointerOverlay(drag:drag, resolve:resolve).allowsHitTesting(false).accessibilityHidden(true))
    }
}
