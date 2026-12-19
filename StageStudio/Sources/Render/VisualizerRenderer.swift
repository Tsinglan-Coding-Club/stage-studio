import AppKit
import CoreGraphics

/// CoreGraphics 音乐可视化渲染器。
/// 与 `StageRenderer` 共用左上原点（已翻转）的 `CGContext`，可直接用于舞台输出与编辑器画布。
enum VisualizerRenderer {
    static func draw(
        config: VisualizerConfig,
        snapshot: AudioSpectrumSnapshot,
        externalFrame: CGImage? = nil,
        time: Double,
        in rect: CGRect,
        context c: CGContext
    ) {
        guard rect.width > 1, rect.height > 1 else { return }
        let safeTime = time.isFinite ? time : 0
        c.saveGState()
        defer { c.restoreGState() }
        c.clip(to: rect)

        let primary = StageRenderer.color(config.primaryHex)
        let secondary = StageRenderer.color(config.secondaryHex)
        let gainFactor = Float(config.gain.isFinite ? max(0.0, min(8.0, config.gain)) : 1.0)
        let scaledBands: [Float] = gainFactor == 1.0
            ? snapshot.bands
            : snapshot.bands.map { min(1.0, max(0.0, $0 * gainFactor)) }
        let scaledRMS = CGFloat(min(1.0, max(0.0, snapshot.rms * gainFactor)))
        let pulse = config.reactiveToBeats ? CGFloat(min(1.0, max(0.0, snapshot.beatPulse * gainFactor))) : 0

        switch config.style {
        case .spectrumBars:
            drawSpectrumBars(
                bands: scaledBands,
                barCount: config.barCount,
                primary: primary,
                secondary: secondary,
                pulse: pulse,
                time: safeTime,
                in: rect,
                context: c
            )
        case .waveformRibbon:
            drawWaveformRibbon(
                bands: scaledBands,
                rms: scaledRMS,
                barCount: config.barCount,
                primary: primary,
                secondary: secondary,
                pulse: pulse,
                time: safeTime,
                in: rect,
                context: c
            )
        case .beatPulseRing:
            drawBeatPulseRing(
                bands: scaledBands,
                rms: scaledRMS,
                barCount: config.barCount,
                primary: primary,
                secondary: secondary,
                pulse: pulse,
                time: safeTime,
                in: rect,
                context: c
            )
        case .externalFeed:
            if let image = externalFrame {
                drawExternalImage(image, in: rect, context: c)
            } else {
                switch config.externalSource.fallback {
                case .transparent:
                    break
                case .spectrumBars:
                    drawSpectrumBars(
                        bands: scaledBands,
                        barCount: config.barCount,
                        primary: primary,
                        secondary: secondary,
                        pulse: pulse,
                        time: safeTime,
                        in: rect,
                        context: c
                    )
                case .idleAnimation:
                    drawIdleBreathing(
                        primary: primary,
                        secondary: secondary,
                        time: safeTime,
                        in: rect,
                        context: c
                    )
                }
            }
        }
    }

    // MARK: - 1. Spectrum Bars

