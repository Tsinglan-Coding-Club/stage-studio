import AppKit
import AVFoundation

struct PreflightIssue: Hashable {
    enum Target: Hashable { case page, settlement, devices, resources }
    enum QuickFix: Hashable {
        case disableSilentRehearsal
        case assignKeyboard(Int)
        case shortenTransition(UUID, Double)
        case cutTransition(UUID)
        case expandDenseStaff(UUID)
        case restoreMixVolume(UUID)
    }
    let pageID: UUID?
    let message: String
    var blocking = false
    var target = Target.page
    var quickFix: QuickFix? = nil
}

/// 全剧只构建一次每页的播放计划。设备变化时只更新读数，不重新读取全部素材。
struct PreflightReport {
    private(set) var documentIssues: [PreflightIssue] = []
    private(set) var locations: [UUID: String] = [:]
    private(set) var inputs: [UUID: Int] = [:]
    private var inputOrder: [UUID] = []
    private(set) var devices = DeviceSnapshot()
    private(set) var mediaCount = 0
    private(set) var checked = false
    var errors: [PreflightIssue] { issues.filter(\.blocking) }
    var issues: [PreflightIssue] { documentIssues + deviceIssues(devices) }

    func deviceIssues(_ snapshot: DeviceSnapshot) -> [PreflightIssue] {
        guard checked else { return [] }
        var result: [PreflightIssue] = []
        func warning(_ message: String, page: UUID? = nil, quickFix: PreflightIssue.QuickFix? = nil) {
            result.append(.init(pageID: page, message: message, target: .devices, quickFix: quickFix))
        }
        if let text = snapshot.screenWarning { warning(text) }
        if snapshot.silent {
            warning(L("无声排练已开启，舞台音乐和音效将静音。", "Silent Rehearsal is on. Stage music and sound effects are muted."),
                    quickFix: .disableSilentRehearsal)
        }
        else if let warningText = snapshot.audioWarning {
            result.append(.init(pageID: nil, message: warningText, blocking: true, target: .devices))
        }
        else if snapshot.audioName == nil { warning(L("未能识别系统默认音频输出，请核对声音设置。", "Cannot identify the default audio output. Check Sound in System Settings.")) }
        if !inputs.isEmpty {
            if let player = snapshot.assignments.claiming {
                warning(L("玩家 \(DeviceSnapshot.playerName(player)) 正在认领，第一次按键只用于分配手柄。", "Player \(DeviceSnapshot.playerName(player)) is claiming a controller. The first press only assigns the controller."))
            }
            let keyboard = snapshot.keyboardPlayers(inputs.values.max() ?? 0)
            if !keyboard.isEmpty { warning(L("玩家 \(keyboard) 使用键盘，请在现场核对按键归属。", "Keyboard input for \(keyboard). Verify key assignments at the venue.")) }
            for page in inputOrder {
                let count = inputs[page] ?? 0
                let missing = snapshot.missingPlayers(count)
                if !missing.isEmpty {
                    let firstMissing = snapshot.assignments.players.indices.prefix(max(0, count)).first { i in
                        let slot = snapshot.assignments.players[i]
                        return !slot.keyboard && !snapshot.assignments.devices.contains { $0.id == slot.deviceID }
                    }
                    warning(L("玩家 \(missing) 没有可用输入，请认领手柄或改用键盘。", "No input available for \(missing). Claim a controller or use the keyboard."),
                            page: page, quickFix: firstMissing.map { .assignKeyboard($0) })
                }
            }
        }
        return result
    }

    static func inspect(_ model: EditorStore) -> Self {
        inspect(model.project, assets: model.assets, devices: DeviceSnapshot.read(model))
    }

