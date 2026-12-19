import AppKit

/// 游戏类型可提供静止画面中的实际位置。瞬时特效保留在图层列表中，但不拦截画布点击。
protocol GameLayerLayoutProvider {
    func layerLayout(_ game: GameDocument, context: GameContext, event: String?) -> GameLayerLayout
}

struct GameLayerLayout {
    var poses: [String: GameObject] = [:]
    var effects: Set<String> = []
    var related: [String: String] = [:]
    var inactive: Set<String> = []

    init() {}
    init(_ visuals: GameVisuals, hidden: Set<String>, state: String) {
        for item in visuals.objects {
            guard !hidden.contains(item.id), item.pose.opacity > 0,
                  item.states.isEmpty || item.states.contains(state) else {
                inactive.insert(item.id)
                continue
            }
            poses[item.id] = item
        }
    }
}

extension EditorStore {
    var gameLayout: GameLayerLayout {
        guard let game = page.game else { return GameLayerLayout() }
        guard let provider = gameModule as? GameLayerLayoutProvider else {
            return GameLayerLayout(design, hidden:game.hiddenSlots, state:gameState)
        }
        var context = assets.gameContext(page)
        context.selectedPlayer = gamePlayer
        context.previewState = gameState
        return provider.layerLayout(game, context:context, event:simulatedEvent)
    }
}

extension GameObject {
    /// 翻转与旋转都绕对象锚点进行。先求显示后的中心，再复用普通画布的定角缩放。
    var displayPose: StageTransform {
        var result = pose
        let offset = CanvasGeometry.rotate(
            .init(x:(pose.x-anchor.x)*(flipX ? -1 : 1), y:(pose.y-anchor.y)*(flipY ? -1 : 1)),
            degrees:pose.rotation)
        result.x = anchor.x + offset.x
        result.y = anchor.y + offset.y
        return result
    }
    func resizing(source: StageTransform, handle: CGPoint, delta: CGPoint, proportional: Bool) -> StageTransform {
        let transformed = CanvasGeometry.resize(displayPose,handle:handle,delta:delta,proportional:proportional)
        var copy = self
        copy.pose.width = transformed.width
        copy.pose.height = transformed.height
        var updated = source
        updated.width = transformed.width * source.width / pose.width
        updated.height = transformed.height * source.height / pose.height
        updated.x += transformed.x - copy.displayPose.x
        updated.y += transformed.y - copy.displayPose.y
        return updated
    }
}
