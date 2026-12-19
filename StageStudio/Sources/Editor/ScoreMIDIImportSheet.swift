import SwiftUI

struct ScoreMIDIImportSheet: View {
    let document: MIDIScoreDocument
    let meter: Int
    let playerCount: Int
    let onApply: (Bool, Int?, [Int?]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var importTempo = true
    @State private var melodyTrackID: Int?
    @State private var playerTrackIDs: [Int?] = [nil, nil, nil]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "pianokeys").font(.title2).foregroundStyle(StudioStyle.accent)
                Text(L("导入标准 MIDI（.mid）", "Import Standard MIDI (.mid)")).font(.system(size: 17, weight: .semibold))
                Spacer()
                Text(String(format: L("%.1f BPM · %d/%d · %d 轨", "%.1f BPM · %d/%d · %d tracks"),
                            document.initialBPM, document.numerator, document.denominator, document.tracks.count))
                    .font(.caption).foregroundStyle(StudioStyle.muted)
            }
            Line()
            Toggle(L("导入 MIDI 速度轨作为曲中速度图（共 \(document.tempos.count) 个速度点）",
                     "Import MIDI tempo map (\(document.tempos.count) tempo entries)"), isOn: $importTempo)
                .toggleStyle(.checkbox)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("将轨道映射到分谱（和弦自动折叠为单次拍掌起音）", "Map MIDI tracks to parts (chords collapse to single clap onsets)"))
                        .font(.caption).foregroundStyle(StudioStyle.muted)
                    Picker(L("旋律参考轨", "Melody Reference"), selection: $melodyTrackID) {
                        Text(L("不导入", "Skip")).tag(Int?.none)
                        ForEach(document.tracks) { track in
                            Text("\(track.name)  (\(track.notes.count) 音 · \(track.pitchRange))").tag(Optional(track.id))
                        }
                    }
                    ForEach(0..<min(3, max(1, playerCount)), id: \.self) { p in
                        Picker(L("玩家 \(["A","B","C"][p]) 分谱", "Player \(["A","B","C"][p]) Part"), selection: $playerTrackIDs[p]) {
                            Text(L("保持原样", "Keep Current")).tag(Int?.none)
                            ForEach(document.tracks) { track in
                                Text("\(track.name)  (\(track.notes.count) 音 · \(track.pitchRange))").tag(Optional(track.id))
                            }
                        }
                    }
                }.padding(.vertical, 4)
            }.frame(maxHeight: 240)
            Line()
            HStack {
                Text(L("导入后可按 ⌘Z 撤销。", "Press ⌘Z to undo after importing.")).font(.caption).foregroundStyle(StudioStyle.muted)
                Spacer()
                Button(L("取消", "Cancel")) { dismiss() }.buttonStyle(StudioButtonStyle()).keyboardShortcut(.cancelAction)
                Button(L("导入到草稿", "Import to Draft")) {
                    onApply(importTempo, melodyTrackID, playerTrackIDs)
                    dismiss()
                }.buttonStyle(StudioButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 540)
        .onAppear {
            if let first = document.tracks.first {
                melodyTrackID = first.id
                playerTrackIDs[0] = first.id
            }
            if document.tracks.count > 1 && playerCount > 1 { playerTrackIDs[1] = document.tracks[1].id }
            if document.tracks.count > 2 && playerCount > 2 { playerTrackIDs[2] = document.tracks[2].id }
        }
    }
}
