// 原创新作程序器乐，所有音色来自数学振荡器，无录音、采样或外部依赖。
// 本文件与生成的配乐、提示音可随本项目使用、修改和分发。
// 构建入口为 StageStudio/Tools/media.sh。它同时编译与编辑器共用的引子音符表。
import Foundation

let rate = 48_000
let tau = Double.pi * 2
func frequency(_ midi: Int) -> Double { 440 * pow(2, Double(midi - 69) / 12) }
final class Score {
    var left: [Float]
    var right: [Float]
    var seed: UInt64 = 0x53544147454D5553
    init(_ seconds: Double) {
        left = .init(repeating: 0, count: Int((seconds * Double(rate)).rounded()))
        right = left
    }
    func noise() -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed >> 32) / Double(UInt32.max) * 2 - 1
    }
    // 单个事件的位置由绝对秒数一次取整，不累计整数拍长。
    func voice(_ time: Double, _ midi: Int, _ duration: Double, _ amp: Double, _ pan: Double, _ kind: Int) {
        let start = Int((time * Double(rate)).rounded())
        let count = Int(duration * Double(rate))
        let hz = frequency(midi)
        let l = sqrt((1 - pan) * 0.5), r = sqrt((1 + pan) * 0.5)
        for j in 0..<count {
            let i = start + j
            if i < 0 || i >= left.count { continue }
            let t = Double(j) / Double(rate)
            let release = min(1, (duration - t) / 0.07)
            let attack = min(1, t / (kind == 2 ? 0.009 : 0.002))
            let p = tau * hz * t
            let v: Double
            switch kind {
            case 0: // 马林巴：木质短击、不谐和泛音迅速衰减
                v = (sin(p) * exp(-t * 5) + 0.38 * sin(p * 3.997) * exp(-t * 19) + 0.12 * sin(p * 10.01) * exp(-t * 35))
            case 1: // 拨弦：逐次衰减的谐波
                v = (sin(p) + 0.33 * sin(p * 2) + 0.18 * sin(p * 3) + 0.08 * sin(p * 5)) * exp(-t * 4.8)
            case 2: // 温柔钢琴：轻微非谐性及音板共鸣
                v = sin(p) * exp(-t * 0.85) + 0.25 * sin(p * 2.001) * exp(-t * 1.6) + 0.10 * sin(p * 3.006) * exp(-t * 2.7) + 0.045 * sin(p * 4.012) * exp(-t * 4)
            default: // 圆润贝斯
                v = (sin(p) + 0.22 * sin(p * 2) + 0.06 * sin(p * 3)) * exp(-t * 3.5)
            }
            let value = amp * attack * release * v
            left[i] += Float(value * l); right[i] += Float(value * r)
        }
    }
    func drum(_ time: Double, _ type: Int, _ amp: Double, _ pan: Double = 0) {
        let duration = type == 0 ? 0.24 : (type == 1 ? 0.17 : 0.065)
        let start = Int((time * Double(rate)).rounded())
        var previous = 0.0
        for j in 0..<Int(duration * Double(rate)) {
            let i = start + j
            if i < 0 || i >= left.count { continue }
            let t = Double(j) / Double(rate)
            let n = noise(), high = n - previous; previous = n
            let v: Double
            if type == 0 {
                // 相位是频率指数衰减的积分，避免非物理的瞬时变调。
                let phase = tau * (49 * t + 90 * (1 - exp(-t * 34)) / 34)
                v = sin(phase) * exp(-t * 22) + 0.035 * high * exp(-t * 220)
            } else if type == 1 {
                v = high * 0.44 * exp(-t * 30) + sin(tau * 185 * t) * 0.34 * exp(-t * 42)
            } else {
                v = high * 0.27 * exp(-t * 85)
            }
            let envelope = min(1, t / 0.0007) * min(1, (duration - t) / 0.01)
            left[i] += Float(v * amp * envelope * sqrt((1-pan)/2))
            right[i] += Float(v * amp * envelope * sqrt((1+pan)/2))
        }
    }
    func finish(_ path: String, _ spacious: Bool) throws {
        // 多抽头交叉延迟，离线计算；序曲长混响，火锅只给旋律空间。
        let taps: [(Double, Float)] = spacious ? [(0.113,0.16),(0.197,0.13),(0.307,0.10),(0.443,0.075),(0.617,0.055),(0.827,0.035)] : [(0.093,0.07),(0.151,0.055),(0.227,0.04)]
        let dryL = left, dryR = right
        for (delay, gain) in taps {
            let d = Int(delay * Double(rate))
            for i in d..<left.count {
                left[i] += dryR[i-d] * gain; right[i] += dryL[i-d] * gain
            }
        }
        let fade = Int((spacious ? 2.0 : 1.1) * Double(rate))
        var peak: Float = 0
        for i in left.indices {
            let f = Float(min(1, Double(left.count - 1 - i) / Double(fade)))
            left[i] *= f; right[i] *= f
            peak = max(peak, abs(left[i]), abs(right[i]))
        }
        let targetDB = spacious ? -8.5 : -1.5
        let gain = Float(pow(10, targetDB / 20)) / max(peak, 0.001)
        var data = Data()
        func u16(_ n: UInt16) { var v = n.littleEndian; withUnsafeBytes(of: &v) { data.append(contentsOf: $0) } }
        func u32(_ n: UInt32) { var v = n.littleEndian; withUnsafeBytes(of: &v) { data.append(contentsOf: $0) } }
        func tag(_ s: String) { data.append(contentsOf: s.utf8) }
        tag("RIFF"); u32(UInt32(left.count * 4 + 36)); tag("WAVEfmt "); u32(16)
        u16(1); u16(2); u32(UInt32(rate)); u32(UInt32(rate * 4)); u16(4); u16(16)
        tag("data"); u32(UInt32(left.count * 4))
        data.reserveCapacity(left.count * 4 + 44)
        for i in left.indices {
            for sample in [left[i], right[i]] {
                let pcm = Int16((max(-1, min(1, sample * gain)) * 32767).rounded())
                u16(UInt16(bitPattern: pcm))
            }
        }
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        print("\(path): \(left.count) frames, 48000 Hz stereo PCM16, peak \(targetDB) dBFS")
    }
}

