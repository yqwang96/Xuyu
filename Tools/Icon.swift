import AppKit
import CoreGraphics

let base = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
let icons = base.appendingPathComponent(".build/AppIcon.iconset")
let phone = base.appendingPathComponent("Assets/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at:icons,withIntermediateDirectories:true)
try FileManager.default.createDirectory(at:phone,withIntermediateDirectories:true)
func rgb(_ n:UInt32,_ a:CGFloat = 1) -> CGColor {
    CGColor(srgbRed:CGFloat((n>>16)&255)/255, green:CGFloat((n>>8)&255)/255, blue:CGFloat(n&255)/255,alpha:a)
}
func render(size:Int, mac:Bool) -> Data {
    let cs = CGColorSpace(name:CGColorSpace.sRGB)!
    let info = mac ? CGImageAlphaInfo.premultipliedLast : CGImageAlphaInfo.noneSkipLast
    let g = CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:size*4,
                      space:cs,bitmapInfo:info.rawValue)!
    g.scaleBy(x:CGFloat(size)/1024, y:CGFloat(size)/1024)
    if mac {
        let mask = CGPath(roundedRect:CGRect(x:95,y:99,width:834,height:834),cornerWidth:191,cornerHeight:191,transform:nil)
        g.saveGState()
        g.setShadow(offset:CGSize(width:0,height:-12),blur:23,color:rgb(0x0b1e25,0.3))
        g.addPath(mask); g.setFillColor(rgb(0x093b3d)); g.fillPath()
        g.restoreGState(); g.addPath(mask); g.clip()
    }
    let grad = CGGradient(colorsSpace:cs,colors:[rgb(0x0d7569),rgb(0x0c494e),rgb(0x082833)] as CFArray,
                          locations:[0,0.55,1])!
    g.drawLinearGradient(grad,start:CGPoint(x:100,y:950),end:CGPoint(x:875,y:45),options:[.drawsAfterEndLocation,.drawsBeforeStartLocation])
    g.translateBy(x:512,y:514)
    if !mac { g.scaleBy(x:1.12,y:1.12) }
    g.setLineCap(.round)
    func point(_ degree:CGFloat,_ radius:CGFloat) -> CGPoint {
        CGPoint(x:sin(degree * .pi/180)*radius,y:cos(degree * .pi/180)*radius)
    }
    func segment(_ from:CGFloat, _ to:CGFloat,_ color:UInt32) {
        g.setLineWidth(66);g.setStrokeColor(rgb(color))
        g.addArc(center:.zero,radius:268,startAngle:(90-from) * .pi/180,endAngle:(90-to) * .pi/180,clockwise:true)
        g.strokePath()
    }
    segment(4,87,0xf4af5a)
    segment(108,221,0x8cdcd0)
    segment(242,343,0xf4fcf5)
    g.setStrokeColor(rgb(0xf4fcf5))
    g.setLineWidth(50); g.setLineJoin(.round)
    g.move(to:point(0,157));g.addLine(to:.zero);g.addLine(to:point(112,120));g.strokePath()
    g.setFillColor(rgb(0xf4fcf5));g.fillEllipse(in:CGRect(x:-36,y:-36,width:72,height:72))
    let rep = NSBitmapImageRep(cgImage:g.makeImage()!)
    return rep.representation(using:.png,properties:[:])!
}
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try render(size:size*scale,mac:true).write(to:icons.appendingPathComponent(name))
    }
}
try render(size:1024,mac:false).write(to:phone.appendingPathComponent("Xuyu.png"))
