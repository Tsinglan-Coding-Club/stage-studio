import AppKit
import SwiftUI

/// 同一个隐藏窗口、同一份中文文稿，保留真实画布和 TextKit 输入响应链。
@MainActor func runLiveLanguageTests() throws {
    let initial = StudioLanguage.current
    defer { StudioLanguage.current = initial }
    StudioLanguage.current = .chinese
    let editor = try EditorStore.example()
    editor.selectPage(editor.project.pages[1].id)
    let layer = editor.page.layers[2]
    editor.selectLayer(layer.id)
    let baseline = editor.state
    let app = StudioApplication(editor)
    var menu = app.makeMenuBar()
    editor.studioUI.languageChanged = { menu = app.makeMenuBar() }
    defer { editor.studioUI.languageChanged = nil }
    let view = NSHostingView(rootView: StudioRoot(model:editor))
    let size = CGSize(width: 1240, height: 760)
    let window = NSWindow(contentRect: CGRect(origin:.zero,size:size),styleMask:.borderless,backing:.buffered,defer:false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    defer { window.contentView = nil; window.close() }
    let target = URL(fileURLWithPath: "tmp/studio/language-switch", isDirectory: true)
    try FileManager.default.createDirectory(at:target,withIntermediateDirectories:true)
    func flush() {
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until:Date().addingTimeInterval(0.12))
        view.layoutSubtreeIfNeeded()
    }
    func grab(_ file: String) throws -> NSBitmapImageRep {
        flush()
        guard let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw StudioError.invalid("无法读取整窗") }
        view.cacheDisplay(in:view.bounds,to:rep)
        guard let data = rep.representation(using:.png,properties:[:]) else { throw StudioError.invalid("无法输出整窗") }
        try data.write(to:target.appendingPathComponent(file + ".png"))
        return rep
    }
    func titles(_ menu: NSMenu) -> [String] {
        menu.items.flatMap { item in [item.title] + (item.submenu.map(titles) ?? []) }
    }
    try expect(titles(menu).contains("显示") && titles(menu).contains("转场库…"), "初次建立中文菜单")
    try expect(menu.items.first?.title == "Stage Studio" && titles(menu).contains("关于 Stage Studio")
               && titles(menu).contains("Stage Studio 操作指南"), "中文菜单使用英文产品名")
    let a = try grab("01 Chinese")
    editor.editText(layer.id,selectAll:true); flush()
    guard let input = editor.inlineView else { throw StudioError.invalid("离屏画布没有建立原生文字输入控件") }
    input.setSelectedRange(NSRange(location:1,length:2))
    input.setMarkedText("qin",selectedRange:NSRange(location:3,length:0),replacementRange:input.selectedRange())
    try expect(!editor.setInterfaceLanguage(.english,defaults:nil) && input.hasMarkedText() && editor.state == baseline,
               "真实输入法候选期间不切换或提交文字")
    input.insertText("声从",replacementRange:input.markedRange())
    input.setSelectedRange(NSRange(location:1,length:2))
    let preserved = editor.state
    try expect(editor.setInterfaceLanguage(.english,defaults:nil), "预编辑结束后可立即切换")
    flush()
    try expect(editor.inlineView === input && input.selectedRange() == NSRange(location:1,length:2) &&
               editor.state == preserved, "切语言保留原位文字控件和范围")
    try expect(titles(menu).contains("View") && titles(menu).contains("Transitions…") &&
               !titles(menu).contains("转场库…"), "英文菜单即时生效")
    try expect(menu.items.first?.title == "Stage Studio" && titles(menu).contains("About Stage Studio")
               && titles(menu).contains("Stage Studio User Guide"), "英文菜单与中文菜单共用产品名")
    editor.finishInlineText(cancel:true)
    try expect(editor.state == baseline && !editor.dirty, "取消未提交文字恢复选区和文稿")
    let b = try grab("02 English")
    try expect(editor.setInterfaceLanguage(.chinese,defaults:nil), "恢复中文")
    let c = try grab("03 Chinese")
    try expect(editor.state == baseline && !editor.dirty && editor.undoTitle == nil, "完整往返无撤销或保存状态变化")
    try expect(titles(menu).contains("显示") && !titles(menu).contains("View"), "原窗口中文菜单恢复")
    func difference(_ p: NSBitmapImageRep, _ q: NSBitmapImageRep, rect: CGRect) -> Int {
        let scaleX = CGFloat(p.pixelsWide)/size.width, scaleY = CGFloat(p.pixelsHigh)/size.height
        var changes = 0
        for y in stride(from:Int(rect.minY*scaleY), to:Int(rect.maxY*scaleY), by:3) {
            for x in stride(from:Int(rect.minX*scaleX), to:Int(rect.maxX*scaleX), by:3) {
                if p.colorAt(x:x,y:y) != q.colorAt(x:x,y:y) { changes += 1 }
            }
        }
        return changes
    }
    for region in [CGRect(x:20,y:0,width:1200,height:95),CGRect(x:992,y:114,width:235,height:510)] {
        let mixed = difference(a,b,rect:region), restored = difference(a,c,rect:region)
        try expect(mixed > 60 && restored < mixed, "工具栏、检查器更换语言后实际重绘并恢复 \(mixed) / \(restored)")
    }
}
