import AppKit
import SwiftUI

/// 只使用随包文章名。用户文稿名、图层内容和素材路径不进入网址。
enum StudioTutorials {
    enum Topic: String, CaseIterable {
        case welcome, documents, shortcuts, commands, layouts, masters, find, versions
        case firstShow = "first-show", slideLibrary = "slide-library", slideBrowser = "slide-browser"
        case canvas = "canvas-view", text, shapes, resize, crop, layers, multiple = "multi-select"
        case assets, video, audio, track = "replace-track", beats = "beat-analysis", mixer
        case transitions, transitionBatch = "batch-transitions", keyframes, path = "motion-path", triggers, presets
        case game = "game-slide", templates = "clap-templates", style = "slide-style"
        case objects = "game-objects", actions = "game-events", difficulty, outcomes
        case score, grid = "rhythm-grid", notation, parts, joining, scoreText = "score-text"
        case tempo, calibration, practice = "loop-practice", judgement, subtitles, preflight, displays
        case aiMCP = "ai-mcp"
    }
    static func home(english: Bool = StudioLanguage.isEnglish, root: URL = StudioResources.root) -> URL {
        root.appendingPathComponent("Tutorials", isDirectory: true)
            .appendingPathComponent(english ? "en/index.html" : "index.html")
    }
    static func article(_ topic: Topic, english: Bool = StudioLanguage.isEnglish, root: URL = StudioResources.root) -> URL {
        home(english: english, root: root).deletingLastPathComponent()
            .appendingPathComponent(topic.rawValue + ".html")
    }
    static func current(in model: EditorStore) -> Topic {
        if let sheet = model.activeSheet {
            switch sheet {
            case .gameEditor: return model.toolTab?.scoreTopic ?? .score
            case .check: return .preflight
            case .preferences: return .displays
            case .help: return .firstShow
            case .shortcuts: return .shortcuts
            case .settlement: return .outcomes
            case .replaceMusic: return .track
            case .resources: return .assets
            case .shapes: return .shapes
            case .commands: return .commands
            case .transitionGallery: return .transitions
            case .transitionBatch: return .transitionBatch
            case .versionHistory: return .versions
            case .findReplace: return .find
            case .masters: return .masters
            case .captions: return .subtitles
            case .mixer: return .mixer
            case .difficulties: return .difficulty
            case .motionPath: return .path
            case .motionPresets: return .presets
            case .animationTrigger: return .triggers
            case .workspaceLayouts: return .layouts
            case .beatAnalysis: return .beats
            case .postShowSummary: return .judgement
            case .agentCollaboration, .agentProposal: return .aiMCP
            }
        }
        if let gameLibrary = model.libraryMode { return gameLibrary ? .templates : .slideLibrary }
        if model.welcome != nil { return .welcome }
        if model.showPageBrowser { return .slideBrowser }
        if model.editingGame {
            if model.gameTab == 1 { return .actions }
            return model.gameTab == 2 ? .style : .objects
        }
        if model.inlineText != nil { return .text }
        if model.activeCrop != nil { return .crop }
        if model.hasMultipleLayers { return .multiple }
        if model.inspector == .layers { return .layers }
        if model.inspector == .animation { return .keyframes }
        if model.inspector == .game { return .game }
        switch model.layer?.kind {
        case .text: return .text
        case .image: return .resize
        case .video: return .video
        case .music, .sound: return .audio
        case .visualizer: return .audio
        case .game: return .game
        case nil:
            if model.page.game != nil { return .game }
            if (model.tabs?.documents.count ?? 0) > 1 { return .documents }
            return model.project.pages.count == 1 ? .firstShow : .canvas
        }
    }
    @MainActor static func open(_ topic: Topic? = nil) {
        let fm = FileManager.default
        var url = topic.map { article($0) } ?? home()
        if !fm.isReadableFile(atPath: url.path) { url = home() }
        guard fm.isReadableFile(atPath: url.path), NSWorkspace.shared.open(url) else {
            let alert = NSAlert()
            alert.messageText = L("无法打开教程网站", "Unable to Open Tutorials")
            alert.informativeText = L("请在发行包的“教程网站”文件夹中打开 index.html，或使用应用中的操作指南。",
                                      "Open en/index.html inside the tutorial website folder in the distribution, or use the built-in User Guide.")
            alert.runModal()
            return
        }
    }
}

/// 写谱子视图知道用户实际选择的分谱、网格和选区。工具宿主只收集文章编号。
struct ScoreTutorialKey: PreferenceKey {
    static let defaultValue: StudioTutorials.Topic? = nil
    static func reduce(value: inout StudioTutorials.Topic?, nextValue: () -> StudioTutorials.Topic?) {
        value = nextValue() ?? value
    }
}
