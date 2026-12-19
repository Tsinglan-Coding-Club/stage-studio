import AppKit
import SwiftUI

extension TransitionKind {
    var title: String {
        switch self {
        case .cut: return L("直接切换", "Cut")
        case .dissolve: return L("交叉溶解", "Dissolve")
        case .dip: return L("淡入黑场", "Dip to Black")
        case .push: return L("推移", "Push")
        case .wipe: return L("擦除", "Wipe")
        case .cover: return L("覆盖", "Cover")
        case .reveal: return L("揭开", "Reveal")
        case .split: return L("两侧合拢", "Split In")
        case .curtain: return L("开幕", "Curtain")
        case .iris: return L("圆形展开", "Iris")
        case .zoom: return L("缩放淡入", "Zoom")
        case .blinds: return L("百叶窗", "Blinds")
        case .magicMove: return L("神奇移动", "Magic Move")
        }
    }
    var supportsDirection: Bool {
        switch self {
        case .push, .wipe, .cover, .reveal, .blinds: return true
        default: return false
        }
    }
    fileprivate var hint: String {
        switch self {
        case .cut: return L("立即显示本页。", "Switch to this slide instantly.")
        case .dissolve: return L("前页渐隐，本页同步渐显。", "Crossfade from the previous slide to this one.")
        case .dip: return L("先淡至黑场，再淡入本页。", "Fade to black, then fade in this slide.")
        case .push: return L("两页同时移动，本页将前页推出。", "Move both slides together as this one pushes the last out.")
        case .wipe: return L("沿移动的边缘逐步显示本页。", "Reveal this slide behind a moving edge.")
        case .cover: return L("本页滑入，盖住静止的前页。", "Move this slide over the previous one.")
        case .reveal: return L("前页滑出，露出静止的本页。", "Move the previous slide away to reveal this one.")
        case .split: return L("从左右两侧向中央显示本页。", "Reveal this slide from both sides toward the center.")
        case .curtain: return L("前页从中央向左右拉开。", "Part the previous slide like a curtain.")
        case .iris: return L("从中央向外扩展圆形窗口。", "Open a circle from the center of this slide.")
        case .zoom: return L("本页轻微放大，同时渐显。", "Fade in this slide as it grows to full size.")
        case .blinds: return L("多条平行边缘同步擦入本页。", "Reveal this slide in parallel strips.")
        case .magicMove: return L("配对对象在两页之间移动、缩放、旋转，其余内容交叉溶解。",
                                  "Matched objects move, scale and rotate. Other content dissolves.")
        }
    }
}

extension TransitionDirection {
    var title: String {
        switch self {
        case .left: return L("向左", "Left")
        case .right: return L("向右", "Right")
        case .up: return L("向上", "Up")
        case .down: return L("向下", "Down")
        }
    }
}

extension TransitionEasing {
    var title: String {
        switch self {
        case .linear: return L("线性", "Linear")
        case .easeIn: return L("缓入", "Ease In")
        case .easeOut: return L("缓出", "Ease Out")
        case .easeInOut: return L("缓入缓出", "Ease In & Out")
        }
    }
}

