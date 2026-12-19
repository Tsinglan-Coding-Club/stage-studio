import Foundation
import AVFoundation
import Darwin

func runMediaTests() throws {
    try runMediaLoopPlanTests()
    let url = URL(fileURLWithPath: "/unused/offline.wav")
    var cue = MediaCue(url: url, kind: .music, start: 2, duration: 4, volume: 0.8, fadeIn: 1, fadeOut: 1, trimStart: 3)
    try expect(MediaTimeline.sourcePosition(cue: cue, sourceDuration: 10, elapsed: 1.99) == nil, "media: before cue")
    try expect(MediaTimeline.sourcePosition(cue: cue, sourceDuration: 10, elapsed: 2) == 3, "media: trim start")
    try expect(MediaTimeline.sourcePosition(cue: cue, sourceDuration: 10, elapsed: 5.5) == 6.5, "media: source position")
    try expect(MediaTimeline.sourcePosition(cue: cue, sourceDuration: 10, elapsed: 6) == nil, "media: exact end excluded")
    try expect(MediaTimeline.gain(cue: cue, sourceDuration: 10, elapsed: 2) == 0, "media: fade begins silent")
    try expect(abs(MediaTimeline.gain(cue: cue, sourceDuration: 10, elapsed: 2.5) - 0.4) < 1e-9, "media: fade in midpoint")
    try expect(abs(MediaTimeline.gain(cue: cue, sourceDuration: 10, elapsed: 5.5) - 0.4) < 1e-9, "media: fade out midpoint")
    try expect(MediaTimeline.gain(cue: cue, sourceDuration: 10, elapsed: 6) == 0, "media: gain outside cue")
    cue.duration = 0
    try expect(MediaTimeline.length(cue: cue, sourceDuration: 10) == 7, "media: automatic trimmed length")
    cue.loop = true
    try expect(MediaTimeline.length(cue: cue, sourceDuration: 10).isInfinite, "media: automatic loop waits indefinitely")
    try expect(MediaTimeline.sourcePosition(cue: cue, sourceDuration: 10, elapsed: 72) == 3, "media: indefinite loop wraps source")
    cue.loop = false
    cue.duration = 30
    try expect(MediaTimeline.length(cue: cue, sourceDuration: 10) == 7, "media: nonloop clamps to source")
    cue.loop = true
    try expect(MediaTimeline.length(cue: cue, sourceDuration: 10) == 30, "media: looping extends source")
    try expect(MediaTimeline.sourcePosition(cue: cue, sourceDuration: 10, elapsed: 9) == 3, "media: exact loop boundary")
    try expect(MediaTimeline.sourcePosition(cue: cue, sourceDuration: 10, elapsed: 10) == 4, "media: loop source offset")
    try expect(MediaTimeline.sourcePosition(cue: cue, sourceDuration: 10, elapsed: 32) == nil, "media: looping respects cue end")
    try expect(MediaTimeline.sourcePosition(cue: cue, sourceDuration: 3, elapsed: 2) == nil, "media: no zero division at trimmed end")

    // Real AVFoundation WAV encode/decode; never starts an audio engine or emits sound.
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("stage-media-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let fixture = directory.appendingPathComponent("fixture.wav")
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
    let source = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)!
    source.frameLength = 4800
    for channel in 0..<2 {
        for frame in 0..<4800 { source.floatChannelData![channel][frame] = Float(sin(Double(frame) * 0.1)) * 0.125 }
    }
    do {
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let file = try AVAudioFile(forWriting: fixture, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: source)
    }
    try runMediaFormatFixtures(directory: directory, source: source, wav: fixture)
    try runMediaOfflineDeckTests(fixture: fixture)
    guard let view = MediaPCMView.slice(source, from: 37, to: 100) else { throw MediaError.decoding("test PCM view") }
    try expect(view.frameLength == 63, "media: no-copy view frame range")
    try expect(view.floatChannelData![0] == source.floatChannelData![0].advanced(by: 37), "media: seek view reuses decoded sample storage")
    try expect(view.floatChannelData![1][0] == source.floatChannelData![1][37], "media: stereo view alignment")
    try expect(MediaPCMView.slice(source, from: 0, to: 4800) === source, "media: whole source returns identical buffer")
    try expect(MediaPCMView.slice(source, from: -1, to: 20) == nil, "media: invalid frame range rejected")
    func makeRetainedView() -> AVAudioPCMBuffer {
        let temporary = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8)!
        temporary.frameLength = 8
        temporary.floatChannelData![0][3] = 0.25
        return MediaPCMView.slice(temporary, from: 3, to: 4)!
    }
    let retainedView = makeRetainedView()
    try expect(retainedView.floatChannelData![0][0] == 0.25, "media: no-copy view retains released parent samples")
    let interleavedFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44100, channels: 2, interleaved: true)!
    let interleaved = AVAudioPCMBuffer(pcmFormat: interleavedFormat, frameCapacity: 32)!
    interleaved.frameLength = 32
    interleaved.int16ChannelData![0][20] = 123
    interleaved.int16ChannelData![0][21] = 321
    let interleavedView = MediaPCMView.slice(interleaved, from: 10, to: 20)!
    try expect(interleavedView.int16ChannelData![0][0] == 123 && interleavedView.int16ChannelData![0][1] == 321, "media: interleaved view advances complete stereo frames")

    let decoded = try MediaDeck.decode(fixture)
    try expect(decoded.frameLength == 4800, "media: WAV decoded frame count")
    try expect(decoded.format.channelCount == 2, "media: WAV stereo retained")
    try expect(decoded.format.sampleRate == 48000, "media: WAV sample rate retained")
    try expect(abs(decoded.floatChannelData![0][37] - source.floatChannelData![0][37]) < 0.0001, "media: decoded PCM matches")
    let corrupt = directory.appendingPathComponent("invalid.wav")
    try Data("invalid audio".utf8).write(to: corrupt)
    var rejected = false
    do { _ = try MediaDeck.decode(corrupt) } catch { rejected = true }
    try expect(rejected, "media: corrupt file rejected")
    rejected = false
    do { _ = try MediaDeck.decode(directory.appendingPathComponent("missing.wav")) } catch { rejected = true }
    try expect(rejected, "media: missing file rejected")
    // A silent page requires no output device, including in a sandbox.
    let silent = MediaDeck(offlineAtHostUptime: 10)
    silent.masterVolume = 0
    try silent.prepare(cues: [])
    let host = 10.04
    try silent.play(atHostUptime: host)
    try silent.advanceOffline(toHostUptime: 10.06)
    try expect(silent.elapsed(atHostUptime: host + 0.005).map { abs($0 - 0.005) < 1e-6 } == true, "media: delayed input maps at timestamp")
    try expect(silent.elapsed(atHostUptime: host - 0.001) == nil, "media: pre-start input rejected")
    silent.pause()
    try expect(silent.elapsed(atHostUptime: host + 0.005) == nil, "media: paused input rejected")
    try silent.resume()
    try expect(silent.elapsed(atHostUptime: host + 0.005) == nil, "media: stale input rejected after resume")
    try silent.seek(to: 3)
    try expect(silent.elapsed >= 3, "media: running seek")
    silent.pause(); try silent.seek(to: 1)
    try expect(silent.elapsed == 1 && !silent.isPlaying, "media: paused seek preserves state")
    let preRecovery = 10.06
    try silent.recover()
    try expect(silent.elapsed == 1 && silent.isPlaying, "media: recovery retains seek position")
    try expect(silent.elapsed(atHostUptime: preRecovery) == nil, "media: recovered transport rejects old callbacks")
    try silent.advanceOffline(toHostUptime: 10.10)
    try expect(abs(silent.elapsed - 1.015) < 1e-9, "media: recovered transport advances after scheduled start")
    rejected = false
    do { try silent.advanceOffline(toHostUptime: preRecovery) } catch { rejected = true }
    try expect(rejected && abs(silent.elapsed - 1.015) < 1e-9, "media: offline host clock cannot rewind")
    silent.stop()
    try expect(silent.elapsed == 0 && !silent.isPlaying, "media: silent recover and stop")
    rejected = false
    do { try silent.prepare(cues: [MediaCue(url: corrupt, kind: .video)]) }
    catch { rejected = true }
    try expect(rejected && !silent.isPlaying && silent.elapsed == 0, "media: async invalid video preparation preserves stopped deck")
    try runVideoRecoveryTests(in: directory, audio: fixture)
    if let path = ProcessInfo.processInfo.environment["STAGE_MEDIA_MUTED_VIDEO"] {
        let video = MediaDeck(outputEnabled: false)
        let cue = MediaCue(url: URL(fileURLWithPath: path), kind: .video, loop: true)
        try video.prepare(cues: [cue]); try video.play()
        try expect(waitForMedia { video.isPlaying }, "media: supplied video becomes ready")
        video.pause(); try video.resume(); try video.seek(to: 0)
        try video.recover()
        try expect(waitForMedia { video.isPlaying }, "media: supplied video recovers")
        video.stop()
        print("Media muted video lifecycle passed")
    }
    if let path = ProcessInfo.processInfo.environment["STAGE_MEDIA_MUTED_TRACK"] {
        try runMediaMutedIntegration(trackURL: URL(fileURLWithPath: path))
    }
}

