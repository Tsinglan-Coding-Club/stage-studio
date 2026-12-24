import AppKit
import SwiftUI
import Combine

enum InspectorTab: String, CaseIterable {
    case page = "页面", object = "格式", animation = "动画", layers = "图层", game = "游戏"
    var title: String {
        switch self {
        case .page: return L(rawValue, "Slide")
        case .object: return L(rawValue, "Format")
        case .animation: return L(rawValue, "Animate")
        case .layers: return L(rawValue, "Layers")
        case .game: return L(rawValue, "Game")
        }
    }
}
enum EditorSheet: String, Identifiable {
    case gameEditor, check, preferences, help, shortcuts, settlement, replaceMusic, resources, shapes
    case commands, transitionGallery, transitionBatch
    case versionHistory, findReplace, masters, captions, mixer, difficulties
    case motionPath, motionPresets, animationTrigger, workspaceLayouts, beatAnalysis
    case postShowSummary, agentCollaboration, agentProposal
    var id: String { rawValue }
}

struct EditSnapshot: Equatable {
    var project: StageProject
    var pageID: UUID { didSet { if oldValue != pageID { additionalPageIDs.removeAll() } } }
    var additionalPageIDs: Set<UUID> = []
    var layerID: UUID? { didSet { additionalLayerIDs.removeAll() } }
    var additionalLayerIDs: Set<UUID> = []
}
private struct EditStep {
    var snapshot: EditSnapshot
    // 操作名称随界面语言变化；只捕获操作所需的值，不持有编辑器或文稿。
    let title: () -> String
    var key: String?
    var timestamp: Double
}

final class EditorStore: ObservableObject {
    weak var tabs: StudioTabs?
    weak var toolTab: StudioToolTab?
    @Published var toolIsActive = true
    let studioUI = StudioUIState()
    @Published var state: EditSnapshot {
        didSet {
            if oldValue.pageID != state.pageID {
                timelineAudition.stop()
                stopVisualizerPreview()
            } else if let receiver = visualizerPreviewReceiver, !page.layers.contains(where: {
                guard let config = $0.visualizer, config.style == .externalFeed else { return false }
                return config.externalSource.socketPath.trimmingCharacters(in: .whitespacesAndNewlines) == receiver.socketPath
            }) {
                stopVisualizerPreview()
            }
        }
    }
    @Published var welcome: WelcomeMode?
    var recentProjects = RecentProjects()
    var presentWelcomeRecovery: (() -> Void)?
    let workspace = WorkspaceLayouts()
    @Published var animationBrush: AnimationBrush?
    var captionCueID: UUID?
    var copiedLayers: MultiLayerClipboard?
    private var portableSlide: StagePage?
    @Published private(set) var fileURL: URL?
    @Published private(set) var dirty = false
    @Published var inspector: InspectorTab = .page
    @Published var showPageBrowser = false {
        didSet { if !showPageBrowser { browserSelection = nil } }
    }
    /// 浏览器中的选区独立于正在编辑的页。多选只适用于批量命令。
    @Published var browserSelection: Set<UUID>?
    var currentCommandPage: StagePage? {
        guard showPageBrowser else { return page }
        guard let selected = browserSelection, selected.count == 1, let id = selected.first,
              let location = project.locate(id) else { return nil }
        return project[location]
    }
    @Published var showTimeline = true
    @Published var libraryMode: Bool? {
        didSet { if libraryMode != nil { timelineAudition.stop() } }
    }
    @Published var editingGame = false
    @Published var gameObjectID: String?
    @Published var gameActionID: UUID?
    @Published var gameEventID: String?
    @Published var gamePlayer = 0
    @Published var gameState = "playing"
    @Published var gameTab = 0
    @Published var scoreTool = 0
    @Published var scoreReviewTarget: ScoreReviewTarget?
    @Published var gameZoom = 1.0
    @Published var safeArea = false
    @Published var stageGuides = StageGuideSettings.load()
    @Published var signalSimulation: StageSignalSimulation = .standard
    @Published var consoleLocked = false
    @Published var silentInputCheck = false
    // 当前页始终属于选区。显式多选与页面一起撤销，普通换页自动清空附加选择。
    var navigatorSelection: Set<UUID> {
        get { state.additionalPageIDs.union([pageID]) }
        set { state.additionalPageIDs = newValue.subtracting([pageID]) }
    }
    @Published var lockAspectRatio = false
    var timelineAudition = TimelineAudition()
    private var visualizerPreviewReceiver: ExternalFrameLease?
    private var returnLayer: UUID?
    private var returnInspector: InspectorTab = .page
    private var returnZoom = 1.0
    private var returnTime = 0.0
    func openResources() { finishDirectEditing(); activeSheet = .resources }
    func insertShape() { finishDirectEditing(); activeSheet = .shapes }
    func insertVisualizer(style: VisualizerStyle = .spectrumBars) {
        guard player == nil else { return }
        finishDirectEditing(); finishGesture()
        let transform = StageTransform(x: 1280, y: 560, width: 1680, height: 320)
        var config = VisualizerConfig(style: style)
        if let music = page.musicLayer { config.sourceTrackID = music.id }
        var layer = StageLayer(kind: .visualizer, name: L("可视化", "Visualizer"), transform: transform)
        layer.visualizer = config
        addLayer(layer)
    }
    func visualizerSourceName(for layer: StageLayer) -> String? {
        if let id = layer.visualizer?.sourceTrackID,
           let track = page.layers.first(where: { $0.id == id && $0.kind.isAudio }) {
            return track.name
        }
        return page.musicLayer?.name
    }
    func visualizerStatus(for layer: StageLayer) -> ExternalFrameStatus {
        guard let config = layer.visualizer, config.style == .externalFeed else { return .stopped }
        if let receiver = visualizerPreviewReceiver,
           receiver.socketPath == config.externalSource.socketPath.trimmingCharacters(in: .whitespacesAndNewlines) {
            return receiver.status(idleTimeout: config.externalSource.idleTimeout)
        }
        return .stopped
    }
    var hasVisualizerPreview: Bool { visualizerPreviewReceiver != nil }
    func applyingVisualizerPreview(to frame: RenderFrame) -> RenderFrame {
        var result = frame
        let receiver = visualizerPreviewReceiver
        let layers = frame.page.layers
        result.visualizerFrame = { id in
            guard let config = layers.first(where: { $0.id == id })?.visualizer,
                  config.style == .externalFeed,
                  config.externalSource.socketPath.trimmingCharacters(in: .whitespacesAndNewlines) == receiver?.socketPath else { return nil }
            return receiver?.latestFrame(idleTimeout: config.externalSource.idleTimeout)
        }
        return result
    }
    func stopVisualizerPreview() {
        guard let receiver = visualizerPreviewReceiver else { return }
        receiver.stop()
        visualizerPreviewReceiver = nil
        objectWillChange.send()
    }
    func applyVisualizerSocketPath(_ rawPath: String, for layerID: UUID) {
        guard let index = page.layers.firstIndex(where: { $0.id == layerID && $0.kind == .visualizer }) else { return }
        let path = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        var copy = page.layers[index]
        var config = copy.visualizer ?? VisualizerConfig()
        config.externalSource.socketPath = path
        copy.visualizer = config
        updateLayer(copy, key: "visualizer")
        visualizerPreviewReceiver?.stop()
        visualizerPreviewReceiver = nil
        guard config.externalSource.isValidSocketPath else {
            issue = L("无效的本地套接字路径：须以 / 开头且不超过 103 字节。", "Invalid local socket path: must start with / and be at most 103 bytes.")
            return
        }
        do {
            let receiver = try ExternalFrameLease(socketPath: path)
            visualizerPreviewReceiver = receiver
            objectWillChange.send()
            showInfo(L("正在监听本地套接字", "Listening on local socket"))
        } catch {
            issue = error.localizedDescription
        }
    }
    func openGameTool(_ index: Int = 0) {
        guard player == nil else { return }
        stopSimulation()
        scoreTool = index
        if page.game?.typeID == ClapGameModule().id { openEditingTool(.score) }
        else { activeSheet = .gameEditor }
    }
    func enterGame() {
        guard player == nil, let game = page.game, let module = gameModule, game.dataVersion <= module.version,
              !page.layers.contains(where: { $0.kind == .game && $0.locked }) else { return }
        finishDirectEditing()
        if !editingGame {
            returnLayer = layerID; returnInspector = inspector; returnZoom = zoom; returnTime = playhead
            gameState = module.states.contains(where: { $0.id == "playing" }) ? "playing" : (module.states.first?.id ?? "playing")
            let design = game.resolvedVisuals(module)
            let inactive = gameLayout.inactive
            let flights = design.actions.filter { $0.motion == .flight && !inactive.contains($0.target) && design.object($0.target)?.locked == false }
            let action = flights.first { $0.player == 1 } ?? flights.first
            let choice = action.flatMap { design.object($0.target) } ?? design.objects.last(where: { !$0.locked && !inactive.contains($0.id) }) ?? design.objects.last
            gamePlayer = choice?.player ?? 0
            selectGameObject(choice?.id)
            gameActionID = action?.id ?? selectedAction?.id
            gameEventID = action?.event ?? selectedAction?.event
            gameTab = action == nil ? 0 : 1
            gameZoom = 1
        }
        showPageBrowser = false; libraryMode = nil; editingGame = true; showInspector = true; inspector = .game
    }
    func leaveGame() {
        guard editingGame else { return }
        stopSimulation(); editingGame = false
        if let id = returnLayer, page.layers.contains(where: { $0.id == id }) { state.layerID = id }
        else { state.layerID = nil }
        inspector = returnInspector; zoom = returnZoom; playhead = returnTime
        gameObjectID = nil; gameActionID = nil; gameEventID = nil; normalizeInspector()
    }
    func scrubSimulation(event: String, time: Double) {
        guard player == nil, time.isFinite else { return }
        simulationTimer?.invalidate(); simulationTimer = nil
        effectMonitor?.stop(); effectMonitor = nil
        simulatedEvent = event; simulationTime = max(0, min(time, 240))
    }
    @Published var showInspector = true
    @Published var showNavigator = true
    @Published var showNotes = true
    @Published var inlineText: CanvasTextRequest?
    @Published var activeCrop: UUID?
    @Published var textSelection: TextSelection?
    weak var inlineView: SlideTextView?
    weak var cropView: MediaCropView?
    private var textBaseline: EditSnapshot?
    private var redoBeforeInsert: [EditStep]?
    @Published var playhead = 0.0 {
        didSet { if timelineAudition.playing { timelineAudition.seekIfNeeded(to: playhead) } }
    }
    @Published var zoom = 1.0
    @Published var activeSheet: EditorSheet? {
        didSet { if activeSheet != nil { timelineAudition.stop() } }
    }
    @Published var replacementTrack: UUID?
    @Published var activeProposalID: UUID?
    private var queuedMusicPage: UUID?
    func requestScoreMusicChange() {
        guard activeSheet == .gameEditor, player == nil else { return }
        queuedMusicPage = pageID
    }
    func sheetDidClose() {
        guard let requested = queuedMusicPage else { return }
        queuedMusicPage = nil
        guard requested == pageID, activeSheet == nil, player == nil else { return }
        if let music = page.musicLayer { presentMusicReplacement(music.id) }
        else { insertMedia(.music) }
    }
    func presentMusicReplacement(_ layerID: UUID) {
        finishDirectEditing()
        guard player == nil, let target = page.layers.first(where: { $0.id == layerID }),
              target.kind == .music, !target.locked else { return }
        replacementTrack = layerID
        activeSheet = .replaceMusic
    }
    @Published var issue: String?
    @Published var info = L("就绪", "Ready") {
        didSet { localizedInfo = nil }
    }
    private var localizedInfo: (() -> String)?
    func showInfo(_ message: @autoclosure @escaping () -> String) {
        info = message()
        localizedInfo = message
    }

