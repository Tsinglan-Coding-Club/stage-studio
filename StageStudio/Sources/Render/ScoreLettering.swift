import AppKit

/// 原创圆头笔画字：所有轮廓由手工坐标构造，不读取或描摹字体。
/// 坐标向下；每字固定 100 单位高，留足描边与倾斜空间。
enum ScoreLettering {
    static let navy = NSColor(srgbRed: 0.035, green: 0.065, blue: 0.15, alpha: 1)
    private static let weight: CGFloat = 20
    private static let border: CGFloat = 7
    struct Glyph {
        let path: CGPath
        let width: CGFloat
    }
    private static func glyph(_ ch: Character) -> Glyph {
        let p = CGMutablePath()
        func m(_ x: CGFloat, _ y: CGFloat) { p.move(to: CGPoint(x:x,y:y)) }
        func l(_ x: CGFloat, _ y: CGFloat) { p.addLine(to: CGPoint(x:x,y:y)) }
        func q(_ x: CGFloat, _ y: CGFloat, _ cx: CGFloat, _ cy: CGFloat) {
            p.addQuadCurve(to: CGPoint(x:x,y:y), control: CGPoint(x:cx,y:cy))
        }
        func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            p.addEllipse(in: CGRect(x:x,y:y,width:w,height:h))
        }
        // 16...84 为统一笔画中心高度。较窄的 1 和符号单独设定进位。
        var width: CGFloat = 72
        switch ch {
        case "A":
            width = 78
            m(14,84); l(35,20); q(43,20,39,9); l(64,84)
            m(23,69); l(55,69)
        case "B":
            m(17,84); l(17,17); l(37,17)
            q(56,34,57,17); q(38,49,56,49); l(19,49)
            m(38,49); q(60,66,60,49); q(39,84,60,84); l(17,84)
        case "C":
            m(58,23); q(37,16,49,16); q(15,49,14,16)
            q(37,84,14,84); q(59,76,51,84)
        case "0":
            oval(15,16,44,68)
        case "1":
            width = 50
            m(14,29); l(28,17); l(28,84); m(14,84); l(41,84)
        case "2":
            m(16,28); q(37,16,22,16); q(58,34,58,16)
            q(41,56,58,46); l(16,80); q(20,84,12,84); l(59,84)
        case "3":
            m(16,20); q(38,16,27,16); q(57,33,57,16)
            q(37,49,57,49); l(30,49)
            m(37,49); q(60,66,60,49); q(38,84,60,84); q(15,78,24,84)
        case "4":
            m(43,16); l(15,61); q(18,65,12,65); l(60,65)
            m(50,17); l(50,84)
        case "5":
            m(58,16); l(21,16); l(18,46); q(36,43,28,43)
            q(59,63,59,43); q(37,84,59,84); q(15,78,24,84)
        case "6":
            m(54,18); q(34,18,43,12); q(15,58,14,30)
            q(37,84,14,84); q(59,64,59,84); q(38,45,59,45); q(16,58,24,45)
        case "7":
            m(15,16); l(60,16); q(59,23,63,16); q(29,84,35,57)
        case "8":
            oval(18,16,38,32); oval(14,48,46,36)
        case "9":
            m(20,82); q(41,80,31,88); q(59,42,60,67)
            q(37,16,59,16); q(15,36,15,16); q(36,55,15,55); q(58,42,51,55)
        case "×", "x":
            width = 62; m(17,35); l(47,68); m(47,35); l(17,68)
        case "%":
            width = 112; oval(14,16,32,30); oval(66,54,32,30)
            m(89,18); l(23,83)
        case "/":
            width = 52; m(39,17); l(13,84)
        case "+":
            width = 62; m(14,51); l(48,51); m(31,34); l(31,68)
        case "-", "–", "−", "—":
            width = 58; m(14,51); l(44,51)
        case " ":
            width = 30
        default:
            width = 64; m(15,26); q(34,16,20,16); q(53,32,53,16)
            q(34,53,53,45); l(34,58); m(34,82); l(34,82.1)
        }
        return Glyph(path:p,width:width)
    }

    /// 仅用于布局和回归检查；返回已倾斜但尚未缩放的原创笔画。
    static func paths(for text: String, slant: CGFloat = 0.10) -> (paths: [CGPath], width: CGFloat) {
        let tilt = slant.isFinite ? min(0.35,max(-0.35,slant)) : 0.10
        let margin: CGFloat = 5 + abs(tilt) * 100
        var x = margin
        var result: [CGPath] = []
        var previous: Character?
        for ch in text {
            // 光学校正：斜线和圆形邻字稍收紧，但保留深色轮廓间隙。
            if previous == "×" || previous == "/" { x -= 3 }
            let g = glyph(ch)
            var transform = CGAffineTransform(a:1,b:0,c:-tilt,d:1,tx:x + max(0,tilt)*100,ty:0)
            if let path = g.path.copy(using:&transform) { result.append(path) }
            x += g.width + 4
            previous = ch
        }
        return (result,max(1,x + margin - 4))
    }

    static func draw(_ text: String, in c: CGContext, rect: CGRect, color: NSColor,
                     outline: NSColor = navy, slant: CGFloat = 0.10) {
        guard !text.isEmpty, rect.width.isFinite, rect.height.isFinite,
              rect.minX.isFinite, rect.minY.isFinite, rect.width > 0, rect.height > 0 else { return }
        let layout = paths(for:text,slant:slant)
        let scale = min(rect.width / layout.width, rect.height / 100)
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x:rect.midX - layout.width*scale/2,y:rect.midY - 50*scale)
        c.scaleBy(x:scale,y:scale)
        c.setLineCap(.round); c.setLineJoin(.round)
        // 先描全部外轮廓，再填全部笔画，避免交叉处出现深色接缝。
        c.setStrokeColor(outline.cgColor); c.setLineWidth(weight + border)
        for path in layout.paths { c.addPath(path); c.strokePath() }
        c.setStrokeColor(color.cgColor); c.setLineWidth(weight)
        for path in layout.paths { c.addPath(path); c.strokePath() }
    }
}
