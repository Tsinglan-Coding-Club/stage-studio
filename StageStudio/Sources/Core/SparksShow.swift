import Foundation

/// 《星火合奏》是普通的可编辑演出。页面、母版、触发器、混音和难度不用特殊的放映代码。
extension ExampleShow {
    static func makeSparks(assets: StudioAssets, english: Bool) throws -> StageProject {
        func words(_ zh: String, _ en: String) -> String { english ? en : zh }
        let name = words("星火合奏", "Sparks in Concert")
        var (game, media) = try makeHotpot(assets: assets)
        if english, let source = game.game { game.game = try englishGame(source) }
        guard let song = game.musicLayer?.assetID else { throw StudioError.invalid(L("示例缺少伴奏。", "No backing track in the sample.")) }
        let sky = try assets.importFile(StudioResources.artwork("spark-sky"), as: .image)
        let note = try assets.importFile(StudioResources.artwork("spark-note"), as: .image)
        let star = try assets.importFile(StudioResources.artwork("spark-star"), as: .image)
        let piano = try assets.importFile(StudioResources.overture, as: .music)
        let chime = try assets.importFile(StudioResources.media("Music/spark.wav"), as: .sound)
        media += [sky, note, star, piano, chime]
        let background = StageLayer(kind: .image, name: words("城市天际线", "City skyline"),
                                    assetID: sky.id, transform: .full, locked: true)
        let master = SlideMaster(name: words("星空剧场", "Starlight Theatre"), background: "#17172F", layers: [background])
        func text(_ value: String, _ title: String, x: Double, y: Double, width: Double, size: Double,
                  color: String, display: Bool = false) -> StageLayer {
            var layer = StageLayer(kind: .text, name: title,
                transform: .init(x: x, y: y, width: width, height: size * 1.59),
                text: value, color: color, fontSize: size,
                fontName: display ? (english ? "Baskerville-Bold" : "STSongti-SC-Black") :
                    (english ? "AvenirNext-Medium" : "PingFangSC-Medium"), bold: display)
            layer.textDetails = TextDetails(anchor: .middle)
            return layer
        }
        let mainStyle = ShowTextStyle(name: words("金色标题", "Golden title"), from:
            text("", "", x: 0, y: 0, width: 1340, size: english ? 133 : 161, color: "#FFE8B0", display: true))
        let partStyle = ShowTextStyle(name: words("幕次小标", "Act label"), from:
            text("", "", x: 0, y: 0, width: 1300, size: english ? 34 : 36, color: "#FFAE7E"))
        func heading(_ value: String, x: Double, y: Double = 362, width: Double = 1420) -> StageLayer {
            var layer = text(value, words("主标题", "Title"), x: x, y: y, width: width, size: 130, color: "#FFE8B0", display: true)
            mainStyle.apply(to: &layer)
            return layer
        }
        func label(_ value: String, x: Double, at y: Double = 202) -> StageLayer {
            var layer = text(value, words("幕次", "Act"), x: x, y: y, width: 1190, size: 36, color: "#FFAE7E")
            partStyle.apply(to: &layer)
            return layer
        }
        func seal(x: Double, y: Double, size: Double) -> StageLayer {
            var layer = StageLayer(kind: .image, name: words("铜制音符", "Brass note"), assetID: note.id,
                                   transform: .init(x: x, y: y, width: size, height: size))
            layer.magicKey = "brass"
            return layer
        }
        func glint(_ x: Double, _ y: Double, size: Double, key: String) -> StageLayer {
            var layer = StageLayer(kind: .image, name: words("星芒", "Spark") + " " + key, assetID: star.id,
                                   transform: .init(x: x, y: y, width: size, height: size))
            layer.magicKey = key
            return layer
        }
        func bell(at time: Double, pan: Double) -> StageLayer {
            var layer = StageLayer(kind: .sound, name: pan < 0 ? words("星铃 · 左", "Chime · Left") : words("星铃 · 右", "Chime · Right"),
                                   assetID: chime.id, start: time, volume: 0.48)
            layer.mix = ChannelMix(pan: pan)
            return layer
        }
        let captions = SubtitleStyle(fontSize: 50, bold: false, color: "#FFF5DD",
                                     background: "#0C1128", backgroundOpacity: 0.84, margin: 60)
        var invitation = text(words("夜深了，谁还在唱歌？", "Who’s singing after dark?"),
                              words("演员应答", "Actor’s answer"), x: 835, y: 532, width: 1330, size: 55, color: "#FFEED8")
        invitation.animationTrigger = AnimationTrigger(kind: .manual, step: 1)
        invitation.entrance = .rise
        invitation.motionDuration = 0.8
        var overture = StageLayer(kind: .music, name: words("钢琴序曲", "Piano overture"), assetID: piano.id,
                                  volume: 0.66, fadeIn: 0.65)
        let opening = StagePage(name: words("开场 · 天际", "Overture · Skyline"),
            layers: [
                seal(x: 1928, y: 383, size: 683), glint(1520, 258, size: 104, key: "a"),
                glint(2280, 525, size: 83, key: "b"), label(words("第 一 幕    ·    夜 曲", "ACT I     •     NOCTURNE"), x: 835),
                heading(name, x: 835), invitation, overture
            ],
            notes: words("听第一句钢琴。等演员抬头按 N，让问句升起。听到回答后按 →，留意铜制音符的位置。",
                         "On the first piano phrase, wait for the actor to look up. Press N for the question. Advance with → and follow the brass note."),
            masterID: master.id, stageCues: [
                StageCue(time: 2.5, text: words("演员抬头，按 N 出问句", "Look up, then press N"), kind: .cast),
                StageCue(time: 8, text: words("听到应答后切页", "Advance on the reply"), kind: .video)
            ])
        overture.id = UUID()
        overture.continueMusic = true
        overture.name = words("钢琴序曲 · 续播", "Piano overture · Continue")
        overture.trimStart = 8
        let answer = StageCue(time: 3.2, text: words("捧起星光", "Lift the light"), leadTime: 2, kind: .cast)
        var light = glint(885, 518, size: 115, key: "a")
        let origin = light.transform
        let mid = StageTransform(x: 1045, y: 245, width: 131, height: 131, rotation: 50)
        let end = StageTransform(x: 2200, y: 152, width: 92, height: 92, rotation: 133)
        light.keyframes = [
            .init(time: 0, transform: origin),
            .init(time: 2.8, transform: mid, curve: .easeInOut, path: LayerPath(dx1: 250, dy1: 160, dx2: -206, dy2: -130)),
            .init(time: 6.3, transform: end, curve: .init(x1: 0.25, y1: 0.04, x2: 0.29, y2: 1),
                  path: LayerPath(dx1: 140, dy1: -170, dx2: -295, dy2: -14))
        ]
        var answeringLight = glint(1940, 536, size: 98, key: "c")
        answeringLight.entrance = .zoom
        answeringLight.animationTrigger = AnimationTrigger(kind: .stageCue, cueID: answer.id)
        let response = StagePage(name: words("一颗星 · 应答", "A Star Answers"),
            layers: [
                seal(x: 565, y: 363, size: 610), light, glint(308, 565, size: 72, key: "b"),
                label(words("第 一 幕    ·    回 声", "ACT I     •     ECHO"), x: 1710),
                heading(words("一颗星的回声", "A Star Replies"), x: 1710), answeringLight, overture,
                bell(at: 1.65, pan: -0.64), bell(at: answer.time, pan: 0.64)
            ],
            transition: .magicMove, transitionDuration: 1.45, transitionEasing: .easeInOut,
            notes: words("静听左右两声星铃。第二声时，演员捧起双手。右侧的星芒与提示同时出现。最后一句字幕结束后切页。",
                         "Listen for a chime on each side. On the second, cup both hands as the spark appears. Advance after the final caption."),
            masterID: master.id, mixVolume: 0.89,
            subtitleTrack: .init(items: [
                .init(start: 1.5, end: 3.15, text: words("我在这里。", "I’m here.")),
                .init(start: 3.2, end: 6, text: words("把手拢起来，听见了吗？", "Cup your hands. Can you hear it?")),
                .init(start: 6.1, end: 9.1, text: words("那是小小的火，正在跳舞。", "A little flame is dancing."))
            ], style: captions), stageCues: [answer, StageCue(time: 9.2, text: words("进入拍手段", "Move to the clapping passage"), kind: .video)])
        var pulse = seal(x: 1940, y: 374, size: 576)
        pulse.beatMotion = BeatMotion(effect: .scale, strength: 0.21, interval: .beat, accent: true)
        var left = glint(1560, 466, size: 127, key: "a")
        left.beatMotion = BeatMotion(effect: .bounce, strength: 0.52, interval: .twoBeats)
        var right = glint(2280, 247, size: 109, key: "b")
        right.beatMotion = BeatMotion(effect: .sway, strength: 0.8, interval: .eighth)
        var music = StageLayer(kind: .music, name: words("拍手练习 · 140 BPM", "Clap practice · 140 BPM"),
                               assetID: song, volume: 0.62, fadeIn: 0.2, fadeOut: 0.6)
        music.musicBPM = 140; music.musicFirstBeat = 0.4
        var prompt = text(words("一  ·  二  ·  三  ·  四", "ONE     TWO     THREE     FOUR"),
                          words("四拍口令", "Count to four"), x: 824, y: 532, width: 1300, size: 52, color: "#FFF5E2")
        prompt.animationTrigger = AnimationTrigger(kind: .music, musicTime: 0.4 + 4 * 60.0 / 140)
        prompt.entrance = .fade; prompt.motionDuration = 0.24
        let claps = StagePage(name: words("起拍 · 脉动", "Find the Pulse"),
            layers: [pulse, left, right, label(words("第 二 幕    ·    星 火", "ACT II     •     SPARK"), x: 824),
                     heading(words("跟我拍一拍", "Clap with Me"), x: 824), prompt, music],
            transition: .dissolve, transitionDuration: 0.36,
            notes: words("铜制音符每拍放大一次。第二小节带大家拍手，数够四小节再切到游戏页。",
                         "The note pulses on each beat. Lead the clapping from bar two. Count four bars before advancing to the game."),
            masterID: master.id,
            stageCues: [
                StageCue(time: 0.4 + 4 * 60.0 / 140, text: words("领拍四小节", "Lead four bars"), kind: .cast),
                StageCue(time: 0.4 + 20 * 60.0 / 140, text: words("切入游戏", "Go to the game"), kind: .video)
            ])
        game.name = words("合奏 · 节奏火锅", "Ensemble · Hot Pot Rhythm")
        game.advance = .gameResult; game.transition = .cut
        for index in game.layers.indices {
            game.layers[index].name = game.layers[index].kind == .game ? words("节奏火锅", "Hot Pot Rhythm") : words("合奏伴奏", "Ensemble backing")
        }
        game.notes = words("按 J、K、L 试玩三声部。开局后等预备小节结束再跟拍。按 B 遮幕，检查当前页和观众输出，再按 B 恢复。",
                           "Play three parts with J, K and L. Start once and wait for the count-in. Press B to compare the current slide with blackout, then B to return.")
        var levels = try DifficultyDraft(page: game, duration: assets.musicDuration(on: game))
        let regular = levels.activeID
        try levels.rename(words("合奏", "Ensemble"))
        try levels.add(.beginner)
        try levels.rename(words("入门", "Beginner"))
        try levels.select(regular)
        try levels.add(.challenge)
        try levels.rename(words("挑战", "Challenge"))
        try levels.select(regular)
        game = try levels.result()
        var reprise = overture
        reprise.id = UUID()
        reprise.continueMusic = false
        reprise.name = words("尾声 · 钢琴", "Finale · Piano")
        reprise.trimStart = 21.0; reprise.fadeIn = 0.45
        let final = StagePage(name: words("尾声 · 万家灯火", "Finale · City Lights"),
            layers: [
                glint(394, 381, size: 216, key: "a"), glint(2166, 381, size: 216, key: "b"),
                label(words("尾 声    ·    共 鸣", "FINALE     •     RESONANCE"), x: 1280),
                heading(words("万家灯火", "A City Aglow"), x: 1280, width: 1550),
                text(words("每一双手，都点亮了一颗星。", "Every pair of hands lit a star."),
                     words("谢幕", "Bows"), x: 1280, y: 532, width: 1460, size: 53, color: "#FFEED8"),
                reprise
            ],
            transition: .dissolve, transitionDuration: 1.1, transitionEasing: .easeInOut,
            notes: words("保持最后一页。谢幕后按 B，再按 Esc 结束。", "Hold for bows. Press B and then Esc to end the show."),
            masterID: master.id, stageCues: [StageCue(time: 6, text: words("谢幕", "Bows"), kind: .cast)])
        let project = StageProject(title: name,
            acts: [ShowAct(name: words("第一幕", "Act I"), scenes: [StageScene(name: words("夜曲", "Nocturne"), pages: [opening, response])]),
                   ShowAct(name: words("第二幕", "Act II"), scenes: [StageScene(name: words("火光", "Firelight"), pages: [claps, game, final])])],
            assets: media, backupAssetID: sky.id, design: ShowDesign(masters: [master], textStyles: [mainStyle, partStyle]))
        try project.validateStructure()
        return project
    }
}
