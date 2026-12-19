import Foundation

/// 从外部提供只读的 1.1.1 出厂样本，不在源码包里重复存放影音素材。
@MainActor func checkLegacyExamples(at folder: URL) throws {
    let initial = StudioLanguage.current
    defer { StudioLanguage.current = initial }
    let fm = FileManager.default
    let scratch = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: scratch) }
    for name in ["主音归来.stageshow", "节奏火锅.stagegame"] {
        let old = folder.appendingPathComponent(name)
        let manifest = old.appendingPathComponent("manifest.json")
        let raw = try Data(contentsOf: manifest)
        StudioLanguage.current = .english
        let model = try EditorStore.blank()
        try model.open(old)
        let project = model.project
        try expect(project.pages.allSatisfy { $0.transitionDirection == nil && $0.transitionEasing == nil },
                   "旧工程无新转场参数")
        try expect(PlaybackPlan.concerns(in: project, assets: model.assets).isEmpty, "全部素材可离线播放")
        try expect(project.pages.allSatisfy { $0.game.map(ClapGameModule().cueLanguage) != .english }, "旧观众画面保持中文")
        let copy = scratch.appendingPathComponent(name)
        try model.save(to: copy)
        try expect(try PackageStore().open(copy) == project, "跨版本重存后内容及媒体引用完全相同")
        try expect(try Data(contentsOf: manifest) == raw, "没有改写旧工程文件")
        if project.kind == .show {
            model.selectPage(project.pages[1].id)
            let state = model.state
            let edit = TransitionEdit(model)
            edit.select(.blinds); edit.direction.wrappedValue = .up
            edit.easing.wrappedValue = .easeInOut; edit.duration.wrappedValue = 1.2
            let updated = model.project
            try expect(updated != project && model.page.transition == .blinds && model.page.transitionDirection == .up,
                       "旧页可选新转场并调整方向")
            let next = scratch.appendingPathComponent("转场副本.stageshow")
            try model.save(to: next)
            StudioLanguage.current = .chinese
            try expect(try PackageStore().open(next) == updated, "换语言、保存后重开保留新动效")
            for _ in 0..<4 { model.undo() }
            try expect(model.state == state && model.project == project, "连续撤销回到原工程，不引入新字段")
        }
    }
}

/// 读取上一版本原始示例，在同一窗口分别编辑各文稿的副本。
@MainActor func checkRelease13(at folder: URL) throws {
    let scratch = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let initial = try EditorStore.blank()
    initial.welcome = .startup
    let tabs = StudioTabs(initial)
    defer { tabs.shutdown() }
    let names = ["主音归来.stageshow","The Return of the Tonic.stageshow","星火合奏.stageshow",
                 "Sparks in Concert.stageshow","节奏火锅.stagegame","Hot Pot Rhythm.stagegame"]
    var originals: [Data] = []
    for name in names {
        let path = folder.appendingPathComponent(name)
        originals.append(try Data(contentsOf:path.appendingPathComponent("manifest.json")))
        guard let editor = try tabs.open(path,allowRepair:false) else { throw StudioError.invalid("无法打开旧版示例 " + name) }
        try expect(editor.project.pages.flatMap(\.layers).allSatisfy { $0.stretchImage == nil },
                   "首开保持旧图默认映射且不改选区 · " + name)
        try expect(!editor.dirty && PlaybackPlan.concerns(in:editor.project,assets:editor.assets).isEmpty,
                   "旧稿无修改提示或播放阻断 · " + name)
    }
    try expect(tabs.documents.count == names.count && tabs.tools.isEmpty, "中英文六个旧包独立在同一窗口")
    for (index, name) in names.enumerated() {
        let editor = tabs.documents[index]
        tabs.activate(editor.documentID)
        let initial = editor.project
        let path = folder.appendingPathComponent(name)
        try expect(tabs.focused === editor && editor.fileURL?.lastPathComponent == name, "旧稿标签身份 · " + name)
        let copy = scratch.appendingPathComponent(name)
        try editor.save(to: copy)
        try expect(try PackageStore().open(copy) == initial, "原样另存、重开后布局及音轨一致 · " + name)
        if let page = initial.pages.first(where: { $0.layers.contains { $0.kind == .image && !$0.locked } }),
           let layer = page.layers.first(where: { $0.kind == .image && !$0.locked }) {
            editor.selectPage(page.id)
            editor.selectLayer(layer.id)
            var pose = layer.pose(at:editor.playhead,includeMotion:false)
            pose.width *= 0.81
            editor.changePose(layer.id,pose:pose)
            try expect(editor.layer?.stretchImage == true && editor.dirty, "首次调宽启用新图像模式 · " + name)
            try editor.save(to:copy)
            try expect(try PackageStore().open(copy) == editor.project, "含新图像模式的工程可重开 · " + name)
            editor.undo()
            try expect(editor.project == initial, "撤销首次拉伸还原旧图模式 · " + name)
        } else {
            editor.updatePage { $0.notes += " 1.4" }
            try expect(editor.dirty, "可编辑旧版独立游戏")
            editor.undo()
            try expect(editor.project == initial, "撤销恢复独立游戏")
        }
        try expect(try Data(contentsOf:path.appendingPathComponent("manifest.json")) == originals[index],
                   "旧版文件保持原样 · " + name)
    }
}
