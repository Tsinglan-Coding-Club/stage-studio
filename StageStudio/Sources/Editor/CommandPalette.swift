import AppKit
import SwiftUI

/// 搜索索引限于本次打开的文稿。中英文名称都参与匹配，绝不以翻译后的标题派发操作。
struct StudioCommand: Identifiable {
    let id: String
    let section: String
    let title: String
    let icon: String
    let shortcut: String
    let detail: String
    let unavailable: String?
    let number: Int?
    private let names: [String]
    private let keywords: String
    fileprivate let action: (EditorStore) -> Void

    fileprivate init(_ id: String, _ section: String, _ zh: String, _ en: String, _ icon: String,
                     _ shortcut: String, _ aliases: String, _ detail: String, _ unavailable: String?,
                     number: Int? = nil, action: @escaping (EditorStore) -> Void) {
        self.id = id
        self.section = section
        self.title = L(zh, en)
        self.icon = icon
        self.shortcut = shortcut
        self.detail = detail
        self.unavailable = unavailable
        self.number = number
        self.action = action
        names = (zh == en ? [zh] : [zh, en]).map { $0.replacingOccurrences(of: "…", with: "").lowercased() }
        keywords = (names.joined(separator: " ") + " " + aliases + (number == nil ? "" : " " + detail)).lowercased()
    }

    fileprivate func rank(_ query: String, words: [Substring], keys: String?) -> Int? {
        if let keys { return shortcut.lowercased() == keys ? 0 : nil }
        if names.contains(query) { return 0 }
        if names.contains(where: { $0.hasPrefix(query) }) { return 1 }
        if names.contains(where: { $0.contains(query) }) { return 2 }
        if keywords.contains(query) { return 3 }
        return words.count > 1 && words.allSatisfy({ keywords.contains($0) }) ? 4 : nil
    }
}

struct StudioCommandIndex {
    let commands: [StudioCommand]
    private let document: UUID
    private let page: UUID
    private let layer: UUID?
    private let group: Set<UUID>
    private let object: String?
    private let editingGame: Bool
    private let browsing: Bool
    private let browserSelection: Set<UUID>?

    init(_ model: EditorStore) {
        document = model.documentID
        page = model.pageID
        layer = model.layerID
        group = model.selectedLayerIDs
        object = model.gameObjectID
        editingGame = model.editingGame
        browsing = model.showPageBrowser
        browserSelection = browsing ? model.browserSelection : nil
        commands = Self.tools(model) + Self.slides(model)
    }

    /// 快捷键按修饰键集合匹配，避免把 ⇧⌘S 误认成 ⌘S。
    private func shortcut(_ text: String) -> String? {
        guard text.contains("⌘") || text.contains("command") || text.contains("cmd") else { return nil }
        var value = text
        for (name, symbol) in [("command", "⌘"), ("cmd", "⌘"), ("shift", "⇧"), ("option", "⌥"),
                               ("alt", "⌥"), ("enter", "↩"), ("return", "↩"), ("comma", ","),
                               ("+", ""), ("-", ""), (" ", "")] {
            value = value.replacingOccurrences(of: name, with: symbol)
        }
        let key = value.filter { !"⇧⌥⌘".contains($0) }
        guard value.contains("⌘"), key.count == 1 else { return nil }
        return (value.contains("⌥") ? "⌥" : "") + (value.contains("⇧") ? "⇧" : "") + "⌘" + key
    }

