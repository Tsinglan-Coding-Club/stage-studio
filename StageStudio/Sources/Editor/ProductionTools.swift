import AppKit
import SwiftUI

/// AppKit 菜单、工具栏和命令搜索都以当前文稿和选区决定可用工具。
enum ProductionTool: String, CaseIterable, Identifiable {
    case masters, captions, mixer, beatAnalysis, difficulties
    case motionPath, animationTrigger, motionPresets, copyAnimation, pasteAnimation, endBrush
    case findReplace, versionHistory, workspaceLayouts, defaultLayout, welcome, agentCollaboration

    var id: String { rawValue }
    var label: (zh: String, en: String, icon: String) {
        switch self {
        case .masters: return ("母版与全局样式…", "Masters & Global Styles…", "rectangle.3.group")
        case .captions: return ("字幕与舞台提示…", "Captions & Stage Cues…", "captions.bubble")
        case .mixer: return ("多音轨混音台…", "Audio Mixer…", "slider.horizontal.3")
        case .beatAnalysis: return ("自动节拍分析…", "Beat Analysis…", "waveform.badge.magnifyingglass")
        case .difficulties: return ("游戏难度版本…", "Game Difficulties…", "gamecontroller")
        case .motionPath: return ("运动路径与动画曲线…", "Motion Path & Easing…", "point.topleft.down.curvedto.point.bottomright.up")
        case .animationTrigger: return ("触发器与音乐驱动动画…", "Triggers & Beat Motion…", "bolt")
        case .motionPresets: return ("动画预设与格式刷…", "Presets & Animation Brush…", "paintbrush")
        case .copyAnimation: return ("复制动画", "Copy Animation", "doc.on.doc")
        case .pasteAnimation: return ("粘贴动画", "Paste Animation", "doc.on.clipboard")
        case .endBrush: return ("结束动画格式刷", "Clear Animation Brush", "xmark.circle")
        case .findReplace: return ("查找与替换文字…", "Find & Replace Text…", "magnifyingglass")
        case .versionHistory: return ("工程版本…", "Version History…", "clock.arrow.circlepath")
        case .workspaceLayouts: return ("管理工作区布局…", "Manage Workspace Layouts…", "rectangle.split.3x1")
        case .defaultLayout: return ("复原默认布局", "Restore Default Layout", "arrow.counterclockwise")
        case .welcome: return ("欢迎页与最近工程", "Welcome & Recent Projects", "house")
        case .agentCollaboration: return ("AI 代理协作 (MCP)…", "AI Agent Collaboration (MCP)…", "sparkles")
        }
    }
    var title: String { L(label.zh, label.en) }
    var shortcut: String {
        switch self {
        case .copyAnimation: return "⌥⌘C"
        case .pasteAnimation: return "⌥⌘V"
        case .findReplace: return "⌘F"
        default: return ""
        }
    }
    var keywords: String {
        switch self {
        case .captions: return "字幕轨道 字幕条 字幕文件 SRT subtitles cues stage directions"
        case .beatAnalysis: return "节奏 判定 首拍 BPM tempo downbeat"
        case .motionPath: return "关键帧 路径 贝塞尔 cubic Bézier curve keyframe"
        case .difficulties: return "多版本 简单 挑战 难易 level variants"
        case .animationTrigger: return "逐次出现 手动 节奏 动画触发器 事件 build beat reaction"
        case .masters: return "文字样式 幻灯片母版 背景 template typography"
        case .workspaceLayouts: return "停靠 拖动 面板 浮窗 dock panel float"
        case .versionHistory: return "历史记录 回滚 恢复 snapshot restore"
        case .agentCollaboration: return "AI MCP agent 代理 协作 舞台设计 自动化 bridge"
        default: return ""
        }
    }
    static let stage: [Self] = [.masters, .captions, .mixer, .beatAnalysis, .difficulties, .agentCollaboration]
    static let animation: [Self] = [.motionPath, .animationTrigger, .motionPresets, .copyAnimation, .pasteAnimation, .endBrush]

