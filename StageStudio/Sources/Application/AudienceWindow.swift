import AppKit
import ColorSync
import Combine

/// CoreGraphics 可在非主线程先报告重排。先废止旧帧的许可，再回主线程读 AppKit。
private final class DisplayChanges {
    static let shared = DisplayChanges()
    private let lock = NSLock()
    private var revision: UInt64 = 0
    private var changing = false
    private weak var owner: AudienceWindow?
    private var registered = false
    private static let callback: CGDisplayReconfigurationCallBack = { _, flags, _ in
        DisplayChanges.shared.invalidate(begin: flags.contains(.beginConfigurationFlag))
    }

    func start(_ owner: AudienceWindow) {
        self.owner = owner
        registered = CGDisplayRegisterReconfigurationCallback(Self.callback, nil) == .success
    }

    func stop() {
        owner = nil
        if registered { CGDisplayRemoveReconfigurationCallback(Self.callback, nil) }
        registered = false
        lock.withLock { revision &+= 1; changing = false }
    }

    private func invalidate(begin: Bool) {
        let change = lock.withLock { () -> UInt64 in
            revision &+= 1
            changing = begin
            return revision
        }
        DispatchQueue.main.async { [self] in
            if change == state.revision { owner?.screensChanged() }
        }
    }

    var state: (revision: UInt64, stable: Bool) {
        lock.withLock { (revision, !changing && registered) }
    }
}

extension DisplayTopology {
    /// 预检可以在观众窗尚未订阅热插拔时读取设备。实际放行仍须通过监听器与版本核验。
    static func read(control: NSWindow?, preflight: Bool = false) -> Self {
        let before = DisplayChanges.shared.state
        let screens = NSScreen.screens
        var result = Self(displays: [:], control: control?.screen?.studioID, verified: false, revision: before.revision)
        // NSScreen 可能省略镜像副屏，必须核对在线设备（含非活动的硬件镜像屏）。
        var count: UInt32 = 0
        guard (before.stable || preflight), CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return result }
        var online = [CGDirectDisplayID](repeating: 0, count: Int(count) + 1)
        let capacity = UInt32(online.count)
        guard CGGetOnlineDisplayList(capacity, &online, &count) == .success, count < capacity else { return result }
        let ids = Set(online.prefix(Int(count)))
        result.mirrored = ids.contains {
            CGDisplayIsInMirrorSet($0) != 0 || CGDisplayMirrorsDisplay($0) != kCGNullDirectDisplay
        }
        guard !result.mirrored, ids.count == screens.count else { return result }
        for screen in screens {
            guard let id = screen.studioID, ids.contains(id), CGDisplayIsActive(id) != 0,
                  !screen.frame.isEmpty, let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return result }
            result.displays[id] = CFUUIDCreateString(nil, uuid) as String
        }
        result.verified = result.displays.count == ids.count && before == DisplayChanges.shared.state
        return result
    }
}

/// 保持键盘焦点在操作台。全屏明确吞掉点击，不能让按键点到下方桌面或操作按钮。
private final class AudiencePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp,
             .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel:
            return
        default: super.sendEvent(event)
        }
    }
}

final class AudienceWindow {
    private var window: AudiencePanel?
    private var surface: AudienceSurface?
    private var subscriptions = Set<AnyCancellable>()
    private weak var control: NSWindow?
    private weak var model: EditorStore?
    private weak var player: ShowPlayer?
    private var routing: DisplayRouting?
    private var fullOnControl = false
    private var updating = false
    private var suspended = false
    private var cursorHidden = false
    private var cursorTimer: Timer?
    private var previousOptions: NSApplication.PresentationOptions?

    deinit { close() }

    func connect(_ player: ShowPlayer, model: EditorStore, control: NSWindow) {
        close()
        guard player.mode == .show else { return }
        self.control = control; self.model = model; self.player = player
        suspended = !NSApp.isActive
        DisplayChanges.shared.start(self)
        let center = NotificationCenter.default
        for name in [NSWindow.didChangeScreenNotification, NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            center.publisher(for: name).sink { [weak self] notification in
                guard let self, !self.updating, let changed = notification.object as? NSWindow else { return }
                if changed === self.control || changed === self.window { self.validatePosition() }
            }.store(in: &subscriptions)
        }
        center.publisher(for: NSApplication.willResignActiveNotification).sink { [weak self] _ in
            self?.suspended = true
            self?.restorePresentation()
            if self?.fullOnControl == true { self?.window?.orderOut(nil) }
        }.store(in: &subscriptions)
        center.publisher(for: NSApplication.didBecomeActiveNotification).sink { [weak self] _ in
            self?.suspended = false
            self?.refresh()
        }.store(in: &subscriptions)
        model.$stretch.dropFirst().sink { [weak self] stretch in
            guard let self, let player = self.player else { return }
            self.present(player.frame(), stretch: stretch)
        }.store(in: &subscriptions)
        player.onFrame = { [weak self, weak player] frame in
            guard let self, self.player === player, let model = self.model else { return }
            self.present(frame, stretch: model.stretch)
        }
        refresh()
    }

