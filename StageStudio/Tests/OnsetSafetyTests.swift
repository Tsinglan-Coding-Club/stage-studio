import Foundation

@MainActor func runOnsetSafetyTests() throws {
    func note(_ beat: Int, _ pitch: Int, tied: Bool = false) -> RhythmMelodyNote {
        RhythmMelodyNote(beat: .init(numerator: beat), duration: .init(numerator: 1), midiPitch: pitch, tieToNext: tied)
    }
    let head = note(3, 60, tied: true), tail = note(4, 60)
    let first = note(8, 60), chord = note(8, 64), last = note(10, 67)
    let melody = [head, tail, first, chord, last]
    func source(_ start: Double, selected: Set<UUID> = []) -> ScoreOnsetSource {
        ScoreOnsetSource(melody: melody, selected: selected, firstBeat: start, span: 4, meter: 4)
    }
    try expect(source(12).selection() == nil, "空白可见小节不能替换分谱")
    try expect(source(4).selection() == nil, "跨小节延音没有第二次起音")
    try expect(source(8, selected: [tail.id]).selection() == nil, "只选择延音后半段时不能使用其他可见音符")
    try expect(source(8, selected: [UUID()]).selection() == nil, "失效选区不能退回到全部可见起音")
    let selected = source(0, selected: [first.id, last.id]).selection()
    try expect(selected?.start == 8 && selected?.end == 12, "明确选区按实际起止取完整小节")
    guard let visible = source(8).selection() else {
        throw ScoreError.message("有独立起音时应能建立替换预览")
    }

    var config = RhythmConfig()
    let full = [[RhythmNote(denominator: 1)]]
    config.players = [RhythmPlayerConfig(phrase: full + full),
                      RhythmPlayerConfig(joinBar: 3, repeatStartBar: 2, repeatEndBar: 2, nextPhrase: full),
                      RhythmPlayerConfig(phrase: full)]
    config.melody = melody
    try config.linkPhrase(of: 1, to: 0)
    let original = config
    let empty = try? ScoreOnsetReplacement(draft: config, target: 1, notes: [tail], start: 4, end: 8)
    let unavailable = try? ScoreOnsetReplacement(draft: config, target: 3, notes: [first], start: 8, end: 12)
    try expect(empty == nil && unavailable == nil && config == original, "即使绕过按钮也拒绝空起音和失效玩家")
    let plan = try ScoreOnsetReplacement(draft: config, target: 1, notes: visible.attacks,
                                         start: visible.start, end: visible.end)
    try expect(plan.affected == [0, 1] && plan.firstBar == 3 && plan.lastBar == 3 && plan.onsetCount == 2,
               "替换预览列出所有共用玩家、来源小节并合并和弦")
    try expect(plan.detail.contains("A") && plan.detail.contains("B") && plan.detail.contains("⌘Z"),
               "确认框包含共用玩家与撤销提示")
    try expect(plan.before == original && config == original, "预览或取消均不修改草稿")
    let next = plan.after
    try expect(next.melody == melody && next.players[2] == config.players[2], "保留旋律及无关联的玩家")
    try expect(next.players[0].phrase == next.players[1].phrase && next.players[1].phrase != config.players[1].phrase &&
               next.players[1].phraseSourcePlayer == 0 && next.players[1].nextPhrase == full && next.players[1].joinBar == 3,
               "只替换关联的主乐句，保留接续、入场和关联")
    try expect(next.players[1].repeatStartBar == 1 && next.players[1].repeatEndBar == 0, "目标循环范围随新乐句重设")
    var history = ScoreUndoHistory()
    history.record(plan.before)
    try expect(history.undo(current: next) == original && !history.canUndo, "一次撤销完整恢复共用分谱和循环范围")
    try expect(history.redo(current: original) == next, "一次重做恢复完整替换结果")
}
