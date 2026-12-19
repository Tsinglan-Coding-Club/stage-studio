import AppKit
import AVFoundation

/// 录制真正判定过的运行帧。构建工具通过管道收取 RGBA，避免把中间图像写入项目。
@MainActor enum RelayFilm {
    static let fps = 60, seconds = 9, sampleRate = 48_000
    static func render(in folder: URL) throws {
        let editor = try EditorStore.example()
        guard let page = editor.project.pages.first(where:{ $0.game != nil }),
              let game = page.game, let track = page.musicLayer,
              let url = track.assetID.flatMap(editor.assets.url),
              let session = try GameRegistry.standard.require(game.typeID).run(game,context:editor.assets.gameContext(page),local:false).runtime as? ClapSession else {
            throw StudioError.invalid("示例缺少游戏或伴奏。")
        }
        let engine = session.engine, map = engine.tempoMap
        session.press(player:0,at:map.firstBeat)
        guard let formalStart = engine.snapshot.formalStart else { throw StudioError.invalid("未能启动演奏。") }
        let formal = map.beat(atTime:formalStart)
        let start = map.time(atBeat:formal+75)-0.05
        typealias Input = (time:Double,player:Int,beat:Double)
        var presses = [Input]()
        for (i,part) in engine.snapshot.players.enumerated() {
            for note in part.targets where note.requiresAttack {
                let beat = note.beat - formal
                if i == 1 && abs(beat-89) < 0.0001 { continue }
                presses.append((note.time,i,beat))
            }
        }
        presses.sort { $0.time == $1.time ? $0.player < $1.player : $0.time < $1.time }
        let music = try MediaDeck.decode(url), clap = MediaDeck.makeClap()
        let offset = Int((start * Double(sampleRate)).rounded()), length = seconds*sampleRate
        guard music.format.sampleRate == Double(sampleRate), music.format.channelCount == 2, offset >= 0,
              offset+length <= Int(music.frameLength), let channels = music.floatChannelData else {
            throw StudioError.invalid("预览使用随包立体声原曲，须与采样时间轴匹配。")
        }
        var mix = [Float](repeating:0,count:length*2)
        for i in 0..<length {
            for c in 0..<2 { mix[i*2+c] = channels[c][offset+i] * Float(track.volume) }
        }
        for p in presses {
            let pos = Int((p.time * Double(sampleRate)).rounded())-offset
            guard pos>=0 && pos<length else { continue }
            for j in 0..<min(length-pos,Int(clap.frameLength)) {
                let value = clap.floatChannelData![0][j] * Float(game.effectVolume)
                for c in 0..<2 { mix[2*(pos+j)+c] += value }
            }
        }
        for i in 0..<length {
            let factor = Float(min(1,Double(i)/800,Double(length-1-i)/9600))
            mix[2*i] *= factor; mix[2*i+1] *= factor
        }
        guard mix.allSatisfy({ abs($0) < 1 }) else { throw StudioError.invalid("回放混音出现削波。") }
        try mix.withUnsafeBytes { try Data($0).write(to:folder.appendingPathComponent("mix.f32")) }
        let bitmap = StageRenderer.makeBitmap(size:StageRenderer.nativeSize)
        let bytes = Data(bytesNoCopy:bitmap.bitmapData!,count:bitmap.bytesPerRow*bitmap.pixelsHigh,deallocator:.none)
        let eventFrames = ["第21小节·示范":81.2, "第22小节·三人合拍":87.25, "第23小节·B漏拍":89.66]
        var cursor = 0, log = "相对秒,正式小节,拍位,事件,玩家\n"
        var ensemble = [[Int]](repeating:[],count:4), missed = [Int](), recovered = false
        for n in 0..<(fps*seconds) {
            try autoreleasepool {
                let time = start + Double(n) / Double(fps)
                while cursor < presses.count && presses[cursor].time <= time {
                    let p = presses[cursor]
                    session.advance(to:p.time)
                    session.press(player:p.player,at:p.time)
                    cursor += 1
                }
                session.advance(to:time)
                for s in session.drainSignals() where s.time >= start && ["hit","miss","unison"].contains(s.name) {
                    let b = map.beat(atTime:s.time)-formal
                    let index = Int(floor((b+1e-7)/4))
                    let person = s.player.map { ["A","B","C"][$0] } ?? "ABC"
                    log += String(format:"%.5f,%d,%.4f,%@,%@\n",s.time-start,index+1,b-Double(index)*4+1,s.name,person)
                    if let p = s.player {
                        if s.name == "miss" { missed.append(p) }
                        if s.name == "hit" && index == 21 { ensemble[Int(b.rounded())-84].append(p) }
                        if s.name == "hit" && abs(b-90) < 0.00001 && p == 1 { recovered = true }
                    }
                }
                var frame = RenderFrame(page:page,time:time)
                frame.image = editor.assets.image
                frame.drawGame = session.presentation.draw
                StageRenderer.render(frame,into:bitmap,stretch:false)
                try FileHandle.standardOutput.write(contentsOf:bytes)
                for (title,b) in eventFrames where Int(((map.time(atBeat:formal+b)-start)*Double(fps)).rounded()) == n {
                    guard let png = bitmap.representation(using:.png,properties:[:]) else { throw StudioError.invalid("无法写入舞台静帧") }
                    try png.write(to:folder.appendingPathComponent(title+".png"))
                }
            }
        }
        guard ensemble == [[0],[1],[2],[0,1,2]], missed == [1], recovered else {
            throw StudioError.invalid("三人接奏、B 的漏拍与恢复没有按预期出现。")
        }
        try log.write(to:folder.appendingPathComponent("接奏事件.csv"),atomically:true,encoding:.utf8)
    }
}
