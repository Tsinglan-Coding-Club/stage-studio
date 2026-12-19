import CoreGraphics
import Darwin
import Foundation

@MainActor func runV15VisualizerTests() throws {
    // 1. VisualizerConfig Codable round-trip & v1.4 StageLayer backwards compatibility
    do {
        var config = VisualizerConfig()
        config.style = .beatPulseRing
        config.barCount = 24
        config.smoothing = 0.65
        config.primaryHex = "#22D3EE"
        config.secondaryHex = "#A78BFA"
        config.gain = 1.4
        config.reactiveToBeats = true
        config.externalSource = VisualizerExternalSource(socketPath: "/tmp/ss-test.sock", idleTimeout: 1.5, fallback: .idleAnimation)

        var layer = StageLayer(kind: .visualizer, name: "主频谱")
        layer.visualizer = config
        let encoded = try JSONEncoder().encode(layer)
        let decoded = try JSONDecoder().decode(StageLayer.self, from: encoded)
        try expect(decoded.kind == .visualizer && decoded.visualizer == config, "可视化图层配置往返编解码一致")

        // Simulate v1.4 JSON (text layer missing `visualizer` key)
        var obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(StageLayer(kind: .text, name: "旧版文字"))) as! [String: Any]
        obj.removeValue(forKey: "visualizer")
        let legacyData = try JSONSerialization.data(withJSONObject: obj)
        let legacyLayer = try JSONDecoder().decode(StageLayer.self, from: legacyData)
        try expect(legacyLayer.visualizer == nil, "v1.4 旧版图层缺少 visualizer 字段时安全解码为 nil")

        // Verify sourceTrackID remap on StagePage.copied()
        var music = StageLayer(kind: .music, name: "伴奏")
        music.assetID = UUID()
        var vis = StageLayer(kind: .visualizer, name: "可视化")
        vis.visualizer = VisualizerConfig()
        vis.visualizer?.sourceTrackID = music.id
        let page = StagePage(name: "同屏页", layers: [music, vis])
        let copied = page.copied()
        let copiedMusic = copied.layers[0]
        let copiedVis = copied.layers[1]
        try expect(copiedVis.visualizer?.sourceTrackID == copiedMusic.id && copiedMusic.id != music.id, "复制页面时重映射 visualizer.sourceTrackID")
    }

    // 2. AudioSpectrumAnalyzer FFT peak detection on synthetic sine waves (440 Hz vs 1 kHz)
    do {
        let sampleRate = 48000.0
        let count = 8192
        func sineSamples(freq: Double) -> [Float] {
            (0..<count).map { i in Float(sin(2.0 * .pi * freq * Double(i) / sampleRate)) }
        }
        let lowAnalyzer = AudioSpectrumAnalyzer(samples: sineSamples(freq: 440.0), sampleRate: sampleRate, bandCount: 32)
        let highAnalyzer = AudioSpectrumAnalyzer(samples: sineSamples(freq: 2000.0), sampleRate: sampleRate, bandCount: 32)
        let lowSnap = lowAnalyzer.snapshot(at: 0.05, smoothing: 0, gain: 1.0)
        let highSnap = highAnalyzer.snapshot(at: 0.05, smoothing: 0, gain: 1.0)

        try expect(lowSnap.bands.count == 32 && highSnap.bands.count == 32, "输出 32 个对数频段")
        try expect(lowSnap.rms > 0.3 && highSnap.rms > 0.3, "正弦波具有非零 RMS 能量")
        let lowPeak = lowSnap.bands.enumerated().max(by: { $0.element < $1.element })?.offset ?? -1
        let highPeak = highSnap.bands.enumerated().max(by: { $0.element < $1.element })?.offset ?? -1
        try expect(lowPeak >= 0 && highPeak > lowPeak, "2kHz 峰值频段索引高于 440Hz（\(highPeak) > \(lowPeak)）")

        let silent = AudioSpectrumSnapshot.silent(bandCount: 16)
        try expect(silent.bands.count == 16 && silent.rms == 0 && silent.peak == 0, "静默快照工厂正确")
    }

    // 3. ExternalFrameReceiver encodeFrame + local Unix socket round-trip + idle fallback + cleanup
    do {
        let socketPath = "/tmp/ss-vis-\(getpid())-\(Int.random(in: 1000...9999)).sock"
        let receiver = ExternalFrameReceiver()
        defer { receiver.stop() }
        try receiver.start(socketPath: socketPath)
        try expect(FileManager.default.fileExists(atPath: socketPath), "启动后创建本地 Unix 套接字文件")

        let width = 4, height = 4
        var bgra = Data(capacity: width * height * 4)
        for _ in 0..<(width * height) {
            bgra.append(contentsOf: [0x20, 0x80, 0xF0, 0xFF]) // B, G, R, A
        }
        guard let packet = ExternalFrameReceiver.encodeFrame(width: width, height: height, bgraData: bgra) else {
            throw StudioError.invalid("encodeFrame 返回 nil")
        }

        // Send framed packet over AF_UNIX stream socket
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        try expect(fd >= 0, "创建本地客户端 Unix 套接字")
        defer { close(fd) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let utf8 = Array(socketPath.utf8)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            let raw = UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: UInt8.self)
            for (idx, byte) in utf8.enumerated() { raw[idx] = byte }
            raw[utf8.count] = 0
        }
        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let connResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, addrLen)
            }
        }
        try expect(connResult == 0, "连接到本地可视化 Unix 套接字成功")
        let written = packet.withUnsafeBytes { raw in
            send(fd, raw.baseAddress, raw.count, 0)
        }
        try expect(written == packet.count, "发送完整 BGRA 帧头与像素负载")

        var received: CGImage?
        let deadline = ProcessInfo.processInfo.systemUptime + 1.5
        while ProcessInfo.processInfo.systemUptime < deadline {
            if let img = receiver.latestFrame(idleTimeout: 2.0) { received = img; break }
            Thread.sleep(forTimeInterval: 0.02)
        }
        try expect(received?.width == width && received?.height == height, "接收到尺寸匹配的 CGImage 外部帧")
        try expect(receiver.status(idleTimeout: 2.0) == .receiving, "收帧期间状态为 receiving")
        // Idle timeout fallback
        Thread.sleep(forTimeInterval: 0.16)
        try expect(receiver.latestFrame(idleTimeout: 0.1) == nil, "超过 idleTimeout 后自动回退为 nil")
        try expect(receiver.status(idleTimeout: 0.1) == .fallback, "超时后状态切换为 fallback")

        receiver.stop()
        try expect(!FileManager.default.fileExists(atPath: socketPath), "停止时自动清理 Unix 套接字文件")
    }

    // 4. VisualizerRenderer.draw offscreen rendering across all 4 styles
    do {
        let width = 160, height = 80
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        let bands = (0..<32).map { i -> Float in 0.25 + 0.7 * Float(i % 4 == 0 ? 1.0 : 0.45) }
        let snap = AudioSpectrumSnapshot(bands: bands, rms: 0.55, peak: 0.9, beatPulse: 0.8)

        var extData = Data(capacity: 8 * 8 * 4)
        for _ in 0..<(8 * 8) { extData.append(contentsOf: [0xFF, 0xCC, 0x22, 0xFF]) }
        let extImage = ExternalFrameReceiver.makeCGImage(width: 8, height: 8, bgraBytes: extData)

        for style in VisualizerStyle.allCases {
            guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw StudioError.invalid("无法创建离屏 CGContext")
            }
            ctx.clear(rect)
            ctx.translateBy(x: 0, y: CGFloat(height))
            ctx.scaleBy(x: 1, y: -1)
            var config = VisualizerConfig()
            config.style = style
            config.barCount = 24
            config.primaryHex = "#38BDF8"
            config.secondaryHex = "#F472B6"
            VisualizerRenderer.draw(config: config, snapshot: snap, externalFrame: style == .externalFeed ? extImage : nil,
                                    time: 1.25, in: rect, context: ctx)
            guard let raw = ctx.data else { throw StudioError.invalid("无法读取像素缓冲") }
            let pixels = raw.bindMemory(to: UInt8.self, capacity: width * height * 4)
            var nonZero = 0
            for idx in stride(from: 3, to: width * height * 4, by: 4) where pixels[idx] > 0 {
                nonZero += 1
            }
            try expect(nonZero > 20, "可视化样式 \(style.rawValue) 离屏绘制输出非空像素（\(nonZero)）")
        }
    }
}
