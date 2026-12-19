import AppKit

/// 以示例工程的静态画面演示 Stage Studio 自身的转场算法。通过标准输出交给 FFmpeg，不触发放映和音频设备。
@MainActor enum TransitionFilm {
    private static let fps = 30
    private static let framesPerEffect = 75
    private static let stage = CGRect(x: 64, y: 230, width: 1792, height: 560)
    private static let ink = NSColor(srgbRed: 0.064, green: 0.079, blue: 0.113, alpha: 1)
    private static let secondary = NSColor(srgbRed: 0.66, green: 0.71, blue: 0.79, alpha: 1)
    private static let accent = NSColor(srgbRed: 0.48, green: 0.77, blue: 1, alpha: 1)
    private static let rule = NSColor(srgbRed: 0.21, green: 0.25, blue: 0.31, alpha: 1)
    private struct Step {
        let effect: TransitionKind
        let direction: TransitionDirection
        let ease: TransitionEasing
        let slide: Int
        init(_ effect: TransitionKind, _ slide: Int, _ direction: TransitionDirection = .left,
             _ ease: TransitionEasing = .easeInOut) {
            self.effect = effect; self.direction = direction; self.ease = ease; self.slide = slide
        }
    }
    private static let steps: [Step] = [
        Step(.cut, 1), Step(.dissolve, 2, .left, .linear), Step(.push, 4), Step(.dip, 5),
        Step(.wipe, 6, .right, .easeOut), Step(.cover, 7, .up), Step(.reveal, 8, .left, .easeIn),
        Step(.split, 9), Step(.curtain, 0), Step(.iris, 1), Step(.zoom, 2, .left, .easeOut), Step(.blinds, 4, .down),
        Step(.magicMove, 4)
    ]

