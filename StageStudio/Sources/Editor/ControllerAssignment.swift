import SwiftUI

/// Live contact pulse indicator shared between Devices & Output and Presenter Console.
struct InputPulseLED: View {
    var held: Bool
    var lastPressTime: Double?
    var debounced: Int = 0
    var size: CGFloat = 10
    @State private var flash = false
    @State private var flashTask: Task<Void, Never>?

    var body: some View {
        let lit = held || flash
        Circle()
            .fill(lit ? Color(hex: "#30D158") : Color.secondary.opacity(0.28))
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(debounced > 0 ? StudioStyle.amber : (lit ? Color.white.opacity(0.7) : Color.secondary.opacity(0.45)), lineWidth: lit || debounced > 0 ? 1.2 : 0.8))
            .shadow(color: lit ? Color(hex: "#30D158").opacity(0.65) : .clear, radius: 4)
            .scaleEffect(lit ? 1.18 : 1.0)
            .animation(.easeOut(duration: 0.14), value: lit)
            .onChange(of: lastPressTime) { _, newValue in
                guard newValue != nil else { return }
                flashTask?.cancel()
                flash = true
                flashTask = Task { @MainActor in
                    do { try await Task.sleep(nanoseconds: 160_000_000) } catch { return }
                    flash = false
                }
            }
            .onDisappear { flashTask?.cancel() }
            .accessibilityLabel(lit ? L("信号触发", "Signal active") : L("等待输入", "Idle"))
    }
}

/// Shared device controls for the editor sheet and presenter; fixed player order.
struct ControllerAssignment: View {
    @ObservedObject var model: EditorStore
    var body: some View {
        Group {
            if let hub = model.hub { ControllerAssignmentPanel(hub: hub) }
            else { Text(L("手柄输入未启动 · 键盘 J / K / L 可用", "Controllers are off. Use J / K / L on the keyboard.")).foregroundStyle(.secondary) }
        }
        .frame(minWidth: 305, idealWidth: 360, maxWidth: 470, alignment: .leading)
    }
}

private struct ControllerAssignmentPanel: View {
    @ObservedObject var hub: ControllerHub
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L("玩家与手柄", "Players & Controllers"), systemImage: "gamecontroller").font(.headline)
            Text(hub.status).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(0..<3, id: \.self) { player in
                let name = DeviceSnapshot.playerName(player)
                let keys = [L("J / A / 空格", "J / A / Space"), "K", "L"][player]
                let held = hub.playerHeld.indices.contains(player) ? hub.playerHeld[player] : false
                let pulse = hub.lastPressTime.indices.contains(player) ? hub.lastPressTime[player] : nil
                let bounced = hub.debouncedCount.indices.contains(player) ? hub.debouncedCount[player] : 0
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) {
                        InputPulseLED(held: held, lastPressTime: pulse, debounced: bounced, size: 10)
                        Text(L("玩家 \(name)", "Player \(name)")).font(.subheadline.weight(.semibold))
                        if let hold = hub.lastHoldMS.indices.contains(player) ? hub.lastHoldMS[player] : nil {
                            Text(String(format: L("按住 %.0f ms", "Hold %.0f ms"), hold))
                                .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                        }
                        if bounced > 0 {
                            Text(L("去抖 \(bounced)", "Debounced \(bounced)"))
                                .font(.caption2).monospacedDigit()
                                .foregroundStyle(StudioStyle.amber)
                        }
                        Spacer()
                        Text(L("备用键 \(keys)", "Keyboard  \(keys)")).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(hub.assignments.summary(player)).font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Button(hub.assignments.claiming == player ? L("取消认领", "Cancel") : L("按键认领", "Claim")) {
                            if hub.assignments.claiming == player { hub.cancelClaim() }
                            else { hub.beginClaim(player: player) }
                        }
                        .help(hub.assignments.claiming == player
                            ? L("取消玩家 \(name) 的认领", "Cancel the claim for Player \(name)")
                            : L("按手柄键为玩家 \(name) 认领", "Assign a controller to Player \(name) by pressing its button"))
                        Menu(L("选择手柄", "Controller")) {
                            Button(L("解除此玩家手柄并忘记归属", "Unassign and Forget Controller")) { hub.clearAssignment(player: player) }
                            Divider()
                            if hub.assignments.devices.isEmpty { Text(L("没有已连接手柄", "No Controllers Connected")) }
                            ForEach(hub.assignments.devices) { device in
                                Button("\(device.displayName) · #\(device.id)") { hub.assign(deviceID: device.id, player: player) }
                                    .disabled(hub.assignments.players.enumerated().contains { $0.offset != player && $0.element.deviceID == device.id })
                            }
                        }
                        .menuStyle(.borderlessButton)
                        .accessibilityLabel(L("为玩家 \(name) 选择手柄", "Choose a controller for Player \(name)"))
                        Button(hub.allowsKeyboard(player: player) ? L("键盘已接管", "Keyboard On") : L("键盘接管", "Use Keyboard")) { hub.takeKeyboard(player: player) }
                            .disabled(hub.allowsKeyboard(player: player))
                            .help(L("玩家 \(name) 的备用键  \(keys)", "Backup keys for Player \(name)  \(keys)"))
                    }
                    .controlSize(.small)
                    if hub.assignments.claiming == player {
                        Text(L("先松开，再按手柄键 \(hub.button)。本次认领不会发声或计分。", "Release the button, then press button \(hub.button) to claim. This press makes no sound and earns no points."))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
            }
            Text(L("无唯一序列号的手柄重连后须重新认领，玩家顺序始终不变。", "Claim controllers without unique serial numbers again after reconnecting. Player order stays the same."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.bordered)
    }
}
