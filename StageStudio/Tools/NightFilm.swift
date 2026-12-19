import AppKit
import Foundation

// 夜色中的琴声。背景来自本工程的手绘矢量，音符、琴键反光、五线和星点逐帧计算。
// 输出 1920×600 RGBA 原始帧，经构建脚本编码成 12 秒、30 fps、首尾连续的无声 H.264。
let width = 1920, height = 600, frames = 360
guard CommandLine.arguments.count == 2, let drawing = NSImage(contentsOfFile: CommandLine.arguments[1]),
      let reference = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:width, pixelsHigh:height, bitsPerSample:8,
                  samplesPerPixel:4, hasAlpha:true, isPlanar:false, colorSpaceName:.deviceRGB, bytesPerRow:width*4, bitsPerPixel:32),
      let src = reference.bitmapData, let graphics = NSGraphicsContext(bitmapImageRep:reference) else { exit(1) }
NSGraphicsContext.current = graphics
drawing.draw(in:CGRect(x:0,y:0,width:width,height:height),from:.zero,operation:.copy,fraction:1)
graphics.flushGraphics()
let size = width*height*4
let data = UnsafeMutableRawPointer.allocate(byteCount:size,alignment:64)
defer { data.deallocate() }
let rgb = CGColorSpaceCreateDeviceRGB()
guard let c = CGContext(data:data,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
                        space:rgb,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {exit(1)}
c.translateBy(x:0,y:CGFloat(height)); c.scaleBy(x:0.75,y:-0.75)
let tau = Double.pi*2
func gold(_ a:Double) -> CGColor { CGColor(red:1,green:0.851,blue:0.526,alpha:max(0,min(1,a))) }
func star(_ x:Double,_ y:Double,_ radius:Double,_ alpha:Double) {
    c.setFillColor(gold(alpha*0.12)); c.fillEllipse(in:CGRect(x:x-2*radius,y:y-2*radius,width:4*radius,height:4*radius))
    c.setFillColor(gold(alpha)); c.move(to:CGPoint(x:x,y:y-radius*1.35))
    for d in [(-0.19,-0.18),(-1.0,0.0),(-0.19,0.18),(0,1.35),(0.19,0.18),(1,0),(0.19,-0.18)] {
        c.addLine(to:CGPoint(x:x+d.0*radius,y:y+d.1*radius))
    }
    c.closePath(); c.fillPath()
}
func point(_ t:Double,_ k:Double,_ f:Double) -> CGPoint {
    let x = 1774 - 550*t + 350*sin(Double.pi*t)
    let y = 552 - 460*t - 73*sin(Double.pi*t) + 23*sin(6*t+f)
    return CGPoint(x:x+k*(1.4-t),y:y-k*0.5)
}
for index in 0..<frames {
    autoreleasepool {
        data.copyMemory(from:src,byteCount:size)
        let t = Double(index)/Double(frames)
        let f = t*tau
        for i in 0..<71 {
            let x = 83+Double(i*997 % 2370)
            let y = 53+Double(i*173 % 602)
            guard (x > 1230 || y < 148 || y > 620) && (y < 352 || x < 1580) else { continue }
            let v = 0.5+0.5*sin(f*Double(1+i%3)+Double(i)*7)
            star(x+5*sin(f+Double(i)),y+5*cos(f+Double(i)),1.7+v*5,0.16+0.65*v)
        }
        for row in -2...2 {
            let k = Double(row)*13
            for j in 0..<44 {
                let a = Double(j)/44, b = Double(j+1)/44
                c.setStrokeColor(gold(0.21*pow(sin(Double.pi*a),0.65)))
                c.setLineWidth(abs(row) == 2 ? 1.5:1.1)
                c.move(to:point(a,k,f)); c.addLine(to:point(b,k,f)); c.strokePath()
            }
        }
        for j in 0..<8 {
            let phase = (t*2+Double(j)/8).truncatingRemainder(dividingBy:1)
            let p = point(phase, Double([0,-1,1,2,-2,1,-1,0][j])*10,f)
            let alpha = min(1,max(0,sin(phase*Double.pi)*2))*0.86
            c.saveGState()
            c.translateBy(x:p.x,y:p.y)
            c.rotate(by:sin(phase*tau+Double(j))*0.23-0.31)
            let k = (1.12 - phase*0.55)*(j%3 == 0 ? 1.17:0.83)
            c.scaleBy(x:k,y:k)
            c.setFillColor(gold(alpha*0.13)); c.fillEllipse(in:.init(x:-25,y:-24,width:52,height:45))
            c.setFillColor(gold(alpha)); c.fillEllipse(in:.init(x:-12,y:-7,width:24,height:14))
            c.setStrokeColor(gold(alpha)); c.setLineWidth(3.5); c.setLineCap(.round)
            c.move(to:.init(x:10,y:1)); c.addLine(to:.init(x:10,y:-38)); c.strokePath()
            if j%2 == 0 {
                c.move(to:.init(x:10,y:-38))
                c.addCurve(to:.init(x:24,y:-16),control1:.init(x:14,y:-31),control2:.init(x:30,y:-31))
                c.strokePath()
            }
            c.restoreGState()
        }
        let beat = t*16
        for j in 0..<4 {
            let offset = (beat+Double(j)).truncatingRemainder(dividingBy:4)
            let x = 1644 + Double([0,5,3,9][j])*14
            let y = 553+(x-1644)*0.31
            c.setStrokeColor(gold(0.82*exp(-offset*3.1))); c.setLineWidth(8)
            c.move(to:.init(x:x,y:y)); c.addLine(to:.init(x:x+85,y:y-25)); c.strokePath()
        }
        c.flush()
        FileHandle.standardOutput.write(Data(bytesNoCopy:data,count:size,deallocator:.none))
    }
}
