import AppKit

/// 自动高度在文字编辑测试中覆盖。这里固定框高，验证样式不篡改版面和内容。
@MainActor private func exerciseMasterStyles(_ asset: StudioAsset) throws -> StageProject {
    var text = StageLayer(kind: .text, name: "标题", text: "主音归来", fontSize: 108, bold: false)
    var emphasis = text.characterFormat
    emphasis.bold = true
    emphasis.color = "#AA1122"
    text.textDetails = TextDetails(anchor: .bottom, autoHeight: false,
                                   spans: [CharacterSpan(location: 2, length: 2, format: emphasis)])
    var art = StageLayer(kind: .image, name: "图形", assetID: asset.id, transform: .full)
    art.transform.opacity = 0.8
    art.crop = StageCrop(left: 0.10, top: 0.05)
    art.entrance = .slide
    art.start = 1
    art.duration = 4
    art.magicKey = "source"
    art.keyframes = [LayerKeyframe(time: 2, transform: StageTransform(x: 1000, y: 470, rotation: 35, opacity: 0.6))]
    let capture = StagePage(name: "开场", background: "#314258", layers: [
        art, text, StageLayer(kind: .text, name: "隐藏", hidden: true),
        StageLayer(kind: .video, name: "视频"), StageLayer(kind: .music, name: "音乐"),
        StageLayer(kind: .sound, name: "音效"), StageLayer(kind: .game, name: "游戏")
    ])
    let master = SlideMaster(capturing: capture, at: 3)
    try expect(master.background == capture.background && master.layers.map(\.kind) == [.image, .text], "只提取可见文字、图片和图形")
    let image = master.layers[0]
    try expect(image.id != art.id && image.assetID == asset.id && image.crop == art.crop &&
        image.transform == art.keyframes[0].transform && image.keyframes.isEmpty && image.start == 0 &&
        image.duration == 0 && image.entrance == .none && image.magicKey == nil, "提取播放头姿态，剥离原页时间和动态关系")
    try expect(SlideMaster(capturing: capture, only: [text.id]).layers.map(\.text) == [text.text], "支持只提取当前所选对象")
    let duplicate = master.copied()
    try expect(master.id != duplicate.id && Set(master.layers.map(\.id)).isDisjoint(with: duplicate.layers.map(\.id)), "复制母版重建所有对象编号")
    var locked = text.copied()
    locked.locked = true
    let secondText = text.copied()
    let first = StagePage(name: "第一页", background: "#101112", layers: [text, locked])
    let second = StagePage(name: "第二页", background: "#111111", layers: [secondText], advance: .time, advanceAt: 5, notes: "灯光备注")
    let third = StagePage(name: "第三页")
    let loc1 = PageLocation(act: 0, scene: 0, page: 0)
    let loc2 = PageLocation(act: 1, scene: 0, page: 0)
    let loc3 = PageLocation(act: 1, scene: 0, page: 1)
    var show = StageProject(acts: [ShowAct(scenes: [StageScene(pages: [first])]),
                                   ShowAct(scenes: [StageScene(pages: [second, third])])], assets: [asset])
    try expect(try JSONDecoder().decode(StageProject.self, from: JSONEncoder().encode(show)) == show, "旧稿不要求设置母版和文字样式")
    show.showDesign.masters.append(master)
    try expect(show.pruned().assets == [asset] && show.masterAssetReferences.count == 1, "尚未应用的母版也保留素材")
    try expect(show.applyMaster(master.id, to: [first.id, third.id, UUID()]) == 2 && show[loc2] == second, "跨幕选页忽略失效编号")
    let composite = show.resolvedPage(show[loc1])
    try expect(show[loc1].layers == first.layers && show[loc1].background == first.background, "原页图层和底色单独保存")
    try expect(composite.layers == master.layers + first.layers && composite.layers.prefix(2).allSatisfy(\.locked)
               && composite.background == master.background && composite.masterID == nil, "母版位于底层且不可直接编辑")
    try expect(show.resolvedPage(composite) == composite, "重复渲染不会叠加第二份母版")
    try expect(show.assetIDs(for: show[loc1]) == [asset.id], "页面依赖包含母版图片")
    try expect(show.applyMaster(master.id, to: [first.id], inheriting: MasterInheritance(background: false)) == 1, "可只选固定元素")
    try expect(show.resolvedPage(show[loc1]).background == first.background, "页面自有背景不被覆盖")
    show.applyMaster(master.id, to: [second.id], inheriting: MasterInheritance(layers: false))
    let backgroundOnly = show.resolvedPage(show[loc2])
    try expect(backgroundOnly.layers == second.layers && backgroundOnly.background == master.background &&
               show.assetIDs(for: show[loc2]).isEmpty, "只用母版底色不引入固定图层")
    show.design?.masters[0].background = "#18753A"
    try expect(show.resolvedPage(show[loc2]).background == "#18753A" &&
               show.resolvedPage(show[loc1]).background == first.background, "母版变化只影响已继承属性")
    try expect(show.applyMaster(master.id, to: Set(show.pages.map(\.id))) == 2, "应用全剧跳过完全相同的页")
    try expect(show.applyMaster(master.id, to: [first.id], inheriting: .init(background: false, layers: false)) == 0, "不能应用空继承")
    try expect(show[loc2].notes == second.notes && show[loc2].advanceAt == second.advanceAt, "母版不改变翻页与备注")
    var style = ShowTextStyle(name: "标题样式", from: text)
    style.format.fontSize = 82
    style.format.color = "#41A1FF"
    style.format.tracking = 4
    style.alignment = .right
    style.lineHeight = 1.2
    show.showDesign.textStyles.append(style)
    try expect(show.bindTextStyle(style.id, to: [text.id, locked.id, secondText.id]) == 2, "手动绑定只作用于可编辑文本框")
    try expect(show[loc1].layers[1] == locked, "绑定跳过锁定层")
    let linked = show[loc1].layers[0]
    let span = linked.textDetails?.spans.first
    try expect(linked.textStyleID == style.id && linked.characterFormat == style.format && linked.text == text.text &&
               linked.transform == text.transform && linked.alignment == .right && linked.textDetails?.lineHeight == 1.2, "绑定把格式实写入图层")
    try expect(span?.format.bold == true && span?.format.color == emphasis.color && span?.format.fontSize == 82 &&
               span?.format.tracking == 4 && span?.location == 2, "局部强调保留，其他属性跟随样式")
    var fixed = master.layers[1]
    style.apply(to: &fixed)
    show.design?.masters[0].layers[1] = fixed
    show[loc2].layers[0].locked = true
    style.format.fontSize = 123
    style.format.italic = true
    show.updateTextStyle(style)
    try expect(show[loc1].layers[0].fontSize == 123 && show[loc2].layers[0].fontSize == 123 &&
               show.design?.masters[0].layers[1].fontSize == 123, "样式修改联动跨幕、已锁定和母版文字")
    var clipboard = linked
    show.reconcileTextStyle(&clipboard)
    try expect(clipboard.fontSize == 123 && clipboard.textStyleID == style.id, "同文稿粘贴使用最新样式")
    var local = clipboard
    local.text += "！"
    try expect(local.afterLocalTextEdit(from: clipboard).textStyleID == style.id, "改文案保留绑定")
    local.fontSize = 55
    try expect(local.afterLocalTextEdit(from: clipboard).textStyleID == nil, "手改默认字号后解除绑定")
    let portable = show.portablePage(show[loc1])
    try expect(portable.masterID == nil && portable.masterOptions == nil && portable.layers.allSatisfy { $0.textStyleID == nil } &&
               portable.layers.count == 4 && portable.layers[0].assetID == asset.id && portable.layers[0].id != image.id &&
               !portable.layers[0].locked && portable.layers[3].locked, "跨文稿保留外观，只解除继承层的锁")
    var game = show[loc2]
    game.game = GameDocument(typeID: "master.test", templateID: "empty", settings: .string("test"))
    game.layers.append(StageLayer(kind: .game, name: "游戏"))
    let standalone = try show.standalone(page: game)
    try standalone.validateStructure()
    try expect(standalone.design == nil && standalone.pages[0].masterID == nil &&
               standalone.pages[0].layers.map(\.kind) == [.game] && standalone.assets.isEmpty, "独立游戏导出不携带母版、页面文字或多余素材")
    let duplicatedPage = show[loc1].copied()
    try expect(duplicatedPage.masterID == master.id && duplicatedPage.layers[0].textStyleID == style.id &&
               duplicatedPage.layers[0].id != text.id, "同文稿复制页保留母版和样式关联")
    var detached = show
    let oldAppearance = detached[loc1].layers[0]
    try expect(detached.bindTextStyle(nil, to: [text.id]) == 1 && detached[loc1].layers[0].textStyleID == nil &&
               oldAppearance.characterFormat == detached[loc1].layers[0].characterFormat, "手动解绑样式保留外观")
    detached.deleteTextStyle(style.id)
    detached.reconcileTextStyle(&clipboard)
    try expect(clipboard.textStyleID == nil && detached[loc2].layers[0].textStyleID == nil &&
               detached.design?.masters[0].layers[1].textStyleID == nil, "删除样式解除锁定层、母版和旧剪贴板的引用")
    try expect(detached.detachMasters(from: [third.id], keepAppearance: false) == 1 && detached[loc3] == third, "移除母版恢复原始页面")
    detached.deleteMaster(master.id, keepAppearance: true)
    try expect(detached.design == nil && detached.pages.allSatisfy { $0.masterID == nil } &&
               detached[loc1].layers[0].id != detached[loc2].layers[0].id &&
               detached[loc1].background == "#18753A" && detached[loc2].layers[0].assetID == asset.id, "删除母版可将各页外观转成独立图层")
    try detached.validateStructure()
    try show.validateStructure()
    try expect(try JSONDecoder().decode(StageProject.self, from: JSONEncoder().encode(show)) == show, "母版与富文字样式可完整编解码")
    func invalid(_ update: (inout StageProject) -> Void) -> Bool {
        var broken = show
        update(&broken)
        do { try broken.validateStructure(); return false } catch { return true }
    }
    try expect(invalid { $0.design?.masters[0].layers[0].assetID = UUID() }, "拒绝母版引用未登记素材")
    try expect(invalid { $0.assets[0].path = "Media/audio.mp3" }, "禁止把音频素材作为母版图片")
    try expect(invalid { $0.design?.masters[0].layers[0].kind = .video }, "母版禁止媒体播放")
    try expect(invalid { $0.design?.masters[0].layers[0].entrance = .fade }, "母版禁止携带进场动画")
    try expect(invalid { $0.design?.masters[0].id = first.id }, "母版和页面共用编号空间")
    try expect(invalid { $0.design?.masters[0].layers[0].id = locked.id }, "母版元素不可复用普通图层编号")
    try expect(invalid { $0[loc2].masterID = UUID() }, "拒绝失效母版引用")
    try expect(invalid { $0[loc2].layers[0].textStyleID = UUID() }, "拒绝失效文字样式引用")
    try expect(invalid { $0.design?.textStyles[0].lineHeight = 0 }, "拒绝异常段落行距")
    try expect(invalid { $0.design?.textStyles[0].format.color = "#XYZ" }, "拒绝无效颜色")
    try expect(invalid { $0[loc1].masterOptions = .init(background: false, layers: false) }, "拒绝空继承选项")
    return show
}