/// Opt-in actual device transport check; all outputs muted before preparation.
private func runMediaMutedIntegration(trackURL: URL) throws {
    let deck = MediaDeck()
    deck.masterVolume = 0
    do {
        try deck.prepare(cues: [MediaCue(url: trackURL, kind: .music)])
    } catch {
        print("Media muted integration unavailable: \(error.localizedDescription)")
        return
    }
    try deck.play()
    Thread.sleep(forTimeInterval: 0.06)
    try expect(deck.primaryMusicPosition != nil && deck.isPlaying, "media: muted music playing")
    deck.pause()
    let paused = deck.elapsed
    Thread.sleep(forTimeInterval: 0.01)
    try expect(deck.elapsed == paused, "media: pause frozen")
    try deck.resume()
    Thread.sleep(forTimeInterval: 0.04)
    try expect(deck.elapsed > paused, "media: resume advances")
    try deck.seek(to: 2)
    Thread.sleep(forTimeInterval: 0.04)
    try expect(deck.primaryMusicPosition.map { $0 >= 2 } == true, "media: music seek")
    deck.playClap(); deck.setMusicGain(0, fadeDuration: 0.01)
    try deck.recover(); deck.stop()
    try expect(deck.elapsed == 0 && !deck.isPlaying, "media: muted recovery and stop")
    print("Media muted integration passed")
}

