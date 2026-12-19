import Foundation

@MainActor func runMixerEditingTests() throws {
    let assets = StudioAssets(store: try PackageStore())
    let audio = try assets.store.ingest(StudioResources.overture)
    let movie = try assets.store.ingest(StudioResources.nocturne)
    let music = StageLayer(kind: .music, name: "伴奏", assetID: audio.id, volume: 0.7)
    let effect = StageLayer(kind: .sound, name: "音效", assetID: audio.id, locked: true, volume: 0.4)
    let video = StageLayer(kind: .video, name: "影片", assetID: movie.id, hidden: true)
    let text = StageLayer(kind: .text, name: "台词", text: "保持不变")
    let page = StagePage(name: "A", layers: [music, text, effect, video], notes: "舞台提示")
    var other = StagePage(name: "B", layers: [music.copied()])
    other.mixVolume = 0.25
    var project = StageProject()
    project.assets = [audio, movie]
    project.acts = [ShowAct(scenes: [StageScene(pages: [page, other])])]
    let model = try EditorStore(project: project, assets: assets)
    model.selectLayer(music.id)
    model.activeSheet = .mixer
    var edit = MixerEdit(model)
    let original = edit.draft.current
    try expect(original.tracks.map(\.id) == [music.id, effect.id, video.id], "混音台按图层顺序列出音乐、音效和视频")
    try expect(original.master == 1 && original.tracks[0].mix == ChannelMix(), "旧稿默认原始音量和居中声像")
    edit.draft.perform(.volume(effect.id, 1))
    edit.draft.perform(.rename(effect.id, "locked"))
    edit.draft.perform(.solo(effect.id))
    edit.draft.perform(.pan(music.id, .infinity))
    edit.draft.perform(.master(.nan))
    try expect(!edit.draft.changed && !edit.draft.canUndo, "锁定轨道和无效数值不改变草稿")
    edit.draft.perform(.beginDrag)
    for percent in 25...75 { edit.draft.perform(.volume(music.id, Double(percent) / 100)) }
    edit.draft.perform(.endDrag)
    edit.draft.perform(.undo)
    try expect(edit.draft.current == original && !edit.draft.canUndo, "连续推子拖动只占一步撤销")
    edit.draft.perform(.redo)
    edit.draft.perform(.rename(music.id, "声"))
    edit.draft.perform(.rename(music.id, "声部"))
    edit.draft.perform(.undo)
    try expect(edit.draft.current.tracks[0].name == music.name && edit.draft.current.tracks[0].volume == 0.75,
               "连续输入轨名合并且不撤销音量")
    edit.draft.perform(.redo)
    edit.draft.perform(.pan(music.id, -3))
    edit.draft.perform(.solo(music.id))
    edit.draft.perform(.lock(effect.id))
    edit.draft.perform(.mute(effect.id))
    edit.draft.perform(.master(0.6))
    edit.draft.perform(.toggleMasterMute)
    edit.draft.perform(.toggleMasterMute)
    try expect(edit.draft.current.master == 0.6, "取消主输出静音时准确恢复原值")
    let modified = edit.draft.current
    edit.draft.perform(.clearSolo)
    try expect(!edit.draft.current.tracks[0].mix.solo, "取消独奏")
    edit.draft.perform(.undo)
    edit.draft.perform(.reset)
    try expect(edit.draft.current == original && model.project == project, "恢复原混音和轨名，草稿未写入工程")
    edit.draft.perform(.undo)
    try expect(edit.draft.current == modified, "恢复操作可以撤销")
    edit.draft.perform(.rename(music.id, "   "))
    try expect(!edit.apply(to: model) && model.project == project, "空轨名不能写回工程")
    edit.draft.perform(.undo)
    try expect(edit.apply(to: model) && !edit.apply(to: model), "确认写回一次后原草稿失效")
    let changed = model.project
    let stored = model.page
    try expect(stored.mixVolume == 0.6 && stored.layers[0].volume == 0.75 && stored.layers[0].name == "声部"
               && stored.layers[0].mix == ChannelMix(muted: false, solo: true, pan: -1), "保存页面推子、轨道音量、名称与声像")
    try expect(stored.layers[2].mix?.muted == true && !stored.layers[2].locked, "显式解锁后允许编辑")
    try expect(stored.layers[1] == text && stored.layers[3] == video && stored.notes == page.notes &&
               model.project.pages[1] == other && model.layerID == music.id, "原选区、隐藏图层、其他页面和备注不受影响")
    model.activeSheet = nil
    model.undo()
    try expect(model.project == project && !model.dirty && model.undoTitle == nil, "整台混音只注册一步文稿撤销")
    model.redo()
    try expect(model.project == changed, "文稿重做可恢复最终混音")
    let clone = stored.copied()
    try expect(clone.mixVolume == stored.mixVolume && clone.layers[0].mix == stored.layers[0].mix &&
               clone.layers[0].id != music.id, "复制页面保留混音并重新分配轨道标识")
    let encoded = try JSONEncoder().encode(changed)
    let reopened = try JSONDecoder().decode(StageProject.self, from: encoded)
    try expect(reopened == changed, "混音、名称和锁定状态随文稿往返")
    model.activeSheet = .mixer
    var stale = MixerEdit(model)
    stale.draft.perform(.master(0.11))
    model.selectPage(other.id)
    try expect(!stale.apply(to: model) && model.project == changed, "切页后拒绝过期的混音草稿")
    model.activeSheet = nil

    // 可控静音传输，不访问现场音频设备。改动直接落在传输层，不能改变演出快照。
    var now = 100.0
    let player = try ShowPlayer(project: reopened, assets: assets, start: page.id, mode: .page, silent: true,
                                initialVolume: 0.5, automated: false,
                                factory: { SilentTransport(clock: { now }) }, clock: { now })
    defer { player.stop() }
    let session = player.liveMixer
    let initial = session.read(player, channels: player.mixerChannels)
    let route = LiveMixerKey(generation: player.generation, channels: player.mixerChannels.map(\.id))
    try expect(route.channels == [music.id, effect.id] && !initial.changed, "现场面板只列实际播放轨，原混音来自文稿")
    session.send(.volume(music.id, 0.5), key: route, player: player)
    session.send(.master(0.4), key: route, player: player)
    session.send(.pan(music.id, 0.3), key: route, player: player)
    let channel = player.mixerChannels.first { $0.id == music.id }
    try expect(channel?.mix.pan == 0.3 && abs((channel?.gain ?? -1) - 0.1) < 0.00001,
               "现场轨道、页面和演出总音量正确相乘")
    session.send(.lock(music.id), key: route, player: player)
    session.send(.volume(music.id, 0), key: route, player: player)
    let reopenedPanel = session.read(player, channels: player.mixerChannels)
    try expect(reopenedPanel.canUndo && reopenedPanel.current.tracks[0].locked &&
               player.mixerChannels.first?.volume == 0.5, "重开面板保留临时锁和撤销历史")
    session.send(.reset, key: route, player: player)
    try expect(player.pageMixVolume == 0.6 && player.volume == 0.5 && player.mixerChannels.first?.volume == 0.75,
               "恢复工程混音不覆盖演出总音量")
    session.send(.undo, key: route, player: player)
    try expect(player.pageMixVolume == 0.4 && player.mixerChannels.first?.volume == 0.5,
               "现场恢复也能一键撤销")
    now += 1
    player.replayPage()
    session.send(.master(0.9), key: route, player: player)
    let replay = session.read(player, channels: player.mixerChannels)
    try expect(!replay.canUndo && replay.current.master == 0.6 && player.mixerChannels.first?.volume == 0.75,
               "整页重播恢复工程值，拒绝旧界面的迟到事件")
    now += 1
    player.next()
    try expect(player.page.id == other.id && player.pageMixVolume == 0.25 && player.project == reopened &&
               model.project == changed, "切页应用目标页主输出，演出快照与编辑文稿均不变")
}
