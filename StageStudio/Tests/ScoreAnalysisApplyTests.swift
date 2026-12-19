import Foundation

@MainActor func runScoreAnalysisApplyTests() throws {
    for bad in [Double.nan, .infinity, -1, 0, 601] {
        try expect(ScoreBeatSuggestion(bpm: bad, firstBeat: 0.25, duration: 10) == nil,
                   "拒绝无效分析速度 \(bad)")
    }
    for bad in [Double.nan, .infinity, -0.1, 10, 11] {
        try expect(ScoreBeatSuggestion(bpm: 96, firstBeat: bad, duration: 10) == nil,
                   "拒绝文件范围外的绝对首拍 \(bad)")
    }
    try expect(ScoreBeatSuggestion(bpm: 120, firstBeat: 0, duration: 1) != nil &&
               ScoreBeatSuggestion(bpm: 120, firstBeat: 0, duration: .infinity) == nil,
               "允许文件零秒的首拍，拒绝未知曲长")
    guard let suggestion = ScoreBeatSuggestion(bpm: 121.625, firstBeat: 0.055, duration: 240) else {
        throw ScoreError.message("有效分析结果被拒绝")
    }
    var game = try ClapGameModule().makeDocument(template: "relay")
    var source = try game.settings.read(RhythmConfig.self)
    source.bpm = 90
    source.firstBeat = 1.25
    source.offsetMS = 130
    source.inputOffsetMS = -24
    source.tempoPoints = [RhythmTempoPoint(beat: 0, bpm: 115, rampToNext: true),
                          RhythmTempoPoint(beat: 32, bpm: 147)]
    source.waveformAnchors = [RhythmWaveformAnchor(beat: .init(numerator: 7), time: 4.98)]
    source.rehearsal = RhythmRehearsalConfig(startBeat: .init(numerator: 1), endBeat: .init(numerator: 8))
    game.settings = try .storing(source)

    var expected = source
    expected.firstBeat = suggestion.firstBeat
    expected.offsetMS = 0
    let kept = suggestion.applying(to: source, use: .firstBeatOnly)
    try expect(kept == expected && source.offsetMS == 130,
               "仅采用首拍不改原稿、输入补偿、速度图、分谱、定位点或排练区间")
    expected.tempoPoints = []
    expected.bpm = suggestion.bpm
    let fixed = suggestion.applying(to: source, use: .fixedTempo)
    let map = try RhythmTempoMap(bpm: fixed.bpm, firstBeat: fixed.firstBeat + fixed.offsetMS / 1000,
                                 points: fixed.tempoPoints)
    try expect(fixed == expected && map.time(atBeat: 0) == suggestion.firstBeat &&
               abs(map.time(atBeat: 4) - (suggestion.firstBeat + 240 / suggestion.bpm)) < 1e-9,
               "固定速度同时移除零拍覆盖点和渐变，绝对首拍不叠加旧偏移")
    var scoreUndo = ScoreUndoHistory()
    scoreUndo.record(source)
    try expect(scoreUndo.undo(current: fixed) == source && !scoreUndo.canUndo &&
               scoreUndo.redo(current: source) == fixed, "写谱草稿一次撤销和重做分析")

    let music = StageLayer(kind: .music, name: "伴奏", assetID: UUID())
    let page = StagePage(name: "游戏", layers: [music], game: game)
    let initial = TrackReplacementDraft(page: page, layer: music)
    try expect(initial.initialBPM == 115 && abs(initial.absoluteFirstBeat - 1.38) < 1e-9,
               "换曲波形使用实际零拍速度和含微调的首拍")
    let newID = UUID()
    var edits = TrackReplacementDraftHistory(initial)
    edits.value.adopt(suggestion, use: .firstBeatOnly)
    let aligned = try edits.value.revised(page, selected: music, assetID: newID)
    try expect(try aligned.game?.settings.read(RhythmConfig.self) == kept &&
               aligned.layers[0].musicFirstBeat == suggestion.firstBeat && aligned.layers[0].musicBPM == 115,
               "换曲仅采纳首拍保留原速度图，主轨与游戏时间一致")
    edits.undo()
    try expect(edits.value == initial && !edits.canUndo, "一次撤销还原旧微调和所有速度点")
    edits.redo()
    try expect(edits.value.tempo?.offsetMS == 0 && !edits.canRedo, "重做只采用首拍")
    edits.undo()
    edits.value.adopt(suggestion, use: .fixedTempo)
    let replaced = try edits.value.revised(page, selected: music, assetID: newID)
    try expect(try replaced.game?.settings.read(RhythmConfig.self) == fixed &&
               replaced.layers[0].musicFirstBeat == suggestion.firstBeat &&
               replaced.layers[0].musicBPM == suggestion.bpm && !edits.canRedo,
               "新选择清除重做分支，固定速度和首拍在输出游戏中精确落地")
    edits.undo()
    edits.value.selectMode(.rebuild)
    try expect(abs(edits.value.absoluteFirstBeat - initial.absoluteFirstBeat) < 1e-9 &&
               edits.value.tempo?.points.isEmpty == true, "切换为重写保留可听首拍并暂存旧图")
    edits.value.adopt(suggestion, use: .fixedTempo)
    edits.value.selectMode(.keep)
    try expect(edits.value.tempo?.points == source.tempoPoints &&
               edits.value.absoluteFirstBeat == suggestion.firstBeat && edits.value.tempo?.offsetMS == 0,
               "切回保留谱能恢复原速度点，不会再叠加旧微调")

    var earlier = source
    earlier.offsetMS = -400
    var negative = page
    negative.game?.settings = try .storing(earlier)
    var negativeDraft = TrackReplacementDraft(page: negative, layer: music)
    negativeDraft.adopt(suggestion, use: .fixedTempo)
    let adjusted = try negativeDraft.revised(negative, selected: music, assetID: newID)
    try expect(try adjusted.game?.settings.read(RhythmConfig.self) == fixed,
               "旧负微调超过新首拍时，一次性更新首拍和微调，避免中间状态早于零秒")

    var ordinary = music
    ordinary.musicFirstBeat = 0.82
    ordinary.trimStart = 2
    var sibling = ordinary.copied()
    sibling.musicBPM = 74
    let plain = StagePage(name: "多轨", layers: [ordinary, sibling])
    var tracks = TrackReplacementDraft(page: plain, layer: ordinary)
    try expect(tracks.initialBPM == nil, "旧普通轨不猜测原速度")
    tracks.shared = true
    tracks.adopt(suggestion, use: .fixedTempo)
    let updated = try tracks.revised(plain, selected: ordinary, assetID: newID)
    let reopened = try JSONDecoder().decode(StagePage.self, from: JSONEncoder().encode(updated))
    sibling.assetID = newID
    try expect(reopened.layers[0].musicBPM == suggestion.bpm &&
               reopened.layers[0].musicFirstBeat == suggestion.firstBeat && reopened.layers[0].trimStart == 2 &&
               reopened.layers[1] == sibling, "普通轨按文件原点保存，保留入点，同源其他轨只换文件")
}
