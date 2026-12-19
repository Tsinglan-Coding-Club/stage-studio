import AppKit

private func captionRejects(_ body: () throws -> Void) -> Bool {
    do { try body(); return false } catch { return true }
}

private func checkCaptionTiming() throws {
    let first = SubtitleCue(start: 0.25, end: 1.25, text: "短句")
    let long = SubtitleCue(start: 0, end: 10, text: "长句")
    let second = SubtitleCue(start: 1.25, end: 4, text: "第二行")
    var track = SubtitleTrack(items: [first, second, long])
    try expect(track.items == [long, first, second] && track.endTime == 10, "导入按时间稳定排序并取最后结束时间")
    try expect(track.active(at: 0.25) == [long, first], "重叠字幕同时显示")
    try expect(track.active(at: 1.25) == [long, second] && track.active(at: 10).isEmpty, "相邻字幕只显示一次")
    try expect(track.active(at: .nan).isEmpty && track.active(at: -1).isEmpty, "异常时钟不显示字幕")
    try expect(track.overlapping(from: 1.25, to: 4) == [long, second], "时间轴查询采用半开区间")
    track.enabled = false
    try expect(track.active(at: 1).isEmpty && track.overlapping(from: 0, to: 0.25) == [long], "关闭观众字幕仍可编辑")
    track.enabled = true
    track.items[0] = long.adjusted(.move, delta: 12)
    try expect(track.items[0] == first && track.active(at: 15).first?.id == long.id, "移动后索引重建")
    try expect(first.adjusted(.move, delta: -100).end == 1, "负向拖动到零时保持时长")
    try expect(first.adjusted(.move, delta: 90_000).start == 86_399, "超过一天时保持时长并限幅")
    try expect(first.adjusted(.start, delta: 9).start == 1.249 && first.adjusted(.end, delta: -9).end == 0.251, "裁切保留一毫秒")
    let encoded = try JSONEncoder().encode(track)
    try expect(!String(decoding: encoded, as: UTF8.self).contains("latestEnd"), "不将索引写入工程")
    let restored = try JSONDecoder().decode(SubtitleTrack.self, from: encoded)
    try expect(restored == track && restored.active(at: 15).first?.id == long.id, "打开工程后恢复索引")
    var dense = (0..<2_000).map { SubtitleCue(start: Double($0), end: Double($0) + 0.7, text: "\($0)") }
    dense.append(SubtitleCue(start: 0.1, end: 2_000, text: "长段"))
    let denseTrack = SubtitleTrack(items: dense)
    try expect(denseTrack.active(at: 1999.3).map(\.text) == ["长段", "1999"], "长短字幕交叠时可直接定位末尾")
    try expect(denseTrack.active(at: 1).map(\.text) == ["长段", "1"], "倒退后立即取当前时间的字幕")

    let a = StageCue(time: 4, text: "上场", leadTime: 1, kind: .cast)
    let b = StageCue(time: 4, text: "道具", leadTime: 3, kind: .props)
    let c = StageCue(time: 8, text: "下场", leadTime: 0)
    var page = StagePage()
    page.stageCues = [a, b, c]
    let early = page.stageCueStatus(at: 0)
    try expect(early.current == nil && early.next == a && early.remaining == 4 && !early.isWarning, "提示前显示下条和倒计时")
    let ready = page.stageCueStatus(at: 1)
    try expect(ready.isWarning && ready.nextGroup.count == 2 && ready.nextText?.contains("道具") == true, "同刻提示取最早提醒")
    try expect(Array(StageCueStatus.visible([a, b, c], in: 4...7)) == [a, b], "标尺按可见范围取同一时刻全部提示")
    try expect(StageCueStatus([StageCue(time: 3.2, text: "X", leadTime: 0.1)], at: 3.1).isWarning, "小数秒提醒边界不因浮点误差迟到")
    let now = page.stageCueStatus(at: 4)
    try expect(now.current == a && now.currentGroup.count == 2 && now.next == c && now.remaining == 4, "到点切换一组提示")
    try expect(now.currentText == ready.nextText && !page.stageCueStatus(at: 7.99).isWarning, "提前量为零不提前高亮")
    let end = page.stageCueStatus(at: 8)
    try expect(end.current == c && end.next == nil && end.remaining == nil, "最后提示保留到离页")
    try expect(page.stageCueStatus(at: 0).current == nil && page.stageCueStatus(at: .nan).next == nil, "重播无过期提示")
    page.stageCues = [c, b]
    try expect(captionRejects { try page.validateCaptionTracks { _ in } }, "失序舞台提示不进入二分查询")
    page.stageCues = [a]
    page.subtitleTrack = track
    page.copyCaptionTracks(standalone: false)
    try expect(page.stageCues?.first?.id != a.id && page.subtitleTrack?.items.first?.id != first.id, "复制轨道重建标识")
    page.copyCaptionTracks(standalone: true)
    try expect(page.stageCues == nil && page.subtitleTrack == nil, "独立游戏不携带本页字幕和提示")
}

