import Foundation
import AVFoundation
import Accelerate
import SwiftUI
import Darwin

struct ScoreToken {
    static func length(_ n: RhythmNote) -> Double { (4 / Double(n.denominator)) * (2 - pow(0.5, Double(n.dots))) }
    static func parse(_ text: String) throws -> [[RhythmNote]] {
        try text.components(separatedBy: "|").map { bar in
            try bar.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map { part in
                if part == "0" { return RhythmNote(isRest: true) }
                var s = String(part); let rest = s.hasPrefix("r"); if rest { s.removeFirst() }
                let tie = s.hasSuffix("~"); if tie { s.removeLast() }
                let pieces = s.components(separatedBy: "@"); s = pieces[0]
                let pitch = pieces.count > 1 ? Int(pieces[1]) : 60
                let dots = s.filter { $0 == "." }.count
                guard let denominator = Int(s.replacingOccurrences(of: ".", with: "")), [1,2,4,8,16,32,64].contains(denominator), dots <= 3, let pitch, (0...127).contains(pitch), pieces.count <= 2 else { throw ScoreError.message(L("无法识别「\(part)」。示例：4、8.、r8、8@64、4~", "Unknown note “\(part)”. Try 4, 8., r8, 8@64 or 4~.")) }
                return RhythmNote(denominator: denominator, dots: dots, isRest: rest, midiPitch: pitch, tieToNext: tie, pitched: pieces.count == 2 && !rest)
            }
        }
    }
    static func preserving(_ text:String,existing:[[RhythmNote]]) throws -> [[RhythmNote]] {
        if text==Self.text(existing) {return existing}
        return try parse(text)
    }
    static func text(_ bars: [[RhythmNote]]) -> String { bars.map { $0.map { n in "\(n.isRest ? "r" : "")\(n.denominator)\(String(repeating: ".", count: n.dots))\(n.midiPitch == 60 && !n.pitched ? "" : "@\(n.midiPitch)")\(n.tieToNext ? "~" : "")" }.joined(separator: " ") }.joined(separator: " | ") }
    static func tempo(_ taps: [Double]) -> Double? {
        let intervals:[Double]=zip(taps.dropFirst(),taps).map {later,earlier in later-earlier}
        let gaps=intervals.filter {$0>0.1 && $0<4}.sorted()
        guard gaps.count >= 7 else { return nil }
        let median = gaps[gaps.count / 2]; let good = gaps.filter { abs($0 - median) < median * 0.2 }
        guard good.count >= 6 else { return nil }; return 60 / (good.reduce(0,+) / Double(good.count))
    }
    static func phase(_ taps: [Double], bpm: Double, first: Double, inputMS: Double) -> Double? {
        guard taps.count >= 8 else { return nil }; let step = 60 / bpm
        let offsets = taps.map { t -> Double in let beat = (t - inputMS / 1000 - first) / step; return (beat - beat.rounded()) * step }.sorted()
        return offsets[offsets.count / 2] * 1000
    }
}
enum ScoreError: LocalizedError { case message(String); var errorDescription: String? { if case .message(let s) = self { return s }; return nil } }
struct ScoreSoundNote: Equatable, Sendable {
    var time: Double
    var duration: Double
    var pitch: Int
    var velocity: Double = 1
    var timbre: Int = 0 // 0 sine, 1 piano-like harmonic tone, 2 percussive clap, 3 click
}

