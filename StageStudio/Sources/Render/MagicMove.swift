import AppKit

/// 配对先消耗明确的意图，再在未指定配对名的对象中寻找唯一的对应物。
/// 页内顺序只决定报告和叠放顺序，不用来猜测同名对象的身份。
struct MagicMovePlan {
    enum Basis { case key, origin, name, asset, text }
    struct Pair: Equatable {
        let source: UUID
        let destination: UUID
        let basis: Basis
    }
    let pairs: [Pair]
    let duplicateKeys: [String]
    let unmatchedKeys: [String]

    private static func normalized(_ string: String?) -> String? {
        guard let value = string?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    init(from previous: StagePage, to current: StagePage) {
        func visible(_ layers: [StageLayer]) -> [StageLayer] {
            layers.filter { !$0.hidden && !$0.kind.isAudio }
        }
        let source = visible(previous.layers), target = visible(current.layers)
        var assigned = [UUID: Pair]()
        var taken = Set<UUID>()
        func match(_ basis: Basis, key: (StageLayer) -> String?) {
            func index(_ layers: [StageLayer], used: (UUID) -> Bool) -> [String: [UUID]] {
                var result = [String: [UUID]]()
                for layer in layers where !used(layer.id) {
                    guard basis == .key || Self.normalized(layer.magicKey) == nil, let value = key(layer) else { continue }
                    result[value, default: []].append(layer.id)
                }
                return result
            }
            let left = index(source) { assigned[$0] != nil }
            let right = index(target, used: taken.contains)
            for (value, ids) in left where ids.count == 1 {
                guard let matches = right[value], matches.count == 1 else { continue }
                let pair = Pair(source: ids[0], destination: matches[0], basis: basis)
                assigned[pair.source] = pair
                taken.insert(pair.destination)
            }
        }
        let leftKeys = source.compactMap { Self.normalized($0.magicKey) }
        let rightKeys = target.compactMap { Self.normalized($0.magicKey) }
        func duplicates(_ keys: [String]) -> Set<String> {
            var seen = Set<String>()
            return Set(keys.filter { !seen.insert($0).inserted })
        }
        let ambiguous = duplicates(leftKeys).union(duplicates(rightKeys))
        duplicateKeys = ambiguous.sorted()
        unmatchedKeys = Set(leftKeys).symmetricDifference(rightKeys).subtracting(ambiguous).sorted()

        // 手工名在每页中全局唯一。单侧填写、重复的名称均保留给作者纠正，不能再自动配对。
        match(.key) { Self.normalized($0.magicKey) }
        match(.origin) { $0.kind.rawValue + "/" + ($0.magicOriginID ?? $0.id).uuidString }
        match(.name) { layer in
            guard let name = Self.normalized(layer.name) else { return nil }
            // 新插入图层的本地化默认名称不能证明两页中是同一对象。
            switch layer.kind {
            case .text where ["文字", "文本", "text"].contains(name): return nil
            case .image where ["图片", "图像", "image"].contains(name): return nil
            case .video where ["视频", "影片", "video"].contains(name): return nil
            case .game where ["游戏", "game"].contains(name): return nil
            case .visualizer where ["可视化", "visualizer"].contains(name): return nil
            default: return layer.kind.rawValue + "/" + name
            }
        }
        match(.asset) { layer in
            guard layer.kind == .image || layer.kind == .video, let id = layer.assetID else { return nil }
            return layer.kind.rawValue + "/" + id.uuidString
        }
        match(.text) { $0.kind == .text ? Self.normalized($0.text) : nil }
        pairs = source.compactMap { assigned[$0.id] }
    }

    static func pose(from start: StageTransform, to end: StageTransform, progress: Double) -> StageTransform {
        guard progress.isFinite, progress < 1 else { return end }
        guard progress > 0 else { return start }
        var result = start.interpolated(to: end, fraction: progress)
        var angle = (end.rotation - start.rotation).truncatingRemainder(dividingBy: 360)
        if angle > 180 { angle -= 360 }
        if angle < -180 { angle += 360 }
        result.rotation = start.rotation + angle * progress
        return result
    }
}

/// 仅在切到神奇移动且有配对时建立。旧场景只引用静态媒体，绝不保留上次转场或旧页播放器。
final class MagicMoveSnapshot {
    let previous: RenderFrame
    let destinationID: UUID
    let pairs: [UUID: MagicMovePlan.Pair]
    let poses: [UUID: StageTransform]
    let sourceIndices: [UUID: Int]

