import Foundation

@MainActor func runJoinEditingTests() throws {
    for invalid in ["", "0", "1.5", "-1", "+1", "10a", "4097", "9999999999999999999999"] {
        try expect(ScoreJoinEditing.number(invalid) == nil, "拒绝无效加入小节 \(invalid)")
    }
    try expect(ScoreJoinEditing.number("0", minimum: 0) == 0, "总长可选剩余完整小节")
    try expect(ScoreJoinEditing.number("4096") == 4096, "接受最大小节")
    var config = RhythmConfig(bars: 24, players: [1, 9, 17].map { RhythmPlayerConfig(joinBar: $0) })
    func joins() -> [Int] { config.players.indices.map { ScoreJoinEditing.effectiveBar(config, player: $0) } }
    try expect(joins().map { 3 + $0 - 1 } == [3, 11, 19], "正式段换算原曲小节")
    for (p, x) in [100.0, 0, 100].enumerated() {
        config.players[p].joinBar = ScoreJoinEditing.bar(x: x, width: 600, bars: 24)
    }
    config.simultaneousStart = true
    try expect(joins() == [1, 1, 1], "同时开始")
    config.simultaneousStart = false
    try expect(joins() == [5, 1, 5], "恢复自定义顺序")
    try expect(ScoreJoinEditing.bar(x: 800, width: 600, bars: 3) == 3, "短局拖动不超界")
    try expect(ScoreJoinEditing.bar(x: .nan, width: 0, bars: 3) == 1, "无效坐标")
    try expect(ScoreJoinEditing.ticks(bars: 24, width: 550) == [1,5,9,13,17,21,24], "双尺每四节及终点")
    for count in [1, 2, 4, 17, 24, 4096] {
        let ticks = ScoreJoinEditing.ticks(bars: count, width: 420)
        try expect(ticks.first == 1 && ticks.last == count, "双尺首尾")
        try expect(zip(ticks, ticks.dropFirst()).allSatisfy { Double($1 - $0) * 420 / Double(count) >= 40 }, "刻度间距")
    }
    let map = try RhythmTempoMap(bpm: 120, firstBeat: 1, points: [.init(beat: 8, bpm: 60)])
    try expect(ScoreJoinEditing.availableBars(map: map, duration: 12.99, start: 3, meter: 4) == 1, "曲尾未满一节")
    try expect(ScoreJoinEditing.availableBars(map: map, duration: 13, start: 3, meter: 4) == 2, "变速后完整小节")
}