/// Renders a reusable audition track off the main actor. No audio device is opened here.
struct ScorePitchRenderer {
    static let sampleRate = 44100.0
    static func sample(note: ScoreSoundNote, at time: Double) -> Float {
        let local = time-note.time
        guard local >= 0, local < note.duration - 1e-12, note.duration > 0 else { return 0 }
        let envelope = min(1,local/0.004) * min(1,(note.duration-local)/0.009)
        let frequency = 440 * pow(2,Double(note.pitch-69)/12)
        let phase=2 * Double.pi * frequency * local
        var value=sin(phase)
        if note.timbre==1 {value=(sin(phase)+0.32*sin(2*phase)+0.12*sin(3*phase))*exp(-local*1.5)}
        if note.timbre==2 {let noisePhase:Double=floor(local*sampleRate)*12.9898+78.233;let seed:Double=sin(noisePhase)*43758.5453;value=(2*(seed-floor(seed))-1)*exp(-local*38)}
        if note.timbre==3 {value=sin(phase)*exp(-local*90)}
        return Float(value * envelope * 0.20 * min(1,max(0,note.velocity)))
    }
    static func render(notes: [ScoreSoundNote], duration: Double, to url: URL) throws {
        guard duration.isFinite, duration > 0, duration <= 86400 else {throw ScoreError.message(L("试听音轨时长无效", "Invalid preview track duration."))}
        let valid = notes.filter {$0.time.isFinite && $0.duration.isFinite && $0.time >= 0 && $0.duration > 0 && (0...127).contains($0.pitch)}.sorted {$0.time < $1.time}
        let format = AVAudioFormat(standardFormatWithSampleRate:sampleRate,channels:1)!
        let settings: [String:Any] = [AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:sampleRate,AVNumberOfChannelsKey:1,AVLinearPCMBitDepthKey:16,AVLinearPCMIsFloatKey:false]
        let file = try AVAudioFile(forWriting:url,settings:settings)
        guard let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:8192),let samples=buffer.floatChannelData?[0] else {throw ScoreError.message(L("无法创建试听缓冲区", "Couldn’t create the preview audio buffer."))}
        let frames=Int64(ceil(duration*sampleRate));var cursor=0;var active:[ScoreSoundNote]=[];var offset:Int64=0
        while offset < frames {
            try Task.checkCancellation()
            let count=Int(min(8192,frames-offset));buffer.frameLength=AVAudioFrameCount(count)
            let end=Double(offset+Int64(count))/sampleRate
            active.removeAll {$0.time+$0.duration <= Double(offset)/sampleRate}
            while cursor<valid.count && valid[cursor].time<end {active.append(valid[cursor]);cursor += 1}
            samples.update(repeating:0,count:count)
            // 大多数声部只有稀疏的短响。只合成每个音符与本缓冲真正相交的部分。
            let beginTime=Double(offset)/sampleRate
            for note in active {
                let lower=max(0,Int(floor((note.time-beginTime)*sampleRate)))
                let upper=min(count,Int(ceil((min(end,note.time+note.duration)-beginTime)*sampleRate)))
                guard lower<upper else {continue}
                for i in lower..<upper {
                    samples[i] += sample(note:note,at:Double(offset+Int64(i))/sampleRate)
                }
            }
            if active.count > 1 {
                for i in 0..<count { samples[i]=min(0.8,max(-0.8,samples[i])) }
            }
            try file.write(from:buffer);offset += Int64(count)
        }
    }
}

struct ScoreTransport {
    static func position(duration:Double,start:Double,anchor:Double,now:Double)->Double {min(duration,start+max(0,now-anchor))}
}

enum ScoreMixTrack:Int,CaseIterable,Identifiable,Sendable {
    case original,melody,metronome,playerA,playerB,playerC,preparation
    var id:Int {rawValue}
    var title:String {switch self {case .original:return L("原曲", "Track");case .melody:return L("旋律 · 钢琴", "Piano Melody");case .metronome:return L("节拍器", "Metronome");case .playerA:return L("玩家 A 拍掌", "Player A Claps");case .playerB:return L("玩家 B 拍掌", "Player B Claps");case .playerC:return L("玩家 C 拍掌", "Player C Claps");case .preparation:return L("预备拍", "Count-in")}}
}
struct ScoreMixChannel:Identifiable,Equatable {
    var track:ScoreMixTrack
    var volume:Double
    var muted=false
    var solo=false
    var id:Int {track.rawValue}
}

