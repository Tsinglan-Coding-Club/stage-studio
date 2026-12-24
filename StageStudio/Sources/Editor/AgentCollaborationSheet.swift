import AppKit
import SwiftUI

struct AgentCollaborationSheet: View {
    @ObservedObject var model: EditorStore
    @Environment(\.dismiss) private var dismiss
    @State private var copiedMessage: String?

    private var coordinator: AgentCollaborationCoordinator? { model.tabs?.agentCoordinator }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(L("AI 代理协作 (MCP)", "AI Agent Collaboration (MCP)"), systemImage: "sparkles")
                    .font(.system(size: 18, weight: .semibold))
                Spacer()
                if let coordinator {
                    Toggle(coordinator.isEnabled ? L("已开启", "Active") : L("已关闭", "Off"),
                           isOn: Binding(get: { coordinator.isEnabled },
                                         set: { coordinator.setEnabled($0) }))
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .help(L("开启或关闭本地 MCP 实时协作桥接（默认实时协作）", "Enable or disable the local MCP live bridge (defaults to Live Apply)"))
                }
            }
            .padding(.horizontal, 22).frame(height: 54)
            Line()

            if let coordinator {
                ScrollView {
                    AgentCollaborationContent(model: model, coordinator: coordinator, copiedMessage: $copiedMessage)
                        .padding(22)
                }
            } else {
                VStack(spacing: 12) {
                    Text(L("当前窗口未初始化 AI 协作桥接。", "The AI collaboration bridge is unavailable in this context."))
                        .foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Line()
            HStack {
                if let copiedMessage {
                    Label(copiedMessage, systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(StudioStyle.accent)
                } else {
                    Text(L("仅绑定本机 AF_UNIX 私有套接字，不开网络端口。演出放映期间自动拦截所有外部写入。",
                           "Uses a local AF_UNIX private socket only (no network ports). All writes are blocked during playback."))
                        .studioText()
                }
                Spacer()
                Button(L("完成", "Done")) { dismiss() }
                    .buttonStyle(StudioButtonStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 22).frame(height: 54).background(StudioStyle.panel)
        }
        .studioSheetSize(width: 680, height: 610)
    }
}

private struct AgentCollaborationContent: View {
    @ObservedObject var model: EditorStore
    @ObservedObject var coordinator: AgentCollaborationCoordinator
    @Binding var copiedMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            modeSection
            Line()
            quickConnectSection
            Line()
            mediaPolicySection
            Line()
            historySection
        }
    }

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(name: L("协作模式与状态", "Mode & Status"), icon: "point.3.connected.trianglepath.dotted")
            Picker(L("协作模式", "Mode"), selection: Binding(
                get: { coordinator.mode },
                set: { coordinator.setMode($0) }
            )) {
                ForEach(AgentBridgeMode.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text(coordinator.mode.summary)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let path = coordinator.activeSocketPath {
                HStack(spacing: 8) {
                    Circle().fill(Color.green).frame(width: 7, height: 7)
                    Text(L("本地监听中：", "Listening locally: ") + path)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            if let error = coordinator.bridgeError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(StudioStyle.amber)
            }
            if !coordinator.proposals(for: model.documentID).isEmpty {
                HStack {
                    Label(L("当前工程有 \(coordinator.proposals(for: model.documentID).count) 条待审阅 AI 提案",
                            "\(coordinator.proposals(for: model.documentID).count) pending AI proposal(s) for this document"),
                          systemImage: "doc.badge.gearshape")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(StudioStyle.accent)
                    Spacer()
                    Button(L("查看对比…", "Review Diff…")) {
                        model.activeProposalID = coordinator.proposals(for: model.documentID).first?.id
                        model.activeSheet = .agentProposal
                    }
                    .buttonStyle(StudioButtonStyle(primary: true))
                }
                .padding(10)
                .background(StudioStyle.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var quickConnectSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(name: L("快速接入 AI Agent", "Quick Connect"), icon: "link")
            Text(L("在 Antigravity、Claude Code / Desktop、Cursor 或 Codex 的 MCP 配置中添加以下本地 stdio 服务。运行 GUI 时自动实时联动，未打开窗口时自动无头操作 .stageshow / .stagegame。",
                   "Add this stdio MCP server to Antigravity, Claude, Cursor, or Codex. It connects live when Stage Studio is open, and runs headlessly on .stageshow / .stagegame files otherwise."))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button {
                    let config = coordinator.mcpConfigJSON()
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(config, forType: .string)
                    flash(L("已复制 MCP JSON 配置", "Copied MCP JSON config"))
                } label: {
                    Label(L("复制 MCP 配置", "Copy MCP Config"), systemImage: "doc.on.doc")
                }
                .buttonStyle(StudioButtonStyle(primary: true))

                Button {
                    if let url = coordinator.exportSkill() {
                        flash(L("已导出：", "Exported: ") + url.lastPathComponent)
                    }
                } label: {
                    Label(L("导出 Agent Skill…", "Export Agent Skill…"), systemImage: "square.and.arrow.up")
                }
                .buttonStyle(StudioButtonStyle())

                Button {
                    _ = coordinator.copyContextBrief(for: model)
                    flash(L("已复制当前页上下文与渲染路径", "Copied slide context & PNG path"))
                } label: {
                    Label(L("复制当前页上下文", "Copy Slide Context"), systemImage: "rectangle.and.text.magnifyingglass")
                }
                .buttonStyle(StudioButtonStyle())
            }
        }
    }

    private var mediaPolicySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(name: L("本地素材与 MIDI 导入范围", "Local Media & MIDI Access"), icon: "folder.badge.gearshape")
            Text(coordinator.mediaPolicy.restrictsFolders
                 ? L("当前仅允许 Agent 读取下列白名单目录中的普通非符号链接文件。", "Agent imports are restricted to regular non-symlink files inside the folders below.")
                 : L("默认允许 Agent 读取当前用户有权限的普通非符号链接文件（始终禁止符号链接与外部协议）。你也可以添加目录以收紧限制。", "Agents may read regular non-symlink local files accessible to your account (symlinks are always blocked). Add folders below to restrict access."))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if coordinator.mediaPolicy.restrictsFolders {
                VStack(spacing: 6) {
                    ForEach(coordinator.mediaPolicy.allowedDirectories, id: \.self) { path in
                        HStack {
                            Image(systemName: "folder").foregroundStyle(.secondary)
                            Text(path).font(.system(size: 11.5, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button { coordinator.removeAllowedDirectory(path) } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }.buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(StudioStyle.field, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }

            HStack(spacing: 10) {
                Button {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    panel.allowsMultipleSelection = true
                    if panel.runModal() == .OK {
                        for url in panel.urls { coordinator.addAllowedDirectory(url) }
                    }
                } label: {
                    Label(L("添加允许目录…", "Add Allowed Folder…"), systemImage: "folder.badge.plus")
                }
                .buttonStyle(StudioButtonStyle())

                if coordinator.mediaPolicy.restrictsFolders {
                    Button(L("恢复默认（允许普通本地文件）", "Allow Any Local File")) {
                        coordinator.clearAllowedDirectories()
                    }
                    .buttonStyle(StudioButtonStyle())
                }
            }
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionHeader(name: L("本次会话操作记录", "Session Activity"), icon: "clock.arrow.circlepath")
                Spacer()
                Button(L("打开工程版本…", "Version History…")) {
                    model.activeSheet = .versionHistory
                }
                .buttonStyle(StudioButtonStyle())
            }
            if coordinator.history.isEmpty {
                Text(L("尚无 AI 协作调用记录。", "No AI collaboration activity yet."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 6) {
                    ForEach(coordinator.history.prefix(12)) { entry in
                        HStack(spacing: 10) {
                            Text(entry.status.title)
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(statusColor(entry.status).opacity(0.16), in: Capsule())
                                .foregroundStyle(statusColor(entry.status))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.summary).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Text("\(entry.tool) · \(entry.changedSlides) \(L("页", "slides"))" + (entry.addedAssets > 0 ? " · +\(entry.addedAssets) \(L("素材", "assets"))" : ""))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(entry.timestamp, style: .time)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(StudioStyle.field, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
    }

    private func statusColor(_ status: AgentHistoryEntry.Status) -> Color {
        switch status {
        case .applied: return .green
        case .pending: return StudioStyle.accent
        case .failed: return StudioStyle.amber
        case .discarded, .readOnly: return .secondary
        }
    }

    private func flash(_ message: String) {
        copiedMessage = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            if copiedMessage == message { copiedMessage = nil }
        }
    }
}
