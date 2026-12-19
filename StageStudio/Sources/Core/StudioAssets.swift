import AppKit
import AVFoundation
import AudioToolbox

/// 文档工作副本和只读预览缓存分离，撤销不依赖原始文件仍在原位置。
final class StudioAssets {
    let store: PackageStore
    private var images: [UUID: NSImage] = [:]
    // 只保留邻近页的已解码静图。原始矢量及全分辨率图仍在工作池，编辑和导出不会丢失精度。
    private let decoded = NSCache<NSUUID, NSImage>()
    private var videoPosters: [UUID: CGImage] = [:]
    private var previews: [UUID: (StagePage, NSImage)] = [:]
    private(set) var durations: [UUID: Double] = [:]
    private var imageFailures: Set<UUID> = []
    private var videoFailures: Set<UUID> = []

    init(store: PackageStore) { self.store = store; decoded.totalCostLimit = 160*1024*1024 }
    private func decodedSize(_ source: NSImage) -> CGSize? {
        let w = Double(source.size.width), h = Double(source.size.height)
        guard w.isFinite, h.isFinite, w > 0, h > 0 else { return nil }
        let k = min(2,3840/w,2160/h)
        return CGSize(width:max(1,(w*k).rounded()),height:max(1,(h*k).rounded()))
    }
    func preparedImage(_ id: UUID) -> NSImage? {
        if let ready = decoded.object(forKey:id as NSUUID) { return ready }
        guard let source = image(id), let size = decodedSize(source) else { return nil }
        // 强制完成光栅化，备用画面切入当帧不读盘。对小矢量图保留两倍像素。
        let bitmap = StageRenderer.makeBitmap(size:size)
        guard let graphics = NSGraphicsContext(bitmapImageRep:bitmap) else { return source }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        graphics.cgContext.clear(CGRect(origin:.zero,size:size))
        source.draw(in:CGRect(origin:.zero,size:size),from:.zero,operation:.copy,fraction:1,respectFlipped:true,hints:[.interpolation:NSImageInterpolation.high])
        NSGraphicsContext.restoreGraphicsState()
        let ready = NSImage(size:source.size); bitmap.size = source.size; ready.addRepresentation(bitmap)
        decoded.setObject(ready,forKey:id as NSUUID,cost:bitmap.pixelsHigh*bitmap.bytesPerRow)
        return ready
    }
    private func imageIDs(_ page: StagePage) -> Set<UUID> {
        var ids = Set(page.layers.filter { $0.kind == .image && !$0.hidden }.compactMap(\.assetID))
        if let game = page.game {
            ids.formUnion(game.allImageIDs)
            ids.formUnion(game.policies.values.compactMap(\.pictureID))
            // 长序列按需载入，不在一次翻页时解码数百帧。
            ids.formUnion(game.visuals?.objects.compactMap { $0.frames.first } ?? [])
        }
        return ids
    }
    func warmImages(_ page: StagePage) {
        for id in imageIDs(page) { _ = preparedImage(id) }
    }

