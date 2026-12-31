// Original vector master for the independent application. Renders offscreen, without NSApplication.
import AppKit
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for side in [16,32,128,256,512] {
    for scale in 1...2 {
        let size = side * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let factor = CGFloat(size) / 1024
        context.cgContext.scaleBy(x: factor,y: factor)
        let tile = NSBezierPath(roundedRect: NSRect(x: 88,y: 88,width: 848,height: 848),xRadius: 196,yRadius: 196)
        let teal = NSColor(srgbRed: 0.015,green: 0.28,blue: 0.32,alpha: 1)
        let sea = NSColor(srgbRed: 0.04,green: 0.72,blue: 0.58,alpha: 1)
        NSGradient(starting: teal,ending: sea)!.draw(in: tile,angle: 62)
        NSColor.white.setFill()
        for (i,h) in [134,264,412,264,134].enumerated() {
            let rect = NSRect(x: 272+i*102, y: 568-h/2, width: 72, height: h)
            NSBezierPath(roundedRect: rect,xRadius:36,yRadius:36).fill()
        }
        let smile = NSBezierPath()
        smile.move(to: NSPoint(x: 302,y: 352))
        smile.curve(to: NSPoint(x: 722,y: 352),controlPoint1: NSPoint(x: 397,y: 198),controlPoint2: NSPoint(x: 627,y: 198))
        smile.lineWidth = 57
        smile.lineCapStyle = .round
        NSColor(srgbRed: 1,green: 0.82,blue: 0.36,alpha: 1).setStroke()
        smile.stroke()
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        let file = "icon_\(side)x\(side)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(file))
    }
}
