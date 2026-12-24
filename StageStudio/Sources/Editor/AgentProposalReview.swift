import AppKit
import SwiftUI

struct AgentProposalBanner: View {
    @ObservedObject var model: EditorStore
    @ObservedObject var coordinator: AgentCollaborationCoordinator

    var body: some View {
        if let proposal = coordinator.proposals(for: model.documentID).first {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .foregroundStyle(StudioStyle.accent)
                Text(L("AI 提案：", "AI Proposal: ") + proposal.summary)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(diffBadge(proposal.changes))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(StudioStyle.field, in: Capsule())
                Spacer()
                Button(L("查看对比…", "Review Diff…")) {
                    model.activeProposalID = proposal.id
                    model.activeSheet = .agentProposal
                }
                .buttonStyle(StudioButtonStyle())
                Button(L("应用", "Apply")) {
                    coordinator.applyProposal(proposal.id)
                }
                .buttonStyle(StudioButtonStyle(primary: true))
                Button(L("放弃", "Discard")) {
                    coordinator.discardProposal(proposal.id)
                }
                .buttonStyle(StudioButtonStyle())
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(StudioStyle.accent.opacity(0.10))
            .overlay(alignment: .bottom) { Line() }
        }
    }

    private func diffBadge(_ changes: ProjectVersionChanges) -> String {
        var parts: [String] = []
        if !changes.added.isEmpty { parts.append(L("+\(changes.added.count) 页", "+\(changes.added.count) added")) }
        if !changes.edited.isEmpty { parts.append(L("~\(changes.edited.count) 页", "~\(changes.edited.count) edited")) }
        if !changes.removed.isEmpty { parts.append(L("-\(changes.removed.count) 页", "-\(changes.removed.count) removed")) }
        if changes.addedAssets > 0 { parts.append(L("+\(changes.addedAssets) 素材", "+\(changes.addedAssets) assets")) }
        return parts.isEmpty ? L("仅属性调整", "Metadata only") : parts.joined(separator: " · ")
    }
}

struct AgentProposalReviewSheet: View {
    @ObservedObject var model: EditorStore
    @Environment(\.dismiss) private var dismiss

    private var coordinator: AgentCollaborationCoordinator? { model.tabs?.agentCoordinator }
    private var proposal: AgentProposal? {
        guard let coordinator else { return nil }
        if let id = model.activeProposalID, let match = coordinator.pendingProposals.first(where: { $0.id == id }) {
            return match
        }
        return coordinator.proposals(for: model.documentID).first
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(L("审阅 AI 修改提案", "Review AI Proposal"), systemImage: "doc.badge.gearshape")
                    .font(.system(size: 18, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 22).frame(height: 54)
            Line()

            if let proposal, let coordinator {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(proposal.summary).font(.system(size: 15, weight: .semibold))
                            Text(summaryText(proposal.changes))
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                        }
                        if !proposal.warnings.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(proposal.warnings, id: \.self) { warning in
                                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(StudioStyle.amber)
                                }
                            }
                            .padding(10)
                            .background(StudioStyle.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                        }

                        ForEach(Array(proposal.changes.edited.prefix(6)), id: \.id) { afterPage in
                            if let beforePage = proposal.baseProject.pages.first(where: { $0.id == afterPage.id }) {
                                slideDiffCard(title: L("修改 · ", "Edited · ") + afterPage.name,
                                              before: (proposal.baseProject, beforePage),
                                              after: (proposal.proposedProject, afterPage),
                                              proposal: proposal)
                            }
                        }
                        ForEach(Array(proposal.changes.added.prefix(6)), id: \.id) { addedPage in
                            slideDiffCard(title: L("新增 · ", "Added · ") + addedPage.name,
                                          before: nil,
                                          after: (proposal.proposedProject, addedPage),
                                          proposal: proposal)
                        }
                    }
                    .padding(22)
                }

                Line()
                HStack(spacing: 10) {
                    Button(L("放弃提案", "Discard")) {
                        coordinator.discardProposal(proposal.id)
                        dismiss()
                    }
                    .buttonStyle(StudioButtonStyle())
                    Spacer()
                    Button(L("打开为新副本", "Open as Copy")) {
                        coordinator.openProposalAsCopy(proposal.id)
                        dismiss()
                    }
                    .buttonStyle(StudioButtonStyle())
                    Button(L("应用到工程", "Apply to Show")) {
                        coordinator.applyProposal(proposal.id)
                        dismiss()
                    }
                    .buttonStyle(StudioButtonStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 22).frame(height: 55).background(StudioStyle.panel)
            } else {
                Text(L("没有待审阅的提案。", "No pending proposal to review."))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Line()
                HStack {
                    Spacer()
                    Button(L("关闭", "Close")) { dismiss() }.buttonStyle(StudioButtonStyle(primary: true))
                }
                .padding(.horizontal, 22).frame(height: 55).background(StudioStyle.panel)
            }
        }
        .studioSheetSize(width: 780, height: 640)
    }

    private func summaryText(_ c: ProjectVersionChanges) -> String {
        L("新增 \(c.added.count) 页 · 修改 \(c.edited.count) 页 · 删除 \(c.removed.count) 页 · 新增素材 \(c.addedAssets) 份",
          "\(c.added.count) added · \(c.edited.count) edited · \(c.removed.count) removed · \(c.addedAssets) new assets")
    }

    @ViewBuilder
    private func slideDiffCard(title: String,
                               before: (StageProject, StagePage)?,
                               after: (StageProject, StagePage),
                               proposal: AgentProposal) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold))
            HStack(spacing: 12) {
                if let before {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("改前", "Before")).font(.caption).foregroundStyle(.secondary)
                        thumbnail(project: before.0, page: before.1, assets: model.assets)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("改后", "After")).font(.caption).foregroundStyle(StudioStyle.accent)
                    thumbnail(project: after.0, page: after.1, assets: proposalAssets(for: proposal))
                }
            }
        }
        .padding(12)
        .background(StudioStyle.field, in: RoundedRectangle(cornerRadius: 8))
    }

    private func proposalAssets(for proposal: AgentProposal) -> StudioAssets {
        let staging = StudioAssets(store: proposal.stagingStore)
        return staging
    }

    private func thumbnail(project: StageProject, page: StagePage, assets: StudioAssets) -> some View {
        let resolved = project.resolvedPage(page)
        var frame = model.assets.editFrame(resolved)
        frame.image = { id in assets.image(id) ?? model.assets.image(id) }
        let image = StageRenderer.image(frame, width: 640)
        return Image(nsImage: image)
            .renderingMode(.original)
            .resizable()
            .aspectRatio(3.2, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioStyle.line))
    }
}