    func refreshDocumentLanguage() {
        let message = localizedInfo
        info = message?() ?? L("就绪", "Ready")
        localizedInfo = message
        controllerStatus = hub?.status ?? L("键盘已就绪", "Keyboard ready")
        if player == nil { outputLabel = L("单屏排练", "Single-Display Rehearsal") }
        assets.clearPreviewFrames()
        if activeSheet == .check { refreshPreflight() }
    }
    let pointerHint = StudioPointerHint()
    @Published var player: ShowPlayer?
    var lastPerformance: PerformanceLog?
    @Published var simulatedEvent: String?
    @Published var simulationTime = 0.0
    @Published var controllerNames = ["", "", ""]
    @Published var controllerStatus = L("键盘已就绪", "Keyboard ready")
    @Published var silent = false
    @Published var preferredAudioUID: String? {
        didSet { savePreferredAudioUID?(preferredAudioUID) }
    }
    var savePreferredAudioUID: ((String?) -> Void)?
    var activeAudioProfile: AudioDeviceProfile? { AudioDeviceProfile.resolve(preferredUID: preferredAudioUID) }
    @Published var localCalibration = LocalInputCalibration()
    var saveCalibration: ((LocalInputCalibration) -> Void)?
    var localInputOffsetMS: Double { localCalibration.value(for: activeAudioProfile) }
    @Published var stretch = true
    @Published var displayNumber: UInt32?
    @Published var button = 1
    var hub: ControllerHub?
    var recovery: EditorRecovery?
    // 确认放弃后，仍待新文件完整读取才可撤销当前的恢复点。
    var discardOnReplacement: UUID?
    private var recoveredUntitled = false
    var sessionBegan: ((ShowPlayer) -> Void)?
    var sessionEnded: (() -> Void)?
    var toggleAudience: (() -> Void)?
    var refreshAudience: (() -> Void)?
    @Published var previewWindow = false
    @Published var outputLabel = L("单屏排练", "Single-Display Rehearsal")
    @Published var outputNotice: String?
    @Published var rehearsal = false
    @Published var confirmingShowExit = false
    @Published var silentShowStart: Bool?
    @Published var outputLocked = false
    @Published var resourceResult: GameResult?
    var reconnectAudience: (() -> Void)?
    var restoreAudience: (() -> Void)?
    @Published var outputIsExternal = false
    @Published var outputIsFullscreen = false
    var titleChanged: (() -> Void)?
    var storeReplaced: (() -> Void)?
    private(set) var documentID = UUID()
    var newTextLayerID: UUID?
    private var history: [EditStep] = []
    private var future: [EditStep] = []
    private var dragging: (start: EditSnapshot, id: UUID)?
    var activeGestureID: UUID? { dragging?.id }
    private var lastSaved: StageProject
    private(set) var assets: StudioAssets
    var simulationTimer: Timer?
    var simulationBurstItems: [DispatchWorkItem] = []
    var effectMonitor: MediaDeck?
    var copiedObject: GameClipboard?
    var copiedPage: (StagePage, [StudioAsset], PackageStore)?
    var copiedLayer: (StageLayer, StudioAsset?, PackageStore)?
    private(set) var preflight = PreflightReport()
    var project: StageProject { state.project }
    var pageID: UUID { state.pageID }
    var layerID: UUID? { state.layerID }
    var page: StagePage {
        guard let index = project.locate(pageID) else { return project.pages[0] }
        return project[index]
    }
    var pageIndex: Int { project.pages.firstIndex(where: { $0.id == pageID }) ?? 0 }
    var layer: StageLayer? { page.layers.first { $0.id == layerID } }
    var gameModule: GameModule? { page.game.flatMap { GameRegistry.standard.module($0.typeID) } }
    var undoTitle: String? {
        if let dragging, dragging.start.project != state.project { return L("调整图层", "Adjust Layer") }
        return history.last?.title()
    }
    var redoTitle: String? { future.last?.title() }
    var canStructure: Bool { state.project.kind == .show && player == nil }
    var canReorderPages: Bool {
        canStructure && (project.pages.count > 1 || project.acts.count > 1 || (project.acts.first?.scenes.count ?? 0) > 1)
    }
    var canDeletePage: Bool { canStructure && project.pages.count > 1 }
    var actScene: (ShowAct, StageScene)? {
        guard let p = project.locate(pageID) else { return nil }
        return (project.acts[p.act], project.acts[p.act].scenes[p.scene])
    }
    var selectedKeyframe: LayerKeyframe? {
        guard let layer, let id = TimelineKeyframeTarget(layer: layer, time: playhead).frameID else { return nil }
        return layer.keyframes.first { $0.id == id }
    }
    init(project: StageProject, assets: StudioAssets, url: URL? = nil) throws {
        try project.validateStructure()
        self.assets = assets
        self.state = EditSnapshot(project: project, pageID: project.pages[0].id)
        self.fileURL = url; self.lastSaved = project
        self.inspector = project.kind == .game ? .game : .page
        assets.prime(project)
    }
    static func example(english: Bool = false) throws -> EditorStore {
        let assets = StudioAssets(store: try PackageStore())
        return try EditorStore(project: english ? ExampleShow.makeEnglish(assets: assets) : ExampleShow.make(assets: assets), assets: assets)
    }
    static func blank() throws -> EditorStore {
        try EditorStore(project: StageProject(), assets: StudioAssets(store: PackageStore()))
    }
    deinit { simulationTimer?.invalidate() }

