import AppKit
import SwiftUI

final class StudioApplication: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    let tabs: StudioTabs
    private var agentCoordinator: AgentCollaborationCoordinator?
    var model: EditorStore { tabs.document }
    private var focused: EditorStore { tabs.focused }
    private var hub: ControllerHub?
    private let keyboard = KeyboardRouter()
    private let audience = AudienceWindow()
    private var window: NSWindow!
    private var poll: Timer?
    private var pendingFiles: [URL]
    private var closing = false
    private var menus: [Int: (() -> Bool, () -> Void)] = [:]
    private var menuID = 0
    private var activeTask: NSObjectProtocol?

    init(_ model: EditorStore, additionalFiles: [URL] = []) {
        tabs = StudioTabs(model)
        pendingFiles = additionalFiles
        super.init()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        StudioTheme.restore()
        model.recentProjects = RecentProjects(defaults: .standard, legacyURLs: NSDocumentController.shared.recentDocumentURLs)
        if let file = model.fileURL { model.recentProjects.record(file, title: model.project.title) }
        NSApp.setActivationPolicy(.regular)
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = NSRect(x: 0, y: 0, width: min(1530, screen.width * 0.96), height: min(950, screen.height * 0.92))
        window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.delegate = self; window.isReleasedWhenClosed = false
        window.backgroundColor = .windowBackgroundColor
        window.titlebarAppearsTransparent = true
        window.contentMinSize = .init(width: 1080, height: 640)
        window.tabbingMode = .disallowed
        tabs.window = window
        let coordinator = AgentCollaborationCoordinator(tabs: tabs)
        agentCoordinator = coordinator
        tabs.agentCoordinator = coordinator
        tabs.configure = { [weak self] model in self?.configure(model) }
        tabs.titleChanged = { [weak self] in self?.updateTitle() }
        tabs.onDocumentOpened = { NSDocumentController.shared.noteNewRecentDocumentURL($0) }
        tabs.activated = { [weak self] in self?.activateTab() }
        configure(model)
        window.contentView = NSHostingView(rootView: StudioWindow(tabs: tabs))
        window.setContentSize(NSSize(width: max(1080, frame.width), height: max(640, frame.height)))
        window.center()
        window.setFrameAutosaveName("Muxu.StudioWindow")
        restorePreferences()
        updateTitle()
        NSApp.mainMenu = makeMenuBar()
        keyboard.install(model, window: window)
        let shared = ControllerHub()
        hub = shared
        shared.onPress = { [weak self] player, stamp in self?.focused.handlePress(player, time: stamp) }
        shared.onChange = { [weak self] in self?.focused.refreshInputs() }
        model.hub = shared
        model.restartControllers()
        let monitor = Timer(timeInterval: 0.002, repeats: true) { [weak shared] _ in shared?.poll() }
        monitor.tolerance = 0.0005
        RunLoop.main.add(monitor, forMode: .common)
        poll = monitor
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if !pendingFiles.isEmpty {
            let requests = pendingFiles
            pendingFiles.removeAll()
            tabs.openFiles(requests)
        }
        else if model.recovery != nil { showRecovery() }
    }
    private static let preferredAudioUIDKey = "StageStudio.preferredAudioUID.v1"

    private func configure(_ model: EditorStore) {
        let settings = UserDefaults.standard
        if let tab = model.toolTab {
            model.report { tab.recovery = try ToolRecovery(owner: tab.owner, source: tab.source, kind: tab.kind, debounceInterval: 0.55) }
            model.preferredAudioUID = self.model.preferredAudioUID
        } else {
            model.presentWelcomeRecovery = { [weak self] in self?.showRecovery(showEmpty: true) }
            model.workspace.connect(to: model, defaults: settings)
            model.report { model.recovery = try EditorRecovery(editor: model) }
            model.saveCalibration = { $0.save(to: settings) }
        }
        model.savePreferredAudioUID = { value in
            if let value, !value.isEmpty { settings.set(value, forKey: Self.preferredAudioUIDKey) }
            else { settings.removeObject(forKey: Self.preferredAudioUIDKey) }
        }
        model.titleChanged = { [weak self] in self?.tabs.changed() }
        model.studioUI.languageChanged = { [weak self] in
            // 菜单命令返回后再更换 NSMenu，不在系统追踪菜单时修改原来的条目。
            DispatchQueue.main.async {
                guard let self else { return }
                self.tabs.changed()
                NSApp.mainMenu = self.makeMenuBar()
            }
        }
        model.sessionBegan = { [weak self] player in
            guard let self else { return }
            self.keyboard.reset()
            if self.activeTask == nil {
                self.activeTask = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: L("舞台演出与排练", "Presentation and rehearsal"))
            }
            self.audience.connect(player, model: self.focused, control: self.window)
        }
        model.sessionEnded = { [weak self] in
            guard let self else { return }
            self.audience.close(); self.keyboard.reset()
            if let task = self.activeTask { ProcessInfo.processInfo.endActivity(task); self.activeTask = nil }
        }
        model.toggleAudience = { [weak self] in self?.audience.toggleFullScreen() }
        model.refreshAudience = { [weak self] in self?.audience.refresh() }
        model.reconnectAudience = { [weak self] in self?.audience.reconnect() }
        model.restoreAudience = { [weak self] in self?.audience.restoreLive() }
    }
    private func activateTab() {
        keyboard.focus(focused)
        focused.hub = hub
        if focused !== model {
            focused.preferredAudioUID = model.preferredAudioUID
        }
        focused.refreshInputs()
        // 旧菜单可能正在处理这次切换。下一轮事件再替换菜单，避免调用已释放的条目。
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.closing else { return }
            NSApp.mainMenu = self.makeMenuBar()
        }
    }
    private func showRecovery(showEmpty: Bool = false) {
        EditorRecovery.presentRecovery(in: window, root: model.recovery?.root, showEmpty: showEmpty) { [weak self] project, assets, candidate in
            guard let self, self.focused.player == nil, self.model.activeSheet == nil else { return }
            try self.tabs.recover(project, assets: assets, candidate: candidate)
        }
    }
    private func restorePreferences() {
        let settings = UserDefaults.standard
        model.localCalibration = LocalInputCalibration(defaults:settings)
        model.saveCalibration = { $0.save(to:settings) }
        let savedUID = settings.string(forKey: Self.preferredAudioUIDKey)
        model.preferredAudioUID = (savedUID?.isEmpty == false) ? savedUID : nil
        model.savePreferredAudioUID = { value in
            if let value, !value.isEmpty { settings.set(value, forKey: Self.preferredAudioUIDKey) }
            else { settings.removeObject(forKey: Self.preferredAudioUIDKey) }
        }
        if settings.object(forKey: "projectorStretch") != nil { model.stretch = settings.bool(forKey: "projectorStretch") }
        if let number = settings.object(forKey: "joyConButton") as? Int { model.button = max(0, min(63, number)) }
        if let number = settings.object(forKey: "screenID") as? NSNumber {
            model.displayNumber = number.uint32Value
        }
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) { audience.screensChanged() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if closing { return .terminateNow }
        return confirmClose() ? .terminateNow : .terminateCancel
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { confirmClose() }
    private func confirmClose() -> Bool {
        if closing { return true }
        if focused.player != nil { focused.requestPlaybackExit(); return false }
        guard tabs.confirmAll() else { return false }
        closing = true
        return true
    }
    func applicationWillTerminate(_ notification: Notification) {
        poll?.invalidate()
        agentCoordinator?.stop()
        keyboard.uninstall()
        hub?.stop()
        tabs.shutdown()
        let settings = UserDefaults.standard
        settings.set(model.stretch, forKey: "projectorStretch")
        settings.set(model.button, forKey: "joyConButton")
        settings.set(model.displayNumber, forKey: "screenID")
        if let uid = model.preferredAudioUID, !uid.isEmpty {
            settings.set(uid, forKey: Self.preferredAudioUIDKey)
        } else {
            settings.removeObject(forKey: Self.preferredAudioUIDKey)
        }
    }
    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        guard !filenames.isEmpty else { sender.reply(toOpenOrPrint: .failure); return }
        let urls = filenames.map { URL(fileURLWithPath: $0) }
        if window == nil { pendingFiles.append(contentsOf: urls) }
        else if tabs.canNavigate {
            guard tabs.openFiles(urls) else { sender.reply(toOpenOrPrint: .failure); return }
        } else { sender.reply(toOpenOrPrint: .cancel); return }
        sender.reply(toOpenOrPrint: .success)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { window?.makeKeyAndOrderFront(nil) }
        return true
    }
    private func updateTitle() {
        guard let window else { return }
        let subtitle = tabs.activeTool.map { "  /  " + $0.title } ?? ""
        window.title = model.project.title + subtitle + " — " + StudioProduct.name
        window.representedURL = model.fileURL
        window.isDocumentEdited = tabs.hasUnsavedContent
    }
    @objc private func performMenu(_ sender: NSMenuItem) {
        guard let command = menus[sender.tag], command.0() else { return }
        command.1()
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if let theme = item.representedObject as? StudioTheme {
            item.state = theme == StudioTheme.current ? .on : .off
        }
        return menus[item.tag]?.0() ?? true
    }
    func makeMenuBar() -> NSMenu {
        menus.removeAll(keepingCapacity: true)
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let menu = NSMenu(title: title)
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = menu; bar.addItem(item)
            return menu
        }
        let m = model
        let navigation = { [weak self] in self?.tabs.canNavigate == true }
        let ready = { [weak self] in
            self?.tabs.activeTool == nil && self?.model === m && m.player == nil && m.activeSheet == nil && m.libraryMode == nil && m.silentShowStart == nil &&
            NSApp.modalWindow == nil && self?.window?.attachedSheet == nil
        }
        let editing = { ready() && m.welcome == nil }
        let single = { editing() && m.currentCommandPage != nil }
        let pageEditing = { editing() && !m.editingGame && !m.showPageBrowser }
        let structure = { editing() && m.canStructure && !m.editingGame }
        func add(_ target: NSMenu, _ name: String, _ shortcut: String = "", _ flags: NSEvent.ModifierFlags = .command,
                 enabled: @escaping () -> Bool = { true }, _ action: @escaping () -> Void) {
            let item = target.addItem(withTitle: name, action: #selector(performMenu(_:)), keyEquivalent: shortcut)
            menuID += 1; item.tag = menuID; item.keyEquivalentModifierMask = flags; item.target = self
            menus[menuID] = (enabled, action)
        }
        let app = menu(StudioProduct.name)
        app.addItem(withTitle: L("关于 ", "About ") + StudioProduct.name, action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        add(app, L("设备与输出…", "Devices & Output…"), ",", enabled: editing) { m.activeSheet = .preferences }
        app.addItem(.separator())
        app.addItem(withTitle: L("隐藏 ", "Hide ") + StudioProduct.name, action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: L("退出 ", "Quit ") + StudioProduct.name, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = menu(L("文件", "File"))
        func tool(_ key: ProductionTool, _ menu: NSMenu) {
            let chord = key.shortcut
            let flags: NSEvent.ModifierFlags = chord.contains("⌥") ? [.command, .option] : [.command]
            add(menu, key.title, String(chord.suffix(1)).lowercased(), flags,
                enabled: { editing() && m.canOpenEditorTool && key.unavailable(in: m) == nil }) {
                key.perform(in: m)
            }
        }
        tool(.welcome, file)
        add(file, L("新建演出", "New Show"), "n", enabled: navigation) { m.requestNew() }
        add(file, L("打开…", "Open…"), "o", enabled: navigation) { m.requestOpen() }
        add(file, L("恢复未保存的副本…", "Recover Unsaved Copies…"), enabled: ready) { [weak self] in self?.showRecovery(showEmpty: true) }
        let samples = NSMenu(title: L("打开两幕示例", "Open Sample Show"))
        file.addItem(withTitle: samples.title, action: nil, keyEquivalent: "").submenu = samples
        add(samples, "主音归来 · 中文", enabled: ready) { m.requestNew(example: true, english: false) }
        add(samples, "The Return of the Tonic · English", enabled: ready) { m.requestNew(example: true, english: true) }
        samples.addItem(.separator())
        add(samples, "星火合奏 · 中文", enabled: ready) { m.requestSparksShow(english: false) }
        add(samples, "Sparks in Concert · English", enabled: ready) { m.requestSparksShow(english: true) }
        file.addItem(.separator())
        let saving = { navigation() && m.welcome == nil }
        add(file, tabs.activeTool == nil ? L("保存", "Save") : L("应用并保存", "Apply and Save"), "s", enabled: saving) { [weak self] in self?.tabs.save() }
        add(file, tabs.activeTool == nil ? L("另存为…", "Save As…") : L("应用并另存为…", "Apply and Save As…"), "s", [.command,.shift], enabled: saving) { [weak self] in self?.tabs.save(asCopy: true) }
        tool(.versionHistory, file)
        file.addItem(.separator())
        add(file, L("插入游戏副本…", "Insert Game Copy…"), "i", [.command,.shift], enabled: structure) { m.requestGameImport() }
        add(file, L("存为我的模板…", "Save as My Template…"), enabled: { editing() && !m.showPageBrowser && m.page.game != nil }) { m.saveAsTemplate() }
        add(file, L("导出独立游戏…", "Export Standalone Game…"), "e", [.command,.shift], enabled: { editing() && !m.showPageBrowser && m.page.game != nil }) { m.requestSave(gameOnly: true) }
        file.addItem(.separator())
        add(file, L("关闭标签页", "Close Tab"), "w", enabled: navigation) { [weak self] in
            guard let self else { return }
            self.tabs.close(self.tabs.selectedID)
        }
        add(file, L("关闭窗口", "Close Window"), "w", [.command,.shift], enabled: navigation) { [weak self] in self?.window?.performClose(nil) }
        let edit = menu(L("编辑", "Edit"))
        func textEditor() -> NSTextView? { NSApp.keyWindow?.firstResponder as? NSTextView }
        add(edit, L("撤销", "Undo"), "z", enabled: { textEditor() != nil || (editing() && m.undoTitle != nil) }) {
            if let view = textEditor() { view.undoManager?.undo() } else if editing() { m.undo() }
        }
        add(edit, L("重做", "Redo"), "z", [.command,.shift], enabled: { textEditor() != nil || (editing() && m.redoTitle != nil) }) {
            if let view = textEditor() { view.undoManager?.redo() } else if editing() { m.redo() }
        }
        edit.addItem(.separator())
        edit.addItem(withTitle: L("剪切", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        add(edit, L("复制", "Copy"), "c", enabled: { textEditor() != nil || (editing() && (m.editingGame ? m.canCopyGameObject : !m.showPageBrowser)) }) {
            if let view = textEditor() { view.copy(nil) } else { m.copySelection() }
        }
        add(edit, L("粘贴", "Paste"), "v", enabled: { textEditor() != nil || (editing() && !m.showPageBrowser && (m.editingGame ? m.copiedObject?.moduleID == m.page.game?.typeID : (m.copiedPage != nil || m.copiedLayer != nil || m.copiedLayers != nil))) }) {
            if let view = textEditor() { view.paste(nil) } else { m.pasteSelection() }
        }
        add(edit, L("全选", "Select All"), "a", enabled: { textEditor() != nil || pageEditing() }) {
            if let view = textEditor() { view.selectAll(nil) } else { m.selectAllLayers() }
        }
        add(edit, L("制作副本", "Duplicate"), "d", enabled: { editing() && !m.showPageBrowser && (m.editingGame ? m.canCopyGameObject : m.canStructure || (m.layer != nil && m.layer?.kind != .game)) }) { m.duplicateSelection() }
        add(edit, L("删除所选", "Delete Selection"), "\u{8}", enabled: { editing() && textEditor() == nil && !m.showPageBrowser }) {
            if m.editingGame { if let item = m.gameSelection { m.removeGameObject(item) } }
            else if m.hasMultipleLayers { m.removeSelectedLayers() }
            else if let id = m.layerID { m.removeLayer(id) } else { m.deletePage() }
        }
        edit.addItem(.separator())
        tool(.findReplace, edit)
        let arrange = NSMenu(title: L("对齐与分布", "Align & Distribute"))
        edit.addItem(withTitle: arrange.title, action: nil, keyEquivalent: "").submenu = arrange
        for operation in MultiLayerArrangement.allCases {
            add(arrange, operation.title, enabled: { pageEditing() && m.selectedLayerIDs.count >= operation.minimumCount }) {
                m.arrangeSelectedLayers(operation)
            }
        }
        arrange.addItem(.separator())
        add(arrange, L("图层编组", "Group Layers"), "g", .command, enabled: { pageEditing() && !m.selectedLayerIDs.isEmpty }) {
            m.groupSelectedLayers()
        }
        add(arrange, L("取消图层编组", "Ungroup Layers"), "g", [.command, .option], enabled: { pageEditing() && m.page.layers.contains { m.selectedLayerIDs.contains($0.id) && $0.groupID != nil } }) {
            m.ungroupSelectedLayers()
        }
        let insert = menu(L("插入", "Insert"))
        add(insert, L("新增幻灯片…", "New Slide…"), "m", [.command,.shift], enabled: structure) { m.finishDirectEditing(); m.libraryMode = false }
        add(insert, L("游戏页…", "Game Slide…"), "g", [.command,.shift], enabled: structure) { m.finishDirectEditing(); m.libraryMode = true }
        add(insert, L("场景", "Scene"), enabled: structure) { m.addScene(newAct: false) }
        add(insert, L("幕", "Act"), enabled: structure) { m.addScene(newAct: true) }
        insert.addItem(.separator())
        add(insert, L("文字", "Text"), "t", [.command,.shift], enabled: pageEditing) { m.insertText() }
        for kind in [LayerKind.image, .video, .music, .sound] {
            add(insert, kind.title + "…", enabled: { pageEditing() || (editing() && m.editingGame && kind == .image) }) {
                if m.editingGame { m.addObject() } else { m.insertMedia(kind) }
            }
        }
        add(insert, L("形状…", "Shape…"), enabled: { editing() && !m.showPageBrowser }) { m.insertShape() }
        add(insert, L("可视化图层", "Visualizer"), enabled: pageEditing) { m.insertVisualizer() }
        add(insert, L("素材库…", "Asset Library…"), "l", [.command,.shift], enabled: editing) { m.openResources() }
        let production = menu(L("制作", "Production"))
        for key in ProductionTool.stage { tool(key, production) }
        production.addItem(.separator())
        for key in ProductionTool.animation { tool(key, production) }
        let view = menu(L("显示", "View"))
        let cycle = { [weak self] in navigation() && (self?.tabs.ids.count ?? 0) > 1 }
        add(view, L("上一个标签页", "Previous Tab"), "[", [.command,.shift], enabled: cycle) { [weak self] in self?.tabs.cycle(-1) }
        add(view, L("下一个标签页", "Next Tab"), "]", [.command,.shift], enabled: cycle) { [weak self] in self?.tabs.cycle(1) }
        view.addItem(.separator())
        add(view, L("查找命令或页面…", "Find Command or Slide…"), "p", [.command,.shift],
            enabled: { editing() && m.canOpenEditorTool }) { m.requestCommands() }
        add(view, L("转场库…", "Transitions…"), "t", [.command,.option],
            enabled: { structure() && m.canOpenEditorTool && m.currentCommandPage != nil }) { m.requestTransitionGallery() }
        add(view, L("应用转场到…", "Apply Transition to…"),
            enabled: { structure() && m.canOpenEditorTool && m.canBatchTransitions }) { m.requestTransitionBatch() }
        view.addItem(.separator())
        tool(.workspaceLayouts, view)
        tool(.defaultLayout, view)
        view.addItem(.separator())
        let appearance = NSMenu(title: L("界面主题", "Appearance"))
        view.addItem(withTitle: appearance.title, action: nil, keyEquivalent: "").submenu = appearance
        for theme in StudioTheme.allCases {
            add(appearance, theme.title, enabled: { navigation() || m.activeSheet == .preferences }) {
                m.setInterfaceTheme(theme)
            }
            appearance.items.last?.representedObject = theme
            appearance.items.last?.state = theme == StudioTheme.current ? .on : .off
        }
        let languageTitle = "语言 · Language"
        let language = NSMenu(title: languageTitle)
        view.addItem(withTitle: languageTitle, action: nil, keyEquivalent: "").submenu = language
        for option in StudioLanguage.allCases {
            add(language, option.nativeName, enabled: { m.canSwitchLanguage && (navigation() || m.activeSheet == .preferences) && NSApp.modalWindow == nil }) {
                m.setInterfaceLanguage(option)
            }
            language.items.last?.state = option == StudioLanguage.current ? .on : .off
        }
        let show = menu(L("演出", "Show"))
        add(show, L("从当前页排练", "Rehearse from Current Slide"), "r", [.command, .option], enabled: single) { m.startRehearsal() }
        add(show, L("演出前检查", "Preflight"), enabled: editing) { m.refreshPreflight(); m.activeSheet = .check }
        add(show, L("预览本页", "Preview Slide"), "\r", enabled: { single() && m.inlineText == nil && m.activeCrop == nil }) { m.startPlayback(.page) }
        add(show, L("从当前页演出", "Present from Current Slide"), "\r", [.command, .option], enabled: single) { m.startPlayback(.show) }
        add(show, L("从头演出", "Present from Beginning"), "\r", [.command, .shift], enabled: editing) { m.startPlayback(.show, fromFirst: true) }
        show.addItem(.separator())
        add(show, L("切换单屏全屏投送", "Toggle Full Screen on This Display"), "f", [.command,.shift], enabled: { m.player?.mode == .show && !m.outputIsExternal && !m.outputLocked }) { m.toggleAudience?() }
        add(show, L("锁定 / 解锁控制台", "Lock / Unlock Console"), "l", [.command, .control], enabled: { [weak self] in self?.focused.player != nil }) { [weak self] in self?.focused.consoleLocked.toggle() }
        add(show, L("返回编辑", "Back to Editor"), ".", enabled: { [weak self] in self?.focused.player != nil && self?.focused.consoleLocked == false }) { [weak self] in self?.focused.requestPlaybackExit() }
        show.addItem(.separator())
        add(show, L("排练复盘与历史记录…", "Rehearsal Review & History…"), enabled: { editing() }) { m.activeSheet = .postShowSummary }
        add(show, L("导出上次放映记录…", "Export Last Show Log…"), enabled: { editing() && m.lastPerformance != nil }) {m.exportLastPerformance()}
        let help = menu(L("帮助", "Help"))
        let canRead = { [weak self] in
            guard let self else { return false }
            return self.focused.player == nil && self.focused.issue == nil && NSApp.modalWindow == nil
        }
        add(help, L("教程网站", "Tutorials"), enabled: canRead) { MainActor.assumeIsolated { StudioTutorials.open() } }
        add(help, L("当前功能教程", "Tutorial for Current Tool"), enabled: canRead) { [weak self] in
            guard let self else { return }
            MainActor.assumeIsolated { StudioTutorials.open(StudioTutorials.current(in: self.focused)) }
        }
        add(help, StudioProduct.guideTitle, "/", [.command,.shift], enabled: ready) { m.activeSheet = .help }
        add(help, L("键盘快捷键", "Keyboard Shortcuts"), enabled: ready) { m.activeSheet = .shortcuts }
        return bar
    }
}
