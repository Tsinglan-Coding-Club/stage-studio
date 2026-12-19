import AppKit

extension TransitionEasing {
    func sample(_ progress: Double) -> CGFloat {
        let t = min(1, max(0, progress))
        switch self {
        case .linear: return t
        case .easeIn: return t * t
        case .easeOut: return t * (2 - t)
        case .easeInOut: return t * t * (3 - 2 * t)
        }
    }
}

private extension TransitionDirection {
    // 方向表示运动方向。向左即新画面从右侧进入，旧画面从左侧离场。
    func travel(in rect: CGRect) -> CGVector {
        switch self {
        case .left: return CGVector(dx: -rect.width, dy: 0)
        case .right: return CGVector(dx: rect.width, dy: 0)
        case .up: return CGVector(dx: 0, dy: -rect.height)
        case .down: return CGVector(dx: 0, dy: rect.height)
        }
    }
}

extension StageRenderer {
    /// 在已裁到舞台的设计坐标中合成。每帧至多绘制一次新页，包括所有动态媒体和游戏图层。
    static func drawTransition(_ page: StagePage, from snapshot: NSImage, progress: Double,
                               in c: CGContext, current: () -> Void) {
        let p = (page.transitionEasing ?? .linear).sample(progress)
        let direction = page.transitionDirection ?? .left
        let stage = nativeRect
        func previous(_ alpha: CGFloat = 1, at rect: CGRect = nativeRect) {
            snapshot.draw(in: rect, from: .zero, operation: .sourceOver, fraction: alpha,
                          respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
        }
        guard p > 0 else { previous(); return }
        guard p < 1 else { current(); return }

        switch page.transition {
        case .cut:
            current()
        case .dissolve, .magicMove:
            // 旧页已含黑底。不透明时反向叠放，避免每帧分配整张临时位图。
            if color(page.background).alphaComponent == 1 {
                current()
                previous(1 - p)
            } else {
                // 兼容透明底色的旧版叠化，后半程同时淡出透过新页的旧画面，避免结束时突跳。
                let fade = max(0, 2 * p - 1)
                previous(1 - fade * fade * (3 - 2 * fade))
                c.setAlpha(p)
                c.beginTransparencyLayer(in: stage, auxiliaryInfo: nil)
                current()
                c.endTransparencyLayer()
            }
        case .dip:
            if p < 0.5 {
                previous(1 - 2 * p)
            } else if p > 0.5 {
                current()
                c.setFillColor(NSColor.black.withAlphaComponent(2 * (1 - p)).cgColor)
                c.fill(stage)
            }
        case .push, .cover, .reveal:
            let travel = direction.travel(in: stage)
            // 接缝对齐同一设备像素，避免两个半透明抗锯齿边缘叠出暗线。
            let origin = CGPoint(x: travel.dx < 0 ? stage.width : 0, y: travel.dy < 0 ? stage.height : 0)
            let edge = c.convertToDeviceSpace(CGPoint(x: origin.x + travel.dx * p, y: origin.y + travel.dy * p))
            let snapped = c.convertToUserSpace(CGPoint(x: edge.x.rounded(), y: edge.y.rounded()))
            let dx = travel.dx == 0 ? 0 : snapped.x - origin.x
            let dy = travel.dy == 0 ? 0 : snapped.y - origin.y
            let outgoing = stage.offsetBy(dx: dx, dy: dy)
            if page.transition == .reveal {
                current()
                previous(at: outgoing)
            } else {
                if page.transition == .cover {
                    c.saveGState()
                    c.clip(to: outgoing)
                    previous()
                    c.restoreGState()
                } else {
                    previous(at: outgoing)
                }
                c.translateBy(x: dx - travel.dx, y: dy - travel.dy)
                // 超出新页画幅的图层不能提前进入旧页。
                c.clip(to: stage)
                current()
            }
        case .curtain:
            current()
            let offset = p * stage.midX
            for side: CGFloat in [-1, 1] {
                let pane = CGRect(x: side < 0 ? 0 : stage.midX, y: 0, width: stage.midX, height: stage.height)
                c.saveGState()
                c.clip(to: pane.offsetBy(dx: side * offset, dy: 0))
                previous(at: stage.offsetBy(dx: side * offset, dy: 0))
                c.restoreGState()
            }
        case .zoom:
            // 缩放区域反向叠化，外侧补齐旧页边缘，不需要为新页分配全尺寸透明群组。
            let scale = 0.94 + 0.06 * p
            let target = stage.insetBy(dx: stage.midX * (1 - scale), dy: stage.midY * (1 - scale))
            c.saveGState()
            c.clip(to: target)
            c.translateBy(x: target.minX, y: target.minY)
            c.scaleBy(x: scale, y: scale)
            current()
            c.restoreGState()
            previous(1 - p)
            c.beginPath()
            c.addRect(stage)
            c.addRect(target)
            c.clip(using: .evenOdd)
            previous()
        case .wipe, .blinds, .split, .iris:
            // 只裁一次静态快照。圆形、百叶窗等复杂遮罩不参与每个动态图层的合成。
            current()
            c.beginPath()
            c.addRect(stage)
            if page.transition == .iris {
                let radius = hypot(stage.midX, stage.midY) * p
                c.addEllipse(in: CGRect(x: stage.midX - radius, y: stage.midY - radius,
                                        width: 2 * radius, height: 2 * radius))
            } else if page.transition == .split {
                let edge = CGRect(x: 0, y: 0, width: stage.midX * p, height: stage.height)
                c.addRect(edge)
                c.addRect(edge.offsetBy(dx: stage.width - edge.width, dy: 0))
            } else {
                let count = page.transition == .blinds ? 8 : 1
                let horizontal = direction == .left || direction == .right
                let w = horizontal ? stage.width / CGFloat(count) : stage.width
                let h = horizontal ? stage.height : stage.height / CGFloat(count)
                for index in 0..<count {
                    let panel = CGRect(x: horizontal ? CGFloat(index) * w : 0,
                                       y: horizontal ? 0 : CGFloat(index) * h, width: w, height: h)
                    let travel = direction.travel(in: panel)
                    c.addRect(panel.intersection(panel.offsetBy(dx: travel.dx * (p - 1), dy: travel.dy * (p - 1))))
                }
            }
            c.clip(using: .evenOdd)
            previous()
        }
    }
}