/// 用同一对几何风景示意每个效果。即使两张文稿的底色相同，也能分辨移动的画面。
enum TransitionSwatches {
    static let images: [TransitionKind: NSImage] = {
        let frames = TransitionPreviewFrames(previous: landscape(warm: false), current: landscape(warm: true))
        return Dictionary(uniqueKeysWithValues: TransitionKind.allCases.map { kind in
            let settings = SlideTransitionStyle(StagePage(transition: kind))
            if kind == .magicMove {
                let move = TransitionPreviewFrames(previousFrame: sky(warm: false), currentFrame: sky(warm: true), width: 224)
                return (kind, StageRenderer.image(move.frame(settings, progress: 0.5), width: 224))
            }
            let progress: Double
            switch kind {
            case .dip: progress = 0.24
            case .iris: progress = 0.34
            case .zoom: progress = 0.7
            default: progress = 0.5
            }
            return (kind, StageRenderer.image(frames.frame(settings, progress: progress), width: 224))
        })
    }()
    /// 将太阳作为独立对象交给正式的神奇移动渲染器，中间帧始终只有一个太阳。
    private static func sky(warm: Bool) -> RenderFrame {
        let art = landscape(warm: warm, sun: false)
        let disc = NSImage(size: CGSize(width: 96, height: 96), flipped: true) { rect in
            StageRenderer.color(warm ? "#FFF3CA" : "#DDF4FF").setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        let background = StageLayer(kind: .image, name: "", assetID: UUID(), transform: .full)
        let sun = StageLayer(kind: .image, name: "Sun", assetID: UUID(),
                             transform: StageTransform(x: warm ? 1770 : 740, y: 235, width: 320, height: 320))
        return RenderFrame(page: StagePage(layers: [background, sun]), image: { $0 == sun.assetID ? disc : art })
    }
    private static func landscape(warm: Bool, sun: Bool = true) -> NSImage {
        let sky = warm ? "#F5AE72" : "#669BE6"
        let layer = StageLayer(kind: .game, name: "", transform: .full)
        let page = StagePage(background: sky, layers: [layer])
        return StageRenderer.image(RenderFrame(page: page, drawGame: { c in
            if sun {
                c.setFillColor(StageRenderer.color(warm ? "#FFF3CA" : "#DDF4FF").cgColor)
                c.fillEllipse(in: CGRect(x: warm ? 1610 : 580, y: 98, width: 320, height: 320))
            }
            func ridge(_ color: String, _ points: [CGPoint]) {
                c.setFillColor(StageRenderer.color(color).cgColor)
                c.beginPath()
                c.move(to: CGPoint(x: 0, y: 800))
                c.addLines(between: points)
                c.addLine(to: CGPoint(x: 2560, y: 800))
                c.closePath()
                c.fillPath()
            }
            if warm { c.translateBy(x: 2560, y: 0); c.scaleBy(x: -1, y: 1) }
            ridge(warm ? "#D57047" : "#336ABE", [.init(x: 0, y: 560), .init(x: 550, y: 370),
                .init(x: 1050, y: 570), .init(x: 1730, y: 160), .init(x: 2560, y: 580)])
            ridge(warm ? "#893D3C" : "#193B79", [.init(x: 0, y: 460), .init(x: 730, y: 660),
                .init(x: 1230, y: 400), .init(x: 1870, y: 650), .init(x: 2560, y: 310)])
        }), width: 224)
    }
}

private struct TransitionSwatch: View {
    let kind: TransitionKind
    var body: some View {
        if let image = TransitionSwatches.images[kind] {
            Image(nsImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 4))
                .accessibilityHidden(true)
        }
    }
}

/// 预览、检查器和放映使用同一套配对规则。列出实际对象，方便检查误配和重名。
struct TransitionMatchReport {
    struct Row: Identifiable {
        let id: UUID
        let source: String
        let target: String
        let reason: String
    }
    let summary: String
    let rows: [Row]
    let warnings: [String]

