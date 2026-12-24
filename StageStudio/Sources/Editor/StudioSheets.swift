import SwiftUI
import AppKit

extension NSScreen {
    var studioID: UInt32? { (deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value }
}

struct StudioSheet: View {
    @ObservedObject var model: EditorStore
    var item: EditorSheet
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        switch item {
        case .resources: ResourceBrowser(model: model)
        case .shapes: ShapeLibrary(model: model)
        case .gameEditor:
            buildEditor().disabled(model.tryingScore)
                .accessibilityHidden(model.tryingScore)
                .overlay {
                    if model.tryingScore, let player = model.player {
                        InPlacePreview(model:model,player:player)
                            .frame(maxWidth:.infinity,maxHeight:.infinity)
                            .background(StudioStyle.surface)
                    }
                }.interactiveDismissDisabled(model.tryingScore)
                .alert(L("无法试玩", "Can’t Start Playtest"), isPresented:Binding(get:{ model.issue != nil && model.player == nil && model.toolTab == nil },set:{ if !$0 { model.issue = nil } })) {
                    Button(L("返回修改", "Back to Editing")) { model.issue = nil }
                } message: { Text(model.issue ?? "") }
        case .settlement: SettlementEditor(model: model)
        case .replaceMusic:
            if let id = model.replacementTrack { TrackReplacementEditor(model: model, layerID: id) }
        case .check: PreflightSheet(model: model)
        case .preferences: DeviceSheet(model: model)
        case .commands: StudioCommandPalette(model: model, dismiss: model.performAfterCommands)
        case .transitionGallery: TransitionGallery(model: model)
        case .transitionBatch: TransitionBatchSheet(model: model)
        case .versionHistory: VersionHistorySheet(model: model)
        case .findReplace: FindReplaceSheet(model: model)
        case .masters: MasterStyleSheet(model: model)
        case .captions: CaptionCueSheet(model: model)
        case .mixer: MixerSheet(model: model)
        case .difficulties: DifficultySheet(model: model)
        case .motionPath: MotionPathSheet(model: model)
        case .motionPresets: AnimationPresetsSheet(model: model)
        case .animationTrigger: AnimationTriggerSheet(model: model)
        case .workspaceLayouts: WorkspaceLayoutsSheet(model: model)
        case .beatAnalysis: SlideBeatAnalysis(model: model)
        case .postShowSummary: PostShowSummarySheet(model: model)
        case .agentCollaboration: AgentCollaborationSheet(model: model)
        case .agentProposal: AgentProposalReviewSheet(model: model)
        case .help: HelpManual()
        case .shortcuts: GuideSheet()
        }
    }
    private func buildEditor() -> AnyView {
        do { return try model.gameEditor() }
        catch {
            return AnyView(VStack(alignment: .leading, spacing: 16) {
                Text(L("无法编辑游戏", "Can’t Edit Game")).font(.title2.bold())
                Text(error.localizedDescription)
                Button(L("关闭", "Close")) { model.closeEditingTool(dismiss) }.keyboardShortcut(.cancelAction)
            }.padding(24).frame(width: 440))
        }
    }
}

extension View {
    func studioSheetSize(width: CGFloat, height: CGFloat) -> some View {
        let limit = studioSheetHeight(height)
        return frame(width: width).frame(minHeight: 370, idealHeight: limit, maxHeight: limit)
    }
}

func studioSheetHeight(_ preferred: CGFloat) -> CGFloat {
    let window = NSApp?.keyWindow?.sheetParent ?? NSApp?.mainWindow
    let available = window?.screen?.visibleFrame.height ?? NSScreen.main?.visibleFrame.height ?? 800
    return min(preferred, max(370, min(available - 105, (window?.frame.height ?? 800) - 70)))
}

private struct GuideSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("\(StudioProduct.name) 快捷键", "Keyboard Shortcuts")).font(.system(size: 18, weight: .semibold))
                Spacer()
            }.padding(.horizontal, 22).frame(height: 54)
            Line()
            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    SectionHeader(name: L("编排与编辑", "Editing"), icon: "rectangle.on.rectangle")
                    Text(L("从页面库插入普通页或游戏页。在 I 形指针处点按编辑文字，拖边框移动，拖方柄缩放。双击游戏区域调整分谱、图层与事件。在“结算”中设置不同结果的后续动作。", "Insert slides and games from the slide library. Click text to type, drag the frame to move it, or drag a square handle to resize. Double-click a game to edit parts, layers, and events. Use Outcomes to set what happens after each result.")).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .top, spacing: 34) {
                        keys([(L("查找命令", "Find a Command"), "⇧⌘P"), (L("添加页面", "Add Slide"), "⇧⌘M"), (L("插入游戏页", "Insert Game Slide"), "⇧⌘G"), (L("打开素材库", "Open Assets"), "⇧⌘L")])
                        keys([(L("转场库", "Transitions"), "⌥⌘T"), (L("制作副本", "Duplicate"), "⌘D"), (L("导出独立游戏", "Export Game"), "⇧⌘E"), (L("设备与输出", "Devices & Output"), "⌘,")])
                    }
                    Line()
                    SectionHeader(name: L("预览、排练与演出", "Preview, Rehearse & Present"), icon: "play.rectangle")
                    HStack(alignment: .top, spacing: 34) {
                        keys([(L("预览本页", "Preview Slide"), "⌘↩"), (L("从当前页排练", "Rehearse from Here"), "⌥⌘R"), (L("从当前页演出", "Present from Here"), "⌥⌘↩"), (L("从头演出", "Present from Start"), "⇧⌘↩")])
                        keys([(L("演出翻页", "Change Slide"), L("←  /  → 或 ↩", "← / → or ↩")), (L("暂停或继续", "Pause / Resume"), "P"), (L("整页重播", "Replay Slide"), "R"), (L("演出遮幕或恢复", "Toggle Blackout"), "B")])
                    }
                    Text(L("按 Esc 或 ⌘. 返回编辑。要保留原曲位置，请在控制台选择本轮重试。", "Press Esc or ⌘. to return to the editor. Use Retry Round in the console to keep the current music position.")).studioText()
                    Line()
                    SectionHeader(name: L("现场输入", "Player Input"), icon: "gamecontroller")
                    Text(L("在“设备与输出”逐人认领手柄，或选择键盘接管。J、K、L 分别对应玩家 A、B、C，玩家 A 也可用 A 键或空格。按住不重复触发。", "Assign a controller to each player in Devices & Output or switch to keyboard input. J, K, and L trigger A, B, and C. Player A can also use A or Space. Holding a key does not repeat a clap.")).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }.padding(.horizontal, 22).padding(.vertical, 15)
            }
            Line()
            HStack {
                Text(L("演出前请在扩展桌面核对观众画面，并完成有声联排。", "Check the extended display and rehearse with sound before the show.")).studioText()
                Spacer()
                Button(L("完成", "Done")) { dismiss() }.buttonStyle(StudioButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
            }.padding(.horizontal, 22).frame(height: 55).background(StudioStyle.panel)
        }.studioSheetSize(width: 660, height: 600)
    }
    private func keys(_ pairs: [(String, String)]) -> some View {
        VStack(spacing: 7) {
            ForEach(pairs, id: \.0) { name, key in
                HStack {
                    Text(name)
                    Spacer()
                    Text(key).font(.system(size: 13, weight: .medium)).foregroundStyle(StudioStyle.muted)
                        .padding(.horizontal, 7).frame(minWidth: 32, minHeight: 21).background(StudioStyle.field, in: RoundedRectangle(cornerRadius: 4))
                }
            }
        }.frame(maxWidth: .infinity)
    }
}
