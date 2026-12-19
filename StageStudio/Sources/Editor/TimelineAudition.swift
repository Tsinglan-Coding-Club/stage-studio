import Foundation
import Combine

/// 时间轴就地有声试听。切页、进入正式放映或打开工具标签时立即停止。
final class TimelineAudition: ObservableObject {
    @Published private(set) var playing = false
    private var deck: MediaDeck?
    private var timer: Timer?
    private var endTime = 0.0
    private var pageID: UUID?
    private var position = 0.0
    private var anchor = 0.0
    private var writtenTime = 0.0

    func seekIfNeeded(to time: Double) {
        guard playing, time.isFinite, abs(time - writtenTime) > 0.000001 else { return }
        let target = min(endTime, max(0, time))
        do { try deck?.seek(to: target) } catch { stop(); return }
        position = target
        writtenTime = target
        anchor = ProcessInfo.processInfo.systemUptime
        if target >= endTime { stop() }
    }

    func toggle(editor: EditorStore) {
        if playing { stop(); return }
        guard editor.player == nil else { return }
        let page = editor.project.resolvedPage(editor.page)
        guard let plan = try? PlaybackPlan(page: page, assets: editor.assets), !plan.cues.isEmpty else {
            editor.showInfo(L("本页没有可试听的音视频轨道。", "No playable audio or video tracks on this slide."))
            return
        }
        let maxEnd = TimelineEditing.extent(page, durations: editor.assets.durations)
        let start = max(0, min(editor.playhead, maxEnd))
        let transport = editor.silent ? nil : MediaDeck(outputEnabled: true, preferredOutputUID: editor.preferredAudioUID)
        do {
            try transport?.prepare(cues: plan.cues, clapURL: plan.pressURL, eventSounds: plan.eventSounds)
            transport?.masterVolume = page.mixVolume ?? 1
            try transport?.play(from: start)
        } catch {
            editor.issue = error.localizedDescription
            return
        }
        deck = transport
        pageID = page.id
        endTime = maxEnd
        playing = true
        position = start
        writtenTime = start
        anchor = ProcessInfo.processInfo.systemUptime
        timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self, weak editor] _ in
            guard let self, let editor, self.playing else { return }
            if editor.player != nil || editor.pageID != self.pageID || editor.activeSheet != nil || editor.libraryMode != nil {
                self.stop(); return
            }
            self.deck?.masterVolume = editor.page.mixVolume ?? 1
            let current = self.deck?.elapsed ?? (self.position + max(0, ProcessInfo.processInfo.systemUptime - self.anchor))
            if current >= self.endTime || self.deck?.lastError != nil {
                self.writtenTime = min(self.endTime, current)
                editor.playhead = self.writtenTime
                self.stop()
                return
            }
            self.writtenTime = current
            editor.playhead = current
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        deck?.stop()
        deck = nil
        pageID = nil
        if playing { playing = false }
    }

    deinit { stop() }
}

struct TimelineBeatLine: Equatable {
    let time: Double
    let beat: Int
    let bar: Int
    let isBarLine: Bool
}

/// 根据主音轨的 BPM/首拍 或游戏页的速度图生成时间轴背景拍点线。
enum TimelineBeatGrid {
    static func lines(for page: StagePage, visibleStart: Double, visibleEnd: Double) -> [TimelineBeatLine] {
        guard visibleEnd > visibleStart else { return [] }
        if let game = page.game, game.typeID == ClapGameModule.typeID,
           let config = try? game.settings.read(RhythmConfig.self),
           let map = try? RhythmTempoMap(bpm: config.bpm, firstBeat: config.firstBeat + config.offsetMS / 1000, points: config.tempoPoints) {
            return sample(map: map, meter: config.beatsPerBar, musicStart: page.musicLayer?.start ?? 0,
                          trimStart: page.musicLayer?.trimStart ?? 0, from: visibleStart, to: visibleEnd)
        }
        guard let music = page.musicLayer, let bpm = music.musicBPM, bpm.isFinite, (1...600).contains(bpm) else { return [] }
        let firstBeat = music.musicFirstBeat ?? 0
        guard let map = try? RhythmTempoMap(bpm: bpm, firstBeat: firstBeat, points: []) else { return [] }
        return sample(map: map, meter: 4, musicStart: music.start, trimStart: music.trimStart, from: visibleStart, to: visibleEnd)
    }

    private static func sample(map: RhythmTempoMap, meter: Int, musicStart: Double, trimStart: Double,
                               from visibleStart: Double, to visibleEnd: Double) -> [TimelineBeatLine] {
        let safeMeter = max(1, meter)
        let sourceStart = max(0, visibleStart - musicStart + trimStart)
        let sourceEnd = max(sourceStart, visibleEnd - musicStart + trimStart)
        let first = max(0, Int(floor(map.beat(atTime: sourceStart))))
        let last = min(first + 512, max(first, Int(ceil(map.beat(atTime: sourceEnd)))))
        var result: [TimelineBeatLine] = []
        for beat in first...last {
            let pageTime = map.time(atBeat: Double(beat)) - trimStart + musicStart
            guard pageTime >= visibleStart - 0.001 && pageTime <= visibleEnd + 0.001 else { continue }
            result.append(TimelineBeatLine(time: pageTime, beat: beat % safeMeter + 1,
                                           bar: beat / safeMeter + 1, isBarLine: beat % safeMeter == 0))
        }
        return result
    }

    static func nearestSnap(to target: Double, in page: StagePage, excludingLayer: UUID? = nil,
                            durations: [UUID: Double], threshold: Double) -> Double? {
        guard threshold > 0 else { return nil }
        var best = threshold
        var result: Double?
        func consider(_ candidate: Double) {
            let d = abs(candidate - target)
            if d <= best { best = d; result = candidate }
        }
        for line in lines(for: page, visibleStart: max(0, target - threshold), visibleEnd: target + threshold) {
            consider(line.time)
        }
        for cue in page.stageCues ?? [] { consider(cue.time) }
        for sub in page.subtitleTrack?.items ?? [] { consider(sub.start); consider(sub.end) }
        for layer in page.layers where layer.id != excludingLayer {
            consider(layer.start)
            let len = TimelineEditing.length(layer, page: page, durations: durations)
            consider(layer.start + len)
        }
        return result
    }
}
