import SwiftUI

/// 记谱按钮共用应用内置的 Bravura 字形，同时显示时值和快捷键。
struct ScoreDurationPalette: View {
    let value: Int
    var rest = false
    let choose: (Int) -> Void
    static let values = [1, 2, 4, 8, 16, 32, 64]
    var body: some View {
        HStack(spacing: 3) {
            ForEach(Self.values, id: \.self) { denominator in
                let shortcut = String(7 - Int(log2(Double(denominator))))
                Button { choose(denominator) } label: {
                    VStack(spacing: 1) {
                        ScoreValueGlyph(denominator: denominator, rest: rest).frame(width: 24, height: 27)
                        Text("1/\(denominator)").font(.system(size: 9, weight: .medium)).monospacedDigit()
                    }.frame(width: 34, height: 44)
                        .overlay(alignment: .topTrailing) {
                            Text(shortcut).font(.system(size: 8, weight: .semibold).monospacedDigit())
                                .foregroundStyle(value == denominator ? Color.white.opacity(0.85) : StudioStyle.faint)
                                .padding(.trailing, 3).padding(.top, 2)
                        }
                        .foregroundStyle(value == denominator ? Color.white : StudioStyle.white)
                        .background(value == denominator ? StudioStyle.actionFill : StudioStyle.field, in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).studioPointer(.pointingHand)
                    .accessibilityLabel(ScoreEditing.noteValueTitle(denominator) + (rest ? L("休止", " rest") : ""))
                    .accessibilityAddTraits(value == denominator ? .isSelected : [])
                    .help(ScoreEditing.noteValueTitle(denominator) + L(" · 快捷键 ", " · Shortcut ") + shortcut)
            }
        }.fixedSize()
    }
}

struct ScoreValueGlyph: View {
    let denominator: Int
    let rest: Bool
    var body: some View {
        Canvas { context, size in
            let level = max(0, min(4, Int(log2(Double(max(1, denominator)))) - 2))
            var glyph = Path()
            if rest {
                let code = denominator == 1 ? 0xE4E3 : denominator == 2 ? 0xE4E4 : 0xE4E5 + level
                glyph = ScoreMusicFont.path(code, x: 0, y: 0, spacing: 8)
                if denominator <= 2 {
                    glyph.addRect(CGRect(x: -3, y: 0, width: 17, height: 0.7))
                }
            } else {
                let code = denominator == 1 ? 0xE0A2 : denominator == 2 ? 0xE0A3 : 0xE0A4
                glyph = ScoreMusicFont.path(code, x: 0, y: 0, spacing: 8)
                if denominator > 1 {
                    let stemX = ScoreMusicFont.bounds(code, spacing: 8).maxX - 0.6
                    let tip = -28.0
                    glyph.addRect(CGRect(x: stemX, y: tip, width: 1.0, height: -tip))
                    if level > 0 {
                        glyph.addPath(ScoreMusicFont.path(0xE240 + (level - 1) * 2, x: stemX, y: tip, spacing: 8))
                    }
                }
            }
            let bounds = glyph.boundingRect
            guard bounds.width > 0, bounds.height > 0 else { return }
            let scale = min(1, min((size.width - 2) / bounds.width, (size.height - 2) / bounds.height))
            let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                             tx: (size.width - bounds.width * scale) / 2 - bounds.minX * scale,
                                             ty: (size.height - bounds.height * scale) / 2 - bounds.minY * scale)
            context.fill(glyph.applying(transform), with: .foreground)
        }.accessibilityHidden(true)
    }
}

/// 与输入模式共用的快捷键表；仅在谱面拥有焦点时调用。
enum ScoreInputShortcut {
    static func denominator(_ key: String) -> Int? {
        ["1":64,"2":32,"3":16,"4":8,"5":4,"6":2,"7":1][key]
    }
    static func pitch(_ key: String) -> Int? {
        ["c":60,"d":62,"e":64,"f":65,"g":67,"a":69,"b":71][key.lowercased()]
    }
}
