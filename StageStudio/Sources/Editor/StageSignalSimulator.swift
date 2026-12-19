import AppKit
import SwiftUI

enum StageSignalSimulation: String, CaseIterable, Identifiable {
    case standard
    case stretch1080p
    case theatreDistance

    var id: String { rawValue }
    var title: String {
        switch self {
        case .standard: return L("标准高清画布", "Standard HD")
        case .stretch1080p: return L("模拟 1080p 横向预压缩 → 32:10", "Simulate 1080p Squeeze → 32:10")
        case .theatreDistance: return L("模拟剧场后排远距视角", "Simulate Rear-Seat Distance")
        }
    }
    var shortTitle: String {
        switch self {
        case .standard: return L("标准", "HD")
        case .stretch1080p: return L("1080p压缩", "1080p")
        case .theatreDistance: return L("后排远距", "Distance")
        }
    }
}

/// 仅用于编辑器画布检视投影压缩或后排对比度损耗，不影响输出。
enum StageSignalSimulator {
    static func process(_ image: NSImage, mode: StageSignalSimulation) -> NSImage {
        guard mode != .standard, image.size.width > 0, image.size.height > 0 else { return image }
        let targetWidth: Int
        let targetHeight: Int
        switch mode {
        case .standard: return image
        case .stretch1080p:
            // Resample to the actual signal raster, then restore the stage aspect ratio for display.
            targetWidth = 1920
            targetHeight = 1080
        case .theatreDistance:
            targetWidth = 640
            targetHeight = 200
        }
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: targetWidth, pixelsHigh: targetHeight,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: targetWidth * 4, bitsPerPixel: 32) else {
            return image
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .medium
        image.draw(in: NSRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: image.size)
        out.addRepresentation(rep)
        return out
    }
}
