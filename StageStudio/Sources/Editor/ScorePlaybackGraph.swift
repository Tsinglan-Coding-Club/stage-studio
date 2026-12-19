import AVFoundation
import AudioToolbox

/// The same graph can render offline for validation without opening an audible output.
final class ScorePlaybackGraph {
    let engine:AVAudioEngine
    let timePitch:AVAudioUnitTimePitch
    private(set) var nodes:[ScoreMixTrack:AVAudioPlayerNode]=[:]
    init(files:[ScoreMixTrack:AVAudioFile],rate:Double,offline:Bool=false) throws {
        var description=AudioComponentDescription(componentType:kAudioUnitType_FormatConverter,componentSubType:kAudioUnitSubType_NewTimePitch,componentManufacturer:kAudioUnitManufacturer_Apple,componentFlags:0,componentFlagsMask:0)
        guard AudioComponentFindNext(nil,&description) != nil else {throw ScoreError.message(L("系统保调音频组件不可用，请检查 macOS 音频服务或重新启动应用。", "Pitch-preserving playback is unavailable. Check macOS audio services or restart \(StudioProduct.name)."))}
        engine=AVAudioEngine();timePitch=AVAudioUnitTimePitch()
        let mixer=AVAudioMixerNode();engine.attach(mixer);engine.attach(timePitch)
        for (track,file) in files {let node=AVAudioPlayerNode();engine.attach(node);engine.connect(node,to:mixer,format:file.processingFormat);nodes[track]=node}
        engine.connect(mixer,to:timePitch,format:nil)
        if offline {
            let format=AVAudioFormat(standardFormatWithSampleRate:44100,channels:2)!
            engine.connect(timePitch,to:engine.mainMixerNode,format:format)
            try engine.enableManualRenderingMode(.offline,format:format,maximumFrameCount:4096)
        } else {engine.connect(timePitch,to:engine.mainMixerNode,format:nil)}
        timePitch.rate=Float(min(2,max(0.25,rate)));timePitch.pitch=0
    }
}

struct ScoreMixRouting {
    static func gain(_ track:ScoreMixTrack,channels:[ScoreMixChannel])->Float {
        guard let channel=channels.first(where:{$0.track==track}),!channel.muted else{return 0}
        let solo=channels.contains{$0.solo && !$0.muted}
        if solo && !channel.solo && track != .preparation {return 0}
        return Float(min(1,max(0,channel.volume)))
    }
}
