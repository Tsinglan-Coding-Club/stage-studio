import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers

extension ResultAction {
    var title: String { switch self {
    case .inherit: return L("按页面翻页设置", "Use Slide Settings")
    case .hold: return L("留在结果页", "Hold Outcome")
    case .next: return L("进入下一页", "Next Slide")
    case .retry: return L("从零重播游戏页", "Replay Slide")
    case .jump: return L("跳到指定页", "Jump to Slide")
    case .waitForClap: return L("等待再拍", "Wait for Another Clap")
    case .retryRound: return L("原曲继续 · 重开本轮", "Retry Round · Keep Music")
    case .endShow: return L("结束演出", "End Show")
    } }
}
extension ResultScreen {
    var title: String { switch self {
    case .score: return L("成绩与结果演出", "Score and Outcome")
    case .stage: return L("保留舞台画面", "Keep Stage View")
    case .black: return L("黑场", "Black Screen")
    case .picture: return L("自定备用图片", "Custom Backup Image")
    case .lastFrame: return L("保持最后一帧", "Hold Last Frame")
    case .transition: return L("直接转场", "Go to Transition")
    } }
}
extension ResultAudio {
    var title: String { switch self {
    case .keep: return L("继续原曲", "Keep Playing")
    case .stop: return L("立即停止", "Stop Immediately")
    case .fade: return L("指定时长淡出", "Fade Out")
    case .naturalEnd: return L("播至自然结束", "Play to End")
    case .switchMusic: return L("切换结算音乐", "Play Outcome Music")
    } }
}
extension ResultTiming {
    var title: String { switch self {
    case .immediate: return L("立即执行", "Immediately")
    case .delay: return L("停留指定时间", "After a Delay")
    case .musicEnd: return L("原曲自然结束", "When Original Track Ends")
    case .manual: return L("等待操作员指令", "On Operator Cue")
    case .musicMarker: return L("音乐到达标记", "At Music Marker")
    case .nextClap: return L("下一次有效拍掌", "On Next Valid Clap")
    } }
}

/// Pure presentation helpers: simulation never modifies page selection or playback.
enum SettlementEditorLogic {
    static func destination(_ rule: Settlement, pageID: UUID, pages: [StagePage]) -> StagePage? {
        if rule.action == .jump { return pages.first { $0.id == rule.destination } }
        if rule.action == .next, let index = pages.firstIndex(where: { $0.id == pageID }), index + 1 < pages.count { return pages[index + 1] }
        if [.retry, .retryRound, .waitForClap].contains(rule.action) { return pages.first { $0.id == pageID } }
        return nil
    }
    static func warnings(_ rule: Settlement, pageID: UUID, pages: [StagePage]) -> [String] {
        var items: [String] = []
        if rule.action == .jump && !pages.contains(where: { $0.id == rule.destination }) { items.append(L("目标页已删除或尚未选择，请重新指定。", "Choose a destination slide. The current destination is missing.")) }
        if rule.audio == .stop && [.musicEnd, .musicMarker].contains(rule.timing) { items.append(L("音乐立即停止，无法等待这条音乐的结束或标记。", "Stopping the music immediately prevents the track from reaching its end or a marker.")) }
        if rule.audio == .fade && rule.timing == .musicEnd { items.append(L("淡出会停止音乐，请改用延时或操作员执行。", "Fading out stops the music. Use a delay or an operator cue.")) }
        if [.retry, .retryRound].contains(rule.action) && rule.timing != .manual && rule.retryLimit <= 0 { items.append(L("自动重试须设置有限次数。", "Set a limit on automatic retries.")) }
        if rule.action == .jump && rule.destination == pageID && rule.timing == .immediate { items.append(L("立即跳回当前页会形成无退出条件的循环。", "Jumping back to this slide immediately creates an endless loop.")) }
        if rule.screen == .picture && rule.pictureID == nil { items.append(L("请为备用画面选择图片。", "Choose a backup image.")) }
        if rule.audio == .switchMusic && rule.musicID == nil { items.append(L("请指定结算音乐。", "Choose the outcome music.")) }
        if rule.exhaustedAction == .jump && [.retry, .retryRound].contains(rule.action) && !pages.contains(where: { $0.id == rule.exhaustedDestination }) { items.append(L("重试用尽后的目标页尚未选择或已删除。", "Choose a destination slide for when retries run out.")) }
        if [rule.delay, rule.fadeDuration, rule.markerTime, rule.startupTimeout].contains(where: { !$0.isFinite || $0 < 0 }) { items.append(L("时间参数必须为有限的非负数。", "Enter a finite time of zero or more.")) }
        if rule.action == .next && destination(rule, pageID: pageID, pages: pages) == nil { items.append(L("当前已是最后一页，请改为结束演出或指定目标。", "This is the last slide. End the show or choose another destination.")) }
        return items
    }
}

