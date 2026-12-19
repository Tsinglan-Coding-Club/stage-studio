import AppKit
import Foundation

/// 使用实际打包媒体和内置模板走演出，只有硬件输出和主机时钟被替换。
@MainActor func runProductionFlowTests() throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent("muxu-flow-" + UUID().uuidString)
    try fm.createDirectory(at:folder,withIntermediateDirectories:true)
    defer { try? fm.removeItem(at:folder) }
    let editor = try EditorStore.example()
    editor.silent = true
    let project = editor.project, pages = project.pages
    let scorePage = pages[3]
    guard let music = pages[0].musicLayer, let video = pages[1].layers.first(where: { $0.kind == .video }),
          let nextMusic = pages[1].musicLayer, let game = scorePage.game,
          let region = scorePage.layers.first(where: { $0.kind == .game }) else {
        throw StudioError.invalid("缺少开场音乐、视频、续播轨或互动页")
    }
    try expect(nextMusic.assetID == music.assetID && nextMusic.continueAcrossPages && nextMusic.trimStart == 8,
               "同曲跨页续播，后页保留独立入点")
    try expect(project.backupAssetID != nil && pages[1].advance == .musicPosition, "演出示例含备用图与自动标记")
    try expect(pages[1].layers.contains { $0.kind == .text && $0.entrance == .fade }, "月夜视频与独立字幕淡入")
    let showURL = folder.appendingPathComponent("完整演出.stageshow")
    let gameURL = folder.appendingPathComponent("独立模板.stagegame")
    try editor.save(to:showURL)
    let reread = try EditorStore.blank()
    try reread.open(showURL)
    try expect(reread.project == project && reread.project.assets.count >= 7, "整剧和预置媒体独立保存重开")
    let cache = StudioAssets(store:reread.assets.store)
    var hidden = pages[2]
    hidden.layers[0].hidden = true
    let near = [pages[2],pages[2]][...]
    try expect(cache.warmNearbyImages(near,byteLimit:1) == 0, "额外预热不超过静图体积预算")
    try expect(cache.warmNearbyImages(near,timeLimit:0) == 0, "起播时间预算耗尽时不开始新任务")
    try expect(cache.warmNearbyImages([hidden,hidden,hidden,hidden,pages[2]][...]) == 0,
               "提前预热跳过隐藏图片和范围外页面")
    try expect(cache.warmNearbyImages(near,timeLimit:5) == 1, "相邻页重复图片只解码一次")
    try expect(cache.warmNearbyImages(near,timeLimit:5) == 0, "后续切页复用已解码图像")
    let preview = cache.nextFrame(pages[2])
    try expect(preview.size.width == 960 && cache.nextFrame(pages[2]) === preview, "静音下一页首帧可复用")
    var ticks = 300.0
    func make(_ index:Int) throws -> ShowPlayer {
        try ShowPlayer(project:reread.project,assets:reread.assets,start:pages[index].id,mode:.show,silent:true,automated:false,
                       factory:{ SilentTransport(clock:{ticks}) },clock:{ticks})
    }
    let full = try make(0)
    ticks += 7.0; full.tick()
    try expect(abs((full.musicStatus?.position ?? -10) - 7) < 0.01, "演出从首页零秒播放")
    full.next()
    try expect(full.index == 1 && abs((full.musicStatus?.position ?? -10) - 7) < 0.01, "顺序进入第二页按实际位置续播")
    let first = full.frame().video(video.id)
    ticks += 1.2; full.tick()
    let later = full.frame().video(video.id)
    try expect(first != nil && later != nil && first?.width == 1920 && later?.height == 600, "时间寻址获得实际 H.264 视频帧")
    let pixels = first?.dataProvider?.data, nextPixels = later?.dataProvider?.data
    try expect(pixels != nil && nextPixels != nil && !CFEqual(pixels,nextPixels), "移过一秒后为不同视频帧")
    full.togglePause(); let position = full.time
    ticks += 120; full.tick()
    try expect(full.time == position && full.index == 1, "暂停不越过音乐标记")
    full.togglePause(); ticks += 22.29; full.tick()
    try expect(full.index == 1, "续播曲目标记尚未到达")
    ticks += 0.03; full.tick()
    try expect(full.index == 2 && full.time == 0, "准确跨过续播轨 30.5 秒标记，只进入第二幕一次")
    full.next(); try expect(full.index == 2, "同一时刻人工命令不造成第二次转场")
    ticks += 0.01; full.next()
    try expect(full.index == 3 && full.musicTime == 0 && full.playerCount == 3, "游戏独立伴奏从零开始")
    ticks += 0.4; full.press(player:0,hostTime:ticks); ticks += 0.04; full.tick()
    try expect(full.presentation?.waitingForStart == false && full.flow.outcome == nil, "真实模板接受启动并进入统一预备")
    full.toggleBackup(); let alternate = full.frame()
    try expect(!alternate.blackout && alternate.page.id != full.page.id && full.frame(curtain:false).page.id == full.page.id, "观众切备用图，操作台仍看游戏")
    full.toggleBackup()
    ticks += 0.2; full.next()
    try expect(full.index == 4 && full.presentation == nil, "跳过游戏回剧情，旧实例不残留")
    full.stop()
    let direct = try make(1)
    try expect(abs((direct.musicStatus?.position ?? -10) - 8) < 0.01, "直接开第二页使用自身的八秒入点")
    ticks += 2; direct.tick(); direct.replayPage()
    try expect(abs((direct.musicStatus?.position ?? -10) - 8) < 0.01 && direct.time == 0, "整页重播不沿用旧音乐位置")
    direct.stop()

    editor.selectPage(scorePage.id); editor.selectLayer(region.id)
    let inventory = try ExportInventory(model:editor)
    try expect(game.templateImages?.count == 14 && inventory.items.count == 11, "独立模板保留 14 个图槽的 10 份原始矢量和伴奏")
    try expect(inventory.items.allSatisfy { !$0.uses.isEmpty && $0.bytes > 0 } && inventory.total > 19_000_000,
               "导出预览逐项列出引用和去重体积")
    try expect(inventory.accessory().subviews.contains(where:{ $0 is NSScrollView }), "长依赖表可滚动核对")
    editor.playhead = 1.5; editor.zoom = 1.25
    editor.beginCrop(region.id)
    let root = StageCanvas(frameData:editor.assets.editFrame(editor.page),selection:region.id,interactive:true,select:{_ in},
                           edit:{_ in}, transform:{_,_,_ in},remove:{_ in},editor:editor)
    let host = StageCanvasView(canvas:root)
    host.frame = CGRect(x:0,y:0,width:1280,height:400); host.syncOverlays()
    try expect(editor.activeCrop == region.id && host.maskEditor != nil, "原生画布装配游戏区域裁切层")
    host.maskEditor?.cancel()
    try expect(editor.activeCrop == nil && editor.layer?.crop == StageCrop(), "取消未写入裁切")
    let crop = StageCrop(left:0.03,top:0.08,right:0.19,bottom:0.02)
    editor.beginCrop(region.id); editor.finishCrop(id:region.id,result:crop)
    try expect(editor.layer?.crop == crop, "游戏与媒体同样保留非对称裁切")
    editor.undo()
    try expect(editor.layer?.crop == StageCrop(), "一次撤销还原游戏区域")
    editor.enterGame()
    try expect(editor.gameObjectID == "slice.1" && editor.gameEventID == "hit" && editor.gameTab == 1, "进入游戏直接看到 B 轨迹与事件")
    let tracks = GameMotionTiming.tracks(in:editor.design,event:"hit",player:1,selection:editor.gameObjectID)
    try expect(tracks.map(\.target) == ["knife.1","slice.1","splash"], "只显示 B 命中的落刀、飞片与汤花")
    let splash = tracks.last!
    let arrival = editor.gameModule!.triggerLead(splash,in:editor.design,player:1)
    try expect(abs(arrival-0.545) < 0.0001, "汤花时间轴位于实际入锅时间")
    editor.copySelection()
    let before = editor.project
    editor.pasteSelection()
    guard let clone = editor.gameSelection, let pasted = editor.page.game else { throw StudioError.invalid("未生成切片副本。") }
    try expect(clone.id != "slice.1" && pasted.images[clone.id] != nil && clone.custom && editor.project.pages.count == 5,
               "游戏内粘贴导入真实内置矢量，不能误复制页面")
    try expect(editor.design.actions.last?.target == clone.id && editor.design.valid, "动作独立编号并绑定副本")
    editor.undo(); try expect(editor.project == before, "粘贴图片、动作和图层作为一步撤销")
    editor.redo()
    try editor.exportGame(to:gameURL)
    let standalone = try PackageStore().open(gameURL)
    try expect(standalone.kind == .game && standalone.pages[0].game?.images[clone.id] != nil && standalone.pages[0].notes.isEmpty,
               "独立模板包含新增素材，不携带演出备注")
    editor.undo()
    editor.leaveGame()
    try expect(editor.layerID == region.id && editor.playhead == 1.5 && editor.zoom == 1.25, "返回全剧恢复选区、缩放和时间轴")
    var transparent = RenderFrame(page:StagePage(background:"#FF00FF"))
    transparent.drawGame = { c in c.setFillColor(NSColor.red.cgColor); c.fill(.init(x:0,y:0,width:160,height:128)) }
    let bitmap = StageRenderer.gameImage(transparent)?.representations.first as? NSBitmapImageRep
    try expect(bitmap?.colorAt(x:60,y:30)?.alphaComponent == 1 && bitmap?.colorAt(x:80,y:750)?.alphaComponent == 0,
               "游戏裁切源保持上方原点和透明底，不带舞台底色")

    var draft = game
    var config = try game.settings.read(RhythmConfig.self)
    config.rehearsal = RhythmRehearsalConfig(startBeat:.init(numerator:8),endBeat:.init(numerator:12),preparationBeats:1,
                                            gapSeconds:0.25,repeatCount:2,playbackRate:0.75,formalStartBar:3)
    draft.settings = try .storing(config)
    let original = editor.state
    editor.activeSheet = .gameEditor
    editor.tryGameDraft(draft)
    try expect(editor.tryingScore && editor.player?.excerpt?.repeatCount == 2 && editor.player?.project != editor.project && editor.state == original,
               "谱面面板以最新草稿开局，不提交文档或改选区")
    editor.endPlayback()
    try expect(editor.activeSheet == .gameEditor && editor.state == original, "试玩退出仍在原谱面面板")
    editor.activeSheet = nil
    var local = project
    local[project.locate(scorePage.id)!].game = draft
    let trial = try ShowPlayer(project:local,assets:editor.assets,start:scorePage.id,mode:.local,silent:true,automated:false,clock:{ticks})
    let settings = trial.excerpt!
    let start = ticks
    ticks += settings.preparationSeconds
    trial.press(player:0,hostTime:ticks)
    ticks += 0.08; trial.tick()
    try expect(trial.presentation?.score.contains("100 分") == true || trial.lastSignal.contains("命中"),"选段 A 点拍掌按分谱真实计分")
    ticks = start + settings.cycleSeconds + 0.05
    trial.tick()
    try expect(trial.status.contains("2 / 2") && trial.presentation?.score.contains("100 分") != true, "第二遍重建试玩成绩")
    ticks = start + settings.elapsedAtEnd! + 0.1; trial.tick()
    try expect(!trial.canReceive && trial.paused && trial.flow.outcome == nil && trial.status.contains("完成"),"最后一遍停留，不执行正式结算策略")
    trial.replayPage()
    try expect(trial.time == 0 && !trial.paused && trial.status.contains("预备"),"局部重试从选段预备重新开始")
    trial.stop()
}
