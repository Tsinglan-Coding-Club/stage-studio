import Foundation
import CoreGraphics

/// 横轴为本段已用时间，纵轴为变换进度，端点固定为 (0,0) 和 (1,1)。
/// 两轴的实际进度均限制在单位区间，避免插值产生负尺寸或无效透明度。
struct LayerCurve: Codable, Equatable {
    var x1: Double
    var y1: Double
    var x2: Double
    var y2: Double
    // 交叉控制点切分后，手柄可能越过新段边界。只给这类分段开放额外范围。
    private(set) var subdivided: Bool?

    init(x1: Double, y1: Double, x2: Double, y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }

    static let linear = LayerCurve(x1: 1/3, y1: 1/3, x2: 2/3, y2: 2/3)
    static let easeIn = LayerCurve(x1: 0.42, y1: 0, x2: 1, y2: 1)
    static let easeOut = LayerCurve(x1: 0, y1: 0, x2: 0.58, y2: 1)
    static let easeInOut = LayerCurve(x1: 0.42, y1: 0, x2: 0.58, y2: 1)
    static let smooth = LayerCurve(x1: 1/3, y1: 0, x2: 2/3, y2: 1)

    var valid: Bool {
        if subdivided == true { return Self.monotone(x1, x2) && Self.monotone(y1, y2) }
        return (0...1).contains(x1) && (0...1).contains(x2) && (0...1).contains(y1) && (0...1).contains(y2)
    }

    /// 导数除以 3 为 a(1-u)² + 2(b-a)u(1-u) + (1-b)u²。
    /// 检查其在 [0,1] 非负，比直接夹紧切分后的手柄更能保留原曲线。
    private static func monotone(_ a: Double, _ b: Double) -> Bool {
        guard (0...1.334).contains(a), (-0.334...1).contains(b) else { return false }
        return b - a + sqrt(a * (1 - b)) >= -1e-12
    }

    /// 编辑超出本段的手柄时，仍须保证时间可逆、变换进度不越界。
    var editable: LayerCurve {
        guard subdivided == true else { return self }
        var value = self
        if !Self.monotone(x1, x2) { value.x1 = min(1, x1); value.x2 = max(0, x2) }
        if !Self.monotone(y1, y2) { value.y1 = min(1, y1); value.y2 = max(0, y2) }
        if value.x1 <= 1 && value.x2 >= 0 && value.y1 <= 1 && value.y2 >= 0 { value.subdivided = nil }
        return value
    }
    private var cubic: MotionCubic {
        MotionCubic(.zero, CGPoint(x: x1, y: y1), CGPoint(x: x2, y: y2), CGPoint(x: 1, y: 1))
    }

    /// 先反求 X(u) = time，再采样 Y(u)。控制点可交叉，在零斜率处退回二分。
    private func parameter(at time: Double) -> Double {
        if time <= 0 || time >= 1 { return time }
        if x1 > x2, abs(x2 - x1 + sqrt(x1 * (1 - x2))) < 1e-13 {
            // 驻点附近三个根重合。优先使用解析形式，避免切分时的舍入误差被反解放大。
            let center = sqrt(x1) / (sqrt(x1) + sqrt(1 - x2))
            let coefficient = 1 + 3 * (x1 - x2)
            let delta = time - coefficient * center * center * center
            return abs(delta) <= 1e-14 ? center : max(0, min(1, center + cbrt(delta / coefficient)))
        }
        var low = 0.0, high = 1.0, u = time
        for _ in 0..<48 {
            let v = 1 - u
            let x = u * (3 * v * v * x1 + u * (3 * v * x2 + u))
            if x == time { return u }
            if x < time { low = u } else { high = u }
            if high - low < 1e-13 { break }
            let derivative = 3 * (v * v * x1 + 2 * v * u * (x2 - x1) + u * u * (1 - x2))
            let candidate = derivative > 1e-10 ? u - (x - time) / derivative : -1
            u = candidate > low && candidate < high ? candidate : (low + high) / 2
        }
        return (low + high) / 2
    }

    func progress(at fraction: Double) -> Double {
        let time = fraction.isFinite ? max(0, min(1, fraction)) : 0
        guard time > 0, time < 1, valid, x1 != y1 || x2 != y2 else { return time }
        let u = parameter(at: time), v = 1 - u
        return max(0, min(1, u * (3 * v * v * y1 + u * (3 * v * y2 + u))))
    }

    /// 适配宽度与适配高度的交点在变换进度上确定。交换两轴求其实际时刻。
    func time(atProgress progress: Double) -> Double {
        var inverse = self
        inverse.x1 = y1
        inverse.x2 = y2
        inverse.y1 = x1
        inverse.y2 = x2
        return inverse.progress(at: progress)
    }

    /// 在播放头切分时，两侧均需重新归一化时间及进度。
    fileprivate func split(at time: Double) -> (LayerCurve, LayerCurve) {
        let pieces = cubic.split(at: parameter(at: time))
        func normalized(_ piece: MotionCubic) -> LayerCurve {
            let dx = piece.end.x - piece.start.x, dy = piece.end.y - piece.start.y
            guard dx > 0, dy > 0 else { return .linear }
            func x(_ p: CGPoint) -> Double { (p.x - piece.start.x) / dx }
            func y(_ p: CGPoint) -> Double { (p.y - piece.start.y) / dy }
            var value = LayerCurve(x1: x(piece.first), y1: y(piece.first), x2: x(piece.second), y2: y(piece.second))
            if !value.valid { value.subdivided = true }
            return value
        }
        return (normalized(pieces.0), normalized(pieces.1))
    }
}