    func report(_ operation: () throws -> Void) {
        do { try operation() } catch { issue = error.localizedDescription }
    }
    func refreshPreflight() {
        preflight = PreflightReport.inspect(self)
        objectWillChange.send()
    }
    func applyPreflightFix(_ fix: PreflightIssue.QuickFix) {
        switch fix {
        case .disableSilentRehearsal:
            silent = false
            showInfo(L("已关闭无声排练", "Silent Rehearsal turned off"))
        case .assignKeyboard(let playerIndex):
            hub?.takeKeyboard(player: playerIndex)
            refreshInputs()
            let name = ["A", "B", "C"].indices.contains(playerIndex) ? ["A", "B", "C"][playerIndex] : "\(playerIndex + 1)"
            showInfo(L("玩家 \(name) 已切换为键盘输入", "Switched player \(name) to keyboard input"))
        case .shortenTransition(let targetPage, let duration):
            guard let loc = project.locate(targetPage) else { return }
            let clamped = max(0, duration)
            edit(L("缩短入场转场", "Shorten Transition")) { s in
                if clamped <= 0 {
                    s.project[loc].transition = .cut
                    s.project[loc].transitionDuration = 0
                } else {
                    s.project[loc].transitionDuration = clamped
                }
            }
            showInfo(String(format: L("已将转场缩短至 %.2f 秒", "Shortened transition to %.2f s"), clamped))
        case .cutTransition(let targetPage):
            guard let loc = project.locate(targetPage) else { return }
            edit(L("改为直接切换", "Change Transition to Cut")) { s in
                s.project[loc].transition = .cut
                s.project[loc].transitionDuration = 0
            }
            showInfo(L("已将入场转场改为直接切换", "Changed transition to Cut"))
        case .expandDenseStaff(let targetPage):
            guard project.locate(targetPage) != nil else { return }
            showPageBrowser = false
            selectPage(targetPage)
            openGameTool(0)
        case .restoreMixVolume(let targetPage):
            guard let loc = project.locate(targetPage) else { return }
            edit(L("恢复页面混音音量", "Restore Slide Mix Volume")) { s in
                s.project[loc].mixVolume = 1
            }
            showInfo(L("已将本页混音总音量恢复为 100%", "Restored slide mix volume to 100%"))
        }
    }
    private func refreshDirty() {
        dirty = recoveredUntitled || state.project != lastSaved
        titleChanged?()
        recovery?.changed()
    }
    func markVersionRestored() {
        dirty = true; titleChanged?(); recovery?.changed()
    }
    func installRecovered(_ project: StageProject, assets: StudioAssets) throws {
        try install(project, assets: assets, file: nil)
        markRecovered()
    }
    func markRecovered() {
        recoveredUntitled = true
        showInfo(L("已恢复为未命名副本，请另存演出", "Recovered an untitled copy. Save it as a new document."))
        refreshDirty()
    }
    private func install(_ project: StageProject, assets: StudioAssets, file: URL?) throws {
        try project.validateStructure()
        endPlayback(); finishDirectEditing(); stopSimulation()
        if discardOnReplacement == documentID { recovery?.discardChanges() }
        discardOnReplacement = nil
        documentID = UUID(); newTextLayerID = nil
        welcome = nil; animationBrush = nil; captionCueID = nil
        if let file { recentProjects.record(file, title: project.title) }
        libraryMode = nil; showPageBrowser = false; recoveredUntitled = false; editingGame = false
        self.assets = assets; assets.prime(project)
        history.removeAll(); future.removeAll(); dragging = nil
        lastSaved = project; fileURL = file
        state = EditSnapshot(project: project, pageID: project.pages[0].id)
        playhead = 0; zoom = 1; inspector = project.kind == .game ? .game : .page
        let title = project.title
        showInfo(file == nil ? L("就绪", "Ready") : L("已打开 \(title)", "Opened \(title)"))
        refreshDirty(); storeReplaced?()
    }
    func newDocument(example: Bool = false, english: Bool = false) throws {
        let assets = StudioAssets(store: try PackageStore())
        let document = try example ? (english ? ExampleShow.makeEnglish(assets: assets) : ExampleShow.make(assets: assets)) : StageProject()
        try install(document, assets: assets, file: nil)
    }
    func newSparksShow(english: Bool) throws {
        let assets = StudioAssets(store: try PackageStore())
        let show = try ExampleShow.makeSparks(assets: assets, english: english)
        try install(show, assets: assets, file: nil)
    }
    func requestSparksShow(english: Bool = StudioLanguage.isEnglish) {
        if let tabs {
            tabs.focused.report { _ = try tabs.newDocument(english: english, sparks: true) }
            return
        }
        guard player == nil, activeSheet == nil, libraryMode == nil, askBeforeReplacing() else { return }
        report { try newSparksShow(english: english) }
    }
    func open(_ url: URL, allowRepair: Bool = false) throws {
        defer { discardOnReplacement = nil }
        let store = try PackageStore()
        if allowRepair {
            guard let opened = try MainActor.assumeIsolated({ try PackageRepairSheet.open(url, into: store) }) else { return }
            if opened.repaired {
                try installRecovered(opened.project, assets: StudioAssets(store: store))
                showInfo(L("已按内容校验找回素材。请另存这份修复副本。", "Assets located and verified. Save this repaired copy as a new document."))
            } else { try install(opened.project, assets: StudioAssets(store: store), file: url) }
        } else {
            let document = try store.open(url)
            try install(document, assets: StudioAssets(store: store), file: url)
        }
    }
    func save(to url: URL) throws {
        try tabs?.protect(url, saving: self)
        finishDirectEditing(); finishGesture()
        let document = project.pruned()
        try assets.store.save(document, to: url)
        state.project = document
        fileURL = url; lastSaved = document; recoveredUntitled = false; refreshDirty()
        recovery?.didSave()
        recentProjects.record(url, title: document.title)
        showInfo(L("已保存  ", "Saved  ") + url.lastPathComponent)
    }
    func exportGame(to url: URL) throws {
        try tabs?.protect(url)
        finishDirectEditing()
        try assets.store.export(project.standalone(page: page), to: url)
        showInfo(L("已导出独立游戏  ", "Exported standalone game  ") + url.lastPathComponent)
    }
    func importGame(from file: URL, targetPage: UUID? = nil, allowRepair: Bool = false) throws {
        guard canStructure else { throw StudioError.invalid(L("请在演出工程中插入游戏。", "Open a show to insert a game.")) }
        let other = try PackageStore()
        let game: StageProject
        if allowRepair {
            guard let opened = try MainActor.assumeIsolated({ try PackageRepairSheet.open(file, into: other) }) else { return }
            game = opened.project
        } else { game = try other.open(file) }
        guard game.kind == .game, let copy = game.pages.first else { throw StudioError.invalid(L("请选择 .stagegame 文件。", "Choose a .stagegame file.")) }
        try insertCopy(of: copy, assets: game.assets, source: other, targetPage: targetPage)
    }
    private func insertCopy(of source: StagePage, assets records: [StudioAsset], source store: PackageStore, targetPage: UUID? = nil) throws {
        let merged = try assets.store.mergeAssets(from: store, assets: records)
        var map: [UUID: UUID] = [:]
        for (old, new) in zip(records, merged) { map[old.id] = new.id }
        let sameShow = store === assets.store
        var copy = source.copied(remapping: map, standalone: !sameShow)
        var removedLink = false
        if var game = copy.game {
            // 同剧粘贴必须保留仍然存在的剧情分支。复制后删页、回滚和跨剧粘贴不留下悬空目标。
            for (key, var policy) in game.policies {
                if let original = source.game?.policies[key] {
                    if let id = original.destination, id != source.id, !sameShow || project.locate(id) == nil {
                        policy.destination = nil
                        if policy.action == .jump { policy.action = .hold }
                        removedLink = true
                    }
                    if let id = original.exhaustedDestination, id != source.id, !sameShow || project.locate(id) == nil {
                        policy.exhaustedDestination = nil
                        if policy.exhaustedAction == .jump { policy.exhaustedAction = .hold }
                        removedLink = true
                    }
                }
                game.policies[key] = policy
            }
            copy.game = game
        }
        appendPage(copy, media: merged, targetPage: targetPage)
        if removedLink {
            showInfo(L("已粘贴，找不到目标页的结算跳转已改为停留。请检查结算策略。",
                       "Pasted. Jumps to unavailable slides now hold. Check game outcomes."))
        }
    }

