#if STUDIO_TEST
import SwiftUI

/// 最小接入范例。测试版直接按注册项插入，不在幻灯片库里发布。
struct ColorCueModule: GameModule {
    let id = "demo.color-cue"
    var name: String { L("点亮色块", "Color Cue") }
    var searchKeywords: String { "点亮色块 Color Cue" }
    let icon = "square.fill"
    let availableToAuthors = false
    let defaultPageNotes = "玩家 A 按一次，色块点亮并完成。"
    var inputHelp: String { L(defaultPageNotes, "Player A presses once to light the block and finish.") }
    var editorTitle: String { L("点亮颜色", "Light Color") }
    let templates = [GameTemplate(id: "block", name: "点亮色块", detail: "单人 · 无音乐", musicFile: nil, englishName: "Color Cue", englishDetail: "Single player · No music")]
    let events = [GameSlot(id: "lit", name: "点亮", englishName: "Block Lit")]

    enum Tone: String, CaseIterable {
        case amber, mint
        var title: String { self == .amber ? L("琥珀", "Amber") : L("薄荷", "Mint") }
        var hex: String { self == .amber ? "#FFB338" : "#2AE5AA" }

        func applying(to game: GameDocument, context: GameEditorContext) {
            guard case .object(var fields) = game.settings else { return }
            fields["color"] = .string(rawValue)
            var copy = game
            copy.settings = .object(fields)
            context.apply(copy)
        }
    }

    func makeDocument(template: String) throws -> GameDocument {
        guard template == templates.first?.id else { throw StudioError.invalid(L("找不到点亮色块模板。", "Color Cue template not found.")) }
        return GameDocument(typeID: id, templateID: template, settings: .object(["color": .string(Tone.amber.rawValue)]),
                            typeVersion: version)
    }

    private func tone(_ game: GameDocument) throws -> Tone {
        guard game.typeID == id, game.dataVersion == version,
              case .object(let fields) = game.settings, case .string(let name) = fields["color"],
              let value = Tone(rawValue: name) else { throw StudioError.invalid(L("请检查点亮色块的数据版本和颜色。", "Check the Color Cue data version and color.")) }
        return value
    }

    func describe(_ game: GameDocument) -> String { (try? tone(game).title) ?? L("颜色设置无效", "Invalid color setting.") }
    func validation(_ game: GameDocument, duration: Double?) throws { _ = try tone(game) }

    func editor(for game: GameDocument, context: GameEditorContext) throws -> AnyView {
        let selected = try tone(game)
        return AnyView(ColorCueEditor(game: game, context: context, selected: selected))
    }

    func illustration(_ game: GameDocument, context: GameContext, event: String?, time: Double) -> GameDrawing {
        guard let color = try? tone(game) else { return { _ in } }
        return ColorCueSession.picture(color, lit: event == "lit")
    }

    func run(_ game: GameDocument, context: GameContext, local: Bool) throws -> GameRun {
        GameRun(runtime: ColorCueSession(color: try tone(game)))
    }
}

private struct ColorCueEditor: View {
    @Environment(\.dismiss) private var dismiss
    let game: GameDocument
    let context: GameEditorContext
    @State var selected: ColorCueModule.Tone

    var body: some View {
        VStack(spacing: 16) {
            Picker(L("点亮颜色", "Light Color"), selection: $selected) {
                ForEach(ColorCueModule.Tone.allCases, id: \.self) { tone in Text(tone.title).tag(tone) }
            }
            HStack {
                Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("应用", "Apply")) { selected.applying(to: game, context: context); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 320)
    }
}

private final class ColorCueSession: GameRuntime {
    let playerCount = 1
    private let color: ColorCueModule.Tone
    private var lit = false
    private var pending: GameSignal?

    init(color: ColorCueModule.Tone) { self.color = color }
    func advance(to seconds: Double) {}
    func press(player: Int, at seconds: Double) {
        guard !lit, player == 0, seconds.isFinite, seconds >= 0 else { return }
        lit = true
        pending = GameSignal(name: "lit", time: seconds, player: player)
    }
    func drainSignals() -> [GameSignal] {
        defer { pending = nil }
        return pending.map { [$0] } ?? []
    }
    var presentation: GamePresentation {
        GamePresentation(status: lit ? L("已点亮", "Lit") : L("等待按键", "Waiting for input"), result: lit ? .success : nil,
                         draw: Self.picture(color, lit: lit), waitingForStart: !lit)
    }
    static func picture(_ color: ColorCueModule.Tone, lit: Bool) -> GameDrawing {
        { c in
            c.setFillColor(StageRenderer.color(lit ? color.hex : "#384155").cgColor)
            c.fill(CGRect(x: 1040, y: 160, width: 480, height: 480))
        }
    }
}
#endif
