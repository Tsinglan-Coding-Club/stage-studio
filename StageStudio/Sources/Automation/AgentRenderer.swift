import AppKit
import Foundation

struct AgentRenderOutput {
    let fileURL: URL
    let width: Int
    let height: Int
    let pngData: Data

    var base64: String { pngData.base64EncodedString() }

    var metadata: JSONValue {
        .object([
            "path": .string(fileURL.path),
            "width": .int(width),
            "height": .int(height),
            "byteCount": .int(pngData.count)
        ])
    }
}

/// Offscreen renderer reusing StageRenderer & StudioAssets for agent visual feedback loops.
enum AgentRenderer {

    static func renderSlide(
        project: StageProject,
        pageID: UUID,
        assets: StudioAssets,
        time: Double = 0,
        width: Int = 1280,
        overlays: Set<String> = [],
        guides: StageGuideSettings = StageGuideSettings(),
        simulate1080p: Bool = false,
        editing: Bool = false,
        gameState: String? = nil,
        gameEvent: String? = nil,
        gameEventTime: Double = 0,
        selectedPlayer: Int = 0
    ) throws -> AgentRenderOutput {
        guard let loc = project.locate(pageID) else {
            throw AgentError.notFound(L("找不到指定页面。", "Slide not found."))
        }
        let rawPage = project[loc]
        let resolved = project.resolvedPage(rawPage)
        let targetWidth = max(320, min(2560, width))
        let targetHeight = max(100, Int((Double(targetWidth) * 800.0 / 2560.0).rounded()))

        var frame = assets.editFrame(resolved, time: time, event: gameEvent, eventTime: gameEventTime,
                                     selectedPlayer: selectedPlayer, state: gameState)
        frame.editing = editing
        frame.image = { assets.preparedImage($0) ?? assets.image($0) }
        if !overlays.contains("subtitles") && !editing && rawPage.subtitleTrack == nil {
            // nothing to strip
        } else if overlays.contains("noSubtitles") {
            frame.page.subtitleTrack = nil
        }

        let size = CGSize(width: targetWidth, height: targetHeight)
        let image: NSImage
        if simulate1080p {
            let full = StageRenderer.image(frame, size: CGSize(width: 1920, height: 1080), stretch: true)
            image = rescale(full, to: size)
        } else {
            image = StageRenderer.image(frame, size: size, stretch: true)
        }

        let finalBitmap = StageRenderer.makeBitmap(size: size)
        guard let ctx = NSGraphicsContext(bitmapImageRep: finalBitmap) else {
            throw AgentError.io(L("无法创建离屏绘图上下文。", "Unable to create offscreen graphics context."))
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let cg = ctx.cgContext
        image.draw(in: CGRect(origin: .zero, size: size))
        if !overlays.isEmpty {
            cg.saveGState()
            cg.translateBy(x: 0, y: size.height)
            cg.scaleBy(x: size.width / StageRenderer.nativeSize.width, y: -size.height / StageRenderer.nativeSize.height)
            drawOverlays(overlays, guides: guides, page: rawPage, in: cg)
            cg.restoreGState()
        }
        NSGraphicsContext.restoreGraphicsState()
        return try savePNG(finalBitmap, prefix: "slide-\(pageID.uuidString.prefix(8))")
    }

    static func renderStoryboard(
        project: StageProject,
        assets: StudioAssets,
        slideIDs: [UUID]? = nil,
        times: [Double]? = nil,
        fromSlideID: UUID? = nil,
        toSlideID: UUID? = nil,
        transitionProgress: Double = 0.5,
        columns: Int = 2,
        tileWidth: Int = 800,
        overlays: Set<String> = []
    ) throws -> AgentRenderOutput {
        // Mode C: Magic Move / transition midpoint between two slides
        if let fromID = fromSlideID, let toID = toSlideID {
            guard let fromLoc = project.locate(fromID), let toLoc = project.locate(toID) else {
                throw AgentError.notFound(L("找不到转场起止页面。", "Transition source or destination slide not found."))
            }
            let fromPage = project.resolvedPage(project[fromLoc])
            let toPage = project.resolvedPage(project[toLoc])
            var prevFrame = assets.editFrame(fromPage)
            prevFrame.image = { assets.preparedImage($0) ?? assets.image($0) }
            let prevImage = StageRenderer.image(prevFrame, width: 1280)
            var frame = assets.editFrame(toPage)
            frame.editing = false
            frame.previous = prevImage
            frame.transitionProgress = max(0, min(1, transitionProgress))
            if toPage.transition == .magicMove {
                frame.magicMove = MagicMoveSnapshot(previous: prevFrame, destination: toPage)
            }
            let outSize = CGSize(width: 1280, height: 400)
            let bitmap = StageRenderer.makeBitmap(size: outSize)
            StageRenderer.render(frame, into: bitmap, stretch: true)
            return try savePNG(bitmap, prefix: "transition-mid")
        }

        let safeTileW = max(320, min(1280, tileWidth))
        let safeTileH = max(100, Int((Double(safeTileW) * 800.0 / 2560.0).rounded()))
        let labelH = 34
        let pad = 16

        var tiles: [(label: String, image: NSImage)] = []

        if let times, !times.isEmpty, let singleID = slideIDs?.first ?? project.pages.first?.id,
           let loc = project.locate(singleID) {
            // Mode B: single-slide motion strip across timestamps
            let resolved = project.resolvedPage(project[loc])
            for t in times.prefix(12) {
                var frame = assets.editFrame(resolved, time: max(0, t))
                frame.editing = false
                let img = StageRenderer.image(frame, size: CGSize(width: safeTileW, height: safeTileH), stretch: true)
                tiles.append((String(format: "%@ · %.2fs", resolved.name, t), img))
            }
        } else {
            // Mode A: multi-slide contact sheet
            let allPages = project.pages
            let selectedPages: [(Int, StagePage)]
            if let slideIDs, !slideIDs.isEmpty {
                selectedPages = slideIDs.prefix(12).compactMap { id in
                    guard let idx = allPages.firstIndex(where: { $0.id == id }) else { return nil }
                    return (idx + 1, allPages[idx])
                }
            } else {
                selectedPages = Array(allPages.enumerated().prefix(12)).map { ($0.offset + 1, $0.element) }
            }
            guard !selectedPages.isEmpty else {
                throw AgentError.notFound(L("没有可渲染的页面。", "No slides available to render."))
            }
            for (number, raw) in selectedPages {
                let resolved = project.resolvedPage(raw)
                var frame = assets.editFrame(resolved, time: 0)
                frame.editing = false
                let img = StageRenderer.image(frame, size: CGSize(width: safeTileW, height: safeTileH), stretch: true)
                tiles.append((String(format: "%02d · %@", number, raw.name), img))
            }
        }

        let cols = max(1, min(4, min(columns, tiles.count)))
        let rows = Int(ceil(Double(tiles.count) / Double(cols)))
        let sheetW = pad + cols * (safeTileW + pad)
        let sheetH = pad + rows * (safeTileH + labelH + pad)
        let bitmap = StageRenderer.makeBitmap(size: CGSize(width: sheetW, height: sheetH))
        guard let ctx = NSGraphicsContext(bitmapImageRep: bitmap) else {
            throw AgentError.io(L("无法创建拼版绘图上下文。", "Unable to create storyboard graphics context."))
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let cg = ctx.cgContext
        cg.setFillColor(NSColor(srgbRed: 0.08, green: 0.09, blue: 0.12, alpha: 1).cgColor)
        cg.fill(CGRect(x: 0, y: 0, width: sheetW, height: sheetH))

        for (i, tile) in tiles.enumerated() {
            let col = i % cols
            let row = i / cols
            let x = CGFloat(pad + col * (safeTileW + pad))
            let yTop = CGFloat(pad + row * (safeTileH + labelH + pad))
            let yFlipped = CGFloat(sheetH) - yTop - CGFloat(safeTileH)
            tile.image.draw(in: CGRect(x: x, y: yFlipped, width: CGFloat(safeTileW), height: CGFloat(safeTileH)))

            let borderRect = CGRect(x: x, y: yFlipped, width: CGFloat(safeTileW), height: CGFloat(safeTileH))
            cg.setStrokeColor(NSColor(white: 1, alpha: 0.2).cgColor)
            cg.setLineWidth(1)
            cg.stroke(borderRect)

            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 16, weight: .medium),
                .foregroundColor: NSColor(white: 0.92, alpha: 1)
            ]
            (tile.label as NSString).draw(
                in: CGRect(x: x + 4, y: yFlipped - CGFloat(labelH) + 6, width: CGFloat(safeTileW) - 8, height: 24),
                withAttributes: attrs
            )
        }
        NSGraphicsContext.restoreGraphicsState()
        _ = overlays
        return try savePNG(bitmap, prefix: "storyboard")
    }

