import Foundation

/// 游戏对象使用内部剪贴板，持有来源工作池。复制后即使关闭原文档，图片和序列也仍可粘贴。
struct GameClipboard {
    let moduleID: String
    let object: GameObject
    let image: UUID?
    let artwork: URL?
    let assets: [StudioAsset]
    let source: PackageStore
    let actions: [GameAction]
    let bindings: [GameValueBinding]
}

extension EditorStore {
    var canCopyGameObject: Bool {
        guard editingGame, let item = gameSelection, let game = page.game else { return false }
        return game.imageID(item.id) != nil || gameModule?.builtInImageURL(item.id) != nil || !item.frames.isEmpty
    }
    func copiedGameObject() -> GameClipboard? {
        guard canCopyGameObject, let item = gameSelection, let game = page.game else { return nil }
        let direct = game.imageID(item.id)
        var ids = Set(item.frames)
        if let direct { ids.insert(direct) }
        let table = design
        return GameClipboard(moduleID:game.typeID,object:item,image:direct,artwork:gameModule?.builtInImageURL(item.id),
                             assets:project.assets.filter { ids.contains($0.id) },source:assets.store,
                             actions:table.actions.filter { $0.target == item.id },
                             bindings:table.bindings.filter { $0.target == item.id })
    }
    func pasteGameObject(_ copy: GameClipboard) throws {
        guard editingGame, player == nil, var game = page.game, copy.moduleID == game.typeID,
              !page.layers.contains(where: { $0.kind == .game && $0.locked }) else {
            throw StudioError.invalid(L("请在相同类型的游戏内粘贴图层。", "Paste the layer into a game of the same type."))
        }
        var merged = copy.source === assets.store ? copy.assets : try assets.store.mergeAssets(from:copy.source,assets:copy.assets)
        let remap = Dictionary(uniqueKeysWithValues:zip(copy.assets,merged).map { ($0.id,$1.id) })
        var item = copy.object
        item.id = "image." + UUID().uuidString
        item.custom = true
        item.locked = false
        item.frames = item.frames.compactMap { remap[$0] }
        var visuals = design
        let names = Set(visuals.objects.map(\.name))
        var index = 1
        repeat {
            item.name = copy.object.name + L(" 副本", " copy") + (index == 1 ? "" : " \(index)")
            index += 1
        } while names.contains(item.name)
        let offset = Double(min(10,index-1))*28
        item.pose.x = max(0,min(2560,item.pose.x + offset))
        item.pose.y = max(0,min(800,item.pose.y + offset))
        if let asset = copy.image.flatMap({ remap[$0] }) {
            game.images[item.id] = asset
        } else if let original = copy.artwork {
            let imported = try assets.importFile(original,as:.image)
            merged.append(imported)
            game.images[item.id] = imported.id
        }
        visuals.objects.append(item)
        for var action in copy.actions {
            action.id = UUID(); action.target = item.id
            visuals.actions.append(action)
        }
        for var binding in copy.bindings {
            binding.id = UUID(); binding.target = item.id
            visuals.bindings.append(binding)
        }
        guard item.frames.count == copy.object.frames.count, visuals.valid else {
            throw StudioError.invalid(L("无法完整粘贴图层。请检查帧序列和图层数量。", "Couldn’t paste the entire layer. Check the frame sequence and the number of layers."))
        }
        game.visuals = visuals
        updateGame(game,media:merged)
        selectGameObject(item.id)
        info = L("已粘贴“\(item.name)”", "Pasted “\(item.name)”")
    }
}
