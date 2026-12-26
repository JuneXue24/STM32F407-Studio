// swift Model/compare_smartlock.swift FRONT.JPG BACK.JPG ../docs/smartlock
import AppKit

let args = CommandLine.arguments
precondition(args.count == 4)
let root = URL(fileURLWithPath: args[3])
let width = 2160, height = 1670
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
NSGraphicsContext.current?.imageInterpolation = .high
NSColor(white: 0.975, alpha: 1).setFill()
NSRect(x: 0, y: 0, width: width, height: height).fill()
func text(_ string: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat) {
    (string as NSString).draw(at: NSPoint(x: x,y: y), withAttributes: [
        .font: NSFont.systemFont(ofSize: size, weight: .semibold),
        .foregroundColor: NSColor(red: 0.07,green: 0.19,blue: 0.32,alpha: 1)])
}
text("XYD SmartLock    /    STM32F401RET6", 48, 1570, 50)
text("实板 V2.51    ·    原理图 V2.3    /    几何尺寸为照片估算", 1110, 1578, 30)
for (i, name) in ["front", "back"].enumerated() {
    let y = CGFloat(815 - 765 * i)
    let side = i == 0 ? "正面" : "背面"
    text("0\(i+1)    \(side)实拍   /   DSC0442\(i == 0 ? 1 : 4)",48,y+695,28)
    text("\(side)正交渲染   /   Studio CPU",1110,y+695,28)
    for (j,url) in [URL(fileURLWithPath: args[i+1]),root.appendingPathComponent(name+".png")].enumerated() {
        let image = NSImage(contentsOf: url)!
        let s = min(1000/image.size.width,680/image.size.height)
        let w = image.size.width*s, h = image.size.height*s
        image.draw(in: NSRect(x: CGFloat(48+1062*j)+(1000-w)/2,y:y+(680-h)/2,width:w,height:h))
    }
}
try bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.94])!
    .write(to: root.appendingPathComponent("comparison.jpg"))
