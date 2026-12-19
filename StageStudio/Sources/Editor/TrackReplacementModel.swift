import Foundation
import AVFoundation

/// 历史随文档保存；原页快照只用于恢复，不修改源文件。
struct TrackReplacementRecord: Codable, Equatable, Identifiable {
    var id = UUID()
    var date = Date()
    var title: String
    var before: [StagePage]
    var after: [StagePage]
    var referencedAssets: Set<UUID> { before.reduce(into: Set<UUID>()) { $0.formUnion($1.assetIDs) }.union(after.reduce(into: Set<UUID>()) { $0.formUnion($1.assetIDs) }) }
    func canRevert(in project: StageProject) -> Bool {
        after.allSatisfy { expected in project.pages.contains(expected) }
    }
}
struct TrackReplacementCandidate: Sendable {
    var url: URL
    var duration: Double
    var peaks: [Float]
    var sha256: String

    func copyVerified(to store: PackageStore) throws -> StudioAsset {
        try Task.checkCancellation()
        let asset = try store.ingest(url)
        guard asset.sha256 == sha256, let local = store.url(for: asset.id) else {
            throw StudioError.invalid(L("文件在试听后已变更。请重新选择文件，再核对波形。", "The file changed after preview. Select it again and check the waveform."))
        }
        try Task.checkCancellation()
        _ = try MediaDeck.decode(local)
        return asset
    }

    static func read(_ url: URL) throws -> Self {
        let digest = try PackageStore.digest(url)
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate
        guard rate > 0, file.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8192) else { throw StudioError.invalid(L("音频无法解码或长度为零。", "The audio is empty or could not be decoded.")) }
        let bucket = max(1, (Int(file.length) + 3199) / 3200)
        var peaks: [Float] = [], peak: Float = 0, count = 0
        let channels = Int(file.processingFormat.channelCount)
        while file.framePosition < file.length {
            try Task.checkCancellation()
            try file.read(into: buffer, frameCount: 8192)
            guard buffer.frameLength > 0, let data = buffer.floatChannelData else { throw StudioError.invalid(L("音频采样格式无法解码。", "The audio sample format could not be decoded.")) }
            for i in 0..<Int(buffer.frameLength) {
                for c in 0..<channels { peak = max(peak, abs(data[c][i])) }
                count += 1
                if count >= bucket { peaks.append(peak); peak = 0; count = 0 }
            }
        }
        if count > 0 { peaks.append(peak) }
        return Self(url: url, duration: Double(file.length) / rate, peaks: peaks, sha256: digest)
    }
}
enum TrackReplacementPlan {
    static func pages(in project: StageProject, pageID: UUID, layerID: UUID, shared: Bool) -> [StagePage] {
        guard let page = project.pages.first(where: { $0.id == pageID }), let layer = page.layers.first(where: { $0.id == layerID }) else { return [] }
        guard shared, let asset = layer.assetID else { return [page] }
        return project.pages.filter { $0.layers.contains { $0.assetID == asset && $0.kind == .music } }
    }
    static func conflicts(page: StagePage, layer: StageLayer, duration: Double) -> [String] {
        var errors: [String] = []
        if layer.trimStart >= duration { errors.append(L("\(page.name) · \(layer.name)：入点超出曲尾", "\(page.name) · \(layer.name) — The in point is at or beyond the end of the track.")) }
        if !layer.loop && layer.duration > 0 && layer.trimStart + layer.duration > duration + 0.001 { errors.append(L("\(page.name) · \(layer.name)：播放段超出曲尾", "\(page.name) · \(layer.name) — Playback extends past the end of the track.")) }
        if layer.loop {
            let start = layer.loopStart ?? layer.trimStart, end = layer.loopEnd ?? duration
            if start < layer.trimStart { errors.append(L("\(page.name)：循环起点早于播放入点", "\(page.name) — The loop starts before the in point.")) }
            if end > duration { errors.append(L("\(page.name)：循环终点超出曲尾", "\(page.name) — The loop ends past the end of the track.")) }
            if start >= end { errors.append(L("\(page.name)：循环终点须晚于起点", "\(page.name) — The loop must end after it starts.")) }
        }
        if (page.advanceTrackID ?? page.musicLayer?.id) == layer.id && page.advance == .musicPosition && page.advanceAt > duration {
            errors.append(L("\(page.name)：自动翻页标记 \(page.advanceAt) 秒超出曲尾", "\(page.name) — The auto-advance marker at \(page.advanceAt) s is past the end of the track."))
        }
        return errors
    }
}