    static func inspect(_ project: StageProject, assets: StudioAssets, devices: DeviceSnapshot) -> Self {
        var result = Self()
        result.checked = true
        result.devices = devices
        var number = 0
        var firstID: UUID?, lastID: UUID?
        var used = Set<UUID>()
        if let id = project.backupAssetID { used.insert(id) }
        for act in project.acts {
            for scene in act.scenes {
                for page in scene.pages {
                    number += 1
                    if number == 1 { firstID = page.id }
                    lastID = page.id
                    result.locations[page.id] = String(format: "%02d", number) + "    " + [act.name, scene.name, page.name].joined(separator: "  /  ")
                    used.formUnion(project.assetIDs(for: page))
                }
            }
        }
        result.mediaCount = used.count
        var seen = Set<PreflightIssue>()
        func append(_ issue: PreflightIssue) {
            if seen.insert(issue).inserted { result.documentIssues.append(issue) }
        }
        var media = PreflightMedia(assets: assets)
        if let id = project.backupAssetID, !media.available(id, as: .image) {
            append(.init(pageID: nil, message: L("备用图片无法读取，启用备用画面时将显示黑场。", "Cannot read the backup image. The screen will go black when backup is active."), target: .devices))
        }
        PlaybackPlan.inspect(in: project, assets: assets) { plan in
            let page = plan.page
            func fail(_ message: String) { append(.init(pageID: page.id, message: message, blocking: true)) }
            for layer in page.layers where !layer.hidden {
                if layer.kind == .visualizer, let vis = layer.visualizer, !vis.valid {
                    append(.init(pageID: page.id, message: L("可视化图层“\(layer.name)”设置无效。", "Visualizer layer “\(layer.name)” has invalid settings.")))
                }
                guard let id = layer.assetID else { continue }
                let kind: ResourceKind = layer.kind == .image ? .image : layer.kind == .video ? .video : .audio
                if !media.available(id, as: kind) {
                    fail(L("无法读取“\(layer.name)”的\(kind.rawValue)，请替换素材。",
                           "Cannot read the \(kind.englishName.lowercased()) for “\(layer.name)”. Replace the asset."))
                }
            }
            for warning in page.layers.compactMap({ $0.animationTriggerWarning(on: page, musicDuration: plan.musicDuration) }) {
                append(.init(pageID: page.id, message: warning))
            }
            for warning in page.difficultyWarnings(duration: assets.musicDuration(on: page)) {
                append(.init(pageID: page.id, message: warning))
            }
            if page.mixVolume == 0 && page.layers.contains(where: { $0.kind.isMedia && !$0.hidden }) {
                append(.init(pageID: page.id, message: L("本页混音总音量为零。", "Slide mix volume is zero."),
                             quickFix: .restoreMixVolume(page.id)))
            }
            if page.game == nil, let music = page.musicLayer, music.continueAcrossPages, let assetID = music.assetID {
                let allPages = project.pages
                let idx = allPages.firstIndex(where: { $0.id == page.id }) ?? 0
                let prev = idx > 0 ? allPages[idx - 1] : nil
                if prev == nil || prev?.game != nil || prev?.musicLayer?.assetID != assetID {
                    append(.init(pageID: page.id, message: L(
                        "已开启跨页音乐续播，但上一页没有同源音乐轨。",
                        "Music continuation is enabled, but the previous slide has no matching music track.")))
                }
            }
            // 从头顺序放映时，首张没有供 ShowPlayer 冻结的上一帧，末张也不会自动翻到下一页。
            let transition = page.id == firstID || page.transition == .cut ? 0 : page.transitionDuration
            guard let game = page.game, let module = plan.gameModule else {
                if page.id != lastID, page.advance == .time, page.advanceAt < transition {
                    let targetDuration = max(0, floor(page.advanceAt * 100) / 100)
                    append(.init(pageID: page.id, message: L(
                        "定时翻页早于入场转场结束。请延后翻页或缩短转场。",
                        "This slide advances before its transition ends. Delay the advance or shorten the transition."),
                        quickFix: .shortenTransition(page.id, targetDuration)))
                }
                return
            }
            for (event, id) in game.sounds.sorted(by: { $0.key < $1.key }) where !media.available(id, as: .audio) {
                let name = module.events.first { $0.id == event }?.name ?? event
                fail(L("“\(name)”的事件音效无法读取。", "Cannot read the sound effect for “\(name)”."))
            }
            let frames = (game.visuals?.objects ?? []).flatMap(\.frames)
            if game.allImageIDs.union(frames).contains(where: { !media.available($0, as: .image) }) {
                fail(L("游戏图片或动画帧无法读取，请核对素材。", "Cannot read a game image or animation frame. Check the media."))
            }
            for (key, policy) in game.policies.sorted(by: { $0.key < $1.key }) {
                let name = GameResult(rawValue: key)?.title ?? key
                if policy.screen == .picture, let id = policy.pictureID, !media.available(id, as: .image) { fail(L("\(name)备用图片无法读取。", "Cannot read the backup image for “\(name)”.")) }
                if let id = policy.musicID, !media.available(id, as: .audio) { fail(L("\(name)结算音乐无法读取。", "Cannot read the outcome music for “\(name)”.")) }
                if let id = policy.resultSoundID, !media.available(id, as: .audio) { fail(L("\(name)结果音效无法读取。", "Cannot read the outcome sound effect for “\(name)”.")) }
            }
            do {
                // 隐藏游戏图层已有独立提醒。转场只影响可见画面，不暂停输入、计时或伴奏。
                let entry = page.layers.contains { $0.kind == .game && !$0.hidden } ? transition : 0
                if let checker = module as? PreflightGame {
                    let review = try checker.review(game, pageID: page.id, transition: entry)
                    result.inputs[page.id] = review.players
                    for item in review.notes { append(.init(pageID: page.id, message: item.message, quickFix: item.quickFix)) }
                } else {
                    let run = try module.run(game, context: assets.gameContext(page), local: false)
                    result.inputs[page.id] = run.runtime.playerCount
                    if entry > 0, !module.requiresMusic, run.runtime.playerCount > 0 {
                        append(.init(pageID: page.id, message: L(
                            "这个游戏进页即可响应输入，入场转场可能遮住首次反馈。需要立即互动时请使用直接切换。",
                            "This game accepts input immediately. The transition may hide the first response. Use Cut for immediate interaction."),
                            quickFix: .cutTransition(page.id)))
                    }
                }
                result.inputOrder.append(page.id)
            } catch { fail(error.localizedDescription) }
        } report: { page, message, kind in
            append(.init(pageID: page?.id, message: message, blocking: kind == .error,
                         target: page == nil ? .resources : kind == .branch ? .settlement : .page))
        }
        result.documentIssues.sort { $0.blocking && !$1.blocking }
        return result
    }
}

