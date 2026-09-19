import AppKit
import Foundation
// Deterministic vector drawing: no third-party artwork or runtime image dependency.
let directory=URL(fileURLWithPath:CommandLine.arguments[1])
try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
for points in [16,32,128,256,512] {
    for scale in [1,2] {
        let size=points*scale
        let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:bitmap)
        let factor=CGFloat(size)/1024
        let transform=NSAffineTransform();transform.scale(by:factor);transform.concat()
        NSColor(calibratedRed:0.93,green:0.95,blue:0.92,alpha:1).setFill()
        NSBezierPath(roundedRect:NSRect(x:48,y:48,width:928,height:928),xRadius:205,yRadius:205).fill()
        NSColor(calibratedRed:0.34,green:0.47,blue:0.39,alpha:1).setFill()
        let folder=NSBezierPath();folder.move(to:NSPoint(x:188,y:340));folder.line(to:NSPoint(x:188,y:680))
        folder.curve(to:NSPoint(x:232,y:724),controlPoint1:NSPoint(x:188,y:714),controlPoint2:NSPoint(x:202,y:724))
        folder.line(to:NSPoint(x:414,y:724));folder.line(to:NSPoint(x:467,y:660));folder.line(to:NSPoint(x:792,y:660))
        folder.curve(to:NSPoint(x:836,y:616),controlPoint1:NSPoint(x:826,y:660),controlPoint2:NSPoint(x:836,y:650))
        folder.line(to:NSPoint(x:836,y:340));folder.close();folder.fill()
        NSColor(calibratedRed:0.64,green:0.74,blue:0.59,alpha:1).setFill()
        NSBezierPath(roundedRect:NSRect(x:188,y:300,width:648,height:312),xRadius:40,yRadius:40).fill()
        NSColor(calibratedRed:0.94,green:0.97,blue:0.92,alpha:1).setStroke()
        let arrow=NSBezierPath();arrow.lineWidth=32;arrow.lineCapStyle = .round;arrow.lineJoinStyle = .round
        arrow.move(to:NSPoint(x:449,y:390));arrow.line(to:NSPoint(x:449,y:532));arrow.move(to:NSPoint(x:402,y:485));arrow.line(to:NSPoint(x:449,y:532));arrow.line(to:NSPoint(x:496,y:485))
        arrow.move(to:NSPoint(x:588,y:532));arrow.line(to:NSPoint(x:588,y:390));arrow.move(to:NSPoint(x:541,y:437));arrow.line(to:NSPoint(x:588,y:390));arrow.line(to:NSPoint(x:635,y:437));arrow.stroke()
        NSGraphicsContext.restoreGraphicsState()
        let name="icon_\(points)x\(points)" + (scale==2 ? "@2x" : "") + ".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:directory.appendingPathComponent(name))
    }
}
