import SwiftUI

/// 常驻输入状态，连接变化直接订阅手柄服务，即使演出暂停也能看见接管进度。
struct PresenterLiveControls: View {
    @ObservedObject var model: EditorStore
    @ObservedObject var player: ShowPlayer
    let layout: PresenterLayout
    @State private var assignments = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(player.page.game == nil ? L("输入设备", "Input Devices") : L("互动状态", "Game Status"))
                    .font(.system(size: layout.textSize + 1, weight: .semibold))
                if let status = player.presentation?.positionLabel {
                    Text(layout.railWidth < 225 ? status.replacingOccurrences(of: " · ", with: "\n") : status)
                        .lineLimit(2).help(status)
                        .font(.system(size: layout.smallSize)).foregroundStyle(PresenterStyle.secondary)
                } else {
                    Text(player.presentation?.status ?? L("本页为普通页", "Standard slide")).lineLimit(2)
                        .font(.system(size: layout.smallSize)).foregroundStyle(PresenterStyle.secondary)
                }
            }.padding(.horizontal, layout.margin)
                .frame(width: layout.railWidth, alignment: .leading)
            PresenterStyle.divider.frame(height: layout.devices - 26)
            if let hub = model.hub {
                PresenterInputs(player: player, hub: hub, layout: layout)
            } else {
                PresenterSlots(player: player, hub: nil, layout: layout)
            }
            HStack(spacing: 8) {
                Button { model.silentInputCheck.toggle() } label: {
                    Label(model.silentInputCheck ? L("试拍中", "Checking") : L("静默试拍", "Silent Check"),
                          systemImage: model.silentInputCheck ? "waveform.path.ecg.rectangle.fill" : "waveform.path.ecg")
                }
                .buttonStyle(PresenterCommandStyle(layout: layout))
                .foregroundStyle(model.silentInputCheck ? PresenterStyle.caution : .white)
                .fixedSize()
                .help(model.silentInputCheck
                    ? L("静默试拍已开启：按键仅闪烁信号灯，不会发声或触发判定。点击退出。", "Silent check is active: presses blink LEDs without sound or scoring. Click to exit.")
                    : L("仅检测手套／手柄触发信号，不发声也不影响演出计分", "Check controller signals without triggering sound or scoring"))
                Button { assignments.toggle() } label: {
                    Label(L("设备与认领", "Assign Devices"), systemImage: "gamecontroller")
                }.buttonStyle(PresenterCommandStyle(layout: layout)).fixedSize()
                    .disabled(model.consoleLocked)
                    .help(model.consoleLocked ? L("控制台已锁定（⌃⌘L 解锁）", "Console locked (⌃⌘L to unlock)") : L("认领手柄或切换键盘输入", "Assign controllers or switch to keyboard"))
            }
                .padding(.trailing, layout.margin)
                .popover(isPresented: $assignments, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 14) {
                        let contentWidth: CGFloat = StudioLanguage.isEnglish ? 460 : 390
                        ScrollView { ControllerAssignment(model: model).frame(width: contentWidth) }
                            .frame(width: contentWidth + 14, height: min(layout.height - 171, 474))
                        Divider()
                        HStack {
                            Button(L("重新连接手柄", "Reconnect Controllers")) { model.restartControllers() }
                            Spacer()
                            Button(L("完成", "Done")) { assignments = false }
                        }
                    }.padding(18).environment(\.colorScheme, .dark)
                }
        }
    }
}

private struct PresenterInputs: View {
    @ObservedObject var player: ShowPlayer
    @ObservedObject var hub: ControllerHub
    let layout: PresenterLayout
    var body: some View { PresenterSlots(player: player, hub: hub, layout: layout) }
}

struct PresenterDeviceState: Equatable {
    var label: String
    var disconnected: Bool
    var keyboard: Bool
    var claiming: Bool
    static func read(_ player: Int, assignments: ControllerAssignments?) -> Self {
        let key = [L("J / A / 空格", "J / A / Space"), "K", "L"][player]
        guard let assignments else { return .init(label: L("键盘  ", "Keyboard  ") + key, disconnected: false, keyboard: true, claiming: false) }
        let slot = assignments.players[player]
        let claiming = assignments.claiming == player
        let disconnected = !slot.keyboard && slot.deviceID == nil
        let label: String
        if claiming { label = L("先松开，再按手柄键认领", "Release, then press to claim") }
        else if disconnected { label = L("手柄已断开", "Disconnected") }
        else if slot.keyboard { label = L("键盘  ", "Keyboard  ") + key + (slot.deviceID == nil ? "" : L(" · 手柄停用", " · Controller off")) }
        else { label = slot.name.isEmpty ? L("手柄已连接", "Controller connected") : slot.name }
        return .init(label: label, disconnected: disconnected, keyboard: slot.keyboard, claiming: claiming)
    }
}