    func matches(_ input: String) -> [StudioCommand] {
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: .widthInsensitive, locale: nil).lowercased()
        guard !query.isEmpty else { return commands }
        let words = query.split(whereSeparator: \.isWhitespace)
        let keys = shortcut(query)
        let digits = query.filter(\.isNumber)
        if let n = Int(digits), [digits, "#" + digits, "第" + digits + "页", digits + "页",
                                 "slide" + digits, "page" + digits].contains(query.replacingOccurrences(of: " ", with: "")) {
            return commands.filter { $0.number == n }
        }
        // 相同匹配度保留菜单顺序和剧本顺序。精确匹配的禁用项不会被其他操作替代。
        var buckets = Array(repeating: [StudioCommand](), count: 5)
        for command in commands {
            if let rank = command.rank(query, words: words, keys: keys) { buckets[rank].append(command) }
        }
        return buckets.flatMap { $0 }
    }

    /// 面板退场期间，可能已打开另一文稿、换了选区或进入了预览。只接受同一上下文的可用项。
    func perform(_ command: StudioCommand, in model: EditorStore) {
        guard command.unavailable == nil, model.canOpenEditorTool,
              model.documentID == document, model.pageID == page, model.layerID == layer, model.selectedLayerIDs == group,
              model.gameObjectID == object, model.editingGame == editingGame, model.showPageBrowser == browsing,
              !browsing || model.browserSelection == browserSelection else { return }
        model.finishDirectEditing()
        if command.number != nil {
            command.action(model)
        } else if let current = Self.tools(model).first(where: { $0.id == command.id }), current.unavailable == nil {
            current.action(model)
        }
    }

    private static func slides(_ model: EditorStore) -> [StudioCommand] {
        guard model.project.kind == .show else { return [] }
        var slides = [StudioCommand]()
        let section = L("前往页面", "Go to Slide")
        for act in model.project.acts {
            for scene in act.scenes {
                let path = act.name + "  ›  " + scene.name
                for page in scene.pages {
                    let id = page.id
                    let number = slides.count + 1
                    let label = page.name.isEmpty ? L("未命名页面", "Untitled Slide") : page.name
                    let type = page.game == nil ? "" : " 游戏 game"
                    let aliases = "前往 跳转 页面 幻灯片 slide page go to \(number) " + String(format: "%02d", number) + type
                    slides.append(StudioCommand(id.uuidString, section, label, label, page.game == nil ? "rectangle" : "gamecontroller",
                                                "", aliases, path, nil, number: number) { editor in
                        guard editor.project.locate(id) != nil else { return }
                        editor.showPageBrowser = false
                        editor.selectPage(id)
                    })
                }
            }
        }
        return slides
    }

    private static func tools(_ m: EditorStore) -> [StudioCommand] {
        var result = [StudioCommand]()
        var section = L("常用工具", "Tools")
        func add(_ id: String, _ zh: String, _ en: String, _ icon: String, _ keys: String = "",
                 aliases: String = "", detail: String = "", disabled: String? = nil,
                 _ action: @escaping (EditorStore) -> Void) {
            result.append(StudioCommand(id, section, zh, en, icon, keys, aliases, detail, disabled, action: action))
        }
        let slide = m.page
        let game = slide.game
        let showOnly = L("仅演出工程可用", "Requires a show")
        let canvas = L("请先返回画布", "Return to the canvas first")
        let structure = !m.canStructure ? showOnly : m.editingGame ? canvas : nil
        let pageEditing = m.editingGame || m.showPageBrowser ? canvas : nil
        let gameOnly = m.showPageBrowser ? canvas : (game == nil ? L("请先选择游戏页", "Select a game slide first") : nil)
        let target = m.currentCommandPage
        let single = target == nil ? L("请只选择一页", "Select one slide") : nil
        let previewBlocked = target?.game.flatMap { game -> String? in
            guard let module = GameRegistry.standard.module(game.typeID), game.dataVersion <= module.version else {
                return L("需要兼容的游戏类型", "Requires a compatible game type")
            }
            return nil
        }
        let unsupported = (game?.dataVersion ?? 0) > (m.gameModule?.version ?? -1)
        let locked = slide.layers.contains { $0.kind == .game && $0.locked }
        let gameEditing = gameOnly ?? (unsupported ? L("需要兼容的游戏类型", "Requires a compatible game type") :
                                      locked ? L("请先解锁游戏图层", "Unlock the game layer first") : nil)
        let hasLayer = m.layer != nil && m.layer?.kind != .game
        let layerOnly = pageEditing ?? (m.layer == nil ? L("请先选择图层", "Select a layer first") : nil)
        let browseReason = m.showPageBrowser ? canvas : nil

        add("assets", "素材库…", "Asset Library…", "photo.on.rectangle.angled", "⇧⌘L",
            aliases: "资源 素材 资源库 media resources browser") { $0.openResources() }
        add("transitions", "转场库…", "Transitions…", "rectangle.on.rectangle", "⌥⌘T",
            aliases: "转场 切换 动效 过渡 transition gallery effects", detail: target?.name ?? "", disabled: structure ?? single) { $0.requestTransitionGallery() }
        add("batch", "应用转场到…", "Apply Transition to…", "square.stack",
            aliases: "批量转场 套用 多页 batch transitions multiple slides",
            disabled: structure ?? (m.canBatchTransitions ? nil : L("请至少选择两页", "Select at least two slides"))) {
            $0.requestTransitionBatch()
        }
        add("preflight", "演出前检查", "Preflight", "checkmark.circle",
            aliases: "检查 预检 故障 check issues validation") { $0.refreshPreflight(); $0.activeSheet = .check }
        add("devices", "设备与输出…", "Devices & Output…", "slider.horizontal.3", "⌘,",
            aliases: "设置 偏好 观众屏 手柄 投影 校准 settings preferences display controller joy-con calibration") {
            $0.activeSheet = .preferences
        }
        if m.editingGame || m.showPageBrowser {
            add("canvas", "返回画布", "Back to Canvas", "chevron.left", aliases: "返回全剧 返回页面 exit editor") {
                $0.leaveGame(); $0.showPageBrowser = false
            }
        } else if m.canStructure {
            add("browser", "浏览全部页面", "Browse All Slides", "square.grid.2x2", aliases: "页面浏览器 排序 slide sorter") {
                $0.showPageBrowser = true
            }
        }
        add("preview", target?.game == nil ? "预览本页" : "整页试玩", target?.game == nil ? "Preview Slide" : "Playtest Slide",
            "play.rectangle", "⌘↩", aliases: "预览本页 preview slide",
            detail: target?.name ?? "", disabled: single ?? previewBlocked) { $0.startPlayback(.page) }

        section = L("文稿", "Document")
        add("save", "保存", "Save", "square.and.arrow.down", "⌘S") { $0.requestSave() }
        add("saveAs", "另存为…", "Save As…", "doc.on.doc", "⇧⌘S", aliases: "保存副本 save copy") { $0.requestSave(asCopy: true) }
        add("open", "打开…", "Open…", "folder", "⌘O", aliases: "文件 文稿 file stageshow stagegame") { $0.requestOpen() }
        add("new", "新建演出", "New Show", "doc.badge.plus", "⌘N", aliases: "新建工程 new document") { $0.requestNew() }
        add("sample", "打开《主音归来》中文示例", "Open Sample Show · 主音归来", "book",
            aliases: "两幕 中文示例 Chinese sample demo example") { $0.requestNew(example: true, english: false) }
        add("sampleEnglish", "打开英文示例", "Open Sample Show · The Return of the Tonic", "book",
            aliases: "两幕 英文示例 English sample demo example") { $0.requestNew(example: true, english: true) }
        add("log", "导出上次放映记录…", "Export Last Show Log…", "doc.text",
            aliases: "日志 performance", disabled: m.lastPerformance == nil ? L("暂无放映记录", "No show log yet") : nil) { $0.exportLastPerformance() }

        section = L("编辑", "Edit")
        add("undo", "撤销", "Undo", "arrow.uturn.backward", "⌘Z",
            disabled: m.undoTitle == nil ? L("没有可撤销的操作", "Nothing to undo") : nil) { $0.undo() }
        add("redo", "重做", "Redo", "arrow.uturn.forward", "⇧⌘Z",
            disabled: m.redoTitle == nil ? L("没有可重做的操作", "Nothing to redo") : nil) { $0.redo() }
        let selection: String
        if m.editingGame {
            selection = L("游戏图层", "Game Layer") + " · " + (m.gameSelection?.name ?? "")
        } else if hasLayer {
            selection = L("图层", "Layer") + " · " + (m.layer?.name ?? "")
        } else {
            selection = L("页面", "Slide") + " · " + slide.name
        }
        let copyReason = browseReason ?? (m.editingGame && !m.canCopyGameObject ? L("请选择可复制的游戏图层", "Select a copyable game layer") : nil)
        let canPaste = m.editingGame ? m.copiedObject != nil && m.copiedObject?.moduleID == game?.typeID
            : m.copiedLayer != nil || m.copiedLayers != nil || (m.copiedPage != nil && m.canStructure)
        add("copy", "复制", "Copy", "doc.on.doc", "⌘C", detail: selection, disabled: copyReason) { $0.copySelection() }
        add("paste", "粘贴", "Paste", "doc.on.clipboard", "⌘V",
            disabled: browseReason ?? (canPaste ? nil : L("没有可粘贴的内容", "Nothing compatible to paste"))) { $0.pasteSelection() }
        add("duplicate", "制作副本", "Duplicate", "plus.square.on.square", "⌘D", detail: selection,
            disabled: copyReason ?? (!m.editingGame && !hasLayer && !m.canStructure ? showOnly : nil)) { $0.duplicateSelection() }
        if let target = m.layer, !m.hasMultipleLayers, pageEditing == nil {
            let blocked = target.locked ? L("请先解锁图层", "Unlock the layer first") :
                target.hidden ? L("请先显示图层", "Show the layer first") : nil
            if target.kind == .text {
                add("editText", "编辑所选文字", "Edit Selected Text", "text.cursor", aliases: "修改文字 字幕 edit text",
                    detail: target.name, disabled: blocked) { $0.editText(target.id) }
            } else if [.image, .video, .game].contains(target.kind) {
                add("crop", "在画布中裁切", "Crop on Canvas", "crop", aliases: "裁剪 剪裁", detail: target.name,
                    disabled: blocked ?? (target.kind == .game ? gameEditing : nil)) { $0.beginCrop(target.id) }
            }
        }
        if let music = !m.editingGame && m.layer?.kind == .music ? m.layer : slide.musicLayer {
            add("replaceMusic", "更换音乐…", "Replace Music…", "music.note", aliases: "换歌 换曲 伴奏 replace track song",
                detail: music.name, disabled: browseReason ?? (music.locked ? L("请先解锁音乐图层", "Unlock the music layer first") : nil)) {
                $0.presentMusicReplacement(music.id)
            }
        }

        section = L("插入", "Insert")
        add("slide", "新增幻灯片…", "New Slide…", "rectangle.badge.plus", "⇧⌘M",
            aliases: "插入页面 添加页面 页面库 add slide insert", disabled: structure) { $0.libraryMode = false }
        let gameKeywords = GameRegistry.standard.modules.flatMap { module in
            [module.searchKeywords] + module.templates.map(\.searchKeywords)
        }.joined(separator: " ")
        add("game", "插入游戏页…", "Insert Game Slide…", "gamecontroller", "⇧⌘G",
            aliases: "游戏模板 拍掌 template rhythm " + gameKeywords, disabled: structure) { $0.libraryMode = true }
        add("import", "插入游戏副本…", "Insert Game Copy…", "square.and.arrow.down", "⇧⌘I",
            aliases: "导入独立游戏 import stagegame", disabled: structure) { $0.requestGameImport() }
        add("act", "新增幕", "New Act", "rectangle.stack", disabled: structure) { $0.addScene(newAct: true) }
        add("scene", "新增场景", "New Scene", "rectangle.split.3x1", disabled: structure) { $0.addScene(newAct: false) }
        add("text", "插入文字", "Insert Text", "textformat", "⇧⌘T", aliases: "字幕 文本 caption title", disabled: pageEditing) { $0.insertText() }
        add("image", "插入图片…", "Insert Image…", "photo", aliases: "照片 photo picture", disabled: browseReason) {
            if $0.editingGame { $0.addObject() } else { $0.insertMedia(.image) }
        }
        add("video", "插入视频…", "Insert Video…", "film", aliases: "影片 movie", disabled: pageEditing) { $0.insertMedia(.video) }
        add("music", "插入音乐…", "Insert Music…", "music.note", aliases: "伴奏 音轨 backing track", disabled: pageEditing) { $0.insertMedia(.music) }
        add("sound", "插入音效…", "Insert Sound Effect…", "waveform", aliases: "音频 audio sfx", disabled: pageEditing) { $0.insertMedia(.sound) }
        add("shape", "插入形状…", "Insert Shape…", "square.on.circle", aliases: "图形", disabled: browseReason) { $0.insertShape() }
        add("visualizer", "插入可视化图层", "Insert Visualizer", LayerKind.visualizer.icon, aliases: "频谱 波形 音乐可视化 spectrum visualizer", disabled: pageEditing) { $0.insertVisualizer() }

        section = L("游戏", "Game")
        if !m.editingGame {
            add("editGame", "编辑本页游戏", "Edit Game", "gamecontroller", aliases: "编辑游戏 游戏工作区 game workspace",
                disabled: gameEditing) { $0.enterGame() }
        }
        if m.gameModule is ClapGameModule {
            add("score", "谱面与玩法…", "Score & Rules…", "music.note.list",
                aliases: "分谱 写谱 拍掌 节奏 parts rhythm clap", disabled: gameEditing) { $0.openGameTool(0) }
            add("melody", "编辑旋律…", "Edit Melody…", "music.note", aliases: "写谱 melody notes",
                disabled: gameEditing) { $0.openGameTool(1) }
            add("entry", "设置加入小节…", "Set Entry Bar…", "person.2",
                aliases: "入场 加入 玩家 join players", disabled: gameEditing) { $0.openGameTool(2) }
            add("mix", "合听…", "Mix…", "slider.horizontal.3", aliases: "混音 试听 mixer",
                disabled: gameEditing) { $0.openGameTool(3) }
        } else {
            add("rules", "编辑玩法…", "Edit Rules…", "slider.horizontal.3", disabled: gameEditing) { $0.openGameTool() }
        }
        add("outcomes", "结算流程…", "Outcomes…", "arrow.triangle.branch",
            aliases: "结算 游戏结束后 settlement results", disabled: gameEditing) { $0.activeSheet = .settlement }
        add("template", "存为我的模板…", "Save as My Template…", "square.stack", disabled: gameOnly) { $0.saveAsTemplate() }
        add("export", "导出独立游戏…", "Export Standalone Game…", "square.and.arrow.up", "⇧⌘E",
            aliases: "stagegame", disabled: gameOnly) { $0.requestSave(gameOnly: true) }

        section = L("画布", "Canvas")
        add("layers", "显示图层", "Show Layers", "square.3.layers.3d", aliases: "排列 顺序 layer order", disabled: pageEditing) {
            $0.showInspector = true; $0.inspector = .layers
        }
        add("format", "图层格式", "Format Layer", "paintbrush", disabled: layerOnly) { $0.showInspector = true; $0.inspector = .object }
        add("animation", "图层动画", "Layer Animation", "move.3d", aliases: "关键帧 keyframes motion",
            disabled: layerOnly ?? (m.layer?.kind.isAudio == true ? L("请选择可视图层", "Select a visual layer") : nil)) {
            $0.showInspector = true; $0.showTimeline = true; $0.inspector = .animation
        }
        func toggle(_ id: String, _ zh: String, _ en: String, _ icon: String, _ path: ReferenceWritableKeyPath<EditorStore, Bool>) {
            let on = m[keyPath: path]
            add(id, (on ? "隐藏" : "显示") + zh, (on ? "Hide " : "Show ") + en, icon, disabled: pageEditing) {
                $0[keyPath: path].toggle()
            }
        }
        toggle("navigator", "页面导航器", "Slide Navigator", "sidebar.left", \.showNavigator)
        toggle("inspector", "属性检查器", "Inspector", "sidebar.right", \.showInspector)
        toggle("notes", "页面备注", "Slide Notes", "note.text", \.showNotes)
        toggle("timeline", "时间轴", "Timeline", "timeline.selection", \.showTimeline)
        toggle("safeArea", "舞台安全区", "Safe Area", "rectangle.dashed", \.safeArea)
        add("fit", "适合窗口", "Zoom to Fit", "arrow.up.left.and.arrow.down.right", aliases: "缩放 fit window",
            disabled: browseReason) { if $0.editingGame { $0.gameZoom = 1 } else { $0.zoom = 1 } }

        section = L("制作", "Production")
        add("sparks", "打开星火合奏示例", "Open Sparks in Concert", "sparkles",
            aliases: "示例 魔法移动 神奇移动 Magic Move sample") { $0.requestSparksShow() }
        for key in ProductionTool.allCases {
            let label = key.label
            add("production." + key.id, label.zh, label.en, label.icon, key.shortcut,
                aliases: key.keywords, disabled: key.unavailable(in: m)) { key.perform(in: $0) }
        }
        add("selectAllLayers", "全选可编辑对象", "Select All Editable Objects", "square.dashed", "⌘A",
            aliases: "多选 multi select", disabled: pageEditing) { $0.selectAllLayers() }
        if m.hasMultipleLayers, pageEditing == nil {
            section = L("对齐与分布", "Align & Distribute")
            for (index, op) in MultiLayerArrangement.allCases.enumerated() {
                let disabled = m.selectedLayerIDs.count < op.minimumCount ? L("需要至少三个对象", "Select at least three objects") : nil
                add("arrange.\(index)", op.title, op.title, "square.grid.3x1.below.line.grid.1x2",
                    aliases: "排列 分布 align distribute", disabled: disabled) { $0.arrangeSelectedLayers(op) }
            }
        }
        section = L("语言与帮助", "Language & Help")
        for (theme, zh, en) in [(StudioTheme.system,"跟随系统","System"), (.light,"浅色","Light"), (.dark,"深色","Dark")] {
            add("theme." + theme.rawValue, "界面主题 · " + zh, "Appearance · " + en, "circle.lefthalf.filled",
                aliases: "主题 颜色 theme mode") { $0.setInterfaceTheme(theme) }
        }
        if StudioLanguage.isEnglish {
            add("language", "切换为简体中文", "Switch to Simplified Chinese", "globe",
                aliases: "语言 language 中文") { $0.setInterfaceLanguage(.chinese) }
        } else {
            add("language", "切换为英文", "Switch to English", "globe",
                aliases: "语言 language 英语") { $0.setInterfaceLanguage(.english) }
        }
        add("tutorials", "教程网站", "Tutorials", "safari", aliases: "帮助 课程 教学 离线 网站 website learn tutorial") { _ in
            MainActor.assumeIsolated { StudioTutorials.open() }
        }
        add("guide", "\(StudioProduct.name) 操作指南", "\(StudioProduct.name) User Guide", "book", "⇧⌘/", aliases: "帮助 手册 help manual") { $0.activeSheet = .help }
        add("shortcuts", "键盘快捷键", "Keyboard Shortcuts", "keyboard", aliases: "按键 热键 hotkeys") { $0.activeSheet = .shortcuts }
        return result
    }
}

