import AppKit
import SwiftUI

@MainActor func runPageBrowserTests() throws {
    var project = StageProject()
    let a = StagePage(name: "A"), b = StagePage(name: "B"), c = StagePage(name: "C"), d = StagePage(name: "D")
    let first = StageScene(name: "一", pages: [a, b, c])
    let second = StageScene(name: "二", pages: [d])
    project.acts = [ShowAct(scenes: [first]), ShowAct(name: "第二幕", scenes: [second])]
    try expect(!PageBrowserOperations.canMove([b.id], in: project, to: first.id, before: b.id), "拖至自己不预告插入位置")
    try expect(!PageBrowserOperations.canMove([a.id,b.id], in: project, to: first.id, before: c.id), "连续页面拖回原位不提示可放置")
    try expect(!PageBrowserOperations.canMove([d.id], in: project, to: second.id), "末页已在目标场景末尾")
    try expect(!PageBrowserOperations.canMove([b.id], in: project, to: first.id, before: d.id), "落点不在目标场景时拒绝移动")
    try expect(!PageBrowserOperations.canMove([UUID()], in: project, to: first.id), "拒绝已失效的拖动来源")
    try expect(PageBrowserOperations.canMove([b.id,d.id], in: project, to: first.id, before: c.id), "可跨幕插入有效选区")
    let blank = try EditorStore.blank()
    try expect(!blank.canReorderPages, "仅一个场景一页时不提示排序")
    blank.appendPage(StagePage())
    try expect(blank.canReorderPages, "新增页面后即可拖动排序")
    PageBrowserOperations.move([b.id, d.id], in: &project, to: first.id, before: c.id)
    try expect(project.pages.map(\.id) == [a.id, b.id, d.id, c.id], "跨幕多选移动维持原顺序")
    try expect(project.acts[1].scenes[0].pages.isEmpty, "允许空场景接收后续拖放")
    let baseline = project
    PageBrowserOperations.move([b.id, d.id], in: &project, to: first.id, before: b.id)
    try expect(project == baseline, "拖放到选中页面自身不改变顺序")
    PageBrowserOperations.move([a.id], in: &project, to: UUID())
    try expect(project == baseline, "失效场景不会导致页面丢失")
    let copies = PageBrowserOperations.duplicate([a.id, c.id], in: &project)
    try expect(copies.count == 2 && project.pages.count == 6, "复制批量页面创建独立编号")
    try expect(project.pages.map(\.name) == ["A", "A 副本", "B", "D", "C", "C 副本"], "副本紧随各自原页")
    PageBrowserOperations.delete(Set(project.pages.map(\.id)), in: &project)
    try expect(project.pages.count == 6, "阻止删除最后一页")
    PageBrowserOperations.delete(copies, in: &project)
    try expect(project == baseline, "批量删除只影响选区")
    let model = try EditorStore.example()
    let original = model.project
    let ids = Set(original.pages.prefix(2).map(\.id))
    let destination = original.acts.last!.scenes.last!.id
    model.editDocument("批量移动页面") { PageBrowserOperations.move(ids, in: &$0, to: destination) }
    try expect(model.project != original, "编辑器批量移动生效")
    model.undo()
    try expect(model.project == original, "一次撤销完整恢复批量移动")
    model.redo()
    try expect(model.project.acts.last!.scenes.last!.pages.suffix(2).map(\.id) == original.pages.prefix(2).map(\.id), "重做保持页面顺序")
}