/// 空间控制杆相对各自端点，单位为舞台设计坐标。移动整个图层不会留下孤立的绝对控制点。
struct LayerPath: Codable, Equatable {
    var dx1: Double
    var dy1: Double
    var dx2: Double
    var dy2: Double

    var valid: Bool { [dx1, dy1, dx2, dy2].allSatisfy { $0.isFinite && abs($0) <= 2_000_000 } }
    func scaled(x: Double, y: Double) -> LayerPath {
        LayerPath(dx1: dx1 * x, dy1: dy1 * y, dx2: dx2 * x, dy2: dy2 * y)
    }
    func rotated(degrees: Double) -> LayerPath {
        let angle = degrees.truncatingRemainder(dividingBy: 360) * .pi / 180
        let c = cos(angle), s = sin(angle)
        return LayerPath(dx1: dx1*c - dy1*s, dy1: dx1*s + dy1*c,
                         dx2: dx2*c - dy2*s, dy2: dx2*s + dy2*c)
    }
    func controls(from start: CGPoint, to end: CGPoint) -> (CGPoint, CGPoint) {
        (CGPoint(x: start.x + dx1, y: start.y + dy1), CGPoint(x: end.x + dx2, y: end.y + dy2))
    }
    fileprivate func cubic(from start: StageTransform, to end: StageTransform) -> MotionCubic {
        let a = CGPoint(x: start.x, y: start.y), b = CGPoint(x: end.x, y: end.y)
        let (first, second) = controls(from: a, to: b)
        return MotionCubic(a, first, second, b)
    }
}

private struct MotionCubic {
    let start, first, second, end: CGPoint
    init(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) {
        start = a
        first = b
        second = c
        end = d
    }
    var path: LayerPath {
        LayerPath(dx1: first.x - start.x, dy1: first.y - start.y,
                  dx2: second.x - end.x, dy2: second.y - end.y)
    }
    func point(at t: Double) -> CGPoint {
        let v = 1 - t
        let a = v*v*v, b = 3*v*v*t, c = 3*v*t*t, d = t*t*t
        return CGPoint(x: a*start.x + b*first.x + c*second.x + d*end.x,
                       y: a*start.y + b*first.y + c*second.y + d*end.y)
    }
    func split(at t: Double) -> (MotionCubic, MotionCubic) {
        func blend(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            CGPoint(x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y))
        }
        let ab = blend(start, first), bc = blend(first, second), cd = blend(second, end)
        let abc = blend(ab, bc), bcd = blend(bc, cd), p = blend(abc, bcd)
        return (MotionCubic(start, ab, abc, p), MotionCubic(p, bcd, cd, end))
    }
}

extension LayerKeyframe {
    var motionValid: Bool { (curve?.valid ?? true) && (path?.valid ?? true) }

    /// 本帧定义抵达它的这一段。先求时间曲线，再用同一进度驱动几何、旋转和透明度。
    func interpolated(from start: StageTransform, fraction: Double) -> StageTransform {
        let progress = curve?.progress(at: fraction) ?? fraction
        var pose = start.interpolated(to: transform, fraction: progress)
        guard let path, path.valid, progress > 0, progress < 1 else { return pose }
        let point = path.cubic(from: start, to: transform).point(at: progress)
        pose.x = point.x
        pose.y = point.y
        return pose
    }

    /// 保留两段的运动轨迹、时间曲线和原终点标识。切分失败时不改原段。
    mutating func splitSegment(from start: StageTransform, previous: Double, at cut: Double) -> LayerKeyframe? {
        guard previous < cut, cut < time else { return nil }
        let fraction = (cut - previous) / (time - previous)
        var added = LayerKeyframe(time: cut, transform: interpolated(from: start, fraction: fraction))
        var end = self
        if let curve {
            let halves = curve.split(at: fraction)
            added.curve = halves.0
            end.curve = halves.1
        }
        if let path {
            let progress = curve?.progress(at: fraction) ?? fraction
            let halves = path.cubic(from: start, to: transform).split(at: progress)
            added.path = halves.0.path
            end.path = halves.1.path
        }
        guard end.motionValid, added.transform.valid, added.motionValid else { return nil }
        self = end
        return added
    }
}

extension StageLayer {
    /// 按图层局部时间插入。曲线路径按实际行进进度切分，避免在播放头加点时拉直整段。
    @discardableResult mutating func insertMotionKeyframe(at time: Double) -> UUID? {
        guard !locked, !kind.isAudio, (0...86400).contains(time),
              !keyframes.contains(where: { abs($0.time - time) < 1e-9 }) else { return nil }
        var frames = keyframes.sorted { $0.time < $1.time }
        let index = frames.firstIndex { $0.time > time } ?? frames.count
        let start = index == 0 ? transform : frames[index-1].transform
        let previous = index == 0 ? 0 : frames[index-1].time
        var added = LayerKeyframe(time: time, transform: start)
        if time > previous, index < frames.count {
            guard let split = frames[index].splitSegment(from: start, previous: previous, at: time) else { return nil }
            added = split
        }
        guard added.transform.valid, added.motionValid else { return nil }
        frames.insert(added, at: index)
        keyframes = frames
        return added.id
    }
}
