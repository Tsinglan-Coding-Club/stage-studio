import Foundation

/// Source-time mapping independent of display refresh, device callbacks and accumulated loop counters.
struct MediaPlaybackPlan {
    var cue: MediaCue
    var sourceDuration: Double
    private(set) var releasedAt: Double?
    var lower: Double { cue.loopStart ?? cue.trimStart }
    var upper: Double { cue.loopEnd ?? sourceDuration }
    var intro: Double { max(0, lower - cue.trimStart) }
    var span: Double { upper - lower }
    var looping: Bool { cue.loop && span > 0 }
    var loopExit: Double {
        guard looping else { return 0 }
        let counted = cue.loopCount > 0 ? intro + Double(cue.loopCount) * span : .infinity
        return min(counted, releasedAt ?? .infinity)
    }
    var endOffset: Double {
        let natural = looping ? loopExit + max(0, sourceDuration - upper) : max(0, sourceDuration - cue.trimStart)
        return cue.duration > 0 ? min(cue.duration, natural) : natural
    }
    func sourcePosition(at offset: Double) -> Double? {
        guard offset.isFinite, offset >= 0, offset < endOffset, sourceDuration > cue.trimStart else { return nil }
        guard looping else { return cue.trimStart + offset }
        if offset >= loopExit { return upper + offset - loopExit }
        if offset < intro { return cue.trimStart + offset }
        let phase = offset - intro
        let pass = floor((phase + 1e-9) / span)
        return lower + max(0, phase - pass * span)
    }
    /// Returns the next contiguous source interval. Schedulers prequeue intervals;
    /// a boundary does not require a completion callback or a display frame.
    func chunk(at offset: Double) -> (source: Double, duration: Double)? {
        guard let source = sourcePosition(at: offset) else { return nil }
        var boundary = endOffset
        if looping && offset < loopExit {
            if offset < intro { boundary = min(boundary, intro, loopExit) }
            else {
                let cycle = floor((offset - intro + 1e-9) / span)
                boundary = min(boundary, intro + (cycle + 1) * span, loopExit)
            }
        }
        let length = min(boundary - offset, sourceDuration - source)
        guard length > 1e-10 else { return nil }
        return (source, length)
    }
    mutating func release(at offset: Double, mode: MediaLoopExit) {
        guard looping, offset >= 0, offset < loopExit else { return }
        let exit: Double
        switch mode {
        case .immediate: exit = offset
        case .endOfIteration:
            let pass = max(1, ceil((offset - intro - 1e-9) / span))
            exit = intro + pass * span
        }
        releasedAt = min(loopExit, exit)
    }
    func gain(at offset: Double, anySolo: Bool = false) -> Double {
        guard !cue.mix.isSuppressed(anySolo: anySolo), sourcePosition(at: offset) != nil else { return 0 }
        let enter = cue.fadeIn > 0 ? min(1, offset / cue.fadeIn) : 1
        let leave = cue.fadeOut > 0 ? min(1, (endOffset - offset) / cue.fadeOut) : 1
        return min(1, max(0, cue.volume)) * max(0, enter) * max(0, leave)
    }
}