    /// 搜索面板打开时仍应按关闭后的可用状态显示命令。真正执行时另行检查模态状态。
    func unavailable(in m: EditorStore) -> String? {
        let canvas = L("请先返回页面画布", "Return to the slide canvas first")
        let show = L("仅演出工程可用", "Requires a show document")
        if m.player != nil || m.welcome != nil { return canvas }
        switch self {
        case .versionHistory, .findReplace, .welcome, .agentCollaboration: return nil
        case .difficulties:
            if m.showPageBrowser { return canvas }
            guard m.page.supportsDifficulties else { return L("选择拍掌节奏游戏页", "Select a clap rhythm slide") }
            return m.page.layers.contains { $0.kind == .game && !$0.locked } ? nil : L("请先解锁游戏", "Unlock the game first")
        case .masters:
            return m.editingGame ? canvas : m.canStructure ? nil : show
        case .endBrush: return m.isAnimationBrushActive ? nil : L("尚未复制动画", "No animation copied")
        default: break
        }
        if m.editingGame || m.showPageBrowser { return canvas }
        switch self {
        case .workspaceLayouts, .defaultLayout: return nil
        case .mixer:
            return m.page.layers.contains { $0.kind.isAudio || $0.kind == .video } ? nil :
                L("请先加入音乐、音效或视频", "Add music, sound or video first")
        case .beatAnalysis:
            guard let track = m.analysisTrack, let source = track.assetID, m.assets.url(source) != nil else {
                return L("请先添加音乐", "Add a music track first")
            }
            if track.locked { return L("请先解锁音乐轨", "Unlock the music track first") }
            if m.page.game != nil && (m.page.game?.typeID != ClapGameModule().id || m.page.layers.contains { $0.kind == .game && $0.locked }) {
                return L("请先选择可编辑的拍掌游戏", "Select an editable clap game first")
            }
            return nil
        default: break
        }
        if !m.canStructure { return show }
        switch self {
        case .motionPath:
            return !m.hasMultipleLayers && MotionPathSheet.canEdit(m.layer) ? nil :
                L("请单选未锁定的文字、图片或视频", "Select one unlocked text, image or video layer")
        case .animationTrigger:
            return m.page.layers.contains { $0.supportsAnimationTriggers && !$0.locked } ? nil :
                L("请添加或解锁可触发的图层", "Add or unlock a layer that supports triggers")
        case .copyAnimation: return m.canCopyAnimation ? nil : L("请选一个已有动画的图层", "Select one animated layer")
        case .pasteAnimation: return m.canPasteAnimation ? nil : L("先复制动画，再选择目标图层", "Copy animation and select destination layers")
        default: return nil
        }
    }

    func perform(in m: EditorStore) {
        guard m.canOpenEditorTool, unavailable(in: m) == nil else { return }
        m.finishDirectEditing()
        m.stopSimulation()
        guard unavailable(in: m) == nil else { return }
        switch self {
        case .masters: m.openMasterStyles()
        case .captions: m.openEditingTool(.captions)
        case .mixer: m.openEditingTool(.mixer)
        case .beatAnalysis:
            if m.page.game != nil {
                m.openGameTool(ScoreEditor.beatAnalysisTool)
            } else { m.activeSheet = .beatAnalysis }
        case .difficulties: m.activeSheet = .difficulties
        case .motionPath: m.openEditingTool(.path)
        case .animationTrigger: m.activeSheet = .animationTrigger
        case .motionPresets: m.openAnimationPresets()
        case .copyAnimation: m.copyAnimation()
        case .pasteAnimation: m.pasteAnimation()
        case .endBrush: m.cancelAnimationBrush()
        case .versionHistory: m.activeSheet = .versionHistory
        case .findReplace: m.requestFindReplace()
        case .workspaceLayouts: m.requestWorkspaceLayouts()
        case .defaultLayout: m.restoreDefaultWorkspace()
        case .welcome: m.welcome = .returning
        case .agentCollaboration: m.activeSheet = .agentCollaboration
        }
    }
}

extension EditorStore {
    var analysisTrack: StageLayer? {
        if page.game == nil, let layer, layer.kind == .music { return layer }
        return page.musicLayer
    }
    func openCaptionTracks() { ProductionTool.captions.perform(in: self) }
}

struct SlideBeatTarget {
    let document: UUID
    let page: UUID
    let layer: StageLayer
    let url: URL

    init?(_ model: EditorStore) {
        guard model.page.game == nil, let track = model.analysisTrack, !track.locked,
              let id = track.assetID, let file = model.assets.url(id) else { return nil }
        document = model.documentID
        page = model.pageID
        layer = track
        url = file
    }

    @discardableResult func apply(to model: EditorStore, bpm: Double, first: Double) -> Bool {
        guard model.activeSheet == .beatAnalysis, model.player == nil, model.pageID == page,
              model.documentID == document, model.analysisTrack == layer, model.page.game == nil,
              (1...1000).contains(bpm), first.isFinite, first >= 0,
              let index = model.page.layers.firstIndex(where: { $0.id == layer.id }) else { return false }
        model.updatePage(L("应用节拍分析", "Apply Beat Analysis")) {
            $0.layers[index].musicBPM = bpm
            $0.layers[index].musicFirstBeat = first
        }
        let summary = String(format: "%.2f BPM · %.3f s", bpm, first)
        model.showInfo(layer.name + "  ·  " + summary)
        return true
    }
}

struct SlideBeatAnalysis: View {
    @ObservedObject var model: EditorStore
    @State private var target: SlideBeatTarget?
    init(model: EditorStore) {
        self.model = model
        _target = State(initialValue: SlideBeatTarget(model))
    }
    var body: some View {
        if let target {
            BeatAnalysisPanel(url: target.url, trackName: target.layer.name) { bpm, first in
                if !target.apply(to: model, bpm: bpm, first: first) {
                    model.issue = L("原音轨已更改，未应用分析结果。", "The track changed. Analysis results were not applied.")
                }
            }
        } else {
            VStack {
                Text(L("无法读取此音乐轨。", "This music track is unavailable."))
                Button(L("关闭", "Close")) { model.activeSheet = nil }
            }.padding(24)
        }
    }
}

struct ProductionToolButton: View {
    @ObservedObject var model: EditorStore
    let tool: ProductionTool
    var body: some View {
        let reason = tool.unavailable(in: model)
        Button { tool.perform(in: model) } label: {
            Label(tool.title, systemImage: tool.label.icon)
                .lineLimit(1).truncationMode(.tail)
        }.disabled(reason != nil)
            .help(reason ?? tool.title)
    }
}
