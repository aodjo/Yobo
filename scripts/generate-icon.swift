import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let iconset = root.appendingPathComponent("build/AppIcon.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

let image = NSImage(size: NSSize(width: 1024, height: 1024))
image.lockFocus()
let surface = NSBezierPath(roundedRect: NSRect(x: 60, y: 60, width: 904, height: 904), xRadius: 212, yRadius: 212)
NSColor(calibratedRed: 0.045, green: 0.045, blue: 0.06, alpha: 1).setFill()
surface.fill()
NSColor.white.withAlphaComponent(0.09).setStroke()
surface.lineWidth = 3
surface.stroke()

for x in [414.0, 544.0] {
    let eye = NSBezierPath(roundedRect: NSRect(x: x, y: 432, width: 66, height: 160), xRadius: 33, yRadius: 33)
    NSColor(calibratedRed: 0.91, green: 0.89, blue: 1, alpha: 1).setFill()
    eye.fill()
}
image.unlockFocus()

for pixels in [16, 32, 64, 128, 256, 512, 1024] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    let data = rep.representation(using: .png, properties: [:])!
    if pixels <= 512 { try data.write(to: iconset.appendingPathComponent("icon_\(pixels)x\(pixels).png")) }
    if pixels >= 32 { try data.write(to: iconset.appendingPathComponent("icon_\(pixels / 2)x\(pixels / 2)@2x.png")) }
}