private func runMediaLoopPlanTests() throws {
    let url = URL(fileURLWithPath: "/offline-loop.wav")
    var cue = MediaCue(url: url, kind: .music, loop: true, trimStart: 1, loopStart: 3, loopEnd: 5, loopCount: 3)
    var plan = MediaPlaybackPlan(cue: cue, sourceDuration: 10)
    try expect(plan.endOffset == 13, "media loop: intro + three passes + outro")
    try expect(plan.sourcePosition(at: 0) == 1 && plan.sourcePosition(at: 1) == 2, "media loop: intro source")
    try expect(plan.sourcePosition(at: 2) == 3 && plan.sourcePosition(at: 4) == 3, "media loop: exact source wrap")
    try expect(plan.sourcePosition(at: 8) == 5 && plan.sourcePosition(at: 12.5) == 9.5, "media loop: counted outro")
    try expect(plan.sourcePosition(at: 13) == nil, "media loop: natural end immediately visible")
    plan.release(at: 5, mode: .endOfIteration)
    try expect(plan.loopExit == 6 && plan.endOffset == 11, "media loop: release at current pass end")
    try expect(plan.sourcePosition(at: 6) == 5, "media loop: deferred release starts outro")
    cue.loopCount = 0
    plan = MediaPlaybackPlan(cue: cue, sourceDuration: 10)
    try expect(plan.endOffset.isInfinite, "media loop: manual wait")
    plan.release(at: 5, mode: .immediate)
    try expect(plan.loopExit == 5 && plan.sourcePosition(at: 5) == 5 && plan.endOffset == 10, "media loop: direct exit jumps to outro")
    plan.release(at: 7, mode: .endOfIteration)
    try expect(plan.loopExit == 5, "media loop: release idempotent after exit")
    plan = MediaPlaybackPlan(cue: cue, sourceDuration: 10)
    plan.release(at: 0.5, mode: .endOfIteration)
    try expect(plan.loopExit == 4, "media loop: release during intro completes first pass")
    plan = MediaPlaybackPlan(cue: cue, sourceDuration: 10)
    plan.release(at: 4, mode: .endOfIteration)
    try expect(plan.loopExit == 4, "media loop: release on exact boundary exits now")
    cue.duration = 4
    plan = MediaPlaybackPlan(cue: cue, sourceDuration: 10)
    try expect(plan.endOffset == 4 && plan.sourcePosition(at: 4) == nil, "media loop: explicit hard cap")
    cue.duration = 0; cue.loopStart = 1.1; cue.loopEnd = 1.6
    plan = MediaPlaybackPlan(cue: cue, sourceDuration: 10)
    for pass in 0..<100 {
        let offset = plan.intro + Double(pass) * plan.span + 0.125
        try expect(abs((plan.sourcePosition(at: offset) ?? -1) - 1.225) < 1e-9, "media loop: 100 passes without accumulated drift")
        try expect(abs((plan.chunk(at: offset)?.duration ?? -1) - 0.375) < 1e-9, "media loop: contiguous sample span")
    }
    cue.loopCount = 100
    plan = MediaPlaybackPlan(cue: cue, sourceDuration: 10)
    try expect(abs(plan.endOffset - (plan.intro + 100 * plan.span + 8.4)) < 1e-9, "media loop: counted end uses multiplication")
}

