import Foundation

#if MEDIA_CODEC_PROBE
// 独立诊断只编译 Media 目录，不加载编辑器语言偏好。
func L(_ chinese: String, _ english: @autoclosure () -> String) -> String { english() }
#endif

enum MediaLoopExit: String, Codable { case immediate, endOfIteration }

enum MediaKind: String, Codable { case music, sound, video }
struct MediaCue {
    var id: UUID
    var url: URL
    var title: String?
    var kind: MediaKind
    var start: Double
    var duration: Double
    var volume: Double
    var mix: ChannelMix
    var fadeIn: Double
    var fadeOut: Double
    var loop: Bool
    var trimStart: Double
    var loopStart: Double?
    var loopEnd: Double?
    var loopCount: Int
    init(id: UUID = UUID(), url: URL, kind: MediaKind, start: Double = 0,
         duration: Double = 0, volume: Double = 1, fadeIn: Double = 0,
         fadeOut: Double = 0, loop: Bool = false, trimStart: Double = 0,
         loopStart: Double? = nil, loopEnd: Double? = nil, loopCount: Int = 0, title: String? = nil,
         mix: ChannelMix = ChannelMix()) {
        self.id = id; self.url = url; self.title = title; self.kind = kind; self.start = start
        self.duration = duration; self.volume = volume; self.fadeIn = fadeIn
        self.fadeOut = fadeOut; self.loop = loop; self.trimStart = trimStart
        self.loopStart = loopStart; self.loopEnd = loopEnd; self.loopCount = loopCount
        self.mix = mix
    }
}

enum MediaTimeline {
    static func length(cue: MediaCue, sourceDuration: Double) -> Double {
        MediaPlaybackPlan(cue: cue, sourceDuration: sourceDuration).endOffset
    }
    static func sourcePosition(cue: MediaCue, sourceDuration: Double, elapsed: Double) -> Double? {
        MediaPlaybackPlan(cue: cue, sourceDuration: sourceDuration).sourcePosition(at: elapsed - cue.start)
    }
    static func gain(cue: MediaCue, sourceDuration: Double, elapsed: Double) -> Double {
        MediaPlaybackPlan(cue: cue, sourceDuration: sourceDuration).gain(at: elapsed - cue.start)
    }
}

enum MediaError: LocalizedError {
    case invalidCue(String), decoding(String), output(String)
    var errorDescription: String? {
        switch self {
        case .invalidCue(let text): return L("无效媒体设置：\(text)", "Invalid media settings · \(text)")
        case .decoding(let text): return L("媒体解码失败：\(text)", "Media decoding failed · \(text)")
        case .output(let text): return L("音频输出失败：\(text)", "Audio output failed · \(text)")
        }
    }
}

struct MediaAudioTiming {
    var sourcePosition: Double?
    var renderedOffset: Double
    var expectedOffset: Double
    var difference: Double
}

struct MediaMusicStatus {
    var cueID: UUID
    var title: String
    var url: URL
    var position: Double
    var duration: Double
    var remaining: Double
    var playing: Bool
    var gain: Double
    var switched: Bool
    var looping: Bool
}
