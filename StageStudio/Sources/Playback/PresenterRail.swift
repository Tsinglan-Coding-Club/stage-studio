import AppKit
import SwiftUI

/// 流程始终可见。选择不改变现场，只有明确跳转或双击才执行。
struct PresenterRail: View {
    @ObservedObject var model: EditorStore
    @ObservedObject var player: ShowPlayer
    @Binding var selection: UUID?
    let layout: PresenterLayout
    @State private var showJump = false
    @State private var number = ""
    @FocusState private var enteringPage: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var target: StagePage? {
        guard let selection else { return nil }
        return player.pages.first { $0.id == selection }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("演出流程", "Run of Show")).font(.system(size: layout.textSize + 1, weight: .semibold))
                Spacer(minLength: 3)
                Text("\(player.index + 1) / \(player.pages.count)").monospacedDigit()
                    .foregroundStyle(PresenterStyle.secondary).font(.system(size: layout.smallSize))
            }.padding(.horizontal, layout.margin).frame(height: layout.caption)
            PresenterStyle.rule
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(player.project.acts) { act in
                            ForEach(act.scenes) { scene in
                                if !scene.pages.isEmpty {
                                    Text(act.name + "  " + scene.name)
                                        .foregroundStyle(PresenterStyle.secondary)
                                        .font(.system(size: layout.smallSize, weight: .medium)).lineLimit(1)
                                        .padding(.horizontal, 9)
                                        .frame(height: layout.compact ? 27 : layout.wide ? 41 : 35)
                                        .help(act.name + "  " + scene.name)
                                }
                                ForEach(scene.pages) { page in slide(page).id(page.id) }
                            }
                        }
                    }.padding(.horizontal, 8).padding(.vertical, 5)
                }.onAppear { proxy.scrollTo(player.page.id, anchor: .center) }
                    .onChange(of: player.index) { old, new in
                        let animate = !reduceMotion && abs(new - old) == 1
                        withAnimation(animate ? .easeOut(duration: 0.16) : nil) {
                            proxy.scrollTo(player.page.id, anchor: .center)
                        }
                    }
            }
            PresenterStyle.rule
            HStack(spacing: 6) {
                if model.consoleLocked {
                    Label(L("跳转已锁定", "Jumps locked"), systemImage: "lock.fill")
                        .foregroundStyle(PresenterStyle.caution)
                    Spacer(minLength: 0)
                } else if let target {
                    Button { selection = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel(L("取消选取", "Clear Selection")).help(L("取消选取", "Clear Selection"))
                    Text(PresenterCue.name(target)).lineLimit(1).help(target.name)
                    Spacer(minLength: 1)
                    Button(L("跳转", "Jump")) { jump(target.id) }.buttonStyle(.borderedProminent).fixedSize()
                } else {
                    Text(L("双击可跳转", "Double-click to jump")).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button(L("跳转至…", "Jump…")) { number = ""; showJump = true }
                        .fixedSize().help(L("按页码跳转", "Jump to a slide by number"))
                        .popover(isPresented: $showJump, arrowEdge: .bottom) { jumpPicker }
                }
            }.font(.system(size: layout.smallSize)).foregroundStyle(PresenterStyle.secondary)
                .padding(.horizontal, layout.margin).frame(height: layout.compact ? 42 : 50)
        }.background(PresenterStyle.rail)
            .onChange(of: player.generation) { _, _ in showJump = false }
            .onChange(of: model.consoleLocked) { _, locked in
                if locked { showJump = false; selection = nil }
            }
    }
    private var jumpPicker: some View {
        let n = Int(number) ?? 0
        let page = (1...player.pages.count).contains(n) ? player.pages[n - 1] : nil
        return VStack(alignment: .leading, spacing: 12) {
            Text(L("跳转至幻灯片", "Jump to Slide")).font(.headline)
            TextField(L("输入页码 1–\(player.pages.count)", "Slide number 1–\(player.pages.count)"), text: $number).focused($enteringPage)
            Text(page.map(PresenterCue.name) ?? L("请选择有效页码", "Enter a valid slide number"))
                .lineLimit(2).foregroundStyle(PresenterStyle.secondary)
            HStack {
                Spacer()
                Button(L("取消", "Cancel")) { showJump = false }.keyboardShortcut(.cancelAction)
                Button(L("跳转", "Jump")) {
                    showJump = false
                    if let page { jump(page.id) }
                }.keyboardShortcut(.defaultAction).disabled(page == nil || page?.id == player.page.id)
            }
        }.frame(width: 230).padding(16).environment(\.colorScheme, .dark)
            .onAppear { enteringPage = true }
    }
    private func jump(_ id: UUID) {
        guard !model.consoleLocked else { return }
        selection = nil
        if id != player.page.id { player.jump(id) }
    }
    private func slide(_ page: StagePage) -> some View {
        let live = player.page.id == page.id
        let selected = selection == page.id
        let number = (player.pages.firstIndex { $0.id == page.id } ?? 0) + 1
        let thumbWidth: CGFloat = layout.wide ? 80 : 62
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        return HStack(spacing: layout.compact ? 7 : 9) {
            Text(PresenterCue.index(number)).monospacedDigit()
                .font(.system(size: layout.smallSize)).foregroundStyle(live ? .white : PresenterStyle.secondary)
                .frame(minWidth: 18, alignment: .trailing)
            if layout.showThumbnails {
                Image(nsImage: player.assets.thumbnail(player.project.resolvedPage(page))).resizable().interpolation(.high)
                    .frame(width: thumbWidth, height: thumbWidth/3.2)
                    .overlay(Rectangle().strokeBorder(Color.white.opacity(0.22)))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(PresenterCue.name(page)).lineLimit(1)
                    .font(.system(size: layout.textSize, weight: live ? .semibold : .regular))
                Text(PresenterCue.condition(page)).lineLimit(1)
                    .font(.system(size: layout.smallSize - 1)).foregroundStyle(live ? .white.opacity(0.9) : PresenterStyle.secondary)
            }
            Spacer(minLength: 0)
            if live { Image(systemName: player.paused ? "pause.fill" : "play.fill").font(.system(size: 10)) }
        }.padding(.horizontal, 9).frame(height: layout.row)
            .background(live ? Color(hex: "#175FB5") : selected ? Color.white.opacity(0.1) : .clear, in: shape)
            .overlay(shape.strokeBorder(selected ? PresenterStyle.blue : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { jump(page.id) }
            .onTapGesture { selection = live ? nil : page.id }
            .accessibilityElement(children: .combine).accessibilityLabel(L("第 \(number) 张，\(page.name)，\(PresenterCue.condition(page))", "Slide \(number), \(page.name), \(PresenterCue.condition(page))"))
            .accessibilityAction { selection = live ? nil : page.id }
            .accessibilityAction(named: L("跳转", "Jump")) { jump(page.id) }
            .help((live ? L("当前页  ", "Current slide  ") : L("双击跳转  ", "Double-click to jump  ")) + page.name + " · " + PresenterCue.condition(page))
    }
}

/// 「下一页」始终对应右方向键。自动结算可能跳往其他页面，另列其目标和触发条件。
struct PresenterUpcoming: View {
    @ObservedObject var model: EditorStore
    @ObservedObject var player: ShowPlayer
    let layout: PresenterLayout
    @Binding var showOutput: Bool
    private var output: PresenterOutput { PresenterOutput(model, player) }
    var body: some View {
        ProgramRail(model: model, player: player, monitor: player.outputMeter,
                    layout: layout, showOutput: $showOutput, flow: { flow }, controls: { audience })
    }
    private var flow: some View {
        let outcome = player.flow.outcome
        let pending = player.pendingDecision
        let manual = player.flow.plannedDecision
        let action = PresenterCue.action(pending ?? manual, pages: player.pages, current: player.index)
        let manualTitle = PresenterCue.action(manual, pages: player.pages, current: player.index)
        let suspended = player.flow.manualOverride || player.flow.automaticCancelled
        let condition = PresenterCue.condition(player.flow, at: player.time)
        let frozen = player.paused && !suspended && pending != nil && pending != .hold
        let trigger = frozen ? L("暂停计时 · ", "Paused · ") + condition : condition
        return VStack(alignment: .leading, spacing: layout.compact ? 6 : 10) {
            HStack(spacing: 6) {
                Text(L("演出推进", "Slide Advance")).fontWeight(.semibold).foregroundStyle(.white)
                Spacer(minLength: 0)
                if let outcome { Text(outcome.result.title).foregroundStyle(PresenterStyle.caution) }
            }.font(.system(size: layout.textSize))
            Text(trigger).lineLimit(1).font(.system(size: layout.textSize + 1, weight: .medium).monospacedDigit())
                .foregroundStyle(suspended || frozen ? PresenterStyle.caution : .white).help(trigger)
            if let outcome, !player.flow.consumed {
                HStack(spacing: 6) {
                    Text(action).lineLimit(2).help(action)
                    Spacer(minLength: 0)
                    if manual != nil && manual != .hold && outcome.policy.action != .hold {
                        Button(pending != nil && manual != pending ? L("手动重试", "Retry Now") : L("执行结算", "Apply Outcome")) { player.applyResult() }
                            .controlSize(.small).fixedSize().disabled(player.mediaRecoveryRequired)
                            .help(L("立即执行  ", "Run now  ") + manualTitle)
                    }
                }
                if !suspended, let left = player.automaticRetriesRemaining {
                    Text(L("剩余自动重试  \(left) 次", "Auto retries left  \(left)")).monospacedDigit()
                }
            } else if suspended {
                Text(L("等待人工推进", "Waiting for manual advance")).foregroundStyle(PresenterStyle.caution)
            } else if player.flow.consumed {
                Text(L("本页动作已完成", "Slide action completed"))
            } else if player.page.advance == .gameResult {
                let status = player.presentation?.status ?? player.status
                Text(status).lineLimit(1).help(status)
                if layout.bodyHeight >= 490 {
                    let success = player.flow.policy(for: .success)
                    let failure = player.flow.policy(for: .failure)
                    if success == failure {
                        rule(L("成功 / 失败", "Success / Failure"), success)
                    } else {
                        rule(L("成功", "Success"), success)
                        rule(L("失败", "Failure"), failure)
                    }
                    if layout.bodyHeight >= 610 {
                        rule(L("未开局", "Not started"), player.flow.policy(for: .unstarted))
                        rule(L("人工中止", "Aborted"), player.flow.policy(for: .aborted))
                    }
                }
            } else if !player.canAdvance {
                Text(L("已到最后一页", "Last slide"))
            } else {
                let target = L("目标  ", "Target  ") + PresenterCue.index(player.index + 2) + "  " + PresenterCue.name(player.pages[player.index + 1])
                Text(target).lineLimit(1).help(target)
            }
        }.font(.system(size: layout.smallSize)).foregroundStyle(PresenterStyle.secondary)
            .padding(.vertical, layout.compact ? 11 : layout.wide ? 24 : 17)
    }
    private func rule(_ name: String, _ policy: Settlement) -> some View {
        let target = PresenterCue.rule(policy, pages: player.pages, index: player.index)
        return HStack(spacing: 6) {
            Text(name).fixedSize()
            Spacer(minLength: 0)
            Text(target).lineLimit(1).help(target)
        }
    }
    private var audience: some View {
        let hasBackup = player.project.backupAssetID.flatMap(player.assets.image) != nil
        let target = model.outputLabel + (model.outputIsFullscreen || model.previewWindow ? (model.stretch ? L(" · 拉伸补偿", " · Stretch correction") : L(" · 原生 32:10", " · Native 32:10")) : "")
        return VStack(alignment: .leading, spacing: layout.compact ? 6 : 10) {
            HStack(spacing: 4) {
                Text(L("观众输出", "Audience Output")).font(.system(size: layout.textSize, weight: .semibold)).foregroundStyle(.white)
                Spacer(minLength: 0)
                Button(L("显示器…", "Displays…")) { showOutput = true }.buttonStyle(.plain)
                    .foregroundStyle(model.consoleLocked ? PresenterStyle.secondary.opacity(0.45) : PresenterStyle.blue)
                    .disabled(model.consoleLocked)
            }
            Label(target, systemImage: "display").lineLimit(1).help(target)
            if !player.silent { PresenterAudioRoute(silent: false, interrupted: player.mediaRecoveryRequired, preferredUID: model.preferredAudioUID) }
            if model.outputLocked {
                HStack(spacing: 7) {
                    Button(L("重新连接", "Reconnect")) { model.reconnectAudience?() }
                    Button(L("恢复画面", "Restore")) { model.restoreAudience?() }.disabled(!output.canRestore)
                }.controlSize(.small)
            } else if output.canRestore {
                HStack(spacing: 5) {
                    Text(output.title).lineLimit(1).foregroundStyle(output.color)
                    Spacer(minLength: 0)
                    Button(L("恢复画面", "Restore")) { model.restoreAudience?() }.controlSize(.small).fixedSize()
                        .help(L("解除遮幕和备用输出，返回实况，不改变播放或暂停状态", "Clear blackout and backup output. Return to the current slide without changing playback."))
                }
            } else {
                Label(hasBackup ? L("备用画面已预载", "Backup image ready") : L("备用画面为黑场", "Backup is a black screen"), systemImage: hasBackup ? "checkmark.circle" : "rectangle.fill")
                    .lineLimit(1)
            }
        }.font(.system(size: layout.smallSize)).foregroundStyle(PresenterStyle.secondary)
            .padding(.vertical, layout.compact ? 11 : layout.wide ? 24 : 17)
    }
}

struct PresenterDisplays: View {
    @ObservedObject var model: EditorStore
    @ObservedObject var player: ShowPlayer
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("观众显示器", "Audience Display")).font(.headline)
            if let message = model.outputNotice {
                Text(message).foregroundStyle(PresenterStyle.caution).fixedSize(horizontal: false, vertical: true)
            }
            Picker(L("显示器", "Display"), selection: $model.displayNumber) {
                Text(L("自动选择独立外接屏", "Auto-select an extended display")).tag(UInt32?.none)
                if let id = model.displayNumber, !NSScreen.screens.contains(where: { $0.studioID == id }) {
                    Text(L("原显示器已断开", "Previous display disconnected")).tag(Optional(id))
                }
                ForEach(NSScreen.screens, id: \.studioID) { screen in
                    Text(screen.localizedName).tag(screen.studioID)
                }
            }.labelsHidden().frame(maxWidth: .infinity).onChange(of: model.displayNumber) { _, _ in model.refreshAudience?() }
            Picker(L("画幅", "Aspect Ratio"), selection: $model.stretch) {
                Text(L("原生 32:10", "Native 32:10")).tag(false)
                Text(L("拉伸补偿", "Stretch Correction")).tag(true)
            }.pickerStyle(.segmented).labelsHidden().onChange(of: model.stretch) { _, _ in model.refreshAudience?() }
            Text(model.stretch ? L("舞台处理器强制拉满 32:10 时，提前压缩整帧。", "Pre-compress the frame if the stage processor stretches it to fill 32:10.") : L("按舞台原始比例显示完整画面。", "Show the full frame at its original aspect ratio."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !model.outputLocked && !model.outputIsExternal {
                Divider()
                Toggle(L("显示独立观众预览窗", "Show Separate Audience Preview"), isOn: $model.previewWindow)
                    .onChange(of: model.previewWindow) { _, _ in model.refreshAudience?() }
                Button(model.outputIsFullscreen ? L("退出全屏投送  ⇧⌘F", "Exit Full Screen  ⇧⌘F") : L("全屏投送  ⇧⌘F", "Enter Full Screen  ⇧⌘F")) { model.toggleAudience?() }
            }
            Divider()
            HStack {
                Button(L("重新连接显示器", "Reconnect Display")) { model.reconnectAudience?() }
                if PresenterOutput(model, player).canRestore {
                    Button(L("恢复观众画面", "Restore Output")) { model.restoreAudience?() }
                }
            }
        }.frame(width: StudioLanguage.isEnglish ? 372 : 318).padding(18)
    }
}
