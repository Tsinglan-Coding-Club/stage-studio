import AppKit
import AVFoundation

@MainActor func runOperatorSafetyTests() throws {
    let editor = try EditorStore.example()
    editor.selectPage(editor.project.pages[3].id)
    editor.silent = true
    let initial = editor.state
    editor.startPlayback(.show,fromFirst:true)
    try expect(editor.player == nil && editor.silentShowStart == true,"无声状态不能一步进入正式演出")
    editor.resolveSilentShow(fromFirst:true,withAudio:false)
    try expect(editor.player?.index == 0 && editor.player?.silent == true && editor.rehearsal,"保留从头意图，无声排练不冒充正式演出")
    editor.requestPlaybackExit()
    try expect(editor.player == nil && editor.state == initial,"排练直接返回原编辑状态")

    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1100,height:700),styleMask:.titled,backing:.buffered,defer:false)
    window.isReleasedWhenClosed = false
    let keyboard = KeyboardRouter()
    keyboard.install(editor,window:window)
    defer { keyboard.uninstall(); window.close(); editor.endPlayback() }
    var now = 300.0
    func key(_ code:UInt16,_ text:String,repeatKey:Bool=false,up:Bool=false) -> Bool {
        let event = NSEvent.keyEvent(with:up ? .keyUp:.keyDown,location:.zero,modifierFlags:[],timestamp:now,
             windowNumber:window.windowNumber,context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:repeatKey,keyCode:code)!
        return keyboard.route(event)
    }
    let deck = SilentTransport(clock:{now})
    let player = try ShowPlayer(project:editor.project,assets:editor.assets,start:editor.pageID,mode:.show,silent:true,
                                automated:false,factory:{deck},clock:{now})
    editor.player = player; editor.outputIsExternal = true
    // 本机排练、外屏、关窗和退出应用都必须遵守控制台锁。
    editor.outputIsExternal = false
    editor.consoleLocked = true
    try expect(key(53,"\u{1b}") && editor.player === player && !player.stopped && !editor.confirmingShowExit,
               "本机排练锁定后 Esc 保留播放，不弹出退出确认")
    editor.requestPlaybackExit()
    try expect(editor.player === player && !editor.confirmingShowExit, "菜单共用的退出命令不能绕过控制台锁")
    let lockedApp = StudioApplication(editor)
    try expect(!lockedApp.windowShouldClose(window) && editor.player === player && !editor.confirmingShowExit,
               "锁定后关窗保留本机排练")
    try expect(lockedApp.applicationShouldTerminate(NSApp) == .terminateCancel && editor.player === player && !editor.confirmingShowExit,
               "锁定后退出应用保留本机排练")
    editor.outputIsExternal = true
    editor.requestPlaybackExit()
    try expect(!editor.confirmingShowExit && editor.player === player, "外屏锁定后不能进入退出确认")
    try expect(key(11,"b") && player.blackout && !player.stopped, "控制台锁定仍允许紧急遮幕")
    try expect(key(11,"b") && !player.blackout && !player.stopped, "控制台锁定仍允许解除遮幕")
    editor.consoleLocked = false

    for width: CGFloat in [1080, 1440] {
        let layout = PresenterLayout(width: width, height: 640 - 30, noteReserve: 174)
        try expect(layout.notesHeight >= 173, "小窗口遮幕后给舞台提示与备注预留完整空间")
        try expect(abs(layout.caption + layout.pictureHeight + layout.music + 1 + layout.noteHeader
                       + layout.notesHeight + layout.margin - layout.bodyHeight) < 0.01,
                   "遮幕后中心内容高度等于可用空间，不从备注区重复扣除横幅")
    }
    now += 0.48
    try expect(key(38,"j") && key(38,"j",repeatKey:true) && deck.loggedEffects.count == 1,"真实 NSEvent 的 J 只触发一次拍掌，自动重复被消费")
    _ = key(38,"j",up:true)
    now += 0.05; player.tick()
    try expect(player.presentation?.waitingForStart == false,"键盘开局走实际 ShowPlayer 输入队列")
    try expect(key(53,"\u{1b}") && editor.confirmingShowExit && editor.player === player && !player.paused,"正式外屏按 Esc 保持音画，等待确认")
    try expect(key(53,"\u{1b}") && !editor.confirmingShowExit && editor.player === player,"重复 Esc 取消请求，不撤回观众输出")
    let app = StudioApplication(editor)
    try expect(!app.windowShouldClose(window) && editor.confirmingShowExit && !player.stopped,"正式演出关窗也须确认，不能先断开")
    editor.confirmingShowExit = false
    try expect(app.applicationShouldTerminate(NSApp) == .terminateCancel && editor.confirmingShowExit && !player.stopped,"退出应用与结束放映共用保护")
    editor.confirmingShowExit = false
    editor.outputIsExternal = false; editor.outputLocked = true
    editor.requestPlaybackExit()
    try expect(editor.confirmingShowExit && !player.stopped,"投出故障锁定时保护仍在")
    editor.confirmingShowExit = false; editor.outputLocked = false; editor.outputIsFullscreen = true
    var toggled = false
    editor.toggleAudience = { toggled = true; editor.outputIsFullscreen = false }
    _ = key(53,"\u{1b}")
    try expect(toggled && !player.stopped,"本机全屏先露出控制台")
    _ = key(53,"\u{1b}")
    try expect(editor.player == nil && player.stopped,"本机控制台可再按 Esc 返回")
    editor.toggleAudience = nil

    var draft = editor.page.game!
    var config = try draft.settings.read(RhythmConfig.self)
    config.rehearsal = .init(startBeat:.init(numerator:8),endBeat:.init(numerator:12),preparationBeats:1)
    draft.settings = try .storing(config)
    editor.activeSheet = .gameEditor
    editor.tryGameDraft(draft)
    try expect(editor.tryingScore && key(53,"\u{1b}") && editor.player == nil && editor.activeSheet == .gameEditor,
               "局部试玩按下 Esc 回原谱面窗口")
    try expect(editor.state == initial,"试玩与退出都不提交草稿")
    editor.activeSheet = nil

    let route = AudioDeviceProfile(name:"声卡",uid:"a",sampleRate:48000,bufferFrames:128)
    let other = AudioDeviceProfile(name:"声卡",uid:"b",sampleRate:48000,bufferFrames:256)
    let suite = "org.muxu.test." + UUID().uuidString
    let prefs = UserDefaults(suiteName:suite)!
    defer { prefs.removePersistentDomain(forName:suite) }
    var calibration = LocalInputCalibration()
    calibration.set(55.25,for:route)
    calibration.set(.nan,for:route)
    calibration.set(56_000,for:route)
    try expect(calibration.value(for:route) == 55.25 && calibration.value(for:other) == 0,"仅应用到精确声卡，不以同名匹配，拒绝越界值")
    calibration.save(to:prefs)
    let reread = LocalInputCalibration(defaults:prefs)
    try expect(reread == calibration && reread.value(for:nil) == 0,"仅在本机保存和恢复实测值")
    try expect(route.formatDescription.contains("48000") && route.formatDescription.contains("128"),"可读出系统采样率和缓冲帧数")
    var context = editor.assets.gameContext(editor.page)
    context.localInputOffsetMS = 55.25
    let run = try editor.gameModule!.run(draft,context:context,local:true)
    let clip = run.excerpt!
    run.runtime.press(player:0,at:clip.preparationSeconds+0.05525)
    let hit = run.runtime.drainSignals().first { $0.name == "hit" }
    try expect(hit?.detail == "+0.0 ms" || hit?.detail == "-0.0 ms","局部试玩按设备实测校准后正中原拍点")
    try expect(try draft.settings.read(RhythmConfig.self).inputOffsetMS == 0 && editor.state == initial,
               "现场补偿不写回谱面或工程")
    calibration.set(0,for:route)
    try expect(calibration.values.isEmpty,"归零后删除本机该项配置")
    let clap = MediaDeck.makeClap()
    let sample = UnsafeBufferPointer(start:clap.floatChannelData![0],count:Int(clap.frameLength))
    let peak = sample.reduce(Float.zero) { max($0,abs($1)) }
    try expect(clap.format.sampleRate == 48_000 && sample.count == 7200 && peak < 0.181 && peak > 0.17,
               "预载拍手留有三路叠加余量")
    try expect(sample.last == 0 && sample.prefix(48).contains(where:{abs($0)>0.01}),"首毫秒起音，尾部归零")

    let demo = try ClapGameModule().makeDocument(template:"relay")
    let relay = ClapGameModule().preview(demo,context:context,event:nil,time:0)!.snapshot
    try expect(relay.players.map(\.outcome) == [.playing,.waiting,.waiting] &&
               relay.players[1].joinTime! - relay.time < 0.5,"接力模板展示即将加入的 B 和等待中的 C")
    try expect(rhythmPercent(0.996) == "99%" && rhythmPercent(1) == "100%" && rhythmPercent(nil) == "—",
               "一次漏拍后的 99.6% 不舍入为满分")
    let textEditor = try EditorStore.blank()
    var text = StageLayer(kind:.text,name:"字幕",transform:.init(x:700,y:300,width:1650,height:190,rotation:23),
                         text:"琴声从哪里来？",fontSize:120)
    text.textDetails = TextDetails(anchor:.top,autoHeight:true)
    textEditor.addLayer(text)
    var pose = text.transform
    pose.width = 395
    let pivot = CanvasGeometry.world(.init(x:0,y:-pose.height/2),in:pose)
    textEditor.changePose(text.id,pose:pose,final:false)
    textEditor.changePose(text.id,pose:pose)
    let grown = textEditor.layer!.transform
    let changed = CanvasGeometry.world(.init(x:0,y:-grown.height/2),in:grown)
    try expect(grown.height >= StageTextLayout.height(text,width:pose.width) && grown.height > pose.height,
               "文字拖窄后按真实排版增高，换行不被裁掉")
    try expect(hypot(pivot.x-changed.x,pivot.y-changed.y)<0.0001,"旋转文本自动增高保持顶部锚点")
    textEditor.undo()
    try expect(textEditor.layer?.transform == text.transform,"拖窄和自动扩高共用一步撤销")
    text.textDetails?.autoHeight = false
    textEditor.updateLayer(text)
    textEditor.changePose(text.id,pose:pose)
    try expect(textEditor.layer?.transform == pose,"作者指定固定高度时原样保留")
}
