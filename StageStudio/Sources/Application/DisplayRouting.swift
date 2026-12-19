/// 一次一致的显示器快照。编号用于选择，UUID 用于识别同一编号被新设备占用。
struct DisplayTopology: Equatable {
    var displays: [UInt32: String]
    var control: UInt32?
    var mirrored = false
    var verified = true
    var revision: UInt64 = 0
}

/// 只在演出初次连接时允许直接实况。重连、切换目标和恢复是不同的操作。
struct DisplayRouting {
    enum Event { case refresh, reconnect, restore }
    enum Route: Equatable {
        case preview(UInt32)
        case held(String)
        case standby(UInt32)
        case live(UInt32)

        var locked: Bool {
            switch self { case .held, .standby: return true; default: return false }
        }
        var external: Bool {
            switch self { case .live, .standby: return true; default: return false }
        }
    }

    private(set) var route = Route.held(L("等待核对显示器", "Checking displays…"))
    private(set) var topology: DisplayTopology
    private(set) var selection: UInt32?
    private var pinned: UInt32?
    private var identity: String?
    private var needsConnection = false
    private var localOnly: Bool

    init(_ topology: DisplayTopology, selection: UInt32?, rehearsal: Bool) {
        self.topology = topology
        self.selection = selection
        localOnly = rehearsal
        update(topology, selection: selection, event: nil)
    }

    mutating func refresh(_ current: DisplayTopology, selection: UInt32?, event: Event = .refresh) {
        update(current, selection: selection, event: event)
    }

    mutating func rejectWindow() {
        needsConnection = true
        route = .held(L("观众窗位置无法核实，请重新连接", "Cannot verify the audience window position. Reconnect the display."))
    }

    private mutating func update(_ current: DisplayTopology, selection requested: UInt32?, event: Event?) {
        let initial = event == nil
        let unchanged = topology == current
        topology = current
        if requested != selection {
            selection = requested
            pinned = nil
            identity = nil
            needsConnection = true
        }
        guard !current.mirrored else {
            route = .held(L("检测到镜像，请先切换为扩展桌面", "Mirroring detected. Switch to an extended desktop."))
            return
        }
        guard current.verified, let home = current.control, current.displays[home] != nil else {
            route = .held(L("无法核实操作屏或显示器状态，请检查连接", "Cannot verify the control display or display setup. Check connections."))
            return
        }
        let candidates = current.displays.keys.filter { $0 != home }
        if event == .reconnect && !candidates.isEmpty {
            localOnly = false
            needsConnection = false
        }
        if localOnly {
            route = .preview(home)
            return
        }
        if initial && requested == nil && candidates.isEmpty {
            route = .preview(home)
            return
        }
        if case .preview = route, requested == nil, candidates.isEmpty {
            route = .preview(home)
            return
        }
        guard !needsConnection else {
            route = .held(L("请核对所选观众屏，重新连接后先显示备用画面", "Check the audience display. Reconnecting shows the backup first."))
            return
        }
        // 只在初次连接或明确执行「重新连接」时自动匹配唯一外屏。
        let automatic = (initial || event == .reconnect) && candidates.count == 1 ? candidates.first : nil
        guard let id = requested ?? pinned ?? automatic else {
            route = .held(candidates.count > 1 ? L("有多个外屏，请指定观众屏并重新连接", "Multiple external displays detected. Select the audience display and reconnect.") : L("请连接独立观众屏，核对后重新连接", "Attach a separate audience display. Check the setup and reconnect."))
            return
        }
        guard id != home else {
            route = .held(L("观众屏与操作屏重合，请选择独立显示器", "The control display is selected. Choose a separate audience display."))
            return
        }
        guard let uuid = current.displays[id] else {
            route = .held(L("指定观众屏已断开，等待原屏或手动指定其他屏", "Audience display disconnected. Wait for it to return or select another display."))
            return
        }
        guard identity == nil || identity == uuid || (event == .reconnect && requested == id) else {
            route = .held(L("显示器身份已变化，请手动指定并重新连接", "Display identity changed. Select the display manually and reconnect."))
            return
        }
        pinned = id
        identity = uuid
        if initial || (unchanged && event != .reconnect &&
            (route == .live(id) || (route == .standby(id) && event == .restore))) {
            route = .live(id)
        } else {
            route = .standby(id)
        }
    }
}
