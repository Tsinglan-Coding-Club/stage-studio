import AppKit

struct HotpotStyle {
    var images: [String: NSImage] = [:]
    var originals: [String: NSImage] = [:]
    var hidden: Set<String> = []
    var flightControl = CGPoint(x: 0.5, y: -0.35)
    var flightDuration = 0.55
    var strength = 1.0
    var steamStrength = 1.0
    var sparkStrength = 1.0
    var visuals: GameVisuals?
    var frames: [UUID: NSImage] = [:]
    var state: String?
    var dense = false
}

/// 素材来自应用中的独立 SVG，首次载入后重用高分辨率位图。这里不加载任何参考图。
enum EnsembleArt {
    private static let library: [String: NSImage] = {
        let files = ["night-cauldron", "night-broth", "ensemble/knife", "ensemble/board"] +
            EnsembleTemplate.foods.flatMap { ["ensemble/" + $0, "ensemble/" + $0 + "-cut"] }
        var result = [String: NSImage]()
        for file in files {
            guard let source = NSImage(contentsOf: StudioResources.artwork(file)), source.isValid else { continue }
            let size = source.size
            var rect = CGRect(x: 0, y: 0, width: size.width*2, height: size.height*2)
            if let image = source.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
                result[file] = NSImage(cgImage: image, size: size)
            } else { result[file] = source }
        }
        return result
    }()
    static func asset(_ key: String) -> NSImage? {
        EnsembleTemplate.artwork(key).flatMap { library[$0] }
    }
    static func warm() { _ = library }
}

struct StageInk {
    static func color(_ value: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 255)/255, green: CGFloat((value >> 8) & 255)/255, blue: CGFloat(value & 255)/255, alpha: alpha)
    }
    static let ivory = color(0xFFF3D9)
    static let gold = color(0xFFD576)
    static let navy = color(0x0E1C31)
    static let accents = [color(0xFF9276), color(0x60E3CB), color(0xFFDA79)]
    let c: CGContext
    func fill(_ rect: CGRect, _ color: NSColor, radius: CGFloat = 0) {
        c.setFillColor(color.cgColor)
        if radius > 0 { c.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)); c.fillPath() }
        else { c.fill(rect) }
    }
    func oval(_ rect: CGRect, _ fill: NSColor, stroke: NSColor? = nil, width: CGFloat = 3) {
        c.setFillColor(fill.cgColor); c.fillEllipse(in: rect)
        if let stroke { c.setStrokeColor(stroke.cgColor); c.setLineWidth(width); c.strokeEllipse(in: rect) }
    }
    func line(_ points: [CGPoint], _ color: NSColor, _ width: CGFloat = 3, closed: Bool = false) {
        guard let first = points.first else { return }
        c.beginPath(); c.move(to: first)
        for p in points.dropFirst() { c.addLine(to: p) }
        c.setLineCap(.round); c.setLineJoin(.round)
        if closed { c.closePath(); c.setFillColor(color.cgColor); c.fillPath() }
        else { c.setStrokeColor(color.cgColor); c.setLineWidth(width); c.strokePath() }
    }
    func path(_ path: CGPath, _ color: NSColor, width: CGFloat = 3, fill: Bool = false) {
        c.addPath(path)
        if fill { c.setFillColor(color.cgColor); c.fillPath() }
        else { c.setStrokeColor(color.cgColor); c.setLineWidth(width); c.setLineJoin(.round); c.setLineCap(.round); c.strokePath() }
    }
    func image(_ value: NSImage, _ rect: CGRect) {
        value.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
    }
    func label(_ value: String, _ rect: CGRect, size: CGFloat, _ color: NSColor, weight: NSFont.Weight = .semibold) {
        guard rect.width > 0, rect.height > 0, !value.isEmpty else { return }
        let f = NSFont.systemFont(ofSize: size, weight: weight)
        var attr: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: color]
        var extent = (value as NSString).size(withAttributes: attr)
        let scale = min(rect.width / max(1, extent.width), rect.height / max(1, extent.height))
        if scale < 1 {
            attr[.font] = NSFont.systemFont(ofSize: size * scale, weight: weight)
            extent = (value as NSString).size(withAttributes: attr)
        }
        (value as NSString).draw(at: .init(x: rect.midX-extent.width/2, y: rect.midY-extent.height/2), withAttributes: attr)
    }
}