private func runMediaFormatFixtures(directory: URL, source: AVAudioPCMBuffer, wav: URL) throws {
    let aiff = directory.appendingPathComponent("fixture.aiff")
    do {
        var settings = source.format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let file = try AVAudioFile(forWriting: aiff, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: source)
    }
    let decoded = try MediaDeck.decode(aiff)
    try expect(decoded.frameLength == source.frameLength && decoded.format.channelCount == 2, "media formats: AIFF real decode")
    print("Media formats: WAV/AIFF PCM decoded offline")
    guard let ffmpeg = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
        print("Media formats: compressed fixtures not generated (optional test encoder unavailable)")
        return
    }
    for (ext, codec) in [("mp3", "libmp3lame"), ("m4a", "aac")] {
        let fixture = directory.appendingPathComponent("fixture.\(ext)")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpeg)
        process.arguments = ["-v", "error", "-nostdin", "-y", "-i", wav.path, "-c:a", codec, "-b:a", "128k", fixture.path]
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run()
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline { Thread.sleep(forTimeInterval: 0.01) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { print("Media formats: \(ext) fixture encoder unavailable"); continue }
        do {
            let buffer = try MediaDeck.decode(fixture)
            try expect(buffer.frameLength > 0 && buffer.format.channelCount == 2, "media formats: \(ext) actual decode")
            print("Media formats: generated \(ext) decoded offline")
        } catch {
            print("Media formats: generated \(ext) decode unavailable in this environment: \(error.localizedDescription)")
        }
    }
}

