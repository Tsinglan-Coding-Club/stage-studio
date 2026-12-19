import AppKit

func runLetteringTests() throws {
    func check(_ value: Bool, _ message: String) throws {
        try expect(value, message)
    }
    // 所有字形包含完整描边，统一高度确保比分变化时不跳动。
    for ch in "ABC0123456789×%/+–−-?" {
        let layout = ScoreLettering.paths(for:String(ch))
        try check(layout.paths.count == 1,"Missing glyph \(ch)")
        let ink = layout.paths[0].copy(strokingWithWidth:27,lineCap:.round,lineJoin:.round,miterLimit:10).boundingBoxOfPath
        try check(ink.minY >= 0 && ink.maxY <= 100,"Vertical clipping \(ch): \(ink)")
        try check(ink.minX >= 0 && ink.maxX <= layout.width,"Horizontal clipping \(ch)")
    }
    let ctx = CGContext(data:nil,width:500,height:150,bitsPerComponent:8,bytesPerRow:2000,
                        space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    for sample in ["A","×8","81%","100%","1234567890","","?"] {
        ScoreLettering.draw(sample,in:ctx,rect:CGRect(x:12,y:10,width:460,height:100),color:.yellow)
    }
    ScoreLettering.draw("81%",in:ctx,rect:.zero,color:.yellow)
    try check(ScoreLettering.paths(for:"100%").width > ScoreLettering.paths(for:"81%").width,"Multi-digit width fit")
    let first = ScoreLettering.paths(for:"8").paths[0].boundingBoxOfPath.height
    let second = ScoreLettering.paths(for:"81%").paths[0].boundingBoxOfPath.height
    try check(first == second,"Fixed glyph viewBox")
}
