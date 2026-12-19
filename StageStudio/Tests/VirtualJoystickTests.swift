#if STUDIO_TEST
import Foundation
import CStageSDL

/// SDL3 真事件集成测试。仅初始化手柄；禁用 macOS 实物驱动，不读写用户偏好。
/// 必须在没有其他 SDL 子系统使用者的独立进程、主线程中执行。
@MainActor func runVirtualJoystickTests() throws {
    try expect(SDL_WasInit(0) == 0, "虚拟手柄测试必须独占 SDL，避免干扰现有设备／窗口")
    let hints = [SDL_HINT_JOYSTICK_HIDAPI, SDL_HINT_JOYSTICK_IOKIT, SDL_HINT_JOYSTICK_MFI,
                 SDL_HINT_JOYSTICK_HIDAPI_COMBINE_JOY_CONS, SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS]
    let saved = hints.map { key in SDL_GetHint(key).map { String(cString: $0) } }
    defer {
        for (key, value) in zip(hints, saved) {
            if let value { _ = SDL_SetHintWithPriority(key, value, SDL_HINT_OVERRIDE) } else { _ = SDL_ResetHint(key) }
        }
    }
    for key in hints.prefix(3) {
        try expect(SDL_SetHintWithPriority(key, "0", SDL_HINT_OVERRIDE), "关闭实物手柄驱动")
    }
    let hub = ControllerHub(defaults: nil)
    var handles: [UInt32: OpaquePointer] = [:]
    defer {
        for (id, handle) in handles { SDL_CloseJoystick(handle); _ = SDL_DetachVirtualJoystick(id) }
        hub.stop()
    }
    hub.start()
    try expect(SDL_WasInit(SDL_INIT_JOYSTICK) != 0, "SDL3 手柄子系统启动")
    try expect(SDL_WasInit(SDL_INIT_VIDEO | SDL_INIT_AUDIO) == 0, "不启动视频与音频")
    try expect(hub.assignments.devices.isEmpty, "实物驱动关闭后不存在设备")
    func attach(_ name: String) throws -> UInt32 {
        var desc = SDL_VirtualJoystickDesc()
        desc.version = UInt32(MemoryLayout<SDL_VirtualJoystickDesc>.size)
        desc.nbuttons = 2
        let id = name.withCString { name in
            desc.name = name
            return SDL_AttachVirtualJoystick(&desc)
        }
        try expect(id != 0, "SDL_AttachVirtualJoystick：\(String(cString: SDL_GetError()))")
        guard let handle = SDL_OpenJoystick(id) else {
            _ = SDL_DetachVirtualJoystick(id)
            try expect(false, "打开虚拟手柄失败")
            return 0
        }
        handles[id] = handle
        return id
    }
    func level(_ id: UInt32, _ down: Bool) throws {
        guard let handle = handles[id] else { try expect(false, "测试设备句柄存在"); return }
        try expect(SDL_SetJoystickVirtualButton(handle, 1, down), "设置 SDL 虚拟按键状态")
        SDL_UpdateJoysticks()
    }
    func waitRelease() { Thread.sleep(forTimeInterval: 0.060) }
    var presses: [Int] = []
    var times: [Double] = []
    hub.onPress = { player, time in presses.append(player); times.append(time) }
    let a = try attach("Stage test A"), b = try attach("Stage test B"), c = try attach("Stage test C")
    hub.poll()
    try expect(Set(hub.assignments.devices.map(\.id)) == Set([a,b,c]), "真实 SDL 枚举三只虚拟手柄")
    try expect(hub.assignments.players.allSatisfy { $0.deviceID == nil }, "不能按枚举顺序自动认领")
    for (player, id) in [a,b,c].enumerated() {
        hub.beginClaim(player: player)
        try level(id, true); hub.poll()
        try expect(hub.assignments.players[player].deviceID == id, "逐人按键认领 \(player)")
        try expect(presses.isEmpty, "认领键不能消费为拍掌")
        try level(id, false); hub.poll(); waitRelease()
    }
    for id in [a,b,c] { try level(id, true) }
    hub.poll()
    try expect(presses.sorted() == [0,1,2], "三只同轮按下分别路由，不串人")
    try expect(times.allSatisfy { $0.isFinite && abs(ProcessInfo.processInfo.systemUptime - $0) < 0.250 }, "SDL 纳秒时间映射到主机单调时间")
    for id in [a,b,c] { try level(id, true) }; hub.poll()
    try expect(presses.count == 3, "持续按住不重复")
    // 同次事件泵内松开再按下，间隔远低于 40ms。
    try level(a, false); try level(a, true); hub.poll()
    try expect(presses.count == 3, "SDL 真实松开／按下事件不足 40ms 被去抖")
    try level(a, false); hub.poll(); waitRelease(); try level(a, true); hub.poll()
    try expect(presses == [0,1,2,0], "松开稳定后仅 A 再触发")
    if let handle = handles.removeValue(forKey: b) { SDL_CloseJoystick(handle) }
    try expect(SDL_DetachVirtualJoystick(b), "拔出 B 虚拟设备")
    hub.poll()
    try expect(hub.assignments.players[1].deviceID == nil && !hub.allowsKeyboard(player: 1), "B 掉线不擅自接管键盘")
    for id in [a,c] { try level(id, false) }; hub.poll(); waitRelease()
    for id in [a,c] { try level(id, true) }; hub.poll()
    try expect(Array(presses.suffix(2)).sorted() == [0,2] && presses.count == 6, "B 拔出后 A/C 原槽继续")
    hub.takeKeyboard(player: 1)
    try expect(hub.allowsKeyboard(player: 1), "操作员明确接管 B 键盘")
    let replacement = try attach("Stage test B reconnected")
    try level(replacement, true) // 枚举之前已按住。
    hub.poll()
    try expect(hub.assignments.players[1].deviceID == nil, "无序列号重连不按顺序抢占 B")
    hub.beginClaim(player: 1); hub.poll()
    try expect(hub.assignments.claiming == 1 && presses.count == 6, "重连按住不能认领或补拍掌")
    try level(replacement, false); hub.poll(); waitRelease()
    try level(replacement, true); hub.poll()
    try expect(hub.assignments.players[1].deviceID == replacement && !hub.allowsKeyboard(player: 1), "先松开后认领恢复 B")
    try expect(presses.count == 6, "重连认领键仍只用于认领")
    hub.takeKeyboard(player: 1)
    try level(replacement, false); hub.poll(); waitRelease(); try level(replacement, true); hub.poll()
    try expect(presses.count == 6, "键盘接管后该手柄停用")
    hub.assign(deviceID: replacement, player: 1) // 操作员在按住时直接恢复。
    hub.poll(); try level(replacement, true); hub.poll()
    try expect(presses.count == 6, "按住直接恢复也须先松开")
    try level(replacement, false); hub.poll(); waitRelease(); try level(replacement, true); hub.poll()
    try expect(presses.count == 7 && presses.last == 1, "恢复后松开稳定再按仅发一次 B")
    try expect(hub.assignments.players.map(\.deviceID) == [a,replacement,c], "认领和掉线全程保持 A/B/C 槽位")
    print("SDL3 虚拟手柄：三人认领、同轮按键、去抖、B 拔出、A/C 继续、键盘接管与按住重连通过（无实物验证）")
}
#endif
