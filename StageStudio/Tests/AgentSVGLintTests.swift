import AppKit
import Foundation

@MainActor func runAgentSVGLintTests() throws {
    // 1. SVG sanitizer security rejection tests
    let dangerousSamples: [(String, String)] = [
        ("script tag", #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><script>alert(1)</script></svg>"#),
        ("event attr", #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><rect width="10" height="10" onload="alert(1)"/></svg>"#),
        ("foreignObject", #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><foreignObject width="10" height="10"><div/></foreignObject></svg>"#),
        ("external href", #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><use href="https://evil.example/x.svg#a"/></svg>"#),
        ("data uri", #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><rect width="10" height="10" fill="url(data:image/png;base64,AAAA)"/></svg>"#),
        ("doctype entity", #"<!DOCTYPE svg [<!ENTITY xxe SYSTEM "file:///etc/passwd">]><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10">&xxe;</svg>"#),
        ("image tag", #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><image href="file:///etc/hosts" width="10" height="10"/></svg>"#),
        ("missing dims", #"<svg xmlns="http://www.w3.org/2000/svg"><rect width="10" height="10"/></svg>"#)
    ]
    for (label, svg) in dangerousSamples {
        var rejected = false
        do { _ = try AgentSVGSanitizer.validate(svg) }
        catch let error as AgentError where error.code == .svgRejected { rejected = true }
        catch { rejected = true }
        try expect(rejected, "SVG 净化器应拒绝：\(label)")
    }

    // Oversize check (>2 MB)
    let huge = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><desc>"# + String(repeating: "A", count: 2 * 1024 * 1024 + 100) + "</desc></svg>"
    var hugeRejected = false
    do { _ = try AgentSVGSanitizer.validate(huge) } catch { hugeRejected = true }
    try expect(hugeRejected, "SVG 净化器应拒绝超过 2 MB 的内容")

    // Valid SVG ingest into PackageStore
    let validSVG = ##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2560 800"><defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0%" stop-color="#14233C"/><stop offset="100%" stop-color="#2E1B47"/></linearGradient></defs><rect width="2560" height="800" fill="url(#g)"/><circle cx="1920" cy="360" r="180" fill="#FFE8B0" opacity="0.25"/></svg>"##
    let store = try PackageStore()
    let assets = StudioAssets(store: store)
    let svgAsset = try AgentSVGSanitizer.ingestSVG(validSVG, name: "stage-backdrop", into: assets)
    try expect(assets.image(svgAsset.id) != nil, "合法内联 SVG 应成功光栅化并入池")

    // 2. Deterministic 32:10 layout linter
    var badPage = StagePage(name: "Lint Page", background: "#FFFFFF")
    var tinyLowContrast = StageLayer(kind: .text, name: "Tiny", transform: .init(x: 1280, y: 400, width: 800, height: 120),
                                     text: "几乎看不见的小字", color: "#EEEEEE", fontSize: 18)
    tinyLowContrast.magicKey = "orphan"
    let offStage = StageLayer(kind: .text, name: "OffStage", transform: .init(x: 3400, y: 400, width: 400, height: 120),
                              text: "越界", color: "#000000", fontSize: 48)
    let overlap = StageLayer(kind: .text, name: "Overlap", transform: .init(x: 1280, y: 400, width: 800, height: 120),
                             text: "重叠文字", color: "#111111", fontSize: 48)
    badPage.layers = [tinyLowContrast, offStage, overlap]
    let project = StageProject(acts: [ShowAct(scenes: [StageScene(pages: [badPage])])])

    let lint = try AgentInspection.analyzeSlideLayout(project: project, pageID: badPage.id, assets: assets)
    let codes = Set((lint.objectValue?.array("findings") ?? []).compactMap { $0.objectValue?.string("code") })
    try expect(codes.contains("OFF_STAGE"), "应检出越界图层")
    try expect(codes.contains("FONT_TOO_SMALL"), "应检出过小字号")
    try expect(codes.contains("LOW_CONTRAST"), "应检出低对比度文字")
    try expect(codes.contains("TEXT_OVERLAP"), "应检出文字行重叠")
    try expect(codes.contains("UNPAIRED_MAGIC_KEY"), "应检出孤立 magicKey")

    // 3. Offscreen PNG rendering + Storyboard + Transition midpoint
    var cleanPage = StagePage(name: "Render 1", background: "#0F1D32")
    let bgLayer = StageLayer(kind: .image, name: "Backdrop", assetID: svgAsset.id, transform: .full)
    let titleLayer = StageLayer(kind: .text, name: "Title", transform: .init(x: 1280, y: 400, width: 1400, height: 180),
                                text: "Stage Studio 1.7", color: "#FFE8B0", fontSize: 128)
    cleanPage.layers = [bgLayer, titleLayer]
    var page2 = cleanPage.copied()
    page2.name = "Render 2"
    page2.transition = .magicMove
    cleanPage.layers[1].magicKey = "hero"
    page2.layers[1].magicKey = "hero"
    page2.layers[1].transform.x = 760
    let renderProject = StageProject(acts: [ShowAct(scenes: [StageScene(pages: [cleanPage, page2])])], assets: [svgAsset])

    let single = try AgentRenderer.renderSlide(project: renderProject, pageID: cleanPage.id, assets: assets,
                                               width: 640, overlays: ["safeArea", "grid", "layerBounds"])
    defer { try? FileManager.default.removeItem(at: single.fileURL) }
    try expect(single.width == 640 && single.height == 200 && single.pngData.count > 1000, "renderSlide 应生成有效 32:10 PNG")

    let board = try AgentRenderer.renderStoryboard(project: renderProject, assets: assets, columns: 2, tileWidth: 400)
    defer { try? FileManager.default.removeItem(at: board.fileURL) }
    try expect(board.pngData.count > 1000, "renderStoryboard 拼版应生成有效 PNG")

    let strip = try AgentRenderer.renderStoryboard(project: renderProject, assets: assets, slideIDs: [cleanPage.id],
                                                   times: [0, 1.0, 2.0], columns: 3, tileWidth: 360)
    defer { try? FileManager.default.removeItem(at: strip.fileURL) }
    try expect(strip.pngData.count > 1000, "renderStoryboard 多时刻条带应生成有效 PNG")

    let midpoint = try AgentRenderer.renderStoryboard(project: renderProject, assets: assets,
                                                      fromSlideID: cleanPage.id, toSlideID: page2.id,
                                                      transitionProgress: 0.5)
    defer { try? FileManager.default.removeItem(at: midpoint.fileURL) }
    try expect(midpoint.width == 1280 && midpoint.height == 400 && midpoint.pngData.count > 1000, "神奇移动中点渲染应生成有效 PNG")
}