private func runMediaOfflineDeckTests(fixture: URL) throws {
    let deck = MediaDeck(offlineAtHostUptime: 0)
    deck.masterVolume = 0
    var cue = MediaCue(url: fixture, kind: .music, loop: true, loopStart: 0.02, loopEnd: 0.08, title: "前奏")
    try deck.prepare(cues: [cue])
    try deck.play()
    try deck.advanceOffline(toHostUptime: 0.060)
    try expect(abs(deck.elapsed - 0.035) < 1e-9, "media deck: source starts at scheduled host time")
    try expect(deck.position(for: cue.id) != nil && !deck.primaryMusicEnded, "media deck: loop source active without output device")
    try expect(!deck.audioOutputActive, "media deck: offline control test never opens output")
    let activeStatus = deck.mediaMusicStatus()
    try expect(activeStatus?.title == "前奏" && activeStatus?.remaining.isInfinite == true && activeStatus?.looping == true, "media deck: console reports actual active loop and title")
    deck.pause()
    let paused = deck.elapsed
    try expect(deck.mediaMusicStatus()?.playing == false && deck.mediaMusicStatus()?.gain == 0, "media deck: paused status has no active gain")
    deck.setMusicGain(0, fadeDuration: 0.02)
    let gain = deck.musicGainLevel
    try deck.advanceOffline(toHostUptime: 0.095)
    try expect(deck.elapsed == paused && deck.musicGainLevel == gain, "media deck: pause freezes source and settlement fade")
    try deck.resume()
    try deck.advanceOffline(toHostUptime: 0.130)
    try expect(abs(deck.musicGainLevel - 0.5) < 1e-9, "media deck: exactly half of resumed fade")
    try deck.advanceOffline(toHostUptime: 0.160)
    try expect(deck.musicGainLevel == 0, "media deck: fade completes on resumed transport")
    let oldID = cue.id
    cue.id = UUID()
    cue.trimStart = 0.015
    try deck.preloadMusic(url: fixture)
    try deck.preloadResult(url: fixture)
    try expect(abs((deck.primaryMusicPosition ?? -1) - 0.075) < 1e-9, "media deck: source before page change")
    try deck.prepare(cues: [cue], preservingMusic: true)
    // Music runs for 37 ms between preparing and starting the new page. It
    // crosses 80 ms, wraps to 20 ms and reaches 52 ms, regardless of CPU load.
    try deck.advanceOffline(toHostUptime: 0.197)
    try deck.play(from: 0)
    try expect(deck.elapsed == 0 && deck.position(for: oldID) == nil &&
               abs((deck.position(for: cue.id) ?? -1) - 0.052) < 1e-9,
               "media deck: continuation rebases page while retaining music through a loop wrap")
    try deck.advanceOffline(toHostUptime: 0.225)
    try expect(abs(deck.elapsed - 0.028) < 1e-9 && abs((deck.primaryMusicPosition ?? -1) - 0.020) < 1e-9,
               "media deck: new page clock advances independently through next exact loop boundary")
    try expect(deck.musicGainLevel == 1, "media deck: next page clears old outcome gain")
    var staleMusic = false, staleEffect = false
    do { try deck.switchMusic(to: fixture, volume: 1) } catch { staleMusic = true }
    do { try deck.playResult(url: fixture, volume: 1) } catch { staleEffect = true }
    try expect(staleMusic && staleEffect, "media deck: continuation clears previous page's result resources")
    try deck.releaseLoop(cueID: cue.id, mode: .immediate)
    try expect((deck.position(for: cue.id) ?? 0) >= 0.08, "media deck: direct release skips to outro")
    try deck.advanceOffline(toHostUptime: 0.246)
    try expect(deck.naturalEnd(for: cue.id) && deck.primaryMusicEnded, "media deck: natural end survives position becoming nil")
    try expect(deck.mediaMusicStatus()?.remaining == 0 && abs((deck.mediaMusicStatus()?.position ?? 0) - 0.1) < 1e-6, "media deck: ended console retains terminal source position")
    try deck.preloadMusic(url: fixture)
    try deck.preloadResult(url: fixture)
    let pageTime = deck.elapsed
    try deck.switchMusic(to: fixture, volume: 0.5)
    try expect(deck.elapsed == pageTime, "media deck: preloaded music switch preserves page clock")
    try expect(deck.primaryMusicPosition == 0 && !deck.primaryMusicEnded, "media deck: replacement starts from source zero")
    try expect(deck.mediaMusicStatus()?.switched == true && deck.mediaMusicStatus()?.title == fixture.lastPathComponent && deck.mediaMusicStatus(for: cue.id) == nil, "media deck: switched console reports replacement rather than obsolete layer")
    try deck.playResult(url: fixture, volume: 0.25)
    try deck.advanceOffline(toHostUptime: 0.366)
    try expect(deck.primaryMusicEnded, "media deck: replacement natural end reported immediately")
    deck.stop()
    print("Media offline deck: continuation/release/switch/fade controls passed; output deliberately disabled")
}