struct TrackReplacementIssue {
    let pageID: UUID
    let layerID: UUID
    let message: String
}

/// 共享引用只同步文件。首拍、分谱、循环和局长属于当前选中的音轨与游戏副本。
struct TrackReplacementDraft: Equatable {
    enum Mode: String, CaseIterable {
        case version = "同曲换版本", keep = "换曲保留谱", rebuild = "换曲重写谱"

        var title: String {
            switch self {
            case .version: return L(rawValue, "New Version")
            case .keep: return L(rawValue, "Keep Score")
            case .rebuild: return L(rawValue, "New Score")
            }
        }
    }
    var mode = Mode.version
    var shared = false
    var firstBeat = 0.0
    /// 普通音乐没有游戏速度图。旧文稿可不指定 BPM，直到手动设置或采用分析结果。
    var trackBPM: Double?
    var wholeSong = false
    var loop = false
    var loopCount = 0
    var loopStart = 0.0
    var loopEnd: Double?
    var tempo: ReplacementTempo?
    private var preservedTempo: ReplacementTempo?

    init() {}
    init(page: StagePage, layer: StageLayer) {
        firstBeat = layer.musicFirstBeat ?? 0
        trackBPM = layer.musicBPM
        if layer.id == page.musicLayer?.id, let game = page.game, let module = GameRegistry.standard.module(game.typeID) {
            firstBeat = module.musicFirstBeat(game)
            wholeSong = module.musicUsesWholeSong(game)
            tempo = ReplacementTempo(game)
        }
        loop = layer.loop
        loopCount = layer.loopCount
        loopStart = layer.loopStart ?? layer.trimStart
        loopEnd = layer.loopEnd
    }

    var initialBPM: Double? {
        guard let tempo else { return trackBPM }
        if let point = tempo.points.first, point.beat == 0 { return point.bpm }
        return tempo.bpm
    }
    private var offsetSeconds: Double { mode == .rebuild ? 0 : (tempo?.offsetMS ?? 0) / 1000 }
    var absoluteFirstBeat: Double {
        get { firstBeat + offsetSeconds }
        set {
            guard newValue != absoluteFirstBeat else { return }
            // 手动移动尽量保留旧微调。若会把基础首拍推到文件开头之前，改存绝对位置。
            if newValue < offsetSeconds { tempo?.offsetMS = 0 }
            firstBeat = newValue - offsetSeconds
        }
    }

    mutating func selectMode(_ newMode: Mode) {
        guard newMode != mode else { return }
        let absolute = absoluteFirstBeat
        if newMode == .rebuild {
            preservedTempo = tempo
            tempo?.points = []
        } else if mode == .rebuild {
            tempo = preservedTempo ?? tempo
            preservedTempo = nil
        }
        mode = newMode
        absoluteFirstBeat = absolute
    }

    mutating func adopt(_ suggestion: ScoreBeatSuggestion, use: ScoreBeatSuggestion.Use) {
        firstBeat = suggestion.firstBeat
        // 重写后切回保留谱时，首拍仍是已采用的文件绝对位置。
        preservedTempo?.offsetMS = 0
        tempo?.offsetMS = 0
        guard use == .fixedTempo else { return }
        if tempo == nil { trackBPM = suggestion.bpm }
        else {
            tempo?.bpm = suggestion.bpm
            tempo?.points = []
        }
    }

    func targets(_ page: StagePage, selected: StageLayer) -> [StageLayer] {
        page.layers.filter { $0.id == selected.id || (shared && selected.assetID != nil && $0.kind == .music && $0.assetID == selected.assetID) }
    }

