import Foundation

struct InputDeviceDescriptor: Identifiable, Equatable {
    let id: UInt32
    let name: String
    var displayName: String { name.isEmpty ? L("手柄", "Controller") : name }
    /// Only hardware serial with vendor/product namespace; nil must never auto-reclaim.
    let identity: String?
}
struct PlayerDeviceAssignment: Equatable {
    var deviceID: UInt32?
    var identity: String?
    var name = ""
    var displayName: String { name.isEmpty ? L("手柄", "Controller") : name }
    var keyboard = true
}

enum ControllerPressRoute: Equatable {
    case claim(Int)
    case press(Int)
    case ignore
}

/// Pure assignment logic; no SDL, defaults, or hardware access in simulation tests.
struct ControllerAssignments: Equatable {
    var devices: [InputDeviceDescriptor] = []
    var players = Array(repeating: PlayerDeviceAssignment(), count: 3)
    var claiming: Int?
    var remembered: [String: Int] = [:]
    private var automaticPlayers: Set<Int> = []

    mutating func reconcile(_ incoming: [InputDeviceDescriptor]) {
        devices = incoming
        for p in 0..<3 {
            if let id = players[p].deviceID, !incoming.contains(where: { $0.id == id }) {
                players[p].deviceID = nil
            }
        }
        for p in automaticPlayers {
            if let identity = players[p].identity,
               incoming.filter({ $0.identity == identity }).count > 1 {
                players[p].deviceID = nil
            }
        }
        // Batch uniqueness is essential: duplicate serials may not reclaim by enumeration order.
        for device in incoming {
            guard let identity = device.identity,
                  incoming.filter({ $0.identity == identity }).count == 1,
                  let p = remembered[identity], (0..<3).contains(p),
                  remembered.values.filter({ $0 == p }).count == 1,
                  players[p].deviceID == nil,
                  !players.contains(where: { $0.deviceID == device.id }) else { continue }
            automaticPlayers.insert(p)
            players[p].deviceID = device.id
            players[p].identity = identity
            players[p].name = device.name
            // Explicit keyboard takeover remains in force until operator reclaims.
        }
    }

    @discardableResult mutating func assign(_ id: UInt32, to player: Int) -> Bool {
        guard (0..<3).contains(player), let device = devices.first(where: { $0.id == id }),
              !players.enumerated().contains(where: { $0.offset != player && $0.element.deviceID == id }) else { return false }
        automaticPlayers.remove(player)
        remembered = remembered.filter { $0.value != player }
        players[player] = PlayerDeviceAssignment(deviceID: id, identity: device.identity, name: device.name, keyboard: false)
        if let identity = device.identity,
           devices.filter({ $0.identity == identity }).count == 1 { remembered[identity] = player }
        claiming = nil
        return true
    }

    mutating func clear(_ player: Int) {
        guard (0..<3).contains(player) else { return }
        players[player] = PlayerDeviceAssignment()
        remembered = remembered.filter { $0.value != player }
        automaticPlayers.remove(player)
        if claiming == player { claiming = nil }
    }
    mutating func takeKeyboard(_ player: Int) {
        guard (0..<3).contains(player) else { return }
        players[player].keyboard = true
        if claiming == player { claiming = nil }
    }
    func isClaimCandidate(_ id: UInt32) -> Bool {
        guard let target = claiming, devices.contains(where: { $0.id == id }) else { return false }
        let owner = players.indices.first { players[$0].deviceID == id }
        return owner == nil || owner == target
    }
    /// Claim only the target's own or an unclaimed device; other players keep playing.
    func routePress(_ id: UInt32) -> ControllerPressRoute {
        if let target = claiming, isClaimCandidate(id) { return .claim(target) }
        if let owner = player(for: id) { return .press(owner) }
        return .ignore
    }
    func player(for id: UInt32) -> Int? {
        players.indices.first { players[$0].deviceID == id && !players[$0].keyboard }
    }
    func summary(_ player: Int) -> String {
        let slot = players[player]
        if slot.keyboard { return slot.deviceID == nil ? L("键盘接管 · 手柄未连接／未认领", "Keyboard active · No controller connected or claimed") : L("键盘接管 · 手柄已停用", "Keyboard active · Controller disabled") }
        return slot.deviceID == nil ? L("手柄已断连 · 键盘未接管 · 请重新认领或键盘接管", "Controller disconnected · Keyboard off. Claim again or use the keyboard.") : L("已认领：\(slot.displayName) · 键盘未接管", "Claimed \(slot.displayName) · Keyboard off")
    }
}
