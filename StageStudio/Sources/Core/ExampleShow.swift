import Foundation

enum ExampleShow {
    static func makeGame(_ module: GameModule, template: GameTemplate, assets: StudioAssets) throws -> (StagePage, [StudioAsset]) {
        var game = try module.makeDocument(template: template.id)
        var originals = [URL:StudioAsset]()
        for item in game.resolvedVisuals(module).objects {
            guard let source = module.builtInImageURL(item.id) else { continue }
            if originals[source] == nil { originals[source] = try assets.importFile(source,as:.image) }
            if game.templateImages == nil { game.templateImages = [:] }
            game.templateImages?[item.id] = originals[source]?.id
        }
        var page = StagePage(name: template.name, background: "#20151F",
                             layers: [StageLayer(kind: .game, name: template.name, transform: .full)],
                             game: game, transition: .dissolve)
        var media = originals.values.sorted { $0.name < $1.name }
        if let filename = template.musicFile {
            var music = try assets.importFile(StudioResources.media("Music/" + filename), as: .music)
            if let displayName = template.musicDisplayName { music.name = displayName }
            media.append(music)
            page.layers.append(StageLayer(kind: .music, name: template.name + " · 伴奏", assetID: music.id, volume: 0.65))
        }
        page.notes = module.defaultPageNotes
        return (page, media)
    }
    /// 演出示例明确使用拍掌火锅，不依赖模块或模板的菜单顺序。
    static func makeHotpot(assets: StudioAssets) throws -> (StagePage, [StudioAsset]) {
        let module = try GameRegistry.standard.require(ClapGameModule.typeID)
        guard let template = module.templates.first(where: { $0.id == "hotpot" }) else {
            throw StudioError.invalid(L("未找到拍掌模板。", "Missing clap template."))
        }
        return try makeGame(module, template: template, assets: assets)
    }
    static func make(assets: StudioAssets) throws -> StageProject {
        var media: [StudioAsset] = []
        func art(_ name: String, _ label: String) throws -> StageLayer {
            let asset = try assets.importFile(StudioResources.artwork(name), as: .image)
            media.append(asset)
            return StageLayer(kind: .image, name: label, assetID: asset.id, transform: .full, locked: true)
        }
        func title(_ text: String, name: String, x: Double, y: Double, width: Double, size: Double, color: String = "#FFEDC6", small: Bool = false, left: Bool = false) -> StageLayer {
            let height = size * 1.52
            return StageLayer(kind: .text, name: name, transform: .init(x: x, y: y, width: width, height: height),
                              text: text, color: color, fontSize: size,
                              fontName: small ? "PingFangSC-Medium" : "STSongti-SC-Black",
                              bold: !small, alignment: left ? .left : .center, entrance: .rise, motionDuration: small ? 1.15 : 0.85)
        }
        var cover = StagePage(name: "序曲 · 主音归来", layers: [
            try art("overture", "夜色舞台"),
            title("互  动  音  乐  剧", name: "剧种", x: 1280, y: 209, width: 1200, size: 38, color: "#E3C393", small: true),
            title("主音归来", name: "剧名", x: 1280, y: 401, width: 1420, size: 192),
            title("T H E   R E T U R N   O F   T H E   T O N I C", name: "英文副题", x: 1280, y: 535, width: 1600, size: 25, color: "#DABC88", small: true)
        ], transition: .dissolve, notes: "开场定帧。演员入场后，听舞台提示进入下一页。")
        var night = StagePage(name: "夜色中的琴声", layers: [
            try art("prologue", "月夜钢琴"),
            title("第 一 幕    /    序 章", name: "幕次", x: 688, y: 242, width: 1030, size: 40, color: "#C0D7ED", small: true, left: true),
            title("琴声从哪里来？", name: "台词", x: 788, y: 400, width: 1230, size: 130, left: true),
            title("夜深了，最后一个音还没有回家。", name: "旁白", x: 740, y: 535, width: 1130, size: 47, color: "#DFE8F7", small: true, left: true)
        ], transition: .dissolve, notes: "接第一段旁白。等角色走至台口，再切到第二幕。")
        // 两张相邻页续播同一段序曲。直接从第二页排练时使用保存的八秒入点。
        let prelude = try assets.importFile(StudioResources.overture, as: .music)
        let movie = try assets.importFile(StudioResources.nocturne, as: .video)
        media.append(contentsOf:[prelude,movie])
        cover.layers.append(StageLayer(kind:.music, name:"序曲 · 月下的琴声", assetID:prelude.id, volume:0.66,fadeIn:0.8))
        cover.notes = "序曲起。演员入场后，手动切到月夜。下一页继续同一首音乐。"
        night.layers[0].kind = .video
        night.layers[0].assetID = movie.id
        night.layers[0].name = "月夜钢琴 · 循环动画"
        night.layers[0].loop = true
        night.layers[0].volume = 0
        night.layers[2].entrance = .fade
        night.layers[3].start = 0.65
        let continuation = StageLayer(kind:.music, name:"序曲 · 续播", assetID:prelude.id,trimStart:8,volume:0.66,fadeOut:1.2,continueMusic:true)
        night.layers.append(continuation)
        night.advance = .musicPosition
        night.advanceAt = 30.5
        night.advanceTrackID = continuation.id
        night.notes = "接第一段旁白。音乐到 00:30.5 自动进入第二幕。演员未就位时，按“手动接管”。"
        let initial = night.layers[0].transform
        var zoom = initial; zoom.width *= 1.06; zoom.height *= 1.06
        night.layers[0].keyframes = [.init(time: 0, transform: initial), .init(time: 18, transform: zoom)]
        let kitchen = StagePage(name: "锅里的节拍", layers: [
            try art("interlude", "暖色厨房"),
            title("第 二 幕    /    合 奏", name: "幕次", x: 704, y: 230, width: 1050, size: 40, color: "#F3BF75", small: true, left: true),
            title("锅里的节拍", name: "场景名", x: 740, y: 400, width: 1120, size: 155, left: true),
            title("听一听，再一起拍手。", name: "互动提示", x: 740, y: 550, width: 1120, size: 51, small: true, left: true)
        ], transition: .dip, notes: "确认手柄或键盘就绪。下一页从零播放伴奏。")
        var (game, music) = try makeHotpot(assets: assets)
        media += music
        game.advance = .gameResult
        game.notes = "A、B、C 共用一次启动。第 22 小节依次接奏，第四拍合拍。结算停留，听舞台提示再进入尾声。"
        game.game?.policies[GameResult.aborted.rawValue] = Settlement(screen: .stage, audio: .fade, timing: .manual, action: .hold)
        game.game?.policies[GameResult.unstarted.rawValue] = Settlement(message: "一起再试一次", timing: .manual, action: .hold)
        let finale = StagePage(name: "尾声 · 共鸣", layers: [
            try art("finale", "金色华幕"),
            title("尾    声", name: "幕次", x: 1280, y: 235, width: 930, size: 44, small: true),
            title("回到主音", name: "谢幕标题", x: 1280, y: 413, width: 1460, size: 170),
            title("每一个声音，都找到了自己的位置。", name: "旁白", x: 1280, y: 562, width: 1450, size: 41, small: true)
        ], transition: .dissolve, transitionDuration: 1.2, notes: "恢复剧情。按 B 遮幕，再按 Esc 返回编辑。")
        let project = StageProject(title: "主音归来", acts: [
            ShowAct(name: "第一幕", scenes: [StageScene(name: "序章", pages: [cover, night])]),
            ShowAct(name: "第二幕", scenes: [StageScene(name: "厨房合奏", pages: [kitchen, game]), StageScene(name: "尾声", pages: [finale])])
        ], assets: media, backupAssetID: media.first { $0.name == "prologue.svg" }?.id)
        try project.validateStructure()
        return project
    }
}
