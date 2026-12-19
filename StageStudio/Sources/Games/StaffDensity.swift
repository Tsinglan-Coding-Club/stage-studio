import Foundation

/// 以 2560×800 设计像素计算谱面密度。预检只给出排练提醒，不删音，也不改变判定。
struct StaffDensity: Equatable {
    let player: Int
    let bar: Int
    let gap: Double
    var message: String {
        let who = ["A","B","C"][min(2,max(0,player))]
        let location = L("\(who) 分谱第 \(bar) 小节音符密集，", "Dense notes in part \(who), bar \(bar). ")
        return location + (gap < 16
            ? L("已扩谱。请远距核对最密处的可读性。", "The staff is expanded. Check legibility from the back of the venue.")
            : L("演出时自动扩谱。", "The staff expands automatically during the show."))
    }
    static func inspect(_ config: RhythmConfig) -> [StaffDensity] {
        let beats = Double(max(7,config.beatsPerBar*3))
        let normal = min(184,1288/beats), wide = min(184,2020/beats)
        var issues: [StaffDensity] = []
        for (i, player) in config.players.prefix(config.playerCount).enumerated() {
            for (index, notes) in (player.phrase+player.nextPhrase).enumerated() {
                let distance = notes.map(\.beats).min() ?? 1
                if distance*normal < 23 {
                    issues.append(StaffDensity(player:i,bar:index+1,gap:distance*wide))
                }
            }
        }
        return issues
    }
}