private struct PresenterSlots: View {
    @ObservedObject var player: ShowPlayer
    let hub: ControllerHub?
    let layout: PresenterLayout
    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { index in
                if index != 0 { PresenterStyle.divider.frame(height: layout.devices - 34) }
                slot(index)
            }
        }
    }
    private func slot(_ index: Int) -> some View {
        let state = PresenterDeviceState.read(index, assignments: hub?.assignments)
        let key = ["J", "K", "L"][index]
        let statuses = player.presentation?.playerStatuses ?? []
        let active = player.playerCount > index
        let detail: String
        switch player.flow.outcome?.result {
        case .aborted where active: detail = L("本轮已中止", "Aborted")
        case .unstarted where active: detail = L("未开局", "Not started")
        default: detail = statuses.indices.contains(index) ? statuses[index] : active ? L("参与中", "Playing") : L("本页未启用", "Inactive on this slide")
        }
        return VStack(alignment: .leading, spacing: layout.compact ? 5 : 7) {
            HStack(spacing: 7) {
                InputPulseLED(held: hub?.playerHeld.indices.contains(index) == true ? hub!.playerHeld[index] : false,
                              lastPressTime: hub?.lastPressTime.indices.contains(index) == true ? hub!.lastPressTime[index] : nil,
                              debounced: hub?.debouncedCount.indices.contains(index) == true ? hub!.debouncedCount[index] : 0,
                              size: 9)
                if player.page.game != nil {
                    Text(["A", "B", "C"][index]).font(.system(size: layout.textSize + 3, weight: .semibold))
                    Text(detail).lineLimit(1).help(detail)
                        .font(.system(size: layout.textSize, weight: .medium))
                        .foregroundStyle(active ? .white : PresenterStyle.secondary)
                } else {
                    Text(L("玩家 ", "Player ") + ["A","B","C"][index]).font(.system(size: layout.textSize, weight: .medium))
                }
                Spacer(minLength: 0)
                if let hub, state.disconnected && !state.claiming {
                    Button(L("重新认领", "Reclaim")) { hub.beginClaim(player: index) }.buttonStyle(.plain)
                        .foregroundStyle(PresenterStyle.blue).fixedSize()
                }
            }
            HStack(spacing: 7) {
                Image(systemName: state.claiming || state.disconnected ? "exclamationmark.triangle.fill" : state.keyboard ? "keyboard" : "gamecontroller.fill")
                    .foregroundStyle(state.claiming || state.disconnected ? PresenterStyle.caution : state.keyboard ? PresenterStyle.secondary : PresenterStyle.live)
                Text(state.label).lineLimit(state.claiming || state.keyboard ? 2 : 1)
                    .foregroundStyle(state.disconnected || state.claiming ? PresenterStyle.caution : PresenterStyle.secondary)
                    .help(state.claiming ? L("先松开，再按手柄键认领", "Release, then press a controller button to claim it") : hub?.assignments.summary(index) ?? state.label)
                Spacer(minLength: 0)
                if let hub {
                    if state.claiming {
                        Button(L("取消", "Cancel")) { hub.cancelClaim() }.buttonStyle(.plain).foregroundStyle(PresenterStyle.blue).fixedSize()
                    } else if !state.keyboard {
                        Button(L("用 \(key) 接管", "Use \(key)")) { hub.takeKeyboard(player: index) }
                            .buttonStyle(.plain).foregroundStyle(PresenterStyle.blue).fixedSize()
                            .help(L("切换为键盘输入，此前认领的手柄暂时停用", "Use the keyboard and temporarily disable the assigned controller"))
                    }
                }
            }
        }.font(.system(size: layout.smallSize))
            .padding(.horizontal, layout.margin)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 主轨使用播放设备实际位置，包括续播、循环、淡出和切换结算音乐。
struct PresenterMusic: View {
    @ObservedObject var player: ShowPlayer
    let layout: PresenterLayout
    @State private var showTracks = false
    @State private var previousVolume = 1.0
    @State private var released = false
    var body: some View {
        let reading = player.musicStatus
        return HStack(spacing: layout.compact ? 10 : 16) {
            if let reading {
                PresenterTrack(value: reading, layout: layout, silent: player.silent)
                if reading.looping {
                    Menu {
                        Button(L("本遍结束后退出循环", "Exit After This Pass")) { player.releaseMusicLoop(); released = true }
                        Button(L("立即退出循环", "Exit Loop Now")) { player.releaseMusicLoop(immediate: true); released = true }
                    } label: { Label(released ? L("放行中", "Exiting") : L("循环退出", "Exit Loop"), systemImage: "repeat") }
                        .fixedSize().menuStyle(.borderlessButton).disabled(player.mediaRecoveryRequired)
                        .help(L("放行音乐循环，保留尾奏", "Exit the loop and play the outro"))
                }
            } else {
                Label(L("本页无音乐轨", "No music track"), systemImage: "music.note").foregroundStyle(PresenterStyle.secondary)
                Spacer(minLength: 0)
            }
            PresenterStyle.divider.frame(height: 27)
            if player.silent {
                Label(L("静音", "Muted"), systemImage: "speaker.slash.fill").foregroundStyle(PresenterStyle.secondary)
                    .help(L("本次为无声排练", "Silent rehearsal")).fixedSize()
            } else {
                HStack(spacing: 7) {
                    Button {
                        if player.volume > 0 { previousVolume = player.volume; player.volume = 0 }
                        else { player.volume = previousVolume }
                    } label: {
                        Image(systemName: player.volume > 0 ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            .frame(width: 23, height: 30).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(player.volume > 0 ? L("总输出静音", "Mute Master Output") : L("恢复原音量", "Restore Volume"))
                        .accessibilityLabel(player.volume > 0 ? L("总输出静音", "Mute Master Output") : L("恢复原音量", "Restore Volume"))
                    Slider(value: $player.volume, in: 0...1).frame(width: layout.compact ? 65 : layout.wide ? 124 : 89)
                        .accessibilityLabel(L("总输出音量", "Master Volume"))
                    Text("\(Int((player.volume * 100).rounded()))%").monospacedDigit().frame(width: 40, alignment: .trailing)
                }.fixedSize()
            }
            Button { showTracks.toggle() } label: { Label(L("音轨", "Tracks"), systemImage: "slider.horizontal.3") }
                .controlSize(.regular).fixedSize().help(L("查看全部音视频轨道与输出状态", "View all audio and video tracks and output status"))
                .popover(isPresented: $showTracks, arrowEdge: .bottom) {
                    PresenterTracks(player: player, layout: layout).environment(\.colorScheme, .dark)
                }
        }.font(.system(size: layout.smallSize))
            .onChange(of: player.generation) { _, _ in released = false }
    }
}

private struct PresenterTrack: View {
    var value: PlaybackMusicStatus
    let layout: PresenterLayout
    let silent: Bool
    private var state: String {
        if value.remaining <= 0 { return L("已结束", "Ended") }
        if value.switched { return L("结算音乐", "Outcome Music") }
        if value.playing && !silent && value.gain == 0 { return L("静音", "Muted") }
        return ""
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: "music.note")
                if !state.isEmpty { Text(state).foregroundStyle(PresenterStyle.caution).fixedSize() }
                Text(value.title).fontWeight(.medium).lineLimit(1).help(value.title)
                Spacer(minLength: 2)
                Text(studioTime(value.position) + " / " + studioTime(value.duration))
                    .font(.system(size: layout.smallSize).monospacedDigit()).fixedSize()
                    .foregroundStyle(PresenterStyle.secondary)
            }
            GeometryReader { bounds in
                let progress = value.duration > 0 ? min(1, max(0, value.position / value.duration)) : 0
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.22))
                    Capsule().fill(PresenterStyle.blue).frame(width: bounds.size.width * progress)
                }
            }.frame(height: 4)
        }.font(.system(size: layout.textSize)).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PresenterTracks: View {
    @ObservedObject var player: ShowPlayer
    let layout: PresenterLayout
    var body: some View {
        let layers = player.page.layers.filter { $0.kind.isMedia && !$0.hidden }
        let switched = player.musicStatus?.switched == true
        return VStack(alignment: .leading, spacing: 14) {
            Text(L("音轨与媒体", "Tracks & Media")).font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let current = player.musicStatus, switched { track(current) }
                    if layers.isEmpty && !switched { Text(L("本页没有启用的音视频轨道", "No audio or video tracks are enabled on this slide.")) }
                    ForEach(layers) { layer in
                        if let value = player.trackStatus(for: layer.id) { track(value) }
                        else if layer.kind != .music {
                            HStack {
                                Label(layer.name, systemImage: layer.kind.icon).lineLimit(1)
                                Spacer()
                                Text(L("音量 \(Int(layer.volume * 100))%", "Volume \(Int(layer.volume * 100))%")).foregroundStyle(.secondary)
                            }
                            Divider()
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: min(290, max(64, CGFloat(layers.count + (switched ? 1 : 0)) * 94)))
            PresenterAudioRoute(silent: player.silent, interrupted: player.mediaRecoveryRequired)
            if let error = player.error {
                Text(error).foregroundStyle(PresenterStyle.caution).fixedSize(horizontal: false, vertical: true)
                Button(L("恢复媒体", "Recover Media")) { player.recover() }
            }
        }.frame(width: StudioLanguage.isEnglish ? 434 : 380).padding(18)
    }
    private func track(_ value: PlaybackMusicStatus) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            PresenterTrack(value: value, layout: layout, silent: player.silent)
            HStack {
                Text(value.playing ? L("播放中", "Playing") : value.remaining <= 0 ? L("已结束", "Ended") : player.paused ? L("暂停", "Paused") : L("等待", "Waiting"))
                if value.looping { Label(L("循环", "Loop"), systemImage: "repeat") }
                Spacer()
                Text(L("剩余 ", "Remaining ") + studioTime(value.remaining)).monospacedDigit()
                Text(player.silent ? L("静音", "Muted") : L("输出 \(Int((value.gain * 100).rounded()))%", "Output \(Int((value.gain * 100).rounded()))%"))
            }.font(.callout).foregroundStyle(.secondary)
            Divider()
        }
    }
}
