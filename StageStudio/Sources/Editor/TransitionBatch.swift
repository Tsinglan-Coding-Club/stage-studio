import SwiftUI
import AppKit

/// 只复制生效的转场属性。无方向的效果不重写目标页休眠的方向，直接切换不重写时长。
struct SlideTransitionStyle: Equatable {
    let kind: TransitionKind
    let seconds: Double
    let direction: TransitionDirection
    let easing: TransitionEasing
    init(_ page: StagePage) {
        kind = page.transition
        seconds = kind == .cut ? 0 : page.transitionDuration
        direction = kind.supportsDirection ? page.transitionDirection ?? .left : .left
        easing = kind == .cut ? .linear : page.transitionEasing ?? .linear
    }
    func apply(to page: inout StagePage) {
        page.transition = kind
        guard kind != .cut else { return }
        page.transitionDuration = seconds
        page.transitionEasing = easing == .linear ? nil : easing
        if kind.supportsDirection { page.transitionDirection = direction == .left ? nil : direction }
    }
    var summary: String {
        guard kind != .cut else { return kind.title }
        let duration = String(format: "%.2f", seconds) + L(" 秒", " s")
        return [kind.title, kind.supportsDirection ? direction.title : nil, duration, easing.title]
            .compactMap { $0 }.joined(separator: "  ·  ")
    }
}

struct TransitionBatchPlan {
    enum Scope: CaseIterable {
        case selection, scene, act, show
        var title: String {
            switch self {
            case .selection: return L("自选页面", "Selection")
            case .scene: return L("本场景", "Scene")
            case .act: return L("本幕", "Act")
            case .show: return L("全剧", "Entire Show")
            }
        }
    }
    struct Row: Identifiable {
        let id: UUID
        let number: Int
        let name: String
        let act: UUID
        let scene: UUID
        let location: String
        let style: SlideTransitionStyle
    }
    let document: UUID
    let sourceID: UUID
    let sourceStyle: SlideTransitionStyle
    let rows: [Row]
    let sourceName: String
    let sourceIndex: Int
    private let actID: UUID?
    private let sceneID: UUID?
    let initialIDs: Set<UUID>
    init(model: EditorStore) {
        document = model.documentID
        sourceID = model.pageID
        sourceName = model.page.name
        sourceIndex = model.pageIndex
        sourceStyle = SlideTransitionStyle(model.page)
        actID = model.actScene?.0.id
        sceneID = model.actScene?.1.id
        var items = [Row]()
        for act in model.project.acts {
            for scene in act.scenes {
                for slide in scene.pages {
                    items.append(Row(id: slide.id, number: items.count + 1, name: slide.name,
                                     act: act.id, scene: scene.id, location: act.name + "  /  " + scene.name,
                                     style: SlideTransitionStyle(slide)))
                }
            }
        }
        rows = items
        initialIDs = model.studioUI.selectedSlides.intersection(items.map(\.id)).subtracting([model.pageID])
    }
    func targets(_ scope: Scope) -> Set<UUID> {
        if scope == .selection { return initialIDs }
        return Set(rows.lazy.filter { row in
            row.id != sourceID && (scope == .show || (scope == .scene ? row.scene == sceneID : row.act == actID))
        }.map(\.id))
    }
    var startingScope: Scope {
        if !initialIDs.isEmpty { return .selection }
        if !targets(.scene).isEmpty { return .scene }
        return targets(.act).isEmpty ? .show : .act
    }
    func changes(in selected: Set<UUID>, preserving: Bool) -> Set<UUID> {
        Set(rows.lazy.filter { $0.id != sourceID && selected.contains($0.id) && $0.style != sourceStyle
            && (!preserving || $0.style.kind == .cut) }.map(\.id))
    }
    /// 面板关闭或文稿切换后，过期回调不能套用到另一份文档。同一批次只登记一次撤销。
    @discardableResult func apply(to model: EditorStore, ids: Set<UUID>, preserving: Bool) -> Int {
        guard model.documentID == document, model.pageID == sourceID, model.canStructure,
              model.activeSheet == .transitionBatch, !model.editingGame,
              SlideTransitionStyle(model.page) == sourceStyle else { return 0 }
        let requested = changes(in: ids, preserving: preserving)
        guard !requested.isEmpty else { return 0 }
        let live = model.project.pages
        guard live.count == rows.count,
              zip(live, rows).allSatisfy({ $0.id == $1.id && SlideTransitionStyle($0) == $1.style }) else { return 0 }
        model.editDocument(L("批量应用转场", "Apply Transitions")) { show in
            for ai in show.acts.indices {
                for si in show.acts[ai].scenes.indices {
                    for pi in show.acts[ai].scenes[si].pages.indices {
                        guard requested.contains(show.acts[ai].scenes[si].pages[pi].id) else { continue }
                        sourceStyle.apply(to: &show.acts[ai].scenes[si].pages[pi])
                    }
                }
            }
        }
        let count = requested.count
        model.showInfo(L("已更新 \(count) 页转场，按 ⌘Z 可全部撤销",
                         "Transitions updated on \(count) \(count == 1 ? "slide" : "slides"). Press ⌘Z to undo."))
        return count
    }
}

