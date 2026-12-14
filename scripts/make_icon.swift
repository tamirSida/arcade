// Renders the app icon procedurally (no image assets): a neon maze frame with the Orb and a wisp.
import AppKit
let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let bg = NSBezierPath(roundedRect: NSRect(x: 64, y: 64, width: 896, height: 896), xRadius: 180, yRadius: 180)
NSColor(red: 0.04, green: 0.02, blue: 0.12, alpha: 1).setFill(); bg.fill()
NSColor(red: 0.42, green: 0.28, blue: 1, alpha: 1).setStroke()
let frame = NSBezierPath(roundedRect: NSRect(x: 150, y: 150, width: 724, height: 724), xRadius: 90, yRadius: 90)
frame.lineWidth = 28; frame.stroke()
// pixel helper on a 16-px grid
func px(_ x: Int, _ y: Int, _ c: NSColor, cell: CGFloat = 26, ox: CGFloat, oy: CGFloat) {
    c.setFill(); NSRect(x: ox + CGFloat(x) * cell, y: oy + CGFloat(15 - y) * cell, width: cell, height: cell).fill()
}
let teal = NSColor(red: 0.18, green: 0.90, blue: 0.84, alpha: 1)
let visor = NSColor(red: 0.04, green: 0.16, blue: 0.21, alpha: 1)
for y in 0..<16 { for x in 0..<16 {
    let dx = Double(x) - 7.5, dy = Double(y) - 7.5
    if (dx*dx + dy*dy).squareRoot() <= 6.6 { px(x, y, (x >= 8 && y >= 6 && y <= 9) ? visor : teal, ox: 220, oy: 300) }
}}
let ember = NSColor(red: 1, green: 0.29, blue: 0.16, alpha: 1)
let hw: [Double] = [0, 1, 2, 3, 4, 5, 5.8, 6.4, 6.8, 7, 7, 7, 7, 0, 0, 0]
for y in 1...12 { for x in 0..<16 where abs(Double(x) - 7.5) <= hw[y] { px(x, y, ember, cell: 18, ox: 600, oy: 360) } }
for x in 0..<16 where x % 4 < 2 && x > 0 && x < 15 { px(x, 13, ember, cell: 18, ox: 600, oy: 360) }
for (ex, _) in [(3, 0), (9, 0)] { for yy in 5...9 { for xx in ex...(ex + 3) { px(xx, yy, .white, cell: 18, ox: 600, oy: 360) } } }
for ex in [5, 11] { for yy in 7...8 { for xx in ex...(ex + 1) { px(xx, yy, NSColor(red: 0.1, green: 0.16, blue: 1, alpha: 1), cell: 18, ox: 600, oy: 360) } } }
NSColor(red: 1, green: 0.84, blue: 0.66, alpha: 1).setFill()
for i in 0..<4 { NSRect(x: 560 + i * 70, y: 330, width: 26, height: 26).fill() }
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
