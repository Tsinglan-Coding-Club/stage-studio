import AppKit
import Foundation

@MainActor func runV15ScoreAndCaptionTests() throws {
    // SCORE-04: ScoreBarRepair across 4/4 and 3/4 meters
    let quarter = RhythmNote(denominator: 4, isRest: false)
    let half = RhythmNote(denominator: 2, isRest: false)
    let filled4 = ScoreBarRepair.fillWithRests([quarter, quarter], meter: 4)
    try expect(abs(ScoreBarRepair.totalBeats(filled4) - 4.0) < 1e-8 && filled4.last?.isRest == true,
               "4/4 欠拍小节补齐为 4 拍")
    let filled3 = ScoreBarRepair.fillWithRests([quarter], meter: 3)
    try expect(abs(ScoreBarRepair.totalBeats(filled3) - 3.0) < 1e-8 && filled3.filter(\.isRest).count == 1,
               "3/4 欠拍小节用最少休止符（二分休止）补齐为 3 拍")

    let trimmed4 = ScoreBarRepair.trimToMeter([half, half, half], meter: 4)
    try expect(abs(ScoreBarRepair.totalBeats(trimmed4) - 4.0) < 1e-8 && trimmed4.count == 2,
               "4/4 超拍小节裁齐到 4 拍")
    let trimmed3 = ScoreBarRepair.trimToMeter([half, half], meter: 3)
    try expect(abs(ScoreBarRepair.totalBeats(trimmed3) - 3.0) < 1e-8 && trimmed3.count == 2 && trimmed3[1].denominator == 4,
               "3/4 超拍长音按剩余拍数拆分裁齐到 3 拍")

    let overflowed = ScoreBarRepair.overflowToNextBar([[quarter, quarter, quarter, half]], bar: 0, meter: 4)
    try expect(overflowed.count == 2, "超拍顺延自动新建下一小节")
    try expect(abs(ScoreBarRepair.totalBeats(overflowed[0]) - 4.0) < 1e-8 && overflowed[0].last?.tieToNext == true,
               "顺延后首小节满 4 拍并标记跨小节延音")
    try expect(abs(ScoreBarRepair.totalBeats(overflowed[1]) - 4.0) < 1e-8 && !overflowed[1][0].isRest,
               "顺延后次小节接住溢出时值并补满 4 拍")

    let rests = ScoreBarRepair.decomposeRests(beats: 1.5)
    try expect(rests.count == 1 && rests[0].isRest && rests[0].denominator == 4 && rests[0].dots == 1,
               "decomposeRests 将 1.5 拍分解为附点四分休止")
    let decomposed = ScoreBarRepair.decomposeNotes(beats: 2.5, template: quarter, tieAll: false)
    try expect(abs(ScoreBarRepair.totalBeats(decomposed) - 2.5) < 1e-8 && decomposed.count == 2 && decomposed[0].tieToNext,
               "decomposeNotes 将 2.5 拍拆为延音相连的两音")

    // SCORE-02: ScoreTapQuantizer across 1/4, 1/8, 1/16 and both styles
    let map = try RhythmTempoMap(bpm: 120, firstBeat: 0, points: []) // 0.5s / beat
    let taps = [0.0, 0.26, 1.01, 1.74] // beats ~0, 0.5, 2.0, 3.5

    let q4Compact = ScoreTapQuantizer.quantize(taps: taps, tempoMap: map, startBar: 0, barCount: 1,
                                               meter: 4, gridDenominator: 4, style: .compactRests)
    try expect(q4Compact.count == 1 && abs(ScoreBarRepair.totalBeats(q4Compact[0]) - 4.0) < 1e-8,
               "1/4 网格量化生成合法 4 拍小节")

    let q8Compact = ScoreTapQuantizer.quantize(taps: taps, tempoMap: map, startBar: 0, barCount: 1,
                                               meter: 4, gridDenominator: 8, style: .compactRests)
    let q8Sustain = ScoreTapQuantizer.quantize(taps: taps, tempoMap: map, startBar: 0, barCount: 1,
                                               meter: 4, gridDenominator: 8, style: .sustainToNext)
    try expect(abs(ScoreBarRepair.totalBeats(q8Compact[0]) - 4.0) < 1e-8 && q8Compact[0].contains(where: \.isRest),
               "1/8 紧凑模式量化满拍并补休止")
    try expect(abs(ScoreBarRepair.totalBeats(q8Sustain[0]) - 4.0) < 1e-8 && !q8Sustain[0].contains(where: \.isRest),
               "1/8 延续模式量化满拍且连续衔接无休止")

    let q16 = ScoreTapQuantizer.quantize(taps: [0.0, 0.125, 0.5], tempoMap: map, startBar: 0, barCount: 1,
                                         meter: 4, gridDenominator: 16, style: .compactRests)
    try expect(abs(ScoreBarRepair.totalBeats(q16[0]) - 4.0) < 1e-8 && q16[0][0].denominator == 16,
               "1/16 网格保留十六分时值")

    // SCORE-03: MIDIScoreIO SMF Type 1 round-trip, chord folding, invalid header
    var score = RhythmConfig()
    score.bpm = 132
    score.beatsPerBar = 4
    score.playerCount = 2
    score.players = [RhythmPlayerConfig(), RhythmPlayerConfig(), RhythmPlayerConfig()]
    try score.setPhrase([[RhythmNote(denominator: 4, midiPitch: 60), RhythmNote(denominator: 8, midiPitch: 64),
                          RhythmNote(denominator: 8, midiPitch: 67), RhythmNote(denominator: 2, isRest: true)]], for: 0)
    try score.setPhrase([[RhythmNote(denominator: 2, midiPitch: 72), RhythmNote(denominator: 2, midiPitch: 76)]], for: 1)

    let midiData = MIDIScoreIO.write(config: score)
    let midiDoc = try MIDIScoreIO.read(midiData)
    try expect(abs(midiDoc.initialBPM - 132) < 0.1, "MIDI 往返保留 BPM")
    try expect(midiDoc.numerator == 4 && midiDoc.denominator == 4, "MIDI 往返保留拍号")
    try expect(midiDoc.tracks.count == 2 && midiDoc.tracks[0].notes.count == 3 && midiDoc.tracks[1].notes.count == 2,
               "MIDI 往返保留多玩家音轨与音符数")

    let chordTrack = MIDIImportedTrack(id: 0, name: "Chord", notes: [
        MIDIImportedNote(tick: 0, durationTicks: 240, pitch: 60, velocity: 100),
        MIDIImportedNote(tick: 10, durationTicks: 240, pitch: 64, velocity: 100),
        MIDIImportedNote(tick: 20, durationTicks: 240, pitch: 67, velocity: 100),
        MIDIImportedNote(tick: 480, durationTicks: 240, pitch: 62, velocity: 100)
    ])
    let chordDoc = MIDIScoreDocument(ticksPerQuarter: 480, numerator: 4, denominator: 4,
                                     tempos: [MIDIImportedTempo(tick: 0, bpm: 120)], tracks: [chordTrack])
    let foldedBars = chordDoc.clapBars(from: chordTrack, meter: 4)
    let foldedHits = foldedBars.flatMap { $0 }.filter { !$0.isRest }
    try expect(foldedHits.count == 2, "MIDI clapBars 将同一拍格和弦折叠为单次拍掌起音")

    var rejectedMIDI = false
    do { _ = try MIDIScoreIO.read(Data("NOT_MIDI_HEADER!".utf8)) }
    catch { rejectedMIDI = true }
    try expect(rejectedMIDI, "MIDIScoreIO.read 拒绝非法文件头")

    // SUB-01: CaptionTimebase.describe across 3 contexts
    let slideOnly = StagePage(name: "Text Only")
    let desc1 = CaptionTimebase.describe(pageTime: 2.5, page: slideOnly)
    try expect(desc1.contains("00:02.500") && !desc1.contains("Track") && !desc1.contains("原曲"),
               "纯页面只显示页内时间")

    var musicLayer = StageLayer(kind: .music, name: "Score", start: 1.0, trimStart: 0.5)
    let slideMusic = StagePage(name: "With Music", layers: [musicLayer])
    let desc2 = CaptionTimebase.describe(pageTime: 3.0, page: slideMusic)
    try expect(desc2.contains("00:03.000") && desc2.contains("00:02.500"),
               "含音轨页面同时显示页内秒与原曲秒")

    musicLayer.musicBPM = 120
    musicLayer.musicFirstBeat = 0
    let slideBPM = StagePage(name: "With BPM", layers: [musicLayer])
    let desc3 = CaptionTimebase.describe(pageTime: 3.0, page: slideBPM)
    // source = 2.5s at 120 BPM => beat 5 (0-based) => Bar 2 Beat 2
    try expect(desc3.contains("2") && (desc3.contains("小节") || desc3.contains("Bar")),
               "含 BPM 音轨页面显示小节与拍位")

    var gameCfg = RhythmConfig()
    gameCfg.bpm = 120
    gameCfg.firstBeat = 0
    gameCfg.beatsPerBar = 4
    let gameSettings = try JSONValue.storing(gameCfg)
    let slideGame = StagePage(name: "Game", layers: [StageLayer(kind: .music, name: "BGM", start: 0)],
                              game: GameDocument(typeID: ClapGameModule.typeID, templateID: "clap", settings: gameSettings))
    let desc4 = CaptionTimebase.describe(pageTime: 2.0, page: slideGame)
    try expect(desc4.contains("2") && (desc4.contains("小节") || desc4.contains("Bar")),
               "含拍掌游戏页面按速度图显示小节与拍位")

    // GAME-01: StageSignalSimulation & StageSignalSimulator.process
    let inputSize = NSSize(width: 1920, height: 600)
    let testImg = NSImage(size: inputSize)
    testImg.lockFocus()
    NSColor.red.setFill()
    NSRect(origin: .zero, size: inputSize).fill()
    testImg.unlockFocus()

    let passthrough = StageSignalSimulator.process(testImg, mode: .standard)
    try expect(passthrough === testImg, "standard 模式直接原样透传图像")

    let squeezed = StageSignalSimulator.process(testImg, mode: .stretch1080p)
    let squeezeRep = squeezed.representations.first
    try expect(squeezed.size == inputSize && squeezeRep?.pixelsWide == 600 && squeezeRep?.pixelsHigh == 600,
               "stretch1080p 保持逻辑尺寸并将像素模拟压缩为 600x600")

    let distance = StageSignalSimulator.process(testImg, mode: .theatreDistance)
    let distRep = distance.representations.first
    try expect(distance.size == inputSize && distRep?.pixelsWide == 640 && distRep?.pixelsHigh == 200,
               "theatreDistance 保持逻辑尺寸并将像素模拟降采样为 640x200")
}