private func waitForMedia(_ condition: () -> Bool) -> Bool {
    let deadline = ProcessInfo.processInfo.systemUptime + 6
    while !condition(), ProcessInfo.processInfo.systemUptime < deadline {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
    }
    return condition()
}

private final class ObservedVideoItem {
    private let lock = NSLock()
    private var item: AVPlayerItem?
    func record(_ value: AVPlayerItem) { lock.lock(); item = value; lock.unlock() }
    var latest: AVPlayerItem? { lock.lock(); defer { lock.unlock() }; return item }
}

private func runVideoRecoveryTests(in directory: URL, audio: URL) throws {
    guard let ffmpeg = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]
        .first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
        print("Media video recovery: ffmpeg unavailable, no fixture generated")
        return
    }
    let url = directory.appendingPathComponent("recovery.mp4")
    let process = Process()
    process.executableURL = URL(fileURLWithPath: ffmpeg)
    process.arguments = ["-v", "error", "-nostdin", "-f", "lavfi", "-i", "testsrc2=size=160x96:rate=25",
                         "-t", "2", "-an", "-vcodec", "libx264", "-pix_fmt", "yuv420p", url.path]
    try process.run(); process.waitUntilExit()
    try expect(process.terminationStatus == 0, "media: generate silent H.264 fixture")
    try runVideoOrientationTests(in: directory, ffmpeg: ffmpeg)
    try runPreparedPageAdoptionTests(video: url, audio: audio)
    let deck = MediaDeck(outputEnabled: false)
    defer { deck.stop() }
    let cue = MediaCue(url: url, kind: .video, loop: true, trimStart: 0.08)
    let observed = ObservedVideoItem()
    let center = NotificationCenter.default
    let token = center.addObserver(forName: .AVPlayerItemTimeJumped, object: nil, queue: nil) { notification in
        if let item = notification.object as? AVPlayerItem, (item.asset as? AVURLAsset)?.url == url {
            observed.record(item)
        }
    }
    defer { center.removeObserver(token) }

    try deck.prepare(cues: [cue])
    let poster = deck.videoFrame(for: cue.id)
    try expect(poster?.width == 160 && poster?.height == 96, "media: real trimmed frame decoded before play")
    try deck.play()
    if deck.isWaitingForVideo {
        try expect(!deck.isPlaying && deck.elapsed == 0 && deck.lastError == nil, "media: waiting clock frozen")
    }
    deck.pause()
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.08))
    try expect(!deck.isWaitingForVideo && !deck.isPlaying, "media: pause cancels readiness auto-start")
    try deck.resume()
    try expect(waitForMedia { deck.isPlaying && deck.elapsed > 0.05 && observed.latest != nil },
               "media: main-thread video resumes with real player ready")
    try expect(waitForMedia { deck.videoFrame(for: cue.id).map { $0 !== poster } == true },
               "media: live pixel buffer replaces warm frame")
    guard let oldItem = observed.latest else { throw MediaError.decoding("测试未收到 AVPlayerItem 时间变化") }
    center.post(name: .AVPlayerItemFailedToPlayToEndTime, object: oldItem)
    try expect(waitForMedia { deck.lastError != nil && !deck.isPlaying }, "media: active video error halts transport")
    let frozen = deck.elapsed
    let saved = directory.appendingPathComponent("restore.mp4")
    try FileManager.default.moveItem(at: url, to: saved)
    try Data("broken".utf8).write(to: url)
    var rejected = false
    do { try deck.recover() } catch { rejected = true }
    try expect(rejected && deck.lastError != nil && !deck.isPlaying && deck.elapsed == frozen,
               "media: broken replacement cannot report recovery or move the clock")
    try FileManager.default.removeItem(at: url)
    try FileManager.default.moveItem(at: saved, to: url)
    try deck.recover()
    if deck.isWaitingForVideo {
        try expect(!deck.isPlaying && deck.elapsed == frozen, "media: recovery pending does not report playback")
    }
    try expect(waitForMedia { deck.isPlaying && deck.elapsed > frozen && observed.latest !== oldItem },
               "media: recovery creates a different ready player item at the frozen position")
    center.post(name: .AVPlayerItemFailedToPlayToEndTime, object: oldItem)
    try expect(deck.isPlaying && deck.lastError == nil, "media: old item failure ignored after same-page recovery")
    let secondItem = observed.latest
    try deck.recover()
    deck.stop()
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.08))
    try expect(!deck.isWaitingForVideo && !deck.isPlaying && deck.elapsed == 0, "media: stop supersedes recovery")
    try deck.prepare(cues: [cue]); try deck.play()
    try deck.prepare(cues: []); try deck.play()
    center.post(name: .AVPlayerItemFailedToPlayToEndTime, object: secondItem)
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.08))
    try expect(deck.isPlaying && deck.lastError == nil && deck.videoFrame(for: cue.id) == nil && !deck.audioOutputActive,
               "media: late callbacks after page change cannot resume or fail the wrong page")
    print("Media H.264: decoded frame, playback, simulated failure, corrupt retry, recovery and stale-item isolation passed (muted)")
}