    func toggleFullScreen() {
        guard case .preview = routing?.route else { return }
        fullOnControl.toggle()
        refresh()
    }

    func refresh() { update(.refresh) }
    func reconnect() { update(.reconnect) }
    func screensChanged() { refresh() }
    func restoreLive() { update(.restore) }

    private func present(_ frame: RenderFrame, stretch: Bool) {
        guard !updating, let surface, let routing, !routing.route.locked else { return }
        guard validPosition(routing) else { validatePosition(); return }
        surface.present(frame, stretch: stretch)
    }

    private func validPosition(_ routing: DisplayRouting) -> Bool {
        guard let window, let control, let screen = window.screen,
              let id = screen.studioID, control.screen?.studioID == routing.topology.control,
              routing.selection == model?.displayNumber,
              DisplayChanges.shared.state == (routing.topology.revision, true) else { return false }
        switch routing.route {
        case .held: return false
        case .preview(let home): return home == id && (fullOnControl ? window.frame == screen.frame : screen.frame.contains(window.frame))
        case .standby(let output), .live(let output): return output == id && window.frame == screen.frame
        }
    }

    private func validatePosition() {
        guard let routing else { return }
        if window == nil {
            if routing.topology.control != control?.screen?.studioID { refresh() }
        } else if !validPosition(routing) {
            if routing.topology.control == control?.screen?.studioID,
               routing.topology.revision == DisplayChanges.shared.state.revision {
                self.routing?.rejectWindow()
            }
            refresh()
        }
    }

