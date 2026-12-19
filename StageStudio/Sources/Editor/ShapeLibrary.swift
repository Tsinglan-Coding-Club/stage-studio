import SwiftUI
import AppKit

/// 图形作为独立的矢量文件进入工程包，可通过素材库导出和替换。
enum StudioShape: String, CaseIterable, Identifiable {
    case rectangle = "矩形", round = "圆角矩形", circle = "圆形", ellipse = "椭圆", triangle = "三角形", diamond = "菱形"
    case rule = "直线", arrow = "箭头", star = "星形", bubble = "对话框", heart = "心形", hex = "六边形"
    var id: String { rawValue }
    var englishName: String {
        switch self {
        case .rectangle: return "Rectangle"
        case .round: return "Rounded Rectangle"
        case .circle: return "Circle"
        case .ellipse: return "Ellipse"
        case .triangle: return "Triangle"
        case .diamond: return "Diamond"
        case .rule: return "Line"
        case .arrow: return "Arrow"
        case .star: return "Star"
        case .bubble: return "Speech Bubble"
        case .heart: return "Heart"
        case .hex: return "Hexagon"
        }
    }
    var title: String { L(rawValue, englishName) }
    /// 素材文件名由插入时的语言决定，切换界面后仍能用任一语言找回原图形。
    static func matchesFile(_ name: String, term: String) -> Bool {
        let stem = (name as NSString).deletingPathExtension
        guard let item = allCases.first(where: { $0.rawValue == stem || $0.englishName.caseInsensitiveCompare(stem) == .orderedSame }) else {
            return false
        }
        return item.rawValue.localizedCaseInsensitiveContains(term) || item.englishName.localizedCaseInsensitiveContains(term)
    }
    var size: CGSize {
        switch self {
        case .circle,.triangle,.diamond,.star,.heart,.hex: return .init(width:360,height:360)
        case .rule: return .init(width:680,height:40)
        default: return .init(width:560,height:300)
        }
    }
    /// 让对象框贴合矢量轮廓；旧素材文件保持不变。
    var artworkBounds: CGRect {
        switch self {
        case .rectangle, .round, .ellipse: return CGRect(x:20,y:20,width:520,height:260)
        case .circle: return CGRect(x:21,y:21,width:318,height:318)
        case .triangle: return CGRect(x:22,y:22,width:316,height:304)
        case .diamond: return CGRect(x:20,y:20,width:320,height:320)
        case .rule: return CGRect(x:17,y:16,width:646,height:8)
        case .arrow: return CGRect(x:20,y:24,width:518,height:252)
        case .star: return CGRect(x:20,y:18,width:320,height:308)
        case .bubble: return CGRect(x:20,y:20,width:520,height:261)
        case .hex: return CGRect(x:22,y:43,width:316,height:274)
        case .heart:
            let p = CGMutablePath()
            p.move(to: CGPoint(x:180,y:324))
            p.addCurve(to: CGPoint(x:20,y:112), control1: CGPoint(x:127,y:271), control2: CGPoint(x:20,y:200))
            p.addCurve(to: CGPoint(x:180,y:79), control1: CGPoint(x:20,y:24), control2: CGPoint(x:128,y:0))
            p.addCurve(to: CGPoint(x:340,y:112), control1: CGPoint(x:232,y:0), control2: CGPoint(x:340,y:24))
            p.addCurve(to: CGPoint(x:180,y:324), control1: CGPoint(x:340,y:200), control2: CGPoint(x:233,y:271))
            return p.boundingBoxOfPath
        }
    }
    func svg(fill: String, outline: String, weight: Double) -> Data {
        let tag: String
        switch self {
        case .rectangle: tag = #"<rect x="20" y="20" width="520" height="260"/>"#
        case .round: tag = #"<rect x="20" y="20" width="520" height="260" rx="45"/>"#
        case .circle: tag = #"<circle cx="180" cy="180" r="159"/>"#
        case .ellipse: tag = #"<ellipse cx="280" cy="150" rx="260" ry="130"/>"#
        case .triangle: tag = #"<path d="M180 22L338 326H22Z"/>"#
        case .diamond: tag = #"<path d="M180 20L340 180L180 340L20 180Z"/>"#
        case .rule: tag = #"<rect x="17" y="16" width="646" height="8" rx="4"/>"#
        case .arrow: tag = #"<path d="M20 105H344V24L538 150L344 276V195H20Z"/>"#
        case .star: tag = #"<path d="M180 18L226 120L340 134L255 214L279 326L180 270L81 326L105 214L20 134L134 120Z"/>"#
        case .bubble: tag = #"<path d="M58 20H502Q540 20 540 58V195Q540 233 502 233H170L93 281L103 233H58Q20 233 20 195V58Q20 20 58 20Z"/>"#
        case .heart: tag = #"<path d="M180 324C127 271 20 200 20 112C20 24 128 0 180 79C232 0 340 24 340 112C340 200 233 271 180 324Z"/>"#
        case .hex: tag = #"<path d="M22 180L101 43H259L338 180L259 317H101Z"/>"#
        }
        let bounds = artworkBounds.insetBy(dx: -max(0,min(weight,28))/2, dy: -max(0,min(weight,28))/2)
        let xml = """
        <svg xmlns="http://www.w3.org/2000/svg" width="\(Int(size.width))" height="\(Int(size.height))" viewBox="\(bounds.minX) \(bounds.minY) \(bounds.width) \(bounds.height)" preserveAspectRatio="none">
          <g fill="\(fill)" stroke="\(outline)" stroke-width="\(max(0,min(weight,28)))" stroke-linejoin="round">\(tag)</g>
        </svg>
        """
        return Data(xml.utf8)
    }
}
extension EditorStore {
    func placeShape(_ shape: StudioShape, fill: String, outline: String, weight: Double) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let name = shape.title
        let file = dir.appendingPathComponent(name + ".svg")
        try shape.svg(fill:fill,outline:outline,weight:weight).write(to:file,options:.atomic)
        let asset = try assets.importFile(file,as:.image)
        let pose = StageTransform(width:shape.size.width,height:shape.size.height)
        if editingGame {
            try addGameImage(asset,name:name,pose:pose)
        } else {
            var layer = StageLayer(kind:.image,name:name,assetID:asset.id,transform:pose)
            layer.stretchImage = true
            addLayer(layer,media:[asset])
        }
    }
}
struct ShapeLibrary: View {
    @ObservedObject var model: EditorStore
    @Environment(\.dismiss) var dismiss
    @State private var fill = Color(hex:"#3A74DC")
    @State private var outline = Color(hex:"#18324F")
    @State private var weight = 0.0
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack { Text(L("插入形状", "Insert Shape")).font(.title2.bold()); Spacer(); Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction) }
            HStack(spacing:18) {
                ColorPicker(L("填充", "Fill"),selection:$fill,supportsOpacity:false)
                ColorPicker(L("描边", "Stroke"),selection:$outline,supportsOpacity:false)
                Slider(value:$weight,in:0...28,step:1).frame(width:125)
                    .accessibilityLabel(L("描边宽度", "Stroke Width"))
                    .accessibilityValue("\(Int(weight)) pt")
                    .help(L("调整描边宽度", "Adjust stroke width"))
                Text("\(Int(weight)) pt").monospacedDigit().frame(width:42,alignment:.trailing)
            }
            Divider()
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:10),count:4), spacing:10) {
                ForEach(StudioShape.allCases) { shape in
                    Button {
                        model.report { try model.placeShape(shape,fill:fill.studioHex,outline:outline.studioHex,weight:weight) }
                        dismiss()
                    } label: {
                        VStack(spacing:6) {
                            if let image = NSImage(data:shape.svg(fill:fill.studioHex,outline:outline.studioHex,weight:weight)) {
                                Image(nsImage:image).resizable().scaledToFit().frame(width:80,height:58)
                            }
                            Text(shape.title).font(.callout).lineLimit(2).multilineTextAlignment(.center)
                        }.frame(width:112,height:108).background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:6))
                            .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(StudioStyle.line))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).studioPointer(.pointingHand).studioRowHover(radius: 6)
                        .accessibilityLabel(shape.title)
                        .help(L("插入" + shape.title, "Insert " + shape.title))
                }
            }
        }.padding(22).frame(width:526)
    }
}
