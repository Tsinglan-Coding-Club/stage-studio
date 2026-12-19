import AppKit

@MainActor func runResizeRegressionTests() throws {
    let original = StageTransform(x: 500, y: 300, width: 300, height: 120, rotation: 32)
    for handle in [CGPoint(x: 1,y: 0), CGPoint(x: 1,y: 1), CGPoint(x: 0,y: -1)] {
        let delta = CanvasGeometry.rotate(CGPoint(x: 90,y: 45), degrees: original.rotation)
        let free = CanvasGeometry.resize(original, handle: handle, delta: delta, proportional: false)
        let locked = CanvasGeometry.resize(original, handle: handle, delta: delta, proportional: true)
        try expect(abs(locked.width/locked.height-original.width/original.height) < 1e-8, "旋转手柄 Shift 保持比例")
        let anchor = CGPoint(x: -handle.x*original.width/2, y: -handle.y*original.height/2)
        let nextAnchor = CGPoint(x: -handle.x*free.width/2, y: -handle.y*free.height/2)
        let a = CanvasGeometry.world(anchor, in: original), b = CanvasGeometry.world(nextAnchor, in: free)
        try expect(hypot(a.x-b.x,a.y-b.y) < 1e-8, "自由拉伸固定对边或对角")
        try expect(abs(free.width/free.height-original.width/original.height) > 0.01, "默认允许两轴独立变化")
    }
    var picture = StageLayer(kind: .image, name: "resize", assetID: UUID(), transform: original)
    let encoded = try JSONEncoder().encode(picture)
    try expect(try JSONDecoder().decode(StageLayer.self, from: encoded).stretchImage == nil, "旧工程缺省维持适配")
    let source = CGRect(x: 0.1,y: 0.2,width: 0.6,height: 0.7)
    let full = MediaCropGeometry.fullImageRect(source: source, image: CGSize(width:800,height:400), pose: original, stretch:true)
    let visible = MediaCropGeometry.displayRect(source: source, full:full)
    try expect(abs(visible.width-original.width)<1e-8 && abs(visible.height-original.height)<1e-8 && abs(visible.midX)<1e-8 && abs(visible.midY)<1e-8, "拉伸图片与裁切框完全重合")
    let second = StageLayer(kind: .image, name: "second", transform: .init(x:900,y:350,width:200,height:160))
    let group = MultiLayerLayout(page:StagePage(layers:[picture,second]), ids:[picture.id,second.id],time:0)!
    let target = group.resized(handle:CGPoint(x:1,y:0),delta:CGPoint(x:group.box.width,y:0),proportional:false)
    let changed = group.transformed(to:target)!
    try expect(target.height == group.box.height && changed[0].transform.width == original.width*2 && changed[0].transform.height == original.height && changed[0].transform.rotation == original.rotation && changed[0].stretchImage == true, "旋转多选默认自由拉伸，保留角度并切换图片映射")
    let saved = try JSONEncoder().encode(changed[0])
    try expect(try JSONDecoder().decode(StageLayer.self, from:saved).stretchImage == true, "拉伸模式保存重开保留")
    let svg = StudioShape.rectangle.svg(fill:"#FF0000",outline:"#FF0000",weight:0)
    let image = NSImage(data:svg)!
    picture.transform = .init(x:1280,y:400,width:1800,height:200)
    for editing in [false,true] {
        picture.stretchImage = true
        let frame = RenderFrame(page:StagePage(background:"#000000",layers:[picture]),editing:editing,image:{ _ in image })
        let bitmap = StageRenderer.image(frame,width:2560).representations[0] as! NSBitmapImageRep
        for point in [(400,310),(2160,490)] {
            let c = bitmap.colorAt(x:point.0,y:point.1)!.usingColorSpace(.deviceRGB)!
            try expect(c.redComponent > 0.9 && c.greenComponent < 0.1, "编辑和放映 SVG 填充拉伸框边缘")
        }
    }
    picture.stretchImage = nil
    let legacyFrame = RenderFrame(page:StagePage(background:"#000000",layers:[picture]),image:{ _ in image })
    let legacyBitmap = StageRenderer.image(legacyFrame,width:2560).representations[0] as! NSBitmapImageRep
    try expect(legacyBitmap.colorAt(x:400,y:310)!.usingColorSpace(.deviceRGB)!.redComponent < 0.1, "未编辑旧工程保留等比适配外观")
    let store = try EditorStore(project:StageProject(),assets:StudioAssets(store:PackageStore()))
    picture.stretchImage = nil
    store.addLayer(picture)
    var pose = picture.transform; pose.height += 70
    store.changePose(picture.id,pose:pose)
    try expect(store.layer?.stretchImage == true, "宽高编辑启用拉伸")
    var legacy = StageLayer(kind: .image, name: "旧图片", assetID: UUID(),
                            transform: .init(x: 300, y: 200, width: 300, height: 200, rotation: 45))
    legacy.crop = .init(left: 0.25, right: 0.25)
    let size = CGSize(width: 800, height: 400)
    let fitted = legacy.imageSelectionPose(legacy.transform, size: size)
    try expect(fitted.width == 200 && fitted.height == 200 && fitted.x == 300 && fitted.y == 200 &&
               fitted.rotation == 45, "旧图裁切选择框按可见区域计算并保留旋转中心")
    let imageGroup = MultiLayerLayout(page: StagePage(layers: [legacy, second]), ids: [legacy.id, second.id],
                                      time: 0, image: { _ in NSImage(size: size) })!
    try expect(imageGroup.poses[legacy.id] == fitted, "多选框也采用旧图可见范围")
    var move = imageGroup.box
    move.x += 20
    let moved = imageGroup.transformed(to: move)![0]
    try expect(moved.stretchImage == nil && moved.transform.width == 300, "整组移动不启用拉伸")
    move.width *= 2
    let scaled = imageGroup.transformed(to: move)![0]
    try expect(scaled.transform.width == 400 && scaled.transform.height == 200 && scaled.stretchImage == true,
               "多选图片从可见面积开始拉宽")
    legacy.keyframes = [LayerKeyframe(time: 0, transform: .init(width: 330, height: 110)),
                        LayerKeyframe(time: 2, transform: .init(width: 180, height: 410))]
    let originalFrames = legacy.keyframes
    for curve in [nil, LayerCurve.easeIn, .easeInOut, .smooth, .init(x1: 0.9, y1: 0.7, x2: 0.1, y2: 0.2)] {
        var old = legacy
        old.keyframes[0].transform.x = 80
        old.keyframes[1].transform.x = 670
        old.keyframes[1].transform.rotation = 85
        old.keyframes[1].curve = curve
        old.keyframes[1].path = .init(dx1: 80, dy1: -90, dx2: 90, dy2: 30)
        var stretched = old
        stretched.beginImageStretch(size: size)
        try expect(stretched.keyframes.count == 3 && stretched.keyframes.first?.id == originalFrames[0].id &&
                   stretched.keyframes.last?.id == originalFrames[1].id,
                   "仅在旧图适配限制边改变处补一帧，保留原关键帧标识")
        let roundTrip = try JSONDecoder().decode(StageLayer.self, from: JSONEncoder().encode(stretched))
        var maxChange = 0.0
        for step in 0...200 {
            let time = Double(step) / 100
            let expected = old.imageSelectionPose(old.pose(at: time), size: size)
            let actual = roundTrip.pose(at: time)
            maxChange = max(maxChange, abs(expected.width - actual.width), abs(expected.height - actual.height),
                            abs(expected.x - actual.x), abs(expected.y - actual.y), abs(expected.rotation - actual.rotation))
        }
        try expect(maxChange < 1e-6, "自由拉伸旧图前后保留整段适配尺寸、缓动及运动路径，偏差 \(maxChange)")
        if curve == nil {
            try expect(abs(stretched.pose(at: 1).width - 255) < 1e-8, "旧图线性动画的中点应为 255，不应缩至 145")
        }
    }
    legacy.keyframes[1].transform = .init(width: 300, height: 200)
    legacy.beginImageStretch(size: size)
    try expect(legacy.keyframes.count == 2 && legacy.keyframes.allSatisfy { abs($0.transform.width - $0.transform.height) < 1e-8 },
               "限制边不变时只转换原帧")
}