    /// 放映前在当前页、下一页之外再看几页。仅预取静图和游戏首帧，不启动音视频。
    /// 限制额外体积、件数和开始新任务的时间，长演出仍按相邻页预载。
    @discardableResult
    func warmNearbyImages(_ pages: ArraySlice<StagePage>, byteLimit: Int = 64 * 1024 * 1024,
                          timeLimit: TimeInterval = 0.45) -> Int {
        let deadline = ProcessInfo.processInfo.systemUptime + timeLimit
        var remaining = byteLimit, count = 0
        for page in pages.prefix(4) {
            let ids = imageIDs(page)
            for id in ids {
                guard remaining > 0, count < 32, ProcessInfo.processInfo.systemUptime < deadline else { return count }
                guard decoded.object(forKey:id as NSUUID) == nil,
                      let source = image(id), let size = decodedSize(source) else { continue }
                let cost = Int(size.width) * Int(size.height) * 4
                guard cost <= remaining, preparedImage(id) != nil else { continue }
                remaining -= cost
                count += 1
            }
            // 游戏首帧还需要展开分谱和字形。让首次开销留在开演前，避免挤占上一页的转场。
            let previewBytes = 960 * 300 * 4
            if page.game != nil, remaining >= previewBytes, ProcessInfo.processInfo.systemUptime < deadline,
               !page.layers.contains(where: { $0.kind == .video }),
               ids.allSatisfy({ decoded.object(forKey:$0 as NSUUID) != nil }) {
                _ = nextFrame(page)
                remaining -= previewBytes
            }
        }
        return count
    }
    func url(_ id: UUID) -> URL? { store.url(for: id) }
    func image(_ id: UUID) -> NSImage? {
        if let cached = images[id] { return cached }
        guard !imageFailures.contains(id), let source = url(id), let image = NSImage(contentsOf: source),
              image.isValid, image.size.width > 0, image.size.height > 0 else {
            imageFailures.insert(id)
            return nil
        }
        images[id] = image
        return image
    }
    func poster(_ id: UUID) -> CGImage? {
        if let cached = videoPosters[id] { return cached }
        guard !videoFailures.contains(id), let source = url(id) else { return nil }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: source))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = .init(width: 2560, height: 1600)
        guard let frame = try? generator.copyCGImage(at: .zero, actualTime: nil) else {
            videoFailures.insert(id); return nil
        }
        videoPosters[id] = frame
        return frame
    }
    func duration(_ id: UUID) -> Double? {
        if let length = durations[id] { return length }
        guard let source = url(id) else { return nil }
        let measured = Self.length(source)
        if let measured { durations[id] = measured }
        return measured
    }
    func prime(_ project: StageProject) {
        for layer in project.pages.flatMap(\.layers) {
            guard let asset = layer.assetID else { continue }
            if layer.kind.isMedia { _ = duration(asset) }
        }
    }
    static func length(_ source: URL) -> Double? {
        // 影片原声可能迟入或提前结束，音频文件的帧数不能决定整段画面的长度。
        if ResourceKind(filename: source.lastPathComponent) != .video {
            if let file = try? AVAudioFile(forReading: source), file.processingFormat.sampleRate > 0 {
                let value = Double(file.length) / file.processingFormat.sampleRate
                if value.isFinite && value > 0 { return value }
            }
            var reference: AudioFileID?
            if AudioFileOpenURL(source as CFURL, .readPermission, 0, &reference) == noErr, let reference {
                defer { AudioFileClose(reference) }
                var bytes = UInt32(MemoryLayout<Double>.size)
                var value: Double = 0
                if AudioFileGetProperty(reference, kAudioFilePropertyEstimatedDuration, &bytes, &value) == noErr,
                   value.isFinite, value > 0 { return value }
            }
        }
        // 即使视频没有独立的音轨，也从容器读取实际时长。超时只废弃本次读数。
        final class Length: @unchecked Sendable {
            let ready = DispatchSemaphore(value:0)
            var value = 0.0
        }
        let result = Length(), asset = AVURLAsset(url:source)
        let task = Task.detached(priority:.userInitiated) {
            result.value = (try? await asset.load(.duration).seconds) ?? 0
            result.ready.signal()
        }
        guard result.ready.wait(timeout:.now()+8) == .success else { task.cancel(); asset.cancelLoading(); return nil }
        let value = result.value
        return value.isFinite && value > 0 ? value : nil
    }
    func importFile(_ source: URL, as kind: LayerKind) throws -> StudioAsset {
        let asset = try store.ingest(source)
        switch kind {
        case .image:
            guard image(asset.id) != nil else { throw StudioError.invalid(L("无法读取图片「\(asset.name)」。", "Can’t read the image “\(asset.name)”.")) }
        case .video:
            guard duration(asset.id) != nil, poster(asset.id) != nil else { throw StudioError.invalid(L("无法读取视频首帧，请检查编码与文件。", "Can’t read the first frame. Check the video file and codec.")) }
        case .music, .sound:
            guard duration(asset.id) != nil, let local = url(asset.id) else { throw StudioError.invalid(L("音频无法解码或长度为零。", "The audio is empty or can’t be decoded.")) }
            _ = try MediaDeck.decode(local)
        case .game, .text, .visualizer: throw StudioError.invalid(L("此图层不接受文件。", "This layer doesn’t accept files."))
        }
        return asset
    }
    func musicDuration(on page: StagePage) -> Double? {
        page.musicLayer?.assetID.flatMap(duration)
    }
    func gameContext(_ page: StagePage) -> GameContext {
        GameContext(musicDuration: musicDuration(on: page), image: { [weak self] in self?.preparedImage($0) })
    }

    func editFrame(_ page: StagePage, time: Double = 0, event: String? = nil, eventTime: Double = 0, selectedPlayer: Int = 0, state: String? = nil) -> RenderFrame {
        var frame = RenderFrame(page: page, time: time, editing: true)
        frame.image = { [weak self] in self?.image($0) }
        frame.video = { [weak self] id in
            guard let asset = page.layers.first(where: { $0.id == id })?.assetID else { return nil }
            return self?.poster(asset)
        }
        if let game = page.game {
            if let module = GameRegistry.standard.module(game.typeID), game.dataVersion <= module.version {
                var context = gameContext(page)
                context.selectedPlayer = selectedPlayer; context.previewState = state
                frame.drawGame = module.illustration(game, context: context, event: event, time: eventTime)
            } else {
                frame.drawGame = { _ in
                    GameTypography.center(L("暂未安装此游戏类型", "Game type not installed"), y: 295, size: 72, color: .white)
                    GameTypography.center(game.typeID, y: 425, size: 34, color: .lightGray)
                }
            }
        }
        return frame
    }
    private var startingFrames: [UUID: (StagePage, NSImage)] = [:]
    // 缩略图可能包含本地化的占位提示。切换语言不清除已解码的舞台素材。
    func clearPreviewFrames() {
        startingFrames.removeAll(keepingCapacity: true)
        previews.removeAll(keepingCapacity: true)
    }
    /// 演讲者视图使用运行时的 0 秒画面。只创建绘图快照，不启动媒体、声音或输入。
    func nextFrame(_ page: StagePage) -> NSImage {
        if let (stored, image) = startingFrames[page.id], stored == page { return image }
        var frame = editFrame(AnimationTriggerState.preview(page, at: 0, musicDuration: musicDuration(on: page)))
        frame.image = { [weak self] in self?.preparedImage($0) }
        frame.editing = false
        if let game = page.game, let module = GameRegistry.standard.module(game.typeID), game.dataVersion <= module.version,
           let run = try? module.run(game, context: gameContext(page), local: false) {
            run.runtime.advance(to: run.startTime)
            frame.drawGame = run.runtime.presentation.draw
        }
        let image = StageRenderer.image(frame, width: 960)
        if startingFrames.count >= 24 { startingFrames.removeAll(keepingCapacity: true) }
        startingFrames[page.id] = (page, image)
        return image
    }
    func thumbnail(_ page: StagePage) -> NSImage {
        if let (saved, preview) = previews[page.id], saved == page { return preview }
        let preview = StageRenderer.image(editFrame(page), width: 480)
        if previews.count > 160 { previews.removeAll(keepingCapacity: true) }
        previews[page.id] = (page, preview)
        return preview
    }
}
enum StudioResources {
    static var root: URL {
        if let folder = Bundle.main.resourceURL, FileManager.default.fileExists(atPath: folder.appendingPathComponent("Artwork/overture.svg").path) { return folder }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("StageStudio/Resources")
    }
    static func artwork(_ name: String) -> URL { root.appendingPathComponent("Artwork/\(name).svg") }
    static func media(_ path: String) -> URL {
        let packed = root.appendingPathComponent(path)
        if FileManager.default.fileExists(atPath: packed.path) { return packed }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("tmp/studio/media").appendingPathComponent(packed.lastPathComponent)
    }
    static var music: URL { media("Music/rhythm-hotpot.wav") }
    static var overture: URL { media("Music/overture.wav") }
    static var nocturne: URL { media("Movies/nocturne.mp4") }
}
