import AppKit
import SwiftUI

/// 不读取节拍或音乐的最小第二种玩法，验证宿主只依赖页面与输入接口。
private struct StarSettings: Codable {
    var target = 5
    var limit = 20.0
}
struct StarGameModule: GameModule {
    let availableToAuthors = false
    let id = "org.stage.constellation.v1"
    var name: String { L("点亮星光", "Light the Stars") }
    var searchKeywords: String { "点亮星光 Light the Stars" }
    let defaultPageNotes = "使用设备面板分配的输入。"
    var editorTitle: String { L("星光规则", "Star Rules") }
    let icon = "sparkles"
    let templates = [GameTemplate(id: "constellation", name: "星光接力", detail: "无需伴奏 · 每次按键点亮一颗星", musicFile: nil, englishName: "Star Relay", englishDetail: "No music · One star per press")]
    let events = [GameSlot(id: "spark", name: "点亮", englishName: "Star Lit"), GameSlot(id: "complete", name: "全部点亮", englishName: "All Stars Lit")]
    func makeDocument(template: String) throws -> GameDocument {
        guard template == templates.first?.id else { throw StudioError.invalid(L("没有这个星光模板。", "Star template not found.")) }
        return GameDocument(typeID: id, templateID: template, settings: try .storing(StarSettings()))
    }
    func describe(_ game: GameDocument) -> String {
        guard let config = try? game.settings.read(StarSettings.self) else { return L("规则需要修复", "Check the game rules.") }
        return L("\(config.target) 颗星 · \(config.limit.formatted()) 秒", "\(config.target) ★ · \(config.limit.formatted()) s")
    }
    func validation(_ game: GameDocument, duration: Double?) throws {
        let config = try game.settings.read(StarSettings.self)
        guard (1...12).contains(config.target), (1...600).contains(config.limit) else { throw StudioError.invalid(L("星光数量或时间无效。", "Check the star count and time limit.")) }
    }
    func run(_ game: GameDocument, context: GameContext, local: Bool) throws -> GameRun {
        try validation(game, duration: context.musicDuration)
        let settings = try game.settings.read(StarSettings.self)
        return GameRun(runtime: StarSession(settings: settings))
    }
    func illustration(_ game: GameDocument, context: GameContext, event: String?, time: Double) -> GameDrawing {
        guard let config = try? game.settings.read(StarSettings.self), (1...12).contains(config.target) else { return { _ in } }
        return StarSession.picture(total: config.target, count: event == "complete" ? config.target : min(2, config.target), t: time)
    }
    func editor(for game: GameDocument, context: GameEditorContext) throws -> AnyView {
        let settings = try game.settings.read(StarSettings.self)
        return AnyView(StarEditor(settings: settings) { config in
            guard let data = try? JSONValue.storing(config) else { return }
            var copy = game
            copy.settings = data
            context.apply(copy)
        })
    }
}
private struct StarEditor: View {
    @Environment(\.dismiss) var dismiss
    @State var settings: StarSettings
    var apply: (StarSettings) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label(L("星光接力", "Star Relay"), systemImage: "sparkles").font(.title2.bold())
            Text(L("每次按键点亮一颗星，所有人一起完成。无需伴奏。", "Work together to light one star per press. No music required.")).foregroundStyle(.secondary)
            Stepper(L("星星数量  \(settings.target)", "Stars  \(settings.target)"), value: $settings.target, in: 1...12)
            Stepper(L("时限  \(settings.limit.formatted()) 秒", "Time Limit  \(settings.limit.formatted()) s"), value: $settings.limit, in: 1...600)
            HStack { Spacer(); Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("应用", "Apply")) { apply(settings); dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(26).frame(width: 410)
    }
}
private final class StarSession: GameRuntime {
    let playerCount = 3
    private let settings: StarSettings
    private var time = 0.0, count = 0
    private var events: [GameSignal] = []
    init(settings: StarSettings) { self.settings = settings }
    func advance(to seconds: Double) { time = max(time, seconds) }
    func press(player: Int, at seconds: Double) {
        guard (0..<playerCount).contains(player), seconds >= 0, seconds < settings.limit, count < settings.target else { return }
        count += 1
        events.append(GameSignal(name: "spark", time: seconds, player: player))
        if count == settings.target { events.append(GameSignal(name: "complete", time: seconds)) }
    }
    func drainSignals() -> [GameSignal] { defer { events.removeAll(keepingCapacity: true) }; return events }
    var presentation: GamePresentation {
        var result: GameResult?
        if count == settings.target { result = .success }
        else if time >= settings.limit { result = count > 0 ? .failure : .unstarted }
        return GamePresentation(status: L("已点亮 \(count) / \(settings.target)", "Lit \(count) / \(settings.target)"), score: "\(count) ★", result: result,
                                draw: Self.picture(total: settings.target, count: count, t: time))
    }
    static func picture(total: Int, count: Int, t: Double) -> GameDrawing {
        { c in
            c.setFillColor(StageRenderer.color("#0A192E").cgColor)
            c.fill(StageRenderer.nativeRect)
            let spacing = min(290.0, 2140.0 / Double(total))
            let gold = StageRenderer.color("#F8C675")
            for i in 0..<total {
                let x = 1280 + (Double(i) - Double(total - 1) / 2) * spacing
                let y = 348 + sin(1.7 * t + Double(i)) * 13
                let path = CGMutablePath()
                for j in 0..<10 {
                    let theta = Double(j) * .pi / 5 - .pi / 2
                    let r = (j % 2 == 0 ? 0.42 : 0.19) * spacing
                    let pt = CGPoint(x: x + cos(theta) * r, y: y + sin(theta) * r)
                    if j == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                }
                path.closeSubpath(); c.addPath(path)
                c.setLineWidth(7); c.setLineJoin(.round)
                c.setStrokeColor(gold.withAlphaComponent(i < count ? 1 : 0.36).cgColor)
                c.setFillColor((i < count ? gold : StageRenderer.color("#1A2D43")).cgColor)
                c.drawPath(using: .fillStroke)
            }
            GameTypography.center("\(count)  /  \(total)", y: 580, size: 60, color: gold)
        }
    }
}
