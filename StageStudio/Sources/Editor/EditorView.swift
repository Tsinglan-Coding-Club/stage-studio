import AppKit
import SwiftUI

struct StudioRoot: View {
    @ObservedObject var model: EditorStore
    @StateObject private var theme = StudioThemeObserver()
    private var libraryPresented: Binding<Bool> {
        Binding(get: { model.libraryMode != nil }, set: { if !$0 { model.libraryMode = nil } })
    }
    var body: some View {
        Group {
            if let player = model.player, player.mode == .show {
                OperatorConsole(model: model, player: player).environment(\.colorScheme, .dark)
            } else if model.welcome != nil {
                WelcomeView(model: model)
            } else if model.editingGame && (model.player == nil || model.tryingScore) {
                GameWorkspace(model: model)
            } else if model.showPageBrowser && model.player == nil {
                PageBrowser(model: model)
            } else {
                EditorView(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, theme.colorScheme)
        .tint(StudioStyle.accent).accentColor(StudioStyle.accent)
        .environment(\.locale, StudioLanguage.current.locale)
        .sheet(item: $model.activeSheet, onDismiss: model.finishStudioSheet) { item in
            StudioSheet(model: model, item: item).studioPanel()
                .environment(\.locale, StudioLanguage.current.locale)
        }
        .sheet(isPresented: libraryPresented) {
            let visible = NSApp.mainWindow?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
            SlideLibrary(model: model, startInGames: model.libraryMode == true)
                .environment(\.locale, StudioLanguage.current.locale)
                .frame(width: min(1060, max(860, (visible?.width ?? 1200) - 120)),
                       height: min(670, max(510, (visible?.height ?? 840) - 120)))
        }
        .alert(L("需要处理", "Action Required"), isPresented: Binding(get: { model.issue != nil && model.activeSheet == nil && model.libraryMode == nil },
                                              set: { if !$0 { model.issue = nil } })) {
            Button(L("知道了", "OK")) { model.issue = nil }
        } message: { Text(model.issue ?? "") }
        .alert(L("当前处于无声排练", "Rehearsal Is Muted"), isPresented: Binding(get: { model.silentShowStart != nil },
                                               set: { if !$0 { model.silentShowStart = nil } }),
               presenting: model.silentShowStart) { fromFirst in
            Button(L("开启声音并演出", "Present with Sound")) { model.resolveSilentShow(fromFirst: fromFirst, withAudio: true) }
            Button(L("继续无声排练", "Keep Rehearsing Muted")) { model.resolveSilentShow(fromFirst: fromFirst, withAudio: false) }
            Button(L("取消", "Cancel"), role: .cancel) { model.silentShowStart = nil }
        } message: { _ in
            Text(L("正式演出将播放伴奏、视频原声和音效。继续无声排练会留在本机，保留当前的静音设置。", "Presenting will play the music, video audio, and sound effects. Muted rehearsal stays on this Mac and keeps the current audio settings."))
        }
        .onChange(of: model.showPageBrowser) { _, opening in
            if opening { model.finishDirectEditing() }
        }
    }
}

struct EditorLayout {
    let size: CGSize
    var compact: Bool { size.width < 1200 || size.height < 730 }
    var navigatorWidth: CGFloat { min(285, max(185, (size.width * 0.17).rounded())) }
    var inspectorWidth: CGFloat { min(370, max(276, (size.width * 0.229).rounded())) }
    var maxTrackHeight: CGFloat { min(540, (size.height * 0.46).rounded()) }
    func trackHeight(_ explicit: CGFloat?) -> CGFloat {
        let ideal = min(300, max(174, (size.height * 0.274).rounded()))
        return min(maxTrackHeight, max(122, explicit ?? ideal))
    }
}

private struct EditorView: View {
    @ObservedObject var model: EditorStore
    var body: some View {
        GeometryReader { geo in
            let layout = EditorLayout(size: geo.size)
            VStack(spacing: 0) {
                MainToolbar(model: model, compact: layout.compact || geo.size.width < 1400)
                    .id(StudioLanguage.current)
                Line()
                if let coordinator = model.tabs?.agentCoordinator {
                    AgentProposalBanner(model: model, coordinator: coordinator)
                }
                DockWorkspace(model: model, layout: layout)
                    .frame(maxHeight: .infinity)
                Line()
                StudioStatus(model: model)
            }.background(StudioStyle.panel)
        }
    }
}

private struct StudioStatus: View {
    @ObservedObject var model: EditorStore
    var body: some View {
        HStack(spacing: 12) {
            Text(L("第 \(model.pageIndex + 1) / \(model.project.pages.count) 页", "Slide \(model.pageIndex + 1) / \(model.project.pages.count)")).monospacedDigit().fixedSize()
            Line(vertical: true).frame(height: 13)
            StudioStatusHint(hint: model.pointerHint, fallback: model.info)
            Spacer(minLength: 8)
            Button { model.activeSheet = .preferences } label: {
                let connected = model.controllerNames.contains { !$0.isEmpty }
                Label(connected ? model.controllerStatus : L("键盘  J / K / L", "Keyboard  J / K / L"), systemImage: connected ? "gamecontroller" : "keyboard").contentShape(Rectangle())
            }.buttonStyle(.plain).contentShape(Rectangle()).studioPointer(.pointingHand).help(model.controllerStatus + L(" · 打开设备与输出", " · Open Devices & Output"))
            Line(vertical: true).frame(height: 13)
            Button { model.activeSheet = .preferences } label: {
                Label(model.silent ? L("无声排练", "Muted") : L("声音开启", "Sound On"), systemImage: model.silent ? "speaker.slash.fill" : "speaker.wave.2")
                    .foregroundStyle(model.silent ? StudioStyle.amber : StudioStyle.muted).contentShape(Rectangle())
            }.buttonStyle(.plain).fixedSize().contentShape(Rectangle()).studioPointer(.pointingHand).help(L("打开设备与输出，设置排练声音", "Open Devices & Output to adjust rehearsal audio"))
            Button { model.activeSheet = .preferences } label: {
                Label(model.stretch ? L("拉伸补偿", "Stretch Compensation") : L("原生画幅", "Native Aspect"), systemImage: "display").contentShape(Rectangle())
            }.buttonStyle(.plain).fixedSize().contentShape(Rectangle()).studioPointer(.pointingHand).help(L("打开设备与输出，检查画幅", "Open Devices & Output to check the aspect ratio"))
            GlyphButton(icon: "gearshape", hint: L("设备与输出  ⌘,", "Devices & Output  ⌘,"), size: 21) { model.activeSheet = .preferences }
            if let coordinator = model.tabs?.agentCoordinator {
                AgentStatusPill(model: model, coordinator: coordinator)
            }
            GlyphButton(icon: "questionmark.circle", hint: L("操作指南  ⇧⌘/", "User Guide  ⇧⌘/"), size: 21) { model.activeSheet = .help }
        }.padding(.horizontal, 16).frame(height: 28).lineLimit(1)
            .font(.system(size: 11.5)).foregroundStyle(StudioStyle.muted).background(StudioStyle.panel)
            .disabled(model.player != nil)
    }
}

private struct AgentStatusPill: View {
    @ObservedObject var model: EditorStore
    @ObservedObject var coordinator: AgentCollaborationCoordinator
    var body: some View {
        let pending = coordinator.proposals(for: model.documentID).count
        Button { model.activeSheet = .agentCollaboration } label: {
            HStack(spacing: 4) {
                Image(systemName: "sparkles")
                    .foregroundStyle(coordinator.isEnabled ? StudioStyle.accent : StudioStyle.muted)
                if coordinator.isEnabled {
                    Text("MCP · " + coordinator.mode.shortTitle)
                        .foregroundStyle(StudioStyle.white)
                } else {
                    Text("MCP")
                }
                if pending > 0 {
                    Text("\(pending)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(StudioStyle.accent, in: Capsule())
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .studioPointer(.pointingHand)
        .help(L("AI 代理协作 (MCP) · ", "AI Agent Collaboration (MCP) · ") + coordinator.mode.title)
    }
}
