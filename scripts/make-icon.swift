import AppKit

// Asset formatting only: retain the generated artwork inside a native rounded
// tile with transparent margins, then export the ten macOS AppIcon variants.
let project = URL(fileURLWithPath: CommandLine.arguments[1])
let source = project.appendingPathComponent("Design/BookVoiced-icon-source.png")
guard let artwork = NSImage(contentsOf: source) else { fatalError("Missing icon artwork") }
let canvas = NSImage(size: NSSize(width: 1024, height: 1024))
canvas.lockFocus()
let tile = NSRect(x: 82, y: 82, width: 860, height: 860)
let shape = NSBezierPath(roundedRect: tile, xRadius: 184, yRadius: 184)
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.2)
shadow.shadowBlurRadius = 26
shadow.shadowOffset = NSSize(width: 0, height: -12)
NSGraphicsContext.saveGraphicsState()
shadow.set()
NSColor(calibratedRed: 0.1, green: 0.32, blue: 0.33, alpha: 1).setFill()
shape.fill()
NSGraphicsContext.restoreGraphicsState()
shape.addClip()
artwork.draw(in: tile, from: .zero, operation: .sourceOver, fraction: 1)
canvas.unlockFocus()
let destination = project.appendingPathComponent("BookVoiced/Resources/Assets.xcassets/AppIcon.appiconset")
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        canvas.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let data = bitmap.representation(using: .png, properties: [:])!
        try data.write(to: destination.appendingPathComponent("icon_\(size)x\(size)@\(scale)x.png"))
    }
}
