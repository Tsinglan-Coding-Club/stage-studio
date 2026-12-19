import Foundation

struct MIDIImportedNote: Equatable {
    var tick: Int
    var durationTicks: Int
    var pitch: Int
    var velocity: Int
}

struct MIDIImportedTrack: Identifiable, Equatable {
    var id: Int
    var name: String
    var notes: [MIDIImportedNote]
    var pitchRange: String {
        guard let low = notes.map(\.pitch).min(), let high = notes.map(\.pitch).max() else { return "—" }
        return "\(ScoreEditing.pitchName(low))–\(ScoreEditing.pitchName(high))"
    }
}

struct MIDIImportedTempo: Equatable {
    var tick: Int
    var bpm: Double
}

struct MIDIScoreDocument: Equatable {
    var ticksPerQuarter: Int
    var numerator: Int
    var denominator: Int
    var tempos: [MIDIImportedTempo]
    var tracks: [MIDIImportedTrack]

    var initialBPM: Double { tempos.first?.bpm ?? 120 }

    func tempoPoints(firstBeat: Double) -> [RhythmTempoPoint] {
        guard ticksPerQuarter > 0 else { return [] }
        return tempos.compactMap { entry in
            guard entry.tick > 0, entry.bpm.isFinite, (1...600).contains(entry.bpm) else { return nil }
            let beat = Double(entry.tick) / Double(ticksPerQuarter)
            return RhythmTempoPoint(beat: beat, bpm: entry.bpm)
        }
    }

    func melodyNotes(from track: MIDIImportedTrack) -> [RhythmMelodyNote] {
        let ppq = max(1, ticksPerQuarter)
        return track.notes.compactMap { note in
            let start = ScoreMelodyEditing.fraction(Double(note.tick) / Double(ppq))
            let dur = ScoreMelodyEditing.fraction(max(1.0 / 16.0, Double(note.durationTicks) / Double(ppq)))
            return RhythmMelodyNote(beat: start, duration: dur, midiPitch: max(0, min(127, note.pitch)),
                                    velocity: max(1, min(127, note.velocity)))
        }
    }

    func clapBars(from track: MIDIImportedTrack, meter: Int, gridDenominator: Int = 16) -> [[RhythmNote]] {
        let ppq = max(1, ticksPerQuarter)
        let safeMeter = max(1, meter)
        let maxTick = track.notes.map(\.tick).max() ?? 0
        let totalBars = max(1, min(256, Int(ceil(Double(maxTick + 1) / Double(ppq * safeMeter)))))
        // 将和弦中同一拍格（±1/32 拍容差）的多音折叠为一次拍掌起音
        let toleranceTicks = max(1, ppq / 8)
        var deduped: [Int] = []
        for tick in track.notes.map(\.tick).sorted() {
            if let last = deduped.last, tick - last < toleranceTicks { continue }
            deduped.append(tick)
        }
        let tempMap = try! RhythmTempoMap(bpm: 120, firstBeat: 0, points: [])
        let fakeTaps = deduped.map { Double($0) / Double(ppq) * 0.5 }
        return ScoreTapQuantizer.quantize(taps: fakeTaps, tempoMap: tempMap, startBar: 0, barCount: totalBars,
                                          meter: safeMeter, gridDenominator: gridDenominator,
                                          pitch: track.notes.first?.pitch ?? 60, style: .compactRests)
    }
}

/// 纯 Swift 标准 MIDI 文件（SMF Type 0 / 1）读写器，零外部依赖。
enum MIDIScoreIO {
    enum MIDIError: LocalizedError {
        case invalidHeader, truncated, unsupportedFormat(Int)
        var errorDescription: String? {
            switch self {
            case .invalidHeader: return L("不是有效的标准 MIDI（.mid）文件。", "Not a valid Standard MIDI (.mid) file.")
            case .truncated: return L("MIDI 文件内容不完整。", "The MIDI file is truncated.")
            case .unsupportedFormat(let f): return L("不支持的 MIDI 格式：Type \(f)。", "Unsupported MIDI format: Type \(f).")
            }
        }
    }

