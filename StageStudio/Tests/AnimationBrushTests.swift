import Foundation

private final class AnimationMemoryStorage: AnimationPresetStorage {
    var data: Data?
    var ignoreWrites = false
    func data(forKey key: String) -> Data? { data }
    func set(_ value: Any?, forKey key: String) {
        if !ignoreWrites { data = value as? Data }
    }
}

private func animationTestSource() -> StageLayer {
    let base = StageTransform(x: 540, y: 230, width: 400, height: 200, rotation: -12, opacity: 0.5)
    var layer = StageLayer(kind: .text, name: "Source", transform: base, text: "Private script text",
                           start: 3, duration: 4, entrance: .fade, exit: .slide, motionDuration: 0.45)
    let end = StageTransform(x: 660, y: 185, width: 500, height: 100, rotation: 22, opacity: 0.25)
    let custom = LayerCurve(x1: 0.4, y1: 0.2, x2: 0.65, y2: 0.95)
    let arc = LayerPath(dx1: 50, dy1: -80, dx2: -70, dy2: -145)
    layer.keyframes = [LayerKeyframe(time: 1.25, transform: end, curve: custom, path: arc),
                       LayerKeyframe(time: 3, transform: base, curve: .easeOut)]
    layer.animationTrigger = AnimationTrigger(kind: .manual, step: 2)
    layer.beatMotion = BeatMotion(effect: .bounce, strength: 0.5)
    return layer
}

private func checkAnimationPresetData() throws {
    let source = animationTestSource()
    let style = LayerAnimationStyle(source)
    let storage = AnimationMemoryStorage()
    var local = AnimationPresetLibrary(storage: storage)
    try expect(local.entries.isEmpty && !local.unreadable && storage.data == nil, "打开空预设库不会写偏好")
    let saved = try local.save("  跨场弧线  ", style: style)
    try expect(saved.name == "跨场弧线" && local.entries == [saved], "清理预设名首尾空格并即时保存")
    let archive = String(decoding: storage.data ?? Data(), as: UTF8.self)
    try expect(!archive.contains(source.text) && !archive.contains(source.name) && !archive.contains("assetID"),
               "本机预设不携带图层内容、名称和文件引用")
    try expect(AnimationPresetLibrary(storage: storage).entries == [saved], "本机预设含自定义曲线、节拍与触发器可重新读取")
    for title in ["", " \n", "跨场弧线", String(repeating: "a", count: 81)] {
        try expect((try? local.save(title, style: style)) == nil && local.entries == [saved], "非法名称或重名不覆盖预设")
    }
    var invalid = style
    invalid.frames[0].path?.dy1 = .infinity
    try expect((try? local.save("Broken", style: invalid)) == nil, "无效的路径参数不会进入本机预设")
    var superseded = AnimationPresetLibrary(storage: storage)
    let second = try local.save("Second", style: style)
    try expect((try? superseded.delete(saved.id)) == nil, "过时的预设列表不能删除刚保存的内容")
    try local.delete(saved.id)
    try expect(AnimationPresetLibrary(storage: storage).entries == [second], "只删除选择的预设")
    storage.ignoreWrites = true
    try expect((try? local.delete(second.id)) == nil && local.entries == [second], "存储失败保留原列表")
    storage.ignoreWrites = false
    let corrupt = Data("not an animation".utf8)
    storage.data = corrupt
    var damaged = AnimationPresetLibrary(storage: storage)
    try expect(damaged.unreadable && (try? damaged.save("New", style: style)) == nil && storage.data == corrupt,
               "读取异常时保留原始数据")

    let presets = StudioAnimationPreset.builtIns
    try expect(presets.count >= 12 && Set(presets.map(\.id)).count == presets.count, "内置预设分配稳定的独立标识")
    for item in presets {
        let sample = AnimationPreviewSample(style: item.style, parts: item.parts)
        let poses = (0...40).map { sample.pose(at: Double($0) / 40) }
        try expect(item.style.valid && sample.seconds > 0 && poses.allSatisfy(\.valid), "预设的全程姿态有效 · \(item.title)")
        try expect(poses.contains(where: { $0 != poses[0] }), "每个预设有可见的动画变化 · \(item.title)")
    }
    let diagram = AnimationPreviewSample(style: style, parts: style.options)
    var dry = style.options
    dry.beat = false
    let noBeat = AnimationPreviewSample(style: style, parts: dry)
    try expect(diagram.pose(at: 0).y == noBeat.pose(at: 0).y - 62, "节拍图示与 BeatMotion 使用相同的位移采样")
    var target = source
    let before = target
    let fade = presets[0]
    fade.style.applyVisuals(to: &target, parts: fade.parts)
    try expect(target.exit == before.exit && target.duration == before.duration && target.keyframes == before.keyframes,
               "单项进场预设保留退场、图层时长和关键帧")
    let arc = presets.first { $0.id == .builtIn("arc") }!
    arc.style.applyVisuals(to: &target, parts: arc.parts)
    try expect(target.entrance == fade.style.entrance && target.duration == source.duration && target.keyframes.first?.path != nil,
               "单项路径预设不覆盖进退场和时长")
    var hiddenOrigin = source
    hiddenOrigin.transform.opacity = 0
    var tiny = StageLayer(kind: .text, name: "Tiny", transform: StageTransform(x: 999_999, width: 51200, height: 1, opacity: 0))
    LayerAnimationStyle(hiddenOrigin).applyVisuals(to: &tiny, parts: style.options)
    try expect(tiny.keyframes.allSatisfy { $0.transform.valid } && tiny.keyframes[0].transform.opacity == 0.25,
               "全透明起点和极端尺寸仍产生合法的目标姿态")
}

