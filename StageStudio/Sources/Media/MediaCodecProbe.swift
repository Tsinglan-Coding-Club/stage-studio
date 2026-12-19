#if MEDIA_CODEC_PROBE
import Foundation
import AVFoundation
import Darwin

/// Standalone decoder diagnostic. No engine or player is created; nothing is audible.
@main
struct MediaCodecProbe {
    static func main() async {
        print("Native codec probe | \(ProcessInfo.processInfo.operatingSystemVersionString)")
        do {
            var arguments = Array(CommandLine.arguments.dropFirst())
            if arguments.first == "--transport" {
                guard arguments.count == 2 else { print("Usage: --transport <audio file>"); exit(2) }
                try transport(URL(fileURLWithPath: arguments[1]))
                exit(0)
            }
            let urls: [URL]
            if arguments.first == "--generate" {
                arguments.removeFirst()
                let directory = arguments.first.map { URL(fileURLWithPath: $0, isDirectory: true) }
                    ?? FileManager.default.temporaryDirectory.appendingPathComponent("stage-codec-probe-\(UUID().uuidString)")
                urls = try generate(directory)
                print("Fixtures: \(directory.path)")
            } else if arguments.isEmpty {
                print("Usage: media-codec-probe --generate <directory> | <audio files...>")
                exit(2)
            } else { urls = arguments.map { URL(fileURLWithPath: $0) } }
            var failed = false
            for url in urls {
                print("FILE \(url.lastPathComponent)")
                do {
                    let buffer = try MediaDeck.decode(url)
                    print("  AVAudioFile PASS frames=\(buffer.frameLength) rate=\(buffer.format.sampleRate) channels=\(buffer.format.channelCount)")
                } catch {
                    failed = true
                    print("  AVAudioFile FAIL \(error.localizedDescription)")
                    do {
                        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
                        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { throw MediaError.decoding("buffer") }
                        try file.read(into: buffer)
                        print("  Explicit float PCM PASS frames=\(buffer.frameLength)")
                    } catch { print("  Explicit float PCM FAIL \(error.localizedDescription)") }
                }
                do {
                    let asset = AVURLAsset(url: url)
                    let tracks = try await asset.loadTracks(withMediaType: .audio)
                    guard let track = tracks.first else { throw MediaError.decoding("no audio track") }
                    let reader = try AVAssetReader(asset: asset)
                    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM,
                        AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false])
                    reader.add(output)
                    guard reader.startReading() else { throw reader.error ?? MediaError.decoding("reader start") }
                    var frames = 0
                    while let sample = output.copyNextSampleBuffer() { frames += CMSampleBufferGetNumSamples(sample) }
                    guard reader.status == .completed, frames > 0 else { throw reader.error ?? MediaError.decoding("empty/incomplete PCM") }
                    print("  AVAssetReader PASS frames=\(frames)")
                } catch { print("  AVAssetReader FAIL \(error.localizedDescription)") }
            }
            print(failed ? "RESULT: native file decoder failures (see per-format results)" : "RESULT: all native file decoders passed")
            exit(failed ? 1 : 0)
        } catch { print("PROBE ERROR \(error.localizedDescription)"); exit(2) }
    }
    private static func transport(_ url: URL) throws {
        let deck = MediaDeck()
        deck.masterVolume = 0 // Set before graph preparation: all actual output remains zero.
        let source = try MediaDeck.decode(url)
        let duration = Double(source.frameLength) / source.format.sampleRate
        guard duration >= 0.1 else { throw MediaError.invalidCue("probe requires at least 0.1s") }
        var cue = MediaCue(url: url, kind: .music, loop: true,
            loopStart: duration * 0.2, loopEnd: duration * 0.6, loopCount: 0)
        try deck.prepare(cues: [cue]); try deck.preloadResult(url: url)
        try deck.play()
        var differences: [Double] = []
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.025)
            if let timing = deck.audioTiming(for: cue.id) { differences.append(timing.difference) }
        }
        print("PHASE sample loop resyncs=\(deck.scheduleResyncCount)")
        deck.playClap(); try deck.playResult(url: url, volume: 0.5)
        deck.pause(); let frozen = deck.elapsed
        Thread.sleep(forTimeInterval: 0.025)
        guard deck.elapsed == frozen else { throw MediaError.output("pause advanced") }
        try deck.resume(); Thread.sleep(forTimeInterval: 0.04)
        print("PHASE resume resyncs=\(deck.scheduleResyncCount)")
        let before = deck.primaryMusicPosition
        cue.id = UUID()
        try deck.prepare(cues: [cue], preservingMusic: true); try deck.play(from: 0)
        print("CONTINUATION page=\(deck.elapsed) source before=\(String(describing: before)) after=\(String(describing: deck.primaryMusicPosition))")
        print("PHASE continuation resyncs=\(deck.scheduleResyncCount)")
        try deck.releaseLoop(cueID: cue.id, mode: .endOfIteration)
        // The finite generated fixture keeps this check bounded. For larger files
        // observe the source mapping, then use direct release instead of waiting.
        if duration <= 2 {
            Thread.sleep(forTimeInterval: duration + 0.05)
            guard deck.primaryMusicEnded else { throw MediaError.output("released loop did not naturally finish") }
        }
        print("PHASE released resyncs=\(deck.scheduleResyncCount)")
        try deck.preloadMusic(url: url)
        let oldPage = deck.elapsed
        try deck.switchMusic(to: url, volume: 0.4)
        guard deck.elapsed >= oldPage else { throw MediaError.output("switch reset page clock") }
        deck.setMusicGain(0, fadeDuration: 0.02)
        Thread.sleep(forTimeInterval: 0.04)
        try deck.seek(to: 0); try deck.recover(); deck.stop()
        print("ACTUAL MUTED TRANSPORT PASS outputActive=\(deck.audioOutputActive) sampleSnapshots=\(differences.count) resyncs=\(deck.scheduleResyncCount)")
        if let minimum = differences.min(), let maximum = differences.max() {
            print("PLAYER/HOST SOFTWARE OFFSET seconds min=\(minimum) max=\(maximum); excludes physical/air latency")
        }
    }
    private static func generate(_ directory: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 12000)!
        buffer.frameLength = 12000
        for channel in 0..<2 {
            for frame in 0..<12000 {
                buffer.floatChannelData![channel][frame] = Float(sin(Double(frame) * 2 * .pi * 440 / 48000)) * 0.1
            }
        }
        var urls: [URL] = []
        for ext in ["wav", "aiff"] {
            let url = directory.appendingPathComponent("programmatic-tone.\(ext)")
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer); urls.append(url)
        }
        guard let ffmpeg = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw MediaError.decoding("Test fixture encoder ffmpeg unavailable; pass existing MP3/M4A paths instead")
        }
        for (ext, codec) in [("mp3", "libmp3lame"), ("m4a", "aac")] {
            let url = directory.appendingPathComponent("programmatic-tone.\(ext)")
            let process = Process(); process.executableURL = URL(fileURLWithPath: ffmpeg)
            process.arguments = ["-v", "error", "-nostdin", "-y", "-i", urls[0].path, "-c:a", codec, "-b:a", "128k", url.path]
            process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
            try process.run()
            let deadline = ProcessInfo.processInfo.systemUptime + 5
            while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline { Thread.sleep(forTimeInterval: 0.01) }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw MediaError.decoding("Test fixture encoder failed: \(ext)") }
            urls.append(url)
        }
        return urls
    }
}
#endif
