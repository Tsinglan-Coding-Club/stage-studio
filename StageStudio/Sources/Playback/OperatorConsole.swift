import SwiftUI
import AppKit

/// 编辑器与舞台共用只读播放快照。这里的选择、计时、字号和检查器都仅属于演讲者。
struct OperatorConsole: View {
    @ObservedObject var model: EditorStore
    @ObservedObject var player: ShowPlayer
    @State private var timer = PresenterTimer()
    @State private var countdown = ShowCountdown()
    @State private var showCountdown = false
    @State private var showPerformance = false
    @State private var showMixer = false
    @State private var showOutput = false
    @State private var jumpTarget: UUID?
    @State private var confirmStop = false
    @AppStorage("presenterNoteTypeSize") private var noteSize = 22.0
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private var location: String {
        guard let at = player.project.locate(player.page.id) else { return "" }
        let act = player.project.acts[at.act]
        return act.name + "  /  " + act.scenes[at.scene].name
    }
    private var output: PresenterOutput { PresenterOutput(model, player) }
    var body: some View {
        GeometryReader { proxy in
            // 遮幕横幅先占布局空间，监看画面让出备注与舞台提示所需高度。
            let noteReserve = max(98, min(42, max(15, noteSize)) * 3 + 24)
                + (player.page.stageCues?.isEmpty == false ? 76 : 0)
            let l = PresenterLayout(width: proxy.size.width,
                                    height: max(0, proxy.size.height - (player.blackout ? 30 : 0)),
                                    noteReserve: noteReserve)
            VStack(spacing: 0) {
                if player.blackout {
                    HStack(spacing: 8) {
                        Image(systemName: "rectangle.slash.fill")
                        Text(L("观众屏已遮幕 — 音画与计时仍在运行", "AUDIENCE BLACKOUT ACTIVE — Playback and timing continue"))
                            .font(.system(size: l.textSize, weight: .bold))
                        Spacer()
                        Button(L("解除遮幕 (B)", "End Blackout (B)")) { player.toggleBlackout(soft: false) }
                            .buttonStyle(.plain)
                            .font(.system(size: l.smallSize, weight: .semibold))
                            .padding(.horizontal, 10).padding(.vertical, 3)
                            .background(Color.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 4))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, l.margin)
                    .frame(height: 30)
                    .background(Color(hex: "#B52825"))
                }
                toolbar(l)
                PresenterStyle.rule
                HStack(alignment: .top, spacing: 0) {
                    PresenterRail(model: model, player: player, selection: $jumpTarget, layout: l)
                        .frame(width: l.railWidth, height: l.bodyHeight)
                    PresenterStyle.divider
                    current(l)
                    PresenterStyle.divider
                    PresenterUpcoming(model: model, player: player, layout: l, showOutput: $showOutput)
                        .frame(width: l.rightWidth, height: l.bodyHeight)
                }.frame(height: l.bodyHeight)
                PresenterStyle.rule
                PresenterLiveControls(model: model, player: player, layout: l)
                    .frame(height: l.devices).background(PresenterStyle.surface)
                PresenterStyle.rule
                transport(l)
                PresenterStyle.rule
                status(l)
            }
        }.background(PresenterStyle.backdrop).foregroundStyle(.white)
            .tint(PresenterStyle.blue).environment(\.colorScheme, .dark)
            .onAppear { timer.attach(elapsed: player.time, paused: player.paused, now: now) }
            .onChange(of: player.paused) { _, value in timer.update(paused: value, now: now) }
            .onChange(of: player.generation) { _, _ in jumpTarget = nil; confirmStop = false }
            .onChange(of: model.consoleLocked) { _, locked in
                if locked { showOutput = false; jumpTarget = nil }
            }
            .confirmationDialog(L("中止本轮游戏？", "Abort this round?"), isPresented: $confirmStop, titleVisibility: .visible) {
                Button(L("中止本轮", "Abort Round"), role: .destructive) { player.abort() }
                Button(L("取消", "Cancel"), role: .cancel) {}
            } message: { Text(L("将执行本页设置的人工中止规则。", "This will apply the manual abort rule for this slide.")) }
            .confirmationDialog(L("结束放映并返回编辑？", "End the show and return to the editor?"), isPresented: $model.confirmingShowExit, titleVisibility: .visible) {
                Button(L("结束放映", "End Show"), role: .destructive) { model.endPlayback() }
                Button(L("取消", "Cancel"), role: .cancel) {}
            } message: { Text(L("播放和观众输出将同时停止。", "Playback and audience output will both stop.")) }
    }
    private func toolbar(_ l: PresenterLayout) -> some View {
        HStack(spacing: l.compact ? 12 : 18) {
            Label(player.project.title, systemImage: "rectangle.on.rectangle.angled")
                .font(.system(size: l.compact ? 15 : 17, weight: .semibold))
                .lineLimit(1).help(player.project.title)
            Text(location).font(.system(size: l.textSize)).foregroundStyle(PresenterStyle.secondary)
                .lineLimit(1).help(location)
            Spacer(minLength: 6)
            Group {
                if model.rehearsal || player.silent {
                    Label(player.silent ? L("无声排练", "Silent Rehearsal") : L("排练模式", "Rehearsal"),
                          systemImage: player.silent ? "speaker.slash.fill" : "play.rectangle.fill")
                        .font(.system(size: l.smallSize, weight: .bold))
                        .foregroundStyle(player.silent ? Color(hex: "#18140C") : PresenterStyle.caution)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(player.silent ? PresenterStyle.caution : PresenterStyle.caution.opacity(0.18),
                                    in: Capsule())
                }
                Button {
                    model.consoleLocked.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: model.consoleLocked ? "lock.fill" : "lock.open")
                        if !l.compact {
                            Text(model.consoleLocked ? L("已锁定", "Locked") : L("锁定控制台", "Lock Console"))
                        }
                    }
                    .foregroundStyle(model.consoleLocked ? Color(hex: "#18140C") : PresenterStyle.secondary)
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(model.consoleLocked ? PresenterStyle.caution : Color.white.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)
                .keyboardShortcut("l", modifiers: [.control, .command])
                .help(L("锁定误触操作（结束放映、跳页、显示器设置、重播）  ⌃⌘L", "Lock risky controls (End Show, jumps, Displays, Replay)  ⌃⌘L"))
                Button { showOutput.toggle() } label: {
                    HStack(spacing: 7) {
                        Image(systemName: model.outputLocked ? "exclamationmark.triangle.fill" : "display")
                        Text(output.title)
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium))
                    }.foregroundStyle(model.consoleLocked ? PresenterStyle.secondary.opacity(0.5) : output.color).frame(height: 30).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(model.consoleLocked).help(L("配置观众显示器与输出画幅", "Choose the audience display and aspect ratio"))
                    .popover(isPresented: $showOutput, arrowEdge: .bottom) {
                        PresenterDisplays(model: model, player: player).environment(\.colorScheme, .dark)
                    }
                PresenterStyle.divider.frame(height: 27)
                HStack(spacing: 9) {
                    timerControl(l)
                    Button {
                        let moment = now
                        countdown.resetElapsed(from: timer.read(at: moment))
                        timer.reset(paused: player.paused, now: moment)
                    } label: {
                        Image(systemName: "arrow.counterclockwise").frame(width: 22, height: 28).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(L("放映计时器归零，不影响播放", "Reset the show timer without affecting playback")).accessibilityLabel(L("计时器归零", "Reset Show Timer"))
                }
                PresenterStyle.divider.frame(height: 27)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(context.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                        .font(.system(size: l.compact ? 19 : 22, weight: .regular).monospacedDigit())
                }
                PresenterStyle.divider.frame(height: 27)
                Button {
                    model.requestPlaybackExit()
                } label: {
                    Label(L("结束放映", "End Show"), systemImage: "xmark.circle").frame(height: 30).contentShape(Rectangle())
                        .foregroundStyle(model.consoleLocked ? PresenterStyle.secondary.opacity(0.45) : .white)
                }.buttonStyle(.plain).disabled(model.consoleLocked).help(model.consoleLocked ? L("请先解锁控制台 (⌃⌘L)", "Unlock the console first (⌃⌘L)") : L("返回编辑器  Esc", "Return to the editor  Esc"))
            }.font(.system(size: l.smallSize, weight: .medium)).fixedSize(horizontal: true, vertical: false)
        }.padding(.horizontal, l.margin).frame(height: l.top).background(PresenterStyle.toolbar)
    }
    private func timerControl(_ layout: PresenterLayout) -> some View {
        Button { showCountdown = true } label: {
            // 放映暂停时不会收到播放器刷新，开演倒数仍需独立更新。
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let moment = now
                let elapsed = timer.read(at: moment)
                let left = countdown.remaining(at: elapsed, now: moment)
                let title = left.map { $0 < 0 ? L("超时", "Overtime") : countdown.clock.title } ?? L("放映用时", "Elapsed")
                let color: Color = left.map { $0 < 0 ? PresenterStyle.alert : $0 <= 30 ? PresenterStyle.caution : .white } ?? .white
                HStack(spacing: 7) {
                    Image(systemName: "timer")
                    if !layout.compact || left != nil {
                        Text(title).font(.system(size: layout.smallSize)).foregroundStyle(PresenterStyle.secondary)
                    }
                    Text(countdown.label(at: elapsed, now: moment)).font(.system(size: layout.compact ? 19 : 22, weight: .medium).monospacedDigit())
                }.foregroundStyle(color).contentShape(Rectangle())
            }
        }.buttonStyle(.plain)
            .help(L("设置演出倒计时", "Set show countdown"))
            .popover(isPresented: $showCountdown) {
                CountdownPanel(player: player, countdown: $countdown, timer: timer)
            }
    }

    private func current(_ l: PresenterLayout) -> some View {
        let stateColor = player.error != nil ? PresenterStyle.alert : player.paused || player.awaitingMedia ? PresenterStyle.caution : PresenterStyle.live
        let stateName = player.error != nil ? L("播放中断", "Interrupted") : player.paused ? L("已暂停", "Paused") : player.awaitingMedia ? L("载入中", "Loading") : L("正在播放", "Playing")
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: l.compact ? 8 : 12) {
                HStack(spacing: 7) {
                    Circle().fill(stateColor).frame(width: 8, height: 8)
                    Text(stateName).font(.system(size: l.textSize, weight: .medium)).foregroundStyle(stateColor)
                }.fixedSize()
                Text(PresenterCue.index(player.index + 1) + "  " + PresenterCue.name(player.page))
                    .font(.system(size: l.compact ? 18 : l.wide ? 23 : 20, weight: .semibold))
                    .lineLimit(1).help(player.page.name)
                Spacer(minLength: 2)
                if let step = player.nextAnimationStep {
                    Button(L("动画 \(step)  N", "Build \(step)  N")) { player.advanceAnimation() }
                        .disabled(!player.canAdvanceAnimation).controlSize(.small)
                        .help(L("触发下一组动画，保留当前页", "Run the next build without changing slides"))
                }
                Text(L("本页", "Slide")).font(.system(size: l.smallSize)).foregroundStyle(PresenterStyle.secondary).fixedSize()
                Text(PresenterTimer.text(player.time))
                    .font(.system(size: l.compact ? 19 : l.wide ? 26 : 22, weight: .regular).monospacedDigit()).fixedSize()
            }.frame(height: l.caption)
            ZStack {
                Color.black
                // 即使输出切到黑场、结算或转场，主监看仍连续显示当前页。
                CleanStage(frame: player.currentSlideFrame())
                    .frame(width: l.pictureHeight * 3.2, height: l.pictureHeight)
            }.frame(width: l.innerWidth, height: l.pictureHeight).clipped()
                .overlay(Rectangle().strokeBorder(PresenterStyle.line))
                .accessibilityLabel(L("当前舞台监看，", "Stage monitor, ") + player.page.name)
            PresenterMusic(player: player, layout: l).frame(height: l.music)
            PresenterStyle.rule
            HStack(spacing: 5) {
                Text(L("演讲者备注", "Presenter Notes")).font(.system(size: l.textSize, weight: .semibold))
                Spacer()
                Button { noteSize = max(15, noteSize - 2) } label: {
                    Image(systemName: "textformat.size.smaller").frame(width: 30, height: 28).contentShape(Rectangle())
                }.help(L("减小备注字号", "Decrease Note Size")).accessibilityLabel(L("减小备注字号", "Decrease Note Size")).disabled(noteSize <= 15)
                Button { noteSize = min(42, noteSize + 2) } label: {
                    Image(systemName: "textformat.size.larger").frame(width: 30, height: 28).contentShape(Rectangle())
                }.help(L("增大备注字号", "Increase Note Size")).accessibilityLabel(L("增大备注字号", "Increase Note Size")).disabled(noteSize >= 42)
            }.buttonStyle(.plain).foregroundStyle(PresenterStyle.secondary).frame(height: l.noteHeader)
            VStack(alignment: .leading, spacing: 0) {
                if player.page.stageCues?.isEmpty == false {
                    PresenterStageCue(player: player, layout: l)
                }
                ScrollView {
                    if player.page.notes.isEmpty {
                        Text(L("无演讲者备注", "No presenter notes"))
                            .foregroundStyle(PresenterStyle.secondary)
                            .font(.system(size: min(42, max(15, noteSize)))).lineSpacing(6)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    } else {
                        PresenterNoteRichText(text: player.page.notes, fontSize: noteSize)
                    }
                }.id(player.page.id)
            }.frame(height: max(0, l.notesHeight), alignment: .topLeading)
        }.padding(.horizontal, l.margin).padding(.bottom, l.margin)
            .frame(width: l.centerWidth, height: l.bodyHeight, alignment: .topLeading)
    }
    private func transport(_ l: PresenterLayout) -> some View {
        let locked = model.outputLocked
        return HStack(spacing: l.compact || l.condensedCommands ? 7 : l.wide ? 14 : 10) {
            Button { player.back() } label: { Label(L("上一页", "Previous"), systemImage: "chevron.left") }
                .disabled(!player.canBack).help(L("上一页  ←", "Previous slide  ←"))
            Button { player.next() } label: {
                HStack(spacing: 12) {
                    Text(L("下一页", "Next")).fontWeight(.semibold)
                    Image(systemName: "chevron.right")
                }.frame(minWidth: l.compact ? 72 : 94)
            }.buttonStyle(PresenterCommandStyle(layout: l, kind: .accent))
                .disabled(!player.canAdvance).help(L("按顺序进入下一页  → 或回车", "Advance to the next slide in order  → or Return"))
            Button { player.togglePause() } label: {
                PresenterToggleLabel(title: L("暂停", "Pause"), alternate: L("继续", "Resume"), active: player.paused,
                                     icon: player.paused ? "play.fill" : "pause.fill")
            }.buttonStyle(PresenterCommandStyle(layout: l, kind: player.paused ? .active : .standard))
                .disabled(player.error != nil).help(L("暂停或继续音画、计时与判定  P", "Pause or resume media, timing and scoring  P"))
            PresenterStyle.divider.frame(height: 27).padding(.horizontal, l.compact ? 3 : 7)
            Button { player.toggleManual() } label: {
                PresenterToggleLabel(title: L("手动接管", "Take Control"), alternate: L("恢复自动", "Resume Auto"),
                                     active: player.flow.manualOverride, icon: l.condensedCommands ? nil : "hand.raised")
            }.buttonStyle(PresenterCommandStyle(layout: l, kind: player.flow.manualOverride ? .active : .standard))
                .help(L("手动接管保留音画，取消本页自动动作。恢复自动不会补执行过期指令。", "Keep media playing and cancel automatic actions on this slide. Resuming skips actions whose triggers have passed."))
            Button { player.retryRound() } label: {
                if l.condensedCommands { Text(L("本轮重试", "Retry Round")) }
                else { Label(L("本轮重试", "Retry Round"), systemImage: "arrow.triangle.2.circlepath") }
            }.disabled(!player.canRetryRound)
                .help(player.musicStatus?.switched == true ? L("已切换结算音乐，请使用整页重播", "Outcome music is playing. Use Replay Slide.") : L("保留原曲位置，重置本轮成绩与入场进度", "Keep the music position and reset scores and player entries"))
            Button { player.replayPage() } label: {
                if l.condensedCommands { Text(L("整页重播", "Replay Slide")) }
                else { Label(L("整页重播", "Replay Slide"), systemImage: "arrow.counterclockwise") }
            }.disabled(model.consoleLocked)
                .help(model.consoleLocked ? L("请先解锁控制台 (⌃⌘L)", "Unlock the console first (⌃⌘L)") : L("从零重播本页，重置音乐与成绩  R", "Replay this slide from the start and reset music and scores  R"))
            if player.page.game != nil {
                Button(L("中止本轮…", "Abort Round…")) { confirmStop = true }
                    .disabled(!player.canAbortRound)
                    .help(player.paused ? L("暂停期间不会结算或播放音效，请先继续播放", "Resume playback first. Outcomes and sound effects are suspended while paused.") : L("执行本页的人工中止规则", "Apply the manual abort rule for this slide"))
            }
            Spacer(minLength: 6)
            Button { player.toggleBackup() } label: {
                PresenterToggleLabel(title: L("备用画面", "Backup"), alternate: L("退出备用", "Hide Backup"),
                                     active: !locked && player.backupVisible, icon: "rectangle.on.rectangle")
            }.buttonStyle(PresenterCommandStyle(layout: l, kind: player.backupVisible ? .active : .standard))
                .disabled(locked || player.blackout)
                .help(L("仅切换观众画面。没有指定备用图时输出黑场。", "Switch the audience display only. The screen goes black if no backup image is set."))
            HStack(spacing: 2) {
                Button { player.toggleBlackout(soft: false) } label: {
                    PresenterToggleLabel(title: L("紧急遮幕", "Blackout"), alternate: L("解除遮幕", "End Blackout"),
                                         active: !locked && player.blackout, icon: !locked && player.blackout ? "rectangle" : "rectangle.slash")
                }.buttonStyle(PresenterCommandStyle(layout: l, kind: player.blackout ? .active : .emergency))
                    .disabled(locked).help(L("切换观众屏遮幕（硬切），播放与音频保持不变  B；柔和淡出 ⇧B", "Toggle blackout (instant cut) without affecting playback or sound  B; soft fade ⇧B"))
                Menu {
                    Button(player.blackout ? L("立即解除遮幕 (B)", "End Blackout Now (B)") : L("硬切遮幕 (B)", "Instant Blackout (B)")) {
                        player.toggleBlackout(soft: false)
                    }
                    Button(player.blackout ? L("柔和淡入画面 0.35s (⇧B)", "Soft Fade In 0.35s (⇧B)") : L("柔和淡出遮幕 0.35s (⇧B)", "Soft Fade Out 0.35s (⇧B)")) {
                        player.toggleBlackout(soft: true)
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 18, height: l.commandSize)
                        .background((player.blackout ? Color(hex: "#66502D") : Color(hex: "#B53431")).opacity(locked ? 0.25 : 1),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(locked)
                .help(L("选择遮幕方式（硬切或柔和淡出）", "Choose blackout transition (instant or soft fade)"))
            }
        }.buttonStyle(PresenterCommandStyle(layout: l)).padding(.horizontal, l.margin)
            .frame(height: l.controls).background(PresenterStyle.toolbar)
    }
    private func status(_ l: PresenterLayout) -> some View {
        let error = player.error
        let notice = model.outputNotice
        return HStack(spacing: 10) {
            Button { showPerformance.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "waveform.path.ecg")
                    Text(player.statistics.hertz.map { String(format: "%.0f Hz", $0) } ?? "— Hz").monospacedDigit()
                }.foregroundStyle(PresenterStyle.blue).frame(height: 26).contentShape(Rectangle())
            }.fixedSize().buttonStyle(.plain).help(L("性能监视", "Performance Monitor"))
                .popover(isPresented: $showPerformance, arrowEdge: .top) {
                    PerformancePanel(player: player, model: model)
                }
            Button { showMixer.toggle() } label: {
                Label(L("混音台", "Mixer"), systemImage: "slider.horizontal.3")
                    .frame(height: 26).contentShape(Rectangle())
            }.fixedSize().buttonStyle(.plain).foregroundStyle(PresenterStyle.blue)
                .help(L("临时调整本页混音", "Adjust this slide’s live mix"))
                .popover(isPresented: $showMixer, arrowEdge: .top) {
                    LiveMixerPanel(player: player).environment(\.colorScheme, .dark)
                }
            PresenterStyle.divider.frame(height: 14)
            if error != nil || notice != nil {
                let message = [error, notice].compactMap { $0 }.joined(separator: "   ·   ")
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(PresenterStyle.caution)
                Text(message).foregroundStyle(PresenterStyle.caution).lineLimit(1).help(message)
                Spacer(minLength: 1)
                if error != nil {
                    Button(player.mediaRecoveryRequired ? L("恢复媒体", "Recover Media") : L("重新载入本页", "Reload Slide")) { player.recover() }
                        .fixedSize()
                }
                if notice != nil {
                    Button(L("显示器设置", "Display Settings")) { showOutput = true }.fixedSize()
                }
            } else {
                Image(systemName: "lock.fill")
                Text(L("演出版本已锁定", "Show snapshot locked")).fixedSize()
                PresenterStyle.divider.frame(height: 15).padding(.horizontal, 5)
                if output.canRestore {
                    let message = output.title + L(" · 控制台继续监看当前页", " · Console still shows the current slide")
                    Text(message).foregroundStyle(output.color).lineLimit(1).help(message)
                } else if let warning = player.warmupWarning {
                    Text(warning).help(warning).lineLimit(1).foregroundStyle(PresenterStyle.caution)
                } else if player.awaitingMedia {
                    Text(player.status).foregroundStyle(PresenterStyle.caution).lineLimit(1).help(player.status)
                } else if !player.lastSignal.isEmpty {
                    Text(L("最近事件  ", "Last event  ") + player.lastSignal).lineLimit(1).help(player.lastSignal)
                } else {
                    let feedback = player.presentation?.feedback ?? player.status
                    Text(feedback).lineLimit(1).help(feedback)
                }
                Spacer(minLength: 8)
                if let score = player.presentation?.score, !score.isEmpty {
                    Text(L("本轮成绩  ", "Round score  ") + score).monospacedDigit().lineLimit(1).help(score)
                    PresenterStyle.divider.frame(height: 15).padding(.horizontal, 5)
                }
                if !l.compact {
                    Text(L("← →  翻页    P  暂停    B  遮幕    N  动画", "← →  Slides   P  Pause   B  Blackout   N  Build")).fixedSize()
                }
            }
        }.font(.system(size: l.smallSize)).foregroundStyle(PresenterStyle.secondary)
            .padding(.horizontal, l.margin).frame(height: l.status).background(PresenterStyle.surface)
    }
}