    private static func drawOverlays(_ overlays: Set<String>, guides: StageGuideSettings, page: StagePage, in cg: CGContext) {
        let stage = StageRenderer.nativeRect
        if overlays.contains("safeArea") {
            cg.saveGState()
            cg.setStrokeColor(NSColor.white.withAlphaComponent(0.75).cgColor)
            cg.setLineWidth(2)
            cg.setLineDash(phase: 0, lengths: [14, 10])
            cg.stroke(CGRect(x: 128, y: 40, width: 2304, height: 720))

            cg.setStrokeColor(NSColor.systemAmberFallback.cgColor)
            cg.setLineDash(phase: 0, lengths: [10, 10])
            cg.stroke(CGRect(x: 256, y: 80, width: 2048, height: 640))
            if guides.edgeMask.hasAny {
                let l = stage.width * guides.edgeMask.left / 100
                let r = stage.width * guides.edgeMask.right / 100
                let t = stage.height * guides.edgeMask.top / 100
                let b = stage.height * guides.edgeMask.bottom / 100
                cg.setFillColor(NSColor.systemRed.withAlphaComponent(0.24).cgColor)
                cg.fill(CGRect(x: 0, y: 0, width: l, height: stage.height))
                cg.fill(CGRect(x: stage.width - r, y: 0, width: r, height: stage.height))
                cg.fill(CGRect(x: l, y: 0, width: max(0, stage.width - l - r), height: t))
                cg.fill(CGRect(x: l, y: stage.height - b, width: max(0, stage.width - l - r), height: b))
            }
            cg.restoreGState()
        }
        if overlays.contains("grid") {
            cg.saveGState()
            cg.setStrokeColor(NSColor.systemCyan.withAlphaComponent(0.55).cgColor)
            cg.setLineWidth(1.5)
            cg.setLineDash(phase: 0, lengths: [10, 8])
            for frac in [1.0 / 3.0, 2.0 / 3.0] {
                cg.move(to: CGPoint(x: stage.width * frac, y: 0))
                cg.addLine(to: CGPoint(x: stage.width * frac, y: stage.height))
                cg.move(to: CGPoint(x: 0, y: stage.height * frac))
                cg.addLine(to: CGPoint(x: stage.width, y: stage.height * frac))
            }
            cg.strokePath()
            cg.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.65).cgColor)
            cg.move(to: CGPoint(x: stage.midX, y: 0)); cg.addLine(to: CGPoint(x: stage.midX, y: stage.height))
            cg.move(to: CGPoint(x: 0, y: stage.midY)); cg.addLine(to: CGPoint(x: stage.width, y: stage.midY))
            cg.strokePath()
            cg.restoreGState()
        }
        if overlays.contains("layerBounds") {
            for (index, layer) in page.layers.enumerated() where !layer.hidden && !layer.kind.isAudio {
                let rect = CanvasGeometry.extent(layer.transform)
                cg.saveGState()
                cg.setStrokeColor(NSColor.systemGreen.withAlphaComponent(0.85).cgColor)
                cg.setLineWidth(2.5)
                cg.stroke(rect)
                let label = "#\(index + 1) \(layer.name)"
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 22, weight: .bold),
                    .foregroundColor: NSColor.black
                ]
                let size = (label as NSString).size(withAttributes: attrs)
                let badge = CGRect(x: max(2, rect.minX), y: max(2, rect.minY), width: min(rect.width, size.width + 18), height: size.height + 6)
                cg.setFillColor(NSColor.systemGreen.withAlphaComponent(0.9).cgColor)
                cg.fill(badge)
                (label as NSString).draw(in: badge.insetBy(dx: 8, dy: 2), withAttributes: attrs)
                cg.restoreGState()
            }
        }
    }

    private static func rescale(_ source: NSImage, to size: CGSize) -> NSImage {
        let bitmap = StageRenderer.makeBitmap(size: size)
        guard let ctx = NSGraphicsContext(bitmapImageRep: bitmap) else { return source }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        source.draw(in: CGRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: size)
        out.addRepresentation(bitmap)
        return out
    }

    private static func savePNG(_ bitmap: NSBitmapImageRep, prefix: String) throws -> AgentRenderOutput {
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw AgentError.io(L("PNG 编码失败。", "Failed to encode PNG output."))
        }
        let dir = try AgentFormatting.tempDirectory(subfolder: "renders")
        let url = dir.appendingPathComponent("\(prefix)-\(UUID().uuidString.prefix(8)).png")
        try png.write(to: url, options: .atomic)
        return AgentRenderOutput(fileURL: url, width: bitmap.pixelsWide, height: bitmap.pixelsHigh, pngData: png)
    }
}

private extension NSColor {
    static var systemAmberFallback: NSColor {
        NSColor(srgbRed: 1.0, green: 0.72, blue: 0.18, alpha: 0.85)
    }
}
