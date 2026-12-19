import Foundation

private func findReplaceFixture() -> StageProject {
    var layer = StageLayer(kind: .text, name: "指定名称", transform: StageTransform(width: 165, height: 38),
                           text: "🎵拍掌 · 拍掌尾😊", fontSize: 38, bold: false, start: 2.5)
    let red = CharacterFormat(fontSize: 48, color: "#ff6060", bold: true)
    let blue = CharacterFormat(fontSize: 36, color: "#4499cc", underline: true)
    layer.textDetails = TextDetails(anchor: .middle, spans: [
        CharacterSpan(location: 2, length: 3, format: red),
        CharacterSpan(location: 7, length: 1, format: red),
        CharacterSpan(location: 8, length: 2, format: blue),
        CharacterSpan(location: 10, length: 2, format: red)
    ])
    let locked = StageLayer(kind: .text, name: "锁定", locked: true, text: "拍掌")
    var first = StagePage(name: "拍掌 Clap", layers: [layer, locked], notes: "提示 CLAP，重复 clap。")
    first.subtitleTrack = SubtitleTrack(items: [SubtitleCue(start: 1, end: 5, text: "拍掌\nClap")])
    first.stageCues = [StageCue(time: 4, text: "拍掌")]
    var last = StageLayer(kind: .text, name: "固定高度", text: "拍掌")
    last.textDetails = TextDetails(autoHeight: false)
    let second = StagePage(name: "返场", layers: [last], notes: "拍掌")
    return StageProject(acts: [ShowAct(scenes: [StageScene(pages: [first])]), ShowAct(scenes: [StageScene(pages: [second])])])
}

