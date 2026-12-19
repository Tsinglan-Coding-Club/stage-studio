import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let source = URL(fileURLWithPath: CommandLine.arguments[2])
guard let image = NSImage(contentsOf: source) else { fatalError("应用图标不可读取") }
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let pixels = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try rep.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(name))
    }
}

// 无窗口服务的构建机也可以直接写入标准 ICNS PNG 表示。
func pack(_ code: String, _ data: Data) -> Data {
    var output = Data(code.utf8)
    var n = UInt32(data.count + 8).bigEndian
    withUnsafeBytes(of: &n) { output.append(contentsOf: $0) }
    output.append(data)
    return output
}
var payload = Data()
for (type, icon) in [("icp4","16x16"), ("icp5","32x32"), ("icp6","32x32@2x"), ("ic07","128x128"),
                     ("ic08","256x256"), ("ic09","512x512"), ("ic10","512x512@2x"), ("ic11","16x16@2x"),
                     ("ic12","32x32@2x"), ("ic13","128x128@2x"), ("ic14","256x256@2x")] {
    let data = try Data(contentsOf: root.appendingPathComponent("icon_\(icon).png"))
    payload.append(pack(type, data))
}
let destination = URL(fileURLWithPath: CommandLine.arguments[3])
try pack("icns", payload).write(to: destination)
guard NSImage(contentsOf: destination)?.isValid == true else { fatalError("无法读取生成的应用图标") }
