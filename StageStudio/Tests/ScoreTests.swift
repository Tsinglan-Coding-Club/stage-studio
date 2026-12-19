import Foundation
import AVFoundation

func runScoreTests() throws {
    try expect(ScoreTransport.position(duration:10,start:9,anchor:100,now:102)==10,"Device clock reaches end even if decoder currentTime resets")
    try expect(ScoreTransport.position(duration:10,start:4,anchor:100,now:99.98)==4,"Scheduled preroll keeps seek position")
    try expect(abs(ScoreTransport.position(duration:10,start:4,anchor:100,now:100.25)-4.25)<1e-9,"Device clock advances from seek anchor")
    var editorHistory=ScoreUndoHistory();let original=RhythmConfig();var changed=original;changed.bpm=140
    editorHistory.record(original)
    try expect(editorHistory.undo(current:changed)==original && editorHistory.canRedo,"Editor undo restores draft and enables redo")
    try expect(editorHistory.redo(current:original)==changed,"Editor redo restores later draft")
    _ = editorHistory.undo(current:changed);editorHistory.record(original)
    try expect(!editorHistory.canRedo,"A new edit clears the redo branch")
    let gestureNotes=[RhythmNote(denominator:8),RhythmNote(denominator:8),RhythmNote(denominator:4)]
    try expect(ScoreEditing.noteIndex(at:0.499,notes:gestureNotes)==0 && ScoreEditing.noteIndex(at:0.5,notes:gestureNotes)==1,"Score hit testing respects exact note boundaries")
    try expect(ScoreEditing.noteIndex(at:-0.1,notes:gestureNotes)==nil && ScoreEditing.noteIndex(at:2,notes:gestureNotes)==nil,"Blank score space does not select an unrelated note")
    try expect(ScoreEditing.pitch(60,verticalDelta:-16,pixelsPerSemitone:8)==62,"Piano drag quantizes to semitones")
    try expect(ScoreEditing.pitch(126,verticalDelta:-100,pixelsPerSemitone:8)==127,"Piano drag clamps to valid MIDI pitch")
    try expect(ScoreEditing.denominator(for:0.75,dots:1)==8,"Duration resize respects existing augmentation dots")
    var partial=[RhythmNote(denominator:8,dots:1)];ScoreEditing.fill(&partial,beats:4)
    try expect(abs(partial.reduce(0){$0+ScoreToken.length($1)}-4)<1e-9 && partial.dropFirst().allSatisfy(\.isRest),"Fill rest tool preserves existing notes and completes meter")
    let overfull=partial;ScoreEditing.fill(&partial,beats:3)
    try expect(partial==overfull,"Fill tool never deletes an overfull score")
    try expect(ScoreEditing.pitchName(60)=="C4" && ScoreEditing.pitchName(61)=="C♯4","Pitch inspector uses musical names")
    let barMap=try RhythmTempoMap(bpm:120,firstBeat:0,points:[])
    let tiedFirst=RhythmMelodyNote(beat:RhythmFraction(numerator:0),duration:RhythmFraction(numerator:1),midiPitch:60,tieToNext:true)
    let chord=RhythmMelodyNote(beat:RhythmFraction(numerator:0),duration:RhythmFraction(numerator:1),midiPitch:64)
    let continuation=RhythmMelodyNote(beat:RhythmFraction(numerator:1),duration:RhythmFraction(numerator:1),midiPitch:60)
    let final=RhythmMelodyNote(beat:RhythmFraction(numerator:2),duration:RhythmFraction(numerator:1,denominator:2),midiPitch:67)
    let melody=[tiedFirst,chord,continuation,final]
    let restCut=ScoreMelodyEditing.insertingRest([RhythmMelodyNote(beat:RhythmFraction(numerator:0),duration:RhythmFraction(numerator:4),midiPitch:60)],from:1,through:2)
    try expect(restCut.count==2 && restCut[0].duration.value==1 && restCut[1].beat.value==2 && restCut[1].duration.value==2,"Rest tool splits a held melody into silence and separate attacks")
    try expect(!ScoreMelodyEditing.repairedTies([tiedFirst])[0].tieToNext,"Deleting a continuation clears dangling ties")
    let moved=ScoreMelodyEditing.moved([tiedFirst,final],beatDelta:-4,pitchDelta:200,snap:8)
    try expect(moved[0].beat.value==0 && moved[1].beat.value==2,"Group drag clamps at zero without collapsing note spacing")
    try expect(moved[1].midiPitch==127 && moved[1].midiPitch-moved[0].midiPitch==7,"Group transpose preserves chord intervals at MIDI bounds")
    let sounds=ScoreMelodyEditing.sounding(melody,map:barMap)
    try expect(sounds.count==3 && sounds.contains(where:{$0.pitch==60 && abs($0.duration-1)<1e-8}),"Melody audition preserves chords and merges same-pitch ties")
    try expect(ScoreMelodyEditing.attacks(in:melody,selected:[continuation.id]).isEmpty,"Selecting only a continuation never creates another clap onset")
    var copyConfig=RhythmConfig();copyConfig.melody=ScoreMelodyEditing.attacks(in:melody,selected:Set(melody.map(\.id)))
    try copyConfig.copyMelodyOnsets(to:1,from:RhythmFraction(numerator:0),through:RhythmFraction(numerator:4))
    var previousTied=false;var attacks=0
    for n in copyConfig.players[1].phrase.flatMap({$0}) {if !n.isRest && !previousTied {attacks += 1};previousTied=n.tieToNext}
    try expect(attacks==2,"Explicit melody copy deduplicates chord attacks and incoming ties")
    try expect(copyConfig.players[0].phrase.isEmpty,"Melody copy changes only the selected player")
    for pass in 0..<100 {
        let segment=ScoreLoopSchedule.segment(songStart:14.4,songLength:3.6,outputStart:Double(pass)*4.8,playbackRate:0.75,sampleRate:44100,fileFrames:1_000_000)
        try expect(segment.first==635040 && segment.count==158760 && segment.timeline==Int64(pass)*158760,"100 loop passes derive absolute sample positions without accumulated rounding")
    }
    var routing=[ScoreMixChannel(track:.original,volume:0.65),ScoreMixChannel(track:.melody,volume:0.8,solo:true)]
    try expect(ScoreMixRouting.gain(.original,channels:routing)==0 && abs(ScoreMixRouting.gain(.melody,channels:routing)-0.8)<0.0001,"Solo isolates the chosen audition stem")
    routing[1].muted=true
    try expect(ScoreMixRouting.gain(.melody,channels:routing)==0,"Mute overrides solo")
    try expect(ScoreJoinEditing.bar(x:400,width:600,bars:24)==17,"Join marker snaps to formal bar 17")
    try expect(ScoreJoinEditing.bar(x:-100,width:600,bars:24)==1 && ScoreJoinEditing.bar(x:800,width:600,bars:24)==24,"Join marker clamps to valid formal range")
    let metadata=[[RhythmNote(midiPitch:64,velocity:35,pitched:true)]]
    let preserved=try ScoreToken.preserving(ScoreToken.text(metadata),existing:metadata)
    try expect(preserved==metadata,"Applying untouched text preserves velocity and pitched legacy metadata")
    let introMap=try RhythmTempoMap(bpm:90,firstBeat:4)
    let intro=try ScoreRehearsalSelection.make(startSeconds:0,endSeconds:10,map:introMap,musicDuration:10,preparation:4,gap:0,count:2,rate:0.75)
    try expect(intro.config.startBeat.value == -6 && abs(intro.endTime-10)<1e-9,"Waveform A/B selection includes intro before the first beat")
    let missing=try ScoreRehearsalSelection.make(startSeconds:0,endSeconds:10,map:introMap,musicDuration:nil,preparation:4,gap:0,count:2,rate:1)
    try expect(missing.startTime==0,"Missing audio does not prevent preserving editable rehearsal settings")
    var badRange=false
    do {_ = try ScoreRehearsalSelection.make(startSeconds:0,endSeconds:11,map:introMap,musicDuration:10,preparation:0,gap:0,count:1,rate:1)}catch{badRange=true}
    try expect(badRange,"A/B selection rejects an end past the actual file")
    var hugeRange=false
    do {_ = try ScoreRehearsalSelection.make(startSeconds:0,endSeconds:1e50,map:introMap,musicDuration:nil,preparation:0,gap:0,count:1,rate:1)}catch{hugeRange=true}
    try expect(hugeRange,"Unbounded typed rehearsal input is rejected without integer conversion traps")
    let note=ScoreSoundNote(time:0.05,duration:0.1,pitch:69)
    try expect(ScorePitchRenderer.sample(note:note,at:0.049)==0,"Pitch is silent before absolute note offset")
    try expect(ScorePitchRenderer.sample(note:note,at:0.15)==0,"Pitch ends at its duration boundary")
    let sampleTime=0.06025
    try expect(abs(Double(ScorePitchRenderer.sample(note:note,at:sampleTime))-sin(2 * .pi * 440 * (sampleTime-0.05))*0.2)<1e-6,"MIDI69 renders 440Hz relative to note onset")
    let url=FileManager.default.temporaryDirectory.appendingPathComponent("score-test-\(UUID().uuidString).caf")
    defer {try? FileManager.default.removeItem(at:url)}
    try ScorePitchRenderer.render(notes:[note],duration:0.3,to:url)
    let file=try AVAudioFile(forReading:url)
    try expect(file.length==13230,"Cached track retains complete song length including silence")
    let buffer=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:AVAudioFrameCount(file.length))!
    try file.read(into:buffer)
    let samples=buffer.floatChannelData![0]
    try expect(samples[1000]==0 && samples[7000]==0,"Rendered track has silence before and after note")
    let index=2700;let expected=ScorePitchRenderer.sample(note:note,at:Double(index)/ScorePitchRenderer.sampleRate)
    try expect(abs(samples[index]-expected)<0.00004,"Cached PCM preserves pitch timing within one quantization step")
    let stereoURL=FileManager.default.temporaryDirectory.appendingPathComponent("score-wave-\(UUID().uuidString).caf")
    defer {try? FileManager.default.removeItem(at:stereoURL)}
    let stereoFormat=AVAudioFormat(standardFormatWithSampleRate:44100,channels:2)!
    do {var stereoSettings=stereoFormat.settings;stereoSettings[AVLinearPCMIsNonInterleaved]=false;let writer=try AVAudioFile(forWriting:stereoURL,settings:stereoSettings);let stereo=AVAudioPCMBuffer(pcmFormat:stereoFormat,frameCapacity:1000)!;stereo.frameLength=1000;for i in 0..<1000 {stereo.floatChannelData![0][i]=0;stereo.floatChannelData![1][i]=0.5};try writer.write(from:stereo)}
    let wave=try ScoreWaveformReader.read(stereoURL)
    try expect(wave.max()==0.5,"Waveform includes right-channel-only audio")
    let map=try RhythmTempoMap(bpm:120,firstBeat:0)
    let tied=ScoreSequence.notes(phrase:[[RhythmNote(denominator:4,tieToNext:true),RhythmNote()]],map:map,duration:4,repeating:false)
    try expect(tied.count==1 && abs(tied[0].duration-1)<1e-9,"Audition merges tied notes")
    let repeated=ScoreSequence.notes(phrase:[[RhythmNote()]],map:map,duration:2,repeating:true)
    try expect(repeated.count==4,"Phrase audition repeats across song")
    let source = "8.@64 16@64 r4 4~ 4 | 1"
    let parsed = try ScoreToken.parse(source)
    try expect(parsed.count == 2, "Score parser retains bars")
    try expect(abs(parsed[0].reduce(0) {$0 + ScoreToken.length($1)} - 4) < 1e-9, "Dotted/rest durations fill four beats")
    try expect(parsed[0][0].midiPitch == 64 && parsed[0][3].tieToNext, "Pitch and tie metadata survive parsing")
    try expect(tryRoundTrip(parsed), "Text serialization round trips notes")
    let typed = try ScoreToken.parse("4@60 0 4@67 4")
    try expect(typed[0][0].pitched && typed[0][1].isRest && typed[0][2].pitched && !typed[0][3].pitched,
               "文字指定 C4 音高与纯拍掌可区分，0 表示四分休止")
    try expect(tryRoundTrip(typed), "重写文字不丢失显式 C4 的五线谱显示")
    var rejected = false
    do { _ = try ScoreToken.parse("banana") } catch { rejected = true }
    try expect(rejected, "Malformed notes rejected")
    rejected = false
    do { _ = try ScoreToken.parse("8@999") } catch { rejected = true }
    try expect(rejected, "Out-of-range audition pitch rejected")
    try expect(abs((ScoreToken.tempo((0..<16).map {Double($0)*0.5}) ?? 0)-120)<1e-9, "Tempo estimate for exact 120 BPM")
    try expect(ScoreToken.tempo([0,0.5]) == nil, "Calibration rejects insufficient taps")
    try expect(abs((ScoreToken.phase((0..<8).map {4.05+Double($0)*0.5},bpm:120,first:4,inputMS:0) ?? 0)-50)<1e-8, "Phase estimator keeps signed offset")
}
private func tryRoundTrip(_ notes:[[RhythmNote]]) -> Bool { (try? ScoreToken.parse(ScoreToken.text(notes))) == notes }
