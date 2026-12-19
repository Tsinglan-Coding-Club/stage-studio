import AppKit

@MainActor func runMagicMoveTests() throws {
    let title = StageLayer(kind: .text, name: "场名", text: "旧场景")
    let poster = StageLayer(kind: .image, name: "幕布", assetID: UUID())
    let original = StagePage(layers: [title, poster], transition: .magicMove)
    var copy = original.copied().copied()
    copy.layers.reverse()
    copy.layers[1].name = "尾声"
    copy.layers[1].text = "新场景"
    copy.layers[0].assetID = UUID()
    let plan = MagicMovePlan(from: original, to: copy)
    try expect(plan.pairs.count == 2 && plan.pairs.allSatisfy { $0.basis == .origin }
               && plan.pairs[0].destination == copy.layers[1].id, "复制多次再改名、换图、重排，仍按对象身份配对")
    try expect(copy.layers[1].id != title.id && copy.layers[1].magicOriginID == title.id, "配对身份独立于编辑图层 ID")
    var source = original
    source.layers[0].magicKey = "  Lead  "
    source.layers[1].magicKey = "Back"
    var keyed = source.copied()
    try expect(keyed.layers[0].magicKey == source.layers[0].magicKey, "整页复制保留手工配对")
    let single = keyed.layers[0].copied()
    try expect(single.magicKey == nil && single.magicOriginID == nil, "页内复制获得独立身份，不抢占原对象配对")
    keyed.layers[0].magicKey = "back"
    keyed.layers[1].magicKey = "ＬＥＡＤ"
    let manual = MagicMovePlan(from: source, to: keyed)
    try expect(manual.pairs.map(\.basis) == [.key, .key] && manual.pairs[0].destination == keyed.layers[1].id,
               "手工配对覆盖复制关系，并忽略名称首尾空白、大小写和全半角")
    let reopened = try JSONDecoder().decode(StagePage.self, from: JSONEncoder().encode(keyed))
    try expect(reopened == keyed && reopened.transition == .magicMove, "配对名、原图层身份和神奇移动可保存重开")
    keyed.layers[0].magicKey = "Lead"
    let duplicate = MagicMovePlan(from: source, to: keyed)
    try expect(duplicate.pairs.isEmpty && duplicate.duplicateKeys == ["lead"] && duplicate.unmatchedKeys == ["back"],
               "同页重名或只命名一端时保留悬空信息，不擅自退回自动配对")
    var hidden = keyed.layers[0]
    hidden.hidden = true
    var music = StageLayer(kind: .music, name: "Lead")
    music.magicKey = "Lead"
    keyed.layers = [hidden, music, keyed.layers[1]]
    try expect(MagicMovePlan(from: source, to: keyed).pairs.count == 1, "隐藏对象和音轨既不配对也不制造重名")

    let nameMatch = StageLayer(kind: .text, name: "场名", text: "终幕")
    let assetMatch = StageLayer(kind: .image, name: "另一张图", assetID: poster.assetID)
    let text = StageLayer(kind: .text, name: "文字", text: "归来")
    let textMatch = StageLayer(kind: .text, name: "Title", text: "归来")
    let auto = MagicMovePlan(from: StagePage(layers: [title, poster, text]),
                             to: StagePage(layers: [assetMatch, textMatch, nameMatch]))
    try expect(auto.pairs.map(\.basis) == [.name, .asset, .text], "旧文稿可用唯一名称、素材或文字自动配对")
    let ambiguous = MagicMovePlan(from: StagePage(layers: [text, text.copied()]), to: StagePage(layers: [textMatch]))
    try expect(ambiguous.pairs.isEmpty, "多份相同文字不能靠顺序猜测配对")

    let start = StageTransform(x: 320, y: 200, width: 256, height: 160, rotation: 350, opacity: 0.4)
    let end = StageTransform(x: 2240, y: 600, width: 512, height: 320, rotation: 10, opacity: 0.8)
    let mid = MagicMovePlan.pose(from: start, to: end, progress: 0.5)
    try expect(mid.x == 1280 && mid.y == 400 && mid.width == 384 && mid.height == 240
               && mid.rotation == 360 && abs(mid.opacity - 0.6) < 0.001, "位置、尺寸、透明度和最短旋转弧同步插值")
    try expect(MagicMovePlan.pose(from: start, to: end, progress: -1) == start
               && MagicMovePlan.pose(from: start, to: end, progress: 1) == end, "两端严格保留原姿态")
    try magicMoveText()
    try magicMovePixels()
    try magicMoveMedia()
}