    func revised(_ page: StagePage, selected: StageLayer, assetID: UUID?) throws -> StagePage {
        var result = page
        for target in targets(page, selected: selected) {
            guard let i = result.layers.firstIndex(where: { $0.id == target.id }) else { continue }
            result.layers[i].assetID = assetID
            guard target.id == selected.id else { continue }
            result.layers[i].musicFirstBeat = absoluteFirstBeat
            result.layers[i].musicBPM = initialBPM
            result.layers[i].loop = loop
            result.layers[i].loopCount = loopCount
            result.layers[i].loopStart = loop ? loopStart : nil
            result.layers[i].loopEnd = loop ? loopEnd : nil
            if page.musicLayer?.id == target.id, let game = page.game {
                let module = try GameRegistry.standard.require(game.typeID)
                let rebuilt = try module.replacingMusic(game, rebuild: mode == .rebuild)
                let timed = try tempo?.apply(to: rebuilt, firstBeat: firstBeat, rebuilding: mode == .rebuild)
                    ?? module.settingMusicFirstBeat(rebuilt, seconds: firstBeat)
                result.game = try module.settingMusicWholeSong(timed, enabled: wholeSong)
            }
        }
        return result
    }

    func issues(pages: [StagePage], selected: StageLayer, duration: Double) -> [TrackReplacementIssue] {
        var issues: [TrackReplacementIssue] = []
        for page in pages {
            do {
                let draft = try revised(page, selected: selected, assetID: selected.assetID)
                for layer in targets(draft, selected: selected) {
                    var messages = TrackReplacementPlan.conflicts(page: draft, layer: layer, duration: duration)
                    if layer.locked { messages.append(L("\(page.name) · \(layer.name) 已锁定，请先解锁或缩小替换范围。", "\(page.name) · \(layer.name) is locked. Unlock it or narrow the replacement scope.")) }
                    if let beat = layer.musicFirstBeat, !(0..<duration).contains(beat),
                       draft.game == nil || draft.musicLayer?.id != layer.id {
                        messages.append(L("\(page.name) · \(layer.name) 首拍须在音频范围内。", "\(page.name) · \(layer.name) — The first beat must fall within the track."))
                    }
                    if let bpm = layer.musicBPM, !(1...1000).contains(bpm) {
                        messages.append(L("\(page.name) · \(layer.name) 速度须在 1–1000 BPM 之间。", "\(page.name) · \(layer.name) — Tempo must be between 1 and 1000 BPM."))
                    }
                    if let game = draft.game {
                        if draft.musicLayer?.id == layer.id {
                            let module = try GameRegistry.standard.require(game.typeID)
                            messages += module.musicReplacementConcerns(game, duration: duration).map { "\(page.name) · \($0)" }
                        }
                        for policy in game.policies.values where policy.timing == .musicMarker &&
                            (policy.markerTrackID ?? draft.musicLayer?.id) == layer.id && policy.markerTime > duration {
                            messages.append(L("\(page.name) · 结算标记 \(policy.markerTime) 秒超出曲尾", "\(page.name) — The outcome marker at \(policy.markerTime) s is past the end of the track."))
                        }
                    }
                    issues += messages.map { TrackReplacementIssue(pageID: page.id, layerID: layer.id, message: $0) }
                }
            } catch {
                issues.append(TrackReplacementIssue(pageID: page.id, layerID: targets(page, selected: selected).first?.id ?? selected.id,
                                                    message: "\(page.name) · \(error.localizedDescription)"))
            }
        }
        return issues
    }
}

/// 与文稿的撤销栈分开。分析、换谱方式和一次拖动分别只生成一笔草稿变更。
struct TrackReplacementDraftHistory {
    private var current: TrackReplacementDraft
    private var past: [TrackReplacementDraft] = []
    private var future: [TrackReplacementDraft] = []

    init(_ initial: TrackReplacementDraft = TrackReplacementDraft()) { current = initial }
    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    var value: TrackReplacementDraft {
        get { current }
        set {
            guard current != newValue else { return }
            past.append(current)
            if past.count > 100 { past.removeFirst() }
            future.removeAll()
            current = newValue
        }
    }
    mutating func undo() {
        guard let prior = past.popLast() else { return }
        future.append(current)
        current = prior
    }
    mutating func redo() {
        guard let next = future.popLast() else { return }
        past.append(current)
        current = next
    }
}