/// 按两个状态中较宽的标题预留空间，切换时按钮与相邻操作保持原位。
private struct PresenterToggleLabel: View {
    let title: String
    let alternate: String
    let active: Bool
    let icon: String?

    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).frame(width: 19) }
            ZStack {
                Text(title).opacity(active ? 0 : 1)
                Text(alternate).opacity(active ? 1 : 0)
            }
        }.fixedSize().accessibilityElement(children: .ignore)
            .accessibilityLabel(active ? alternate : title)
    }
}

/// 舞台提示仅出现在操作台；预备期内显示倒计时与进度条，到点时绿色脉冲 1.2 秒。
private struct PresenterStageCue: View {
    @ObservedObject var player: ShowPlayer
    let layout: PresenterLayout
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let cue = player.page.stageCueStatus(at: player.time)
        let maxLead = cue.nextGroup.map(\.leadTime).max() ?? 0
        let sinceCurrent = cue.current.map { player.time - $0.time }
        let justTriggered = sinceCurrent.map { $0 >= 0 && $0 < 1.2 } ?? false
        let fraction: Double = {
            guard cue.isWarning, let remaining = cue.remaining, maxLead > 0 else { return 0 }
            return min(1, max(0, remaining / maxLead))
        }()
        let countdownText = cue.remaining.map { String(format: "-%.1fs", max(0, $0)) }
        let backgroundColor: Color = justTriggered ? PresenterStyle.live.opacity(0.18)
            : (cue.isWarning ? PresenterStyle.caution.opacity(0.14) : PresenterStyle.blue.opacity(0.11))
        let pulsePhase = justTriggered && !reduceMotion ? 0.55 + 0.45 * abs(sin((sinceCurrent ?? 0) * .pi * 2.5)) : 1.0
        return Button { expanded.toggle() } label: {
            VStack(alignment: .leading, spacing: 4) {
                if let label = cue.currentText {
                    HStack(spacing: 6) {
                        if justTriggered {
                            Circle().fill(PresenterStyle.live).frame(width: 7, height: 7).opacity(pulsePhase)
                            Text(L("立即执行", "GO NOW")).foregroundStyle(PresenterStyle.live).fontWeight(.bold)
                        } else {
                            Text(L("提示", "Cue")).foregroundStyle(PresenterStyle.live).fontWeight(.semibold)
                        }
                        Text(label).lineLimit(1)
                    }
                }
                if let next = cue.nextText {
                    HStack(spacing: 6) {
                        Text(countdownText ?? "—").monospacedDigit().fontWeight(.semibold)
                        Text(next).lineLimit(1)
                    }.foregroundStyle(cue.isWarning ? PresenterStyle.caution : PresenterStyle.secondary)
                    if cue.isWarning && maxLead > 0 {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(PresenterStyle.caution.opacity(0.22))
                                Capsule().fill(PresenterStyle.caution)
                                    .frame(width: max(2, geo.size.width * fraction))
                            }
                        }.frame(height: 4)
                    }
                }
            }.font(.system(size: layout.textSize)).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 9).padding(.vertical, 6).contentShape(Rectangle())
                .background(backgroundColor, in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(justTriggered ? PresenterStyle.live.opacity(pulsePhase) : (cue.isWarning ? PresenterStyle.caution.opacity(0.5) : .clear), lineWidth: 1))
        }.buttonStyle(.plain).padding(.bottom, 5)
            .help([cue.currentText, cue.nextText].compactMap { $0 }.joined(separator: "\n"))
            .popover(isPresented: $expanded) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(player.page.stageCues ?? []) { item in
                                HStack(alignment: .top) {
                                    Text(studioTime(item.time)).monospacedDigit().foregroundStyle(PresenterStyle.secondary)
                                    Text(item.title).fixedSize(horizontal: false, vertical: true)
                                        .foregroundStyle(cue.currentGroup.contains(item) ? PresenterStyle.live : .white)
                                }.id(item.id)
                            }
                        }.padding()
                    }.frame(width: 360, height: 255)
                    .onAppear { if let id = cue.current?.id { proxy.scrollTo(id, anchor: .center) } }
                }.environment(\.colorScheme, .dark)
            }
    }
}