    init?(previous frame: RenderFrame, destination: StagePage) {
        // 快速连续跳页时，上屏的实际内容是尚未结束的混合画面。改用其完整快照叠化。
        guard !frame.blackout, frame.time.isFinite,
              frame.previous == nil || frame.transitionProgress >= 1 else { return nil }
        let plan = MagicMovePlan(from: frame.page, to: destination)
        guard !plan.pairs.isEmpty else { return nil }
        var poses = [UUID: StageTransform]()
        var indices = [UUID: Int]()
        for (index, layer) in frame.page.layers.enumerated() where !layer.hidden && !layer.kind.isAudio {
            guard Self.active(layer, at: frame) else { continue }
            poses[layer.id] = layer.playbackPose(at: frame.time, includeMotion: !frame.editing)
            indices[layer.id] = index
        }
        var pairs = [UUID: MagicMovePlan.Pair]()
        for pair in plan.pairs where poses[pair.source] != nil { pairs[pair.destination] = pair }
        guard !pairs.isEmpty else { return nil }
        self.poses = poses
        self.pairs = pairs
        sourceIndices = indices
        destinationID = destination.id
        previous = Self.frozen(frame)
    }

    static func active(_ layer: StageLayer, at frame: RenderFrame) -> Bool {
        frame.editing || (frame.time >= layer.start && (layer.duration <= 0 || frame.time < layer.start + layer.duration))
    }

