import AppKit

@MainActor
func runEnglishSampleTests() throws {
    let originalLanguage = StudioLanguage.current
    defer { StudioLanguage.current = originalLanguage }
    StudioLanguage.current = .chinese
    let assets = StudioAssets(store: try PackageStore())
    let show = try ExampleShow.makeEnglish(assets: assets)
    try show.validateStructure()
    let pages = show.pages
    try expect(show.title == "The Return of the Tonic" && show.acts.map(\.name) == ["Act I", "Act II"], "英文示例独立于界面语言")
    try expect(pages.map(\.transition) == [.dissolve, .curtain, .wipe, .cut, .iris], "游戏开局不被演示转场遮挡")
    try expect(pages[2].transitionDirection == .right && pages[1].transitionEasing == .easeInOut, "开幕和厨房转场保存方向与曲线")
    try expect(pages[0].musicLayer?.assetID == pages[1].musicLayer?.assetID &&
               pages[1].musicLayer?.continueAcrossPages == true && pages[1].musicLayer?.trimStart == 8, "续播序曲和中途排练入点")
    try expect(pages[1].advance == .musicPosition && pages[1].advanceAt == 30.5 &&
               pages[1].advanceTrackID == pages[1].musicLayer?.id, "第二幕仍由原音轨标记触发")
    try expect(pages[3].advance == .gameResult && pages[3].transitionDuration == 0, "游戏开局与结算")
    guard let game = pages[3].game, let visuals = game.visuals else { throw StudioError.invalid("英文示例缺少游戏。") }
    let module = ClapGameModule()
    try module.validation(game, duration: assets.musicDuration(on: pages[3]))
    let score = try game.settings.read(RhythmConfig.self)
    var expectedScore = EnsembleTemplate.makeScore(relay: false)
    expectedScore.cueLanguage = .english
    // 两次新建会各自产生一组音符编号，按同一位置对齐后再比较音高、起止与力度。
    try expect(score.melody.count == expectedScore.melody.count, "完整保留旋律音符数量")
    for i in score.melody.indices { expectedScore.melody[i].id = score.melody[i].id }
    try expect(score == expectedScore, "仅变更观众提示语言，保留三人分谱和完整旋律")
    try expect(game.policies[GameResult.unstarted.rawValue]?.message == "Let’s try again together", "未开局提示使用英文")

    func checkEnglish(_ value: String) throws {
        try expect(!value.isEmpty && !value.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }, "英文示例文案不完整：\(value)")
    }
    for scene in show.acts.flatMap(\.scenes) { try checkEnglish(scene.name) }
    for page in pages {
        try checkEnglish(page.name)
        try checkEnglish(page.notes)
        for layer in page.layers { try checkEnglish(layer.name) }
        var occupied: [CGRect] = []
        for layer in page.layers where layer.kind == .text {
            try checkEnglish(layer.text)
            let area = layer.transform.rect
            let text = StageTextLayout.attributed(layer)
            try expect(StageTransform.full.rect.insetBy(dx: 100, dy: 60).contains(area), "英文字幕需留出安全区：\(layer.name)")
            try expect(text.size().width < area.width && StageTextLayout.height(layer, width: area.width) <= area.height,
                       "字幕单行完整显示：\(layer.text)")
            try expect(!occupied.contains { $0.intersects(area) }, "字幕框不重叠：\(layer.text)")
            occupied.append(area)
        }
    }
    for object in visuals.objects { try checkEnglish(object.name) }

    // 新建其他内置模板时也不应改变已有编号、路径、动作、绑定和谱面。
    for template in module.templates {
        var original = try module.makeDocument(template: template.id)
        let english = try ExampleShow.englishGame(original)
        var expected = try original.settings.read(RhythmConfig.self)
        expected.cueLanguage = .english
        original.settings = try .storing(expected)
        var visuals = original.resolvedVisuals(module)
        let translated = english.resolvedVisuals(module)
        for i in visuals.objects.indices {
            let name = translated.object(visuals.objects[i].id)?.name ?? ""
            try checkEnglish(name)
            visuals.objects[i].name = name
        }
        original.visuals = visuals
        try expect(original == english, "新建英文模板只更改提示语言和对象名：\(template.id)")
    }

    let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("The Return of the Tonic.stageshow")
    try assets.store.save(show, to: file)
    StudioLanguage.current = .english
    let reopened = try PackageStore().open(file)
    try expect(reopened == show, "换界面语言重开，英文示例不重写")
    let chinese = try ExampleShow.make(assets: StudioAssets(store: try PackageStore()))
    try expect(chinese.title == "主音归来" && chinese.pages[0].layers[2].text == chinese.title, "原中文示例保持独立")
    try expect(chinese.assets.map(\.sha256).sorted() == show.assets.map(\.sha256).sorted(), "英文版保留全部原始素材")
    try expect(show.referencedAssets == Set(show.assets.map(\.id)) && show.backupAssetID != nil, "英文版保留备用画面和所有依赖")
}
