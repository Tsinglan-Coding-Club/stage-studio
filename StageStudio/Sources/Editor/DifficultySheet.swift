import SwiftUI

extension DifficultyDraft {
    /// 旧面板不能跨文稿、换页或覆盖期间发生的谱面编辑。整体只登记一次撤销。
    @MainActor func apply(to model: EditorStore, documentID: UUID) throws {
        guard model.documentID == documentID, model.pageID == source.id, model.page == source,
              model.activeSheet == .difficulties, model.player == nil, model.page.supportsDifficulties,
              model.page.layers.first(where: { $0.kind == .game })?.locked == false else {
            throw StudioError.invalid(L("页面已更改或游戏已锁定，请关闭后重新打开难度面板。",
                                        "The slide changed or the game is locked. Close and reopen Difficulties."))
        }
        let updated = try result()
        guard updated != source else { return }
        model.stopSimulation()
        model.updatePage(L("管理游戏难度", "Manage Game Difficulties")) {
            $0.difficultySet = updated.difficultySet
            $0.game = updated.game
        }
        if let count = active.config?.playerCount {
            if let player = model.gameSelection?.player, player >= count { model.selectGameObject(nil) }
            model.gamePlayer = min(model.gamePlayer, count - 1)
        }
    }
}

struct DifficultySheet: View {
    @ObservedObject var model: EditorStore
    @Environment(\.dismiss) private var dismiss
    @State private var documentID: UUID?
    @State private var draft: DifficultyDraft?
    @State private var name = ""
    @State private var error: String?
    @State private var confirmingDeletion = false
    @FocusState private var editingName: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "slider.horizontal.3").font(.title2).foregroundStyle(StudioStyle.accent)
                Text(L("游戏难度", "Game Difficulties")).font(.system(size: 18, weight: .semibold))
                Text(draft?.source.name ?? model.page.name).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(StudioStyle.muted)
                Spacer()
                if let draft {
                    Text(L("原启用版本", "Current version") + " · " + draft.source.difficultyName)
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(StudioStyle.muted)
                }
            }.padding(.horizontal, 22).frame(height: 60).background(StudioStyle.panel)
            Line()
            if let draft {
                HStack(spacing: 0) {
                    sidebar(draft)
                    Line(vertical: true)
                    details(draft)
                }
            } else {
                ScrollView {
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(StudioStyle.danger).padding(20)
                    }
                }.frame(maxWidth: .infinity)
            }
            Line()
            footer
        }
        .studioSheetSize(width: 886, height: 594)
        .onAppear(perform: load)
        .alert(L("删除这个难度版本？", "Delete this difficulty?"), isPresented: $confirmingDeletion) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("删除", "Delete"), role: .destructive) {
                edit(rename: false) { try $0.removeActive() }
            }
        } message: {
            if let next = draft?.replacementAfterDeletion {
                Text(L("将删除「\(draft?.active.name ?? "")」的分谱与规则，改用「\(next.name)」。完成后可撤销。",
                       "Delete the score and rules for “\(draft?.active.name ?? "")” and use “\(next.name)”. You can undo this after saving."))
            }
        }
    }

    private func load() {
        guard draft == nil else { return }
        documentID = model.documentID
        do {
            let source = model.page
            guard source.layers.first(where: { $0.kind == .game })?.locked == false else {
                throw StudioError.invalid(L("请先解锁游戏图层。", "Unlock the game layer first."))
            }
            let initial = try DifficultyDraft(page: source, duration: model.assets.musicDuration(on: source))
            draft = initial
            name = initial.active.name
        } catch { self.error = error.localizedDescription }
    }

    private var nameIssue: String? {
        guard let draft else { return nil }
        return draft.nameIssue(name, for: draft.activeID)
    }
    private func edit(rename: Bool = true, _ change: (inout DifficultyDraft) throws -> Void) {
        guard var copy = draft else { return }
        do {
            if rename { try copy.rename(name) }
            try change(&copy)
            draft = copy
            name = copy.active.name
            error = nil
        } catch { self.error = error.localizedDescription }
    }
    private func create(_ kind: DifficultyDraft.Creation) {
        edit { try $0.add(kind) }
        editingName = true
    }
    private func finish(openScore: Bool) {
        guard var copy = draft, let documentID else { return }
        do {
            try copy.rename(name)
            try copy.apply(to: model, documentID: documentID)
            if openScore {
                model.studioUI.schedule(for: model) { [weak model] in model?.openGameTool(0) }
                model.activeSheet = nil
            } else { dismiss() }
        } catch { self.error = error.localizedDescription }
    }

    private func sidebar(_ draft: DifficultyDraft) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("难度版本", "Versions")).fontWeight(.semibold)
                Text("\(draft.versions.count)").foregroundStyle(StudioStyle.muted).monospacedDigit()
                Spacer()
                GlyphButton(icon: "plus", hint: L("新建空白分谱，保留人数、入场和规则", "New blank score with the same players, entries and rules")) {
                    create(.blank)
                }.disabled(nameIssue != nil || draft.active.config == nil)
                GlyphButton(icon: "doc.on.doc", hint: L("复制所选版本", "Duplicate selected version")) {
                    create(.duplicate)
                }.disabled(nameIssue != nil || draft.active.config == nil)
                GlyphButton(icon: "trash", hint: L("删除所选版本", "Delete selected version")) {
                    confirmingDeletion = true
                }.disabled(draft.replacementAfterDeletion == nil)
            }.padding(.horizontal, 14).frame(height: 46)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(draft.versions) { item in
                            versionRow(item, selected: item.id == draft.activeID).id(item.id)
                        }
                    }.padding(.horizontal, 10).padding(.bottom, 12)
                }
                .onChange(of: draft.activeID, initial: true) { _, id in reader.scrollTo(id, anchor: .center) }
            }
            Line()
            Text(L("选中版本，点“完成”后用于试玩和演出。",
                   "Select a version and click Done to use it for playtests and shows."))
                .font(.system(size: 12)).foregroundStyle(StudioStyle.muted)
                .fixedSize(horizontal: false, vertical: true).padding(14)
        }.frame(width: 258).background(StudioStyle.panel)
    }

    private func versionRow(_ item: DifficultyDraft.Entry, selected: Bool) -> some View {
        let title = selected ? name : item.name
        return Button {
            guard !selected else { return }
            edit { try $0.select(item.id) }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? StudioStyle.accent : StudioStyle.faint)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title.isEmpty ? L("未命名", "Untitled") : title)
                        .font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    if let c = item.config {
                        Text(L("\(c.playerCount) 人", c.playerCount == 1 ? "1 player" : "\(c.playerCount) players") +
                             "  ·  ±" + String(format: "%g ms", c.windowMS))
                            .font(.caption).foregroundStyle(StudioStyle.muted)
                    }
                }
                Spacer(minLength: 0)
                if !item.warnings.isEmpty {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(StudioStyle.amber)
                        .accessibilityLabel(L("需要检查", "Needs attention"))
                }
            }
            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .background(selected ? StudioStyle.accent.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).studioRowHover()
            .help(([title] + item.warnings).joined(separator: "\n"))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func details(_ draft: DifficultyDraft) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Text(L("难度名称", "Version name")).fontWeight(.medium)
                    TextField(L("输入版本名称", "Enter a version name"), text: $name)
                        .textFieldStyle(.roundedBorder).focused($editingName)
                        .onChange(of: name) { _, _ in error = nil }
                        .onSubmit { edit { _ in } }
                        .accessibilityLabel(L("难度名称", "Version name"))
                }
                if let c = draft.active.config {
                    metrics(c)
                    DifficultyRhythmPreview(config: c)
                    Line()
                    VStack(alignment: .leading, spacing: 9) {
                        Text(L("从此版本新建", "Create from This Version")).fontWeight(.semibold)
                        if !c.difficultyTiedLoops.isEmpty {
                            Text(L("有延音线跨越循环边界的分谱将保留原节奏，只调整规则。",
                                   "Parts with ties across a loop keep their rhythm. Only their rules change."))
                                .foregroundStyle(StudioStyle.amber).font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        creationButton(.beginner, icon: "leaf",
                            detail: L("每拍只取首个起音，移至整拍。容差至少 ±140 ms，不限错误次数和正确率。",
                                      "Move the first onset in each beat to the beat. Allow at least ±140 ms with no mistake or accuracy limit."))
                        creationButton(.challenge, icon: "bolt",
                            detail: L("平分无延音线的长音。容差至多 ±75 ms，错误上限至多 8 拍，正确率至少 85%。",
                                      "Split untied notes of a beat or longer. Set the window to ±75 ms or less, the mistake limit to 8 or less and minimum accuracy to at least 85%."))
                    }.disabled(nameIssue != nil)
                }
                ForEach(Array(draft.active.warnings.enumerated()), id: \.offset) { _, message in
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(StudioStyle.amber).fixedSize(horizontal: false, vertical: true)
                }
                Text(L("分谱、旋律、人数、入场和规则独立保存。各版本共用伴奏、首拍、速度图、定位点、排练选区、观众提示和舞台设计。",
                       "Parts, melody, players, entries and rules are saved separately. Versions share the backing track, first beat, tempo map, markers, rehearsal range, audience cues and stage design."))
                    .font(.system(size: 12)).foregroundStyle(StudioStyle.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
    }

    private func metrics(_ c: RhythmConfig) -> some View {
        HStack(spacing: 12) {
            metric(L("正式段", "Round"), c.bars == 0 ? L("整曲", "Full track") :
                L("\(c.bars) 小节", c.bars == 1 ? "1 bar" : "\(c.bars) bars"))
            metric(L("判定窗口", "Hit window"), String(format: "±%g ms", c.windowMS))
            metric(L("错误上限", "Mistake limit"), c.maxMistakes == 0 ? L("不限", "None") : "\(c.maxMistakes)")
            metric(L("最低正确率", "Min. accuracy"), String(format: "%g%%", c.minimumAccuracy * 100))
        }.padding(13).background(StudioStyle.panel, in: RoundedRectangle(cornerRadius: 8))
    }
    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.caption).foregroundStyle(StudioStyle.muted)
            Text(value).font(.system(size: 15, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity, alignment: .leading).help(label + " · " + value)
    }
    private func creationButton(_ kind: DifficultyDraft.Creation, icon: String, detail: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Button { create(kind) } label: {
                Label(kind.title, systemImage: icon).frame(width: 94)
            }.buttonStyle(StudioButtonStyle(compact: true)).help(detail)
            Text(detail).font(.system(size: 12)).foregroundStyle(StudioStyle.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let draft {
                if let reason = nameIssue ?? error {
                    Text(reason).lineLimit(2).foregroundStyle(StudioStyle.danger).help(reason)
                } else if draft.active.warnings.isEmpty {
                    Text(L("完成后可按 ⌘Z 一次撤销。", "Press ⌘Z to undo all changes after saving."))
                        .foregroundStyle(StudioStyle.muted)
                } else {
                    Text(L("请在演出前修正所选版本。", "Review this version before presenting."))
                        .foregroundStyle(StudioStyle.amber)
                }
            }
            Spacer(minLength: 4)
            Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(StudioButtonStyle())
            if let draft {
                Button(L("完成并编辑分谱…", "Save & Edit Score…")) { finish(openScore: true) }
                    .buttonStyle(StudioButtonStyle()).disabled(nameIssue != nil || draft.active.config == nil)
                Button(L("完成", "Done")) { finish(openScore: false) }
                    .buttonStyle(StudioButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(nameIssue != nil || draft.active.config == nil)
            }
        }.padding(.horizontal, 20).frame(height: 58).background(StudioStyle.panel)
    }
}

