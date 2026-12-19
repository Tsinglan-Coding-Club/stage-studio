import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 画布视口与舞台之间只有一个等比缩放。拖放位置相对于舞台本身，不受滚动偏移影响。
struct StageViewport {
    let size: CGSize
    let zoom: Double
    let margin: CGFloat
    var fitWidth: CGFloat { max(1, min(size.width - 2 * margin, (size.height - 20) * 3.2)) }
    var width: CGFloat { fitWidth * zoom }
    var height: CGFloat { width / 3.2 }
    var contentWidth: CGFloat { max(size.width, width + 2 * margin) }
    var contentHeight: CGFloat { max(size.height, height + 20) }
    func designPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * 2560 / width, y: point.y * 800 / height)
    }
    static func zoomLevel(_ value: Double) -> Double {
        min(3, max(0.5, (value * 100).rounded() / 100))
    }
}

struct EditorWorkspace: View {
    @ObservedObject var model: EditorStore
    let layout: EditorLayout
    @State private var magnifyStart: Double?
    @State private var dropping = false
    @State private var showGuidePopover = false
    private var margin: CGFloat { layout.compact ? 18 : 24 }
    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { bar in stageBar(narrow: bar.size.width < 570) }
                .frame(height: layout.compact ? 39 : 46)
            GeometryReader { geo in
                let viewport = StageViewport(size: geo.size, zoom: model.zoom, margin: margin)
                ScrollView([.horizontal, .vertical], showsIndicators: model.zoom > 1) {
                    stage(viewport)
                        .frame(width: viewport.contentWidth, height: viewport.contentHeight)
                        .background(StudioStyle.base.contentShape(Rectangle()).onTapGesture {
                            model.finishDirectEditing()
                            model.selectLayer(nil)
                            NSApp.keyWindow?.makeFirstResponder(nil)
                        })
                }
                .defaultScrollAnchor(.center)
                .simultaneousGesture(MagnifyGesture().onChanged { gesture in
                    let start = magnifyStart ?? model.zoom
                    magnifyStart = start
                    model.zoom = StageViewport.zoomLevel(start * gesture.magnification)
                }.onEnded { _ in magnifyStart = nil })
            }
        }.background(StudioStyle.base)
    }

    private func stageBar(narrow: Bool) -> some View {
        let title = model.page.name.isEmpty ? L("未命名页面", "Untitled Slide") : model.page.name
        return HStack(spacing: layout.compact ? 6 : 9) {
            Text(String(format: "%02d", model.pageIndex + 1)).monospacedDigit().foregroundStyle(StudioStyle.muted).fixedSize()
            Button {
                model.finishDirectEditing()
                model.promptName(L("页面名称", "Slide Name"), current: model.page.name) { name in model.updatePage(L("重命名页面", "Rename Slide")) { $0.name = name } }
            } label: {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
            }.buttonStyle(.plain).studioPointer(.pointingHand).studioRowHover(radius: 3)
                .help(title + "\n" + L("重命名页面", "Rename Slide"))
            if let event = model.simulatedEvent {
                let simulation = L("模拟 · ", "Simulation · ") + (model.gameModule?.events.first { $0.id == event }?.name ?? event)
                Text(simulation).font(.caption).foregroundStyle(StudioStyle.accent).lineLimit(1).help(simulation)
            }
            Spacer(minLength: 4)
            if let game = model.page.game {
                Button { model.enterGame() } label: {
                    if narrow { Image(systemName: "slider.horizontal.3").accessibilityLabel(L("编辑游戏", "Edit Game")) }
                    else { Label(L("编辑游戏", "Edit Game"), systemImage: "slider.horizontal.3") }
                }.buttonStyle(StudioButtonStyle(compact: true)).fixedSize()
                    .disabled(model.gameModule.map { game.dataVersion > $0.version } ?? true)
                    .help(L("进入本页的游戏图层、事件与玩法编辑", "Edit game layers, events, and rules on this slide"))
                Line(vertical: true).frame(height: 16)
            }
            if !model.showNotes {
                GlyphButton(icon: "note.text", hint: L("显示页面备注", "Show slide notes"), size: 24) { model.showNotes = true }
            }
            if !model.showTimeline {
                GlyphButton(icon: "timeline.selection", hint: L("显示时间轴", "Show timeline"), size: 24) { model.showTimeline = true }
            }
            if !narrow {
                Text("32∶10").font(.system(size: 12.5)).monospacedDigit().fixedSize().foregroundStyle(StudioStyle.muted).help(L("舞台尺寸 2560 × 800", "Canvas size 2560 × 800"))
            }
            Menu {
                ForEach(StageSignalSimulation.allCases) { mode in
                    Button {
                        model.signalSimulation = mode
                    } label: {
                        if model.signalSimulation == mode {
                            Label(mode.title, systemImage: "checkmark")
                        } else {
                            Text(mode.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "view.3d")
                    if !narrow || model.signalSimulation != .standard {
                        Text(model.signalSimulation.shortTitle).lineLimit(1)
                    }
                }
                .font(.system(size: 11.5, weight: model.signalSimulation == .standard ? .medium : .semibold))
                .foregroundStyle(model.signalSimulation == .standard ? StudioStyle.muted : StudioStyle.amber)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(L("预览信号模拟（不影响实际舞台输出）", "Preview signal simulation (does not affect stage output)"))
            GlyphButton(icon: "viewfinder", hint: L("显示或隐藏舞台安全区（5%）", "Show or hide the 5% safe area"), active: model.safeArea || model.stageGuides.hasAny, size: 24) { model.safeArea.toggle() }
            GlyphButton(icon: "chevron.down", hint: L("舞台参考线与遮挡框设置", "Stage guides and edge mask"), size: 18) { showGuidePopover.toggle() }
                .popover(isPresented: $showGuidePopover, arrowEdge: .bottom) {
                    StageGuidePopover(model: model)
                }
            zoomControls
        }.font(.system(size: 13, weight: .medium))
            .padding(.horizontal, margin).frame(height: layout.compact ? 39 : 46)
    }

    private var zoomControls: some View {
        HStack(spacing: 3) {
            GlyphButton(icon: "minus", hint: L("缩小舞台", "Zoom out"), size: 23) { model.zoom = StageViewport.zoomLevel(model.zoom - 0.1) }
                .disabled(model.zoom <= 0.5)
            Menu {
                Button(L("适合窗口", "Fit to Window")) { model.zoom = 1 }
                Divider()
                ForEach([50, 75, 100, 125, 150, 200, 300], id: \.self) { value in
                    Button("\(value)%") { model.zoom = Double(value) / 100 }
                }
            } label: {
                Text(model.zoom == 1 ? L("适合窗口", "Fit") : "\(Int((model.zoom * 100).rounded()))%")
                    .font(.system(size: 12)).monospacedDigit()
            }.menuStyle(.borderlessButton).frame(width: StudioLanguage.isEnglish ? 66 : 80).tint(StudioStyle.muted)
                .help(L("相对适合窗口的缩放比例", "Zoom relative to the fitted canvas"))
                .accessibilityLabel(L("画布缩放", "Canvas zoom"))
                .accessibilityValue("\(Int((model.zoom * 100).rounded()))%")
            GlyphButton(icon: "plus", hint: L("放大舞台", "Zoom in"), size: 23) { model.zoom = StageViewport.zoomLevel(model.zoom + 0.1) }
                .disabled(model.zoom >= 3)
            if model.zoom != 1 {
                GlyphButton(icon: "arrow.up.left.and.arrow.down.right", hint: L("适合窗口", "Fit"), size: 24) { model.zoom = 1 }
            }
        }.fixedSize()
    }

    private func stage(_ viewport: StageViewport) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !model.hasVisualizerPreview)) { _ in
        let frameData = model.applyingVisualizerPreview(to: model.assets.editFrame(model.page, time: model.playhead, event: model.simulatedEvent, eventTime: model.simulationTime))
        let showSimulation = model.signalSimulation != .standard && model.inlineText == nil && model.activeCrop == nil && model.activeGestureID == nil
        StageCanvas(frameData: frameData,
                    selection: model.layerID, interactive: true, select: { model.selectLayer($0) }, edit: model.editLayer,
                    transform: { model.changePose($0, pose: $1, final: $2) }, remove: model.removeLayer, editor: model)
            .frame(width: viewport.width, height: viewport.height)
            .overlay {
                if showSimulation {
                    let rendered = StageRenderer.image(frameData, width: 1920)
                    let simulated = StageSignalSimulator.process(rendered, mode: model.signalSimulation)
                    Image(nsImage: simulated)
                        .resizable()
                        .interpolation(.medium)
                        .allowsHitTesting(false)
                        .overlay(alignment: .topTrailing) {
                            Label(model.signalSimulation.shortTitle, systemImage: "view.3d")
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .foregroundStyle(Color.black.opacity(0.9))
                                .background(StudioStyle.amber.opacity(0.9), in: Capsule())
                                .padding(8)
                        }
                        .allowsHitTesting(false)
                }
                if model.safeArea || model.stageGuides.hasAny {
                    StageGuideOverlayView(safeArea5: model.safeArea, guides: model.stageGuides)
                }
                if dropping { Rectangle().strokeBorder(StudioStyle.accent, lineWidth: 3).allowsHitTesting(false) }
                if model.player == nil && model.inlineText == nil && model.activeCrop == nil && model.activeGestureID == nil {
                    canvasFloatingPill(viewport)
                }
            }
            .shadow(color: .black.opacity(0.13), radius: 4, y: 1)
            .onDrop(of: [.fileURL], isTargeted: $dropping) { providers, location in
                StageFileDrop.accept(providers, at: viewport.designPoint(location), model: model)
            }
        }
    }

    private func floatingPillY(centerY: Double, height: Double, viewport: StageViewport) -> CGFloat? {
        let sy = viewport.height / 800
        if height * sy > viewport.height * 0.82 { return nil }
        let below = (centerY + height / 2) * sy + 34
        if below <= viewport.height - 16 { return below }
        let above = (centerY - height / 2) * sy - 42
        return above >= 18 ? above : nil
    }

    @ViewBuilder private func canvasFloatingPill(_ viewport: StageViewport) -> some View {
        if model.hasMultipleLayers, let group = model.selectionLayout,
           let y = floatingPillY(centerY: group.box.y, height: group.box.height, viewport: viewport) {
            let box = group.box
            let sx = viewport.width / 2560
            let x = min(viewport.width - 120, max(120, box.x * sx))
            HStack(spacing: 4) {
                GlyphButton(icon: "align.horizontal.left", hint: L("左对齐", "Align left"), size: 22) { model.arrangeSelectedLayers(.left) }
                GlyphButton(icon: "align.horizontal.center", hint: L("水平居中", "Center horizontally"), size: 22) { model.arrangeSelectedLayers(.horizontalCenter) }
                GlyphButton(icon: "align.horizontal.right", hint: L("右对齐", "Align right"), size: 22) { model.arrangeSelectedLayers(.right) }
                Line(vertical: true).frame(height: 14)
                GlyphButton(icon: "folder.badge.plus", hint: L("编组  ⌘G", "Group  ⌘G"), size: 22) { model.groupSelectedLayers() }
            }
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(StudioStyle.line))
            .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
            .position(x: x, y: y)
        } else if let layer = model.layer, !layer.hidden, !layer.kind.isAudio,
                  !model.hasMultipleLayers,
                  let pose = Optional(layer.pose(at: model.playhead, includeMotion: false)),
                  let y = floatingPillY(centerY: pose.y, height: pose.height, viewport: viewport) {
            let sx = viewport.width / 2560
            let x = min(viewport.width - 130, max(130, pose.x * sx))
            HStack(spacing: 4) {
                if layer.kind == .image || layer.kind == .video {
                    pillButton(L("裁切", "Crop"), "crop") { model.beginCrop(layer.id) }.disabled(layer.locked)
                    pillButton(L("全屏", "Fit"), "arrow.up.left.and.arrow.down.right") { model.changePose(layer.id, pose: .full, sizingImage: true) }.disabled(layer.locked)
                    if MotionPathSheet.canEdit(layer) {
                        pillButton(L("路径", "Path"), "point.topleft.down.curvedto.point.bottomright.up") { ProductionTool.motionPath.perform(in: model) }.disabled(layer.locked)
                    }
                } else if layer.kind == .text {
                    GlyphButton(icon: "textformat.size.smaller", hint: L("减小字号", "Smaller"), size: 22) {
                        var copy = layer; copy.fontSize = max(8, copy.fontSize - 8); model.updateLayer(copy)
                    }.disabled(layer.locked)
                    GlyphButton(icon: "textformat.size.larger", hint: L("增大字号", "Larger"), size: 22) {
                        var copy = layer; copy.fontSize = min(4096, copy.fontSize + 8); model.updateLayer(copy)
                    }.disabled(layer.locked)
                } else if layer.kind == .game {
                    pillButton(L("编辑游戏", "Edit Game"), "slider.horizontal.3") { model.enterGame() }.disabled(layer.locked)
                    pillButton(L("分谱", "Score"), "music.note.list") { model.openGameTool(0) }
                }
                Line(vertical: true).frame(height: 14)
                GlyphButton(icon: layer.locked ? "lock.fill" : "lock.open", hint: layer.locked ? L("解锁", "Unlock") : L("锁定", "Lock"), active: layer.locked, size: 22) {
                    var copy = layer; copy.locked.toggle(); model.updateLayer(copy)
                }
            }
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(StudioStyle.line))
            .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
            .position(x: x, y: y)
        }
    }
    private func pillButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 4).frame(height: 21).contentShape(Rectangle())
        }.buttonStyle(.plain).studioRowHover(radius: 4).studioPointer(.pointingHand)
    }
}