    private static func label(_ value: String, x: CGFloat, y: CGFloat, size: CGFloat,
                              color: NSColor = .white, weight: NSFont.Weight = .medium,
                              aligned: NSTextAlignment = .left, digits: Bool = false) -> CGFloat {
        let font = digits ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) :
            NSFont.systemFont(ofSize: size, weight: weight)
        let text = NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: color])
        let bounds = text.size()
        let origin = aligned == .right ? x-bounds.width : (aligned == .center ? x-bounds.width/2 : x)
        text.draw(at: CGPoint(x: origin, y: y - bounds.height/2))
        return bounds.width
    }

    private static func paintHUD(_ c: CGContext, index: Int, phase: CGFloat,
                                 zh: [String], en: [String], stats: String, englishStats: String) {
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: NSColor) {
            c.setFillColor(color.cgColor); c.fill(CGRect(x: x, y: y, width: w, height: h))
        }
        rect(0, 0, 1920, 1080, ink)
        _ = label(StudioProduct.name, x: 64, y: 63, size: 27, color: accent, weight: .semibold)
        _ = label("舞台转场     /     SLIDE TRANSITIONS", x: 1856, y: 63, size: 24, color: secondary, aligned: .right)
        rect(64, 101, 1792, 1, rule)
        let width = label(zh[index], x: 62, y: 161, size: 60, weight: .semibold)
        _ = label(en[index], x: 88+width, y: 166, size: 44, color: secondary)
        _ = label(String(format: "%02d", index+1), x: 1727, y: 161, size: 58, color: accent, weight: .semibold, aligned: .right, digits: true)
        _ = label("/   \(steps.count)", x: 1856, y: 165, size: 37, color: secondary, aligned: .right, digits: true)
        rect(63, 229, 1794, 562, rule)
        _ = label(stats, x: 64, y: 853, size: 31)
        _ = label(englishStats, x: 1856, y: 853, size: 29, color: secondary, aligned: .right)
        let gap: CGFloat = 12, length = (stage.width - CGFloat(steps.count - 1)*gap)/CGFloat(steps.count)
        for i in steps.indices {
            let x = stage.minX + CGFloat(i)*(length+gap)
            let active = i == index
            rect(x, 930, length, 5, i < index ? accent.withAlphaComponent(0.55) : rule)
            if active { rect(x, 929, max(2, length*phase), 7, accent) }
            _ = label(zh[i], x: x+length/2, y: 979, size: 26, color: active ? accent : secondary,
                      weight: active ? .semibold : .regular, aligned: .center)
            _ = label(en[i], x: x+length/2, y: 1017, size: 18, color: active ? .white : secondary,
                      weight: .regular, aligned: .center)
        }
    }

    /// 只为这段演示复制尾声，让三个独立文字对象重排；不更改随应用提供的演出工程。
    static func magicMoveFrames(page: StagePage, assets: StudioAssets) throws -> TransitionPreviewFrames {
        var end = page.copied()
        let labels = end.layers.indices.filter { end.layers[$0].kind == .text }
        guard labels.count == 3 else { throw StudioError.invalid("尾声示例缺少文字对象。") }
        // 标题移向左上，旁白留在下方。两行在中间帧也需要足够的行距。
        end.layers[labels[0]].transform = StageTransform(x: 780, y: 230, width: 580, height: 80, rotation: -5, opacity: 0.84)
        end.layers[labels[1]].transform = StageTransform(x: 790, y: 374, width: 970, height: 210, rotation: -5)
        end.layers[labels[1]].fontSize = 132
        end.layers[labels[2]].transform = StageTransform(x: 1730, y: 536, width: 880, height: 80)
        end.layers[labels[2]].fontSize = 43
        end.transition = .magicMove
        return TransitionPreviewFrames(previousFrame: assets.editFrame(page), currentFrame: assets.editFrame(end), width: 2560)
    }

    static func render() throws {
        let old = StudioLanguage.current
        defer { StudioLanguage.current = old }
        guard steps.count == TransitionKind.allCases.count, Set(steps.map(\.effect)) == Set(TransitionKind.allCases) else {
            throw StudioError.invalid("示范片的转场清单与软件不一致。")
        }
        var images: [NSImage] = []
        var move: TransitionPreviewFrames?
        for language in StudioLanguage.allCases {
            StudioLanguage.current = language
            let model = try EditorStore.example(english: language == .english)
            if language == .chinese, let finale = model.project.pages.last {
                move = try magicMoveFrames(page: finale, assets: model.assets)
            }
            for page in model.project.pages {
                images.append(StageRenderer.image(model.assets.editFrame(page),width: 2560))
            }
        }
        StudioLanguage.current = .chinese
        let zh = steps.map { $0.effect.title }
        StudioLanguage.current = .english
        let en = steps.map { $0.effect.title }
        let bitmap = StageRenderer.makeBitmap(size: CGSize(width:1920,height:1080))
        let bytes = Data(bytesNoCopy: bitmap.bitmapData!, count: bitmap.bytesPerRow*bitmap.pixelsHigh, deallocator: .none)
        let output = FileHandle.standardOutput
        var last = images[0]
        for (index,item) in steps.enumerated() {
            let duration = item.effect == .cut ? 0 : 1.4
            let style = SlideTransitionStyle(StagePage(transition:item.effect, transitionDuration:duration,
                                                       transitionDirection:item.direction, transitionEasing:item.ease))
            let frames: TransitionPreviewFrames
            if item.effect == .magicMove {
                guard let move else { throw StudioError.invalid("无法创建神奇移动示例。") }
                frames = move
            } else {
                frames = TransitionPreviewFrames(previous:last, current:images[item.slide])
            }
            func parameters() -> String {
                if duration == 0 { return L("立即显示下一页", "Instant cut") }
                let seconds = String(format: "%.2f", duration) + L(" 秒", " s")
                return [item.effect.supportsDirection ? item.direction.title : nil, seconds, item.ease.title]
                    .compactMap { $0 }.joined(separator: "  ·  ")
            }
            StudioLanguage.current = .chinese
            let info = parameters()
            StudioLanguage.current = .english
            let englishInfo = parameters()
            for indexInStep in 0..<framesPerEffect {
                try autoreleasepool {
                    let time = Double(indexInStep)/Double(fps)
                    let progress = duration == 0 ? (time < 1 ? 0.0 : 1.0) : max(0,min(1,(time-0.48)/duration))
                    let ctx = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
                    ctx.saveGState()
                    ctx.translateBy(x:0, y:1080); ctx.scaleBy(x:1,y:-1)
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(cgContext:ctx,flipped:true)
                    paintHUD(ctx,index:index,phase:CGFloat(indexInStep+1)/CGFloat(framesPerEffect),
                             zh:zh,en:en,stats:info,englishStats:englishInfo)
                    ctx.translateBy(x:stage.minX,y:stage.minY)
                    StageRenderer.draw(frames.frame(style,progress:progress),in:ctx,size:stage.size)
                    NSGraphicsContext.restoreGraphicsState()
                    ctx.restoreGState()
                    try output.write(contentsOf: bytes)
                }
            }
            last = images[item.slide]
        }
    }
}