    static func read(_ data: Data) throws -> MIDIScoreDocument {
        let bytes = [UInt8](data)
        var offset = 0
        func u16(_ at: Int) throws -> Int {
            guard at + 2 <= bytes.count else { throw MIDIError.truncated }
            return (Int(bytes[at]) << 8) | Int(bytes[at + 1])
        }
        func u32(_ at: Int) throws -> Int {
            guard at + 4 <= bytes.count else { throw MIDIError.truncated }
            return (Int(bytes[at]) << 24) | (Int(bytes[at + 1]) << 16) | (Int(bytes[at + 2]) << 8) | Int(bytes[at + 3])
        }
        guard bytes.count >= 14, String(bytes: bytes[0..<4], encoding: .ascii) == "MThd" else { throw MIDIError.invalidHeader }
        let headerLen = try u32(4)
        let format = try u16(8)
        guard format == 0 || format == 1 else { throw MIDIError.unsupportedFormat(format) }
        let trackCount = try u16(10)
        let division = try u16(12)
        guard division > 0 && (division & 0x8000) == 0 else { throw MIDIError.invalidHeader }
        offset = 8 + headerLen

        var tempos: [MIDIImportedTempo] = []
        var numerator = 4, denominator = 4
        var tracks: [MIDIImportedTrack] = []

        for trackIndex in 0..<trackCount {
            guard offset + 8 <= bytes.count, String(bytes: bytes[offset..<(offset + 4)], encoding: .ascii) == "MTrk" else { break }
            let trackLen = try u32(offset + 4)
            offset += 8
            let end = min(bytes.count, offset + trackLen)
            var tick = 0
            var runningStatus: UInt8 = 0
            var name = L("轨道 \(trackIndex + 1)", "Track \(trackIndex + 1)")
            var openNotes: [Int: (tick: Int, velocity: Int)] = [:]
            var notes: [MIDIImportedNote] = []

            while offset < end {
                var delta = 0
                while offset < end {
                    let b = bytes[offset]; offset += 1
                    delta = (delta << 7) | Int(b & 0x7F)
                    if (b & 0x80) == 0 { break }
                }
                tick += delta
                guard offset < end else { break }
                var status = bytes[offset]
                if status & 0x80 != 0 {
                    runningStatus = status
                    offset += 1
                } else {
                    status = runningStatus
                }
                if status == 0xFF {
                    guard offset < end else { break }
                    let metaType = bytes[offset]; offset += 1
                    var len = 0
                    while offset < end {
                        let b = bytes[offset]; offset += 1
                        len = (len << 7) | Int(b & 0x7F)
                        if (b & 0x80) == 0 { break }
                    }
                    guard offset + len <= end else { break }
                    let payload = Array(bytes[offset..<(offset + len)])
                    offset += len
                    if metaType == 0x03, let s = String(bytes: payload, encoding: .utf8), !s.isEmpty {
                        name = s
                    } else if metaType == 0x51, payload.count == 3 {
                        let usPerQuarter = (Int(payload[0]) << 16) | (Int(payload[1]) << 8) | Int(payload[2])
                        if usPerQuarter > 0 {
                            tempos.append(MIDIImportedTempo(tick: tick, bpm: 60_000_000.0 / Double(usPerQuarter)))
                        }
                    } else if metaType == 0x58, payload.count >= 2 {
                        numerator = max(1, Int(payload[0]))
                        denominator = 1 << Int(payload[1])
                    } else if metaType == 0x2F {
                        break
                    }
                } else if status == 0xF0 || status == 0xF7 {
                    var len = 0
                    while offset < end {
                        let b = bytes[offset]; offset += 1
                        len = (len << 7) | Int(b & 0x7F)
                        if (b & 0x80) == 0 { break }
                    }
                    offset = min(end, offset + len)
                } else {
                    let cmd = status & 0xF0
                    let dataBytes = (cmd == 0xC0 || cmd == 0xD0) ? 1 : 2
                    guard offset + dataBytes <= end else { break }
                    let d1 = Int(bytes[offset])
                    let d2 = dataBytes == 2 ? Int(bytes[offset + 1]) : 0
                    offset += dataBytes
                    if cmd == 0x90 && d2 > 0 {
                        openNotes[d1] = (tick, d2)
                    } else if cmd == 0x80 || (cmd == 0x90 && d2 == 0) {
                        if let start = openNotes.removeValue(forKey: d1) {
                            notes.append(MIDIImportedNote(tick: start.tick, durationTicks: max(1, tick - start.tick), pitch: d1, velocity: start.velocity))
                        }
                    }
                }
            }
            for (pitch, start) in openNotes {
                notes.append(MIDIImportedNote(tick: start.tick, durationTicks: division / 4, pitch: pitch, velocity: start.velocity))
            }
            notes.sort { $0.tick == $1.tick ? $0.pitch < $1.pitch : $0.tick < $1.tick }
            if !notes.isEmpty {
                tracks.append(MIDIImportedTrack(id: trackIndex, name: name, notes: notes))
            }
            offset = end
        }
        tempos.sort { $0.tick < $1.tick }
        if tempos.isEmpty { tempos.append(MIDIImportedTempo(tick: 0, bpm: 120)) }
        return MIDIScoreDocument(ticksPerQuarter: division, numerator: numerator, denominator: denominator, tempos: tempos, tracks: tracks)
    }

