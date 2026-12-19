import Foundation
import AppKit

/// 可选真实时钟软件联排：应用总线始终为零，不改变系统音量或打开观众窗口。
@MainActor enum SparksDressCheck {
    static func run(folder: URL, english: Bool) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let editor = try EditorStore.blank()
        try editor.newSparksShow(english: english)
        let original = editor.project
        let url = folder.appendingPathComponent("星火联排-\(UUID().uuidString).stageshow")
        defer { try? fm.removeItem(at: url) }
        try editor.save(to: url)
        try editor.open(url)
        try expect(editor.project == original && original.pages.count == 5, "星火示例保存重开")
        guard let game = editor.project.pages[3].game else { throw StudioError.invalid("缺少游戏") }
        let config = try game.settings.read(RhythmConfig.self)
        let engine = try RhythmEngine(config: config, duration: 101)
        let map = engine.tempoMap
        engine.press(player: 0, at: map.firstBeat)
        var events = [(time: Double, player: Int)]()
        for (player, lane) in engine.snapshot.players.enumerated() {
            for note in lane.targets where note.requiresAttack { events.append((note.time, player)) }
        }
        events.sort { $0.time == $1.time ? $0.player < $1.player : $0.time < $1.time }
        let show = try ShowPlayer(project: editor.project, assets: editor.assets, start: original.pages[0].id,
                                  mode: .show, initialVolume: 0, automated: true)
        defer { show.stop() }
        let surface = AudienceSurface(frame: NSRect(x: 0, y: 0, width: 640, height: 200))
        let monitor = show.outputMeter
        monitor.attach(surface)
        defer { monitor.detach() }
        var lastKind: ProgramKind?
        var submitted = 0, lastSurface = -Double.infinity
        show.onFrame = { frame in
            let now = ProcessInfo.processInfo.systemUptime
            if lastKind != frame.program?.kind || now - lastSurface >= 1.0 / 30.0 - 0.002 {
                lastKind = frame.program?.kind
                lastSurface = now
                surface.present(frame, stretch: false)
                submitted += 1
            }
        }
        surface.present(show.frame(), stretch: false)
        let manual = original.pages[0].layers.first { $0.animationTrigger?.kind == .manual }!.id
        let triggered = original.pages[1].layers.first { $0.animationTrigger?.kind == .stageCue }!.id
        let bells = original.pages[1].layers.filter { $0.kind == .sound }
        try expect(bells.count == 2 && (bells[0].mix?.pan ?? 0) < 0 && (bells[1].mix?.pan ?? 0) > 0, "双星铃左右声像配置")
        var visits = [Int](), sent = 0
        var started = false, manualDone = false, continued = false, cueSeen = false
        var bellLeft = false, bellRight = false, beatSeen = false, promptSeen = false
        var blackoutSeen = false, backupSeen = false, successSeen = false
        var blackStarted = false, backupStarted = false, returned = false
        var openingPosition = 0.0
        let start = ProcessInfo.processInfo.systemUptime
        show.record("验证模式", "真实时钟，应用总线为零，脚本输入，640×200 离屏观众画面")
        while ProcessInfo.processInfo.systemUptime - start < 150 {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002))
            if let warning = show.warmupWarning { throw StudioError.invalid(warning) }
            if let error = show.error { throw StudioError.invalid(error) }
            try expect(show.volume == 0 && show.mixerChannels.allSatisfy { $0.gain == 0 } && (show.musicStatus?.gain ?? 0) == 0,
                       "联排应用总线及各通道保持静音")
            if visits.last != show.index { visits.append(show.index); print("星火联排 · 第 \(show.index + 1) 页 · \(show.page.name)"); fflush(stdout) }
            if show.index == 0 {
                if show.time >= 2.5 && !manualDone && show.canAdvanceAnimation {
                    try expect(show.currentSlideFrame().page.layers.first { $0.id == manual }?.hidden == true, "N 前问句隐藏")
                    show.advanceAnimation()
                    try expect(show.currentSlideFrame().page.layers.first { $0.id == manual }?.hidden == false, "N 显示问句")
                    manualDone = true
                }
                if show.time >= 8 && manualDone { openingPosition = show.musicTime ?? 0; show.next() }
            } else if show.index == 1 {
                if show.time > 0.3, let position = show.musicTime, openingPosition > 0 {
                    continued = continued || (position >= openingPosition - 0.3 && position < openingPosition + show.time + 1.5)
                }
                for channel in show.mixerChannels where channel.active {
                    if channel.id == bells[0].id && channel.mix.pan < 0 { bellLeft = true }
                    if channel.id == bells[1].id && channel.mix.pan > 0 { bellRight = true }
                }
                let frame = show.currentSlideFrame()
                if show.time >= 3.3 && show.time < 6 {
                    cueSeen = cueSeen || (frame.page.subtitleTrack?.active(at: show.time).count == 1 &&
                        frame.page.stageCueStatus(at: show.time).current?.kind == .cast &&
                        frame.page.layers.contains { $0.id == triggered && !$0.hidden })
                }
                if show.time >= 9.4 { show.next() }
            } else if show.index == 2 {
                let frame = show.currentSlideFrame()
                beatSeen = beatSeen || (frame.page.layers.first { $0.magicKey == "brass" }?.beatRenderScale ?? 1) > 1.01
                if show.time >= 2.4, let prompt = show.page.layers.first(where: { $0.animationTrigger?.kind == .music }) {
                    promptSeen = promptSeen || frame.page.layers.contains { $0.id == prompt.id && !$0.hidden }
                }
                if show.time >= 3.5 { show.next() }
            } else if show.index == 3 {
                if !blackStarted && show.time >= 5 {
                    show.toggleBlackout()
                    blackStarted = true
                } else if blackStarted && !blackoutSeen && show.time >= 6.5 {
                    try expect(show.frame().blackout && !show.currentSlideFrame().blackout && monitor.stamp?.kind == .blackout,
                               "遮幕与当前页并列，离屏监看收到黑场")
                    try expect(surface.testCoverVisible && monitor.image == nil && show.currentSlideFrame().drawGame != nil,
                               "遮幕持续覆盖窗口，当前页仍可读取实时游戏画面")
                    show.toggleBlackout(); blackoutSeen = true
                } else if blackoutSeen && !backupStarted && show.time >= 7.5 {
                    try expect(monitor.stamp?.kind == .slide && monitor.image != nil && !surface.testCoverVisible,
                               "遮幕后等待恢复帧真实提交")
                    show.toggleBackup(); backupStarted = true
                } else if backupStarted && !backupSeen && show.time >= 9 {
                    try expect(show.programKind() == .backup && show.currentSlideFrame().page.id == show.page.id &&
                               monitor.stamp?.kind == .backup && monitor.image != nil, "备用图已提交，当前页独立运行")
                    show.toggleBackup(); backupSeen = true
                } else if backupSeen && !returned && show.time >= 9.75 {
                    try expect(monitor.stamp?.kind == .slide && monitor.image != nil, "退出备用后重新提交当前页")
                    returned = true
                }
                if show.canReceive, let source = show.musicTime {
                    if !started && source >= map.firstBeat {
                        show.press(player: 0, hostTime: ProcessInfo.processInfo.systemUptime); started = true
                    }
                    if started {
                        let now = ProcessInfo.processInfo.systemUptime
                        while sent < events.count && events[sent].time <= source {
                            let event = events[sent]
                            show.press(player: event.player, hostTime: now - max(0, source - event.time)); sent += 1
                        }
                    }
                }
                if let outcome = show.flow.outcome {
                    try expect(outcome.result == .success, "脚本拍掌成功")
                    successSeen = true
                    show.next()
                }
            } else if show.index == 4 && show.time >= 2 { break }
        }
        show.stop()
        guard let log = show.log else { throw StudioError.invalid("缺少放映记录") }
        let csv = folder.appendingPathComponent(english ? "Sparks-dress.csv" : "星火联排.csv")
        try log.csv().write(to: csv, options: .atomic)
        let hits = log.rows.filter { $0.category == "游戏事件" && $0.note.contains("拍掌命中") }.count
        let misses = log.rows.filter { $0.category == "游戏事件" && $0.note.contains("漏拍") }.count
        print("星火联排 · 页序 \(visits.map { String($0 + 1) }.joined(separator: "→")) · 拍掌 \(sent) · 命中 \(hits) · 漏拍 \(misses) · 送入观众视图 \(submitted) 次 · 实际上传 \(monitor.uploads) 次 · 上传失败 \(monitor.failedUploads) 次 · \(log.intervals.summary)")
        print("操作记录已写入 \(csv.lastPathComponent)"); fflush(stdout)
        try expect(visits == [0, 1, 2, 3, 4] && manualDone && continued && cueSeen && beatSeen && promptSeen,
                   "五页、手动动画、续播、提示字幕与节拍动画")
        try expect(bellLeft && bellRight, "左右星铃在各自时刻进入通道")
        try expect(monitor.uploads > 100 && monitor.failedUploads == 0 && monitor.size == CGSize(width: 640, height: 200),
                   "离屏观众纹理实际持续提交")
        try expect(blackoutSeen && backupSeen && returned && successSeen && sent == events.count && hits == sent && misses == 0,
                   "遮幕、备用、脚本拍掌与成功结算")
        try expect(log.accepted == sent + 1 && log.rejected == 0 && log.skipped == 0, "输入与日志对账")
    }
}
