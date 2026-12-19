import SwiftUI

/// 原生绘制的记谱按钮，同时显示分母，避免字体缺字影响操作。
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
            let color = GraphicsContext.Shading.foreground
            if rest {
                if denominator <= 2 {
                    context.fill(Path(CGRect(x: 5, y: denominator == 1 ? 10 : 7, width: 14, height: 5)), with: color)
                    var line = Path(); line.move(to: CGPoint(x: 2, y: 10)); line.addLine(to: CGPoint(x: 22, y: 10))
                    context.stroke(line, with: color, lineWidth: 1)
                } else if denominator == 4 {
                    var p = Path(); p.addLines([CGPoint(x: 11,y: 3),CGPoint(x: 16,y: 9),CGPoint(x: 9,y: 14),CGPoint(x: 14,y: 19)])
                    p.addQuadCurve(to: CGPoint(x: 9,y: 25), control: CGPoint(x: 3,y: 18))
                    context.stroke(p,with: color,style: StrokeStyle(lineWidth: 2,lineCap: .round,lineJoin: .round))
                } else {
                    var p = Path(); p.move(to: CGPoint(x: 16,y: 5)); p.addLine(to: CGPoint(x: 9,y: 25))
                    context.stroke(p,with: color,lineWidth: 1.6)
                    for i in 0..<max(1,Int(log2(Double(denominator)))-2) {
                        let y = 5 + Double(i)*4
                        context.fill(Path(ellipseIn: CGRect(x: 6,y: y,width: 5,height: 4)),with: color)
                        var hook=Path(); hook.move(to: CGPoint(x: 8,y: y+2)); hook.addQuadCurve(to: CGPoint(x: 16,y: y),control: CGPoint(x: 14,y: y+6))
                        context.stroke(hook,with: color,lineWidth: 1.3)
                    }
                }
            } else {
                let head=Path(ellipseIn: CGRect(x: 4,y: 19,width: 11,height: 7))
                if denominator <= 2 {context.stroke(head,with: color,lineWidth: 1.6)} else {context.fill(head,with: color)}
                if denominator > 1 {
                    var stem=Path();stem.move(to: CGPoint(x: 14,y: 22));stem.addLine(to: CGPoint(x: 14,y: 2));context.stroke(stem,with: color,lineWidth: 1.4)
                    for i in 0..<max(0,Int(log2(Double(denominator)))-2) {
                        let y=2+Double(i)*4
                        var flag=Path();flag.move(to: CGPoint(x: 14,y: y));flag.addQuadCurve(to: CGPoint(x: 20,y: y+9),control: CGPoint(x: 25,y: y+3));context.stroke(flag,with: color,lineWidth: 1.4)
                    }
                }
            }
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