@MainActor private func runFindReplaceCoreTests() throws {
    typealias Search = ShowTextSearch
    let original = findReplaceFixture(), first = original.pages[0], second = original.pages[1]
    try expect(Search.matches(in: original, query: "").isEmpty, "空查询不能匹配所有插入点")
    try expect(Search.matches(in: original, query: "cLap").count == 4, "默认忽略英文大小写")
    try expect(Search.matches(in: original, query: "Clap", matchCase: true).count == 2, "精确区分大小写")
    try expect(Search.matches(in: original, query: "clap", scope: .notes).count == 2, "只检查页面备注")
    try expect(Search.matches(in: original, query: "拍掌", scope: .pageNames).count == 1, "只检查页面名")
    try expect(Search.matches(in: original, query: "拍掌", pageIDs: []).isEmpty, "过期选区不能扩大为整剧")
    let selected = Search.matches(in: original, query: "拍掌", pageIDs: [second.id])
    try expect(selected.count == 2 && selected.allSatisfy { $0.pageNumber == 2 }, "选定页保留跨幕页码")
    let total = Search.matches(in: original, query: "拍掌")
    try expect(total.count == 8 && Set(total.map(\.id)).count == 8 && total.filter(\.locked).count == 1,
               "逐处记录同框重复、同名字段、锁定层和两条轨道")
    let text = Search.matches(in: original, query: "拍掌", scope: .text, pageIDs: [first.id])
    try expect(text.map(\.id.range.location) == [2,7,0], "查找使用 UTF-16 坐标并跳过完整表情")
    let context = text[1].context
    try expect(context.before == "🎵拍掌 · " && context.match == "拍掌" && context.after == "尾😊", "逐处显示准确前后文")
    var show = original
    let one = Search.replace([text[1]], with: "合拍👐", in: &show)
    let changed = show.pages[0].layers[0]
    try expect(one.replaced == 1 && changed.text == "🎵拍掌 · 合拍👐尾😊" && changed.name == "指定名称",
               "仅替换勾选的第二处，不更改同框第一处或图层名")
    try expect(changed.textDetails?.spans.map(\.location) == [2,7,11,12] &&
               changed.textDetails?.spans.map(\.length) == [3,4,1,2], "变长替换继承首字样式并移动尾部 UTF-16 范围")
    try expect(changed.textDetails?.spans.map(\.format) == first.layers[0].textDetails?.spans.map(\.format) &&
               changed.textDetails?.valid(for: changed.text) == true, "跨样式替换不归一化其他字符的字体和色值")
    try expect(changed.transform.height > first.layers[0].transform.height && changed.transform.y == first.layers[0].transform.y,
               "自动增高时保持居中锚点")
    try expect(show.pages[1] == second && show.pages[0].layers[1] == first.layers[1] &&
               show.pages[0].subtitleTrack == first.subtitleTrack && show.pages[0].stageCues == first.stageCues,
               "其余页面、轨道及锁定层原样保留")
    let beforeStale = show
    try expect(Search.replace([text[0]], with: "失效", in: &show).stale == 1 && show == beforeStale, "原文改变后放弃旧范围")
    show = original
    let result = Search.replace(total.reversed(), with: "拍掌👏", in: &show)
    try expect(result.replaced == 7 && result.locked == 1 && show.pages[0].layers[0].text == "🎵拍掌👏 · 拍掌👏尾😊",
               "逆序选区只处理原始命中，不递归处理替换文字，自动跳过锁定")
    try expect(show.pages[1].layers[0].transform == second.layers[0].transform, "固定高度文字保留原变换")
    try expect(show.pages[0].subtitleTrack?.active(at: 1).first?.text == "拍掌👏\nClap" &&
               show.pages[0].stageCues?.first?.text == "拍掌👏" && show.pages[0].stageCues?.first?.id == first.stageCues?.first?.id,
               "替换保留字幕换行、时间索引和舞台提示编号")
    let data = try JSONEncoder().encode(show)
    try expect(try JSONDecoder().decode(StageProject.self, from: data) == show, "替换后跨幕文稿、字幕和富文本可完整编解码")
    show = original
    let removed = Search.replace(total, with: "", in: &show)
    try expect(removed.replaced == 5 && removed.invalid == 2 && removed.locked == 1, "允许留空删除文字，拦截空字幕行和空舞台提示")
    try expect(show.pages[0].layers[0].text == "🎵 · 尾😊" && show.pages[1].layers[0].text.isEmpty &&
               show.pages[0].layers[0].textDetails?.valid(for: show.pages[0].layers[0].text) == true, "删除后富文本范围仍有效")
    try expect(show.pages[0].subtitleTrack == first.subtitleTrack && show.pages[0].stageCues == first.stageCues,
               "校验失败不删除时间条目")
    show = original
    let lines = Search.matches(in: show, query: "拍掌", scope: .subtitles)
        + Search.matches(in: show, query: "拍掌", scope: .cues)
    try expect(Search.replace(lines, with: String(repeating: "字", count: 1400), in: &show).invalid == 2 && show == original,
               "UTF-8 字节超限跳过整条字幕和舞台提示")
    show = original
    show.acts[0].scenes[0].pages[0].layers[0].locked = true
    let relocked = show
    try expect(Search.replace([text[0]], with: "违规", in: &show).locked == 1 && show == relocked, "执行替换前重新核对锁定")
    show = original
    let noChange = Search.replace(total, with: "拍掌", in: &show)
    try expect(noChange.replaced == 0 && noChange.unchanged == 7 && show == original, "同文替换不会修改样式和框高")

    let master = SlideMaster(name: "底图", layers: [StageLayer(kind: .text, name: "剧名", locked: true, text: "固定剧名")])
    show.design = ShowDesign(masters: [master])
    show.acts[0].scenes[0].pages[0].masterID = master.id
    show.acts[1].scenes[0].pages[0].masterID = master.id
    show.acts[1].scenes[0].pages[0].masterOptions = MasterInheritance(layers: false)
    let inherited = Search.matches(in: show, query: "固定剧名")
    let withMaster = show
    try expect(inherited.count == 1 && inherited[0].locked && inherited[0].pageNumber == 1 &&
               Search.replace(inherited, with: "跳过", in: &show).locked == 1 && show == withMaster,
               "只在继承母版图层的页面定位固定文字，跳过锁定的母版")

    var unusual = StagePage(name: "👨‍👩‍👧‍👦", notes: "e\u{301} Clap")
    show = StageProject(acts: [ShowAct(scenes: [StageScene(pages: [unusual])])])
    try expect(Search.matches(in: show, query: "👨").isEmpty, "不能从组合表情中删除单一成员")
    let old = Search.matches(in: show, query: "Clap")
    show.acts[0].scenes[0].pages[0].notes = "é Clap"
    try expect(Search.replace(old, with: "原文已变", in: &show).stale == 1, "规范等价但 UTF-16 长度已变时拒绝旧范围")
    unusual.layers = [StageLayer(kind: .game, name: "Clap")]
    var game = GameDocument(typeID: "Clap", templateID: "Clap", settings: .string("Clap"))
    game.policies[GameResult.success.rawValue] = Settlement(message: "Clap")
    unusual.game = game
    unusual.notes = ""
    show.acts[0].scenes[0].pages = [unusual]
    show.assets = [StudioAsset(id: UUID(), name: "Clap.png", path: "Media/Clap.png", sha256: "Clap")]
    let outcomes = Search.matches(in: show, query: "Clap")
    try expect(outcomes.count == 1 && outcomes.first?.id.target.field == .outcome(.success), "只检索用户结算文字，跳过素材路径和游戏私有数据")
    Search.replace(outcomes, with: "合拍", in: &show)
    let saved = show.pages[0].game
    try expect(saved?.policies[GameResult.success.rawValue]?.message == "合拍" && saved?.settings == game.settings &&
               saved?.typeID == "Clap" && saved?.templateID == "Clap" && show.assets.first?.path == "Media/Clap.png",
               "替换不碰类型、模板、资源路径与不透明数据")
}