struct TransitionBatchSheet: View {
    @ObservedObject var model: EditorStore
    @Environment(\.dismiss) private var dismiss
    @State private var plan: TransitionBatchPlan
    @State private var scope: TransitionBatchPlan.Scope
    @State private var chosen: Set<UUID>
    @State private var preserveExisting = false
    @State private var stale = false

    init(model: EditorStore) {
        self.model = model
        let request = TransitionBatchPlan(model: model)
        let mode = request.startingScope
        _plan = State(initialValue: request)
        _scope = State(initialValue: mode)
        _chosen = State(initialValue: request.targets(mode))
    }

    private func binding(_ row: TransitionBatchPlan.Row) -> Binding<Bool> {
        Binding(get: { chosen.contains(row.id) }, set: { add in
            if add { chosen.insert(row.id) } else { chosen.remove(row.id) }
            scope = .selection
        })
    }
    private func row(_ item: TransitionBatchPlan.Row, changing: Bool) -> some View {
        let source = item.id == plan.sourceID
        let keep = preserveExisting && item.style.kind != .cut
        return HStack(spacing: 10) {
            Toggle(isOn: binding(item)) {
                HStack(spacing: 10) {
                    Text(String(format: "%02d", item.number)).monospacedDigit().foregroundStyle(StudioStyle.muted)
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.toggleStyle(.checkbox).disabled(source || keep)
            Text(item.style.kind.title).foregroundStyle(StudioStyle.muted)
            Image(systemName: "arrow.right").foregroundStyle(StudioStyle.faint).opacity(changing ? 1 : 0)
            Group {
                if source { Text(L("样式来源", "Source")).fontWeight(.medium) }
                else if changing { Text(plan.sourceStyle.kind.title).fontWeight(.medium) }
                else if keep && chosen.contains(item.id) { Text(L("保留原效果", "Preserved")) }
                else { Text(L("不变", "Unchanged")) }
            }.foregroundStyle(changing || source ? StudioStyle.accent : StudioStyle.muted)
                .frame(width: 104, alignment: .leading)
        }.font(.system(size: 13)).lineLimit(1).padding(.horizontal, 14).frame(height: 33)
            .background(source ? StudioStyle.accent.opacity(0.06) : .clear)
            .help(item.location + "  /  " + item.name + "\n" + item.style.summary)
    }
    var body: some View {
        let changed = plan.changes(in: chosen, preserving: preserveExisting)
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                if let img = TransitionSwatches.images[plan.sourceStyle.kind] {
                    Image(nsImage: img).resizable().scaledToFit().frame(width: 122)
                        .clipShape(RoundedRectangle(cornerRadius: 5)).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("将第 \(plan.sourceIndex + 1) 页的转场应用到…", "Apply the Transition from Slide \(plan.sourceIndex + 1)"))
                        .font(.system(size: 17, weight: .semibold))
                    Text(plan.sourceStyle.summary).foregroundStyle(StudioStyle.muted)
                }.lineLimit(1)
                Spacer()
            }.padding(.horizontal, 22).frame(height: 78).background(StudioStyle.panel)
            Line()
            HStack(spacing: 13) {
                Picker(L("范围", "Scope"), selection: Binding(get: { scope }, set: { new in
                    scope = new
                    chosen = plan.targets(new)
                })) {
                    ForEach(TransitionBatchPlan.Scope.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 344)
                Spacer()
                Toggle(L("保留已有转场", "Keep existing effects"), isOn: $preserveExisting)
                    .toggleStyle(.checkbox).disabled(plan.sourceStyle.kind == .cut)
                    .help(L("只更改目前直接切换的页。", "Update only slides that use Cut."))
            }.padding(.horizontal, 22).frame(height: 52)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(plan.rows) { item in
                        row(item, changing: changed.contains(item.id))
                        Line()
                    }
                }
            }.background(StudioStyle.surface)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(StudioStyle.line))
                .clipShape(RoundedRectangle(cornerRadius: 6)).padding(.horizontal, 22)
            HStack {
                if stale {
                    Text(L("页面已变更，请关闭后重新选择。", "Slides have changed. Close this panel and check the selection again."))
                        .foregroundStyle(StudioStyle.danger)
                } else if changed.isEmpty {
                    Text(L("所选页面没有需要更改的转场。", "No transition changes in this selection.")).foregroundStyle(StudioStyle.muted)
                } else {
                    Text(L("仅修改转场，可一次撤销。", "Only transitions will change. Undo the entire batch with ⌘Z."))
                        .foregroundStyle(StudioStyle.muted)
                }
                Spacer()
            }.font(.system(size: 12)).padding(.horizontal, 22).frame(height: 39)
            Line()
            HStack {
                Spacer()
                Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(StudioButtonStyle())
                Button(L("应用到 \(changed.count) 页", "Apply to \(changed.count) \(changed.count == 1 ? "Slide" : "Slides")")) {
                    if plan.apply(to: model, ids: chosen, preserving: preserveExisting) > 0 { dismiss() }
                    else { stale = true }
                }.buttonStyle(StudioButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(changed.isEmpty || stale)
            }.padding(.horizontal, 22).frame(height: 58).background(StudioStyle.panel)
        }.studioSheetSize(width: 688, height: 544)
    }
}