/// 相同配对名、不同正文，不应在同一位置同时绘制两层文字。
@MainActor private func magicMoveText() throws {
    let label = StageLayer(kind: .text, name: "Title",
        transform: .init(x: 780, y: 400, width: 1180, height: 480),
        text: "OPEN", color: "#FFFFFF", fontSize: 230)
    let source = RenderFrame(page: StagePage(background: "#000000", layers: [label]))
    let previous = StageRenderer.image(source, width: 640)
    func intensity(_ text: String, _ progress: Double) throws -> Int {
        var page = source.page.copied()
        page.transition = .magicMove
        page.layers[0].text = text
        page.layers[0].transform.x = 1780
        var target = RenderFrame(page: page, previous: previous, transitionProgress: progress)
        target.magicMove = MagicMoveSnapshot(previous: source, destination: page)
        let bitmap = StageRenderer.makeBitmap(size: CGSize(width: 640, height: 200))
        StageRenderer.render(target, into: bitmap, stretch: true)
        guard let pixels = bitmap.bitmapData else { throw StudioError.invalid("没有文字像素") }
        var brightest = 0
        for y in 0..<bitmap.pixelsHigh {
            let row = pixels.advanced(by: y * bitmap.bytesPerRow)
            for x in 0..<bitmap.pixelsWide { brightest = max(brightest, Int(row[4*x])) }
        }
        return brightest
    }
    try expect(try intensity("OPEN", 0.5) > 245, "相同文案在神奇移动中始终保持清晰")
    try expect(try intensity("BOWS", 0.5) == 0, "不同文案先后淡出淡入，不重叠成一团")
    try expect(try intensity("BOWS", 0.12) > 100 && intensity("BOWS", 0.88) > 100, "两端文案都能读出")
}

@MainActor private func magicMoveMedia() throws {
    let game = StageLayer(kind: .game, name: "互动", transform: .full)
    let video = StageLayer(kind: .video, name: "背景片", assetID: UUID(), transform: .full)
    let source = StagePage(layers: [video, game])
    let poster = StageRenderer.image(RenderFrame(page: StagePage(background: "#0000FF")), width: 64)
    let still = poster.cgImage(forProposedRect: nil, context: nil, hints: nil)
    var oldGame = 0, oldVideo = 0, newGame = 0
    let old = RenderFrame(page: source, video: { _ in oldVideo += 1; return still }, drawGame: { c in
        oldGame += 1
        c.setFillColor(NSColor.red.cgColor)
        c.fill(CGRect(x: 0, y: 0, width: 2560, height: 400))
    })
    var destination = source.copied()
    destination.transition = .magicMove
    guard let snapshot = MagicMoveSnapshot(previous: old, destination: destination) else {
        throw StudioError.invalid("无法保存神奇移动的媒体帧。")
    }
    let previous = StageRenderer.image(snapshot.previous, width: 320)
    var frame = RenderFrame(page: destination, video: { _ in still }, drawGame: { _ in newGame += 1 },
                            previous: previous, transitionProgress: 0.5)
    frame.magicMove = snapshot
    let bitmap = StageRenderer.makeBitmap(size: CGSize(width: 320, height: 100))
    for _ in 0..<2 { StageRenderer.render(frame, into: bitmap, stretch: true) }
    try expect(oldGame == 1 && oldVideo == 1 && newGame == 2, "旧游戏和旧视频只取一次，新游戏每帧只画一次")
    let top = bitmap.colorAt(x: 160, y: 25)!.usingColorSpace(.deviceRGB)!
    let bottom = bitmap.colorAt(x: 160, y: 75)!.usingColorSpace(.deviceRGB)!
    try expect(abs(top.redComponent - 0.5) < 0.04 && bottom.blueComponent > 0.95,
               "冻结游戏保持上下方向和透明背景，露出视频")
}

