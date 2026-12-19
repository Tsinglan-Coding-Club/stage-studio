import Foundation

/// 事件时间按主机接收时间排序；结清水位之后最多保留 20 ms 的乱序余量。
/// 水位之前的输入永不回写已判定状态，避免发声却无法改变漏拍的假响应。
struct PlaybackInputQueue {
    static let reorderWindow = 0.020
    struct Input {
        let player: Int
        let hostTime: Double
        let elapsed: Double
        let sequence: Int
    }
    private(set) var watermark = -Double.infinity
    private var pending: [Input] = []
    private var sequence = 0
    mutating func reset(at time: Double) {
        pending.removeAll(keepingCapacity: true)
        watermark = time.nextDown
    }
    mutating func enqueue(player: Int, hostTime: Double, elapsed: Double) -> Bool {
        guard hostTime.isFinite, elapsed.isFinite, elapsed > watermark else { return false }
        pending.append(Input(player: player, hostTime: hostTime, elapsed: elapsed, sequence: sequence))
        sequence += 1
        return true
    }
    mutating func drain(through time: Double) -> [Input] {
        guard time.isFinite, time >= watermark else { return [] }
        let ready = pending.filter { $0.elapsed <= time }.sorted {
            $0.hostTime == $1.hostTime ? $0.sequence < $1.sequence : $0.hostTime < $1.hostTime
        }
        pending.removeAll { $0.elapsed <= time }
        watermark = time
        return ready
    }
}