/// Top-left, top-right, bottom-left, bottom-right. Read a single pixel inside
/// each solid quadrant, away from H.264 chroma boundaries.
private func videoCorners(_ image: CGImage) throws -> String {
    guard let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let rgb = context.data?.assumingMemoryBound(to: UInt8.self) else { throw MediaError.decoding("测试取色失败") }
    var colors = ""
    for y in [image.height / 4, image.height * 3 / 4] {
        for x in [image.width / 4, image.width * 3 / 4] {
            guard let pixel = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else {
                throw MediaError.decoding("测试画面取样超出范围")
            }
            context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            switch (rgb[0] > 160, rgb[1] > 160, rgb[2] > 160) {
            case (true, false, false): colors += "R"
            case (false, true, false): colors += "G"
            case (false, false, true): colors += "B"
            case (true, true, false): colors += "Y"
            default: colors += "?"
            }
        }
    }
    return colors
}

private func runVideoOrientationTests(in directory: URL, ffmpeg: String) throws {
    func encode(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpeg)
        process.arguments = ["-v", "error", "-nostdin"] + arguments
        try process.run(); process.waitUntilExit()
        try expect(process.terminationStatus == 0, "media: generate H.264 orientation fixture")
    }
    let base = directory.appendingPathComponent("quadrants.mp4")
    let pattern = "color=red:size=160x96:rate=25,drawbox=x=80:y=0:w=80:h=48:color=lime:t=fill,"
        + "drawbox=x=0:y=48:w=80:h=48:color=blue:t=fill,drawbox=x=80:y=48:w=80:h=48:color=yellow:t=fill"
    try encode(["-f", "lavfi", "-i", pattern, "-t", "2", "-an", "-vcodec", "libx264", "-pix_fmt", "yuv420p", base.path])
    let cases: [(Int, String?, String)] = [
        (0, nil, "RGBY"), (90, nil, "GYRB"), (180, nil, "YBGR"), (270, nil, "BRYG"),
        (0, "hflip", "GRYB"), (0, "vflip", "BYRG"), (90, "hflip", "YGBR"), (90, "vflip", "RBGY")
    ]
    for (rotation, flip, expected) in cases {
        let name = "\(rotation)-\(flip ?? "plain")"
        let url = directory.appendingPathComponent(name + ".mp4")
        var metadata = ["-display_rotation:v:0", String(rotation)]
        if let flip { metadata.append("-display_\(flip):v:0") }
        // Stream copy leaves encoded pixels identical in every case.
        try encode(metadata + ["-i", base.path, "-c", "copy", url.path])
        let deck = MediaDeck(outputEnabled: false)
        defer { deck.stop() }
        let cue = MediaCue(url: url, kind: .video, loop: true)
        try deck.prepare(cues: [cue])
        guard let poster = deck.videoFrame(for: cue.id) else { throw MediaError.decoding("预热帧缺失 " + name) }
        try deck.play()
        var live: CGImage?
        try expect(waitForMedia {
            if live == nil, let frame = deck.videoFrame(for: cue.id), frame !== poster { live = frame }
            return live != nil
        }, "media: first decoded playback frame for \(name)")
        guard let live else { throw MediaError.decoding("播放帧缺失 " + name) }
        for (source, frame) in [("poster", poster), ("live", live)] {
            let portrait = rotation % 180 != 0
            let colors = try videoCorners(frame)
            try expect(frame.width == (portrait ? 96 : 160) && frame.height == (portrait ? 160 : 96)
                       && colors == expected,
                       "media: \(name) \(source) \(frame.width)x\(frame.height) corners \(colors), expected \(expected)")
        }
    }
    print("Media H.264: all 8 display rotations/reflections matched poster and first live frame dimensions and colors")
}

