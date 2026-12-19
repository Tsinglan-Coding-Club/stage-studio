import AppKit
import SwiftUI

@MainActor func runScorePageTests() throws {
    typealias Layout = ScorePageLayout
    let sample = try ScoreToken.parse("4 8. 16 4~ 4 | 4 8 8 r4 4 | 2 2")
    let bars = Array(repeating: sample, count: 8).flatMap { $0 }
    let part = Layout.Part(player: 0, bars: bars)
    let page = Layout(parts: [part], meter: 4, width: 960, zoom: 1)
    let large = Layout(parts: [part], meter: 4, width: 960, zoom: 1.5)
    try expect(large.systems.count > page.systems.count && page.systems.count > 1, "放大时重新折行")
    try expect(page.systems.flatMap { $0.measures.map(\.id) } == Array(bars.indices), "折行不漏小节或重复小节")
    let nextRow = page.systems[1]
    let end = page.dragEnd(from: page.systems[0], at: CGPoint(x: nextRow.measures[0].x(0), y: page.systems[0].height + nextRow.staves[0].middle))
    try expect(end?.bar == nextRow.id, "跨行拖选落到下一谱行的首小节")
    let previous = page.dragEnd(from: nextRow, at: CGPoint(x: page.systems[0].measures[0].x(0), y: -20))
    try expect(previous?.bar == 0, "反向拖选能回到上一行")
    for row in page.systems {
        let staff = row.staves[0]
        for bar in row.measures {
            try expect(page.systemID(for: bar.id) == row.id, "逐小节定位谱行")
            try expect(bar.x(0) - bar.left > row.spacing, "小节线与首音留白")
            for (i,x) in bar.centers(bars[bar.id]).enumerated() {
                let at = row.hit(CGPoint(x: x, y: staff.middle), parts: page.parts)
                try expect(at?.note == i && at?.bar == bar.id && at?.player == 0, "每个音符从绘制中心命中")
                let onset = bars[bar.id].prefix(i).reduce(0) { $0 + $1.beats }
                try expect(abs((at?.beat ?? -1) - onset) < 1e-8, "附点、休止与稀疏小节坐标可逆")
            }
        }
    }
    let dense = [Array(repeating: RhythmNote(denominator: 64), count: 64)]
    let denseRow = Layout(parts: [.init(player: 0, bars: dense)], meter: 4, width: 480, zoom: 1).systems[0]
    let centers = denseRow.measures[0].centers(dense[0])
    try expect(denseRow.width > 480 && zip(centers, centers.dropFirst()).allSatisfy { $1 - $0 > 20 }, "密集小节可横移，音符不重叠")
    let b = Layout.Part(player: 1, bars: try ScoreToken.parse("4@60 4@67 4@72 4@77"))
    let ensemble = Layout(parts: [part,b], meter: 4, width: 960, zoom: 1)
    let row = ensemble.systems[0], second = row.staves[1]
    for note in b.bars[0] {
        let y = ScoreEngraving.y(for: note, pitched: true, middleY: second.middle, spacing: row.spacing)
        try expect(second.pitch(at: y, spacing: row.spacing) == note.midiPitch, "五线谱输入按谱位反算音高")
    }
    let position = row.hit(CGPoint(x: row.measures[0].x(2), y: second.middle), parts: ensemble.parts)
    try expect(position?.player == 1 && position?.note == 2, "总谱命中正确声部")
    try expect(row.hit(CGPoint(x: row.measures[1].x(0), y: second.middle), parts: ensemble.parts) == nil, "缺失小节不偏移到其他声部")
    try expect(ScoreNotePosition.step(in: bars, bar: 0, note: 4, delta: 1) == .init(bar: 1, note: 0, beat: 0), "右移进入下一小节")
    try expect(ScoreNotePosition.step(in: bars, bar: 1, note: 0, delta: -1) == .init(bar: 0, note: 4, beat: 3), "左移回到前一小节最后一音")
    try expect(ScoreNotePosition.step(in: bars, bar: 0, note: 0, delta: -1) == nil, "乐句边界不越界")
    try expect(ScoreNotePosition.step(in: bars, bar: 0, note: nil, delta: 1, cursor: 1.5)?.beat == 1.75, "光标在两音之间右移到下一起音")
    try expect(ScoreNotePosition.step(in: bars, bar: 0, note: nil, delta: -1, cursor: 1.75)?.beat == 1, "光标落在起音上左移不滞留")
    try expect(ScoreNotePosition.step(in: bars, bar: 0, note: nil, delta: -1, cursor: 4)?.beat == 3, "在小节末左移不跳音")
    var linked = try ScoreToken.parse("2 4 4~ | 1~ | 4 4 4 4")
    try ScoreOverwrite.clear(&linked, range: 1...1, meter: 4)
    try expect(linked[0].last?.tieToNext == false && linked[1].allSatisfy(\.isRest), "清空选区解除前一小节的延音")
    try expect(linked[2].first?.isRest == true && linked[2].last?.isRest == false, "清空选区保留尾段时值和后面的独立起音")
    try scorePageWindow()
}