enum StageFileDrop {
    static func accept(_ providers: [NSItemProvider], at position: CGPoint, model: EditorStore) -> Bool {
        guard !providers.isEmpty else { return false }
        model.finishDirectEditing()
        let target = model.pageID, document = model.documentID
        let group = DispatchGroup()
        var files = Array<URL?>(repeating: nil, count: providers.count)
        // 提供方回调可以乱序；按拖入顺序插入，避免后一个游戏副本排到前面。
        for (index, item) in providers.enumerated() {
            group.enter()
            item.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { value, _ in
                let file = (value as? URL) ?? (value as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                DispatchQueue.main.async { files[index] = file; group.leave() }
            }
        }
        group.notify(queue: .main) { [weak model] in
            guard let model, model.documentID == document else { return }
            var gameTarget = target
            for file in files.compactMap({ $0 }) {
                let isGame = file.pathExtension.lowercased() == "stagegame"
                let before = isGame ? Set(model.project.pages.map(\.id)) : []
                model.dropFile(file, targetPage: isGame ? gameTarget : target, document: document, position: position)
                if isGame, let inserted = model.project.pages.first(where: { !before.contains($0.id) }) {
                    gameTarget = inserted.id
                }
            }
            if files.contains(where: { $0 == nil }) { model.issue = L("有文件无法读取，请从访达重新拖入。", "Some files could not be read. Drag them in again from Finder.") }
        }
        return true
    }
}

struct PageNotes: View {
    @ObservedObject var model: EditorStore
    let pageID: UUID
    @FocusState private var focused: Bool
    private var notes: Binding<String> {
        Binding(get: { model.pageID == pageID ? model.page.notes : "" }, set: { value in
            guard model.pageID == pageID, model.page.notes != value else { return }
            model.updatePage(L("编辑页面备注", "Edit Slide Notes"), key: "notes") { $0.notes = value }
        })
    }
    var body: some View {
        TextEditor(text: notes)
            .font(.system(size: 12.5)).focused($focused)
            .scrollContentBackground(.hidden)
            .foregroundStyle(focused ? StudioStyle.white : StudioStyle.muted)
            .overlay(alignment: .topLeading) {
                if notes.wrappedValue.isEmpty && !focused {
                    Text(L("添加仅操作员可见的备注", "Add notes for the operator"))
                        .font(.system(size: 12.5)).foregroundStyle(StudioStyle.faint)
                        .padding(.leading, 5).lineLimit(1).allowsHitTesting(false)
                }
            }
            .padding(.vertical, 5).padding(.horizontal, 4)
            .background(focused ? StudioStyle.surface : .clear, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(focused ? StudioStyle.accent : .clear))
            .accessibilityLabel(L("页面备注", "Slide Notes"))
            .onChange(of: focused) { _, editing in if editing { model.finishDirectEditing() } }
            .onExitCommand { focused = false }
    }
}