@MainActor func runFindReplaceTests() throws {
    try runFindReplaceCoreTests()
    let project = findReplaceFixture()
    let assets = try EditorStore.blank().assets
    let editor = try EditorStore(project: project, assets: assets)
    let original = editor.state, doc = editor.documentID
    let all = ShowTextSearch.matches(in: project, query: "拍掌")
    editor.requestFindReplace()
    try expect(editor.activeSheet == .findReplace, "打开查找面板")
    try expect(editor.replaceShowText(all, with: "拍掌", document: doc).replaced == 0 && editor.undoTitle == nil, "无变化不登记撤销")
    try expect(editor.replaceShowText(all, with: "错误文稿", document: UUID()).replaced == 0 && editor.state == original, "旧窗口不能编辑新工程")
    let outcome = editor.replaceShowText(all, with: "互动🎶", document: doc)
    try expect(outcome.replaced == 7 && editor.undoTitle != nil && editor.dirty, "跨幕批量替换登记文稿操作")
    let edited = editor.state
    editor.undo()
    try expect(editor.state == original && !editor.dirty && editor.undoTitle == nil, "一次撤销还原整批文字、几何与选区")
    editor.redo()
    try expect(editor.state == edited, "一次重做恢复所有替换")
    editor.undo()
    let layer = project.pages[0].layers[0]
    guard let hit = all.first(where: { $0.id.target.field == .layer(layer.id) }),
          let note = all.first(where: { $0.id.target.field == .notes }),
          let subtitle = all.first(where: { if case .subtitle = $0.id.target.field { return true }; return false }),
          let cue = all.first(where: { if case .cue = $0.id.target.field { return true }; return false }) else {
        throw StudioError.invalid("查找结果缺少可定位的文字。")
    }
    editor.showPageBrowser = true
    try expect(editor.revealShowText(hit, document: doc) && editor.layerID == layer.id && !editor.showPageBrowser &&
               editor.playhead == 2.5 && editor.activeSheet == nil, "从页面浏览器定位具体文字图层并移到入点")
    try expect(editor.replaceShowText(all, with: "过期", document: doc).replaced == 0 && editor.project == project,
               "面板关闭后确认回调失效")
    editor.showNotes = false
    editor.requestFindReplace()
    try expect(editor.revealShowText(note, document: doc) && editor.pageID == project.pages[1].id &&
               editor.layerID == nil && editor.showNotes, "跨幕定位备注并显示备注区")
    editor.requestFindReplace()
    try expect(editor.revealShowText(subtitle, document: doc) && editor.pageID == project.pages[0].id && editor.playhead == 1,
               "定位字幕时移动播放头")
    editor.requestFindReplace()
    try expect(editor.revealShowText(cue, document: doc) && editor.playhead == 4 && editor.project == project,
               "定位舞台提示不更改文稿")
}