    private func update(_ event: DisplayRouting.Event) {
        guard !updating, let model, let player, let control else { return }
        updating = true
        defer { updating = false }
        let snapshot = DisplayTopology.read(control: control)
        let previous = routing?.route
        if case .preview = previous, routing?.topology != snapshot {
            // 本机预览只在操作员开启它的那次桌面布局中有效。
            fullOnControl = false
            model.previewWindow = false
        }
        if routing == nil {
            routing = DisplayRouting(snapshot, selection: model.displayNumber, rehearsal: model.rehearsal)
        } else {
            if event == .restore, case .standby = previous, let routing,
               window?.isVisible != true || !validPosition(routing) { self.routing?.rejectWindow() }
            routing?.refresh(snapshot, selection: model.displayNumber, event: event)
        }
        guard let route = routing?.route else { return }
        if route.locked { model.outputLocked = true }
        if route.external || route.locked { fullOnControl = false }
        let target: UInt32
        switch route {
        case .held(let message): hold(message); return
        case .preview(let id), .standby(let id), .live(let id): target = id
        }
        if event == .restore && !route.locked {
            if player.backupVisible { player.toggleBackup() }
            if player.blackout { player.toggleBlackout() }
        }
        let fullscreen = route.external || fullOnControl
        if !fullscreen && !model.previewWindow {
            dismiss()
            status(L("本机排练", "Local Rehearsal"), external: false, fullscreen: false, notice: nil)
            return
        }
        guard let screen = NSScreen.screens.first(where: { $0.studioID == target }) else { reject(); return }
        let bounds = fullscreen ? screen.frame : previewBounds(screen, stretch: model.stretch)
        // 在同一屏上切换备用与实况只换内容视图，保留不透明的黑色窗口遮住桌面。
        if window?.frame != bounds || window?.screen?.studioID != target {
            dismiss()
            let panel = AudiencePanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered, defer: false)
            panel.title = StudioProduct.name + L(" · 观众输出", " · Audience Display")
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.backgroundColor = .black; panel.isOpaque = true; panel.hasShadow = !fullscreen
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
            // 外屏用独立窗口层覆盖菜单栏与 Dock，操作台仍可使用系统菜单。
            panel.level = fullscreen ? .screenSaver : .floating
            panel.isMovable = false; panel.ignoresMouseEvents = false
            panel.setFrame(bounds, display: false)
            window = panel
        }
        guard let window, let routing, validPosition(routing) else { reject(); return }
        var notice: String?
        if route.locked {
            // 卸下整个旧渲染器，未完成的 Metal 上传不可能盖过恢复用的静态画面。
            if surface != nil {
                player.outputMeter.detach()
                window.contentView = nil
                surface = nil
                window.displayIfNeeded()
            }
            let backup = player.backupFrame()
            let cover = NSImageView(frame: NSRect(origin: .zero, size: bounds.size))
            cover.imageScaling = .scaleAxesIndependently
            let pixels = window.convertToBacking(cover.bounds).size
            cover.image = StageRenderer.image(backup, size: pixels, stretch: model.stretch)
            window.contentView = cover
            notice = backup.blackout
                ? L("已输出黑场，请核对观众屏后恢复实况", "Blackout active. Check the audience display before restoring live output.")
                : L("已输出备用画面，请核对观众屏后恢复实况", "Backup image active. Check the audience display before restoring live output.")
        } else {
            if surface == nil {
                surface = AudienceSurface(frame: NSRect(origin: .zero, size: bounds.size))
                window.contentView = surface
                if let surface { player.outputMeter.attach(surface) }
            }
            surface?.present(player.frame(), stretch: model.stretch)
        }
        guard validPosition(routing) else { reject(); return }
        if !fullOnControl || !suspended { window.orderFront(nil); window.displayIfNeeded() }
        guard validPosition(routing) else { reject(); return }
        status(fullscreen ? screen.localizedName : L("独立预览窗", "Preview Window"), external: route.external, fullscreen: fullscreen, notice: notice)
        if fullscreen && !suspended { beginPresentation() }
    }

    private func previewBounds(_ screen: NSScreen, stretch: Bool) -> NSRect {
        let available = screen.visibleFrame
        let width = min(680, available.width * 0.42)
        let height = min(available.height * 0.6, width / (stretch ? max(1.1, screen.frame.width / screen.frame.height) : 3.2))
        return NSRect(x: available.maxX - width - min(22, available.width * 0.1),
                      y: available.minY + min(90, available.height * 0.2), width: width, height: height).integral
    }

    private func reject() {
        routing?.rejectWindow()
        if case .held(let reason) = routing?.route { hold(reason) }
    }

    private func hold(_ reason: String) {
        fullOnControl = false
        dismiss()
        status(L("输出已锁定", "Output Locked"), external: false, fullscreen: false, notice: reason)
    }

    private func status(_ label: String, external: Bool, fullscreen: Bool, notice: String?) {
        guard let model else { return }
        model.outputLabel = label
        model.outputIsExternal = external
        model.outputIsFullscreen = fullscreen
        model.outputNotice = notice
        model.outputLocked = routing?.route.locked ?? false
        let aspect=model.stretch ? L("拉伸补偿", "Stretch Correction") : L("原生等比", "Native 32:10")
        player?.logRoute([label,aspect,notice].compactMap { $0 }.joined(separator:"  "),output:true)
    }

    private func beginPresentation() {
        if fullOnControl && previousOptions == nil {
            previousOptions = NSApp.presentationOptions
            NSApp.presentationOptions = [.hideMenuBar, .hideDock]
        }
        if cursorTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.syncCursor() }
            RunLoop.main.add(timer, forMode: .common)
            cursorTimer = timer
        }
        syncCursor()
    }

    private func syncCursor() {
        let inside = NSApp.isActive && window?.isVisible == true && window?.frame.contains(NSEvent.mouseLocation) == true
        if inside && !cursorHidden { NSCursor.hide(); cursorHidden = true }
        if !inside && cursorHidden { NSCursor.unhide(); cursorHidden = false }
    }

    private func restorePresentation() {
        cursorTimer?.invalidate(); cursorTimer = nil
        if cursorHidden { NSCursor.unhide(); cursorHidden = false }
        if let previousOptions { NSApp.presentationOptions = previousOptions; self.previousOptions = nil }
    }

    private func dismiss() {
        restorePresentation()
        player?.outputMeter.detach()
        window?.orderOut(nil); window = nil; surface = nil
    }

    func close() {
        guard routing != nil || player != nil else { return }
        player?.onFrame = nil
        subscriptions.removeAll()
        DisplayChanges.shared.stop()
        dismiss()
        routing = nil
        fullOnControl = false
        model?.previewWindow = false
        status(L("单屏排练", "Single-Display Rehearsal"), external: false, fullscreen: false, notice: nil)
        player = nil; model = nil; control = nil
    }
}
