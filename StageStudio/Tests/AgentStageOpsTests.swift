import AppKit
import Foundation

@MainActor func runAgentStageOpsTests() throws {
    let store = try PackageStore()
    let assets = StudioAssets(store: store)
    let project = StageProject(title: "AI 舞台测试")
    let policy = AgentMediaPolicy()

    // 1. Atomic multi-op batch using @tempIDs across master, textStyle, slide, SVG, text spans, motion, subtitles, cues.
    let ops: [JSONValue] = [
        .object([
            "op": .string("upsert_master"),
            "tempID": .string("@master_night"),
            "name": .string("夜空母版"),
            "background": .string("#0E1A2E"),
            "backgroundSVG": .string(##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2560 800"><rect width="2560" height="800" fill="#10203A"/></svg>"##)
        ]),
        .object([
            "op": .string("upsert_text_style"),
            "tempID": .string("@title_style"),
            "name": .string("主标题样式"),
            "fontSize": .int(132),
            "color": .string("#FFE8B0"),
            "bold": .bool(true),
            "alignment": .string("center")
        ]),
        .object([
            "op": .string("add_slide"),
            "tempID": .string("@opening"),
            "name": .string("开场页"),
            "master": .string("@master_night"),
            "transition": .string("dissolve"),
            "transitionDuration": .double(0.8)
        ]),
        .object([
            "op": .string("add_text_layer"),
            "tempID": .string("@headline"),
            "slide": .string("@opening"),
            "text": .string("星火序曲 · 2026"),
            "textStyle": .string("@title_style"),
            "transform": .object(["x": .int(1280), "y": .int(360), "width": .int(1600), "height": .int(200)]),
            "spans": .array([
                .object(["match": .string("2026"), "color": .string("#5BD6FF"), "italic": .bool(true)])
            ])
        ]),
        .object([
            "op": .string("add_shape_layer"),
            "tempID": .string("@badge_a"),
            "slide": .string("@opening"),
            "shape": .string("star"),
            "fill": .string("#FFDA7C"),
            "transform": .object(["x": .int(400), "y": .int(400), "width": .int(120), "height": .int(120)])
        ]),
        .object([
            "op": .string("add_shape_layer"),
            "tempID": .string("@badge_b"),
            "slide": .string("@opening"),
            "shape": .string("circle"),
            "fill": .string("#61E1CB"),
            "transform": .object(["x": .int(2160), "y": .int(320), "width": .int(120), "height": .int(120)])
        ]),
        .object([
            "op": .string("arrange_layers"),
            "slide": .string("@opening"),
            "layers": .array([.string("@badge_a"), .string("@badge_b")]),
            "action": .string("top")
        ]),
        .object([
            "op": .string("set_layer_motion"),
            "slide": .string("@opening"),
            "layer": .string("@badge_a"),
            "entrance": .string("rise"),
            "motionDuration": .double(0.7),
            "magicKey": .string("spark"),
            "keyframes": .array([
                .object(["time": .int(0), "transform": .object(["x": .int(400), "y": .int(320), "width": .int(120), "height": .int(120)])]),
                .object(["time": .double(2.5), "transform": .object(["x": .int(900), "y": .int(240), "width": .int(150), "height": .int(150)]),
                         "curve": .string("easeInOut"),
                         "path": .object(["dx1": .int(120), "dy1": .int(-80), "dx2": .int(-80), "dy2": .int(-40)])])
            ]),
            "beatMotion": .object(["effect": .string("scale"), "strength": .double(0.25), "interval": .string("beat")])
        ]),
        .object([
            "op": .string("set_subtitles"),
            "slide": .string("@opening"),
            "srt": .string("1\n00:00:01,000 --> 00:00:03,500\n灯光亮起。\n\n2\n00:00:04,000 --> 00:00:06,000\n演出开始。\n")
        ]),
        .object([
            "op": .string("set_stage_cues"),
            "slide": .string("@opening"),
            "cues": .array([
                .object(["time": .double(5.0), "text": .string("准备翻页"), "kind": .string("video")]),
                .object(["time": .double(1.5), "text": .string("演员入场"), "kind": .string("cast")])
            ])
        ])
    ]

    let outcome = try AgentStageOps.apply(
        ops: ops, summary: "Build opening", dryRun: false,
        project: project, assets: assets, currentPageID: project.pages.first?.id,
        mediaPolicy: policy
    )
    try expect(outcome.afterProject.pages.count == 2, "新增页面应使总页数为 2")
    try expect(outcome.afterProject.design?.masters.count == 1, "母版应被创建")
    try expect(outcome.afterProject.design?.textStyles.count == 1, "文字样式应被创建")
    try expect(outcome.createdIDs["@opening"] != nil && outcome.createdIDs["@headline"] != nil, "@tempID 应写入 createdIDs")
    let opening = outcome.afterProject.pages[1]
    try expect(opening.masterID != nil, "开场页应绑定新建母版")
    let headline = opening.layers.first { $0.kind == .text }!
    try expect(headline.textDetails?.spans.count == 1, "子串高亮应正确换算 UTF-16 span")
    let badgeA = opening.layers.first { $0.name == StudioShape.star.title }!
    let badgeB = opening.layers.first { $0.name == StudioShape.circle.title }!
    try expect(abs(badgeA.transform.rect.minY - badgeB.transform.rect.minY) < 0.01, "arrange_layers top 应对齐顶部")
    try expect(badgeA.keyframes.count == 2 && badgeA.beatMotion?.effect == .scale, "动效关键帧与节拍律动应写入")
    try expect(opening.subtitleTrack?.items.count == 2, "SRT 字幕应正确解析写入")
    try expect(opening.stageCues?.map(\.text) == ["演员入场", "准备翻页"], "舞台提示应按时间排序")

    // Merge staging assets so subsequent macro tests can inspect cleanly
    _ = try outcome.assetSession.mergeInto(store)
    let updated = outcome.afterProject

    // 2. Atomic rollback on invalid op: original project untouched, throws AgentError
    let badOps: [JSONValue] = [
        .object(["op": .string("rename_show"), "title": .string("Should Roll Back")]),
        .object(["op": .string("add_text_layer"), "slide": .string("@missing_slide"), "text": .string("Bad")])
    ]
    var threw = false
    do {
        _ = try AgentStageOps.apply(ops: badOps, summary: "Bad", dryRun: false,
                                    project: updated, assets: assets, currentPageID: nil, mediaPolicy: policy)
    } catch { threw = true }
    try expect(threw && updated.title == "AI 舞台测试", "异常步骤应整批回滚且不修改原工程")

    // 3. Stage macros: palette theme, magic move pairing, layout preset
    let dup = try AgentStageOps.apply(
        ops: [
            .object(["op": .string("add_slide"), "tempID": .string("@second"), "name": .string("应答页"), "afterSlide": .int(2)]),
            .object(["op": .string("add_shape_layer"), "slide": .string("@second"), "name": .string(StudioShape.star.title),
                     "shape": .string("star"), "fill": .string("#FFDA7C"),
                     "transform": .object(["x": .int(1800), "y": .int(220), "width": .int(160), "height": .int(160)])])
        ],
        summary: "Add second slide", dryRun: false,
        project: updated, assets: assets, currentPageID: opening.id, mediaPolicy: policy
    )
    _ = try dup.assetSession.mergeInto(store)

    let paired = try AgentMacros.apply(
        macro: "pair_magic_move",
        args: ["fromSlide": .int(2), "toSlide": .int(3), "duration": .double(1.1)],
        summary: "Pair magic move", dryRun: false,
        project: dup.afterProject, assets: assets, currentPageID: opening.id
    )
    try expect(paired.afterProject.pages[2].transition == .magicMove, "pair_magic_move 应开启神奇移动")
    try expect(paired.afterProject.pages[1].layers.contains { $0.magicKey != nil } &&
               paired.afterProject.pages[2].layers.contains { $0.magicKey != nil }, "同名图层应自动配对 magicKey")

    let themed = try AgentMacros.apply(
        macro: "apply_palette_theme",
        args: ["background": .string("#14192D"), "textColor": .string("#FFF4DC")],
        summary: "Palette theme", dryRun: false,
        project: paired.afterProject, assets: assets, currentPageID: opening.id
    )
    try expect(themed.afterProject.pages[0].background == "#14192D", "apply_palette_theme 应统一背景色")

    let laidOut = try AgentMacros.apply(
        macro: "apply_stage_layout",
        args: ["slide": .int(1), "preset": .string("safe_center_callout"), "title": .string("欢迎来到舞台"), "subtitle": .string("32:10 全宽设计")],
        summary: "Layout preset", dryRun: false,
        project: themed.afterProject, assets: assets, currentPageID: nil
    )
    _ = try laidOut.assetSession.mergeInto(store)
    try expect(laidOut.afterProject.pages[0].layers.count >= 3, "safe_center_callout 应生成卡片与标题图层")
}