    static func frozen(_ frame: RenderFrame) -> RenderFrame {
        var images = [UUID: NSImage]()
        var videos = [UUID: CGImage]()
        var game: NSImage?
        for layer in frame.page.layers where !layer.hidden && active(layer, at: frame) {
            switch layer.kind {
            case .image:
                if let id = layer.assetID, images[id] == nil { images[id] = frame.image(id) }
            case .video: videos[layer.id] = frame.video(layer.id)
            case .game: game = StageRenderer.gameImage(frame)
            default: break
            }
        }
        var result = frame
        result.previous = nil
        result.magicMove = nil
        result.transitionProgress = 1
        result.image = { [images] in images[$0] }
        result.video = { [videos] in videos[$0] }
        result.drawGame = nil
        if let game {
            result.drawGame = { _ in
                game.draw(in: StageRenderer.nativeRect, from: .zero, operation: .sourceOver, fraction: 1,
                          respectFlipped: true, hints: [.interpolation: NSImageInterpolation.medium])
            }
        }
        return result
    }
}

extension StageRenderer {
    /// 两个场景中的同一对象始终使用同一个插值框。先各自按原始层序合成，再做整页叠化，
    /// 避免原位残影、半透明对象变暗，以及前景被错误压到移动对象下面。
    static func drawMagicMove(_ frame: RenderFrame, in c: CGContext) -> Bool {
        guard frame.page.transition == .magicMove, frame.transitionProgress > 0, frame.transitionProgress < 1,
              let snapshot = frame.magicMove, snapshot.destinationID == frame.page.id else { return false }
        let easing = frame.page.transitionEasing ?? .linear
        let p = easing.sample(frame.transitionProgress)
        let duration = frame.page.transitionDuration
        let entered = max(0, frame.time - frame.transitionProgress * duration)
        var previousPoses = [UUID: StageTransform]()
        var nextPoses = [UUID: StageTransform]()
        var previousScales = [UUID: Double]()
        var nextScales = [UUID: Double]()
        var previous = snapshot.previous
        var next = frame
        for (index, layer) in frame.page.layers.enumerated() where !layer.hidden {
            guard let pair = snapshot.pairs[layer.id], let start = snapshot.poses[pair.source],
                  let oldIndex = snapshot.sourceIndices[pair.source], layer.start <= frame.time,
                  layer.duration <= 0 || layer.start + layer.duration > entered else { continue }
            let old = previous.page.layers[oldIndex]
            // 延迟入场或手动触发的目标从显示时开始移动，避免触发瞬间跳到轨迹中段。
            // 退场早于转场结束时保留最后姿态，防止仍在淡出的旧对象闪回起点。
            let delay = max(0, layer.start - entered)
            guard delay < duration else { continue }
            let progress = delay > 0 ? easing.sample((frame.time - layer.start) / (duration - delay)) : p
            let time = layer.duration > 0 ? min(frame.time, layer.start + layer.duration) : frame.time
            let end = layer.playbackPose(at: time)
            let pose = MagicMovePlan.pose(from: start, to: end, progress: progress)
            previousPoses[pair.source] = pose
            nextPoses[layer.id] = pose
            // 两段不同文案移到同一个框内时，整页叠化会把字形压在一起。
            // 先淡出旧字，再在同一条运动轨迹上显出新字。保持原文时连续插值。
            if old.kind == .text && layer.kind == .text && old.text != layer.text {
                let outgoing = max(0, 1 - progress / 0.46)
                let incoming = max(0, 1 - (1 - progress) / 0.46)
                previousPoses[pair.source]?.opacity *= outgoing * outgoing * (3 - 2 * outgoing)
                nextPoses[layer.id]?.opacity *= incoming * incoming * (3 - 2 * incoming)
            }
            let oldScale = previous.editing ? 1 : old.beatRenderScale
            if oldScale != layer.beatRenderScale {
                let scale = oldScale + (layer.beatRenderScale - oldScale) * progress
                previousScales[pair.source] = scale
                nextScales[layer.id] = scale
            }
            // 文字尺寸独立于文字框。相同文本改变字号时，两侧也共用插值字号，避免双重字形。
            if layer.kind == .text && old.kind == .text && old.text == layer.text && old.fontSize != layer.fontSize {
                let size = old.fontSize + (layer.fontSize - old.fontSize) * progress
                previous.page.layers[oldIndex].fontSize = size
                next.page.layers[index].fontSize = size
            }
            if old.kind == layer.kind, layer.kind == .image || layer.kind == .video,
               old.assetID == layer.assetID, old.crop != layer.crop, old.crop.valid, layer.crop.valid {
                func blend(_ a: Double, _ b: Double) -> Double { a + (b - a) * progress }
                let crop = StageCrop(left: blend(old.crop.left, layer.crop.left), top: blend(old.crop.top, layer.crop.top),
                                     right: blend(old.crop.right, layer.crop.right), bottom: blend(old.crop.bottom, layer.crop.bottom))
                previous.page.layers[oldIndex].crop = crop
                next.page.layers[index].crop = crop
            }
        }
        guard !previousPoses.isEmpty else { return false }
        drawPage(previous, c, poseOverrides: previousPoses, scaleOverrides: previousScales)
        c.saveGState()
        c.setAlpha(p)
        c.beginTransparencyLayer(in: nativeRect, auxiliaryInfo: nil)
        // 每张单独上屏时都垫黑底，透明背景的本页在终点也必须与正常渲染一致。
        c.setFillColor(NSColor.black.cgColor)
        c.fill(nativeRect)
        drawPage(next, c, poseOverrides: nextPoses, scaleOverrides: nextScales)
        c.endTransparencyLayer()
        c.restoreGState()
        return true
    }
}
