import AppKit

@MainActor func runTransitionRenderTests() throws {
    let snapshot = StageRenderer.image(RenderFrame(page: StagePage(background: "#FF0000")), width: 320)
    let page = StagePage(background: "#00FF00", transition: .push)
    var frame = RenderFrame(page: page, previous: snapshot, transitionProgress: 0.5)

    func draw(_ frame: RenderFrame, output: CGSize = CGSize(width: 320, height: 100), stretch: Bool = true) -> NSBitmapImageRep {
        let bitmap = StageRenderer.makeBitmap(size: output)
        StageRenderer.render(frame, into: bitmap, stretch: stretch)
        return bitmap
    }
    func color(_ bitmap: NSBitmapImageRep, _ x: Int = 160, _ y: Int = 50) -> NSColor {
        bitmap.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
    }
    func red(_ c: NSColor) -> Bool { c.redComponent > 0.9 && c.greenComponent < 0.1 }
    func green(_ c: NSColor) -> Bool { c.greenComponent > 0.9 && c.redComponent < 0.1 }
    func black(_ c: NSColor) -> Bool { c.redComponent + c.greenComponent + c.blueComponent < 0.05 }
    func blend(_ c: NSColor, _ p: CGFloat) -> Bool {
        abs(c.greenComponent - p) < 0.04 && abs(c.redComponent - (1 - p)) < 0.04
    }

    let legacy = try JSONDecoder().decode(StagePage.self, from: JSONEncoder().encode(page))
    try expect(legacy.transitionDirection == nil && legacy.transitionEasing == nil, "旧页不要求方向或曲线字段")
    let left = draw(RenderFrame(page: legacy, previous: snapshot, transitionProgress: 0.25))
    try expect(red(color(left, 236)) && green(color(left, 244)), "旧版推入沿用向左、匀速")
    for kind in TransitionKind.allCases {
        frame.page.transition = kind
        frame.page.transitionDirection = .up
        frame.page.transitionEasing = .easeInOut
        let decoded = try JSONDecoder().decode(StagePage.self, from: JSONEncoder().encode(frame.page))
        try expect(decoded == frame.page && decoded.copied().transitionDirection == .up, "\(kind) 保存与复制转场参数")
        frame.transitionProgress = 0
        let start = draw(frame)
        frame.transitionProgress = 1
        let end = draw(frame)
        for (x, y) in [(1, 1), (160, 50), (318, 98)] {
            try expect(kind == .cut ? green(color(start, x, y)) : red(color(start, x, y)), "\(kind) 首帧")
            try expect(green(color(end, x, y)), "\(kind) 尾帧")
        }
        frame.transitionProgress = 0.5
        let mid = draw(frame)
        switch kind {
        case .cut: try expect(green(color(mid)), "直切无需上一页")
        case .dissolve, .magicMove, .zoom:
            try expect(blend(color(mid), 0.5), "\(kind) 两页整体混合")
            if kind == .zoom { try expect(red(color(mid, 1)), "缩放由画面中心展开") }
        case .dip: try expect(black(color(mid)), "淡黑中点无画面")
        case .split:
            try expect(green(color(mid, 20)) && red(color(mid)) && green(color(mid, 300)), "分合从两边向中心")
        case .curtain:
            try expect(red(color(mid, 20)) && green(color(mid)) && red(color(mid, 300)), "拉幕从中心向两边")
        case .iris:
            try expect(green(color(mid, 160, 1)) && green(color(mid, 240)) && red(color(mid, 250)), "圆形半径按超宽舞台对角线计算")
        case .wipe, .push, .cover, .reveal, .blinds:
            for direction in TransitionDirection.allCases {
                frame.page.transitionDirection = direction
                let bitmap = draw(frame)
                let horizontal = direction == .left || direction == .right
                let first = color(bitmap, 5, 2)
                let last = horizontal ? color(bitmap, 35, 2) : color(bitmap, 5, 10)
                let second = kind == .blinds ? last : color(bitmap, 310, 95)
                let reverse = direction == .right || direction == .down
                try expect(reverse ? green(first) && red(second) : red(first) && green(second), "\(kind) \(direction) 的运动方向")
            }
        }
    }

    frame = RenderFrame(page: page, previous: snapshot, transitionProgress: 0.25)
    frame.page.transition = .dissolve
    for (curve, amount) in [(TransitionEasing.linear, 0.25), (.easeIn, 0.0625), (.easeOut, 0.4375), (.easeInOut, 0.15625)] {
        frame.page.transitionEasing = curve
        try expect(blend(color(draw(frame)), amount), "\(curve) 按原始进度只采样一次")
    }
    frame.page.transitionEasing = .linear
    frame.page.background = "#00FF0080"
    frame.transitionProgress = 0.9999
    let nearlyDone = color(draw(frame))
    try expect(nearlyDone.redComponent < 0.02 && abs(nearlyDone.greenComponent - 0.5) < 0.02,
               "半透明新页叠化结束前已淡出旧页")
    frame.page.background = "#00FF00"
    frame.transitionProgress = .nan
    try expect(green(color(draw(frame))), "非有限进度安全回到当前页")
    frame.transitionProgress = 0
    frame.editing = true
    try expect(green(color(draw(frame))), "编辑画布不叠加上一页")
    frame.editing = false
    frame.blackout = true
    try expect(black(color(draw(frame))), "紧急遮幕优先于转场")
    frame.blackout = false
    frame.page.transitionDuration = 0
    try expect(green(color(draw(frame))), "零时长直接显示当前页")
    frame.page = page
    frame.previous = nil
    try expect(green(color(draw(frame))), "没有快照时直接显示当前页")

    // 用左右异色的两页区分推入、覆盖、揭开、擦除；纯色背景无法检验哪一页发生了平移。
    let game = StageLayer(kind: .game, name: "色块", transform: .full)
    let rightHalf = CGRect(x: 1280, y: 0, width: 1280, height: 800)
    let old = RenderFrame(page: StagePage(background: "#FF0000", layers: [game]), drawGame: { c in
        c.setFillColor(NSColor.blue.cgColor)
        c.fill(rightHalf)
    })
    var draws = 0
    frame = RenderFrame(page: page, drawGame: { c in
        draws += 1
        c.setFillColor(NSColor.yellow.cgColor)
        c.fill(rightHalf)
    }, previous: StageRenderer.image(old, width: 320), transitionProgress: 0.5)
    frame.page.layers = [game]
    for kind in TransitionKind.allCases {
        draws = 0
        frame.page.transition = kind
        let result = draw(frame)
        try expect(draws == (kind == .dip ? 0 : 1), "\(kind) 同一帧不重复调用游戏绘制")
        if [.wipe, .push, .cover, .reveal].contains(kind) {
            let movesOld = color(result, 80).blueComponent > 0.9
            let movesNew = green(color(result, 240))
            try expect(movesOld == (kind == .push || kind == .reveal) &&
                       movesNew == (kind == .push || kind == .cover), "\(kind) 新旧两页各自的位移")
        }
    }
    frame = RenderFrame(page: page, previous: snapshot, transitionProgress: 0.323)
    let signal = CGSize(width: 320, height: 180)
    let fit = draw(frame, output: signal, stretch: false)
    let wide = draw(frame, output: signal)
    try expect(black(color(fit, 300, 5)) && green(color(fit, 300, 90)) && green(color(wide, 300, 5)),
               "16:9 等比预览保留黑边，预压缩铺满信号")
    for direction in TransitionDirection.allCases {
        frame.page.transitionDirection = direction
        for stretch in [false, true] {
            let result = draw(frame, output: CGSize(width: 317, height: 177), stretch: stretch)
            let row = (1..<316).map { color(result, $0, 88) }
            let column = (stretch ? 1..<176 : 41..<136).map { color(result, 158, $0) }
            try expect((row + column).allSatisfy { $0.redComponent + $0.greenComponent > 0.98 },
                       "\(direction) 非整像素推入没有黑缝")
        }
    }
}
