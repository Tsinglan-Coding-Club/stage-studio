import AppKit
import AVFoundation

/// 示范片由同一台 ShowPlayer 逐帧取出两个画面。演出中的观众屏不含示范片的操作说明。
@MainActor enum SparksFilm {
    private static let rate = 48_000
    private static let fps = 30
    private static let cuts = [0, 240, 528, 804, 1170, 1380]
    private static let views = [
        CGRect(x: 48, y: 89, width: 1408, height: 440),
        CGRect(x: 48, y: 592, width: 1408, height: 440)
    ]
    private static let ink = StageRenderer.color("#10151F")
    private static let rule = StageRenderer.color("#394253")
    private static let quiet = StageRenderer.color("#B6C2D8")
    private static let sky = StageRenderer.color("#91C5FF")
    private static let red = StageRenderer.color("#FF9283")
    private static let gold = StageRenderer.color("#F5C97F")
    private static let green = StageRenderer.color("#80DFB9")
    private typealias Input = (time: Double, player: Int)
    private struct Call {
        var title: String
        var english: String
        var key: String
        var instructions: [String]
        var translation: [String]
        init(_ title: String, _ english: String, _ key: String, _ instructions: [String], _ translation: [String]) {
            self.title = title; self.english = english; self.key = key
            self.instructions = instructions; self.translation = translation
        }
    }

    private static func call(_ index: Int, time: Double) -> Call {
        switch index {
        case 0 where time < 2.5:
            return Call("等演员抬头", "Stand by for the actor", "01   /   05",
                        ["钢琴先响。", "台上的问句还没出现。"],
                        ["The piano starts first.", "Wait for the actor’s cue."])
        case 0:
            return Call("让问句升起", "Reveal the question", "N",
                        ["按 N 触发第一组动画。", "问句出现，页面不变。"],
                        ["Press N to start the build.", "Stay on the current slide."])
        case 1 where time < 3.2:
            return Call("神奇移动", "Magic Move", "→",
                        ["右侧铜音符移到左侧。", "上一页的钢琴继续演奏。"],
                        ["The brass note crosses", "the stage. The piano", "continues uninterrupted."])
        case 1:
            return Call("双声道应答", "An answer in stereo", "L    /    R",
                        ["左、右各响一声星铃。", "星芒沿着曲线飞行。", "演员提示只在控制台。"],
                        ["Chimes sound on the left", "and right. A spark follows", "its path. Stage cues stay", "on the console."])
        case 2 where time >= 3 && time < 5.5:
            return Call("切到备用图", "Show the backup", "备用画面",
                        ["上方仍能看清节拍。", "下方只显示备用夜景。"],
                        ["Keep following the beat", "while the output holds", "the city skyline."])
        case 2:
            return Call("音乐带拍", "Follow the beat", "140   BPM",
                        ["铜音符逐拍放大。", "第二小节出现四拍口令。"],
                        ["The note pulses in time.", "The count appears", "in the second bar."])
        case 3 where time < 5.2:
            return Call("三人合奏", "Three-part rhythm", "J     K     L",
                        ["选用“合奏”难度。", "启动后等预备小节结束，", "再跟着各自的分谱拍手。"],
                        ["Start in Ensemble mode.", "Wait for the count-in,", "then clap each part."])
        case 3 where time < 8.5:
            return Call("紧急遮幕", "Blackout", "B",
                        ["观众输出切到黑场。", "操作员仍能看见游戏，", "音乐和判定继续运行。"],
                        ["The output goes black.", "The current slide, music", "and scoring continue."])
        case 3:
            return Call("恢复画面", "Return to live output", "B",
                        ["再次按 B 撤幕。", "两幅画面回到同一拍。"],
                        ["Press B again. Both views", "now show the same beat."])
        default:
            return Call("谢幕", "Take a bow", time >= 6.1 ? "B" : "→",
                        ["翻到尾声，等演员谢幕。", "最后按 B 遮幕。"],
                        ["Hold the finale for bows.", "Press B to black out."])
        }
    }