private protocol PreflightGame {
    func review(_ game: GameDocument, pageID: UUID, transition: Double) throws -> (players: Int, notes: [(message: String, quickFix: PreflightIssue.QuickFix?)])
}

extension ClapGameModule: PreflightGame {
    fileprivate func review(_ game: GameDocument, pageID: UUID, transition: Double) throws -> (players: Int, notes: [(message: String, quickFix: PreflightIssue.QuickFix?)]) {
        let config = try game.settings.read(RhythmConfig.self)
        var notes: [(message: String, quickFix: PreflightIssue.QuickFix?)] = StaffDensity.inspect(config).map {
            ($0.message, .expandDenseStaff(pageID))
        }
        let timeout = game.policy(for: .unstarted).startupTimeout
        if transition > 0, let warning = entryWarning(config, pageID: pageID, transition: transition, timeout: timeout) {
            notes.append(warning)
        }
        return (config.playerCount, notes)
    }

    private func entryWarning(_ config: RhythmConfig, pageID: UUID, transition: Double, timeout: Double) -> (message: String, quickFix: PreflightIssue.QuickFix?)? {
        if timeout > 0, timeout < transition {
            let target = max(0, floor((timeout - 0.05) * 100) / 100)
            return (L("入场转场结束前就可能触发未开局超时。请缩短转场或延长开局等待时间。",
                      "The start timeout may expire before the transition ends. Shorten the transition or allow more time to start."),
                    .shortenTransition(pageID, target))
        }
        // 与 RhythmEngine.start 的归属规则一致。按最早可接受输入估算，不生成整轮目标。
        guard let map = try? RhythmTempoMap(bpm: config.bpm, firstBeat: config.firstBeat + config.offsetMS / 1000,
                                           points: config.tempoPoints) else { return nil }
        let offset = config.inputOffsetMS / 1000
        let firstInput = max(0, map.firstBeat - config.windowMS / 1000 + offset)
        guard firstInput < transition else { return nil }
        let meter = Double(config.beatsPerBar)
        let beat = max(0, map.beat(atTime: firstInput - offset))
        // 每小节最后一拍归入下一小节，包括单拍小节。
        let assigned = floor((beat + 1 + 1e-8) / meter)
        let preparation = map.time(atBeat: (assigned + 1) * meter)
        guard transition > preparation + 1e-8 else { return nil }
        let firstJoin = config.simultaneousStart || config.players.count < config.playerCount
            ? 1 : config.players.prefix(config.playerCount).map(\.joinBar).min() ?? 1
        let playing = map.time(atBeat: (assigned + 1 + Double(firstJoin)) * meter)
        // 时长输入框显示到百分之一秒，向下取整以免建议值仍然遮住预备拍。
        let limitValue = max(0, floor((preparation + 1e-8) * 100) / 100)
        let limit = String(format: "%.2f", limitValue)
        if transition > playing + 1e-8 {
            return (L("最早开局时，入场转场可能遮住预备和正式演奏。请将转场缩短至 \(limit) 秒以内。",
                      "The transition may hide the count-in and the start of play. Shorten it to \(limit) s or less."),
                    .shortenTransition(pageID, limitValue))
        }
        return (L("最早开局时，入场转场可能遮住预备拍。请将转场缩短至 \(limit) 秒以内。",
                  "The transition may hide the count-in. Shorten it to \(limit) s or less."),
                .shortenTransition(pageID, limitValue))
    }
}

/// 工作池里的 URL 和缩略图都可能已缓存。另查文件是否仍存在，并按实际用途检查解码入口。
private struct PreflightMedia {
    let assets: StudioAssets
    var cache: [ResourceKind: [UUID: Bool]] = [:]
    mutating func available(_ id: UUID, as kind: ResourceKind) -> Bool {
        if let checked = cache[kind]?[id] { return checked }
        let value = probe(id, as: kind)
        cache[kind, default: [:]][id] = value
        return value
    }
    private func probe(_ id: UUID, as kind: ResourceKind) -> Bool {
        guard let url = assets.url(id), FileManager.default.isReadableFile(atPath: url.path),
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else { return false }
        switch kind {
        case .image: return assets.image(id) != nil
        case .video: return assets.poster(id) != nil
        case .audio:
            // 与 MediaDeck 的预载上限一致，仅试读起始帧，不在编辑器内重复整曲解码。
            guard let file = try? AVAudioFile(forReading: url), file.length > 0, file.length <= 40_000_000,
                  file.length * Int64(file.processingFormat.channelCount) * 4 <= 512 * 1024 * 1024,
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024) else { return false }
            do { try file.read(into: buffer, frameCount: 1024); return buffer.frameLength > 0 }
            catch { return false }
        }
    }
}