@MainActor func runMasterStyleTests() throws {
    let store = try PackageStore()
    let asset = try store.ingest(StudioResources.artwork("prologue"))
    let show = try exerciseMasterStyles(asset)
    try expect(AssetReferences(show)[asset.id].count == 1 && AssetReferences(show)[asset.id].first?.editable == false,
               "素材库按母版固定层展示唯一依赖位置")
    let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("母版样式.stageshow")
    try store.save(show.pruned(), to: file)
    let other = try PackageStore()
    let opened = try other.open(file)
    try expect(opened == show && other.url(for: asset.id) != nil, "母版独占的素材随真实工程包保存、重开")
    let model = try EditorStore(project: opened, assets: StudioAssets(store: other))
    let before = model.state
    model.openMasterStyles()
    try expect(model.activeSheet == .masters, "演出文稿可进入母版面板")
    var draft = MasterStyleDraft(model: model)
    draft.capture(selectedOnly: false)
    try expect(draft.master?.layers.count == 4 && !draft.slideIDs.contains(model.pageID) &&
               model.state == before, "提取草稿包含原有母版结果并排除来源页，取消前不写文稿")
    let replacement = SlideMaster(name: "空白母版", background: "#ABCDEF")
    draft.add(replacement)
    draft.project.applyMaster(replacement.id, to: Set(draft.project.pages.map(\.id)))
    try draft.commit(to: model)
    try expect(model.project == draft.project && model.dirty, "完成一次性写入整份草稿")
    var staleRejected = false
    do { try draft.commit(to: model) } catch { staleRejected = true }
    try expect(staleRejected, "过期草稿不能覆盖新修改")
    model.activeSheet = nil
    model.undo()
    try expect(model.state == before && !model.dirty && model.undoTitle == nil, "一次撤销恢复原文稿、选区与状态")
    model.redo()
    try expect(model.project == draft.project, "重做恢复母版应用范围和保存结果")
    model.undo()
    model.copySelection()
    try model.newDocument()
    model.pasteSelection()
    try expect(model.project.pages.count == 2 && model.page.layers.count == 4 &&
               model.page.masterID == nil && model.page.layers.allSatisfy { $0.textStyleID == nil } &&
               model.project.referencedAssets.count == 1, "跨文稿粘贴页面自动保留母版图片和样式外观")
    try model.project.validateStructure()
}
