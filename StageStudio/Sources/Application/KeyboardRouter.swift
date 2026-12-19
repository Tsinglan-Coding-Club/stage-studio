import AppKit

/// 输入只在演出、试玩或校准范围内消费；文本编辑和系统快捷键仍走 AppKit。
final class KeyboardRouter {
    private var gate = ButtonGate()
    private var monitor: Any?
    private var deactivate: NSObjectProtocol?
    private weak var model: EditorStore?
    private weak var window: NSWindow?
    func install(_ model: EditorStore, window: NSWindow) {
        self.model = model; self.window = window
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            return self.route(event) ? nil : event
        }
        deactivate = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.reset() }
    }
    func focus(_ model: EditorStore) {
        reset()
        self.model = model
    }
    func reset() { gate.reset() }
    func uninstall() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let deactivate { NotificationCenter.default.removeObserver(deactivate) }
        self.monitor = nil; self.deactivate = nil; reset()
    }
    func route(_ event: NSEvent) -> Bool {
        guard let model, let player = model.player, let window else { return false }
        if model.tryingScore {
            guard event.window == window.attachedSheet || event.window == window else { return false }
        } else {
            guard event.window == window, NSApp.modalWindow == nil, window.attachedSheet == nil,
                  !(window.firstResponder is NSTextView) else { return false }
        }
        let code = Int(event.keyCode)
        let time = event.timestamp > 0 ? event.timestamp : ProcessInfo.processInfo.systemUptime
        let input = [49: 0, 0: 0, 38: 0, 40: 1, 37: 2]
        if event.type == .keyUp {
            if let index = input[code] {
                _ = gate.update(key: code, down: false, time: time)
                if model.hub?.allowsKeyboard(player: index) ?? true {
                    model.hub?.recordKeyboard(player: index, down: false, time: time)
                }
            }
            return false
        }
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
        if let index = input[code] {
            if !event.isARepeat, gate.update(key: code, down: true, time: time), model.hub?.allowsKeyboard(player: index) ?? true {
                model.hub?.recordKeyboard(player: index, down: true, time: time)
                model.handlePress(index, time: time)
            }
            return true
        }
        guard !event.isARepeat else { return [53, 35, 15, 11, 45, 123, 124, 36].contains(code) }
        switch code {
        case 53:
            if model.confirmingShowExit { model.confirmingShowExit = false }
            else { model.requestPlaybackExit() }
        case 35: player.togglePause()
        case 45: player.advanceAnimation()
        case 15:
            if model.consoleLocked {
                model.info = L("控制台已锁定，解锁后才能整页重播", "Unlock the console to replay this slide.")
            } else {
                player.retry()
            }
        case 11 where player.mode == .show:
            if model.outputLocked { model.info = L("请先在控制台确认观众屏并恢复画面", "Restore the audience display from the console first.") }
            else { player.toggleBlackout(soft: event.modifierFlags.contains(.shift)) }
        case 123 where player.mode == .show: player.back()
        case 124, 36, 76:
            if player.mode == .show { player.next() } else { return false }
        default: return false
        }
        return true
    }
}