/// All sources enter one time-pitch unit, preserving pitch during rehearsal slowdown.
/// Audio nodes use a common host start; the UI timer never generates or triggers notes.
@MainActor final class ScoreAudio:ObservableObject {
    @Published var position=0.0
    @Published var duration=0.0
    @Published var playing=false
    @Published var preparing=false
    @Published var error:String?
    @Published var peaks:[Float]=[]
    @Published private(set) var wantsPlayback=false
    @Published var channels:[ScoreMixChannel]=ScoreMixTrack.allCases.map {ScoreMixChannel(track:$0,volume:$0 == .original ? 0.65:($0 == .melody ? 0.8:($0 == .preparation ? 0.55:0)),muted:false)} {didSet {applyMix()}}
    var original:Bool {get {!channels[0].muted} set {channels[0].muted = !newValue}}
    var pitches:Bool {get {!channels[1].muted} set {channels[1].muted = !newValue}}
    var loop=false
    var loopStart=0.0
    var loopEnd=0.0
    var playbackRate=1.0 {didSet {guard playbackRate != oldValue else{return};if playing {stopKeepingRequest();if let plan=rehearsalPlan {var changed=plan.config;changed.playbackRate=playbackRate;rehearsalPlan=try? RhythmRehearsalPlan(config:changed,tempoMap:plan.tempoMap);pausedRehearsalElapsed=0;currentRehearsalElapsed=0};play()}}}
    @Published private(set) var rehearsalPass=0
    @Published private(set) var rehearsalCountdown:Int?
    @Published private(set) var rehearsalStage: RhythmRehearsalStage?
    var rehearsalStageTitle: String {
        switch rehearsalStage {
        case .preparation: return L("预备", "Count-in")
        case .playing: return L("选区播放", "Playing")
        case .gap: return L("间隔", "Gap")
        case .finished: return L("完成", "Done")
        case nil: return ""
        }
    }
    private var rehearsalPlan:RhythmRehearsalPlan?
    private var pausedRehearsalElapsed=0.0
    private var currentRehearsalElapsed=0.0
    private var queuedPass=0
    private var outputLeadEstimate=0.0
    private var activeRate=1.0
    private var sourceFile:AVAudioFile?
    private var pitchFiles:[ScoreMixTrack:AVAudioFile]=[:]
    private var cacheURLs:[URL]=[]
    private var cacheByTrack:[ScoreMixTrack:URL]=[:]
    private var cachedNotes:[ScoreMixTrack:[ScoreSoundNote]]=[:]
    private var engine:AVAudioEngine?
    private var nodes:[ScoreMixTrack:AVAudioPlayerNode]=[:]
    private var renderTask:Task<Void,Never>?
    private var waveformTask:Task<Void,Never>?
    private var generation=UUID()
    private var renderGeneration=UUID()
    private var timer:Timer?
    private var hostAnchor=0.0
    private var startPosition=0.0
    private var tracks:[ScoreMixTrack:[ScoreSoundNote]]=[:]
    var notes:[ScoreSoundNote]=[] {didSet {if notes != oldValue {setTracks([.melody:notes])}}}
    private var previewPlayer:AVAudioPlayer?
    private var previewTask:Task<Void,Never>?
    private var previewGeneration=UUID()
    private var previewURLs:[Int:URL]=[:]
    func audition(pitch:Int,velocity:Int,percussive:Bool=false) {
        guard (0...127).contains(pitch) else{return};previewTask?.cancel();previewPlayer?.stop();let token=UUID();previewGeneration=token
        let key=percussive ? pitch+128:pitch
        if let url=previewURLs[key] {playPreview(url,velocity:velocity);return}
        let url=FileManager.default.temporaryDirectory.appendingPathComponent("stage-score-preview-\(token.uuidString).caf")
        previewTask=Task.detached { [self] in
            do {try ScorePitchRenderer.render(notes:[ScoreSoundNote(time:0,duration:0.35,pitch:pitch,timbre:percussive ? 2:1)],duration:0.4,to:url);try Task.checkCancellation();await MainActor.run {guard self.previewGeneration==token else{try? FileManager.default.removeItem(at:url);return};self.previewURLs[key]=url;self.playPreview(url,velocity:velocity)}}catch{try? FileManager.default.removeItem(at:url)}
        }
    }
    private func playPreview(_ url:URL,velocity:Int) {do {let player=try AVAudioPlayer(contentsOf:url);player.volume=Float(min(127,max(1,velocity)))/127;previewPlayer=player;player.play()}catch{self.error=error.localizedDescription}}
    var hasRehearsal:Bool {rehearsalPlan != nil}
    func endRehearsal() {stop();rehearsalPlan=nil;pausedRehearsalElapsed=0;currentRehearsalElapsed=0;rehearsalPass=0;rehearsalStage=nil;rehearsalCountdown=nil}
    func setTracks(_ value:[ScoreMixTrack:[ScoreSoundNote]]) {var next=value;if rehearsalPlan != nil,let pre=tracks[.preparation] {next[.preparation]=pre};guard tracks != next else{return};tracks=next;prepareAudition()}
    func load(_ url:URL?) {
        close();position=0;duration=0;peaks=[];guard let url else{return}
        do {let file=try AVAudioFile(forReading:url);sourceFile=file;duration=Double(file.length)/file.processingFormat.sampleRate}catch{self.error=L("无法打开原曲：\(error.localizedDescription)", "Couldn’t open the track. \(error.localizedDescription)");return}
        let token=generation
        waveformTask=Task.detached { [self] in
            do {
                let output=try ScoreWaveformReader.read(url,maximumSamples:60000)
                await MainActor.run {if self.generation==token {self.peaks=output}}
            }catch is CancellationError {}catch{let reason=error.localizedDescription;await MainActor.run {if self.generation==token {self.error=L("波形读取失败：\(reason)", "Couldn’t read the waveform. \(reason)")}}}
        }
        prepareAudition()
    }
    private func prepareAudition() {
        let resume=playing || wantsPlayback;stopKeepingRequest();wantsPlayback=resume
        renderTask?.cancel();destroyEngine()
        guard duration>0 else{preparing=false;return}
        let token=UUID();renderGeneration=token;preparing=true;let captured=tracks;let length=duration
        var reusable:[ScoreMixTrack:URL]=[:]
        for (track,notes) in captured where cachedNotes[track]==notes {if let url=cacheByTrack[track] {reusable[track]=url}}
        let existing=reusable
        renderTask=Task.detached { [self] in
            var urls=existing;var created:[URL]=[]
            do {
                for (track,notes) in captured where !notes.isEmpty && existing[track]==nil {
                    try Task.checkCancellation();let url=FileManager.default.temporaryDirectory.appendingPathComponent("stage-score-\(token.uuidString)-\(track.rawValue).caf");urls[track]=url;created.append(url)
                    let end=max(0.1,notes.map{$0.time+$0.duration}.max() ?? 0.1)
                    let renderLength=track == .preparation ? end : min(length,end)
                    try ScorePitchRenderer.render(notes:notes,duration:renderLength,to:url)
                }
                try Task.checkCancellation();let output=urls;let fresh=created
                await MainActor.run {
                    guard self.renderGeneration==token else{for url in fresh {try? FileManager.default.removeItem(at:url)};return}
                    do {var files:[ScoreMixTrack:AVAudioFile]=[:];for (track,url) in output {files[track]=try AVAudioFile(forReading:url)};self.pitchFiles=files;for url in self.cacheURLs where !output.values.contains(url) {try? FileManager.default.removeItem(at:url)};self.cacheURLs=Array(output.values);self.cacheByTrack=output;self.cachedNotes=captured;self.preparing=false;if self.wantsPlayback {self.play()}}
                    catch {for url in fresh {try? FileManager.default.removeItem(at:url)};self.preparing=false;self.wantsPlayback=false;self.error=L("无法打开试听轨：\(error.localizedDescription)", "Couldn’t open the preview track. \(error.localizedDescription)")}
                }
            }catch {
                for url in created {try? FileManager.default.removeItem(at:url)};let cancelled=error is CancellationError;let reason=error.localizedDescription
                await MainActor.run {if self.renderGeneration==token {self.preparing=false;self.wantsPlayback=false;if !cancelled {self.error=L("试听轨生成失败：\(reason)", "Couldn’t render the preview track. \(reason)")}}}
            }
        }
    }
    private func makeEngine() throws {
        destroyEngine();var files=pitchFiles;if let sourceFile {files[.original]=sourceFile}
        let graph=try ScorePlaybackGraph(files:files,rate:playbackRate)
        engine=graph.engine;nodes=graph.nodes;applyMix();graph.engine.prepare();try graph.engine.start();outputLeadEstimate=max(0,graph.timePitch.latency+graph.engine.mainMixerNode.outputPresentationLatency)
    }
    private func applyMix() {for (track,node) in nodes {node.volume=ScoreMixRouting.gain(track,channels:channels)}}
    private func destroyEngine() {nodes.values.forEach{$0.stop()};engine?.stop();engine=nil;nodes=[:]}
    private func removeCaches() {for url in cacheURLs {try? FileManager.default.removeItem(at:url)};cacheURLs=[];cacheByTrack=[:];cachedNotes=[:]}
    func close() {stop();rehearsalPlan=nil;previewGeneration=UUID();previewTask?.cancel();previewTask=nil;previewPlayer=nil;for url in previewURLs.values {try? FileManager.default.removeItem(at:url)};previewURLs=[:];generation=UUID();renderGeneration=UUID();renderTask?.cancel();waveformTask?.cancel();renderTask=nil;waveformTask=nil;destroyEngine();sourceFile=nil;pitchFiles=[:];removeCaches();preparing=false}
    func seek(_ value:Double) {guard value.isFinite else{return};let resume=playing || wantsPlayback;stop();rehearsalPlan=nil;pausedRehearsalElapsed=0;rehearsalPass=0;rehearsalStage=nil;position=min(max(0,value),duration);if resume {play()}}
    func play() {
        guard duration>0,sourceFile != nil else{error=L("请先在游戏页选择音乐", "Choose music on the game slide first.");return};guard !playing else{return};wantsPlayback=true;if preparing{return}
        if position>=duration {position=0}
        do {
            try makeEngine();startPosition=position;activeRate=min(2,max(0.25,playbackRate));hostAnchor=ProcessInfo.processInfo.systemUptime+0.06+outputLeadEstimate
            let start=AVAudioTime(hostTime:mach_absolute_time()+AVAudioTime.hostTime(forSeconds:0.06))
            var files=pitchFiles;if let sourceFile {files[.original]=sourceFile}
            if let plan=rehearsalPlan {
                let state=plan.position(at:pausedRehearsalElapsed)
                if state.stage == .finished {pausedRehearsalElapsed=0}
                queuedPass=max(0,plan.position(at:pausedRehearsalElapsed).pass-1)
                let until=queuedPass+queueDepth(plan)
                while queuedPass<until {scheduleRehearsalPass(queuedPass,plan:plan,elapsedBase:pausedRehearsalElapsed,files:files);queuedPass += 1}
                nodes.values.forEach{$0.play(at:start)}
            } else {for (track,node) in nodes where track != .preparation {guard let file=files[track] else{continue};let first=max(0,min(file.length,AVAudioFramePosition((position*file.processingFormat.sampleRate).rounded())));let count=file.length-first;guard count>0 else{continue};node.scheduleSegment(file,startingFrame:first,frameCount:AVAudioFrameCount(min(Int64(UInt32.max),count)),at:nil);node.play(at:start)}}
            playing=true;timer?.invalidate();timer=Timer.scheduledTimer(withTimeInterval:1.0/60,repeats:true) {[self] _ in Task {@MainActor in self.tick()}}
        }catch{stop();self.error=L("无法启动同步试听：\(error.localizedDescription)", "Couldn’t start synchronized playback. \(error.localizedDescription)")}
    }
    func startRehearsal(_ plan:RhythmRehearsalPlan) throws {
        guard plan.startTime>=0,plan.endTime<=duration,plan.endTime>plan.startTime else{throw ScoreError.message(L("排练区间必须位于原曲内", "The rehearsal range must be within the track."))}
        stop();rehearsalPlan=plan;pausedRehearsalElapsed=0;currentRehearsalElapsed=0;rehearsalPass=1;position=plan.startTime
        playbackRate=plan.config.playbackRate
        let count=plan.config.preparationBeats
        var clicks:[ScoreSoundNote]=[]
        if count>0 {let sourceStart=plan.tempoMap.time(atBeat:plan.config.startBeat.value-Double(count));for i in 0..<count {let time=plan.tempoMap.time(atBeat:plan.config.startBeat.value-Double(count)+Double(i))-sourceStart;clicks.append(ScoreSoundNote(time:time,duration:0.07,pitch:i==0 ? 84:79,timbre:3))}}
        wantsPlayback=true
        if tracks[.preparation] != clicks {tracks[.preparation]=clicks;prepareAudition()}else{play()}
    }
    private func queueDepth(_ plan:RhythmRehearsalPlan)->Int {Int(min(4096,max(4,ceil(1/max(0.000001,plan.cycleSeconds)))))}
    private func scheduleRehearsalPass(_ index:Int,plan:RhythmRehearsalPlan,elapsedBase:Double,files:[ScoreMixTrack:AVAudioFile]) {
        guard plan.config.repeatCount==0 || index<plan.config.repeatCount else{return}
        for (track,node) in nodes {
            guard let file=files[track] else{continue}
            let isPrep=track == .preparation
            let outputStart=Double(index)*plan.cycleSeconds+(isPrep ? 0:plan.preparationSeconds)
            let outputLength=isPrep ? plan.preparationSeconds:plan.playingSeconds
            let late=max(0,elapsedBase-outputStart)
            guard late<outputLength else{continue}
            let songStart=(isPrep ? 0:plan.startTime)+late*plan.config.playbackRate
            let songLength=(outputLength-late)*plan.config.playbackRate
            let rate=file.processingFormat.sampleRate
            let segment=ScoreLoopSchedule.segment(songStart:songStart,songLength:songLength,outputStart:max(0,outputStart-elapsedBase),playbackRate:plan.config.playbackRate,sampleRate:rate,fileFrames:file.length)
            guard segment.count>0 else{continue}
            node.scheduleSegment(file,startingFrame:segment.first,frameCount:segment.count,at:AVAudioTime(sampleTime:segment.timeline,atRate:rate))
        }
    }
    private func updatePosition() {
        guard playing else{return}
        let elapsed=max(0,ProcessInfo.processInfo.systemUptime-hostAnchor)
        if let plan=rehearsalPlan {
            currentRehearsalElapsed=pausedRehearsalElapsed+elapsed
            let state=plan.position(at:currentRehearsalElapsed)
            if rehearsalPass != state.pass {cancelPreview()};rehearsalPass=state.pass;rehearsalCountdown=state.countdown
            rehearsalStage=state.stage
            position=state.songTime ?? (state.stage == .preparation ? plan.startTime:plan.endTime)
        }else{position=min(duration,startPosition+elapsed*activeRate)}
    }
    private func tick() {
        guard playing else{return};updatePosition()
        if let plan=rehearsalPlan {
            let state=plan.position(at:currentRehearsalElapsed)
            if state.stage == .finished {stop();position=plan.endTime;return}
            let target=max(0,state.pass-1)+queueDepth(plan)
            var files=pitchFiles;if let sourceFile {files[.original]=sourceFile}
            while queuedPass<target {scheduleRehearsalPass(queuedPass,plan:plan,elapsedBase:pausedRehearsalElapsed,files:files);queuedPass += 1}
        }else if loop,loopStart.isFinite,loopEnd.isFinite,loopStart>=0,loopEnd<=duration,loopEnd>loopStart,position>=loopEnd {seek(loopStart)}
        else if position>=duration {stop();position=duration}
    }
    private func stopKeepingRequest() {updatePosition();if rehearsalPlan != nil {pausedRehearsalElapsed=currentRehearsalElapsed};timer?.invalidate();timer=nil;nodes.values.forEach{$0.stop()};engine?.pause();playing=false}

