import Foundation
import Combine
import CStageSDL

/// 每个键独立的松开间隔去抖；拒绝长按重复和不足 40ms 的松开。
struct ButtonGate {
    var releaseSeconds: Double = 0.040
    private struct State { var down: Bool; var releasedAt: Double? }
    private var states: [Int: State] = [:]

    init(releaseSeconds: Double = 0.040) {
        self.releaseSeconds = releaseSeconds.isFinite ? max(0, releaseSeconds) : 0.040
    }

    mutating func update(key: Int, down: Bool, time: Double) -> Bool {
        guard time.isFinite else { return false }
        let old = states[key]
        if down {
            guard old?.down != true else { return false }
            states[key] = State(down: true, releasedAt: nil)
            guard let released = old?.releasedAt else { return old == nil }
            return time >= released && time - released + 1e-9 >= max(0, releaseSeconds)
        }
        // 重复 keyUp 不得推迟松开时刻。
        if old?.down != false { states[key] = State(down: false, releasedAt: time) }
        return false
    }

    /// 焦点丢失／切页时清理旧输入；宿主应同时忽略键盘 isARepeat。
    mutating func reset() { states.removeAll() }
}

/// All SDL and assignment mutations are owned by the main thread.
final class ControllerHub: ObservableObject {
    var onPress: ((Int, Double) -> Void)?
    var onChange: (() -> Void)?
    @Published private(set) var assignments = ControllerAssignments()
    var deviceNames: [String] {
        assignments.players.map { $0.deviceID == nil ? "" : $0.displayName }
    }
    private enum InputState { case inactive, failed(String), monitoring }
    @Published private var inputState: InputState = .inactive
    var status: String {
        switch inputState {
        case .inactive: return L("手柄输入尚未启动", "Controller input has not started.")
        case .failed(let reason): return L("手柄初始化失败：\(reason)", "Could not start controller input. \(reason)")
        case .monitoring:
            if let player = assignments.claiming {
                let name = ["A", "B", "C"][player]
                return L("玩家 \(name)：请松开后按手柄键 \(button) 认领",
                         "Player \(name), release and press button \(button) to claim.")
            }
            let claimed = assignments.players.filter { $0.deviceID != nil && !$0.keyboard }.count
            return L("\(devices.count) 只已连接 · \(claimed)/3 已认领 · 可逐人认领／键盘接管",
                     "\(devices.count) connected · \(claimed)/3 claimed · Assign by player or use the keyboard.")
        }
    }
    private let defaults: UserDefaults?
    private let defaultsKey = "StageStudio.controllerSerialAssignments.v1"
    var button: Int = 1 { didSet { if oldValue != button { primeButtons(); refreshStatus() } } }
    private struct Device {
        var handle: OpaquePointer
        var gate = ButtonGate()
        var acceptedAfter: Double
    }
    private var devices: [UInt32: Device] = [:]
    private var running = false
    private var nextScan: Double = 0

