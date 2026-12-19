import AppKit
import SwiftUI

/// 真实隐藏编辑窗内分发鼠标事件；不移动系统指针、不将窗口排序到前台。
@MainActor func runResizeWindowTests() throws {
    let previous = StudioLanguage.current
    defer { StudioLanguage.current = previous }
    for english in [false, true] {
        StudioLanguage.current = english ? .english : .chinese
        let store = try PackageStore()
        let art = try store.ingest(StudioResources.artwork("finale"))
        var project = StageProject()
        project.assets = [art]
        let title = StageLayer(kind:.text, name:english ? "Title" : "标题", transform:.init(x:1280,y:110,width:2300,height:110), text:english ? "A stage that takes your shape" : "让舞台，随你的构图延展", fontSize:76, textDetails:.init(anchor:.middle,autoHeight:false))
        let subtitle = StageLayer(kind:.text,name:english ? "Subtitle" : "副标题",transform:.init(x:1280,y:205,width:2280,height:65),text:english ? "Drag freely · Hold Shift for proportions" : "自由拉伸宽高 · 按住 Shift 保持比例",color:"#A8BCD8",fontSize:36,textDetails:.init(anchor:.middle,autoHeight:false))
        var picture = StageLayer(kind:.image,name:english ? "Finale artwork" : "终幕画面",assetID:art.id,transform:.init(x:1780,y:460,width:770,height:330))
        picture.stretchImage = true
        project.acts[0].scenes[0].pages[0] = StagePage(name:english ? "Freeform composition" : "自由构图",background:"#101B32",layers:[title,subtitle,picture])
        let editor = try EditorStore(project:project,assets:StudioAssets(store:store))
        editor.silent = true
        try editor.placeShape(.circle,fill:"#F6AC71",outline:"#F6AC71",weight:0)
        guard let shape = editor.layer else { throw StudioError.invalid("没有插入图形") }
        editor.changePose(shape.id,pose:.init(x:650,y:460,width:420,height:300))
        let size = CGSize(width:1440,height:900)
        let root = NSHostingView(rootView:StudioRoot(model:editor).frame(width:size.width,height:size.height).environment(\.locale,StudioLanguage.current.locale).preferredColorScheme(.light))
        let window = NSWindow(contentRect:CGRect(origin:.zero,size:size),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named:.aqua)
        window.contentView = root
        defer { editor.finishInlineText(cancel:true); window.contentView = nil; window.close() }
        func settle() { root.layoutSubtreeIfNeeded(); RunLoop.main.run(until:Date().addingTimeInterval(0.09)); root.layoutSubtreeIfNeeded() }
        func find(_ view:NSView) -> StageCanvasView? {
            if let canvas = view as? StageCanvasView,canvas.canvas.interactive { return canvas }
            return view.subviews.lazy.compactMap { find($0) }.first
        }
        settle()
        guard let canvas = find(root) else { throw StudioError.invalid("隐藏编辑窗中没有画布") }
        func local(_ stage:CGPoint) -> CGPoint {
            let scale = min(canvas.bounds.width/2560,canvas.bounds.height/800)
            return CGPoint(x:(canvas.bounds.width-2560*scale)/2+stage.x*scale,y:(canvas.bounds.height-800*scale)/2+stage.y*scale)
        }
        func event(_ type:NSEvent.EventType,_ point:CGPoint,_ flags:NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.mouseEvent(with:type,location:canvas.convert(point,to:nil),modifierFlags:flags,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        }
        func drag(_ id:UUID,_ handle:CGPoint,_ delta:CGPoint,_ shift:Bool, from visible: StageTransform? = nil) throws -> StageTransform {
            editor.selectLayer(id); settle()
            let pose = visible ?? editor.layer!.transform
            let start = local(CanvasGeometry.world(CGPoint(x:handle.x*pose.width/2,y:handle.y*pose.height/2),in:pose))
            let end = local(CanvasGeometry.world(CGPoint(x:handle.x*pose.width/2+delta.x,y:handle.y*pose.height/2+delta.y),in:pose))
            let recipient = root.hitTest(canvas.convert(start,to:root.superview))
            try expect(recipient === canvas,"真实整窗 hitTest 将缩放手柄交给 StageCanvasView")
            let flags:NSEvent.ModifierFlags = shift ? [.shift] : []
            canvas.mouseDown(with:event(.leftMouseDown,start,flags))
            canvas.mouseDragged(with:event(.leftMouseDragged,end,flags)); settle()
            canvas.mouseUp(with:event(.leftMouseUp,end,flags)); settle()
            return editor.layer!.transform
        }
        for id in [shape.id,picture.id] {
            editor.selectLayer(id); settle()
            let baseline = editor.layer!
            let free = try drag(id,CGPoint(x:1,y:0),CGPoint(x:170,y:0),false)
            try expect(abs(free.width-baseline.transform.width-170)<0.01 && abs(free.height-baseline.transform.height)<0.01,"图片与图形边手柄默认仅改变宽")
            editor.undo(); settle()
            try expect(editor.layer == baseline,"整次边手柄拖拽一步撤销")
            let corner = try drag(id,CGPoint(x:1,y:1),CGPoint(x:110,y:30),false)
            try expect(abs(corner.width-baseline.transform.width-110)<0.01 && abs(corner.height-baseline.transform.height-30)<0.01,"角手柄自由改变两轴")
            editor.undo(); settle()
            let locked = try drag(id,CGPoint(x:1,y:1),CGPoint(x:110,y:30),true)
            try expect(abs(locked.width/locked.height-baseline.transform.width/baseline.transform.height)<0.00001,"真实 Shift 事件保持比例")
            editor.undo(); settle()
        }
        // 旧稿以 770×330 的宽框容纳 32:10 图片，可见区实际只有 770×240.625。
        // 用独立算出的可见点按下，确认手柄不会停留在旧框空白处。
        var legacy = picture
        legacy.stretchImage = nil
        editor.updateLayer(legacy)
        editor.selectLayer(legacy.id); settle()
        let oldProject = editor.project
        var fitted = legacy.transform
        fitted.height = fitted.width * 800 / 2560
        let point = local(CGPoint(x: fitted.x, y: fitted.y + fitted.height / 2))
        try expect(canvas.pointer(at: point, modifiers: []) == .resizeVertical, "旧图下边柄贴合实际画面")
        try expect(editor.project == oldProject && editor.layer?.stretchImage == nil, "只读选择不改旧文稿")
        let stretched = try drag(legacy.id, CGPoint(x:0,y:1), CGPoint(x:0,y:52),false,from:fitted)
        try expect(abs(stretched.height - fitted.height - 52) < 0.01 && abs(stretched.width - fitted.width) < 0.01 &&
                   abs(stretched.rect.minY - fitted.rect.minY) < 0.01, "按可见边拉高，起拖无跳变，上边固定")
        editor.undo(); settle()
        try expect(editor.project == oldProject, "一步撤销恢复旧图外框和适配方式")
        let kept = try drag(legacy.id, CGPoint(x:1,y:1), CGPoint(x:85,y:9),true,from:fitted)
        try expect(abs(kept.width / kept.height - 3.2) < 0.00001, "旧图 Shift 保持画面比例而非原空框比例")
        editor.undo(); settle()
        editor.updateLayer(picture); settle()
        // 最后保留一次真实的自由拉伸作为展示画面。
        let widened = try drag(shape.id,CGPoint(x:1,y:0),CGPoint(x:220,y:0),false)
        let imagePose = try drag(picture.id,CGPoint(x:1,y:1),CGPoint(x:70,y:50),false)
        editor.selectLayers([shape.id,picture.id],primary:shape.id)
        editor.arrangeSelectedLayers(.verticalCenter); settle()
        let poses = editor.page.layers.filter { $0.id == shape.id || $0.id == picture.id }.map(\.transform)
        try expect(abs(poses[0].y-poses[1].y)<0.01,"拉伸后整组选区仍可按真实几何垂直居中")
        editor.selectLayer(shape.id); settle()
        // 舞台实际像素：椭圆两侧离框边不超过数个像素，不会退回原始圆形。
        let stage = StageRenderer.image(RenderFrame(page:editor.page,editing:true,image:{ editor.assets.image($0) }),width:2560)
        let bitmap = stage.representations[0] as! NSBitmapImageRep
        let finalPose = editor.layer!.transform
        for x in [finalPose.x-finalPose.width/2+8,finalPose.x+finalPose.width/2-8] {
            let color = bitmap.colorAt(x:Int(x),y:Int(finalPose.y))!.usingColorSpace(.deviceRGB)!
            try expect(color.redComponent>0.8 && color.greenComponent>0.4,"自由拉伸后的舞台像素达到选框左右边缘")
        }
        let finalImage = editor.page.layers.first { $0.id == picture.id }!
        var referenceLayer = finalImage
        referenceLayer.transform = .full
        let reference = StageRenderer.image(RenderFrame(page:StagePage(background:"#101B32",layers:[referenceLayer]),image:{ editor.assets.image($0) }),width:2560).representations[0] as! NSBitmapImageRep
        for uv in [CGPoint(x:0.08,y:0.12),CGPoint(x:0.5,y:0.5),CGPoint(x:0.92,y:0.88)] {
            let x = finalImage.transform.x-finalImage.transform.width/2+uv.x*finalImage.transform.width
            let y = finalImage.transform.y-finalImage.transform.height/2+uv.y*finalImage.transform.height
            let actual = bitmap.colorAt(x:Int(x),y:Int(y))!.usingColorSpace(.deviceRGB)!
            let expected = reference.colorAt(x:Int(uv.x*2560),y:Int(uv.y*800))!.usingColorSpace(.deviceRGB)!
            try expect(abs(actual.redComponent-expected.redComponent)<0.12 && abs(actual.greenComponent-expected.greenComponent)<0.12 && abs(actual.blueComponent-expected.blueComponent)<0.12,"图片实际舞台像素按选框两轴完整映射")
        }
        try expect(widened.width>shape.transform.width && imagePose.width>picture.transform.width,"截图保留真实手势生成的宽高")
        try expect(!window.isVisible,"所有拖拽与截图均在隐藏窗口执行")
        let out = URL(fileURLWithPath:english ? "tmp/studio/v14/window-en" : "tmp/studio/v14/window-zh",isDirectory:true)
        try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
        guard let rep = root.bitmapImageRepForCachingDisplay(in:root.bounds) else { throw StudioError.invalid("无法读取隐藏编辑窗") }
        root.cacheDisplay(in:root.bounds,to:rep)
        guard let png = rep.representation(using:.png,properties:[:]) else { throw StudioError.invalid("无法生成拉伸截图") }
        try png.write(to:out.appendingPathComponent("resize.png"))
        try expect(png.count>20_000,"中英文编辑器截图有完整内容")
    }
}
