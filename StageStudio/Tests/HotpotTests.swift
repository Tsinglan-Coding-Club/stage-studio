import AppKit

func runHotpotTests() throws {
    let start=CGPoint(x:1989,y:221), end=CGPoint(x:2318,y:530), control=CGPoint(x:2150,y:52)
    let first=HotpotRenderer.flightPoint(0,start:start,end:end,control:control)
    let last=HotpotRenderer.flightPoint(1,start:start,end:end,control:control)
    let a=HotpotRenderer.flightPoint(0.25,start:start,end:end,control:control)
    let b=HotpotRenderer.flightPoint(0.5,start:start,end:end,control:control)
    let d=HotpotRenderer.flightPoint(0.75,start:start,end:end,control:control)
    try expect(first == start && last == end,"切片须从对应砧板准确飞向锅心")
    try expect(d.y-2*b.y+a.y > 0,"切片轨迹须受向下的重力加速度影响")
    func render(_ kind:RhythmEventKind?, age:Double = 0.1) -> Data {
        var config=RhythmConfig(); config.playerCount=3
        var snapshot=RhythmSnapshot();snapshot.phase = .playing;snapshot.time=10
        snapshot.players=Array(repeating:RhythmPlayerSnapshot(),count:3)
        if let kind { snapshot.events=[RhythmEvent(kind:kind,player:0,time:10-age,targetID:1)] }
        let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:1280,pixelsHigh:400,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        let gc=NSGraphicsContext(bitmapImageRep:rep)!
        NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=gc
        let c=gc.cgContext;c.translateBy(x:0,y:400);c.scaleBy(x:0.5,y:-0.5)
        NSGraphicsContext.current=NSGraphicsContext(cgContext:c,flipped:true)
        HotpotRenderer.draw(in:c,config:config,snapshot:snapshot,style:HotpotStyle())
        NSGraphicsContext.restoreGraphicsState()
        return Data(bytes:rep.bitmapData!,count:rep.bytesPerRow*rep.pixelsHigh)
    }
    let idle=render(nil)
    try expect(render(.miss) == idle,"漏拍不能切菜或发射食材")
    let extra = render(.extra)
    // 判定区必须留叉，右边三人的砧板、刀、飞片及锅必须和待机帧一致。
    func kitchen(_ bytes: Data) -> Data {
        var area = Data()
        for row in 0..<400 { area.append(bytes[(row*1280+914)*4..<(row+1)*1280*4]) }
        return area
    }
    try expect(extra != idle && kitchen(extra) == kitchen(idle),"多拍只在谱面留下叉，不能切菜或发射食材")
    try expect(kitchen(render(.press)) == kitchen(idle),"有效拍掌只点亮标记，不触发落刀")
    try expect(render(.hit) != idle,"每次正式命中必须产生可见的切菜与飞片反馈")
    try expect(render(.hit,age:0.65) != idle,"切片落锅后须产生短暂汤花")
    try expect(render(.hit,age:0.9) == idle,"命中动画结束后不能残留刀或食材")
}