@MainActor func runAnimationBrushTests() throws {
    try checkAnimationPresetData()
    let source = animationTestSource()
    let asset = StudioAsset(id: UUID(), name: "Example", path: "Media/example", sha256: String(repeating: "a", count: 64))
    let base = StageTransform(x: 800, y: 400, width: 200, height: 300, rotation: 30, opacity: 0.75)
    let image = StageLayer(kind: .image, name: "Image", assetID: asset.id, transform: base,
                           crop: StageCrop(left: 0.1, top: 0.05), start: 6.5, duration: 2)
    var text = StageLayer(kind: .text, name: "Title", text: "Keep this", color: "#FFE099", fontSize: 96, start: 1.5)
    text.animationTrigger = AnimationTrigger(kind: .manual, step: 8)
    text.beatMotion = BeatMotion(effect: .sway, strength: 0.25)
    let locked = StageLayer(kind: .text, name: "Locked", locked: true)
    let audio = StageLayer(kind: .sound, name: "Audio", assetID: asset.id)
    let video = StageLayer(kind: .video, name: "Clip", assetID: asset.id, start: 2.5, trimStart: 1, loop: true, volume: 0.3)
    let music = StageLayer(kind: .music, name: "Music", assetID: asset.id)
    let first = StagePage(name: "Start", layers: [source, text, music])
    let second = StagePage(name: "Other", layers: [image, video, locked, audio, music.copied()])
    let silentLayer = StageLayer(kind: .text, name: "Silent")
    let silent = StagePage(name: "No music", layers: [silentLayer])
    let show = StageProject(acts: [ShowAct(scenes: [StageScene(pages: [first])]),
                                   ShowAct(scenes: [StageScene(pages: [second, silent])])], assets: [asset])
    let model = try EditorStore(project: show, assets: StudioAssets(store: PackageStore()))
    try expect(!model.canCopyAnimation && !model.canPasteAnimation, "空选区无可用复制或粘贴")
    try expect(!StageLayer(kind: .game, name: "Game").acceptsAnimationBrush, "格式刷不触碰游戏实例")
    model.selectLayer(source.id)
    model.copyAnimation()
    try expect(model.isAnimationBrushActive && model.animationBrush?.sourceName == source.name &&
               !model.dirty && model.undoTitle == nil, "复制仅改变临时格式刷状态")
    let style = LayerAnimationStyle(source)
    model.selectPage(second.id)
    model.selectLayer(locked.id)
    try expect(!model.canPasteAnimation && !model.canCopyAnimation, "锁定层不能贴入动画")
    model.selectLayer(audio.id)
    try expect(!model.canPasteAnimation, "音频不会接收可视动画")
    model.selectLayers([image.id, video.id], primary: image.id)
    model.playhead = 6.75
    let before = model.state
    try expect(!model.canCopyAnimation && model.canPasteAnimation, "跨页多选只允许作为粘贴目标")
    model.pasteAnimation()
    let applied = model.state
    let moved = model.page.layers[0], clip = model.page.layers[1]
    try expect(moved.transform == base && moved.name == image.name && moved.assetID == image.assetID &&
               moved.crop == image.crop && moved.start == image.start && moved.id == image.id,
               "保留目标图像、时间起点、裁切与静态姿态")
    try expect(moved.entrance == source.entrance && moved.exit == source.exit && moved.duration == source.duration &&
               moved.motionDuration == source.motionDuration, "进退场及两种时长完整迁移")
    try expect(moved.keyframes[0].transform == StageTransform(x: 920, y: 355, width: 250, height: 150, rotation: 64, opacity: 0.375),
               "位置旋转使用偏移，尺寸和透明度使用源相对比例")
    try expect(moved.keyframes[0].curve == source.keyframes[0].curve && moved.keyframes[0].path == source.keyframes[0].path &&
               moved.keyframes.map(\.time) == source.keyframes.map(\.time), "保留目标帧曲线、控制杆、局部时间")
    let allIDs = (source.keyframes + moved.keyframes + clip.keyframes).map(\.id)
    try expect(Set(allIDs).count == 6, "源及每个目标的关键帧编号独立")
    try expect(moved.animationTrigger == source.animationTrigger && moved.beatMotion == source.beatMotion &&
               clip.animationTrigger == nil && clip.beatMotion == nil, "仅兼容的目标继承节拍和触发器")
    try expect(clip.trimStart == video.trimStart && clip.loop == video.loop && clip.volume == video.volume &&
               model.page.layers[2] == locked && model.page.layers[3] == audio && model.project.pages[0] == first,
               "不影响视频源设置、未选中图层或源页")
    try expect(model.playhead == 6.75 && model.layerID == image.id && model.selectedLayerIDs == [image.id, video.id],
               "批量粘贴保留主选区和播放头")
    try model.project.validateStructure()
    let encoded = try JSONEncoder().encode(model.project)
    try expect(try JSONDecoder().decode(StageProject.self, from: encoded) == model.project, "动画可随工程完整编码往返")
    model.pasteAnimation()
    try expect(model.state == applied, "重复粘贴不重编关键帧编号")
    model.undo()
    try expect(model.state == before && !model.dirty && model.undoTitle == nil, "整批粘贴一次撤销，重复操作没有空撤销")
    model.redo()
    try expect(model.state == applied, "一次重做恢复所有目标和原编号")
    model.undo()
    model.openAnimationPresets()
    try expect(model.activeSheet == .motionPresets, "打开动画预设面板")
    let targets: Set<UUID> = [text.id, image.id, video.id, locked.id, audio.id, UUID()]
    let batch = AnimationBatch(model)
    try expect(batch.initialIDs == [image.id, video.id], "面板继承画布多选")
    var parts = style.options
    parts.trigger = false
    parts.beat = false
    parts.duration = false
    let changes = batch.changes(style, parts: parts, ids: targets)
    try expect(changes.pageCount == 2 && changes.count == 3 && changes.incompatible == 0,
               "跨幕预览目标数时排除过期、锁定和声音层")
    try expect(batch.apply(to: model, style: style, parts: parts, ids: targets) == 3, "一次跨幕应用预设")
    let copy = model.project.pages[0].layers[1]
    try expect(copy.text == text.text && copy.fontSize == text.fontSize && copy.color == text.color && copy.transform == text.transform &&
               copy.animationTrigger == text.animationTrigger && copy.beatMotion == text.beatMotion && copy.duration == text.duration,
               "不勾选的触发器、节拍、图层时长与文字外观均保持")
    try expect(batch.apply(to: model, style: style, parts: parts, ids: targets) == 0, "已应用的面板快照不重复提交")
    model.undo()
    try expect(model.state == before && model.undoTitle == nil, "跨页批量只需一步撤销")
    var incompatible = style
    incompatible.trigger = AnimationTrigger(kind: .stageCue, cueID: UUID())
    let onlyTrigger = AnimationParts(entrance: false, exit: false, duration: false, frames: false, trigger: true)
    let skipped = batch.changes(incompatible, parts: onlyTrigger, ids: [text.id])
    try expect(skipped.count == 0 && skipped.incompatible == 1, "跨页失效的舞台提示不会覆盖目标触发器")
    let onlyBeat = AnimationParts(entrance: false, exit: false, duration: false, frames: false, beat: true)
    let noTrack = batch.changes(style, parts: onlyBeat, ids: [silentLayer.id])
    try expect(noTrack.count == 0 && noTrack.incompatible == 1, "缺少主轨时跳过无效的音乐驱动动画")
    model.activeSheet = nil
    try expect(batch.apply(to: model, style: style, parts: parts, ids: targets) == 0, "关闭面板后拒绝延迟回调")
    model.showPageBrowser = true
    try expect(!model.canOpenAnimationPresets && !model.canPasteAnimation, "在页面浏览器不误用先前图层选择")
    model.showPageBrowser = false
    model.cancelAnimationBrush()
    try expect(!model.isAnimationBrushActive && !model.canPasteAnimation && model.state == before, "结束格式刷不改文稿")
    model.selectPage(first.id)
    model.selectLayer(source.id)
    model.copyAnimation()
    let stale = model.animationBrush
    try model.newDocument()
    try expect(model.animationBrush == nil && !batch.current(in: model), "更换文稿清除动画格式刷及旧批次")
    model.animationBrush = stale
    try expect(!model.isAnimationBrushActive, "过期格式刷不可跨文稿恢复")
}
