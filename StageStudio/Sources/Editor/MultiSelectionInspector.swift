import SwiftUI

/// 复用格式检查器的滚动容器。数值框始终显示播放头处整组选框的中心与外接尺寸。
struct MultiSelectionInspector: View {
    @ObservedObject var model: EditorStore
    @State private var keepProportions = true
    @State private var stageAlignment = false
    @State private var distributeCenters = false

    var body: some View {
        if let layout = model.selectionLayout {
            selection(layout)
            geometry(layout)
            alignment(layout)
            stacking(layout)
        }
    }

    private func selection(_ layout: MultiLayerLayout) -> some View {
        InspectorBlock(L("已选 \(layout.ids.count) 个对象", "\(layout.ids.count) Objects Selected")) {
            if let primary = model.layer {
                HStack(spacing: 8) {
                    Text(L("主对象", "Primary")).foregroundStyle(StudioStyle.muted).fixedSize()
                    Menu {
                        ForEach(layout.layers.reversed()) { item in
                            Button {
                                model.selectLayers(layout.ids, primary: item.id)
                            } label: {
                                Label(item.name.isEmpty ? item.kind.title : item.name,
                                      systemImage: item.id == primary.id ? "checkmark" : item.kind.icon)
                            }
                        }
                    } label: {
                        Text(primary.name.isEmpty ? primary.kind.title : primary.name)
                            .lineLimit(1).truncationMode(.middle)
                    }.frame(maxWidth: .infinity)
                        .help(L("更改主对象并保留当前选区", "Choose the primary object without changing the selection"))
                    GlyphButton(icon: "scope", hint: L("只选主对象", "Select only the primary object")) {
                        model.selectLayer(primary.id)
                    }
                }
            }
            HStack(spacing: 7) {
                Button { model.duplicateSelectedLayers() } label: {
                    Label(L("制作副本", "Duplicate"), systemImage: "plus.square.on.square")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(StudioButtonStyle(compact: true))
                Button { model.removeSelectedLayers() } label: {
                    Label(L("删除", "Delete"), systemImage: "trash").frame(maxWidth: .infinity)
                }.buttonStyle(StudioButtonStyle(destructive: true, compact: true))
            }
            if layout.layers.contains(where: { $0.kind == .game }) {
                Text(L("移动和缩放会包含游戏图层。复制或删除时保留原游戏。", "The game layer moves and resizes with the selection. Copy and Delete leave it in place.")).studioText()
            }
        }
    }

    private func geometry(_ layout: MultiLayerLayout) -> some View {
        InspectorBlock(L("整组位置与尺寸", "Selection Position & Size")) {
            HStack {
                NumericBox(label: "X", value: value(\.x, in: layout))
                NumericBox(label: "Y", value: value(\.y, in: layout))
            }
            HStack {
                NumericBox(label: L("宽", "W"), value: value(\.width, in: layout), range: 1...2_100_000)
                NumericBox(label: L("高", "H"), value: value(\.height, in: layout), range: 1...2_100_000)
            }
            Toggle(L("保持宽高比", "Constrain proportions"), isOn: Binding(
                get: { keepProportions || layout.requiresProportionalScale },
                set: { keepProportions = $0 }
            )).toggleStyle(.checkbox).disabled(layout.requiresProportionalScale)
                .help(layout.requiresProportionalScale
                      ? L("保留选区内对象的旋转角度", "Preserves the angle of rotated objects")
                      : L("输入宽度或高度时同步修改另一边", "Adjust the other dimension when entering a width or height"))
            if layout.layers.contains(where: { !$0.keyframes.isEmpty }) {
                Text(L("变换会同步调整所有关键帧和运动路径。", "Transforms update all keyframes and motion paths.")).studioText()
            }
            if layout.layers.contains(where: { $0.textStyleID != nil }) {
                Text(L("缩放改变字号时，相关文字将解除全局样式关联。", "Resizing text to a new font size detaches it from its global style.")).studioText()
            }
        }
    }

    private func value(_ key: WritableKeyPath<StageTransform, Double>, in layout: MultiLayerLayout) -> Binding<Double> {
        Binding(get: { layout.box[keyPath: key] }, set: { number in
            guard let live = model.selectionLayout, live.pageID == layout.pageID, live.ids == layout.ids,
                  live.time == layout.time, number.isFinite else { return }
            var target = live.box
            if key == \.width || key == \.height {
                let width = key == \.width
                let handle = CGPoint(x: width ? 1 : 0, y: width ? 0 : 1)
                let delta = CGPoint(x: width ? number - target.width : 0, y: width ? 0 : number - target.height)
                target = live.resized(handle: handle, delta: delta, proportional: keepProportions)
                target.x = live.box.x
                target.y = live.box.y
            } else {
                target[keyPath: key] = number
            }
            model.transformSelectedLayers(live, to: target, final: true)
        })
    }

    private func alignment(_ layout: MultiLayerLayout) -> some View {
        InspectorBlock(L("对齐与分布", "Align & Distribute")) {
            Picker(L("对齐参考", "Align Relative To"), selection: $stageAlignment) {
                Text(L("选区", "Selection")).tag(false)
                Text(L("舞台", "Stage")).tag(true)
            }.labelsHidden().pickerStyle(.segmented)
                .help(L("相对舞台时，所选对象作为整体移动。", "Align to the stage to move the selection as a whole."))
            HStack(spacing: 6) {
                ForEach(MultiLayerArrangement.allCases.filter { $0.minimumCount == 2 }, id: \.self) { operation in
                    GlyphButton(icon: operation.symbol, hint: operation.title) {
                        if stageAlignment { alignGroup(operation, box: layout.box) }
                        else { model.arrangeSelectedLayers(operation) }
                    }
                    if operation == .right { Line(vertical: true).frame(height: 15) }
                }
            }.frame(maxWidth: .infinity)
            Line()
            VStack(alignment: .leading, spacing: 8) {
                Picker(L("分布方式", "Distribute By"), selection: $distributeCenters) {
                    Text(L("等间距", "Equal Gaps")).tag(false)
                    Text(L("均分中心", "Centers")).tag(true)
                }.labelsHidden().pickerStyle(.segmented)
                HStack(spacing: 7) {
                    distributionButton(distributeCenters ? .horizontalCenters : .horizontalSpacing, horizontal: true)
                    distributionButton(distributeCenters ? .verticalCenters : .verticalSpacing, horizontal: false)
                }
            }.disabled(layout.ids.count < 3)
            if layout.ids.count < 3 {
                Text(L("选择至少三个对象才能均匀分布。", "Select at least three objects to distribute them.")).studioText()
            }
        }
    }

    private func alignGroup(_ operation: MultiLayerArrangement, box: StageTransform) {
        let stage = StageRenderer.nativeRect
        switch operation {
        case .left: model.moveSelectedLayers(dx: stage.minX - box.rect.minX, dy: 0)
        case .horizontalCenter: model.moveSelectedLayers(dx: stage.midX - box.x, dy: 0)
        case .right: model.moveSelectedLayers(dx: stage.maxX - box.rect.maxX, dy: 0)
        case .top: model.moveSelectedLayers(dx: 0, dy: stage.minY - box.rect.minY)
        case .verticalCenter: model.moveSelectedLayers(dx: 0, dy: stage.midY - box.y)
        case .bottom: model.moveSelectedLayers(dx: 0, dy: stage.maxY - box.rect.maxY)
        default: break
        }
    }

    private func distributionButton(_ operation: MultiLayerArrangement, horizontal: Bool) -> some View {
        Button { model.arrangeSelectedLayers(operation) } label: {
            Label(horizontal ? L("横向", "Horizontal") : L("纵向", "Vertical"),
                  systemImage: horizontal ? "arrow.left.and.right" : "arrow.up.and.down")
                .frame(maxWidth: .infinity)
        }.buttonStyle(StudioButtonStyle(compact: true)).help(operation.title).accessibilityLabel(operation.title)
    }

    private func stacking(_ layout: MultiLayerLayout) -> some View {
        InspectorBlock(L("图层顺序", "Layer Order")) {
            HStack(spacing: 7) {
                Button { model.orderSelectedLayers(front: true) } label: {
                    Label(L("置于顶层", "To Front"), systemImage: "square.3.layers.3d.top.filled").frame(maxWidth: .infinity)
                }.disabled(model.page.layers.suffix(layout.ids.count).allSatisfy { layout.ids.contains($0.id) })
                Button { model.orderSelectedLayers(front: false) } label: {
                    Label(L("移至底层", "To Back"), systemImage: "square.3.layers.3d.bottom.filled").frame(maxWidth: .infinity)
                }.disabled(model.page.layers.prefix(layout.ids.count).allSatisfy { layout.ids.contains($0.id) })
            }.buttonStyle(StudioButtonStyle(compact: true))
            Text(L("按住 ⇧ 或 ⌘ 单击增减选区，拖动空白处框选。", "⇧-click or ⌘-click to add or remove objects. Drag from empty space to select an area.")).studioText()
        }
    }
}

private extension MultiLayerArrangement {
    var symbol: String {
        switch self {
        case .left: return "align.horizontal.left"
        case .horizontalCenter: return "align.horizontal.center"
        case .right: return "align.horizontal.right"
        case .top: return "align.vertical.top"
        case .verticalCenter: return "align.vertical.center"
        case .bottom: return "align.vertical.bottom"
        case .horizontalCenters, .horizontalSpacing: return "arrow.left.and.right"
        case .verticalCenters, .verticalSpacing: return "arrow.up.and.down"
        }
    }
}