private func checkCaptionSRT() throws {
    let source = "\u{feff}12\r\n01:02:03,050 --> 01:02:04,010\r\n再见\r\nGoodbye\r\n \r\n00:00:00.4 --> 00:00:01.25\r\n欢迎\r\n"
    let items = try CaptionSRT.parse(Data(source.utf8))
    try expect(items.count == 2 && items[0].start == 0.4 && items[0].end == 1.25, "兼容 UTF-8 BOM、CRLF、可选序号及小数点")
    try expect(items[1].start == 3723.05 && items[1].end == 3724.01 && items[1].text == "再见\nGoodbye", "跨小时和双语换行无损")
    let utf16 = "1\r00:00:03,004 --> 00:00:04,008\r测试".data(using: .utf16)!
    try expect(try CaptionSRT.parse(utf16).first?.text == "测试", "带 BOM 的 UTF-16 和旧式换行")
    let data = try CaptionSRT.export(SubtitleTrack(items: items))
    let text = String(decoding: data, as: UTF8.self)
    try expect(text.hasPrefix("1\n00:00:00,400 --> 00:00:01,250") && text.hasSuffix("再见\nGoodbye\n\n"), "导出规范毫秒与连续序号")
    let roundTrip = try CaptionSRT.parse(data)
    try expect(roundTrip.map(\.text) == items.map(\.text) && roundTrip.map(\.start) == items.map(\.start), "SRT 导出再导入一致")
    for bad in ["", "1", "1\n00:00:00,000 --> 00:00:03,000\n", "00:60:00,000 --> 00:61:00,000\nX",
                "1\n00:00:03,000 --> 00:00:03,000\nX", "2\n00:00:04,000 --> 00:00:03,000\nX",
                "00:00:00,000 --> 24:00:00,001\nX", "00:00:00,000 --> 00:00:01,000\nX\n2\n00:00:01,000 --> 00:00:02,000\nY",
                "00:00:01,00x --> 00:00:03,000\nA", "00:00:01,000 --> 00:00:03,000\n" + String(repeating: "字", count: 1400)] {
        try expect(captionRejects { _ = try CaptionSRT.parse(Data(bad.utf8)) }, "错误字幕须整份拒绝")
    }
    try expect(captionRejects { _ = try CaptionSRT.parse(Data([0xC0, 0xFF])) }, "编码错误不会变成乱码字幕")
    try expect(!SubtitleCue.validText("甲\n \n乙") && !StageCue.validText("\t "), "拒绝内嵌空行与空提示")
    try expect(!SubtitleCue(start: 0.0004, end: 0.0006, text: "X").validTiming, "跨过舍入边界仍须达到一毫秒")
    try expect(!StageCue(time: -1, text: "X").valid && !StageCue(time: 0, text: "X", leadTime: .infinity).valid, "无效提示时间被拦截")
    var invalid = SubtitleTrack(items: items)
    invalid.style.backgroundOpacity = 1.1
    try expect(captionRejects { try invalid.validate() }, "无效样式不进入演出")
}

private func checkCaptionRuler(_ model: EditorStore) throws {
    var draft = CaptionDraft(model: model)
    draft.time = 2
    draft.appendSubtitle()
    draft.time = 8
    draft.appendCue()
    let view = CaptionViewport(center: 5, span: 10, length: 10, width: 500)
    let move = view.hit(CGPoint(x: 140, y: 30), draft: draft)
    view.drag(move, location: 190, delta: 50, draft: &draft)
    try expect(draft.subtitle?.start == 3 && draft.subtitle?.end == 6, "整块平移并定位")
    view.drag(move, location: 240, delta: 100, draft: &draft)
    try expect(draft.subtitle?.start == 4 && draft.subtitle?.end == 7, "拖动使用同一按下快照，不重复加偏移")
    let trim = view.hit(CGPoint(x: 349, y: 32), draft: draft)
    view.drag(trim, location: 299, delta: -50, draft: &draft)
    try expect(draft.subtitle?.end == 6 && draft.time < 6, "右端裁切预览最后一毫秒")
    let flag = view.hit(CGPoint(x: 402, y: 55), draft: draft)
    view.drag(flag, location: 302, delta: -100, draft: &draft)
    try expect(draft.cue?.time == 6 && draft.time == 6, "旗标拖动改变操作员提示时间")
    let scrub = view.hit(CGPoint(x: 200, y: 12), draft: draft)
    view.drag(scrub, location: 100, delta: -100, draft: &draft)
    try expect(draft.time == 2 && draft.cue?.time == 6, "拖动标尺只定位")
    draft.remove()
    try expect(draft.cues.isEmpty && draft.subtitle != nil, "删除后回到另一条轨道")
    try draft.install([SubtitleCue(start: 1, end: 2, text: "合并")], merge: true)
    try expect(draft.track.items.count == 2 && draft.track.items.first?.text == "合并", "合并按时间排列")
    try draft.install([SubtitleCue(text: "替换")], merge: false)
    try expect(draft.track.items.map(\.text) == ["替换"], "替换不保留原字幕")
}

