import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let stageShow = UTType(exportedAs: "org.muxu.stageshow", conformingTo: .package)
    static let stageGame = UTType(exportedAs: "org.muxu.stagegame", conformingTo: .package)
}

extension EditorStore {
    func askBeforeReplacing() -> Bool {
        discardOnReplacement = nil
        guard player == nil else { return false }
        finishDirectEditing()
        NSApp.keyWindow?.makeFirstResponder(nil)
        guard dirty else { return true }
        let alert = NSAlert()
        alert.messageText = L("保存对“\(project.title)”的更改？", "Save changes to “\(project.title)”?")
        alert.informativeText = L("不保存会丢失上次保存后的编辑。", "If you don’t save, changes since your last save will be lost.")
        alert.addButton(withTitle: L("保存", "Save"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        alert.addButton(withTitle: L("不保存", "Don’t Save"))
        switch alert.runModal() {
        case .alertFirstButtonReturn: return requestSave()
        case .alertThirdButtonReturn: discardOnReplacement = documentID; return true
        default: return false
        }
    }
    func requestNew(example: Bool = false, english: Bool = StudioLanguage.isEnglish) {
        if let tabs {
            tabs.focused.report { _ = try tabs.newDocument(example: example, english: english) }
            return
        }
        guard askBeforeReplacing() else { return }
        report { try newDocument(example: example, english: english) }
    }
    func requestOpen(_ file: URL? = nil) {
        guard player == nil else { return }
        guard tabs?.canNavigate != false else { return }
        var url = file
        if url == nil {
            let panel = NSOpenPanel()
            panel.title = L("打开演出或独立游戏", "Open Show or Standalone Game")
            panel.prompt = L("打开", "Open")
            panel.allowedContentTypes = [.stageShow, .stageGame]
            panel.treatsFilePackagesAsDirectories = false
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = tabs != nil
            guard panel.runModal() == .OK else { return }
            if let tabs { tabs.openFiles(panel.urls); return }
            url = panel.url
        }
        if let tabs, let url { tabs.openFiles([url]); return }
        guard let url, askBeforeReplacing() else { return }
        report {
            let previous = documentID
            try open(url, allowRepair: true)
            if documentID != previous, fileURL == url { NSDocumentController.shared.noteNewRecentDocumentURL(url) }
        }
    }
    @discardableResult func requestSave(asCopy: Bool = false, gameOnly: Bool = false) -> Bool {
        guard player == nil else { return false }
        finishDirectEditing()
        NSApp.keyWindow?.makeFirstResponder(nil)
        let kind: ProjectKind = gameOnly ? .game : project.kind
        var target = asCopy || gameOnly ? nil : fileURL
        if target == nil {
            let panel = NSSavePanel()
            if gameOnly {
                do { panel.accessoryView = try ExportInventory(model:self).accessory() }
                catch { issue = error.localizedDescription; return false }
            }
            panel.title = gameOnly ? L("导出独立游戏副本", "Export Standalone Game Copy")
                : (kind == .game ? L("保存独立游戏", "Save Standalone Game") : L("保存演出工程", "Save Show"))
            panel.prompt = gameOnly ? L("导出", "Export") : L("保存", "Save")
            panel.allowedContentTypes = kind == .game ? [.stageGame] : [.stageShow]
            panel.treatsFilePackagesAsDirectories = false; panel.canCreateDirectories = true
            let name = (gameOnly ? page.name : project.title).replacingOccurrences(of: "/", with: "／")
            panel.nameFieldStringValue = (name.isEmpty ? L("未命名", "Untitled") : name) + "." + kind.fileExtension
            if let fileURL { panel.directoryURL = fileURL.deletingLastPathComponent() }
            guard panel.runModal() == .OK else { return false }
            target = panel.url
        }
        guard let target else { return false }
        do {
            if gameOnly { try exportGame(to: target) } else { try save(to: target) }
            NSDocumentController.shared.noteNewRecentDocumentURL(target)
            return true
        } catch { issue = error.localizedDescription; return false }
    }
    func requestGameImport() {
        guard canStructure else { return }
        let panel = NSOpenPanel()
        panel.title = L("插入独立游戏的副本", "Insert a Copy of a Standalone Game")
        panel.prompt = L("插入", "Insert")
        panel.allowedContentTypes = [.stageGame]; panel.treatsFilePackagesAsDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        report { try importGame(from: url, allowRepair: true) }
    }
    func promptName(_ title: String, current: String, apply: (String) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        let field = NSTextField(string: current)
        field.frame = .init(x: 0, y: 0, width: 320, height: 26)
        alert.accessoryView = field
        alert.addButton(withTitle: L("完成", "Done")); alert.addButton(withTitle: L("取消", "Cancel"))
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { apply(text) }
        }
    }
    func requestRemoveGroup(_ id: UUID, name: String) {
        let alert = NSAlert()
        alert.messageText = L("删除“\(name)”和其中的页面？", "Delete “\(name)” and all its slides?")
        alert.informativeText = L("可通过“撤销”恢复。", "You can restore them with Undo.")
        alert.addButton(withTitle: L("删除", "Delete")); alert.addButton(withTitle: L("取消", "Cancel"))
        if alert.runModal() == .alertFirstButtonReturn { removeGroup(id) }
    }
    private func chooseFile(_ kind: LayerKind) -> URL? {
        let panel = NSOpenPanel()
        panel.message = L("选择", "Choose ") + kind.title
        panel.prompt = L("选择", "Choose")
        switch kind {
        case .image: panel.allowedContentTypes = [.image, .svg]
        case .video: panel.allowedContentTypes = [.movie, .video]
        default: panel.allowedContentTypes = [.audio]
        }
        panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }
    func insertMedia(_ kind: LayerKind, source: URL? = nil, targetPage: UUID? = nil, position: CGPoint? = nil) {
        guard player == nil, let url = source ?? chooseFile(kind) else { return }
        report {
            let media = try assets.importFile(url, as: kind)
            var transform = StageTransform.full
            if kind == .image, let image = assets.image(media.id) {
                let scale = min(2180 / image.size.width, 650 / image.size.height)
                transform.width = max(1, image.size.width * scale)
                transform.height = max(1, image.size.height * scale)
            }
            if let position, !kind.isAudio { transform.x = position.x; transform.y = position.y }
            var layer = StageLayer(kind: kind, name: media.name, assetID: media.id, transform: transform)
            if kind == .image { layer.stretchImage = true }
            addLayer(layer, media: [media], targetPage: targetPage)
        }
    }
    func dropFile(_ url: URL, targetPage: UUID, document: UUID, position: CGPoint) {
        guard player == nil, documentID == document, project.locate(targetPage) != nil else { return }
        if url.pathExtension.lowercased() == "stagegame" && canStructure { report { try importGame(from: url, targetPage: targetPage, allowRepair: true) } }
        else if let kind = ResourceKind(filename: url.lastPathComponent) { insertMedia(kind.layer, source:url, targetPage:targetPage,position:position) }
        else { issue = L("可拖入图片、音频、视频或独立游戏文件。", "Drop an image, audio file, video, or standalone game here.") }
    }
    func replaceMedia(_ layer: StageLayer) {
        if layer.kind == .music { presentMusicReplacement(layer.id); return }
        guard !layer.locked, let url = chooseFile(layer.kind) else { return }
        report { try replaceFile(layer:layer.id,with:url,rebuild:false) }
    }
    func replaceFile(layer id: UUID, with url: URL, rebuild: Bool) throws {
        guard let index = page.layers.firstIndex(where: { $0.id == id && !$0.locked }) else { return }
        let layer = page.layers[index]
        let record = try assets.importFile(url, as: layer.kind)
        var updated = page.game
        if page.musicLayer?.id == id, let module = gameModule, let game = updated {
            updated = try module.replacingMusic(game, rebuild: rebuild)
        }
        updatePage(L("替换素材", "Replace Asset"), media: [record]) {
            $0.game = updated
            $0.layers[index].assetID = record.id
            $0.layers[index].name = record.name
            $0.layers[index].trimStart = 0
            $0.layers[index].crop = StageCrop()
            if layer.kind == .image { $0.layers[index].stretchImage = true }
        }
        if let game = updated, let module = gameModule, page.musicLayer?.id == id {
            do { try module.validation(game, duration: assets.duration(record.id)); showInfo(L("已替换伴奏，请校对谱面和首拍", "Track replaced. Check the score and first beat.")) }
            catch { issue = L("已替换伴奏，当前设置尚不能播放。\n", "Track replaced. The current settings prevent playback.\n") + error.localizedDescription }
        }
    }
    func assignGameAsset(slot: String, kind: LayerKind, pictureFor: GameResult? = nil, source: URL? = nil) {
        guard var game = page.game, let url = source ?? chooseFile(kind) else { return }
        report {
            let asset = try assets.importFile(url, as: kind)
            if let result = pictureFor {
                var policy = game.policy(for: result, independent: project.kind == .game); policy.pictureID = asset.id; policy.screen = .picture
                game.policies[result.rawValue] = policy
            } else if kind == .image { game.images[slot] = asset.id; game.hiddenSlots.remove(slot) }
            else { game.sounds[slot] = asset.id }
            updateGame(game, media: [asset])
        }
    }
    func openReplayScore(pageIndex: Int, bar: Int, player: Int) {
        guard self.player == nil, project.pages.indices.contains(pageIndex) else { return }
        let target = project.pages[pageIndex]
        if activeSheet == .postShowSummary {
            studioUI.schedule(for: self) { [weak self] in
                guard let self, let index = self.project.pages.firstIndex(where: { $0.id == target.id }) else { return }
                self.openReplayScore(pageIndex: index, bar: bar, player: player)
            }
            activeSheet = nil
            return
        }
        guard canOpenEditorTool, target.game?.typeID == ClapGameModule.typeID else { return }
        selectPage(target.id)
        openGameTool(0)
        let destination = tabs?.activeTool?.editor ?? self
        guard destination.pageID == target.id, destination.activeSheet == .gameEditor else { return }
        destination.scoreReviewTarget = ScoreReviewTarget(player: player, bar: bar)
    }

    func gameEditor() throws -> AnyView {
        guard let game = toolTab?.source.game ?? page.game else { throw StudioError.invalid(L("此页没有游戏。", "This slide has no game.")) }
        let module = try GameRegistry.standard.require(game.typeID)
        var context = GameEditorContext(music: page.musicLayer?.assetID.flatMap(assets.url), tool: scoreTool,
                                        localInputOffsetMS:localInputOffsetMS, apply: { [weak self] edited in
            guard let self else { return }
            if let tab = self.toolTab {
                guard self.toolIsActive else { return }
                tab.gameToApply = edited
                return
            }
            self.updateGame(edited)
            do { try module.validation(edited, duration: self.assets.musicDuration(on: self.page)); self.showInfo(L("已更新玩法", "Game settings updated")) }
            catch { self.issue = L("设置已保存到草稿，请在演出前修正。\n", "Settings saved as a draft. Fix these issues before presenting.\n") + error.localizedDescription }
        }, tryExcerpt: { [weak self] latest in self?.tryGameDraft(latest) })
        context.scoreReviewTarget = scoreReviewTarget
        context.musicTitle = project.assets.first(where: { $0.id == page.musicLayer?.assetID })?.name
        if module.requiresMusic, page.musicLayer?.locked != true {
            context.changeMusic = { [weak self] in
                if let tab = self?.toolTab { tab.changeMusic = true }
                else { self?.requestScoreMusicChange() }
            }
        }
        if let tab = toolTab {
            context.isActive = toolIsActive && player == nil
            context.submissionID = tab.id
            context.onDirtyChange = { [weak tab] in tab?.markDirty($0) }
            context.onClose = { [weak tab] in tab?.closeScore() }
            context.onRecoveryChange = { [weak tab] config, player, text, nextText in
                tab?.checkpointScore(config, player: player, text: text, nextText: nextText)
            }
        }
        return try module.editor(for: game, context: context)
    }
    func simulateBurst(_ name: String) {
        guard page.game != nil, player == nil, !name.isEmpty else { return }
        stopSimulation()
        let offsets: [Double] = [0, 0.35, 0.70]
        var items: [DispatchWorkItem] = []
        for delay in offsets {
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.player == nil else { return }
                self.simulate(name, clearBurst: false)
            }
            items.append(item)
            if delay == 0 { item.perform() }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item) }
        }
        simulationBurstItems = items
    }
    func simulate(_ name: String) { simulate(name, clearBurst: true) }
    private func simulate(_ name: String, clearBurst: Bool) {
        guard let game = page.game, let module = gameModule, player == nil else { return }
        if clearBurst { stopSimulation() }
        else {
            simulationTimer?.invalidate(); simulationTimer = nil
            effectMonitor?.stop(); effectMonitor = nil
        }
        if !silent, let sound = game.sounds[name].flatMap(assets.url) {
            report {
                let deck = MediaDeck(preferredOutputUID: preferredAudioUID)
                try deck.prepare(cues: [], eventSounds: [name: sound])
                deck.playEvent(name, volume: game.effectVolume); effectMonitor = deck
            }
        } else if !silent, name == module.pressSound {
            let deck = MediaDeck(preferredOutputUID: preferredAudioUID)
            report {
                try deck.prepare(cues: [])
                deck.playClap(volume: game.effectVolume); effectMonitor = deck
                if let error = deck.lastError { throw StudioError.invalid(error) }
            }
        }
        let design = game.resolvedVisuals(module)
        let length = (design.actions.filter { $0.enabled && $0.event == name }.map {
            module.triggerLead($0, in: design, player: gamePlayer) + $0.delay + $0.duration
        }.max() ?? 0) + 0.4
        let started = ProcessInfo.processInfo.systemUptime
        simulatedEvent = name
        let timer = Timer(timeInterval: 1 / 45.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.simulationTime = ProcessInfo.processInfo.systemUptime - started
            if self.simulationTime > max(1.45, game.flight.duration + 0.45, length) {
                self.simulationTimer?.invalidate(); self.simulationTimer = nil
                if self.simulatedEvent != nil { self.simulationTime = 0; self.simulatedEvent = nil }
                self.effectMonitor?.stop(); self.effectMonitor = nil
            }
        }
        RunLoop.main.add(timer, forMode: .common); simulationTimer = timer
    }
    func stopSimulation() {
        for item in simulationBurstItems { item.cancel() }
        simulationBurstItems.removeAll()
        simulationTimer?.invalidate(); simulationTimer = nil
        if simulatedEvent != nil { simulationTime = 0; simulatedEvent = nil }
        effectMonitor?.stop(); effectMonitor = nil
    }
    var tryingScore: Bool { activeSheet == .gameEditor && player?.mode == .local }
    /// 听写面板的草稿只覆盖本次运行快照。退出以后，由原面板决定是否应用。
    func tryGameDraft(_ game: GameDocument) {
        guard player == nil, activeSheet == .gameEditor, game.typeID == page.game?.typeID,
              let location = project.locate(pageID) else { return }
        var draft = project
        draft[location].game = game
        startPlayback(.local, snapshot:draft)
    }
    func startRehearsal() { startPlayback(.show, asRehearsal: true) }
    func startPlayback(_ mode: ShowMode, fromFirst: Bool = false, asRehearsal: Bool = false, snapshot: StageProject? = nil) {
        guard welcome == nil, player == nil, toolIsActive else { return }
        if let tabs, tabs.focused !== self { return }
        if toolTab != nil && mode != .local { return }
        timelineAudition.stop()
        if !fromFirst && showPageBrowser {
            guard let target = currentCommandPage else { return }
            selectPage(target.id)
        }
        stopSimulation()
        finishDirectEditing()
        NSApp.keyWindow?.makeFirstResponder(nil)
        if mode == .show && !asRehearsal {
            refreshPreflight()
            guard preflight.errors.isEmpty else { activeSheet = .check; return }
            if silent { silentShowStart = fromFirst; return }
        }
        report {
            let id = fromFirst ? project.pages[0].id : pageID
            let show = try ShowPlayer(project: snapshot ?? project, assets: assets, start: id, mode: mode, silent: silent,
                                      time: mode == .page && page.game == nil ? playhead : 0,
                                      localInputOffsetMS: localInputOffsetMS,
                                      preferredAudioUID: preferredAudioUID)
            show.onEndShow = { [weak self] in self?.endPlayback() }
            rehearsal = asRehearsal
            player = show
            if mode == .show {
                show.record("放映模式", asRehearsal ? "排练" : "演出")
                if let profile = AudioDeviceProfile.resolve(preferredUID: preferredAudioUID) {
                    show.record("系统音频输出", profile.name + "  " + profile.formatDescription)
                }
                show.record("本机另外补偿", String(format: "%.1f ms", show.localInputOffsetMS))
                logInputRoute()
            }
            sessionBegan?(show)
        }
    }
    func resolveSilentShow(fromFirst: Bool, withAudio: Bool) {
        silentShowStart = nil
        guard player == nil else { return }
        silent = !withAudio
        startPlayback(.show, fromFirst: fromFirst, asRehearsal: !withAudio)
    }
    func endPlayback() {
        guard let player else { return }
        confirmingShowExit = false
        consoleLocked = false
        silentInputCheck = false
        player.stop()
        if let report = player.log {
            lastPerformance = report
            ShowLogArchive.save(report)
            showInfo(L("放映结束，可在“演出”菜单导出本次记录", "Show ended. Export the log from the Show menu."))
        }
        self.player = nil; sessionEnded?(); rehearsal = false
    }
    /// 菜单、关闭窗口和控制台共用同一个出口。等待确认时不暂停、不撤回观众画面。
    func requestPlaybackExit() {
        guard let player, !consoleLocked else { return }
        if player.mode == .show && !rehearsal && (outputIsExternal || outputLocked) {
            confirmingShowExit = true
        } else if player.mode == .show && !outputIsExternal && outputIsFullscreen {
            toggleAudience?()
        } else { endPlayback() }
    }
    func refreshInputs() {
        guard let hub else { return }
        logInputRoute()
        if controllerNames != hub.deviceNames { controllerNames = hub.deviceNames }
        if controllerStatus != hub.status { controllerStatus = hub.status }
    }
    func restartControllers() {
        hub?.stop(); hub?.button = button; hub?.start()
        refreshInputs()
    }
    func handlePress(_ playerID: Int, time: Double) {
        if activeSheet == .gameEditor && player == nil {
            NotificationCenter.default.post(name: .init("StageStudioCalibrationPress"), object: time,
                                            userInfo: ["player": playerID])
        } else if silentInputCheck && player != nil {
            return
        } else { player?.press(player: playerID, hostTime: time) }
    }
}
