// SPDX-License-Identifier: GPL-3.0-only

import AppKit
func block(_ id: String, _ bytes: Data) -> Data {
    var n = UInt32(bytes.count+8).bigEndian
    return Data(id.utf8) + Data(bytes:&n,count:4) + bytes
}
var icons = Data()
var codes = ["icp4","ic11","icp5","ic12","ic07","ic13","ic08","ic14","ic09","ic10"]
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let n = scale * size
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
        let context = NSGraphicsContext.current!.cgContext
        context.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
        let tile = NSBezierPath(roundedRect:NSRect(x:88,y:88,width:848,height:848),xRadius:197,yRadius:197)
        NSGradient(starting:NSColor(srgbRed:0.02,green:0.42,blue:0.37,alpha:1),ending:NSColor(srgbRed:0.10,green:0.77,blue:0.61,alpha:1))!.draw(in:tile,angle:75)
        NSColor.white.setFill()
        NSBezierPath(roundedRect:NSRect(x:209,y:308,width:606,height:465),xRadius:127,yRadius:127).fill()
        let tail=NSBezierPath()
        tail.move(to:NSPoint(x:352,y:360))
        tail.line(to:NSPoint(x:352,y:201))
        tail.line(to:NSPoint(x:563,y:360))
        tail.close()
        tail.fill()
        let tick=NSBezierPath()
        tick.move(to:NSPoint(x:374,y:543))
        tick.line(to:NSPoint(x:476,y:444))
        tick.line(to:NSPoint(x:656,y:639))
        tick.lineCapStyle = .round
        tick.lineJoinStyle = .round
        tick.lineWidth = 68
        NSColor(srgbRed:0.01,green:0.55,blue:0.45,alpha:1).setStroke()
        tick.stroke()
        NSGraphicsContext.restoreGraphicsState()
        icons += block(codes.removeFirst(),bitmap.representation(using:.png,properties:[:])!)
    }
}
try block("icns",icons).write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
