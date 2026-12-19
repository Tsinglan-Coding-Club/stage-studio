import AppKit
import SwiftUI

/// 标题栏和文档修改标记由 NSWindow 提供。此处只放文档路径、演出控制和编辑命令。
struct MainToolbar: View {
    @ObservedObject var model: EditorStore
    let compact: Bool
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: compact ? 7 : 11) {
                GlyphButton(icon: "sidebar.left", hint: model.showNavigator ? L("隐藏导航器", "Hide Navigator") : L("显示导航器", "Show Navigator"), size: 30) {
                    model.showNavigator.toggle()
                }
                documentMenu
                if model.dirty { Circle().fill(StudioStyle.amber).frame(width: 6, height: 6).help(L("有未保存的更改", "Unsaved changes")) }
                path
                Spacer(minLength: 8)
                if let player = model.player {
                    Button { player.retry() } label: { Label(L("重来", "Replay"), systemImage: "arrow.counterclockwise") }
                        .buttonStyle(StudioButtonStyle()).help(L("重来  R", "Replay  R"))
                    Button { model.endPlayback() } label: { Label(L("返回编辑", "Back to Editor"), systemImage: "stop.fill") }
                        .buttonStyle(StudioButtonStyle(primary: true)).help(L("退出预览  Esc", "Exit Preview  Esc"))
                } else {
                    playback
                }
            }
            .padding(.horizontal, 14).frame(height: compact ? 43 : 49).background(StudioStyle.panel)
            if model.player == nil {
                Line()
                HStack(spacing: compact ? 1 : 4) {
                    if model.canStructure {
                        tool(L("页面", "Slide"), "plus", hint: L("从页面库插入幻灯片", "Insert a slide from the library  ⇧⌘M"), active: true) { openLibrary(games: false) }
                        tool(L("浏览全部", "Browse"), "square.grid.2x2", hint: L("浏览和批量编排页面", "Browse and organize slides")) {
                            model.finishDirectEditing()
                            model.showPageBrowser = true
                        }
                        separator
                    }
                    tool(L("文字", "Text"), "textformat", hint: L("插入文字并在画布上编辑  ⇧⌘T", "Insert a text box on the canvas  ⇧⌘T")) { model.insertText() }
                    tool(L("形状", "Shape"), "square.on.circle", hint: L("插入形状", "Insert a shape")) { model.insertShape() }
                    ForEach([LayerKind.image, .video, .music, .sound], id: \.self) { kind in
                        tool(kind.title, kind.icon, hint: L("插入", "Insert ") + kind.title, iconOnly: compact && StudioLanguage.isEnglish) {
                            model.finishDirectEditing()
                            model.insertMedia(kind)
                        }
                    }
                    tool(LayerKind.visualizer.title, LayerKind.visualizer.icon, hint: L("插入可视化图层", "Insert Visualizer"), iconOnly: compact) {
                        model.insertVisualizer()
                    }
                    if model.canStructure {
                        tool(L("游戏模板", "Game"), "gamecontroller", hint: L("从模板插入游戏页  ⇧⌘G", "Insert a game slide from a template  ⇧⌘G")) { openLibrary(games: true) }
                    }
                    if model.canStructure {
                        tool(L("转场", "Transitions"), "rectangle.on.rectangle.angled",
                             hint: L("选择并预览本页转场  ⌥⌘T", "Browse and preview transitions  ⌥⌘T"),
                             iconOnly: compact && !StudioLanguage.isEnglish) { model.requestTransitionGallery() }
                    }
                    separator
                    history
                    productionMenu
                    Spacer(minLength: 2)
                    tool(L("资源", "Assets"), "photo.on.rectangle.angled", hint: L("打开资源库", "Open the asset library  ⇧⌘L")) { model.openResources() }
                    tool(L("图层", "Layers"), "square.3.layers.3d", hint: L("查看图层与排列顺序", "View and reorder layers"), active: model.showInspector && model.inspector == .layers) {
                        model.showInspector = true
                        model.inspector = .layers
                    }
                    separator
                    layoutMenu
                    GlyphButton(icon: "sidebar.right", hint: model.showInspector ? L("隐藏检查器", "Hide Inspector") : L("显示检查器", "Show Inspector"), size: 30) {
                        model.showInspector.toggle()
                    }
                }
                .padding(.horizontal, 14).frame(height: compact ? 41 : 47).background(StudioStyle.surface)
            }
        }.lineLimit(1)
    }
    private var separator: some View {
        Line(vertical: true).frame(height: 21).padding(.horizontal, compact ? 5 : 9)
    }
    private func openLibrary(games: Bool) {
        model.finishDirectEditing()
        model.libraryMode = games
    }
    private var documentTitleWidth: CGFloat {
        let font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        let size = (model.project.title as NSString).size(withAttributes: [.font: font])
        return min(compact ? 160 : 220, max(58, ceil(size.width) + 27))
    }
    private var documentMenu: some View {
        Menu {
            Button(L("新建演出", "New Show")) { model.requestNew() }
            Button(L("打开…", "Open…")) { model.requestOpen() }
            ProductionToolButton(model: model, tool: .welcome)
            Menu(L("打开两幕示例", "Open Sample Show")) {
                Button("主音归来 · 中文") { model.requestNew(example: true, english: false) }
                Button("The Return of the Tonic · English") { model.requestNew(example: true, english: true) }
                Divider()
                Button("星火合奏 · 中文") { model.requestSparksShow(english: false) }
                Button("Sparks in Concert · English") { model.requestSparksShow(english: true) }
            }
            Divider()
            Button(L("保存", "Save")) { model.requestSave() }
            Button(L("另存为…", "Save As…")) { model.requestSave(asCopy: true) }
            ProductionToolButton(model: model, tool: .versionHistory)
            Button(L("重命名…", "Rename…")) { model.promptName(L("文档名称", "Document name"), current: model.project.title, apply: model.renameProject) }
            if model.page.game != nil {
                Divider()
                Button(L("存为我的模板…", "Save as My Template…")) { model.saveAsTemplate() }
                Button(L("导出独立游戏…", "Export Standalone Game…")) { model.requestSave(gameOnly: true) }
            }
            Divider()
            Button(L("操作指南", "User Guide")) { model.activeSheet = .help }
        } label: {
            Text(model.project.title).font(.system(size: 14, weight: .semibold)).truncationMode(.middle)
        }
        .menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true)
        .frame(width: documentTitleWidth, alignment: .leading)
        .tint(StudioStyle.white).disabled(model.player != nil)
        .help((model.fileURL?.lastPathComponent ?? model.project.title) + L(" · 文件与保存", " · File and Save"))
    }
    private var path: some View {
        HStack(spacing: 9) {
            if model.project.kind == .show, let (act, scene) = model.actScene {
                chevron
                Text(act.name)
                chevron
                Text(scene.name)
            } else {
                chevron
                Text(L("独立游戏", "Standalone Game"))
            }
            chevron
            Text(model.page.name.isEmpty ? L("未命名页面", "Untitled Slide") : model.page.name)
            if let layer = model.layer {
                chevron
                Text(layer.name).fontWeight(.medium).foregroundStyle(StudioStyle.white)
            }
        }.font(.system(size: 12.5)).foregroundStyle(StudioStyle.muted)
            .help(([model.project.title, model.actScene?.0.name, model.actScene?.1.name, model.page.name, model.layer?.name] as [String?])
                .compactMap { $0 }.joined(separator: "  /  "))
    }
    private var chevron: some View {
        Image(systemName: "chevron.right").font(.system(size: 9, weight: .medium)).foregroundStyle(StudioStyle.faint)
    }
    private var playback: some View {
        HStack(spacing: compact ? 7 : 10) {
            GlyphButton(icon: "magnifyingglass", hint: L("查找命令或跳转页面  ⇧⌘P", "Find a command or slide  ⇧⌘P"), size: 28) {
                model.requestCommands()
            }.disabled(!model.canOpenEditorTool)
            GlyphButton(icon: "folder", hint: L("打开  ⌘O", "Open  ⌘O"), size: 28) { model.requestOpen() }
            GlyphButton(icon: "square.and.arrow.down", hint: L("保存  ⌘S", "Save  ⌘S"), size: 28) { model.requestSave() }
            Line(vertical: true).frame(height: 20)
            GlyphButton(icon: "checkmark.circle", hint: L("演出前检查", "Preflight"), size: 28) {
                model.finishDirectEditing()
                model.refreshPreflight()
                model.activeSheet = .check
            }
            Button(L("从本页预览", "Preview")) { model.startPlayback(.page) }
                .buttonStyle(StudioButtonStyle()).help(model.page.game == nil ? L("从播放头预览本页  ⌘↩", "Preview from the playhead  ⌘↩") : L("从头试玩本页  ⌘↩", "Playtest this slide from the start  ⌘↩"))
            Button(L("排练", "Rehearse")) { model.startRehearsal() }
                .buttonStyle(StudioButtonStyle()).help(L("从本页开始排练", "Rehearse from this slide  ⌥⌘R"))
            Button(L("开始演出", "Present")) { model.startPlayback(.show) }
                .buttonStyle(StudioButtonStyle(primary: true)).help(L("从当前页开始演出  ⌥⌘↩", "Present from this slide  ⌥⌘↩"))
        }.fixedSize()
    }
    private var history: some View {
        HStack(spacing: 2) {
            tool(L("撤销", "Undo"), "arrow.uturn.backward", hint: L("撤销", "Undo ") + (model.undoTitle ?? "") + "  ⌘Z", iconOnly: compact || StudioLanguage.isEnglish) {
                if let manager = textUndoManager, manager.canUndo { manager.undo() }
                else { model.undo() }
            }.disabled(model.undoTitle == nil && model.inlineText == nil && textUndoManager?.canUndo != true)
            tool(L("重做", "Redo"), "arrow.uturn.forward", hint: L("重做", "Redo ") + (model.redoTitle ?? "") + "  ⇧⌘Z", iconOnly: compact || StudioLanguage.isEnglish) {
                if let manager = textUndoManager, manager.canRedo { manager.redo() }
                else { model.redo() }
            }.disabled(model.redoTitle == nil && textUndoManager?.canRedo != true)
        }
    }
    private var textUndoManager: UndoManager? {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.undoManager
    }
    private var productionMenu: some View {
        Menu {
            ForEach(ProductionTool.stage) { key in ProductionToolButton(model: model, tool: key) }
            Divider()
            ForEach(ProductionTool.animation) { key in ProductionToolButton(model: model, tool: key) }
            Divider()
            ProductionToolButton(model: model, tool: .findReplace)
            ProductionToolButton(model: model, tool: .versionHistory)
        } label: {
            if compact {
                Image(systemName: model.isAnimationBrushActive ? "paintbrush.fill" : "wand.and.stars")
                    .accessibilityLabel(L("制作", "Production"))
            } else {
                Label(L("制作", "Production"), systemImage: model.isAnimationBrushActive ? "paintbrush.fill" : "wand.and.stars")
            }
        }.menuStyle(.borderlessButton).fixedSize().tint(model.isAnimationBrushActive ? StudioStyle.accent : StudioStyle.muted)
            .help(model.animationBrush.map { L("已复制动画 · ", "Animation copied · ") + $0.sourceName } ??
                  L("制作 · 母版、字幕、混音、难度与动画", "Production · Masters, captions, audio, game difficulties and animation"))
    }
    private var layoutMenu: some View {
        Menu {
            Menu("语言 · Language") {
                ForEach(StudioLanguage.allCases) { language in
                    Button { model.setInterfaceLanguage(language) } label: {
                        if language == StudioLanguage.current { Label(language.nativeName, systemImage: "checkmark") }
                        else { Text(verbatim: language.nativeName) }
                    }
                }
            }.disabled(!model.canSwitchLanguage)
            Divider()
            Menu(L("界面主题", "Appearance")) {
                ForEach(StudioTheme.allCases) { theme in
                    Button { model.setInterfaceTheme(theme) } label: {
                        if StudioTheme.current == theme { Label(theme.title, systemImage: "checkmark") }
                        else { Text(theme.title) }
                    }
                }
            }
            WorkspaceLayoutMenu(model: model)
            Divider()
            Toggle(L("页面导航器", "Slide Navigator"), isOn: $model.showNavigator)
            Toggle(L("属性检查器", "Inspector"), isOn: $model.showInspector)
            Toggle(L("页面备注", "Presenter Notes"), isOn: $model.showNotes)
            Toggle(L("时间轴", "Timeline"), isOn: $model.showTimeline)
            Divider()
            Toggle(L("舞台安全区（5%）", "Stage Safe Area (5%)"), isOn: $model.safeArea)
            Button(L("适合窗口", "Fit to Window")) { model.zoom = 1 }
        } label: { Label(L("显示", "View"), systemImage: "rectangle.3.group") }
            .menuStyle(.borderlessButton).fixedSize().tint(StudioStyle.muted).help(L("显示面板、备注与舞台安全区", "Show panels, notes, and the stage safe area"))
    }
    private func tool(_ title: String, _ symbol: String, hint: String, active: Bool = false, iconOnly: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                if !iconOnly { Text(title).font(.system(size: 13, weight: active ? .semibold : .medium)) }
            }.fixedSize().padding(.horizontal, compact ? 6 : (StudioLanguage.isEnglish ? 7 : 9)).frame(height: 30).contentShape(Rectangle())
        }.buttonStyle(EditorToolStyle(active: active)).help(hint).accessibilityLabel(title)
    }
}

private struct EditorToolStyle: ButtonStyle {
    let active: Bool
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(active ? StudioStyle.accent : StudioStyle.muted)
            .background((active ? StudioStyle.accent : Color.black)
                .opacity(configuration.isPressed ? 0.15 : active ? 0.10 : enabled && hovered ? 0.055 : 0), in: RoundedRectangle(cornerRadius: 6))
            .opacity(enabled ? 1 : 0.38)
            .onHover { hovered = $0 }
            .studioPointer(.pointingHand)
    }
}
