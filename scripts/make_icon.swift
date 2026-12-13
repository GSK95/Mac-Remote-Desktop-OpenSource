import AppKit

// Generiše AppIcon.iconset (monitor sa strelicom) bez spoljnih resursa.
let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func render(_ size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let bg = NSBezierPath(roundedRect: NSRect(x: s * 0.06, y: s * 0.06, width: s * 0.88, height: s * 0.88),
                          xRadius: s * 0.2, yRadius: s * 0.2)
    NSGradient(colors: [NSColor(red: 0.05, green: 0.45, blue: 0.95, alpha: 1),
                        NSColor(red: 0.02, green: 0.22, blue: 0.6, alpha: 1)])!.draw(in: bg, angle: -90)
    // monitor
    NSColor.white.setFill()
    NSBezierPath(roundedRect: NSRect(x: s * 0.2, y: s * 0.36, width: s * 0.6, height: s * 0.38), xRadius: s * 0.04, yRadius: s * 0.04).fill()
    NSColor(red: 0.1, green: 0.35, blue: 0.8, alpha: 1).setFill()
    NSBezierPath(rect: NSRect(x: s * 0.24, y: s * 0.40, width: s * 0.52, height: s * 0.30)).fill()
    NSColor.white.setFill()
    NSBezierPath(rect: NSRect(x: s * 0.46, y: s * 0.26, width: s * 0.08, height: s * 0.1)).fill()
    NSBezierPath(roundedRect: NSRect(x: s * 0.34, y: s * 0.22, width: s * 0.32, height: s * 0.05), xRadius: s * 0.02, yRadius: s * 0.02).fill()
    // strelica
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: s * 0.36, y: s * 0.49))
    arrow.line(to: NSPoint(x: s * 0.56, y: s * 0.49))
    arrow.move(to: NSPoint(x: s * 0.50, y: s * 0.43))
    arrow.line(to: NSPoint(x: s * 0.60, y: s * 0.55))
    arrow.lineWidth = s * 0.035
    arrow.lineCapStyle = .round
    let a2 = NSBezierPath()
    a2.move(to: NSPoint(x: s * 0.36, y: s * 0.55)); a2.line(to: NSPoint(x: s * 0.64, y: s * 0.55))
    a2.move(to: NSPoint(x: s * 0.56, y: s * 0.62)); a2.line(to: NSPoint(x: s * 0.64, y: s * 0.55)); a2.line(to: NSPoint(x: s * 0.56, y: s * 0.48))
    a2.lineWidth = s * 0.035; a2.lineCapStyle = .round; a2.lineJoinStyle = .round
    NSColor.white.setStroke()
    a2.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! render(px).write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
