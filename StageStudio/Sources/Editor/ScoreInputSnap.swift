import Foundation

/// 粗时值保留十六分精度；细时值和附点使用更细的共同网格。
enum ScoreInputSnap {
    static func ticks(denominator:Int,dots:Int)->Int {
        let base=512/max(16,denominator)
        return max(1,base/(1<<max(0,min(3,dots))))
    }
    static func beat(_ raw:Double,meter:Int,denominator:Int,dots:Int)->Double {
        guard raw.isFinite,meter>0 else{return 0}
        let step=ticks(denominator:denominator,dots:dots)
        let last=(meter*128-1)/step*step
        let snapped=(raw*128/Double(step)).rounded()*Double(step)
        return max(0,min(Double(last),snapped))/128
    }
}

/// 暂时无法解析的 A/B 输入不能清除之前可恢复的有效设置。
struct ScoreRecoveryRehearsal {
    var lastValid:RhythmRehearsalConfig?
    mutating func applying(to draft:RhythmConfig,dirty:Bool,candidate:RhythmRehearsalConfig?)->RhythmConfig {
        var result=draft
        if dirty {
            if let candidate {lastValid=candidate}
            if let lastValid {result.rehearsal=lastValid}
        } else {lastValid=draft.rehearsal}
        return result
    }
}
