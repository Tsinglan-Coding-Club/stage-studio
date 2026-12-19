import Foundation

@MainActor func runV15LiveAndHardwareTests() throws {
    // LIVE-01: Soft vs hard blackout fade & consoleLocked reset on endPlayback
    do {
        let p1 = StagePage(name: "开场")
        let p2 = StagePage(name: "尾声")
        let project = StageProject(title: "现场测试", acts: [ShowAct(name: "第一幕", scenes: [StageScene(name: "场一", pages: [p1, p2])])])
        let assets = StudioAssets(store: try PackageStore())
        let now = 10.0
        let player = try ShowPlayer(project: project, assets: assets, start: p1.id, mode: .show,
                                    silent: true, automated: false, factory: { SilentTransport(clock: { now }) }, clock: { now })
        let editor = try EditorStore(project: project, assets: assets)
        editor.player = player
        editor.consoleLocked = true

        player.toggleBlackout(soft: true)
        try expect(player.blackout && abs(player.blackoutFadeDuration - 0.35) < 1e-6, "柔和遮幕开启且时长为 0.35s")
        try expect(abs(player.frame().blackoutFadeDuration - 0.35) < 1e-6, "渲染帧携带柔和遮幕时长")

        player.toggleBlackout(soft: false)
        try expect(!player.blackout && player.blackoutFadeDuration == 0, "硬切解除遮幕时长为 0s")

        player.toggleBlackout()
        try expect(player.blackout && player.blackoutFadeDuration == 0, "默认 toggleBlackout 瞬时硬切")

        editor.endPlayback()
        try expect(!editor.consoleLocked && !editor.silentInputCheck, "结束放映自动解除控制台锁定与静默试拍")
    }

    // LIVE-02: PresenterNoteMarkup parsing
    do {
        let raw = "! 注意暗场切换\n【开场】请确认 **演员 A** 就位 [CUE 04]"
        let lines = PresenterNoteMarkup.parse(raw)
        try expect(lines.count == 2, "备注解析为两行")
        try expect(lines[0].isAlert, "首行 ! 识别为警告行")
        try expect(lines[0].spans == [.text("注意暗场切换")], "警告前缀被去除")
        try expect(!lines[1].isAlert, "第二行为普通行")
        try expect(lines[1].spans.contains(.tag("开场")), "解析中文方括号标签")
        try expect(lines[1].spans.contains(.bold("演员 A")), "解析加粗强调")
        try expect(lines[1].spans.contains(.tag("CUE 04")), "解析 [CUE ...] 标签")
    }

    // LIVE-03: PreflightIssue.QuickFix & EditorStore.applyPreflightFix
    do {
        var page = StagePage(name: "过渡页")
        page.transition = .dissolve
        page.transitionDuration = 2.5
        page.advance = .time
        page.advanceAt = 1.0
        page.mixVolume = 0
        page.layers = [StageLayer(kind: .text, name: "标题")]

        let project = StageProject(title: "预检修复测试", acts: [ShowAct(name: "第一幕", scenes: [StageScene(name: "场一", pages: [StagePage(name: "封面"), page, StagePage(name: "末页")])])])
        let assets = StudioAssets(store: try PackageStore())
        let editor = try EditorStore(project: project, assets: assets)
        editor.hub = ControllerHub(defaults: nil)
        editor.silent = true

        var devices = DeviceSnapshot(topology: .init(displays: [1: "control", 2: "audience"], control: 1), audioName: "测试声卡", silent: true)
        devices.assignments.reconcile([])
        devices.assignments.players[0].keyboard = false

        let report = PreflightReport.inspect(project, assets: assets, devices: devices)
        try expect(report.issues.contains { $0.quickFix == .disableSilentRehearsal }, "无声排练附带关闭修复项")
        try expect(report.issues.contains {
            if case .shortenTransition(let id, let d) = $0.quickFix { return id == page.id && abs(d - 1.0) < 1e-6 }
            return false
        }, "转场长于定时翻页附带缩短修复项")

        editor.applyPreflightFix(.disableSilentRehearsal)
        try expect(!editor.silent, "QuickFix 关闭无声排练")

        editor.applyPreflightFix(.assignKeyboard(0))
        try expect(editor.hub?.allowsKeyboard(player: 0) == true, "QuickFix 为缺失玩家切换键盘输入")

        editor.applyPreflightFix(.shortenTransition(page.id, 1.0))
        try expect(abs((editor.project.locate(page.id).map { editor.project[$0].transitionDuration } ?? -1) - 1.0) < 1e-6, "QuickFix 缩短转场")

        editor.applyPreflightFix(.cutTransition(page.id))
        try expect(editor.project.locate(page.id).map { editor.project[$0].transition } == .cut, "QuickFix 改为直接切换")

        editor.applyPreflightFix(.restoreMixVolume(page.id))
        try expect(editor.project.locate(page.id).map { editor.project[$0].mixVolume } == 1.0, "QuickFix 恢复页面混音音量")

        // verify restoreMixVolume warning emitted when a media layer is present
        let wavURL = FileManager.default.temporaryDirectory.appendingPathComponent("v15-mix-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: wavURL) }
        try makeTestSilentWAV(at: wavURL, duration: 1.0)
        let wavAsset = try assets.importFile(wavURL, as: .music)
        var mediaPage = StagePage(name: "静音媒体页")
        mediaPage.mixVolume = 0
        var soundLayer = StageLayer(kind: .music, name: "背景音", assetID: wavAsset.id)
        soundLayer.hidden = false
        mediaPage.layers = [soundLayer]
        let mediaProject = StageProject(title: "混音测试", acts: [ShowAct(name: "一", scenes: [StageScene(name: "一", pages: [mediaPage])])], assets: [wavAsset])
        let mediaReport = PreflightReport.inspect(mediaProject, assets: assets, devices: devices)
        try expect(mediaReport.issues.contains { $0.quickFix == .restoreMixVolume(mediaPage.id) }, "零音量媒体页附带恢复修复项")

        // expandDenseStaff switches selection to target page without crashing
        let gameDoc = try ClapGameModule().makeDocument(template: "hotpot")
        var gamePage = StagePage(name: "游戏页")
        gamePage.game = gameDoc
        gamePage.layers = [StageLayer(kind: .game, name: "游戏")]
        let gameEditor = try EditorStore(project: StageProject(title: "谱面跳转", acts: [ShowAct(name: "一", scenes: [StageScene(name: "一", pages: [page, gamePage])])]), assets: assets)
        gameEditor.applyPreflightFix(.expandDenseStaff(gamePage.id))
        try expect(gameEditor.state.pageID == gamePage.id, "expandDenseStaff 切换到目标游戏页")
        gameEditor.activeSheet = nil
    }

    // LIVE-04: AudioDeviceProfile 4-arg init compatibility & explicit output selection
    do {
        let p = AudioDeviceProfile(name: "外置声卡", uid: "usb-123", sampleRate: 48000, bufferFrames: 128)
        try expect(p.deviceID == nil && p.id == "usb-123", "四参数初始化保持向后兼容")
        let missingUID = "non-existent-uid-\(UUID().uuidString)"
        try expect(AudioDeviceProfile.resolve(preferredUID: missingUID) == nil,
                   "不存在的首选声卡不可静默切换至默认输出")
        try expect(AudioDeviceProfile.resolve(preferredUID: nil) == AudioDeviceProfile.read(),
                   "明确选择跟随系统时使用默认输出")
        let deck = MediaDeck(preferredOutputUID: missingUID)
        deck.masterVolume = 0
        var blocked = false
        do { try deck.preloadClap() } catch { blocked = true }
        try expect(blocked && deck.lastError != nil && !deck.isPlaying,
                   "媒体引擎拒绝在首选声卡缺失时启动并保留恢复提示")
    }

    // HW-01: ButtonGate.updateDetailed & ControllerHub keyboard telemetry
    do {
        var gate = ButtonGate(releaseSeconds: 0.040)
        try expect(gate.updateDetailed(key: 1, down: true, time: 1.0) == .accepted, "首次按下通过")
        try expect(gate.updateDetailed(key: 1, down: true, time: 1.05) == .rejectedRepeat, "长按重复被拒绝")
        guard case .released(let holdMS) = gate.updateDetailed(key: 1, down: false, time: 1.12),
              let hold = holdMS, abs(hold - 120.0) < 1e-3 else {
            throw StudioError.invalid("松开事件未返回正确按压时长")
        }
        guard case .rejectedDebounce(let gapMS) = gate.updateDetailed(key: 1, down: true, time: 1.14),
              abs(gapMS - 20.0) < 1e-3 else {
            throw StudioError.invalid("去抖拦截未返回正确间隔毫秒")
        }
        try expect(!gate.update(key: 1, down: true, time: 1.15), "原有 update 布尔语义保持一致")
        _ = gate.updateDetailed(key: 1, down: false, time: 2.0)
        try expect(gate.update(key: 1, down: true, time: 2.05), "超过去抖窗口后正常触发")

        let hub = ControllerHub(defaults: nil)
        hub.recordKeyboard(player: 0, down: true, time: 10.0)
        try expect(hub.playerHeld[0] && hub.lastPressTime[0] == 10.0, "键盘按下更新保持灯与时间戳")
        hub.recordKeyboard(player: 0, down: false, time: 10.085)
        try expect(!hub.playerHeld[0], "键盘松开清除保持灯")
        try expect(abs((hub.lastHoldMS[0] ?? 0) - 85.0) < 1e-3, "记录键盘按压持续毫秒")
        try expect(hub.contactHistory.count == 2, "接触历史记录按下与松开采样")
        hub.resetTelemetry()
        try expect(hub.contactHistory.isEmpty && hub.debouncedCount == [0, 0, 0], "清空遥测重置采样与计数")
    }

    // HW-02: HardwareLatencyEstimator & VenueProfileStore
    do {
        // 14 samples near +38ms plus 2 extreme outliers (+210ms, -180ms)
        let samples: [Double] = [36, 39, 37, 40, 38, 35, 41, 38, 210, 37, 39, -180, 38, 40, 36, 39]
        guard let est = HardwareLatencyEstimator.estimate(offsetsMS: samples) else {
            throw StudioError.invalid("延迟估算器返回 nil")
        }
        try expect(est.droppedCount == 2, "MAD 稳健估算应剔除 2 个离群点")
        try expect(abs(est.medianMS - 38.0) < 2.0, "中位数补偿接近 38ms")
        try expect(est.jitterMS < 5.0, "剔除离群点后抖动估计保持稳定")
        try expect(HardwareLatencyEstimator.estimate(offsetsMS: [10, 20, 30]) == nil, "少于 4 个样本拒绝估算")

        let suiteName = "StageStudio.Tests.Venue.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let profile = VenueAudioProfile(name: "小剧场主台", audioDeviceUID: "uid-hall",
                                        audioDeviceName: "Focusrite", localOffsetMS: 42.5,
                                        stretch: true, releaseDebounceMS: 55)
        let afterSave = VenueProfileStore.upsert(profile, defaults: defaults)
        try expect(afterSave.count == 1 && afterSave[0].name == "小剧场主台", "场地配置保存成功")
        let loaded = VenueProfileStore.load(defaults: defaults)
        try expect(loaded.first?.localOffsetMS == 42.5 && loaded.first?.releaseDebounceMS == 55, "场地配置往返一致")
        let afterDelete = VenueProfileStore.delete(id: profile.id, defaults: defaults)
        try expect(afterDelete.isEmpty, "场地配置删除成功")
    }

    // DATA-01: StudioProduct.Folder.logs, ShowLogArchive & PostShowAnalytics
    do {
        try expect(StudioProduct.Folder.logs.rawValue == "放映记录", "logs 文件夹名称正确")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("stage-log-archive-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let project = StageProject(title: "复盘测试", acts: [ShowAct(name: "一", scenes: [StageScene(name: "一", pages: [StagePage(name: "曲目一")])])])
        for i in 0..<33 {
            let log = PerformanceLog(project: project, silent: i % 2 == 0, start: 0)
            log.record("游戏事件", detail: "A  拍掌命中  +35.0 ms", at: 1.0, page: 0, time: 2.0)
            log.finish(at: 2.0, page: 0, time: 3.0)
            ShowLogArchive.save(log, in: dir, limit: 30)
        }
        let history = ShowLogArchive.loadHistory(in: dir)
        try expect(history.count == 30, "归档自动滚动保留最新 30 条记录")
        try expect(history.first?.judgments.count == 1, "归档保留解析后的节奏判定样本")

        // Systematic late bias
        let biasLog = PerformanceLog(project: project, silent: false, start: 0)
        for i in 0..<12 {
            biasLog.recordJudgment(player: i % 3, kind: "hit", errorMS: 36.0 + Double(i % 3), bar: i + 1, at: Double(i), page: 0, time: Double(i))
        }
        let biasSummary = PostShowAnalytics.analyze(biasLog)
        try expect(biasSummary.diagnosis.severity == .caution, "整体偏晚应触发警示诊断")
        try expect((biasSummary.diagnosis.suggestedOffsetDeltaMS ?? 0) > 30, "整体偏晚给出补偿调整建议")

        // Progressive late drift
        let driftLog = PerformanceLog(project: project, silent: false, start: 0)
        for i in 0..<14 {
            let err: Double = i < 7 ? -5.0 : 32.0
            driftLog.recordJudgment(player: 0, kind: "hit", errorMS: err, bar: i + 1, at: Double(i), page: 0, time: Double(i))
        }
        let driftSummary = PostShowAnalytics.analyze(driftLog)
        try expect(driftSummary.diagnosis.title.contains("漂移") || driftSummary.diagnosis.title.contains("偏晚"), "前后半段差距应诊断为漂移")

        // High jitter (symmetric halves so drift check does not trigger first)
        let jitterLog = PerformanceLog(project: project, silent: false, start: 0)
        let errs: [Double] = [-55, 55, -50, 50, -60, 60, -55, 55, -50, 50, -60, 60]
        for (i, e) in errs.enumerated() {
            jitterLog.recordJudgment(player: 1, kind: "hit", errorMS: e, bar: i + 1, at: Double(i), page: 0, time: Double(i))
        }
        let jitterSummary = PostShowAnalytics.analyze(jitterLog)
        try expect(jitterSummary.diagnosis.severity == .caution && (jitterSummary.jitterMS ?? 0) >= 32, "高离散度应诊断为抖动偏高")
        try expect(jitterSummary.diagnosis.title.contains("离散度") || jitterSummary.diagnosis.title.contains("Jitter"), "标题识别为高离散度诊断")
    }
}

private func makeTestSilentWAV(at url: URL, duration: Double, sampleRate: Int = 44100) throws {
    let frames = max(1, Int(duration * Double(sampleRate)))
    let dataSize = frames * 2
    var bytes = Data()
    func appendASCII(_ s: String) { bytes.append(contentsOf: s.utf8) }
    func appendU32(_ v: UInt32) { var le = v.littleEndian; withUnsafeBytes(of: &le) { bytes.append(contentsOf: $0) } }
    func appendU16(_ v: UInt16) { var le = v.littleEndian; withUnsafeBytes(of: &le) { bytes.append(contentsOf: $0) } }
    appendASCII("RIFF"); appendU32(UInt32(36 + dataSize)); appendASCII("WAVE")
    appendASCII("fmt "); appendU32(16); appendU16(1); appendU16(1)
    appendU32(UInt32(sampleRate)); appendU32(UInt32(sampleRate * 2)); appendU16(2); appendU16(16)
    appendASCII("data"); appendU32(UInt32(dataSize))
    bytes.append(Data(count: dataSize))
    try bytes.write(to: url, options: .atomic)
}