/// 各行从玩家实际加入时起，预览最多四小节。休止和延音线后半段不画成拍掌目标。
private struct DifficultyRhythmPreview: View {
    let config: RhythmConfig
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("入场后的拍掌起音", "Claps after Entry")).fontWeight(.semibold)
                Spacer()
                Text("\(config.beatsPerBar)/4  ·  " + L("最多 4 小节", "Up to 4 bars"))
                    .font(.caption).foregroundStyle(StudioStyle.muted)
            }
            ForEach(0..<config.playerCount, id: \.self) { player in
                row(player)
            }
        }
    }

    private func row(_ index: Int) -> some View {
        let player = (try? config.resolvedPlayer(at: index)) ?? RhythmPlayerConfig()
        let join = config.simultaneousStart ? 1 : player.joinBar
        let count = config.bars == 0 ? 4 : min(4, max(0, config.bars - join + 1))
        let bars = (try? player.expandedPhrase(bars: count, beatsPerBar: config.beatsPerBar)) ?? []
        let letter = ["A", "B", "C"][index]
        let color = [StudioStyle.danger, StudioStyle.accent, StudioStyle.teal][index]
        let entry = L("第 \(join) 小节", "Bar \(join)")
        var beat = 0.0, tied = false
        var attacks = [Double]()
        for bar in bars {
            for note in bar {
                if !note.isRest && !tied { attacks.append(beat) }
                tied = note.tieToNext
                beat += note.beats
            }
        }
        let onsets = attacks
        let beats = max(1, count) * config.beatsPerBar
        return HStack(spacing: 9) {
            Text(letter).fontWeight(.semibold).foregroundStyle(color)
            Text(entry).font(.caption).foregroundStyle(StudioStyle.muted).frame(width: 74, alignment: .leading)
            Canvas { context, size in
                let step = size.width / CGFloat(beats)
                for i in 0..<beats {
                    let boundary = i % config.beatsPerBar == 0
                    let marker = CGRect(x: CGFloat(i) * step, y: 0, width: 1, height: size.height)
                    context.fill(Path(marker), with: .color(boundary ? StudioStyle.faint : StudioStyle.line))
                }
                for onset in onsets {
                    let mark = CGRect(x: CGFloat(onset) * step, y: 4, width: max(1.5, min(4, step / 4)), height: size.height - 8)
                    context.fill(Path(roundedRect: mark, cornerRadius: 1), with: .color(color))
                }
            }.frame(height: 21).background(StudioStyle.field, in: RoundedRectangle(cornerRadius: 3))
            Text("\(onsets.count)").font(.caption.monospacedDigit()).frame(width: 29, alignment: .trailing)
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel(letter + " · " + entry + " · " + L("\(onsets.count) 个起音", "\(onsets.count) claps"))
    }
}
