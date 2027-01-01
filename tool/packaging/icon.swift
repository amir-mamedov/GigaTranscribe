// Draws the icon of the window app. Usage: icon OUT.iconset   (then: iconutil -c icns OUT.iconset)
import AppKit

func draw(_ px: Int) -> Data {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                             isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    let c = NSGraphicsContext.current!.cgContext, k = CGFloat(px) / 1024
    c.scaleBy(x: k, y: k)
    func rgb(_ h: Int, _ a: CGFloat = 1) -> NSColor { NSColor(deviceRed: CGFloat(h >> 16) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(colors: [rgb(0x2BB8B4), rgb(0x3E6FE0), rgb(0x5A3FD0)])!.draw(in: plate, angle: 65)
    plate.addClip()
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.30), NSColor.white.withAlphaComponent(0)])!.draw(in: NSRect(x: 100, y: 560, width: 824, height: 364), angle: -90)
    // sound turns into lines of text
    NSColor.white.setFill()
    for (i, h) in [120, 260, 400, 220, 320].enumerated() {
        NSBezierPath(roundedRect: NSRect(x: 224 + i * 70, y: 512 - h / 2, width: 38, height: h), xRadius: 19, yRadius: 19).fill()
    }
    for (i, w) in [220, 220, 150].enumerated() {
        NSColor.white.withAlphaComponent(0.92).setFill()
        NSBezierPath(roundedRect: NSRect(x: 590, y: 588 - i * 95, width: w, height: 38), xRadius: 19, yRadius: 19).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return r.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] {
    try draw(s).write(to: out.appendingPathComponent("icon_\(s)x\(s).png"))
    try draw(s * 2).write(to: out.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
}