    private static func drawSpectrumBars(
        bands: [Float],
        barCount: Int,
        primary: NSColor,
        secondary: NSColor,
        pulse: CGFloat,
        time: Double,
        in rect: CGRect,
        context c: CGContext
    ) {
        let count = max(8, min(64, barCount))
        let resampled = resample(bands, to: count)
        let padX = min(rect.width * 0.03, 18)
        let padY = min(rect.height * 0.06, 16)
        let inner = rect.insetBy(dx: padX, dy: padY)
        guard inner.width > 1, inner.height > 1 else { return }

        let slotWidth = inner.width / CGFloat(count)
        let gap = min(slotWidth * 0.28, 10)
        let barWidth = max(2, slotWidth - gap)
        let maxBarHeight = inner.height * 0.92
        let corner = min(barWidth * 0.45, 8)
        let boost = 1.0 + pulse * 0.14

        // 基线微光
        let baselineY = inner.maxY
        c.setStrokeColor(primary.withAlphaComponent(0.28 + pulse * 0.2).cgColor)
        c.setLineWidth(1.5)
        c.move(to: CGPoint(x: inner.minX, y: baselineY))
        c.addLine(to: CGPoint(x: inner.maxX, y: baselineY))
        c.strokePath()

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        for i in 0..<count {
            let t = CGFloat(i) / CGFloat(max(1, count - 1))
            let idle = CGFloat(0.03 + 0.015 * sin(time * 2.1 + Double(i) * 0.45))
            let energy = max(idle, CGFloat(resampled[i]) * boost)
            let clamped = min(1.0, max(0.02, energy))
            let height = max(3, maxBarHeight * clamped)
            let x = inner.minX + CGFloat(i) * slotWidth + (slotWidth - barWidth) * 0.5
            let y = baselineY - height
            let barRect = CGRect(x: x, y: y, width: barWidth, height: height)
            let path = CGPath(roundedRect: barRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

            let barTopColor = interpolate(primary, secondary, fraction: t)
            let barBottomColor = primary.withAlphaComponent(0.85)
            c.saveGState()
            c.addPath(path)
            c.clip()
            if let gradient = CGGradient(
                colorsSpace: colorSpace,
                colors: [barTopColor.cgColor, barBottomColor.cgColor] as CFArray,
                locations: [0.0, 1.0]
            ) {
                c.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: barRect.midX, y: barRect.minY),
                    end: CGPoint(x: barRect.midX, y: barRect.maxY),
                    options: []
                )
            } else {
                c.setFillColor(barTopColor.cgColor)
                c.fill(barRect)
            }
            c.restoreGState()

            // 顶部高亮帽檐
            if clamped > 0.08 {
                let capRect = CGRect(x: x, y: max(inner.minY, y - 4), width: barWidth, height: 2.5)
                c.setFillColor(interpolate(secondary, .white, fraction: 0.35).withAlphaComponent(0.85).cgColor)
                c.fill(capRect)
            }
        }
    }

    // MARK: - 2. Waveform Ribbon

    private static func drawWaveformRibbon(
        bands: [Float],
        rms: CGFloat,
        barCount: Int,
        primary: NSColor,
        secondary: NSColor,
        pulse: CGFloat,
        time: Double,
        in rect: CGRect,
        context c: CGContext
    ) {
        let samples = max(24, min(96, barCount * 2))
        let values = resample(bands, to: samples)
        let midY = rect.midY
        let halfMax = rect.height * 0.42
        let amplitudeBoost = 0.85 + rms * 0.35 + pulse * 0.25

        var topPoints: [CGPoint] = []
        var bottomPoints: [CGPoint] = []
        topPoints.reserveCapacity(samples)
        bottomPoints.reserveCapacity(samples)

        for i in 0..<samples {
            let u = Double(i) / Double(max(1, samples - 1))
            let x = rect.minX + CGFloat(u) * rect.width
            // 两端柔和收口，中间起伏饱满
            let envelope = CGFloat(sin(u * .pi))
            let wave = CGFloat(sin(u * .pi * 4.0 + time * 2.8) * 0.12 + 0.88)
            let idle = CGFloat(0.05 + 0.03 * sin(u * .pi * 6.0 + time * 2.0))
            let energy = max(idle, CGFloat(values[i]) * wave * amplitudeBoost)
            let offset = min(halfMax, max(2, energy * halfMax * (0.25 + 0.75 * envelope)))
            topPoints.append(CGPoint(x: x, y: midY - offset))
            bottomPoints.append(CGPoint(x: x, y: midY + offset))
        }

        let fillPath = CGMutablePath()
        fillPath.move(to: topPoints[0])
        appendSmoothCurve(to: fillPath, points: topPoints)
        for p in bottomPoints.reversed() {
            fillPath.addLine(to: p)
        }
        fillPath.closeSubpath()

        c.saveGState()
        c.addPath(fillPath)
        c.clip()
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        if let gradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                secondary.withAlphaComponent(0.65).cgColor,
                primary.withAlphaComponent(0.28).cgColor,
                secondary.withAlphaComponent(0.65).cgColor
            ] as CFArray,
            locations: [0.0, 0.5, 1.0]
        ) {
            c.drawLinearGradient(
                gradient,
                start: CGPoint(x: rect.midX, y: rect.minY),
                end: CGPoint(x: rect.midX, y: rect.maxY),
                options: []
            )
        } else {
            c.setFillColor(primary.withAlphaComponent(0.4).cgColor)
            c.fill(rect)
        }
        c.restoreGState()

        // 描边上下轮廓丝带
        let topStroke = CGMutablePath()
        topStroke.move(to: topPoints[0])
        appendSmoothCurve(to: topStroke, points: topPoints)

        let bottomStroke = CGMutablePath()
        bottomStroke.move(to: bottomPoints[0])
        appendSmoothCurve(to: bottomStroke, points: bottomPoints)

        let lineWidth: CGFloat = max(2, min(rect.height * 0.015, 4.5)) + pulse * 1.5
        c.setLineWidth(lineWidth)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.setStrokeColor(primary.withAlphaComponent(0.95).cgColor)
        c.addPath(topStroke)
        c.strokePath()

        c.setStrokeColor(secondary.withAlphaComponent(0.9).cgColor)
        c.addPath(bottomStroke)
        c.strokePath()

        // 中轴细线
        c.setStrokeColor(NSColor.white.withAlphaComponent(0.25 + pulse * 0.2).cgColor)
        c.setLineWidth(1)
        c.move(to: CGPoint(x: rect.minX, y: midY))
        c.addLine(to: CGPoint(x: rect.maxX, y: midY))
        c.strokePath()
    }

    // MARK: - 3. Beat Pulse Ring

    private static func drawBeatPulseRing(
        bands: [Float],
        rms: CGFloat,
        barCount: Int,
        primary: NSColor,
        secondary: NSColor,
        pulse: CGFloat,
        time: Double,
        in rect: CGRect,
        context c: CGContext
    ) {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let minDim = min(rect.width, rect.height)
        let baseRadius = minDim * (0.24 + rms * 0.04 + pulse * 0.05)
        let maxSpoke = minDim * 0.22
        let spokes = max(12, min(64, barCount))
        let values = resample(bands, to: spokes)

        // 外扩脉冲波纹环
        if pulse > 0.05 {
            let rippleRadius = baseRadius + maxSpoke * (0.45 + pulse * 0.75)
            c.setStrokeColor(secondary.withAlphaComponent(pulse * 0.55).cgColor)
            c.setLineWidth(max(1.5, 4.0 * pulse))
            c.strokeEllipse(in: CGRect(
                x: center.x - rippleRadius,
                y: center.y - rippleRadius,
                width: rippleRadius * 2,
                height: rippleRadius * 2
            ))
        }

        // 中心柔光圆盘
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        if let radial = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                secondary.withAlphaComponent(0.32 + pulse * 0.35).cgColor,
                primary.withAlphaComponent(0.08).cgColor
            ] as CFArray,
            locations: [0.0, 1.0]
        ) {
            c.drawRadialGradient(
                radial,
                startCenter: center,
                startRadius: 0,
                endCenter: center,
                endRadius: baseRadius * 1.15,
                options: [.drawsBeforeStartLocation]
            )
        }

        // 基础圆环
        c.setStrokeColor(primary.withAlphaComponent(0.6 + pulse * 0.35).cgColor)
        c.setLineWidth(max(2, minDim * 0.012))
        c.strokeEllipse(in: CGRect(
            x: center.x - baseRadius,
            y: center.y - baseRadius,
            width: baseRadius * 2,
            height: baseRadius * 2
        ))

        // 放射状频谱刻度
        let spin = time * 0.22
        c.setLineCap(.round)
        c.setLineWidth(max(2, min(minDim * 0.014, (2 * .pi * baseRadius) / CGFloat(spokes) * 0.55)))
        for i in 0..<spokes {
            let fraction = CGFloat(i) / CGFloat(spokes)
            let angle = Double(fraction) * .pi * 2.0 - .pi / 2.0 + spin
            let idle = CGFloat(0.05 + 0.025 * sin(time * 2.4 + Double(i) * 0.5))
            let energy = min(1.0, max(idle, CGFloat(values[i]) * (1.0 + pulse * 0.2)))
            let innerR = baseRadius + 4
            let outerR = innerR + max(4, energy * maxSpoke)
            let cosA = CGFloat(cos(angle))
            let sinA = CGFloat(sin(angle))

            c.setStrokeColor(interpolate(primary, secondary, fraction: fraction).cgColor)
            c.move(to: CGPoint(x: center.x + cosA * innerR, y: center.y + sinA * innerR))
            c.addLine(to: CGPoint(x: center.x + cosA * outerR, y: center.y + sinA * outerR))
            c.strokePath()
        }
    }

    // MARK: - 4. External Feed & Idle Fallback

    private static func drawExternalImage(_ image: CGImage, in rect: CGRect, context c: CGContext) {
        let w = CGFloat(image.width)
        let h = CGFloat(image.height)
        guard w > 0, h > 0 else { return }
        let scale = min(rect.width / w, rect.height / h)
        let target = CGRect(
            x: rect.midX - w * scale * 0.5,
            y: rect.midY - h * scale * 0.5,
            width: w * scale,
            height: h * scale
        )
        // 舞台上下文已翻转（原点左上），绘制 CGImage 时需局部翻转避免倒置。
        c.saveGState()
        c.translateBy(x: target.minX, y: target.maxY)
        c.scaleBy(x: 1, y: -1)
        c.interpolationQuality = .medium
        c.draw(image, in: CGRect(origin: .zero, size: target.size))
        c.restoreGState()
    }

    private static func drawIdleBreathing(
        primary: NSColor,
        secondary: NSColor,
        time: Double,
        in rect: CGRect,
        context c: CGContext
    ) {
        let breath = CGFloat((sin(time * 1.6) + 1.0) * 0.5)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let minDim = min(rect.width, rect.height)
        let r1 = minDim * (0.16 + 0.08 * breath)
        let r2 = minDim * (0.28 + 0.05 * (1.0 - breath))

        c.setLineWidth(max(1.5, minDim * 0.01))
        c.setStrokeColor(primary.withAlphaComponent(0.28 + 0.25 * breath).cgColor)
        c.strokeEllipse(in: CGRect(x: center.x - r1, y: center.y - r1, width: r1 * 2, height: r1 * 2))

        c.setLineDash(phase: CGFloat(time * 14), lengths: [8, 8])
        c.setStrokeColor(secondary.withAlphaComponent(0.22 + 0.18 * (1.0 - breath)).cgColor)
        c.strokeEllipse(in: CGRect(x: center.x - r2, y: center.y - r2, width: r2 * 2, height: r2 * 2))
        c.setLineDash(phase: 0, lengths: [])
    }

    // MARK: - Helpers

    private static func resample(_ input: [Float], to count: Int) -> [Float] {
        guard count > 0 else { return [] }
        guard !input.isEmpty else { return [Float](repeating: 0, count: count) }
        if input.count == count { return input }
        var output = [Float](repeating: 0, count: count)
        let maxIndex = Float(input.count - 1)
        for i in 0..<count {
            let pos = (Float(i) / Float(max(1, count - 1))) * maxIndex
            let idx = Int(pos)
            let next = min(input.count - 1, idx + 1)
            let frac = pos - Float(idx)
            output[i] = input[idx] * (1 - frac) + input[next] * frac
        }
        return output
    }

    private static func appendSmoothCurve(to path: CGMutablePath, points: [CGPoint]) {
        guard points.count > 1 else { return }
        for i in 1..<points.count {
            let prev = points[i - 1]
            let curr = points[i]
            let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
            path.addQuadCurve(to: mid, control: prev)
        }
        if let last = points.last {
            path.addLine(to: last)
        }
    }

    private static func interpolate(_ a: NSColor, _ b: NSColor, fraction: CGFloat) -> NSColor {
        let t = min(1, max(0, fraction))
        guard let c1 = a.usingColorSpace(.sRGB), let c2 = b.usingColorSpace(.sRGB) else { return a }
        return NSColor(
            srgbRed: c1.redComponent + (c2.redComponent - c1.redComponent) * t,
            green: c1.greenComponent + (c2.greenComponent - c1.greenComponent) * t,
            blue: c1.blueComponent + (c2.blueComponent - c1.blueComponent) * t,
            alpha: c1.alphaComponent + (c2.alphaComponent - c1.alphaComponent) * t
        )
    }
}