    private func cancelPreview() {previewGeneration=UUID();previewTask?.cancel();previewTask=nil;previewPlayer?.stop()}
    func stop() {stopKeepingRequest();cancelPreview();wantsPlayback=false}
}

struct ScoreSequence {
    static func notes(phrase:[[RhythmNote]], map:RhythmTempoMap, duration:Double, repeating:Bool,startBeat:Double=0)->[ScoreSoundNote] {
        let flat=phrase.flatMap{$0}; guard !flat.isEmpty,duration.isFinite,duration>0 else{return []}
        var result:[ScoreSoundNote]=[];var beat=startBeat;var priorTied=false;var iterations=0
        repeat {
            for n in flat {
                let length=ScoreToken.length(n);guard length.isFinite,length>0 else{return result}
                let start=map.time(atBeat:beat),end=map.time(atBeat:beat+length);if start>=duration{return result}
                if !n.isRest {
                    if priorTied,let last=result.indices.last,result[last].pitch==n.midiPitch {result[last].duration=end-result[last].time}
                    else {result.append(ScoreSoundNote(time:start,duration:end-start,pitch:n.midiPitch,velocity:Double(n.velocity)/127,timbre:1))}
                }
                priorTied=n.tieToNext && !n.isRest;beat += length;iterations += 1;if iterations>=100000{return result}
            }
        } while repeating && map.time(atBeat:beat)<duration
        return result
    }
}

