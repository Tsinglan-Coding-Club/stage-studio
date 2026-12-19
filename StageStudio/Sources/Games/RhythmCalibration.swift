import Foundation

private func rhythmMedian(_ values: [Double]) -> Double {
    let a = values.sorted(); guard !a.isEmpty else { return 0 }
    return a.count % 2 == 1 ? a[a.count/2] : (a[a.count/2-1]+a[a.count/2])/2
}
struct RhythmCalibrationEstimate {
    var count: Int
    var used: Int
    var rejected: Int
    var ready: Bool
    var averageBPM: Double?
    var tempoIntervals: Int = 0
    var spreadMS: Double = 0
    var offsetMS: Double = 0
    var firstBeatSeconds: Double = 0
    var message: String = L("至少采集8拍；跟拍不是硬件延迟测量", "Tap at least 8 beats. This does not measure hardware latency.")
}
final class RhythmTempoCalibrator {
    private(set) var samples: [Double] = []
    private var rejected = 0
    private(set) var interval: ClosedRange<Double>?
    func selectInterval(start: Double, end: Double) throws {
        guard start.isFinite, end.isFinite, start >= 0, end > start, end <= 86400 else { throw RhythmError.invalid("估速选段无效") }
        interval = start...end; samples = []; rejected = 0
    }
    func reset() { samples = []; rejected = 0 }
    @discardableResult func add(_ time: Double) throws -> Bool {
        guard time.isFinite, abs(time) <= 86400 else { throw RhythmError.invalid("拍掌时间必须有限") }
        if let interval, !interval.contains(time) { rejected += 1; return false }
        if time < 0 || samples.last.map({time-$0 < 0.1-1e-10}) == true { rejected += 1; return false }
        samples.append(time); if samples.count > 64 { samples.removeFirst() }; return true
    }
    func estimate() -> RhythmCalibrationEstimate {
        let intervals = zip(samples.dropFirst(),samples).map(-)
        var result = RhythmCalibrationEstimate(count:samples.count,used:samples.count,rejected:rejected,ready:false,averageBPM:nil)
        guard !intervals.isEmpty else { return result }
        let valid = intervals.filter {$0 >= 0.1-1e-10 && $0 <= 60+1e-10}
        guard !valid.isEmpty else { result.used = 0; result.rejected += intervals.count; return result }
        var center = rhythmMedian(valid)
        let mad = rhythmMedian(valid.map {abs($0-center)})
        let cutoff = max(center*0.04,min(center*0.20,3*1.4826*mad))
        let inliers = valid.filter {abs($0-center) <= cutoff+1e-12}
        guard !inliers.isEmpty else {
            result.used = 0; result.rejected += intervals.count
            result.message = L("跟拍间隔差异过大，请跟随连续的四分拍重试", "The taps vary too much. Try again on consecutive quarter notes.")
            return result
        }
        center = rhythmMedian(inliers)
        let errors = inliers.map {abs($0-center)}.sorted()
        let spread = errors[max(0,Int(ceil(Double(errors.count)*0.90))-1)]
        result.used = inliers.count+1; result.rejected += intervals.count-inliers.count
        result.averageBPM = min(600,max(1,60/center)); result.tempoIntervals = inliers.count; result.spreadMS = spread*1000
        result.ready = result.used >= 8 && Double(inliers.count) >= Double(intervals.count)*0.75 && spread <= min(0.060,center*0.06)
        if result.ready { result.message = L("请试听核对；持续隔拍或每拍两次无法自动区分", "Listen to check the tempo. Tapping every other beat or twice per beat can give half or double the tempo.") }
        return result
    }
}
final class RhythmBeatCalibrator {
    let period: Double, base: Double, center: Double, inputOffset: Double
    private var samples: [Double] = [], tempoTimes: [Double] = []
    private var lastTime: Double?, lastIndex: Int?
    private var rejected = 0
    init(bpm: Double, baseStartSeconds: Double, currentOffsetMS: Double = 0, inputOffsetMS: Double = 0) throws {
        guard [bpm,baseStartSeconds,currentOffsetMS,inputOffsetMS].allSatisfy({$0.isFinite}), (1...600).contains(bpm), (0...86400).contains(baseStartSeconds), abs(currentOffsetMS) <= 86400000, abs(inputOffsetMS) <= 60000, baseStartSeconds+currentOffsetMS/1000 >= 0 else { throw RhythmError.invalid("校准参数无效") }
        period = 60/bpm; base = baseStartSeconds; center = currentOffsetMS/1000; inputOffset = inputOffsetMS/1000
    }
    private func wrap(_ v: Double) -> Double { v-period*floor((v+period/2)/period) }
    @discardableResult func add(_ time: Double) throws -> Bool {
        guard time.isFinite, abs(time) <= 86400 else { throw RhythmError.invalid("拍掌时间必须有限") }
        let t = time-inputOffset
        if time >= 0 && (tempoTimes.last.map {time-$0 >= 0.10} ?? true) { tempoTimes.append(time); if tempoTimes.count > 64 { tempoTimes.removeFirst() } }
        let index = Int(floor((t-base-center)/period+0.5))
        if index < 0 || lastTime.map({t-$0 < period*0.35}) == true || lastIndex.map({index <= $0}) == true { rejected += 1; return false }
        lastTime = t; lastIndex = index; samples.append(center+wrap(t-base-Double(index)*period-center)); if samples.count > 64 { samples.removeFirst() }; return true
    }
    func estimate() -> RhythmCalibrationEstimate {
        let intervals = max(0,tempoTimes.count-1)
        var r = RhythmCalibrationEstimate(count:samples.count,used:0,rejected:rejected,ready:false,averageBPM:intervals > 0 ? 60*Double(intervals)/(tempoTimes.last!-tempoTimes.first!) : nil,tempoIntervals:intervals,offsetMS:center*1000,firstBeatSeconds:base+center)
        guard !samples.isEmpty else { return r }
        let seed = samples.min {a,b in rhythmMedian(samples.map {abs(wrap($0-a))}) < rhythmMedian(samples.map {abs(wrap($0-b))})}!
        let unwrapped = samples.map {seed+wrap($0-seed)}, mid = rhythmMedian(samples.map {seed+wrap($0-seed)})
        let mad = rhythmMedian(unwrapped.map {abs($0-mid)}), cutoff = max(0.040,min(period*0.20,3*1.4826*rhythmMedian(unwrapped.map {abs($0-mid)})))
        let inliers = unwrapped.filter {abs($0-mid) <= cutoff+1e-12}
        guard !inliers.isEmpty else { r.rejected += samples.count; r.spreadMS = mad*1000; return r }
        let value = rhythmMedian(inliers), errors = inliers.map {abs($0-value)}.sorted()
        let spread = errors[max(0,Int(ceil(Double(errors.count)*0.90))-1)]*1000, offset = center+wrap(value-center)
        let boundary = abs(wrap(offset-center)) > period/2-0.015
        r.used = inliers.count; r.rejected += samples.count-inliers.count; r.offsetMS = (offset*100000).rounded()/100; r.firstBeatSeconds = base+offset; r.spreadMS = spread
        r.ready = inliers.count >= 8 && Double(inliers.count) >= Double(samples.count)*0.75 && spread <= 60 && !boundary && base+offset >= 0
        r.message = boundary ? L("接近半拍边界，请先手动粗调", "Nearly half a beat off. Adjust the first beat manually first.") : r.ready ? L("结果可预览；整拍错位需手动调整首拍", "Preview the result. For whole-beat errors, adjust the first beat manually.") : L("请继续稳定跟拍", "Keep tapping a steady beat.")
        return r
    }
}