@MainActor private func magicMovePixels() throws {
    func swatch(_ hex: String) -> NSImage {
        StageRenderer.image(RenderFrame(page: StagePage(background: hex)), width: 64)
    }
    let red = swatch("#FF0000"), green = swatch("#00FF00"), blue = swatch("#0000FF"), white = swatch("#FFFFFF")
    func item(_ name: String, _ x: Double, width: Double = 256, opacity: Double = 1) -> StageLayer {
        StageLayer(kind: .image, name: name, assetID: UUID(),
                   transform: StageTransform(x: x, y: 400, width: width, height: 256, opacity: opacity))
    }
    let lead = item("主角", 320, opacity: 0.4), exit = item("离场", 640), enter = item("进场", 1920)
    let before = StagePage(background: "#000000", layers: [lead, exit])
    var after = before.copied()
    after.transition = .magicMove
    after.layers[0].transform.x = 2240
    after.layers[0].transform.width = 512
    after.layers[0].transform.opacity = 0.8
    after.layers[1] = enter
    var reads = 0
    var source = RenderFrame(page: before, image: { id in
        reads += 1
        return id == lead.assetID ? red : green
    })
    let previous = StageRenderer.image(source, width: 320)
    var current = RenderFrame(page: after, image: { $0 == lead.assetID ? red : blue },
                              previous: previous, transitionProgress: 0.5)
    current.magicMove = MagicMoveSnapshot(previous: source, destination: after)
    let baseline = reads
    func draw(_ frame: RenderFrame) -> NSBitmapImageRep {
        let bitmap = StageRenderer.makeBitmap(size: CGSize(width: 320, height: 100))
        StageRenderer.render(frame, into: bitmap, stretch: true)
        return bitmap
    }
    func pixel(_ row: NSBitmapImageRep, _ x: Int) -> NSColor {
        row.colorAt(x: x, y: 50)!.usingColorSpace(.deviceRGB)!
    }
    let half = draw(current)
    try expect(abs(pixel(half, 160).redComponent - 0.6) < 0.035 && pixel(half, 180).redComponent > 0.55
               && pixel(half, 186).redComponent < 0.01, "中点是单个移动并缩放的半透明对象")
    try expect(pixel(half, 40).redComponent < 0.01 && pixel(half, 280).redComponent < 0.01, "旧位置与终点均没有对象残影")
    try expect(abs(pixel(half, 80).greenComponent - 0.5) < 0.035 && abs(pixel(half, 240).blueComponent - 0.5) < 0.035,
               "未配对的对象独立淡出和淡入")
    current.page.transitionEasing = .easeIn
    let eased = draw(current)
    try expect(abs(pixel(eased, 100).redComponent - 0.5) < 0.035 && pixel(eased, 160).redComponent < 0.01,
               "缓入曲线只作用一次，过半时已走过四分之一路程")
    try expect(reads == baseline, "取完快照后不再调用旧页媒体源")
    current.page.transitionEasing = .linear
    current.transitionProgress = 0
    try expect(abs(pixel(draw(current), 40).redComponent - 0.4) < 0.035, "零进度沿用旧页完整画面")
    current.transitionProgress = 1
    try expect(abs(pixel(draw(current), 280).redComponent - 0.8) < 0.035, "结束时严格显示目标页")

    var delayed = current
    delayed.page.transitionDuration = 1
    delayed.page.layers[0].start = 0.5
    delayed.time = 0.75
    delayed.transitionProgress = 0.75
    let late = draw(delayed)
    try expect(abs(pixel(late, 160).redComponent - 0.6) < 0.035 && pixel(late, 220).redComponent < 0.01,
               "中途触发的图层在剩余时长里移动，不突然跳至全页进度")

    var cropLayer = item("裁切", 1280, width: 640)
    cropLayer.crop.right = 0.5
    let split = StageRenderer.image(RenderFrame(page: StagePage(background: "#FF0000",
        layers: [StageLayer(kind: .game, name: "", transform: .full)]), drawGame: { c in
            c.setFillColor(NSColor.blue.cgColor)
            c.fill(CGRect(x: 1280, y: 0, width: 1280, height: 800))
        }), width: 320)
    let cropSource = RenderFrame(page: StagePage(layers: [cropLayer]), image: { _ in split })
    var pan = RenderFrame(page: cropSource.page.copied(), image: { _ in split },
                          previous: StageRenderer.image(cropSource, width: 320), transitionProgress: 0.5)
    pan.page.transition = .magicMove
    pan.page.layers[0].crop = StageCrop(left: 0.5)
    pan.magicMove = MagicMoveSnapshot(previous: cropSource, destination: pan.page)
    let cropped = draw(pan)
    try expect(pixel(cropped, 145).redComponent > 0.95 && pixel(cropped, 175).blueComponent > 0.95,
               "同一素材的裁切窗口连续移动，内部画面不叠出重影")

    let mask = item("前景", 1280, width: 96)
    source.page.layers.append(mask)
    source.image = { $0 == mask.assetID ? white : red }
    current.page.layers.append(mask.copied())
    current.image = { $0 == mask.assetID ? white : red }
    current.transitionProgress = 0.5
    current.magicMove = MagicMoveSnapshot(previous: source, destination: current.page)
    let covered = draw(current)
    try expect(pixel(covered, 160).greenComponent > 0.95 && pixel(covered, 174).greenComponent < 0.01,
               "原有前景仍遮住经过的移动对象")
    source.previous = previous
    source.transitionProgress = 0.2
    try expect(MagicMoveSnapshot(previous: source, destination: after) == nil, "快速连续切页用实际合成快照平滑降级")
    source.previous = nil
    source.blackout = true
    try expect(MagicMoveSnapshot(previous: source, destination: after) == nil, "黑场来源不能暴露隐藏的舞台内容")
    source.blackout = false
    source.page.layers[0].start = 5
    try expect(MagicMoveSnapshot(previous: source, destination: after) == nil, "旧页还未入场的图层不凭空出现")
}
