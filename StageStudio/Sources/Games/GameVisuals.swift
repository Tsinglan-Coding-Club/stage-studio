import AppKit

/// 坐标保存在游戏自己的 2560 × 800 画板中。外层幻灯片的缩放和裁切只应用一次。
struct GameObject: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var pose: StageTransform
    var flipX = false
    var flipY = false
    var locked = false
    var anchorX = 0.5
    var anchorY = 0.5
    /// 空集合为全部状态可见。
    var states: Set<String> = []
    var frames: [UUID] = []
    var fps = 12.0
    var custom = false
    var player: Int?
    var valid: Bool {
        !id.isEmpty && pose.valid && (0...1).contains(anchorX) && (0...1).contains(anchorY)
            && frames.count <= 512 && (1...120).contains(fps)
            && (player.map { (0...31).contains($0) } ?? true)
    }
    var anchor: CGPoint { CGPoint(x: pose.rect.minX + anchorX * pose.width, y: pose.rect.minY + anchorY * pose.height) }
    func covers(_ point: CGPoint) -> Bool {
        let dx = point.x - anchor.x, dy = point.y - anchor.y, a = -pose.rotation * .pi/180
        let p = CGPoint(x: anchor.x + dx*cos(a) - dy*sin(a), y: anchor.y + dx*sin(a) + dy*cos(a))
        return pose.rect.contains(p)
    }
}
enum GameCurve: String, Codable, CaseIterable {
    case linear, easeIn, easeOut, smooth, spring
    var title: String { switch self {
        case .linear: return L("线性", "Linear")
        case .easeIn: return L("缓入", "Ease In")
        case .easeOut: return L("缓出", "Ease Out")
        case .smooth: return L("缓入缓出", "Ease In Out")
        case .spring: return L("回弹", "Spring")
    }}
    func sample(_ fraction: Double) -> Double {
        let t = min(1, max(0, fraction))
        switch self {
        case .linear: return t
        case .easeIn: return t*t
        case .easeOut: return 1-(1-t)*(1-t)
        case .smooth: return t*t*(3-2*t)
        case .spring: return t == 1 ? 1 : 1 - exp(-7*t) * cos(10*t)
        }
    }
}
enum GameMotion: String, CaseIterable, Codable {
    case pulse, chop, flight, particles, ripple, rotate, move, fade, frames
    private var titles: (zh: String, en: String) {
        switch self {
        case .pulse: return ("短亮", "Flash")
        case .chop: return ("落刀与回弹", "Chop & Rebound")
        case .flight: return ("沿路径飞行", "Fly Along Path")
        case .particles: return ("粒子飞溅", "Particle Burst")
        case .ripple: return ("合拍波纹", "Unison Ripple")
        case .rotate: return ("旋转", "Rotate")
        case .move: return ("平移", "Move")
        case .fade: return ("淡出", "Fade Out")
        case .frames: return ("播放帧序列", "Play Frames")
        }
    }
    var title: String { L(titles.zh, titles.en) }
    var searchKeywords: String { [rawValue, titles.zh, titles.en].joined(separator: " ") }
}
struct GameAction: Codable, Equatable, Identifiable {
    var id = UUID()
    var event: String
    var target: String
    var motion: GameMotion
    /// nil 表示任意玩家。只应用于包含玩家编号的事件。
    var player: Int?
    var enabled = true
    var delay = 0.0
    var duration = 0.35
    var curve = GameCurve.linear
    var amount = 1.0
    var dx = 100.0
    var dy = -40.0
    var angle = 25.0
    var minCombo = 0
    var controlX: Double?
    var controlY: Double?
    var valid: Bool {
        (0...60).contains(delay) && (0.01...60).contains(duration) && (0...10).contains(amount)
            && [dx, dy, angle].allSatisfy { $0.isFinite && abs($0) <= 51200 }
            && (0...1_000_000).contains(minCombo)
            && [controlX, controlY].compactMap { $0 }.allSatisfy { (-5...5).contains($0) }
            && (player.map { (0...31).contains($0) } ?? true)
    }
    func fraction(at time: Double, since stamp: Double) -> Double? {
        let age = time - stamp - delay
        guard enabled, duration > 0, age >= -1e-9, age < duration else { return nil }
        return curve.sample(age/duration)
    }
}
enum VisualProperty: String, CaseIterable, Codable {
    case opacity, scale, horizontal, vertical, rotation, fill
    var title: String {
        switch self {
        case .opacity: return L("不透明度", "Opacity")
        case .scale: return L("缩放比例", "Scale")
        case .horizontal: return L("水平偏移", "X Offset")
        case .vertical: return L("垂直偏移", "Y Offset")
        case .rotation: return L("旋转角度", "Rotation")
        case .fill: return L("点亮比例", "Fill Level")
        }
    }
}
struct GameValueBinding: Codable, Equatable, Identifiable {
    var id = UUID()
    var metric: String
    var target: String
    var property: VisualProperty
    var sourceMin = 0.0, sourceMax = 1.0
    var lower = 0.0, upper = 1.0
    var enabled = true
    var valid: Bool {
        [sourceMin, sourceMax, lower, upper].allSatisfy { $0.isFinite && abs($0) <= 1_000_000_000 }
            && sourceMax > sourceMin
    }
    func map(_ value: Double) -> Double {
        let fraction = min(1, max(0, (value-sourceMin)/max(0.000001, sourceMax-sourceMin)))
        return lower + (upper-lower)*fraction
    }
}
struct GameVisuals: Codable, Equatable {
    /// 从后向前，与普通图层一样按绘制顺序保存。
    var objects: [GameObject] = []
    var actions: [GameAction] = []
    var bindings: [GameValueBinding] = []
    var expandedStaff = false
    var pitchedStaff = false
    var neutral = false
    var valid: Bool {
        let ids = Set(objects.map(\.id))
        return objects.count <= 512 && ids.count == objects.count && objects.allSatisfy(\.valid)
            && actions.count <= 2048 && actions.allSatisfy { $0.valid && ids.contains($0.target) }
            && bindings.count <= 2048 && bindings.allSatisfy { $0.valid && ids.contains($0.target) }
            && Set(actions.map(\.id)).count == actions.count && Set(bindings.map(\.id)).count == bindings.count
    }
    var references: Set<UUID> { Set(objects.flatMap(\.frames)) }
    mutating func remap(_ assets: [UUID: UUID]) {
        for i in objects.indices { objects[i].frames = objects[i].frames.map { assets[$0] ?? $0 } }
    }
    func object(_ id: String) -> GameObject? { objects.first { $0.id == id } }
    mutating func remove(_ id: String) {
        objects.removeAll { $0.id == id }
        actions.removeAll { $0.target == id }
        bindings.removeAll { $0.target == id }
    }
}
extension GameDocument {
    func resolvedVisuals(_ module: GameModule) -> GameVisuals { visuals ?? module.defaultVisuals(for: self) }
}