    private static func draw(_ player: ShowPlayer, frame: Int, into image: NSBitmapImageRep) throws {
        let context = NSGraphicsContext(bitmapImageRep: image)!.cgContext
        context.saveGState()
        context.translateBy(x: 0, y: 1080)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.restoreGraphicsState(); context.restoreGState() }
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: NSColor) {
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: x, y: y, width: w, height: h))
        }
        func line(_ text: String, _ x: CGFloat, _ center: CGFloat, size: CGFloat, width: CGFloat,
                  color: NSColor = .white, weight: NSFont.Weight = .medium, digits: Bool = false) {
            var fontSize = size
            func value() -> NSAttributedString {
                let font = digits ? NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: weight) :
                    NSFont.systemFont(ofSize: fontSize, weight: weight)
                return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
            }
            let length = value().size().width
            if length > width { fontSize *= width / length }
            let label = value()
            label.draw(at: .init(x: x, y: center - label.size().height / 2))
        }
        let page = player.index
        let time = Double(frame - cuts[page]) / Double(fps)
        let note = call(page, time: time)
        let output = player.frame()
        let current = player.currentSlideFrame()
        let kind = player.programKind()
        let tint = kind.isBlack ? red : kind == .slide ? green : gold
        let progress = Double(frame + 1) / Double(cuts.last!)
        rect(0, 0, 1920, 1080, ink)
        rect(1493, 43, 1, 984, rule)
        rect(48, 1054, 1824, 4, rule)
        rect(48, 1054, 1824 * progress, 4, sky)
        for cut in cuts.dropLast().dropFirst() {
            rect(48 + 1824 * Double(cut) / Double(cuts.last!) - 2, 1050, 4, 12, ink)
        }
        line("当前幻灯片    /    CURRENT SLIDE", 48, 50, size: 26, width: 580, color: sky, weight: .semibold)
        line(String(format: "%02d", page + 1) + "     " + player.page.name, 1125, 50, size: 26, width: 330)
        line("观众输出预览    /    OUTPUT PREVIEW", 48, 560, size: 26, width: 700, color: tint, weight: .semibold)
        let status = kind == .slide ? "本页实况" : kind.title
        line(status, 1311, 560, size: 26, width: 140, color: tint, weight: .semibold)
        for (i, picture) in [current, output].enumerated() {
            let area = views[i]
            rect(area.minX - 2, area.minY - 2, area.width + 4, area.height + 4, i == 0 ? rule : tint)
            context.saveGState()
            context.translateBy(x: area.minX, y: area.minY)
            StageRenderer.draw(picture, in: context, size: area.size)
            context.restoreGState()
        }
        let x: CGFloat = 1533, width: CGFloat = 338
        line(StudioProduct.name, x, 53, size: 24, width: width, color: sky, weight: .semibold)
        line("星火合奏", x, 123, size: 58, width: width, weight: .semibold)
        line("Sparks in Concert", x, 184, size: 30, width: width, color: quiet)
        rect(x, 240, width, 1, rule)
        line(note.key, x, 301, size: 41, width: width, color: tint, weight: .semibold)
        line(note.title, x, 377, size: 42, width: width, weight: .semibold)
        line(note.english, x, 437, size: 27, width: width, color: quiet)
        for (i, text) in note.instructions.enumerated() {
            line(text, x, 540 + CGFloat(i) * 46, size: 26, width: width)
        }
        for (i, text) in note.translation.enumerated() {
            line(text, x, 715 + CGFloat(i) * 37, size: 24, width: width, color: quiet)
        }
        rect(x, 910, width, 1, rule)
        line("双画面演示    /    REHEARSAL", x, 952, size: 20, width: width, color: quiet)
        line(studioTime(Double(frame)/Double(fps)) + "     /     00:46", x, 1006, size: 30, width: width, digits: true)
    }

    private static func inputs(_ game: GameDocument) throws -> [Input] {
        let rhythm = try RhythmEngine(config: game.settings.read(RhythmConfig.self), duration: 101)
        let start = rhythm.tempoMap.firstBeat + 0.01
        rhythm.press(player: 0, at: start)
        let end = Double(cuts[4] - cuts[3]) / Double(fps) - 0.22
        var inputs: [Input] = [(start, 0)]
        for (index, part) in rhythm.snapshot.players.enumerated() {
            for note in part.targets where note.requiresAttack && note.time < end {
                inputs.append((note.time, index))
            }
        }
        return inputs.sorted { $0.time == $1.time ? $0.player < $1.player : $0.time < $1.time }
    }

    /// 仅用于这个五页样本的离线配乐。第二页的续播位置与第一页切出时刻一致。
    /// 按原音频的 48 kHz 读取，不打开设备，节目遮幕不影响混音。
    private static func sound(_ editor: EditorStore, hits: [Input], game: GameDocument, folder: URL) throws {
        let total = cuts.last! * rate / fps
        var mix = [Float](repeating: 0, count: total * 2)
        let pages = editor.project.pages
        for (i, page) in pages.enumerated() {
            let base = cuts[i] * rate / fps
            let samples = (cuts[i + 1] - cuts[i]) * rate / fps
            let plan = try PlaybackPlan(page: page, assets: editor.assets)
            for cue in plan.cues {
                let buffer = try MediaDeck.decode(cue.url)
                guard buffer.format.sampleRate == Double(rate), buffer.format.channelCount == 2,
                      let audio = buffer.floatChannelData else { throw StudioError.invalid("示例源音乐格式已改变") }
                let length = Double(buffer.frameLength) / Double(rate)
                let timeline = MediaPlaybackPlan(cue: cue, sourceDuration: length)
                let pan = cue.mix.pan
                let volume = page.mixVolume ?? 1.0
                let start = Int((cue.start * Double(rate)).rounded())
                for sample in start..<samples {
                    let offset = Double(sample - start) / Double(rate)
                    guard let source = timeline.sourcePosition(at: offset) else { continue }
                    let read = Int((source * Double(rate)).rounded())
                    guard read >= 0, read < Int(buffer.frameLength) else { continue }
                    let level = timeline.gain(at: offset) * volume
                    let gain = Float(i == 1 && cue.kind == .music ? cue.volume * volume : level)
                    let n = (base + sample) * 2
                    mix[n] += audio[0][read] * gain * Float(min(1, 1 - pan))
                    mix[n + 1] += audio[1][read] * gain * Float(min(1, 1 + pan))
                }
            }
        }
        let clap = MediaDeck.makeClap()
        for hit in hits {
            let first = cuts[3] * rate / fps + Int((hit.time * Double(rate)).rounded())
            for i in 0..<Int(clap.frameLength) where first + i < total {
                let value = clap.floatChannelData![0][i] * Float(game.effectVolume)
                mix[(first + i) * 2] += value
                mix[(first + i) * 2 + 1] += value
            }
        }
        // 伴奏切歌处短淡变，尾声保留一秒余韵。
        for cut in [cuts[2], cuts[3], cuts[4], cuts[5]] {
            let at = cut * rate / fps
            let tail = cut == cuts[5] ? rate : rate / 12
            for i in 0..<tail {
                for c in 0...1 { mix[(at - 1 - i) * 2 + c] *= Float(i) / Float(tail) }
            }
        }
        let peak = mix.reduce(Float(0)) { max($0, abs($1)) }
        guard peak > 0.01 && peak.isFinite else { throw StudioError.invalid("离线音轨无效") }
        let scale = min(1, 0.85 / peak)
        for i in mix.indices { mix[i] *= scale }
        try mix.withUnsafeBytes { try Data($0).write(to: folder.appendingPathComponent("mix.f32")) }
    }

    static func render(in folder: URL) throws {
        let old = StudioLanguage.current
        defer { StudioLanguage.current = old }
        StudioLanguage.current = .chinese
        let editor = try EditorStore.blank()
        try editor.newSparksShow(english: false)
        let show = editor.project
        guard let game = show.pages[3].game else { throw StudioError.invalid("示例缺少游戏页") }
        let hits = try inputs(game)
        try sound(editor, hits: hits, game: game, folder: folder)
        let bitmap = StageRenderer.makeBitmap(size: CGSize(width: 1920, height: 1080))
        let bytes = Data(bytesNoCopy: bitmap.bitmapData!, count: bitmap.bytesPerRow * 1080, deallocator: .none)
        var time = 100.0
        let player = try ShowPlayer(project: show, assets: editor.assets, start: show.pages[0].id, mode: .show,
            silent: true, automated: false, factory: { SilentTransport(clock: { time }) }, clock: { time })
        defer { player.stop() }
        var cursor = 0, divergent = 0, black = 0
        let gameAnchor = 100.0 + Double(cuts[3]) / Double(fps)
        let stdout = FileHandle.standardOutput
        for n in 0..<cuts.last! {
            try autoreleasepool {
                time = 100.0 + Double(n) / Double(fps)
                if player.index == 3 {
                    while cursor < hits.count && gameAnchor + hits[cursor].time <= time {
                        player.press(player: hits[cursor].player, hostTime: gameAnchor + hits[cursor].time)
                        cursor += 1
                    }
                }
                player.tick()
                if n > 0 && cuts.contains(n) { player.next() }
                if n == 75 { player.advanceAnimation() }
                if [618, 693].contains(n) { player.toggleBackup() }
                if [960, 1059, 1353].contains(n) { player.toggleBlackout() }
                guard player.error == nil, player.index == cuts.lastIndex(where: { $0 <= n }) else {
                    throw StudioError.invalid(player.error ?? "示范片翻页时间不符")
                }
                if player.programKind() != .slide { divergent += 1 }
                if player.blackout {
                    guard !player.currentSlideFrame().blackout && player.frame().blackout else { throw StudioError.invalid("遮幕时缺少独立监看") }
                    black += 1
                }
                try draw(player, frame: n, into: bitmap)
                try stdout.write(contentsOf: bytes)
            }
        }
        player.stop()
        guard let log = player.log else { throw StudioError.invalid("缺少示范片的操作记录") }
        let correct = log.rows.filter { $0.category == "游戏事件" && $0.note.contains("拍掌命中") }.count
        guard log.accepted == hits.count, log.rejected == 0,
              correct == hits.count - 1,
              !log.rows.contains(where: { $0.category == "游戏事件" && $0.note.contains("漏拍") }),
              divergent > 240, black == 126, cursor == hits.count else {
            throw StudioError.invalid("演示回放有误。收到 \(log.accepted)/\(hits.count)，命中 \(correct)，差异 \(divergent) 帧，黑场 \(black) 帧。")
        }
        try log.csv().write(to: folder.appendingPathComponent("星火合奏演示.csv"), options: .atomic)
        fputs("星火合奏 · \(cuts.last!) 帧，差异 \(divergent) 帧，黑场 \(black) 帧，开局后命中 \(hits.count - 1) 次\n", stderr)
    }
}
