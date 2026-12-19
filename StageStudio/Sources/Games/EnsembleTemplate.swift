import Foundation
import CoreGraphics

/// 模板数据只负责舞台布局和事件编排。判定与分谱的时间由 RhythmEngine 统一提供。
enum EnsembleTemplate {
    static let colors = ["#FF9075", "#61E1CB", "#FFDA7C"]
    static let names = ["番茄", "香菇", "豆腐"]
    static let foods = ["tomato", "shiitake", "tofu"]
    static func lane(_ player: Int, count: Int) -> CGRect {
        let height = 660 / CGFloat(min(3, max(1, count)))
        return CGRect(x: 0, y: 96 + CGFloat(player) * height, width: 1828, height: height)
    }
    static func make(count: Int, neutral: Bool = false) -> GameVisuals {
        var visuals = GameVisuals()
        visuals.neutral = neutral
        let n = min(3, max(1, count))
        func add(_ id: String, _ name: String, _ x: Double, _ y: Double, _ width: Double, _ height: Double, player: Int? = nil,
                 ax: Double = 0.5, ay: Double = 0.5, lock: Bool = false) {
            let pose = StageTransform(x: x+width/2, y: y+height/2, width: width, height: height)
            visuals.objects.append(GameObject(id: id, name: name, pose: pose, locked: lock, anchorX: ax, anchorY: ay, player: player))
        }
        add("background", "舞台背景", 0, 0, 2560, 800, lock: true)
        add("staff", "玩家谱面", 0, 0, neutral ? 2560 : 1828, 800, lock: true)
        if !neutral {
            add("flame", "炉火", 2153, 662, 332, 66)
            add("pot", "锅身", 2078, 446, 480, 280)
            add("broth", "汤面", 2078, 446, 480, 280)
            add("steam", "热气", 2183, 255, 270, 214)
            add("lights", "全队正确率 · 五线谱灯", 2110, 22, 420, 184)
            visuals.bindings.append(GameValueBinding(metric: "teamAccuracy", target: "lights", property: .fill))
            visuals.actions.append(GameAction(event: "unison", target: "broth", motion: .ripple, duration: 0.65, curve: .easeOut))
        }
        for i in 0..<n {
            let suffix = ["A","B","C"][i], row = lane(i, count: n)
            let center = row.midY + 16
            add("marker.\(i)", "连击与标记 \(suffix)", 0, row.minY, 238, row.height, player: i)
            visuals.actions.append(GameAction(event:"press", target:"marker.\(i)", motion:.pulse, player:i, duration:0.16, curve:.easeOut))
            guard !neutral else { continue }
            let boardY = center + 15
            add("board.\(i)", "砧板 \(suffix)", 1844, boardY, 220, 54, player: i)
            add("ingredient.\(i)", "\(names[i]) \(suffix)", 1944, boardY - 62, 90, 90, player: i, ax: 0.5, ay: 0.9)
            add("knife.\(i)", "菜刀 \(suffix)", 1851, boardY - 71, 210, 104, player: i, ax: 72/210, ay: 43/104)
            visuals.actions.append(GameAction(event: "hit", target: "knife.\(i)", motion: .chop, player: i, duration: 0.186, angle: 26))
        }
        if !neutral {
            for i in 0..<n {
                let center = lane(i, count: n).midY + 16
                add("slice.\(i)", "\(names[i])切片", 1960, center-38, 78, 78, player: i)
                visuals.actions.append(GameAction(event:"hit", target:"slice.\(i)", motion:.flight, player:i,
                                                  delay:0.045, duration:0.50, angle:300))
            }
            add("splash", "汤花", 2126, 460, 384, 142)
            // 汤花与合拍波纹都从实际入锅时刻起算，延迟只表示额外等待。
            visuals.actions.append(GameAction(event:"hit", target:"splash", motion:.particles, duration:0.25))
        }
        return visuals
    }
    static func artwork(_ key: String) -> String? {
        switch key {
        case "pot": return "night-cauldron"
        case "broth": return "night-broth"
        default: break
        }
        guard let i = Int(key.split(separator: ".").last ?? ""), foods.indices.contains(i) else { return nil }
        if key.hasPrefix("board.") { return "ensemble/board" }
        if key.hasPrefix("knife.") { return "ensemble/knife" }
        if key.hasPrefix("ingredient.") { return "ensemble/" + foods[i] }
        if key.hasPrefix("slice.") { return "ensemble/" + foods[i] + "-cut" }
        return nil
    }
    static func makeScore(relay: Bool) -> RhythmConfig {
        var config = RhythmConfig()
        config.bpm = 140; config.firstBeat = 0.4; config.bars = 24
        config.simultaneousStart = !relay
        config.victoryRule = .anyPlayer; config.maxMistakes = 24; config.minimumAccuracy = 0
        for (index, bar) in HotpotLead.bars.enumerated() {
            for note in bar {
                config.melody.append(.init(beat:.init(numerator:index*8+note.slot,denominator:2),
                                           duration:.init(numerator:note.length,denominator:2),
                                           midiPitch:note.midi,velocity:88))
            }
        }
        let q = RhythmNote(), e = RhythmNote(denominator: 8), r = RhythmNote(isRest: true)
        let h = RhythmNote(denominator: 2), s = RhythmNote(denominator:16)
        let dotted = RhythmNote(denominator:8, dots:1)
        let tie = RhythmNote(tieToNext: true)
        let motifs: [[[RhythmNote]]] = [
            [[q,e,e,r,q],[e,e,q,q,r],[q,dotted,s,tie,q],[e,s,s,q,r,q]],
            [[r,q,q,e,e],[q,e,e,q,q],[h,q,r],[q,q,e,e,r]],
            [[e,e,q,r,q],[q,h,r],[q,r,q,e,e],[h,e,e,q]]
        ]
        let bars21: [[RhythmNote]] = [[q,e,e,r,q],[e,e,q,q,q],[q,h,q]]
        let bars22: [[RhythmNote]] = [[q,r,r,q],[r,q,r,q],[r,r,q,q]]
        let bars23: [[RhythmNote]] = [[e,e,q,q,e,e],[q,q,e,e,q],[h,e,e,q]]
        let bars24: [[RhythmNote]] = [[e,e,r,q,q],[q,r,q,q],[q,h,q]]
        for i in 0..<3 {
            let join = relay ? [1,9,17][i] : 1
            var phrase = (join..<21).map { motifs[i][($0-join)%4] }
            phrase += [bars21[i],bars22[i],bars23[i],bars24[i]]
            config.players.append(RhythmPlayerConfig(joinBar: join, phrase: phrase))
        }
        return config
    }
    /// 改变人数时保留已编辑对象，只添加缺少的新行。手工拖动过的图层不吸附回原位置。
    static func adapted(_ source: GameVisuals, from oldCount: Int, to count: Int) -> GameVisuals {
        guard oldCount != count else { return source }
        var result = source
        let new = make(count: count, neutral: source.neutral)
        // 暂时收起的行按容纳该行的最小人数保存相对偏移。兼容旧工程中
        // 留在三人版位置的 B 行，也保留用户拖动和缩放后的尺寸。
        var previousCounts = (1...3).map { max(oldCount, $0) }
        if oldCount == 1, source.object("marker.1")?.pose.height == lane(1,count:3).height {
            previousCounts[1] = 3
        }
        for i in result.objects.indices {
            let object = result.objects[i]
            guard let player = object.player, previousCounts.indices.contains(player), !object.custom else { continue }
            let before = lane(player, count: previousCounts[player])
            let after = lane(player, count: max(count,player+1))
            result.objects[i].pose.y += after.midY - before.midY
            if object.id == "marker.\(player)" && object.pose.height == before.height {
                result.objects[i].pose.height = after.height
            }
        }
        for item in new.objects where (item.player ?? -1) >= oldCount && result.object(item.id) == nil {
            result.objects.append(item); result.actions += new.actions.filter { $0.target == item.id }
        }
        return result
    }
}