    static func write(config: RhythmConfig) -> Data {
        let ppq = 480
        func vlq(_ value: Int) -> [UInt8] {
            var v = max(0, value)
            var out = [UInt8(v & 0x7F)]
            v >>= 7
            while v > 0 {
                out.insert(UInt8((v & 0x7F) | 0x80), at: 0)
                v >>= 7
            }
            return out
        }
        func u16(_ v: Int) -> [UInt8] { [UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }
        func u32(_ v: Int) -> [UInt8] { [UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }
        func makeTrack(_ events: [(tick: Int, bytes: [UInt8])]) -> [UInt8] {
            let sorted = events.sorted { $0.tick < $1.tick }
            var body: [UInt8] = []
            var last = 0
            for e in sorted {
                body.append(contentsOf: vlq(max(0, e.tick - last)))
                body.append(contentsOf: e.bytes)
                last = max(last, e.tick)
            }
            body.append(contentsOf: [0x00, 0xFF, 0x2F, 0x00])
            return Array("MTrk".utf8) + u32(body.count) + body
        }

        var trackChunks: [[UInt8]] = []
        // Tempo & meter track
        var metaEvents: [(Int, [UInt8])] = []
        let initialUS = max(100_000, min(60_000_000, Int((60_000_000.0 / max(1, config.bpm)).rounded())))
        metaEvents.append((0, [0xFF, 0x51, 0x03, UInt8((initialUS >> 16) & 0xFF), UInt8((initialUS >> 8) & 0xFF), UInt8(initialUS & 0xFF)]))
        metaEvents.append((0, [0xFF, 0x58, 0x04, UInt8(max(1, min(32, config.beatsPerBar))), 0x02, 24, 8]))
        for pt in config.tempoPoints where pt.beat > 0 && pt.bpm.isFinite && pt.bpm > 0 {
            let us = max(100_000, min(60_000_000, Int((60_000_000.0 / pt.bpm).rounded())))
            metaEvents.append((Int((pt.beat * Double(ppq)).rounded()), [0xFF, 0x51, 0x03, UInt8((us >> 16) & 0xFF), UInt8((us >> 8) & 0xFF), UInt8(us & 0xFF)]))
        }
        trackChunks.append(makeTrack(metaEvents))

        // Player tracks
        for p in 0..<min(3, max(1, config.playerCount)) {
            let name = Array("Player \(["A","B","C"][p])".utf8)
            var events: [(Int, [UInt8])] = [(0, [0xFF, 0x03] + vlq(name.count) + name)]
            let phrase = (try? config.resolvedPlayer(at: p).phrase) ?? []
            var beat = 0.0
            var pending: (start: Int, end: Int, pitch: UInt8, velocity: UInt8)?
            var previousTied = false
            func flush() {
                guard let note = pending else { return }
                events.append((note.start, [0x90 | UInt8(p), note.pitch, note.velocity]))
                events.append((note.end, [0x80 | UInt8(p), note.pitch, 0]))
                pending = nil
            }
            for bar in phrase {
                for note in bar {
                    let len = ScoreToken.length(note)
                    let start = Int((beat * Double(ppq)).rounded())
                    let end = max(start + 1, Int(((beat + len) * Double(ppq)).rounded()))
                    if note.isRest {
                        flush()
                    } else if previousTied, pending != nil {
                        pending?.end = end
                    } else {
                        flush()
                        pending = (start, end, UInt8(max(0, min(127, note.midiPitch))),
                                   UInt8(max(1, min(127, note.velocity))))
                    }
                    previousTied = note.tieToNext
                    beat += len
                }
            }
            flush()
            trackChunks.append(makeTrack(events))
        }

        var data: [UInt8] = Array("MThd".utf8) + u32(6) + u16(1) + u16(trackChunks.count) + u16(ppq)
        for chunk in trackChunks { data.append(contentsOf: chunk) }
        return Data(data)
    }
}