    // 连续拖动和连续文字输入只各占一个撤销步骤，保存后新编辑另起一步。
    private func register(_ before: EditSnapshot, title: @escaping () -> String, key: String? = nil) {
        let now = ProcessInfo.processInfo.systemUptime
        if let key, let last = history.last, last.key == key, now - last.timestamp < 0.7,
           before.project != lastSaved && future.isEmpty {
            history[history.count - 1].timestamp = now
        } else {
            history.append(EditStep(snapshot: before, title: title, key: key, timestamp: now))
            if history.count > 120 { history.removeFirst(history.count - 120) }
        }
        future.removeAll()
    }
    func finishGesture() {
        guard let start = dragging?.start else { return }
        dragging = nil
        if start.project != state.project { register(start, title: { L("调整图层", "Adjust Layer") }); refreshDirty() }
    }
    /// 还原整次画布拖动，包括拖动期间新增的关键帧，保留既有撤销与重做记录。
    func cancelCanvasGesture(_ id: UUID) {
        guard let (start, active) = dragging, id == active else { return }
        dragging = nil
        state = start
        refreshDirty()
    }
    func edit(_ title: @autoclosure @escaping () -> String, key: String? = nil, final: Bool = true, _ body: (inout EditSnapshot) -> Void) {
        guard player == nil else { return }
        finishDirectEditing()
        let before = state
        if !final && dragging == nil { dragging = (before, UUID()) }
        var next = before
        body(&next)
        next.normalizeLayerSelection()
        if !next.additionalPageIDs.isEmpty {
            next.additionalPageIDs.formIntersection(next.project.pages.map(\.id))
        }
        if final {
            let original = dragging?.start ?? before
            dragging = nil
            guard original.project != next.project else {
                if before != next { state = next; refreshDirty() }
                return
            }
            register(original, title: title, key: key)
        }
        if next != before { state = next }
        refreshDirty()
    }
    func undo() {
        guard player == nil else { return }
        finishDirectEditing(); finishGesture()
        guard let previous = history.popLast() else { return }
        future.append(EditStep(snapshot: state, title: previous.title, key: nil, timestamp: 0))
        restore(previous.snapshot)
        let title = previous.title
        showInfo(L("已撤销", "Undid ") + title())
    }
    func redo() {
        finishDirectEditing()
        guard player == nil, let next = future.popLast() else { return }
        history.append(EditStep(snapshot: state, title: next.title, key: nil, timestamp: 0))
        restore(next.snapshot)
        let title = next.title
        showInfo(L("已重做", "Redid ") + title())
    }
    private func restore(_ value: EditSnapshot) {
        stopSimulation()
        if pageID != value.pageID { timelineAudition.stop(); playhead = 0 }
        state = value; normalizeInspector(); refreshDirty()
    }
    func selectPage(_ id: UUID) {
        guard player == nil, project.locate(id) != nil else { return }
        finishDirectEditing(); finishGesture(); stopSimulation(); timelineAudition.stop()
        leaveGame(); state.pageID = id; state.layerID = nil; playhead = 0
        navigatorSelection = [id]
        inspector = page.game == nil ? .page : .game
    }
    func selectNavigatorPage(_ id: UUID, modifiers: NSEvent.ModifierFlags) {
        guard player == nil, project.locate(id) != nil else { return }
        let ordered = project.pages.map(\.id)
        if modifiers.contains(.shift), let anchor = ordered.firstIndex(of: pageID), let dest = ordered.firstIndex(of: id) {
            let range = min(anchor, dest)...max(anchor, dest)
            navigatorSelection = Set(ordered[range])
            return
        }
        if modifiers.contains(.command) {
            var selection = navigatorSelection
            if selection.contains(id) && selection.count > 1 {
                selection.remove(id)
                if pageID == id, let next = ordered.first(where: selection.contains) { selectPage(next) }
            } else {
                selection.insert(id)
                selectPage(id)
            }
            navigatorSelection = selection
            return
        }
        selectPage(id)
    }
    func duplicateSelectedNavigatorPages() {
        let selection = navigatorSelection
        let ids = project.pages.map(\.id).filter(selection.contains)
        guard canStructure, !ids.isEmpty else { return }
        stopSimulation()
        var insertedIDs: Set<UUID> = []
        edit(L("复制所选页面", "Duplicate Selected Slides")) { s in
            guard let lastID = ids.last, let loc = s.project.locate(lastID) else { return }
            var copies: [StagePage] = []
            for id in ids {
                if let pLoc = s.project.locate(id) {
                    var copy = s.project[pLoc].copied()
                    copy.name += L(" 副本", " Copy")
                    copies.append(copy)
                    insertedIDs.insert(copy.id)
                }
            }
            for (offset, copy) in copies.enumerated() {
                s.project.acts[loc.act].scenes[loc.scene].pages.insert(copy, at: loc.page + 1 + offset)
            }
            if let first = copies.first { s.pageID = first.id; s.layerID = nil }
        }
        navigatorSelection = insertedIDs
    }
    func deleteSelectedNavigatorPages() {
        let ids = navigatorSelection
        guard canStructure, ids.count < project.pages.count else {
            issue = L("演出中至少要保留一个页面。", "A show must have at least one slide.")
            return
        }
        stopSimulation()
        edit(L("删除所选页面", "Delete Selected Slides")) { s in
            for i in s.project.acts.indices {
                for j in s.project.acts[i].scenes.indices {
                    s.project.acts[i].scenes[j].pages.removeAll { ids.contains($0.id) }
                }
                s.project.acts[i].scenes.removeAll { $0.pages.isEmpty }
            }
            s.project.acts.removeAll { $0.scenes.isEmpty }
            if s.project.locate(s.pageID) == nil, let first = s.project.pages.first {
                s.pageID = first.id; s.layerID = nil
            }
        }
        navigatorSelection = [pageID]
        normalizeInspector(); playhead = 0
    }
    func movePages(_ ids: Set<UUID>, to sceneID: UUID, before target: UUID? = nil) {
        guard canStructure, !ids.isEmpty,
              let destAct = project.acts.firstIndex(where: { $0.scenes.contains { $0.id == sceneID } }),
              let destScene = project.acts[destAct].scenes.firstIndex(where: { $0.id == sceneID }) else { return }
        let ordered = project.pages.filter { ids.contains($0.id) }.map(\.id)
        guard !ordered.isEmpty else { return }
        edit(L("移动所选页面", "Move Selected Slides")) { s in
            var moving: [StagePage] = []
            for id in ordered {
                if let from = s.project.locate(id) {
                    moving.append(s.project.acts[from.act].scenes[from.scene].pages.remove(at: from.page))
                }
            }
            let others = s.project.acts[destAct].scenes[destScene].pages
            let index = target.flatMap { t in others.firstIndex(where: { $0.id == t }) } ?? others.count
            for (offset, page) in moving.enumerated() {
                s.project.acts[destAct].scenes[destScene].pages.insert(page, at: index + offset)
            }
        }
        if !ids.contains(pageID), let first = ordered.first { selectPage(first) }
        navigatorSelection = Set(ordered)
        normalizeInspector()
    }
    func selectLayer(_ id: UUID?, reveal: Bool = true) {
        guard player == nil, id == nil || page.layers.contains(where: { $0.id == id }) else { return }
        if layerID != id { finishDirectEditing() }
        finishGesture(); state.layerID = id
        if reveal { inspector = id == nil ? .page : .object }
    }
    func editLayer(_ id: UUID) {
        selectLayer(id)
        guard let layer, !layer.locked else { return }
        switch layer.kind {
        case .game: enterGame()
        case .text: editText(id)
        case .image, .video: beginCrop(id)
        default: break
        }
    }
    func normalizeInspector() {
        if [.object,.animation].contains(inspector), layer == nil { inspector = .page }
        if page.game == nil { editingGame = false; if inspector == .game { inspector = .page } }
    }
    func renameProject(_ name: String) { edit(L("修改演出名", "Rename Show"), key: "project.name") { $0.project.title = name } }
    func updatePage(_ title: @autoclosure @escaping () -> String = L("调整页面", "Adjust Slide"), key: String? = nil, media: [StudioAsset] = [], _ change: (inout StagePage) -> Void) {
        guard let loc = project.locate(pageID) else { return }
        edit(title(), key: key.map { pageID.uuidString + $0 }) { selection in
            addAssets(media, to: &selection.project)
            change(&selection.project[loc])
        }
    }
    func commitGameGesture(_ game: GameDocument, final: Bool) {
        guard let loc = project.locate(pageID), page.game?.typeID == game.typeID else { return }
        edit(L("调整游戏图层", "Adjust Game Layer"),final:final) { $0.project[loc].game = game }
    }
    func editDocument(_ title: @autoclosure @escaping () -> String, media: [StudioAsset] = [], _ change: (inout StageProject) -> Void) {
        edit(title()) { snapshot in
            addAssets(media, to: &snapshot.project)
            change(&snapshot.project)
        }
        normalizeInspector()
    }
    func updateGame(_ game: GameDocument, media: [StudioAsset] = [], key: String? = nil) {
        guard page.game?.typeID == game.typeID else { return }
        updatePage(L("编辑游戏", "Edit Game"), key: key, media: media) { $0.game = game }
    }
    private func addAssets(_ media: [StudioAsset], to project: inout StageProject) {
        for item in media where !project.assets.contains(where: { $0.id == item.id }) { project.assets.append(item) }
    }
    func appendPage(_ page: StagePage, media: [StudioAsset] = [], targetPage: UUID? = nil) {
        guard canStructure, let loc = project.locate(targetPage ?? pageID) else { return }
        var page = page
        if project.master(for: page) == nil { page.masterID = nil; page.masterOptions = nil }
        for index in page.layers.indices { project.reconcileTextStyle(&page.layers[index]) }
        let selectInserted = targetPage == nil || targetPage == pageID
        stopSimulation()
        edit(L("插入页面", "Insert Slide")) { s in
            addAssets(media, to: &s.project)
            s.project.acts[loc.act].scenes[loc.scene].pages.insert(page, at: loc.page + 1)
            if selectInserted { s.pageID = page.id; s.layerID = nil }
        }
        assets.prime(project)
        if selectInserted { playhead = 0; inspector = page.game == nil ? .page : .game }
    }
    func addGame(_ module: GameModule, _ template: GameTemplate) throws {
        let (game, media) = try ExampleShow.makeGame(module, template: template, assets: assets)
        let inserted = try module.localizeNewSlide(game, template: template)
        appendPage(inserted, media: media)
    }
    func addScene(newAct: Bool) {
        guard canStructure, let loc = project.locate(pageID) else { return }
        stopSimulation()
        let number = newAct ? 1 : project.acts[loc.act].scenes.count + 1
        let scene = StageScene(name: L("场景 \(number)", "Scene \(number)"))
        edit(newAct ? L("新增幕", "Add Act") : L("新增场景", "Add Scene")) { s in
            if newAct {
                s.project.acts.insert(ShowAct(name: L("第 \(s.project.acts.count + 1) 幕", "Act \(s.project.acts.count + 1)"), scenes: [scene]), at: loc.act + 1)
            } else { s.project.acts[loc.act].scenes.insert(scene, at: loc.scene + 1) }
            s.pageID = scene.pages[0].id; s.layerID = nil
        }
        inspector = .page; playhead = 0
    }
    func renameGroup(_ id: UUID, name: String) {
        edit(L("修改名称", "Rename"), key: id.uuidString) { s in
            for i in s.project.acts.indices {
                if s.project.acts[i].id == id { s.project.acts[i].name = name; return }
                if let j = s.project.acts[i].scenes.firstIndex(where: { $0.id == id }) { s.project.acts[i].scenes[j].name = name; return }
            }
        }
    }
    func removeGroup(_ id: UUID) {
        guard canStructure else { return }
        let removed = project.acts.flatMap { act in
            act.scenes.filter { act.id == id || $0.id == id }.flatMap(\.pages)
        }
        guard removed.count < project.pages.count else { issue = L("演出中至少要保留一个页面。", "A show must have at least one slide."); return }
        edit(L("删除幕或场景", "Delete Act or Scene")) { s in
            s.project.acts.removeAll { $0.id == id }
            for i in s.project.acts.indices { s.project.acts[i].scenes.removeAll { $0.id == id } }
            s.project.acts.removeAll { $0.scenes.isEmpty }
            if s.project.locate(s.pageID) == nil { s.pageID = s.project.pages[0].id; s.layerID = nil }
        }
        normalizeInspector()
    }
    func moveGroup(_ id: UUID, by delta: Int) {
        guard canStructure else { return }
        edit(L("移动幕或场景", "Move Act or Scene")) { s in
            if let i = s.project.acts.firstIndex(where: { $0.id == id }), s.project.acts.indices.contains(i + delta) {
                s.project.acts.swapAt(i, i + delta); return
            }
            for i in s.project.acts.indices {
                if let j = s.project.acts[i].scenes.firstIndex(where: { $0.id == id }), s.project.acts[i].scenes.indices.contains(j + delta) {
                    s.project.acts[i].scenes.swapAt(j, j + delta); return
                }
            }
        }
    }
    func movePage(_ id: UUID, to sceneID: UUID, before target: UUID? = nil) {
        guard canStructure, id != target, let from = project.locate(id),
              let destAct = project.acts.firstIndex(where: { $0.scenes.contains { $0.id == sceneID } }),
              let destScene = project.acts[destAct].scenes.firstIndex(where: { $0.id == sceneID }) else { return }
        edit(L("移动页面", "Move Slide")) { s in
            let page = s.project.acts[from.act].scenes[from.scene].pages.remove(at: from.page)
            let others = s.project.acts[destAct].scenes[destScene].pages
            let index = others.firstIndex(where: { $0.id == target }) ?? others.count
            s.project.acts[destAct].scenes[destScene].pages.insert(page, at: index)
            if s.pageID != id { s.layerID = nil }
            s.pageID = id
        }
        normalizeInspector()
    }
    func reorderPage(_ id: UUID, delta: Int) {
        let pages = project.pages
        guard let index = pages.firstIndex(where: { $0.id == id }), pages.indices.contains(index + delta),
              let dest = project.locate(pages[index + delta].id) else { return }
        let scene = project.acts[dest.act].scenes[dest.scene]
        let insertion = dest.page + (delta > 0 ? 1 : 0)
        movePage(id, to: scene.id, before: scene.pages.indices.contains(insertion) ? scene.pages[insertion].id : nil)
    }
    func duplicatePage() {
        var copy = page.copied()
        copy.name += L(" 副本", " Copy")
        appendPage(copy)
    }
    func deletePage() {
        guard canDeletePage, let loc = project.locate(pageID) else { return }
        let index = pageIndex
        stopSimulation()
        edit(L("删除页面", "Delete Slide")) { s in
            s.project.acts[loc.act].scenes[loc.scene].pages.remove(at: loc.page)
            let pages = s.project.pages
            s.pageID = pages[min(index, pages.count-1)].id; s.layerID = nil
        }
        inspector = .page; playhead = 0
    }
    func addLayer(_ layer: StageLayer, media: [StudioAsset] = [], targetPage: UUID? = nil) {
        guard let loc = project.locate(targetPage ?? pageID), layer.kind != .game else { return }
        let selectInserted = targetPage == nil || targetPage == pageID
        let kind = layer.kind
        edit(L("插入", "Insert ") + kind.title) { s in
            addAssets(media, to: &s.project)
            s.project[loc].layers.append(layer)
            if selectInserted { s.layerID = layer.id }
        }
        if selectInserted { inspector = .object }
    }
    func updateLayer(_ layer: StageLayer, final: Bool = true, key: String? = nil) {
        guard let loc = project.locate(pageID), let j = page.layers.firstIndex(where: { $0.id == layer.id }) else { return }
        let current = page.layers[j]
        var layer = layer
        if layer.kind == .image && (layer.transform.width != current.transform.width || layer.transform.height != current.transform.height) { layer.stretchImage = true }
        if current.locked && current.locked == layer.locked && current.hidden == layer.hidden { return }
        if inlineText?.id == layer.id, layer.kind == .text, !layer.locked, !layer.hidden {
            applyInlineLayer(layer)
            return
        }
        edit(L("调整图层", "Adjust Layer"), key: key.map { layer.id.uuidString + $0 }, final: final) { s in
            s.project[loc].layers[j] = layer.afterLocalTextEdit(from: current)
        }
    }
    func changePose(_ id: UUID, pose: StageTransform, final: Bool = true, key: String? = nil, sizingImage: Bool = false) {
        guard var layer = page.layers.first(where: { $0.id == id }), !layer.locked, pose.valid else { return }
        let originalPose = layer.pose(at: playhead, includeMotion: false)
        if layer.kind == .image && (sizingImage || originalPose.width != pose.width || originalPose.height != pose.height) {
            layer.beginImageStretch(size: layer.legacyImageSize(assets.image))
        }
        if !layer.keyframes.isEmpty && playhead >= layer.start {
            let t = playhead - layer.start
            let target = TimelineKeyframeTarget(layer: layer, time: playhead)
            if let i = layer.keyframes.firstIndex(where: { $0.id == target.frameID }) { layer.keyframes[i].transform = pose }
            else if let newID = layer.insertMotionKeyframe(at: t),
                    let i = layer.keyframes.firstIndex(where: { $0.id == newID }) {
                layer.keyframes[i].transform = pose
            }
        } else {
            let resized = layer.transform.width != pose.width || layer.transform.height != pose.height
            layer.transform = pose
            if resized && layer.kind == .text { StageTextLayout.fitHeight(&layer) }
        }
        updateLayer(layer, final: final, key: key)
    }
    func toggleKeyframe(_ id: UUID) {
        guard var layer = page.layers.first(where: { $0.id == id }), !layer.locked, !layer.kind.isAudio else { return }
        switch TimelineKeyframeTarget(layer: layer, time: playhead) {
        case .locateStart:
            playhead = layer.start
            return
        case .remove(let frameID):
            layer.keyframes.removeAll { $0.id == frameID }
        case .add:
            layer.insertMotionKeyframe(at: playhead - layer.start)
        }
        layer.keyframes.sort { $0.time < $1.time }
        updateLayer(layer)
    }
    func removeLayer(_ id: UUID) {
        guard let layer = page.layers.first(where: { $0.id == id }), layer.kind != .game, !layer.locked,
              let loc = project.locate(pageID) else { return }
        edit(L("删除图层", "Delete Layer")) { s in
            s.project[loc].layers.removeAll { $0.id == id }
            let remainingGroups = Set(s.project[loc].layers.compactMap(\.groupID))
            s.project[loc].layerGroups?.removeAll { !remainingGroups.contains($0.id) }
            if s.project[loc].layerGroups?.isEmpty == true { s.project[loc].layerGroups = nil }
            s.layerID = nil
        }
        normalizeInspector()
    }
    func groupSelectedLayers() {
        let targets = selectedLayerIDs.filter { id in
            guard let item = page.layers.first(where: { $0.id == id }) else { return false }
            return !item.locked && item.kind != .game
        }
        guard !targets.isEmpty, let loc = project.locate(pageID) else { return }
        let count = (page.layerGroups?.count ?? 0) + 1
        let group = LayerGroup(name: L("编组 \(count)", "Group \(count)"))
        edit(L("图层编组", "Group Layers")) { s in
            var groups = s.project[loc].layerGroups ?? []
            groups.append(group)
            s.project[loc].layerGroups = groups
            for i in s.project[loc].layers.indices where targets.contains(s.project[loc].layers[i].id) {
                s.project[loc].layers[i].groupID = group.id
            }
            let active = Set(s.project[loc].layers.compactMap(\.groupID))
            s.project[loc].layerGroups?.removeAll { !active.contains($0.id) }
        }
    }
    func ungroupSelectedLayers() {
        let targets = selectedLayerIDs
        let targetGroups = Set(page.layers.filter { targets.contains($0.id) }.compactMap(\.groupID))
        guard !targetGroups.isEmpty, let loc = project.locate(pageID) else { return }
        edit(L("取消图层编组", "Ungroup Layers")) { s in
            for i in s.project[loc].layers.indices {
                if let gid = s.project[loc].layers[i].groupID, targetGroups.contains(gid) {
                    s.project[loc].layers[i].groupID = nil
                }
            }
            s.project[loc].layerGroups?.removeAll { targetGroups.contains($0.id) }
            if s.project[loc].layerGroups?.isEmpty == true { s.project[loc].layerGroups = nil }
        }
    }
    func toggleLayerGroupCollapsed(_ groupID: UUID) {
        updatePage(L("折叠图层编组", "Toggle Layer Group")) { page in
            guard let i = page.layerGroups?.firstIndex(where: { $0.id == groupID }) else { return }
            page.layerGroups?[i].collapsed.toggle()
        }
    }
    func renameLayerGroup(_ groupID: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        updatePage(L("重命名图层编组", "Rename Layer Group"), key: groupID.uuidString) { page in
            guard let i = page.layerGroups?.firstIndex(where: { $0.id == groupID }) else { return }
            page.layerGroups?[i].name = trimmed
        }
    }
    func setLayerGroupHidden(_ groupID: UUID, hidden: Bool) {
        updatePage(L("切换编组显示", "Toggle Group Visibility")) { page in
            for i in page.layers.indices where page.layers[i].groupID == groupID {
                page.layers[i].hidden = hidden
            }
        }
    }
    func setLayerGroupLocked(_ groupID: UUID, locked: Bool) {
        updatePage(L("切换编组锁定", "Toggle Group Lock")) { page in
            for i in page.layers.indices where page.layers[i].groupID == groupID {
                page.layers[i].locked = locked
            }
        }
    }
    func ungroupLayerGroup(_ groupID: UUID) {
        updatePage(L("解散图层编组", "Ungroup")) { page in
            for i in page.layers.indices where page.layers[i].groupID == groupID {
                page.layers[i].groupID = nil
            }
            page.layerGroups?.removeAll { $0.id == groupID }
            if page.layerGroups?.isEmpty == true { page.layerGroups = nil }
        }
    }
    func originalAspectSize(for layer: StageLayer) -> CGSize? {
        guard layer.kind == .image, let id = layer.assetID, let img = assets.image(id), img.size.height > 0 else { return nil }
        let w = img.size.width * (1 - layer.crop.left - layer.crop.right)
        let h = img.size.height * (1 - layer.crop.top - layer.crop.bottom)
        guard w > 0, h > 0 else { return nil }
        return CGSize(width: w, height: h)
    }
    func orderLayer(_ id: UUID, to index: Int) {
        guard let origin = page.layers.firstIndex(where: { $0.id == id }), page.layers.indices.contains(index), !page.layers[origin].locked else { return }
        updatePage(L("排列图层", "Reorder Layers")) { page in
            let layer = page.layers.remove(at: origin)
            page.layers.insert(layer, at: index)
        }
    }
    func orderLayer(_ id: UUID, above target: UUID) {
        guard id != target, let origin = page.layers.firstIndex(where: { $0.id == id }),
              let destination = page.layers.firstIndex(where: { $0.id == target }), !page.layers[origin].locked else { return }
        let index = destination + (origin > destination ? 1 : 0)
        orderLayer(id, to: index)
    }
    // 一次画布编辑是一次文稿操作。编辑期间由 NSTextView 负责细粒度撤销。
    func editText(_ id: UUID, point: CGPoint? = nil, selectAll: Bool = false) {
        guard player == nil, let item = page.layers.first(where: { $0.id == id }),
              !item.hidden, !item.locked, item.kind == .text else { return }
        if inlineText?.id == id, let view = inlineView {
            view.window?.makeFirstResponder(view)
            if selectAll { view.selectAll(nil) }
            return
        }
        finishDirectEditing()
        selectLayer(id); textBaseline = state
        inlineText = CanvasTextRequest(id: id, point: point, selectAll: selectAll)
    }
    func insertText(at point: CGPoint? = nil, string: String? = nil) {
        guard player == nil else { return }
        finishDirectEditing(); finishGesture()
        let original = state, previousRedo = future
        let center = point ?? CGPoint(x: 1280, y: 400)
        let content = string ?? L("文字", "Text")
        let box = StageTransform(x: center.x, y: center.y, width: string == nil ? 680 : 1150, height: 149)
        var layer = StageLayer(kind: .text, name: String(content.prefix(24)), transform: box, text: content,
                               color: readableTextColor, fontSize: 96, bold: false)
        layer.textDetails = TextDetails(anchor: .middle)
        StageTextLayout.fitHeight(&layer)
        addLayer(layer)
        guard layerID == layer.id, string == nil else { return }
        if history.last?.snapshot == original { history.removeLast() }
        redoBeforeInsert = previousRedo; textBaseline = original; newTextLayerID = layer.id
        inlineText = CanvasTextRequest(id: layer.id, point: nil, selectAll: true)
    }
    private var readableTextColor: String {
        guard let c = StageRenderer.color(page.background).usingColorSpace(.sRGB) else { return "#FFFFFF" }
        return c.redComponent*0.21 + c.greenComponent*0.72 + c.blueComponent*0.07 > 0.62 ? "#18181A" : "#FFFFFF"
    }
    func applyInlineLayer(_ change: StageLayer) {
        guard inlineText?.id == change.id, layerID == change.id, player == nil, change.kind == .text,
              let loc = project.locate(pageID), let index = page.layers.firstIndex(where: { $0.id == change.id }),
              !page.layers[index].locked, !page.layers[index].hidden, page.layers[index] != change else { return }
        state.project[loc].layers[index] = change.afterLocalTextEdit(from: page.layers[index])
        refreshDirty()
    }
    func finishInlineText(cancel: Bool = false) {
        guard let session = inlineText else { return }
        inlineView?.finalize(cancel: cancel)
        let wasNew = newTextLayerID == session.id
        let empty = layer?.text.isEmpty == true
        let baseline = textBaseline
        textBaseline = nil; inlineText = nil; inlineView = nil; textSelection = nil; newTextLayerID = nil
        defer { redoBeforeInsert = nil }
        guard let baseline else { return }
        if cancel || (wasNew && empty) {
            if let previousRedo = redoBeforeInsert { future = previousRedo }
            restore(baseline)
        } else if baseline.project != state.project {
            register(baseline, title: { wasNew ? L("插入文字", "Insert Text") : L("编辑文字", "Edit Text") })
            refreshDirty()
        }
    }
    func cancelNewText(_ id: UUID) {
        guard newTextLayerID == id else { return }
        finishInlineText(cancel: true)
    }
    func finishDirectEditing() {
        if inlineText != nil { finishInlineText() }
        if activeCrop != nil {
            if let cropView { cropView.commit() } else { activeCrop = nil }
        }
    }
    func beginCrop(_ id: UUID) {
        guard player == nil, let layer = page.layers.first(where: { $0.id == id }), !layer.hidden, !layer.locked,
              [.image, .video, .game].contains(layer.kind) else { return }
        if layer.kind == .game {
            guard let game = page.game, let module = gameModule, game.dataVersion <= module.version else {
                issue = L("尚未安装此游戏或版本过低，暂时无法裁切。", "Cropping requires a compatible version of this game."); return
            }
            stopSimulation()
        } else {
            guard let asset = layer.assetID, layer.kind == .image ? assets.image(asset) != nil : assets.poster(asset) != nil else {
                issue = L("无法载入裁切源图像。", "Can’t load the source image for cropping."); return
            }
        }
        finishDirectEditing(); selectLayer(id); activeCrop = id
    }
    func finishCrop(id: UUID, result: StageCrop?) {
        guard activeCrop == id else { return }
        activeCrop = nil; cropView = nil
        guard let result, result.valid, var layer, layer.id == id, !layer.locked else { return }
        layer.crop = result; updateLayer(layer)
    }
    func duplicateSelection() {
        if editingGame {
            if let clip = copiedGameObject() { report { try pasteGameObject(clip) } }
            return
        }
        if hasMultipleLayers { duplicateSelectedLayers(); return }
        if let layer, layer.kind != .game {
            var copy = layer.copied()
            copy.name += L(" 副本", " Copy"); copy.offsetLayerAndFrames(dx: 36, dy: 36)
            copy.locked = false
            addLayer(copy)
        } else if canStructure { duplicatePage() }
    }
    func inheritClipboard(from other: EditorStore) {
        copiedLayers = other.copiedLayers
        copiedLayer = other.copiedLayer
        copiedPage = other.copiedPage
        portableSlide = other.portableSlide
        copiedObject = other.copiedObject
    }
    func copySelection() {
        copiedLayers = nil; portableSlide = nil
        if editingGame {
            guard let clip = copiedGameObject() else { return }
            copiedObject = clip; copiedPage = nil; copiedLayer = nil
            let name = clip.object.name
            showInfo(L("已复制“\(name)”", "Copied “\(name)”"))
            return
        }
        copiedObject = nil
        if hasMultipleLayers { copiedLayer = nil; copiedPage = nil; copySelectedLayers(); return }
        if let layer, layer.kind != .game {
            copiedLayer = (layer, project.assets.first { $0.id == layer.assetID }, assets.store)
            copiedPage = nil; showInfo(L("已复制图层", "Layer copied"))
        } else {
            let ids = project.assetIDs(for: page)
            portableSlide = project.portablePage(page)
            copiedPage = (page, project.assets.filter { ids.contains($0.id) }, assets.store)
            copiedLayer = nil; showInfo(L("已复制页面", "Slide copied"))
        }
    }
    func pasteSelection() {
        if editingGame {
            if let clip = copiedObject { report { try pasteGameObject(clip) } }
            return
        }
        if copiedLayers != nil { report { try pasteCopiedLayers() }; return }
        report {
            if let (layer, asset, source) = copiedLayer {
                var copy = layer.copied()
                let media = try assets.store.mergeAssets(from: source, assets: asset.map { [$0] } ?? [])
                copy.assetID = media.first?.id
                copy.offsetLayerAndFrames(dx: 32, dy: 32)
                if source !== assets.store { copy.textStyleID = nil }
                else { project.reconcileTextStyle(&copy) }
                let droppedTrigger = copy.animationTrigger?.compatible(with: page) == false
                if droppedTrigger { copy.animationTrigger = nil }
                copy.locked = false
                if let id = copy.assetID, copy.kind.isMedia { _ = assets.duration(id) }
                addLayer(copy, media: media)
                if droppedTrigger {
                    showInfo(L("已粘贴，跳过了此页不可用的动画触发器。", "Pasted without the animation trigger unavailable on this slide."))
                }
            } else if let (page, media, source) = copiedPage, canStructure {
                let original = source === assets.store && (page.masterID == nil || project.master(for: page) != nil)
                try insertCopy(of: original ? page : portableSlide ?? page, assets: media, source: source)
            }
        }
    }
}