struct SettlementEditor: View {
    @ObservedObject var model: EditorStore
    @Environment(\.dismiss) private var dismiss
    @State private var outcome = GameResult.success
    @State private var simulating = false
    @State private var elapsed = 0.0
    @State private var manualPreview = false
    @State private var audioPlayer: AVAudioPlayer?
    @State private var soundPlayer: AVAudioPlayer?
    @State private var importError: String?
    private let clock = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()
    private var rule: Settlement { model.page.game?.policy(for: outcome, independent: model.project.kind == .game) ?? Settlement() }
    private var warnings: [String] { SettlementEditorLogic.warnings(rule, pageID: model.pageID, pages: model.project.pages) }
    private var target: StagePage? { SettlementEditorLogic.destination(rule, pageID: model.pageID, pages: model.project.pages) }
    private func binding<T>(_ key: WritableKeyPath<Settlement, T>) -> Binding<T> {
        Binding(get: { rule[keyPath: key] }, set: { value in
            stop()
            guard var game = model.page.game else { return }
            var copy = game.policy(for: outcome, independent: model.project.kind == .game); copy[keyPath: key] = value
            game.policies[outcome.rawValue] = copy
            model.updateGame(game, key: "settlement.\(outcome.rawValue).\(key)")
        })
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.branch").font(.title2).foregroundStyle(StudioStyle.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("游戏结束后", "Game Outcomes")).font(.system(size: 19, weight: .semibold))
                    Text(model.page.name + L("  /  页面流程", "  /  Slide Flow")).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button { simulating ? stop() : simulate() } label: { Label(simulating ? L("停止模拟", "Stop Simulation") : L("模拟结果", "Simulate Outcome"), systemImage: simulating ? "stop.fill" : "play.fill") }
                Button(L("完成", "Done")) { stop(); dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(StudioStyle.actionFill)
            }.padding(20).background(StudioStyle.surface)
            Divider()
            HStack(spacing: 0) {
                GeometryReader { area in
                    ScrollView { sidebar.frame(minHeight: area.size.height) }
                        .scrollBounceBehavior(.basedOnSize)
                }.frame(width: 168).background(StudioStyle.surface)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        Text(L(outcome.title + "时", outcome.title)).font(.title2.weight(.semibold))
                        screenControls
                        audioControls
                        flowControls
                        if !warnings.isEmpty {
                            VStack(alignment: .leading, spacing: 7) {
                                Label(L("检查流程", "Check Slide Flow"), systemImage: "exclamationmark.triangle").font(.headline)
                                ForEach(warnings, id: \.self) { Text($0).font(.caption) }
                            }.foregroundStyle(StudioStyle.amber).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(StudioStyle.amber.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                        }
                        if let importError { Text(importError).foregroundStyle(StudioStyle.danger).font(.caption) }
                    }.padding(22)
                }.frame(minWidth: 330, maxWidth: .infinity)
                Divider()
                ScrollView { preview.padding(20) }.frame(width: 300)
            }
            Divider()
            HStack {
                Image(systemName: "checkmark.circle").foregroundStyle(StudioStyle.accent)
                Text(L("更改自动保存至本页，可使用撤销恢复。", "Changes apply to this slide automatically. Use Undo to revert them.")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(L("模拟不会切换演出页面", "Simulation keeps the show on its current slide.")).font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 20).frame(height: 38).background(StudioStyle.surface)
        }.studioSheetSize(width: 950, height: 675)
            .background(StudioStyle.panel).foregroundStyle(.primary)
            .onChange(of: outcome) { _, _ in stop() }
            .onAppear { if let item = model.resourceResult { outcome = item; model.resourceResult = nil } }
            .onDisappear { stop() }
            .onReceive(clock) { _ in
                guard simulating else { return }; elapsed += 0.05
                if rule.audio == .fade { audioPlayer?.volume = Float(rule.musicVolume * max(0, 1-elapsed/max(0.05, rule.fadeDuration))) }
                if elapsed > 30 { stop() }
            }
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("按结果配置", "Outcomes")).font(.caption).foregroundStyle(.secondary).padding(.bottom, 8)
            ForEach(GameResult.allCases, id: \.self) { result in
                Button { outcome = result } label: {
                    HStack { Text(result.title); Spacer(); if outcome == result { Image(systemName: "chevron.right").font(.caption) } }.padding(10).contentShape(Rectangle())
                        .foregroundStyle(outcome == result ? StudioStyle.accent : Color.primary)
                        .background(outcome == result ? StudioStyle.accent.opacity(0.09) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).studioPointer(.pointingHand).studioRowHover()
                    .accessibilityAddTraits(outcome == result ? .isSelected : [])
            }
            Spacer()
            Divider()
            Text(L("仅影响本页", "This Slide Only")).font(.headline)
            Text(L("每种结果独立配置。复制页与独立模板分别保留各自的设置。", "Set each outcome separately. Copies and templates keep their own settings.")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button(L("恢复此结果预设", "Reset to Preset")) {
                stop(); guard var game = model.page.game else { return }
                game.policies.removeValue(forKey: outcome.rawValue); model.updateGame(game)
            }.font(.caption)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
    }
    private var screenControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            section(L("观众画面", "Audience Display"), icon: "rectangle.on.rectangle")
            Picker(L("显示", "Show"), selection: binding(\.screen)) { ForEach(ResultScreen.allCases, id: \.self) { Text($0.title).tag($0) } }
            if rule.screen == .picture {
                Button(rule.pictureID == nil ? L("选择备用图片…", "Choose Backup Image…") : L("更换备用图片…", "Replace Backup Image…")) { model.assignGameAsset(slot: "", kind: .image, pictureFor: outcome) }
            }
            if [.score, .picture].contains(rule.screen) { TextField(L("结果文字（留空使用结果名称）", "Message (blank uses outcome name)"), text: binding(\.message)).textFieldStyle(.roundedBorder) }
        }
    }
    private var audioControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            section(L("音乐与声音", "Music and Sound"), icon: "waveform")
            Picker(L("音乐处理", "Music"), selection: binding(\.audio)) { ForEach(ResultAudio.allCases, id: \.self) { Text($0.title).tag($0) } }
            if rule.audio == .fade { number(L("淡出时长（秒）", "Fade duration (s)"), binding(\.fadeDuration), 0...120) }
            if rule.audio == .switchMusic { assetPicker(L("结算音乐", "Outcome music"), key: \.musicID, kind: .music) }
            volume(L("音乐音量", "Music volume"), binding(\.musicVolume))
            assetPicker(L("结果音效", "Sound effect"), key: \.resultSoundID, kind: .sound)
            volume(L("音效音量", "Effect volume"), binding(\.resultVolume))
        }
    }
    private func volume(_ title: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(title)
            Slider(value: value, in: 0...1).accessibilityLabel(title)
            Text("\(Int(value.wrappedValue * 100))%").monospacedDigit().frame(width: 44, alignment: .trailing)
        }
    }
    private var flowControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            section(L("执行与后续", "Timing and Action"), icon: "arrow.right.circle")
            Picker(L("执行时机", "When"), selection: binding(\.timing)) { ForEach(ResultTiming.allCases, id: \.self) { Text($0.title).tag($0) } }
            if rule.timing == .delay { number(L("停留时间（秒）", "Delay (s)"), binding(\.delay), 0...86400) }
            if rule.timing == .musicMarker {
                Picker(L("标记音轨", "Marker track"), selection: binding(\.markerTrackID)) {
                    Text(L("本页主音乐", "Main Track on This Slide")).tag(UUID?.none)
                    ForEach(model.page.layers.filter { $0.kind == .music }) { layer in Text(layer.name).tag(Optional(layer.id)) }
                }
                number(L("音乐标记（秒）", "Marker time (s)"), binding(\.markerTime), 0...86400)
            }
            if outcome == .unstarted { number(L("开局超时（秒，0 不限）", "Start timeout (s, 0 for none)"), binding(\.startupTimeout), 0...86400) }
            Picker(L("后续动作", "Action"), selection: binding(\.action)) { ForEach(ResultAction.allCases, id: \.self) { Text($0.title).tag($0) } }
            if rule.action == .jump { destinationPicker(L("跳至", "Jump to"), binding(\.destination)) }
            Toggle(L("允许拍掌再开", "Allow clap to restart"), isOn: binding(\.allowClapRestart))
            if [.retry, .retryRound].contains(rule.action) {
                Stepper(L("最多重试 \(rule.retryLimit) 次", "Retry limit    \(rule.retryLimit)"), value: binding(\.retryLimit), in: 1...99)
                Picker(L("用尽后", "At limit"), selection: binding(\.exhaustedAction)) {
                    ForEach([ResultAction.hold, .next, .jump, .endShow], id: \.self) { Text($0.title).tag($0) }
                }
                if rule.exhaustedAction == .jump { destinationPicker(L("最终目标", "Final slide"), binding(\.exhaustedDestination)) }
            }
        }
    }
    private func section(_ text: String, icon: String) -> some View { Label(text, systemImage: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary) }
    private func number(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 4)
            TextField("", value: value, format: .number.precision(.fractionLength(0...2)).grouping(.never))
                .textFieldStyle(.roundedBorder).frame(width: 84).accessibilityLabel(title)
            Stepper(title, value: value, in: range, step: 0.5).labelsHidden()
        }
    }
    private func destinationPicker(_ title: String, _ value: Binding<UUID?>) -> some View {
        Picker(title, selection: value) {
            Text(L("选择页面", "Choose Slide")).tag(UUID?.none)
            ForEach(Array(model.project.pages.enumerated()), id: \.element.id) { index, page in Text("\(index+1)  \(page.name)").tag(Optional(page.id)) }
        }
    }
    private func assetPicker(_ title: String, key: WritableKeyPath<Settlement, UUID?>, kind: LayerKind) -> some View {
        HStack {
            Text(title).fixedSize()
            Spacer(minLength: 2)
            let name = model.project.assets.first(where: { $0.id == rule[keyPath: key] })?.name ?? L("无", "None")
            Text(name).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(name)
            Button(L("选择…", "Choose…")) { importAsset(key: key, kind: kind) }.fixedSize().accessibilityLabel(L("选择\(title)", "Choose \(title)"))
            if rule[keyPath: key] != nil { Button { binding(key).wrappedValue = nil } label: { Image(systemName: "xmark.circle").frame(width: 20, height: 20).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(L("清除\(title)", "Clear \(title)")).help(L("清除", "Clear")) }
        }
    }
    private var preview: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("演出顺序预览", "Show Flow Preview")).font(.headline)
            Text(L("当前页面", "Current Slide")).font(.caption).foregroundStyle(.secondary)
            CleanStage(frame: model.assets.editFrame(model.page)).clipShape(RoundedRectangle(cornerRadius: 5))
            Label("\(outcome.title) · \(rule.screen.title)", systemImage: "circle.inset.filled").font(.subheadline.weight(.medium)).foregroundStyle(StudioStyle.accent)
            CleanStage(frame: simulationFrame()).clipShape(RoundedRectangle(cornerRadius: 5))
            Text(rule.audio.title + "  ·  " + rule.timing.title).font(.caption).foregroundStyle(.secondary)
            if simulating {
                ProgressView(value: min(elapsed, max(0.1, rule.delay)), total: max(0.1, rule.delay)).tint(StudioStyle.accent)
                Text(String(format: L("模拟 %.1f 秒", "Simulation   %.1f s"), elapsed)).font(.caption.monospacedDigit()).foregroundStyle(StudioStyle.accent)
                if [.manual, .nextClap, .musicEnd, .musicMarker].contains(rule.timing) {
                    Button(rule.timing == .nextClap ? L("模拟一次有效拍掌", "Simulate Valid Clap") : L("模拟到达执行条件", "Simulate Trigger")) { manualPreview = true }
                }
            }
            Divider()
            Label(rule.action.title, systemImage: "arrow.down").font(.subheadline.weight(.medium))
            if let target {
                CleanStage(frame: model.assets.editFrame(target)).clipShape(RoundedRectangle(cornerRadius: 5))
                Text(target.name).font(.caption).foregroundStyle(.secondary)
            } else { Text(rule.action == .endShow ? L("舞台黑场，结束演出", "Black out the stage and end the show.") : L("保持当前结果，等待下一步", "Hold the outcome and wait for the next cue.")).font(.caption).foregroundStyle(.secondary) }
            Text(L("点击模拟可试听音乐处理与结果音效。下方展示将执行的去向，真实演出保持不动。", "Simulate the outcome to hear the music and sound effect and preview the next action. The live show stays on its current slide.")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func simulationFrame() -> RenderFrame {
        let original = outcomeFrame()
        guard simulating else { return original }
        let due = rule.timing == .immediate ? 0.0 : rule.timing == .delay ? max(0, rule.delay) : manualPreview ? elapsed : Double.infinity
        guard elapsed >= due else { return original }
        if rule.action == .endShow { var black = original; black.blackout = true; return black }
        guard let target, [.next, .jump, .retry, .retryRound].contains(rule.action) else { return original }
        var next = model.assets.editFrame(target)
        next.editing = false
        next.previous = StageRenderer.image(original, width: 640)
        next.transitionProgress = manualPreview ? 1 : min(1, (elapsed-due)/max(0.05, target.transitionDuration))
        return next
    }
    private func outcomeFrame() -> RenderFrame {
        var frame = model.assets.editFrame(model.page, event: outcome.rawValue, eventTime: simulating ? elapsed : 0)
        let policy = rule, result = outcome
        let language = model.page.game.flatMap { model.gameModule?.cueLanguage(in: $0) } ?? .chinese
        let drawing = frame.drawGame
        let artwork = rule.pictureID.flatMap(model.assets.image)
        if policy.screen == .black { frame.blackout = true }
        else if [.score, .picture].contains(policy.screen) {
            frame.drawGame = { c in
                if policy.screen == .picture, let artwork {
                    artwork.draw(in: StageRenderer.nativeRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                    if policy.message.isEmpty { return }
                } else { drawing?(c) }
                c.setFillColor(NSColor.black.withAlphaComponent(0.64).cgColor); c.fill(StageRenderer.nativeRect)
                GameTypography.center(policy.message.isEmpty ? language.title(for: result) : policy.message, y: 258, size: 114, color: .white)
                if policy.screen == .score && [.success, .failure].contains(result) { GameTypography.center("A  96%     B  88%     C  92%  ·  " + language.text("模拟成绩", "Sample scores"), y: 454, size: 49, color: StageRenderer.color("#FFD191")) }
            }
        }
        return frame
    }
    private func importAsset(key: WritableKeyPath<Settlement, UUID?>, kind: LayerKind) {
        stop()
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.audio]; panel.allowsMultipleSelection = false
        panel.title = kind == .music ? L("选择结算音乐", "Choose Outcome Music") : L("选择结果音效", "Choose Sound Effect")
        panel.prompt = L("选择", "Choose")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let asset = try model.assets.importFile(url, as: kind)
            guard var game = model.page.game else { return }
            var copy = game.policy(for: outcome, independent: model.project.kind == .game); copy[keyPath: key] = asset.id
            game.policies[outcome.rawValue] = copy; model.updateGame(game, media: [asset]); importError = nil
        } catch { importError = error.localizedDescription }
    }
    private func simulate() {
        stop(); elapsed = 0; manualPreview = false; simulating = true
        do {
            let id = rule.audio == .switchMusic ? rule.musicID : model.page.musicLayer?.assetID
            if rule.audio != .stop, let id, let url = model.assets.url(id) {
                audioPlayer = try AVAudioPlayer(contentsOf: url); audioPlayer?.volume = Float(rule.musicVolume)
                if rule.audio != .switchMusic { audioPlayer?.currentTime = min(model.playhead, max(0, (audioPlayer?.duration ?? 0)-0.1)) }
                audioPlayer?.play()
            }
            if let id = rule.resultSoundID, let url = model.assets.url(id) {
                soundPlayer = try AVAudioPlayer(contentsOf: url); soundPlayer?.volume = Float(rule.resultVolume); soundPlayer?.play()
            }
        } catch { importError = error.localizedDescription }
    }
    private func stop() { simulating = false; audioPlayer?.stop(); soundPlayer?.stop(); audioPlayer = nil; soundPlayer = nil }
}