    /// Pass nil in tests so neither reading nor writing user's defaults occurs.
    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        if let data = defaults?.data(forKey: defaultsKey),
           let remembered = try? JSONDecoder().decode([String: Int].self, from: data) {
            assignments.remembered = remembered.filter { (0..<3).contains($0.value) }
            for p in assignments.remembered.values { assignments.players[p].keyboard = false }
        }
    }
    func allowsKeyboard(player: Int) -> Bool {
        (0..<3).contains(player) && assignments.players[player].keyboard
    }
    func beginClaim(player: Int) {
        guard (0..<3).contains(player) else { return }
        assignments.claiming = player
        // Never reset another player's gate/timestamp during a claim.
        for id in Array(devices.keys) where assignments.isClaimCandidate(id) { prime(id) }
        refreshStatus()
    }
    func cancelClaim() { assignments.claiming = nil; refreshStatus() }
    func clearAssignment(player: Int) { assignments.clear(player); persist(); refreshStatus() }
    func takeKeyboard(player: Int) { assignments.takeKeyboard(player); refreshStatus() }
    func assign(deviceID: UInt32, player: Int) {
        guard assignments.assign(deviceID, to: player) else { return }
        prime(deviceID)
        persist(); refreshStatus()
    }
    private func persist() {
        if let data = try? JSONEncoder().encode(assignments.remembered) { defaults?.set(data, forKey: defaultsKey) }
    }
    func start() {
        precondition(Thread.isMainThread)
        guard !running else { return }
        SDL_SetHint(SDL_HINT_JOYSTICK_HIDAPI_COMBINE_JOY_CONS, "0")
        SDL_SetHint(SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS, "1")
        guard SDL_InitSubSystem(SDL_INIT_JOYSTICK) else {
            inputState = .failed(String(cString: SDL_GetError())); onChange?(); return
        }
        running = true; inputState = .monitoring; scan()
    }
    func stop() {
        precondition(Thread.isMainThread)
        guard running else { return }
        for d in devices.values { SDL_CloseJoystick(d.handle) }
        devices.removeAll(); assignments.reconcile([])
        SDL_QuitSubSystem(SDL_INIT_JOYSTICK)
        running = false; inputState = .inactive; refreshStatus()
    }
    func poll() {
        precondition(Thread.isMainThread)
        guard running else { return }
        var event = StageInputEvent()
        while StagePollInput(&event) {
            if event.kind == 2 || event.kind == 3 { scan() }
            else if event.kind == 1, event.button == button, devices[event.device] != nil {
                let now = ProcessInfo.processInfo.systemUptime
                let ticks = SDL_GetTicksNS()
                let age = ticks >= event.timestamp ? Double(ticks - event.timestamp) / 1e9 : 0
                let time = now - age
                guard time >= devices[event.device]!.acceptedAfter else { continue }
                let fire = devices[event.device]!.gate.update(key: button, down: event.down, time: time)
                guard fire && age <= 0.250 else { continue }
                switch assignments.routePress(event.device) {
                case .claim(let player):
                    // Only a candidate's claim press is consumed.
                    assign(deviceID: event.device, player: player)
                case .press(let player): onPress?(player, time)
                case .ignore: break
                }
            }
        }
        if ProcessInfo.processInfo.systemUptime >= nextScan { scan() }
    }
    private func primeButtons() {
        for id in Array(devices.keys) { prime(id) }
    }
    private func prime(_ id: UInt32) {
        guard let d = devices[id] else { return }
        let time = ProcessInfo.processInfo.systemUptime
        devices[id]!.gate.reset(); devices[id]!.acceptedAfter = time
        _ = devices[id]!.gate.update(key: button, down: true, time: time)
        if button >= 0 && button < Int(SDL_GetNumJoystickButtons(d.handle)),
           !SDL_GetJoystickButton(d.handle, Int32(button)) {
            _ = devices[id]!.gate.update(key: button, down: false, time: time - 0.040)
        }
    }
    private func scan() {
        nextScan = ProcessInfo.processInfo.systemUptime + 1
        for id in Array(devices.keys) where !SDL_JoystickConnected(devices[id]!.handle) {
            SDL_CloseJoystick(devices.removeValue(forKey: id)!.handle)
        }
        var count: Int32 = 0
        guard let ids = SDL_GetJoysticks(&count) else { refreshStatus(); return }
        defer { SDL_free(ids) }
        for index in 0..<Int(count) {
            let id = ids[index]
            if devices[id] == nil, let handle = SDL_OpenJoystick(id) {
                devices[id] = Device(handle: handle, acceptedAfter: ProcessInfo.processInfo.systemUptime)
                prime(id)
            }
        }
        let descriptors = devices.keys.sorted().map { id -> InputDeviceDescriptor in
            let h = devices[id]!.handle
            let name = SDL_GetJoystickName(h).map { String(cString: $0) } ?? ""
            let serial = SDL_GetJoystickSerial(h).map { String(cString: $0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            let identity = serial.isEmpty ? nil : "\(SDL_GetJoystickVendor(h)):\(SDL_GetJoystickProduct(h)):\(serial)"
            return InputDeviceDescriptor(id: id, name: name, identity: identity)
        }
        var updated = assignments; updated.reconcile(descriptors)
        if updated != assignments { assignments = updated }
        refreshStatus()
    }
    private func refreshStatus() {
        onChange?()
    }
}