    init(_ model: EditorStore) {
        guard model.pageIndex > 0 else {
            summary = L("首张没有前页", "No previous slide")
            rows = []
            warnings = []
            return
        }
        let before = model.project.resolvedPage(model.project.pages[model.pageIndex - 1])
        let after = model.project.resolvedPage(model.page)
        let plan = MagicMovePlan(from: before, to: after)
        let left = Dictionary(before.layers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let right = Dictionary(after.layers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        rows = plan.pairs.compactMap { pair in
            guard let a = left[pair.source], let b = right[pair.destination] else { return nil }
            let reason: String
            switch pair.basis {
            case .key: reason = a.magicKey ?? ""
            case .origin: reason = L("同一对象", "Same object")
            case .name: reason = L("同名", "Layer name")
            case .asset: reason = L("同一素材", "Same asset")
            case .text: reason = L("相同文字", "Same text")
            }
            return Row(id: pair.source, source: a.name.isEmpty ? a.kind.title : a.name,
                       target: b.name.isEmpty ? b.kind.title : b.name, reason: reason)
        }
        let count = rows.count
        if count == 0 {
            summary = L("无配对对象，将交叉溶解", "No matches · Dissolve")
        } else {
            summary = L("已配对 \(count) 个对象", count == 1 ? "1 matched object" : "\(count) matched objects")
        }
        var issues = [String]()
        if !plan.duplicateKeys.isEmpty {
            issues.append(L("配对名重复", "Duplicate match names") + " · " + plan.duplicateKeys.joined(separator: ", "))
        }
        if !plan.unmatchedKeys.isEmpty {
            issues.append(L("仅一页有此配对名", "Match names on one slide only") + " · " + plan.unmatchedKeys.joined(separator: ", "))
        }
        warnings = issues
    }
}

private struct MagicMoveDetails: View {
    let report: TransitionMatchReport
    let compact: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if compact || report.rows.isEmpty {
                Label(report.summary, systemImage: "link").fontWeight(.medium)
            } else {
                DisclosureGroup(report.summary) {
                    VStack(spacing: 6) {
                        ForEach(report.rows) { row in
                            HStack(spacing: 6) {
                                Text(row.source).frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "arrow.right").foregroundStyle(StudioStyle.faint)
                                Text(row.target).frame(maxWidth: .infinity, alignment: .leading)
                                Text(row.reason).foregroundStyle(StudioStyle.muted).frame(width: 102, alignment: .trailing)
                            }.lineLimit(1).help([row.source, row.target, row.reason].joined(separator: " · "))
                        }
                    }.padding(.top, 4)
                }
            }
            ForEach(report.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).lineLimit(2).help(warning)
            }
            if !compact || report.rows.isEmpty || !report.warnings.isEmpty {
                Text(L("复制页面后移动对象，或在两页的对象检查器中填写相同且唯一的配对名。",
                       "Duplicate a slide and move its objects, or give each pair the same unique match name in the inspector."))
                    .studioText()
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 绑定保留创建时的页面和文档标识，避免已关闭面板的延迟提交改到另一页。
struct TransitionEdit {
    let model: EditorStore
    private let pageID: UUID
    private let documentID: UUID
    init(_ model: EditorStore) {
        self.model = model
        pageID = model.pageID
        documentID = model.documentID
    }
    private var valid: Bool { model.pageID == pageID && model.documentID == documentID && model.player == nil }
    func select(_ kind: TransitionKind) {
        guard valid, kind != model.page.transition else { return }
        model.updatePage(L("更改转场", "Change Transition")) { $0.transition = kind }
    }
    var duration: Binding<Double> {
        Binding(get: { model.page.transitionDuration }, set: { value in
            guard valid, value.isFinite else { return }
            model.updatePage(L("调整转场时长", "Change Transition Duration"), key: "transitionDuration") {
                $0.transitionDuration = min(60, max(0, value))
            }
        })
    }
    var direction: Binding<TransitionDirection> {
        Binding(get: { model.page.transitionDirection ?? .left }, set: { value in
            guard valid, model.page.transition.supportsDirection, value != (model.page.transitionDirection ?? .left) else { return }
            model.updatePage(L("调整转场方向", "Change Transition Direction")) { $0.transitionDirection = value == .left ? nil : value }
        })
    }
    var easing: Binding<TransitionEasing> {
        Binding(get: { model.page.transitionEasing ?? .linear }, set: { value in
            guard valid, model.page.transition != .cut, value != (model.page.transitionEasing ?? .linear) else { return }
            model.updatePage(L("调整转场曲线", "Change Transition Easing")) { $0.transitionEasing = value == .linear ? nil : value }
        })
    }
}

private struct TransitionControls: View {
    @ObservedObject var model: EditorStore
    let compact: Bool
    private var edit: TransitionEdit { TransitionEdit(model) }
    private var kind: TransitionKind { model.page.transition }
    private var duration: some View {
        HStack(spacing: 4) {
            NumericBox(label: L("时长", "Duration"), value: edit.duration, range: 0...60, suffix: L("秒", "s"))
            Stepper(L("调整时长", "Adjust Duration"), value: edit.duration, in: 0...60, step: 0.1).labelsHidden()
        }
    }
    private var direction: some View {
        Picker(L("方向", "Direction"), selection: edit.direction) {
            ForEach(TransitionDirection.allCases, id: \.self) { item in
                Image(systemName: "arrow." + item.rawValue).accessibilityLabel(item.title).help(item.title).tag(item)
            }
        }.labelsHidden().pickerStyle(.segmented).frame(width: 135)
    }
    private var easing: some View {
        Picker(L("曲线", "Easing"), selection: edit.easing) {
            ForEach(TransitionEasing.allCases, id: \.self) { item in Text(item.title).tag(item) }
        }.labelsHidden().frame(width: 132)
    }
    var body: some View {
        if compact {
            if kind != .cut {
                duration
                if kind.supportsDirection { PropertyRow(L("方向", "Direction")) { direction } }
                PropertyRow(L("曲线", "Easing")) { easing }
                if edit.duration.wrappedValue == 0 { Text(L("时长为零，将直接切换。", "Zero duration gives an instant cut.")).studioText() }
                if kind == .magicMove { MagicMoveDetails(report: TransitionMatchReport(model), compact: true) }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(kind.title).font(.system(size: 15, weight: .semibold))
                    Spacer()
                    if kind != .cut { duration.frame(width: 160) }
                }.frame(height: 28)
                Text(kind.hint).studioText()
                if kind != .cut {
                    HStack(spacing: 10) {
                        if kind.supportsDirection {
                            Text(L("方向", "Direction"))
                            direction
                        }
                        Spacer(minLength: 4)
                        Text(L("曲线", "Easing"))
                        easing
                    }.foregroundStyle(StudioStyle.muted)
                    if edit.duration.wrappedValue == 0 { Text(L("时长为零，将直接切换。", "Zero duration gives an instant cut.")).studioText() }
                    if kind == .magicMove { MagicMoveDetails(report: TransitionMatchReport(model), compact: false) }
                }
            }
        }
    }
}

struct TransitionInspector: View {
    @ObservedObject var model: EditorStore
    var body: some View {
        InspectorBlock(L("进入本页", "Slide Transition")) {
            Button { model.requestTransitionGallery() } label: {
                HStack(spacing: 10) {
                    TransitionSwatch(kind: model.page.transition).frame(width: 80)
                    Text(model.page.transition.title).fontWeight(.medium)
                    Spacer(minLength: 2)
                    Image(systemName: "square.grid.2x2").foregroundStyle(StudioStyle.muted)
                }.padding(8).background(StudioStyle.field, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle()).studioRowHover()
            }.buttonStyle(.plain).studioPointer(.pointingHand)
                .help(L("选择并预览转场", "Choose and Preview a Transition"))
            TransitionControls(model: model, compact: true)
            HStack {
                Button { model.requestTransitionGallery() } label: {
                    Label(L("预览", "Preview"), systemImage: "play.fill")
                }.buttonStyle(StudioButtonStyle(compact: true))
                Spacer(minLength: 4)
                Button(L("应用到…", "Apply to…")) { model.requestTransitionBatch() }
                    .disabled(!model.canBatchTransitions).buttonStyle(.link)
            }
        }
    }
}

struct TransitionGallery: View {
    @ObservedObject var model: EditorStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var preview = TransitionHover()
    @State private var repeatPreview = 0
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
    private var header: some View {
        HStack(spacing: 7) {
            Text(L("转场库", "Transitions")).font(.system(size: 18, weight: .semibold)).fixedSize()
            Spacer(minLength: 20)
            let index = model.pageIndex
            if index > 0 {
                Text(model.project.pages[index - 1].name).foregroundStyle(StudioStyle.muted)
            } else {
                Text(L("模拟黑场", "Simulated Black")).foregroundStyle(StudioStyle.muted)
            }
            Image(systemName: "arrow.right").foregroundStyle(StudioStyle.faint)
            Text(model.page.name).fontWeight(.semibold)
        }.font(.system(size: 13)).lineLimit(1).padding(.horizontal, 20).frame(height: 52)
    }
    private func tile(_ kind: TransitionKind) -> some View {
        let selected = model.page.transition == kind
        let shape = RoundedRectangle(cornerRadius: 6)
        return Button {
            preview.clear()
            if selected { repeatPreview += 1 }
            else { TransitionEdit(model).select(kind) }
        } label: {
            Group {
                if kind == .magicMove {
                    HStack(spacing: 12) {
                        TransitionSwatch(kind: kind).frame(width: 118)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(kind.title).fontWeight(.semibold)
                            Text(TransitionMatchReport(model).summary).studioText()
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "link").padding(.trailing, 8).accessibilityHidden(true)
                    }.padding(3)
                } else {
                    VStack(spacing: 4) {
                        TransitionSwatch(kind: kind)
                        Text(kind.title).lineLimit(1).fontWeight(selected ? .semibold : .regular)
                    }
                }
            }.foregroundStyle(selected ? StudioStyle.accent : StudioStyle.white)
                .padding(5).background(selected ? StudioStyle.accent.opacity(0.08) : StudioStyle.field, in: shape)
                .overlay(shape.strokeBorder(selected ? StudioStyle.accent : preview.active == kind ? StudioStyle.accent.opacity(0.5) : Color.clear,
                                            style: StrokeStyle(lineWidth: 1.5, dash: selected ? [] : [4, 3])))
                .contentShape(shape).studioRowHover()
        }.buttonStyle(.plain).studioPointer(.pointingHand).help(kind.hint)
            .onHover { over in
                preview.track(kind, inside: over, selected: model.page.transition, reduceMotion: reduceMotion)
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
    var body: some View {
        VStack(spacing: 0) {
            header
            Line()
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 13) {
                        TransitionPreview(model: model, settings: SlideTransitionStyle(model.page),
                                          trial: preview.style(on: model.page), repeatPreview: repeatPreview).id(model.pageID)
                        Line()
                        TransitionControls(model: model, compact: false)
                    }.padding(18)
                }.frame(width: 476)
                Line(vertical: true)
                ScrollView {
                    VStack(spacing: 8) {
                        tile(.magicMove)
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(TransitionKind.allCases.filter { $0 != .magicMove }, id: \.self) { tile($0) }
                        }
                    }.padding(16)
                }
            }
            Line()
            HStack(spacing: 12) {
                Image(systemName: "speaker.slash.fill").accessibilityLabel(L("静音", "Muted"))
                Text(model.pageIndex == 0
                     ? L("首张从黑场模拟。直接开始演出时不播放转场。", "Black is simulated. Starting a show skips the transition.")
                     : reduceMotion ? L("静音预览使用两页的静态画面。", "Muted preview uses still images of both slides.")
                     : L("悬停试看两页静态画面，单击应用。", "Hover to preview still frames. Click to apply.")).studioText()
                Spacer(minLength: 0)
                Button(L("应用到…", "Apply to…")) { model.requestTransitionBatch() }
                    .buttonStyle(StudioButtonStyle()).disabled(!model.canBatchTransitions)
                Button(L("完成", "Done")) { dismiss() }
                    .buttonStyle(StudioButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
            }.padding(.horizontal, 20).frame(height: 56)
        }.studioSheetSize(width: 900, height: 542).font(.system(size: 12)).controlSize(.small)
            .task(id: preview.candidate) {
                guard let candidate = preview.candidate else { return }
                do { try await Task.sleep(nanoseconds: 240_000_000) } catch { return }
                guard !Task.isCancelled, !reduceMotion else { return }
                preview.activate(candidate, selected: model.page.transition)
            }
            .onChange(of: reduceMotion) { _, _ in preview.clear() }
            .onExitCommand { dismiss() }
    }
}
