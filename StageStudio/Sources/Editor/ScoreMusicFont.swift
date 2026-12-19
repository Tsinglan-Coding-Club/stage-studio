import SwiftUI
import CoreText

/// Bravura 的一个 em 对应四个谱间距。直接取字形轮廓，避免系统字体替换及文本基线偏移。
enum ScoreMusicFont {
    private static let outlines: [Int: CGPath] = {
        #if STUDIO_TEST
        let url = URL(fileURLWithPath: "StageStudio/Resources/Fonts/Bravura.otf")
        #else
        guard let url = Bundle.main.url(forResource: "Bravura", withExtension: "otf", subdirectory: "Fonts") else { return [:] }
        #endif
        guard let provider = CGDataProvider(url: url as CFURL), let face = CGFont(provider) else { return [:] }
        let font = CTFontCreateWithGraphicsFont(face, 4, nil, nil)
        var result: [Int: CGPath] = [:]
        for range in [0xE050...0xE06A, 0xE080...0xE089, 0xE0A0...0xE0A9, 0xE1D2...0xE1E7,
                      0xE240...0xE24B, 0xE260...0xE264, 0xE4E2...0xE4EB] {
            for code in range {
                var character = UniChar(code), glyph: CGGlyph = 0
                if CTFontGetGlyphsForCharacters(font, &character, &glyph, 1) {
                    result[code] = CTFontCreatePathForGlyph(font, glyph, nil)
                }
            }
        }
        return result
    }()

    static func path(_ code: Int, x: Double, y: Double, spacing: Double) -> Path {
        guard let outline = outlines[code] else { return Path() }
        return Path(outline).applying(CGAffineTransform(a: spacing, b: 0, c: 0, d: -spacing, tx: x, ty: y))
    }

    static func bounds(_ code: Int, spacing: Double) -> CGRect {
        guard let outline = outlines[code] else { return .zero }
        return outline.boundingBoxOfPath.applying(CGAffineTransform(scaleX: spacing, y: -spacing))
    }

    static func drawMeter(_ meter: Int, in c: GraphicsContext, center: CGPoint, spacing s: Double, ink: Color) {
        for (number, sign) in [(meter, -1.0), (4, 1.0)] {
            let codes = String(number).compactMap { $0.wholeNumberValue.map { 0xE080 + $0 } }
            let sizes = codes.map { ScoreMusicFont.bounds($0, spacing: s) }
            let width = sizes.reduce(0) { $0 + $1.width } + Double(max(0, sizes.count - 1)) * 0.15*s
            var x = center.x - width/2
            for (glyph, size) in zip(codes, sizes) {
                c.fill(ScoreMusicFont.path(glyph, x: x - size.minX, y: center.y + s*sign - size.midY, spacing: s), with: .color(ink))
                x += size.width + 0.15*s
            }
        }
    }
}