struct HotpotRenderer {
    typealias Ink = StageInk
    let pen: StageInk
    let config: RhythmConfig
    let s: RhythmSnapshot
    let style: HotpotStyle
    let visuals: GameVisuals
    let layout: RhythmStaffLayout
    var c: CGContext { pen.c }
    var n: Int { config.playerCount }
    let state: String
    /// 单次起音可有多个独立动作，按事件时间取样，连切时切片互不替换。
    struct ActiveMotion {
        var action: GameAction
        var elapsed: Double
        var t: Double
        var index: Int?
    }
    let sampled: [String: [ActiveMotion]]
    static func draw(in c: CGContext, config: RhythmConfig, snapshot s: RhythmSnapshot, style: HotpotStyle) {
        guard (1...3).contains(config.playerCount) else { return }
        let v = style.visuals ?? EnsembleTemplate.make(count: config.playerCount)
        let layout = RhythmStaffLayout(config: config, snapshot: s, expanded: v.expandedStaff || v.neutral || style.dense)
        let state = style.state ?? stateID(s)
        let motions = sample(v.actions, snapshot: s)
        c.saveGState(); defer { c.restoreGState() }
        c.setAllowsAntialiasing(true); c.setShouldAntialias(true)
        let renderer = HotpotRenderer(pen: StageInk(c:c), config: config, s: s, style: style, visuals: v,
                                      layout: layout, state: state, sampled: motions)
        renderer.scene()
    }
    static func stateID(_ s: RhythmSnapshot) -> String {
        switch s.phase {
        case .waiting: return s.formalStart == nil ? "waiting" : "playing"
        case .leadIn, .preparing: return "preparing"
        case .playing: return "playing"
        case .completed: return "success"
        case .failed, .unstarted: return "failure"
        }
    }
    /// 返回相对于事件的前置时长，编辑时间轴与实时合成共用同一计算。
    static func triggerLead(_ action: GameAction, flights: [GameAction], player: Int?, combo: Int) -> Double? {
        if action.target == "splash" && action.motion == .particles && action.event == "hit" {
            guard let flight = flights.first(where: { ($0.player == nil || $0.player == player) && combo >= $0.minCombo }) else { return nil }
            return flight.delay + flight.duration
        }
        if action.motion == .ripple && action.event == "unison" {
            return flights.map { $0.delay + $0.duration }.max() ?? 0
        }
        return 0
    }
    static func sample(_ actions: [GameAction], snapshot s: RhythmSnapshot) -> [String: [ActiveMotion]] {
        guard !s.events.isEmpty else { return [:] }
        let enabled = actions.filter(\.enabled)
        let flights = enabled.filter { $0.motion == .flight && $0.event == "hit" }
        let maxArrival = flights.map { $0.delay + $0.duration }.max() ?? 0
        let span = max(0.5, enabled.map { $0.delay + $0.duration }.max() ?? 0) + maxArrival
        let byEvent = Dictionary(grouping: enabled, by: \.event)
        var active: [String: [ActiveMotion]] = [:]
        for event in s.events.reversed() {
            if s.time-event.time > span+0.5 { break }
            let i = event.player
            let player = i.flatMap { s.players.indices.contains($0) ? s.players[$0] : nil }
            let combo = event.comboAtEvent ?? player?.combo ?? 0
            for action in byEvent[event.kind.rawValue] ?? [] where action.player == nil || action.player == i {
                guard let lead = triggerLead(action, flights: flights, player: i, combo: combo) else { continue }
                let stamp = event.time + lead
                guard combo >= action.minCombo, let t = action.fraction(at: s.time, since: stamp) else { continue }
                let value = ActiveMotion(action: action, elapsed: s.time-stamp-action.delay, t: t, index: i)
                active[action.target,default:[]].append(value)
            }
        }
        return active
    }
    static func flightPoint(_ t: CGFloat, start: CGPoint, end: CGPoint, control: CGPoint) -> CGPoint {
        CGPoint(x:(1-t)*(1-t)*start.x+2*(1-t)*t*control.x+t*t*end.x,
                y:(1-t)*(1-t)*start.y+2*(1-t)*t*control.y+t*t*end.y)
    }
    static func trajectory(in v: GameVisuals, item: GameObject, action: GameAction,
                           defaultControl: CGPoint, strength: Double) -> (CGPoint, CGPoint, CGPoint) {
        let i = item.player ?? 0
        let food = v.object("ingredient.\(i)")?.pose
        let board = v.object("board.\(i)")?.pose
        let endPose = v.object("broth")?.pose ?? v.object("pot")?.pose
        let start = CGPoint(x: food?.x ?? board?.x ?? item.pose.x, y: food?.y ?? board?.y ?? item.pose.y)
        let end = CGPoint(x: (endPose?.x ?? 2318) + Double(i-1)*38,
                          y: (endPose?.rect.minY ?? 446)+(endPose?.height ?? 280)*0.30 + Double(i%2)*11)
        let control = CGPoint(x:start.x+(end.x-start.x)*(action.controlX ?? defaultControl.x),
                              y:min(start.y,end.y) + (action.controlY ?? defaultControl.y)*480*strength)
        return (start, control, end)
    }
    func scene() {
        let visible = visuals.objects.filter { object in
            if let i = object.player, i >= n { return false }
            let group = String(object.id.prefix { $0 != "." })
            if style.hidden.contains(object.id) || style.hidden.contains(group) { return false }
            if !object.states.isEmpty && !object.states.contains(state) { return false }
            return !layout.expanded || group == "marker" || object.custom || ["background","staff"].contains(group)
        }
        for object in visible { render(object) }
        prompts()
    }
    func metric(_ key: String) -> Double? { Self.metric(key, snapshot:s) }
    static func metric(_ key: String, snapshot s: RhythmSnapshot) -> Double? {
        if key == "teamAccuracy" { return s.teamAccuracy }
        let name = key.split(separator: ".")
        guard name.count == 2, let i = Int(name[1]), s.players.indices.contains(i) else { return nil }
        let p = s.players[i]
        switch name[0] {
        case "combo": return Double(p.combo)
        case "hits": return Double(p.hits)
        case "mistakes": return Double(p.mistakes)
        case "score": return Double(p.score)
        case "accuracy": return p.accuracy
        default: return nil
        }
    }
    func render(_ object: GameObject) {
        let key = object.id, motions = sampled[key] ?? []
        let i = object.player ?? 0
        let group = String(key.prefix { $0 != "." })
        if group == "slice" && !motions.contains(where: { $0.action.motion == .flight || $0.action.motion == .frames }) { return }
        var pose = object.pose
        var fillRatio: Double?
        func scale(_ factor: Double) {
            let factor = max(0.001, min(100, factor))
            pose.width = min(51200, pose.width*factor); pose.height = min(51200, pose.height*factor)
        }
        for binding in visuals.bindings where binding.target == key && binding.enabled {
            guard let input = metric(binding.metric) else { continue }
            let value = binding.map(input)
            switch binding.property {
            case .fill: fillRatio = min(1, max(0, value))
            case .opacity: pose.opacity = max(0, min(1, value))
            case .scale: scale(value)
            case .horizontal: pose.x += value
            case .vertical: pose.y += value
            case .rotation: pose.rotation += value
            }
        }
        var frame: NSImage?
        var pulse = 0.0
        for motion in motions.reversed() {
            let a = motion.action, t = motion.t
            switch a.motion {
            case .pulse: pulse = max(pulse, min(1, (1-t)*a.amount))
            case .rotate: pose.rotation += a.angle * t
            case .move: pose.x += a.dx*t; pose.y += a.dy*t
            case .fade: pose.opacity *= max(0, min(1, 1-t*a.amount))
            case .frames:
                if !object.frames.isEmpty {
                    let index = min(object.frames.count-1,max(0,Int(motion.elapsed*object.fps)))
                    frame = style.frames[object.frames[index]]
                }
            default: break
            }
        }
        if group == "knife" || motions.contains(where: { $0.action.motion == .chop }) {
            let motion = motions.first { $0.action.motion == .chop }
            let angle = motion?.action.angle ?? visuals.actions.first(where: { $0.target == key && $0.motion == .chop })?.angle ?? 26
            let swing = motions.filter { $0.action.motion == .chop }.map { m -> Double in
                let t = min(1,max(0,m.t))
                return t < 0.24 ? (1 - pow(1-t/0.24,2)) : t < 0.39 ? 1 : pow(max(0, (1-t)/0.61), 2)
            }.max() ?? 0
            pose.rotation -= angle * (1-swing)
            pose.y -= 49 * (1-swing)
        }
        if group == "ingredient", let chops = sampled["knife.\(i)"] {
            if chops.contains(where: { $0.action.motion == .chop && $0.t > 0.24 && $0.t < 0.68 }) { return }
            if let chop = chops.first(where: { $0.action.motion == .chop }), chop.t >= 0.68 { scale(0.66+0.34*(chop.t-0.68)/0.32) }
        }
        let replacement = frame ?? style.images[key] ?? style.images[group]
        guard pose.opacity > 0 else { return }
        c.saveGState(); defer { c.restoreGState() }
        if pose.opacity < 1 { c.setAlpha(pose.opacity); c.beginTransparencyLayer(auxiliaryInfo:nil) }
        defer { if pose.opacity < 1 { c.endTransparencyLayer() } }
        if let p = object.player, s.players.indices.contains(p), s.players[p].outcome == .failure { c.setAlpha(0.43) }
        for motion in motions where motion.action.motion == .flight {
            drawFlight(motion, item:object, image:replacement ?? style.originals[key] ?? EnsembleArt.asset(key), pose:pose)
        }
        let x = pose.rect.minX + pose.width*object.anchorX
        let y = pose.rect.minY + pose.height*object.anchorY
        c.translateBy(x:x, y:y); c.rotate(by:pose.rotation * .pi / 180)
        c.scaleBy(x:object.flipX ? -1 : 1, y:object.flipY ? -1 : 1)
        c.translateBy(x:-x, y:-y)
        if (group != "slice" || frame != nil) && !motions.contains(where: { $0.action.motion == .flight }) {
            if let replacement { pen.image(replacement, pose.rect) }
            else if let picture = style.originals[key] ?? EnsembleArt.asset(key), !visuals.neutral {
                if group == "board" {
                    pen.oval(CGRect(x:pose.rect.minX-1,y:pose.rect.maxY-12,width:pose.width+2,height:17), Ink.color(0x070F23,0.55))
                }
                pen.image(picture, pose.rect)
                if group == "board" {
                    let r = pose.rect
                    pen.line([CGPoint(x:r.minX+r.width*0.12,y:r.minY+r.height*0.78),CGPoint(x:r.minX+r.width*0.88,y:r.minY+r.height*0.78)], Ink.accents[min(2,i)],3)
                }
                if group == "broth" { drawBubbles(pose.rect) }
            } else {
                switch group {
                case "background": drawBackground(pose.rect)
                case "staff":
                    c.saveGState(); c.translateBy(x: pose.rect.minX,y: pose.rect.minY)
                    c.scaleBy(x:pose.width/(visuals.neutral ? 2560 : 1828),y:pose.height/800)
                    RhythmStaff(pen:pen, layout:layout, config:config, s:s, pitched:visuals.pitchedStaff).draw()
                    c.restoreGState()
                case "marker": drawMarker(i, rect:pose.rect, pulse:pulse)
                case "flame": drawFlame(pose.rect)
                case "steam": drawSteam(pose.rect)
                case "lights": drawLights(pose.rect, value:fillRatio)
                default: break
                }
            }
        }
        if pulse > 0 && group != "marker" { pen.fill(pose.rect, Ink.ivory.withAlphaComponent(pulse*0.32),radius:12) }
        for motion in motions {
            switch motion.action.motion {
            case .particles:
                var center = CGPoint(x:pose.x,y:pose.y)
                if key == "splash", let broth = visuals.object("broth")?.pose ?? visuals.object("pot")?.pose {
                    center.x += broth.x - 2318 + Double((motion.index ?? 1)-1)*38
                    center.y += broth.rect.minY+broth.height*0.30 - 531 + Double((motion.index ?? 0)%2)*11
                }
                splash(motion,center:center)
            case .ripple:
                let radius = pose.width*0.40*max(0,motion.t)*motion.action.amount
                let mid = CGPoint(x:pose.x,y:pose.rect.minY+pose.height*0.30)
                pen.oval(.init(x:mid.x-radius,y:mid.y-radius*0.265,width:radius*2,height:radius*0.53),
                         .clear,stroke:Ink.ivory.withAlphaComponent(max(0,1-motion.t)),width:6)
            case .chop: if motion.t > 0.23 { sparks(motion, item:object) }
            default: break
            }
        }
    }
}
