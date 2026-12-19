import Foundation
import AppKit
import SwiftUI

@MainActor func runSettlementEditorTests() throws {
    let first = StagePage(name: "游戏"), second = StagePage(name: "返场")
    let pages = [first, second]
    var rule = Settlement()
    rule.action = .next
    try expect(SettlementEditorLogic.destination(rule, pageID: first.id, pages: pages)?.id == second.id, "结算下一页按最新页面顺序解析")
    try expect(SettlementEditorLogic.destination(rule, pageID: second.id, pages: pages) == nil, "最后一页不能伪造下一页")
    rule.action = .jump; rule.destination = second.id
    try expect(SettlementEditorLogic.destination(rule, pageID: first.id, pages: Array(pages.reversed()))?.id == second.id, "重排页面保留稳定结算目标")
    try expect(SettlementEditorLogic.warnings(rule, pageID: first.id, pages: [first]).contains { $0.contains("目标页") }, "删除目标页给出修复提示")
    rule.destination = first.id; rule.timing = .immediate
    try expect(SettlementEditorLogic.warnings(rule, pageID: first.id, pages: pages).contains { $0.contains("循环") }, "即时自跳转识别循环")
    rule.action = .retryRound; rule.retryLimit = 0
    try expect(SettlementEditorLogic.warnings(rule, pageID: first.id, pages: pages).contains { $0.contains("次数") }, "自动重试需要次数上限")
    rule.retryLimit = 3; rule.audio = .stop; rule.timing = .musicEnd
    try expect(SettlementEditorLogic.warnings(rule, pageID: first.id, pages: pages).contains { $0.contains("音乐立即停止") }, "停止与音乐结束等待冲突")
    rule.audio = .keep; rule.timing = .manual
    try expect(SettlementEditorLogic.warnings(rule, pageID: first.id, pages: pages).isEmpty, "人工锁定与有限重试有效")
    rule.screen = .picture
    try expect(SettlementEditorLogic.warnings(rule, pageID: first.id, pages: pages).contains { $0.contains("图片") }, "备用图片缺失可定位")
    try expect(ResultAction.allCases.allSatisfy { !$0.title.isEmpty } && ResultScreen.allCases.allSatisfy { !$0.title.isEmpty } && ResultAudio.allCases.allSatisfy { !$0.title.isEmpty } && ResultTiming.allCases.allSatisfy { !$0.title.isEmpty }, "全部结算能力具备界面名称")
    let editor = try EditorStore.example()
    guard let page = editor.project.pages.first(where: { $0.game != nil }) else { throw StudioError.invalid("示例缺少游戏页") }
    editor.selectPage(page.id)
    let view = NSHostingView(rootView: SettlementEditor(model: editor).frame(width: 1020, height: 675))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1020, height: 675), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false; window.appearance = NSAppearance(named: .aqua); window.contentView = view
    view.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.15))
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw StudioError.invalid("结算界面不能渲染") }
    view.cacheDisplay(in: view.bounds, to: rep)
    let png = rep.representation(using: .png, properties: [:])!
    let directory = URL(fileURLWithPath: "tmp/studio/screens")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try png.write(to: directory.appendingPathComponent("settlement-editor.png"))
    try expect(png.count > 12000, "结算编辑器完整原生离屏渲染")
    try expect(editor.pageID == page.id && editor.player == nil, "结算预览不进入真实演出或改变页面")
    window.contentView = nil; window.close()

}
