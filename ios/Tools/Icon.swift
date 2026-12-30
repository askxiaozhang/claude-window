import AppKit

let root = URL(fileURLWithPath:"App/Assets.xcassets")
let output = root.appendingPathComponent("AppIcon.appiconset")
try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
let image = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:1024,pixelsHigh:1024,bitsPerSample:8,
    samplesPerPixel:3,hasAlpha:false,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:32)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:image)
let top = NSColor(srgbRed:1,green:0.60,blue:0.37,alpha:1)
let base = NSColor(srgbRed:0.70,green:0.22,blue:0.115,alpha:1)
NSGradient(starting:top,ending:base)!.draw(in:NSRect(x:0,y:0,width:1024,height:1024),angle:-72)
NSColor.white.setStroke()
let frame = NSBezierPath(roundedRect:NSRect(x:142,y:229,width:740,height:566),xRadius:84,yRadius:84)
frame.lineWidth = 48
frame.stroke()
let bar = NSBezierPath()
bar.move(to:NSPoint(x:142,y:653))
bar.line(to:NSPoint(x:882,y:653))
bar.lineWidth = 34
bar.stroke()
NSColor.white.setFill()
for x in [210,274,338] {
    NSBezierPath(ovalIn:NSRect(x:x,y:708,width:32,height:32)).fill()
}
let label = NSAttributedString(string:"CW",attributes:[.font:NSFont.systemFont(ofSize:221,weight:.bold),.foregroundColor:NSColor.white])
label.draw(at:NSPoint(x:512-label.size().width/2,y:449-label.size().height/2))
try image.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("Icon.png"))
try #"{ "info":{"author":"CW","version":1} }"#.write(to:root.appendingPathComponent("Contents.json"),atomically:true,encoding:.utf8)
try #"{ "images":[{"filename":"Icon.png","platform":"ios","idiom":"universal","size":"1024x1024"}],"info":{"version":1,"author":"CW"} }"#.write(to:output.appendingPathComponent("Contents.json"),atomically:true,encoding:.utf8)
