import AppKit

func runTemplateNeutralityTests() throws {
    try checkGameRegistry()
    try checkSampleRegistryOrder()
    let module = ClapGameModule()
    try expect(module.templates.first?.id == "plain", "通用拍掌入口默认纯节奏模板")
    for id in ["plain", "relay"] {
        let game = try module.makeDocument(template:id)
        let design = game.resolvedVisuals(module)
        let assets = StudioAssets(store: try PackageStore())
        let template = module.templates.first { $0.id == id }!
        let (page, media) = try ExampleShow.makeGame(module, template: template, assets: assets)
        try expect(page.musicLayer != nil && media.contains { $0.name == "rhythm-practice.wav" },
                   "通用新建页用练习配乐名，与演出主题分开")
        try expect(!media.contains { $0.name.lowercased().contains("hotpot") }, "通用页面未引入主题专用素材名")
        try expect(design.neutral && !design.objects.contains { $0.id == "pot" || $0.id.hasPrefix("ingredient.") }, "新建中性模板无火锅食材")
    }
    var hotpot = try module.makeDocument(template:"hotpot")
    try expect(hotpot.resolvedVisuals(module).objects.contains { $0.id == "pot" }, "显式火锅模板保留")
    var legacy = hotpot
    legacy.templateID = "relay"; legacy.visuals = nil
    try expect(legacy.resolvedVisuals(module).objects.contains { $0.id == "pot" }, "旧接力文档未存视觉时保留原样")
    var custom = GameObject(id:"custom.test", name:"我的图层", pose:.init())
    custom.custom = true
    hotpot.visuals?.objects.append(custom)
    hotpot.visuals?.actions.append(GameAction(event:"hit", target:custom.id, motion:.pulse))
    let image = UUID(), pot = UUID()
    hotpot.images = [custom.id:image, "pot":pot]
    hotpot.templateImages = ["pot":pot]
    let plain = try module.applyingVisualTemplate("plain", to:hotpot)
    try expect(plain.settings == hotpot.settings && plain.policies == hotpot.policies, "换外观保留谱面规则结算")
    try expect(plain.visuals?.objects.contains(custom) == true && plain.visuals?.actions.contains { $0.target == custom.id } == true, "换外观保留自建图层与动作")
    try expect(plain.images == [custom.id:image] && plain.templateImages?.isEmpty == true, "中性模板移除旧内置图像引用，保留自建图像")
    let restored = try module.applyingVisualTemplate("hotpot", to:plain)
    try expect(restored.visuals?.objects.contains { $0.id == "pot" } == true, "显式模板选择可重新应用火锅")
    let data = try JSONEncoder().encode(plain)
    let reopened = try JSONDecoder().decode(GameDocument.self, from:data)
    try expect(reopened == plain && reopened.resolvedVisuals(module).neutral, "中性样式可保存重开")

    let originalLanguage = StudioLanguage.current
    defer { StudioLanguage.current = originalLanguage }
    StudioLanguage.current = .english
    var english = try module.makeDocument(template:"plain")
    english.visuals?.objects.append(custom)
    let chineseCues = english.settings
    for id in ["hotpot", "plain"] {
        english = try module.applyingVisualTemplate(id, to:english)
        let expected = try ExampleShow.englishGame(module.makeDocument(template:id))
        for object in english.resolvedVisuals(module).objects where !object.custom {
            try expect(object.name == expected.visuals?.object(object.id)?.name, "英文页面模板使用与新建相同的内置名称")
        }
        try expect(english.visuals?.object(custom.id)?.name == custom.name, "英文模板切换保留自建层名称")
        try expect(english.settings == chineseCues && module.cueLanguage(in:english) == .chinese, "英文界面切换外观保留中文观众提示")
    }
    StudioLanguage.current = .chinese
    var englishCues = try english.settings.read(RhythmConfig.self)
    englishCues.cueLanguage = .english
    english.settings = try .storing(englishCues)
    let chinese = try module.applyingVisualTemplate("hotpot", to:english)
    try expect(chinese.visuals?.object("pot")?.name == "锅身", "中文界面新建的模板对象使用中文名称")
    try expect(chinese.settings == english.settings && module.cueLanguage(in:chinese) == .english, "中文界面切换外观保留英文观众提示")

}

private func checkGameRegistry() throws {
    let modules = GameRegistry.standard.modules
    try expect(Set(modules.map(\.id)).count == modules.count, "注册表类型 ID 全局唯一")
    for module in modules {
        try expect(Set(module.templates.map(\.id)).count == module.templates.count,
                   "类型内模板 ID 唯一：\(module.id)")
    }
    let released = GameRegistry.builtInModules.map(\.id)
    try expect(Array(modules.prefix(released.count)).map(\.id) == released, "测试注册表沿用正式模块列表和顺序")
    try expect(!released.contains("demo.color-cue") && !released.contains("org.stage.constellation.v1"), "测试类型不进入正式注册表")
    // 已发布 ID 属于文稿兼容契约；新增类型或模板无需修改这些断言。
    for (id, templates) in ["org.stage.clap-rhythm.v1": ["plain", "relay", "hotpot"],
                            "org.stage.constellation.v1": ["constellation"], "demo.color-cue": ["block"]] {
        let module = try GameRegistry.standard.require(id)
        try expect(Set(templates).isSubset(of: Set(module.templates.map(\.id))), "原有类型与模板 ID 保持可读取：\(id)")
    }
}

private func checkSampleRegistryOrder() throws {
    let original = GameRegistry.standard
    defer { GameRegistry.standard = original }
    GameRegistry.standard = GameRegistry(modules: Array(original.modules.reversed()))
    try expect(GameRegistry.standard.modules.first?.id != ClapGameModule.typeID, "回归先把其他类型放到拍掌前面")
    let assets = StudioAssets(store: try PackageStore())
    let shows = [try ExampleShow.make(assets: assets),
                 try ExampleShow.makeSparks(assets: assets, english: false),
                 try ExampleShow.makeSparks(assets: assets, english: true)]
    for show in shows {
        let games = show.pages.compactMap(\.game)
        try expect(games.count == 1 && games[0].typeID == "org.stage.clap-rhythm.v1" && games[0].templateID == "hotpot",
                   "注册表重排后示例仍使用拍掌火锅：\(show.title)")
        try expect(games[0].resolvedVisuals(ClapGameModule()).objects.contains { $0.id == "pot" }, "示例保留火锅视觉")
    }
}