let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
let hotpot = Score(101)
let beat = 60.0 / 140.0
func clock(_ b: Double) -> Double { 0.4 + b * beat }
// D 大调→B 小调桥段→G 大调色彩→D 属和弦回归。每个数字是 MIDI 音高。
let harmony = [[50,54,57,61],[47,50,54,57],[55,59,62,66],[57,61,64,67],
               [47,50,54,57],[52,55,59,62],[55,59,62,66],[57,61,64,67]]
let motifs = [[74,78,81,78,76,74,73,69],[78,81,83,81,78,76,74,73],
              [74,73,71,66,69,71,73,76],[79,78,76,74,71,73,76,78]]
for bar in 0..<56 {
    let section = bar / 8
    let chord = harmony[(bar / 2 + (section == 3 ? 4 : 0)) % harmony.count]
    let base = Double(bar * 4)
    for q in 0..<4 {
        hotpot.drum(clock(base + Double(q)), 0, q == 0 ? 0.50 : 0.37)
        if q % 2 == 1 { hotpot.drum(clock(base + Double(q)), 1, section == 0 ? 0.17 : 0.25, 0.08) }
        hotpot.voice(clock(base + Double(q)), chord[q == 2 ? 2 : 0] - 12, beat * 0.83, 0.24, -0.07, 3)
    }
    for h in 0..<8 {
        hotpot.drum(clock(base + Double(h) / 2), 2, h % 2 == 0 ? 0.14 : 0.09, h % 2 == 0 ? -0.28 : 0.28)
        if bar >= 4 {
            let note = chord[(h + bar % 2) % 4] + 12
            hotpot.voice(clock(base + Double(h)/2), note, 0.60, 0.095, -0.45, 1)
        }
    }
    if bar < HotpotLead.bars.count {
        for n in HotpotLead.bars[bar] {
            let position = base + Double(n.slot) * 0.5
            hotpot.voice(clock(position), n.midi, beat * Double(n.length) * 0.48, 0.16, 0.24, 0)
        }
    } else {
        let motif = motifs[(section + bar / 4) % motifs.count]
        let positions: [Double] = bar % 2 == 0 ? [0,0.75,1,1.5,2.5,3,3.5] : [0,0.5,1.5,2,2.75,3.5]
        for (j,p) in positions.enumerated() {
            let octave = section == 5 ? 12 : 0
            hotpot.voice(clock(base+p), motif[(j+bar%4)%8] + octave, 0.9, section == 3 ? 0.12 : 0.17, 0.32, 0)
        }
    }
    if bar >= 16 && section != 3 {
        for q in [0,2] { for note in chord { hotpot.voice(clock(base+Double(q)), note+12, 1.3, 0.040, 0.05, 2) } }
    }
    if bar % 8 == 7 {
        for p in [3.0,3.25,3.5,3.75] { hotpot.drum(clock(base+p), 1, 0.10 + (p-3)*0.07, -0.18) }
    }
}
// 最后两小节以主和弦与下行答句落地，不在文件边界硬切。
for note in [38,50,57,62,66,69,74] { hotpot.voice(clock(224), note, 4.5, note < 50 ? 0.25 : 0.12, 0, 2) }
hotpot.drum(clock(224), 0, 0.5)
for (j,n) in [81,78,76,74].enumerated() { hotpot.voice(clock(224+Double(j)*0.5), n, 2.6, 0.14, 0.25, 0) }
try hotpot.finish(output + "/rhythm-hotpot.wav", false)

let overture = Score(32)
// 8 个舒缓 3.5 秒乐句，Dadd9 / Bm7 / Gmaj7 / Asus4；28 秒后自然消散。
let pianoChords = [[38,57,62,66,69],[35,54,59,62,66],[31,55,59,62,66],[33,57,62,64,69],
                   [38,57,62,66,73],[35,54,59,62,69],[31,55,59,62,66],[38,57,62,66,74]]
let cantabile = [[78,76,74],[73,74,78],[78,79,78],[76,74,73],[81,78,76],[74,73,71],[74,78,76],[74]]
for phrase in 0..<8 {
    let t = 0.12 + Double(phrase) * 3.5
    let chord = pianoChords[phrase]
    overture.voice(t, chord[0], 4.7, 0.23, -0.30, 2)
    for j in 0..<6 {
        let n = chord[1 + [0,1,2,3,2,1][j]]
        overture.voice(t + Double(j) * 0.48, n, 2.6, 0.10 + Double(j%2)*0.015, -0.14 + Double(j)*0.055, 2)
    }
    for (j,n) in cantabile[phrase].enumerated() {
        overture.voice(t + 0.28 + Double(j) * 0.98, n, phrase == 7 ? 3.8 : 2.2, 0.19, 0.23, 2)
    }
}
try overture.finish(output + "/overture.wav", true)

// 《星火合奏》的左右应答音。单独一轨，让操作者能听出推子与声像的差异。
let spark = Score(2.4)
spark.voice(0.002, 86, 1.45, 0.32, 0, 0)
spark.voice(0.036, 93, 1.1, 0.12, 0, 0)
spark.voice(0.12, 98, 1.76, 0.052, 0, 2)
try spark.finish(output + "/spark.wav", true)
