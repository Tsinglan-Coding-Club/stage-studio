import SwiftUI

enum StageSplitGuide: String, CaseIterable, Identifiable, Codable {
    case none, leftThird, halfVertical, topBottom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return L("无分区辅助线", "No Split Guide")
        case .leftThird: return L("左 1/3 · 右 2/3（互动+视觉）", "Left 1/3 · Right 2/3")
        case .halfVertical: return L("左右对分 1/2 · 1/2", "Left / Right Split")
        case .topBottom: return L("上下对分（谱面+背景）", "Top / Bottom Split")
        }
    }
}

struct StageEdgeMask: Codable, Equatable {
    var enabled = false
    var left = 0.0
    var right = 0.0
    var top = 0.0
    var bottom = 0.0
    var hasAny: Bool { enabled && (left > 0 || right > 0 || top > 0 || bottom > 0) }
    mutating func clamp() {
        left = min(25, max(0, left.isFinite ? left : 0))
        right = min(25, max(0, right.isFinite ? right : 0))
        top = min(25, max(0, top.isFinite ? top : 0))
        bottom = min(25, max(0, bottom.isFinite ? bottom : 0))
    }
}

/// 仅作用于编辑器参考叠层，保存在本机，不进入演出文档或观众输出。
struct StageGuideSettings: Codable, Equatable {
    static let defaultsKey = "StageStudio.stageGuides.v1"
    var safeArea10 = false
    var ruleOfThirds = false
    var centerCrosshair = false
    var splitLayout: StageSplitGuide = .none
    var edgeMask = StageEdgeMask()

    var hasAny: Bool {
        safeArea10 || ruleOfThirds || centerCrosshair || splitLayout != .none || edgeMask.hasAny
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: defaultsKey),
              var decoded = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        decoded.edgeMask.clamp()
        return decoded
    }

    func save(to defaults: UserDefaults = .standard) {
        var copy = self
        copy.edgeMask.clamp()
        if let data = try? JSONEncoder().encode(copy) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}

struct StageGuideOverlayView: View {
    let safeArea5: Bool
    let guides: StageGuideSettings
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                if safeArea5 {
                    Rectangle()
                        .strokeBorder(.white.opacity(0.88), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        .shadow(color: .black.opacity(0.65), radius: 1)
                        .frame(width: w * 0.9, height: h * 0.9)
                }
                if guides.safeArea10 {
                    Rectangle()
                        .strokeBorder(StudioStyle.amber.opacity(0.82), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .shadow(color: .black.opacity(0.6), radius: 1)
                        .frame(width: w * 0.8, height: h * 0.8)
                }
                if guides.ruleOfThirds {
                    Path { p in
                        for i in [1.0 / 3.0, 2.0 / 3.0] {
                            p.move(to: CGPoint(x: w * i, y: 0)); p.addLine(to: CGPoint(x: w * i, y: h))
                            p.move(to: CGPoint(x: 0, y: h * i)); p.addLine(to: CGPoint(x: w, y: h * i))
                        }
                    }.stroke(.white.opacity(0.32), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                }
                if guides.centerCrosshair {
                    Path { p in
                        p.move(to: CGPoint(x: w / 2, y: 0)); p.addLine(to: CGPoint(x: w / 2, y: h))
                        p.move(to: CGPoint(x: 0, y: h / 2)); p.addLine(to: CGPoint(x: w, y: h / 2))
                    }.stroke(StudioStyle.accent.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
                }
                if guides.splitLayout != .none {
                    Path { p in
                        switch guides.splitLayout {
                        case .none: break
                        case .leftThird:
                            p.move(to: CGPoint(x: w / 3, y: 0)); p.addLine(to: CGPoint(x: w / 3, y: h))
                        case .halfVertical:
                            p.move(to: CGPoint(x: w / 2, y: 0)); p.addLine(to: CGPoint(x: w / 2, y: h))
                        case .topBottom:
                            p.move(to: CGPoint(x: 0, y: h / 2)); p.addLine(to: CGPoint(x: w, y: h / 2))
                        }
                    }.stroke(Color.cyan.opacity(0.78), style: StrokeStyle(lineWidth: 1.5, dash: [8, 5]))
                }
                if guides.edgeMask.hasAny {
                    let l = w * guides.edgeMask.left / 100
                    let r = w * guides.edgeMask.right / 100
                    let t = h * guides.edgeMask.top / 100
                    let b = h * guides.edgeMask.bottom / 100
                    Path { p in
                        p.addRect(CGRect(x: 0, y: 0, width: l, height: h))
                        p.addRect(CGRect(x: w - r, y: 0, width: r, height: h))
                        p.addRect(CGRect(x: l, y: 0, width: max(0, w - l - r), height: t))
                        p.addRect(CGRect(x: l, y: h - b, width: max(0, w - l - r), height: b))
                    }.fill(Color.red.opacity(0.24))
                    Rectangle()
                        .strokeBorder(Color.red.opacity(0.75), lineWidth: 1)
                        .padding(EdgeInsets(top: t, leading: l, bottom: b, trailing: r))
                }
            }
            .frame(width: w, height: h)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct StageGuidePopover: View {
    @ObservedObject var model: EditorStore
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(L("舞台参考线与遮挡框", "Stage Guides & Edge Mask")).font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                Toggle(L("标准安全区（5%）", "Standard Safe Area (5%)"), isOn: $model.safeArea)
                Toggle(L("字幕安全区（10%）", "Title Safe Area (10%)"), isOn: $model.stageGuides.safeArea10)
                Toggle(L("三分构图网格", "Rule of Thirds Grid"), isOn: $model.stageGuides.ruleOfThirds)
                Toggle(L("中心十字参考线", "Center Crosshair"), isOn: $model.stageGuides.centerCrosshair)
            }.toggleStyle(.checkbox)
            Divider()
            Picker(L("同屏分区", "Co-Screen Split"), selection: $model.stageGuides.splitLayout) {
                ForEach(StageSplitGuide.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            Divider()
            Toggle(L("模拟现场边缘遮挡", "Simulate Venue Edge Mask"), isOn: $model.stageGuides.edgeMask.enabled)
                .toggleStyle(.checkbox)
            HStack {
                NumericBox(label: L("左", "L"), value: $model.stageGuides.edgeMask.left, range: 0...25, suffix: "%")
                NumericBox(label: L("右", "R"), value: $model.stageGuides.edgeMask.right, range: 0...25, suffix: "%")
            }.disabled(!model.stageGuides.edgeMask.enabled)
            HStack {
                NumericBox(label: L("上", "T"), value: $model.stageGuides.edgeMask.top, range: 0...25, suffix: "%")
                NumericBox(label: L("下", "B"), value: $model.stageGuides.edgeMask.bottom, range: 0...25, suffix: "%")
            }.disabled(!model.stageGuides.edgeMask.enabled)
            HStack {
                Text(L("仅在编辑器中显示，不影响输出。", "Editor preview only.")).font(.caption).foregroundStyle(StudioStyle.muted)
                Spacer()
                Button(L("清零", "Reset")) {
                    model.stageGuides.edgeMask = StageEdgeMask()
                }.buttonStyle(StudioButtonStyle(compact: true))
            }
        }
        .padding(14)
        .frame(width: 288)
        .onChange(of: model.stageGuides) { _, next in next.save() }
    }
}