struct ScoreLoopSchedule {
    struct Segment {var first:AVAudioFramePosition;var count:AVAudioFrameCount;var timeline:AVAudioFramePosition}
    static func segment(songStart:Double,songLength:Double,outputStart:Double,playbackRate:Double,sampleRate:Double,fileFrames:AVAudioFramePosition)->Segment {
        let first=max(0,min(fileFrames,AVAudioFramePosition((songStart*sampleRate).rounded())))
        let last=max(first,min(fileFrames,AVAudioFramePosition(((songStart+songLength)*sampleRate).rounded())))
        let at=max(0,AVAudioFramePosition((outputStart*playbackRate*sampleRate).rounded()))
        return Segment(first:first,count:AVAudioFrameCount(min(Int64(UInt32.max),last-first)),timeline:at)
    }
}

struct ScoreWaveformReader {
    static func read(_ url:URL,maximumSamples:Int=1200)throws->[Float] {
        let file=try AVAudioFile(forReading:url)
        guard let buffer=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:8192) else{return []}
        let channels=Int(file.processingFormat.channelCount)
        let strideFrames=max(1,Int(ceil(Double(file.length)/Double(max(1,maximumSamples)))))
        var result:[Float]=[];var peak:Float=0;var counter=0
        result.reserveCapacity(min(120000,max(1,maximumSamples)))
        while file.framePosition<file.length {
            try Task.checkCancellation();let before=file.framePosition;try file.read(into:buffer,frameCount:8192)
            guard buffer.frameLength>0,file.framePosition>before else{break}
            guard let data=buffer.floatChannelData else{throw ScoreError.message(L("不支持此音频采样格式", "Unsupported audio sample format."))}
            var i=0
            let frames=Int(buffer.frameLength)
            while i<frames {
                let count=min(frames-i,strideFrames-counter)
                for channel in 0..<channels {
                    var channelPeak:Float=0
                    vDSP_maxmgv(data[channel].advanced(by:i*buffer.stride),vDSP_Stride(buffer.stride),&channelPeak,vDSP_Length(count))
                    if channelPeak.isFinite {peak=max(peak,channelPeak)}
                }
                counter+=count;i+=count
                if counter>=strideFrames {result.append(peak);peak=0;counter=0}
            }
        }
        if counter>0 {result.append(peak)};return result
    }
}