/// 从真实 AppKit 鼠标和按键事件走到草稿，检验谱面并非只能看的缩略预览。
@MainActor private func scorePageWindow() throws {
    let old = StudioLanguage.current, appearance = NSApp.appearance
    defer { StudioLanguage.current = old; NSApp.appearance = appearance }
    for english in [false, true] {
        StudioLanguage.current = english ? .english : .chinese
        NSApp.appearance = NSAppearance(named: .aqua)
        let size = CGSize(width: 1220, height: 760)
        let sample = try ScoreToken.parse("4 8 8 r4 4 | 8. 16 4 r4 4")
        let config = RhythmConfig(players: [RhythmPlayerConfig(phrase: sample), RhythmPlayerConfig(), RhythmPlayerConfig()])
        var edited = config, closed = 0
        let root = ScoreEditor(config: config, musicURL: nil, initialWorkspace: 0,
                               onDraftChange: { edited = $0 }, onClose: { closed += 1 }, onApply: { _ in })
        let host = NSHostingView(rootView: root.frame(width: size.width, height: size.height)
            .environment(\.locale, StudioLanguage.current.locale))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        window.contentView = host
        func settle() {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.12))
            host.layoutSubtreeIfNeeded()
        }
        func snapshot(_ name: String) throws {
            guard let directory = ProcessInfo.processInfo.environment["STUDIO_SCORE_SNAPSHOTS"] else { return }
            let folder = URL(fileURLWithPath: directory).appendingPathComponent(english ? "en" : "zh")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw StudioError.invalid("谱面窗口为空") }
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
        }
        func mouse(_ x: Double, _ y: Double, dy: Double = 0) throws {
            let point = CGPoint(x: x, y: y)
            guard let target = host.hitTest(host.convert(point, to: host.superview)) else { throw StudioError.invalid("无写谱事件接收方") }
            func event(_ type: NSEvent.EventType, _ offset: Double = 0) -> NSEvent {
                let location = host.convert(CGPoint(x: x, y: y+offset), to: nil)
                return NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            }
            if target is NSControl {
                NSApp.postEvent(event(.leftMouseUp), atStart: true)
                target.mouseDown(with: event(.leftMouseDown))
            } else {
                target.mouseDown(with: event(.leftMouseDown))
                if dy != 0 { target.mouseDragged(with: event(.leftMouseDragged, dy)) }
                target.mouseUp(with: event(.leftMouseUp, dy))
            }
            settle()
        }
        func key(_ character: String, _ code: UInt16, flags: NSEvent.ModifierFlags = []) {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                window.sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, characters: character,
                                                  charactersIgnoringModifiers: character, isARepeat: false, keyCode: code)!)
            }
            settle()
        }
        settle()
        let page = ScorePageLayout(parts: [.init(player: 0, bars: sample)], meter: 4, width: size.width-30, zoom: 1)
        let first = page.systems[0].measures[0], second = page.systems[0].measures[1]
        let y = 253 + 19 + page.systems[0].staves[0].middle
        try mouse(size.width - 56, size.height - 62)
        try snapshot("score-text")
        try mouse(size.width - 56, size.height - 62)
        try mouse(first.x(3) + 7, y)
        key("n", 45)
        key("6", 22)
        key("c", 8)
        try mouse(size.width - 56, size.height - 62)
        try snapshot("score-second-bar")
        try expect(edited.players[0].phrase[0].last?.tieToNext == true && edited.players[0].phrase[1][0].pitched, "谱面点选末拍后 N、6、C 跨栏写入二分音符")
        key("\u{1b}", 53)
        try expect(closed == 0, "Esc 退出输入而非关闭草稿")
        try snapshot("score-cross-bar")
        try mouse(size.width - 56, size.height - 62)
        let changed = edited.players[0].phrase
        let newPage = ScorePageLayout(parts: [.init(player: 0, bars: changed)], meter: 4, width: size.width-30, zoom: 1)
        let after = newPage.systems[0].measures[1]
        let mid = 253 + 19 + newPage.systems[0].staves[0].middle
        try mouse(after.x(1)+7, mid)
        key("n",45)
        key("5",23)
        try mouse(after.x(2)+7, mid)
        try snapshot("score-write")
        try expect(edited.players[0].phrase[0] == changed[0] && edited.players[0].phrase[1][2].pitched, "鼠标在第二小节覆盖写入，不触碰第一小节")
        key("\u{1b}",53)
        try mouse(after.x(0)+7, mid + 3*11.5)
        key("\u{f702}",123)
        key("\u{f700}",126)
        try expect(edited.players[0].phrase[0].last?.midiPitch == 61 && edited.players[0].phrase[1].first?.midiPitch == 61, "真实方向键跨小节选音并调整整条延音")
        let modified = edited.players[0].phrase
        let updated = ScorePageLayout(parts: [.init(player: 0, bars: modified)], meter: 4, width: size.width-30, zoom: 1)
        try mouse(updated.systems[0].measures[1].x(2)+7, mid, dy: -10)
        try expect(edited.players[0].phrase[1][2].midiPitch == 73, "在第二小节直接向上拖动两半音")
        NSApp.appearance = NSAppearance(named: .darkAqua)
        settle()
        try snapshot("score-dark")
        try mouse(213, 232)
        try snapshot("score-ensemble")
        let before = edited
        let parts = before.players.enumerated().map { index, p in
            ScorePageLayout.Part(player: index, bars: p.phrase.isEmpty ? [Array(repeating: RhythmNote(),count: 4)] : p.phrase)
        }
        let ensemble = ScorePageLayout(parts: parts, meter: 4, width: size.width-30, zoom: 1).systems[0]
        try mouse(ensemble.measures[0].x(1)+7, 253 + 19 + ensemble.staves[1].middle)
        key("0", 29)
        try expect(edited.players[1].phrase.first?[1].isRest == true && edited.players[0] == before.players[0], "总谱点另一个声部可直接选音并修改")
        try mouse(72, 232)
        try mouse(ensemble.measures[0].x(0)+7, 253 + 19 + ensemble.staves[0].middle)
        key("\u{f703}",124, flags: .shift)
        try snapshot("score-selection")
        key("\u{7f}",51)
        try expect(edited.players[0].phrase.count >= 2 &&
                   edited.players[0].phrase.prefix(2).allSatisfy { abs($0.reduce(0) { $0 + $1.beats } - 4) < 1e-8 },
                   "Shift 加右方向键选小节后保持完整拍数")
        try expect(second.left > first.left && !window.isVisible, "所有录入测试只操作隐藏窗口")
    }
}
