import Foundation

extension ExampleShow {
    /// 英文版只从内置母版新建。沿用原页和图层的编号，保留音乐续播、标记与素材引用。
    static func makeEnglish(assets: StudioAssets) throws -> StageProject {
        var show = try make(assets: assets)
        let pages = show.pages
        guard show.acts.map({ $0.scenes.map { $0.pages.count } }) == [[2], [2, 1]],
              pages.map({ $0.layers.map(\.kind) }) == [
                [.image, .text, .text, .text, .music], [.video, .text, .text, .text, .music],
                [.image, .text, .text, .text], [.game, .music], [.image, .text, .text, .text]
              ], let source = pages[3].game else {
            throw StudioError.invalid(L("内置示例的页面或图层已改变。", "The built-in sample’s slides or layers have changed."))
        }

        // 四张剧情页共用排版。左右对齐、入场时刻、色彩和字重均继承母版。
        func lettering(_ layer: inout StageLayer, _ name: String, _ text: String,
                       y: Double, width: Double, size: Double, tracking: Double = 0) {
            layer.name = name
            layer.text = text
            layer.fontName = layer.bold ? "Baskerville-Bold" : "AvenirNext-Medium"
            layer.fontSize = size
            layer.textDetails = TextDetails(tracking: tracking, anchor: .middle)
            layer.transform = StageTransform(x: layer.alignment == .left ? 176 + width / 2 : 1280,
                                             y: y, width: width, height: size * 1.5)
            layer.entrance = .fade
        }

        show.title = "The Return of the Tonic"
        var cover = pages[0]
        cover.name = "Overture"
        cover.notes = "Enter on the opening piano phrase. Advance as the actor turns to listen, around 0:08. The overture continues."
        cover.layers[0].name = "Night Stage"
        lettering(&cover.layers[1], "Genre", "AN INTERACTIVE MUSICAL", y: 208, width: 780, size: 35, tracking: 7)
        lettering(&cover.layers[2], "Show Title", show.title, y: 356, width: 1536, size: 122)
        lettering(&cover.layers[3], "Invitation", "Can you clap a lost note home?", y: 495, width: 800, size: 42)
        cover.layers[4].name = "Overture · Moonlit Piano"

        var night = pages[1]
        night.name = "Piano at Midnight"
        night.notes = "Step downstage for the last line. Act II starts automatically at 0:30.5 in the overture. Use Take Control if the cast needs more time."
        night.transition = .curtain
        night.transitionDuration = 0.9
        night.transitionEasing = .easeInOut
        night.layers[0].name = "Moonlit Piano · Loop"
        lettering(&night.layers[1], "Act", "ACT I   /   PROLOGUE", y: 227, width: 680, size: 36, tracking: 6)
        lettering(&night.layers[2], "Dialogue", "Who’s playing?", y: 370, width: 928, size: 118)
        lettering(&night.layers[3], "Narrator", "One last note can’t find its way home.", y: 510, width: 912, size: 46)
        night.layers[4].name = "Overture · Continuation"

        var kitchen = pages[2]
        kitchen.name = "The Pot Keeps Time"
        kitchen.notes = "Check the three controllers or J, K and L. The cast raises both hands. Advance on the nod to start the backing track."
        kitchen.transition = .wipe
        kitchen.transitionDirection = .right
        kitchen.transitionDuration = 0.65
        kitchen.transitionEasing = .easeInOut
        kitchen.layers[0].name = "Kitchen by Lamplight"
        lettering(&kitchen.layers[1], "Act", "ACT II   /   ENSEMBLE", y: 227, width: 680, size: 36, tracking: 6)
        lettering(&kitchen.layers[2], "Scene Title", kitchen.name, y: 370, width: 1280, size: 119)
        lettering(&kitchen.layers[3], "Clap Cue", "Listen first. Then clap along.", y: 510, width: 960, size: 50)

        var round = pages[3]
        round.name = "Hot Pot Rhythm"
        round.notes = "After the first beat, one clap starts all three parts. In bar 22, A, B and C take one beat each. Clap together on four. Hold the result until the cue for bows."
        round.transition = .cut
        round.transitionDuration = 0
        round.layers[0].name = round.name
        round.layers[1].name = "Hot Pot Rhythm · Backing Track"
        round.game = try englishGame(source)
        round.game?.policies[GameResult.unstarted.rawValue]?.message = "Let’s try again together"

        var finale = pages[4]
        finale.name = "Home at Last"
        finale.notes = "Let the last line land. Bow together. Press B for blackout, then Esc to return to the editor."
        finale.transition = .iris
        finale.transitionDuration = 1
        finale.transitionEasing = .easeOut
        finale.layers[0].name = "Golden Curtain"
        lettering(&finale.layers[1], "Act", "FINALE", y: 213, width: 520, size: 36, tracking: 7)
        lettering(&finale.layers[2], "Curtain Call", finale.name, y: 378, width: 1190, size: 150)
        lettering(&finale.layers[3], "Narrator", "You clapped the last note home.", y: 534, width: 930, size: 46)

        show.acts[0].name = "Act I"
        show.acts[0].scenes[0].name = "Prologue"
        show.acts[0].scenes[0].pages = [cover, night]
        show.acts[1].name = "Act II"
        show.acts[1].scenes[0].name = "Kitchen Ensemble"
        show.acts[1].scenes[0].pages = [kitchen, round]
        show.acts[1].scenes[1].name = "Finale"
        show.acts[1].scenes[1].pages = [finale]
        try show.validateStructure()
        return show
    }

    /// 只用于新建的内置模板。名称按对象编号配对，事件目标、分谱和素材槽编号保持不变。
    static func englishGame(_ game: GameDocument) throws -> GameDocument {
        let clap = ClapGameModule()
        guard game.typeID == clap.id, clap.templates.contains(where: { $0.id == game.templateID }) else { return game }
        var copy = game
        var config = try game.settings.read(RhythmConfig.self)
        config.cueLanguage = .english
        copy.settings = try .storing(config)
        copy.visuals = englishBuiltInObjects(game.resolvedVisuals(clap))
        return copy
    }

    /// 只翻译内置对象名称，不修改自建层、观众提示、谱面或素材。
    static func englishBuiltInObjects(_ original: GameVisuals) -> GameVisuals {
        var visuals = original
        for index in visuals.objects.indices where !visuals.objects[index].custom {
            if let name = englishObjectNames[visuals.objects[index].id] {
                visuals.objects[index].name = name
            }
        }
        return visuals
    }

    private static let englishObjectNames: [String: String] = {
        var names = [
            "background": "Stage Background", "staff": "Player Staves", "flame": "Flame",
            "pot": "Pot", "broth": "Broth", "steam": "Steam", "splash": "Splash",
            "lights": "Team Accuracy · Staff Lights"
        ]
        for (i, part) in ["A", "B", "C"].enumerated() {
            let food = ["Tomato", "Shiitake", "Tofu"][i]
            names["marker.\(i)"] = "Combo & Marker \(part)"
            names["board.\(i)"] = "Cutting Board \(part)"
            names["ingredient.\(i)"] = "\(food) \(part)"
            names["knife.\(i)"] = "Cleaver \(part)"
            names["slice.\(i)"] = "\(food) Slice"
        }
        return names
    }()
}