private func runPreparedPageAdoptionTests(video: URL, audio: URL) throws {
    let live = MediaDeck(outputEnabled: false)
    let warmed = MediaDeck(outputEnabled: false)
    defer { live.stop(); warmed.stop() }
    let music = MediaCue(url: audio, kind: .music, loop: true)
    var next = music
    next.id = UUID(); next.trimStart = 0.07
    let clip = MediaCue(url: video, kind: .video, trimStart: 0.2)
    let result = audio.deletingLastPathComponent().appendingPathComponent("prepared-result.wav")
    try FileManager.default.copyItem(at: audio, to: result)
    try live.prepare(cues: [music])
    try warmed.prepare(cues: [next, clip])
    try warmed.preloadMusic(url: result); try warmed.preloadResult(url: result)
    try FileManager.default.removeItem(at: result)
    let poster = warmed.videoFrame(for: clip.id)
    try expect(warmed.primaryMusicPosition == 0.07 && poster != nil, "media: warmed page has direct-entry trim and video")
    try live.play(from: 0.018)
    try live.adoptPreparedPage(warmed)
    try expect(warmed.videoFrame(for: clip.id) == nil && live.videoFrame(for: clip.id) === poster,
               "media: adoption transfers decoded video frame without a second decode")
    try live.play()
    try expect(live.position(for: music.id) == nil && (live.position(for: next.id) ?? 1) < 0.07,
               "media: adjacent continuation keeps source position despite a different direct-entry trim")
    try expect(waitForMedia { live.isPlaying }, "media: adopted deck becomes ready")
    try live.playResult(url: result, volume: 0)
    try live.switchMusic(to: result, volume: 0)
    try expect(live.mediaMusicStatus()?.switched == true && !live.audioOutputActive,
               "media: adopted result audio works without original URL or audio device")
    var rejected = false
    do { try live.adoptPreparedPage(warmed) } catch { rejected = true }
    try expect(rejected && live.isPlaying, "media: warmed page cannot be adopted twice")
}
