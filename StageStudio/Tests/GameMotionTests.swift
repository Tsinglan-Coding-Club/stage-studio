import AppKit

func runGameMotionTests() throws {
    let a = GameAction(event: "custom", target: "shape", motion: .move, delay: 0.2, duration: 0.4)
    try expect(abs(GameMotionTiming.span([a])-0.69) < 0.00001, "时间轴根据事件动作实际终点留出余量")
    try expect(GameMotionTiming.span([]) == 0.5, "没有动作仍保留有效时间范围")
    try expect(GameMotionTiming.time(-20, width: 100, span: 2) == 0 && GameMotionTiming.time(120, width: 100, span: 2) == 2, "定位限制在可见时间范围")
    try expect(GameMotionTiming.time(25, width: 100, span: 2) == 0.5, "鼠标位置换算为共享时钟秒数")
    try expect(GameMotionTiming.shifted(0.2, delta: -100, width: 100, span: 2) == 0, "拖动动作不能产生负延迟")
    try expect(GameMotionTiming.shifted(59, delta: 200, width: 100, span: 2) == 60, "拖动动作遵守数据时长边界")
    try expect(GameMotionTiming.shifted(0.2, delta: 40, width: 0, span: 2) == 0.2, "收起时间轴不产生无效数值")
    let longest = GameAction(event: "custom", target: "shape", motion: .move, delay: 60, duration: 60)
    try expect(GameMotionTiming.span([longest]) == 120, "最长动作的时间范围不超出模拟时钟上限")
    for curve in GameCurve.allCases {
        try expect(curve.sample(0) == 0 && curve.sample(1) == 1, "曲线 \(curve.title) 的预览端点与执行一致")
    }
    var b = GameValueBinding(metric: "custom-value", target: "shape", property: .horizontal)
    b.sourceMin = 10; b.sourceMax = 20; b.lower = 100; b.upper = -100
    try expect(b.map(15) == 0 && b.map(9) == 100 && b.map(21) == -100, "数值绑定允许反向映射并限制来源边界")
    try expect(a.fraction(at: 0.1, since: 0) == nil && a.fraction(at: 0.4, since: 0) != nil, "动作延迟必须在共享事件时间后生效")
}