struct StudioCommandSearch {
    let index: StudioCommandIndex
    private(set) var query = ""
    private(set) var results: [StudioCommand]
    private(set) var cursor = 0
    var current: StudioCommand? { results.indices.contains(cursor) ? results[cursor] : nil }

    init(_ model: EditorStore) {
        index = StudioCommandIndex(model)
        results = index.commands
    }
    mutating func filter(_ value: String) {
        guard value != query else { return }
        query = value
        cursor = 0
        results = index.matches(value)
    }
    mutating func move(_ direction: Int) {
        guard !results.isEmpty else { return }
        for step in 1...results.count {
            let next = (cursor + direction * step + results.count) % results.count
            if results[next].unavailable == nil { cursor = next; return }
        }
    }
}

struct StudioCommandPalette: View {
    private let model: EditorStore
    private let dismiss: (@escaping () -> Void) -> Void
    @State private var search: StudioCommandSearch
    @State private var closing = false

    init(model: EditorStore, dismiss: @escaping (@escaping () -> Void) -> Void) {
        self.model = model
        self.dismiss = dismiss
        _search = State(initialValue: StudioCommandSearch(model))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .medium)).foregroundStyle(StudioStyle.accent)
                PaletteQueryField(value: search.query, changed: { search.filter($0) }, move: { search.move($0) },
                                  submit: { if let command = search.current { activate(command) } }, cancel: { activate(nil) })
                    .frame(height: 25)
                if !search.query.isEmpty {
                    GlyphButton(icon: "xmark.circle.fill", hint: L("清除搜索", "Clear Search")) { search.filter("") }
                }
                Button(L("取消", "Cancel")) { activate(nil) }.buttonStyle(.plain).foregroundStyle(StudioStyle.muted)
            }.padding(.horizontal, 18).frame(height: 58)
            Line()
            if search.results.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 28)).foregroundStyle(StudioStyle.faint)
                    Text(L("没有匹配的命令或页面", "No matching commands or slides")).font(.headline)
                    Text(L("试试中英文关键词、快捷键或页码。", "Try a Chinese or English keyword, a shortcut, or a slide number."))
                        .foregroundStyle(StudioStyle.muted)
                    Button(L("清除搜索", "Clear Search")) { search.filter("") }.buttonStyle(StudioButtonStyle(compact: true)).padding(.top, 6)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                results
            }
            Line()
            HStack(spacing: 16) {
                Text(L("↑↓  选择", "↑↓  Select"))
                Text(L("↩  执行", "↩  Run"))
                Text(L("Esc  关闭", "Esc  Close"))
                Spacer(minLength: 4)
                Text(L("\(search.results.count) 项", search.results.count == 1 ? "1 result" : "\(search.results.count) results")).monospacedDigit()
            }.font(.system(size: 12)).foregroundStyle(StudioStyle.muted)
                .padding(.horizontal, 18).frame(height: 37).background(StudioStyle.panel)
        }
        .background(StudioStyle.surface)
        .studioSheetSize(width: 620, height: 490)
        .onExitCommand { activate(nil) }
    }

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(search.results.indices, id: \.self) { i in
                        let item = search.results[i]
                        VStack(alignment: .leading, spacing: 3) {
                            if search.query.isEmpty && (i == 0 || search.results[i - 1].section != item.section) {
                                Text(item.section).font(.system(size: 12, weight: .semibold)).foregroundStyle(StudioStyle.muted)
                                    .padding(.leading, 11).padding(.top, 8).padding(.bottom, 3)
                            }
                            row(item, selected: i == search.cursor)
                        }.id(i)
                    }
                }.padding(.horizontal, 9).padding(.top, 4).padding(.bottom, 10)
            }
            .onChange(of: search.cursor) { _, position in proxy.scrollTo(position) }
            .onChange(of: search.query) { _, _ in proxy.scrollTo(0, anchor: .top) }
        }
    }

    private func row(_ item: StudioCommand, selected: Bool) -> some View {
        let disabled = item.unavailable != nil
        let detail = item.unavailable ?? item.detail
        let color = disabled ? StudioStyle.faint : selected ? StudioStyle.accent : StudioStyle.white
        return Button { activate(item) } label: {
            HStack(spacing: 12) {
                if let number = item.number {
                    Text(String(format: "%02d", number)).font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(StudioStyle.accent).frame(minWidth: 24)
                } else {
                    Image(systemName: item.icon).font(.system(size: 15)).foregroundStyle(color).frame(width: 24)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.title).font(.system(size: 14, weight: selected ? .semibold : .regular)).foregroundStyle(color)
                    if !detail.isEmpty {
                        Text(verbatim: detail).font(.system(size: 12)).foregroundStyle(StudioStyle.muted)
                    }
                }.lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 2)
                if !item.shortcut.isEmpty {
                    Text(item.shortcut).font(.system(size: 13, weight: .medium)).foregroundStyle(StudioStyle.muted)
                        .padding(.horizontal, 7).frame(height: 22).background(StudioStyle.field, in: RoundedRectangle(cornerRadius: 5))
                } else if !search.query.isEmpty {
                    Text(item.section).font(.system(size: 12)).foregroundStyle(StudioStyle.faint)
                }
                Image(systemName: disabled ? "lock" : "return").font(.system(size: 12))
                    .foregroundStyle(disabled ? StudioStyle.faint : StudioStyle.accent)
                    .opacity(disabled || selected ? 1 : 0).frame(width: 14)
            }.padding(.horizontal, 11).padding(.vertical, 6).frame(minHeight: 38)
                .background(StudioStyle.accent.opacity(selected ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).studioRowHover(radius: 7).disabled(disabled)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help([item.title, detail].filter { !$0.isEmpty }.joined(separator: " · "))
    }

    private func activate(_ item: StudioCommand?) {
        guard !closing, item?.unavailable == nil else { return }
        closing = true
        guard let item else { dismiss({}); return }
        let index = search.index
        dismiss { [weak model] in
            if let model { index.perform(item, in: model) }
        }
    }
}

/// 通过输入控件的命令委托处理方向键，让中文输入法先完成选字，不安装全局键盘监听。
private struct PaletteQueryField: NSViewRepresentable {
    let value: String
    let changed: (String) -> Void
    let move: (Int) -> Void
    let submit: () -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSTextField {
        let field = SearchField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 17)
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.placeholderString = L("查找命令、快捷键或页面", "Find a command, shortcut, or slide")
        field.setAccessibilityLabel(field.placeholderString)
        field.delegate = context.coordinator
        return field
    }
    private final class SearchField: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                window.makeFirstResponder(self)
            }
        }
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != value, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = value
            if value.isEmpty { field.window?.makeFirstResponder(field) }
        }
    }
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PaletteQueryField
        init(_ parent: PaletteQueryField) { self.parent = parent }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { parent.changed(field.stringValue) }
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch selector {
            case #selector(NSResponder.moveUp(_:)): parent.move(-1)
            case #selector(NSResponder.moveDown(_:)): parent.move(1)
            case #selector(NSResponder.insertNewline(_:)): parent.submit()
            case #selector(NSResponder.cancelOperation(_:)): parent.cancel()
            default: return false
            }
            return true
        }
    }
}
