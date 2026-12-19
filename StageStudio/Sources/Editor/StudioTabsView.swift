import AppKit
import SwiftUI

struct StudioWindow: View {
    @ObservedObject var tabs: StudioTabs
    @StateObject private var theme = StudioThemeObserver()
    var body: some View {
        StudioTabContent(tabs: tabs, current: tabs.focused)
            .environment(\.colorScheme, theme.colorScheme)
            .environment(\.locale, StudioLanguage.current.locale)
            .tint(StudioStyle.accent)
    }
}

private struct StudioTabContent: View {
    @ObservedObject var tabs: StudioTabs
    @ObservedObject var current: EditorStore

    var body: some View {
        VStack(spacing: 0) {
            if current.player == nil && current.welcome != .startup {
                StudioTabBar(tabs: tabs)
                Line()
            }
            GeometryReader { bounds in
                ZStack {
                    if tabs.activeTool == nil {
                        StudioRoot(model: current).id(current.documentID)
                    }
                    // 隐藏而不重建。分谱草稿、光标位置、轨道选择和工具域内撤销历史随各自标签保留。
                    ForEach(tabs.tools) { tool in
                        let active = tabs.selectedID == tool.id
                        StudioToolHost(tab: tool, editor: tool.editor)
                            .frame(width: bounds.size.width, height: bounds.size.height)
                            .opacity(active ? 1 : 0)
                            .accessibilityHidden(!active)
                            .allowsHitTesting(active)
                            .disabled(!active)
                            .zIndex(active ? 1 : -1)
                    }
                }.frame(width: bounds.size.width, height: bounds.size.height)
            }
        }.background(StudioStyle.panel)
    }
}

private struct StudioToolHost: View {
    let tab: StudioToolTab
    @ObservedObject var editor: EditorStore
    var body: some View {
        StudioSheet(model: editor, item: tab.kind.sheet)
            .onPreferenceChange(ScoreTutorialKey.self) { tab.scoreTopic = $0 }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .studioPanel()
            .alert(L("需要处理", "Action Required"), isPresented: Binding(
                get: { editor.toolIsActive && editor.issue != nil && editor.player == nil },
                set: { if !$0 { editor.issue = nil } })) {
                    if tab.copyPage != nil {
                        Button(L("用草稿新建副本", "Make Copy with Draft")) {
                            editor.issue = nil
                            tab.owner.tabs?.copyDraft(tab)
                        }
                    }
                    Button(L("返回草稿", "Back to Draft"), role: .cancel) { editor.issue = nil }
                } message: { Text(editor.issue ?? "") }
    }
}

private struct StudioTabBar: View {
    @ObservedObject var tabs: StudioTabs
    var body: some View {
        HStack(spacing: 0) {
            Menu {
                Button(L("新建演出", "New Show")) { tabs.document.requestNew() }
                Button(L("打开…", "Open…")) { tabs.document.requestOpen() }
                Divider()
                ForEach(tabs.documents, id: \.documentID) { doc in
                    Button { tabs.activate(doc.documentID) } label: {
                        Label(tabs.title(for: doc), systemImage: doc === tabs.document ? "checkmark" : "doc")
                    }
                    ForEach(tabs.tools.filter { $0.owner === doc }) { tab in
                        Button { tabs.activate(tab.id) } label: {
                            Label("    " + tab.title + " · " + tab.source.name, systemImage: tab.kind.icon)
                        }
                    }
                }
            } label: {
                Image(systemName: "rectangle.stack").frame(width: 32, height: 33).contentShape(Rectangle())
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .padding(.horizontal, 5).accessibilityLabel(L("所有标签页", "All Tabs"))
                .help(L("新建、打开或切换标签页", "Create, open or switch tabs"))
            Line(vertical: true).frame(height: 19)
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3) {
                        ForEach(tabs.documents, id: \.documentID) { doc in
                            tabButton(id: doc.documentID, title: tabs.title(for: doc),
                                      detail: doc.fileURL?.path ?? doc.project.title,
                                      icon: doc.project.kind == .game ? "gamecontroller" : "rectangle.on.rectangle",
                                      dirty: doc.dirty, isTool: false)
                            ForEach(tabs.tools.filter { $0.owner === doc }) { tool in
                                tabButton(id: tool.id, title: tool.title, detail: tool.detail,
                                          icon: tool.kind.icon, dirty: tool.dirty, isTool: true)
                            }
                            if doc !== tabs.documents.last { Line(vertical: true).frame(height: 16).padding(.horizontal, 3) }
                        }
                    }.padding(.horizontal, 5)
                }
                .onAppear { reader.scrollTo(tabs.selectedID) }
                .onChange(of: tabs.selectedID) { _, id in reader.scrollTo(id) }
            }
            Line(vertical: true).frame(height: 19)
            GlyphButton(icon: "plus", hint: L("新建演出标签页  ⌘N", "New Show Tab  ⌘N"), size: 26) {
                tabs.document.requestNew()
            }.padding(.horizontal, 8)
        }.frame(height: 37).background(StudioStyle.base)
    }
    private func tabButton(id: UUID, title: String, detail: String, icon: String,
                           dirty: Bool, isTool: Bool) -> some View {
        let active = id == tabs.selectedID
        let progress = dirty ? (isTool ? L("未应用的草稿", "Unapplied draft") : L("未保存", "Unsaved")) : ""
        let full = title + (dirty ? " · " + progress : "")
        return HStack(spacing: 0) {
            Button { tabs.activate(id) } label: {
                HStack(spacing: 7) {
                    Image(systemName: icon).font(.system(size: 12, weight: .medium))
                        .foregroundStyle(active ? StudioStyle.accent : StudioStyle.muted)
                    Text(verbatim: title).lineLimit(1).truncationMode(.middle)
                        .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? StudioStyle.white : StudioStyle.muted)
                    if dirty { Circle().fill(StudioStyle.accent).frame(width: 6, height: 6) }
                }.padding(.leading, 11).padding(.trailing, 6)
                    .frame(minWidth: 95, maxWidth: 214, minHeight: 29, maxHeight: 29, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help(full + "\n" + detail).accessibilityLabel(full)
                .accessibilityAddTraits(active ? .isSelected : [])
            Button { tabs.close(id) } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .medium))
                    .foregroundStyle(StudioStyle.muted).frame(width: 26, height: 29).contentShape(Rectangle())
            }.buttonStyle(.plain).studioRowHover(radius: 5)
                .help(L("关闭“\(title)”", "Close “\(title)”"))
                .accessibilityLabel(L("关闭“\(title)”", "Close “\(title)”"))
        }.background(active ? StudioStyle.surface : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(active ? StudioStyle.line : .clear))
            .studioRowHover().studioPointer(.pointingHand).id(id)
    }
}
