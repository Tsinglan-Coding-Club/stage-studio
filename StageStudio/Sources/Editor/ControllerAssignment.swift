import SwiftUI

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
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L("玩家 \(name)", "Player \(name)")).font(.subheadline.weight(.semibold))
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