@MainActor func runCaptionCueTests() throws {
    try checkCaptionTiming()
    try checkCaptionSRT()
    let model = try EditorStore.blank()
    try checkCaptionRuler(model)
    let original = model.state
    model.activeSheet = .captions
    var draft = CaptionDraft(model: model)
    draft.time = 1
    draft.appendSubtitle()
    draft.track.style.background = "#FF0000"
    draft.track.style.backgroundOpacity = 1
    draft.track.style.position = .top
    draft.track.style.color = "#FFFFFF"
    draft.time = 0
    draft.appendCue()
    try expect(model.state == original && model.undoTitle == nil, "取消前草稿不修改工程")
    try draft.apply(to: model)
    let revised = model.state
    try expect(model.page.subtitleTrack == draft.track && model.page.stageCues == draft.cues, "结束编辑一次提交两条轨道")
    try expect(captionRejects { try draft.apply(to: model) }, "旧草稿不覆盖已经变化的轨道")
    model.activeSheet = nil
    model.undo()
    try expect(model.state == original && model.undoTitle == nil, "字幕和提示整批撤销")
    model.redo()
    try expect(model.state == revised, "重做两轨和样式")
    let page = model.page
    let copy = page.copied()
    try expect(copy.subtitleTrack?.items.first?.id != page.subtitleTrack?.items.first?.id &&
               copy.stageCues?.first?.id != page.stageCues?.first?.id, "整页复制后轨道标识独立")
    var show = model.project
    show.acts[0].scenes[0].pages.append(copy)
    try show.validateStructure()
    show.acts[0].scenes[0].pages[1].stageCues = page.stageCues
    try expect(captionRejects { try show.validateStructure() }, "报告跨页面重复的提示编号")
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("两轨.stageshow")
    try model.assets.store.save(model.project, to: file)
    try expect(try PackageStore().open(file) == model.project, "真实文稿保存并重开字幕与舞台提示")

    var triggerPage = page
    var layer = StageLayer(kind: .text, name: "动作")
    layer.animationTrigger = AnimationTrigger(kind: .stageCue, cueID: draft.cues[0].id)
    triggerPage.layers = [layer]
    let linked = triggerPage.copied()
    try expect(linked.layers[0].animationTrigger?.cueID == linked.stageCues?.first?.id, "复制页触发器指向新提示")
    model.updatePage("测试引用") { $0 = triggerPage }
    model.captionCueID = draft.cues[0].id
    var protected = CaptionDraft(model: model)
    protected.remove()
    try expect(protected.reference == "动作" && protected.cues == draft.cues, "双击提示定位且已链接的提示不能误删")
    var output = page
    output.background = "#000000"
    output.layers = []
    func pixels(_ seconds: Double, blackout: Bool = false) -> (top: Int, bottom: Int) {
        let frame = RenderFrame(page: output, time: seconds, blackout: blackout)
        let bitmap = StageRenderer.image(frame, width: 512).representations.first as! NSBitmapImageRep
        var top = 0, bottom = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      max(c.redComponent, c.greenComponent, c.blueComponent) > 0.1 else { continue }
                if y < bitmap.pixelsHigh / 2 { top += 1 } else { bottom += 1 }
            }
        }
        return (top, bottom)
    }
    try expect(pixels(0) == (0, 0), "操作员舞台提示绝不渲染到观众屏")
    let top = pixels(1)
    try expect(top.top > 10 && top.bottom == 0, "字幕按起点和顶部位置渲染")
    output.subtitleTrack?.style.position = .bottom
    let bottom = pixels(2)
    try expect(bottom.top == 0 && bottom.bottom > 10, "调整位置实时生效")
    try expect(pixels(4) == (0, 0) && pixels(2, blackout: true) == (0, 0), "到期和遮幕都移除字幕")
}
