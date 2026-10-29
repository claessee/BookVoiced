import AppKit

// A reproducible vector master inspired by the BookVoiced book-and-sound mark.
// All coordinates use a 1024-point canvas with transparent macOS icon margins.
let project = URL(fileURLWithPath: CommandLine.arguments[1])
let canvas = NSImage(size: NSSize(width: 1024, height: 1024))
canvas.lockFocus()
let tile = NSRect(x: 82, y: 82, width: 860, height: 860)
let tilePath = NSBezierPath(roundedRect: tile, xRadius: 190, yRadius: 190)
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
shadow.shadowBlurRadius = 28
shadow.shadowOffset = NSSize(width: 0, height: -12)
NSGraphicsContext.saveGraphicsState()
shadow.set()
NSColor(srgbRed: 0.02, green: 0.22, blue: 0.25, alpha: 1).setFill()
tilePath.fill()
NSGraphicsContext.restoreGraphicsState()
NSGraphicsContext.saveGraphicsState()
tilePath.addClip()
NSGradient(starting: NSColor(srgbRed: 0.04, green: 0.30, blue: 0.33, alpha: 1),
           ending: NSColor(srgbRed: 0.015, green: 0.17, blue: 0.20, alpha: 1))!.draw(in: tile, angle: 65)

let ivory = NSColor(srgbRed: 0.99, green: 0.96, blue: 0.88, alpha: 1)
let warmEdge = NSColor(srgbRed: 0.72, green: 0.67, blue: 0.57, alpha: 1)

// Seven slightly curved sound strokes rise naturally from the book's spine.
for (x, bottom, top, bend) in [(355.0, 584.0, 662.0, -27.0), (405, 574, 708, -26),
                                (456, 566, 748, -21), (512, 556, 795, 0),
                                (568, 566, 748, 21), (619, 574, 708, 26), (669, 584, 662, 27)] {
    let wave = NSBezierPath()
    wave.lineWidth = x == 512 ? 13 : 10
    wave.lineCapStyle = .round
    wave.move(to: NSPoint(x: x, y: bottom))
    wave.curve(to: NSPoint(x: x + bend, y: top),
               controlPoint1: NSPoint(x: x + bend * 0.18, y: bottom + (top - bottom) * 0.45),
               controlPoint2: NSPoint(x: x + bend * 0.7, y: top - 12))
    ivory.withAlphaComponent(0.96).setStroke()
    wave.stroke()
}

// The layered lower edge and page surfaces keep the book legible at Dock size.
let backing = NSBezierPath()
backing.move(to: NSPoint(x: 190, y: 310))
backing.curve(to: NSPoint(x: 512, y: 270), controlPoint1: NSPoint(x: 300, y: 337), controlPoint2: NSPoint(x: 446, y: 329))
backing.curve(to: NSPoint(x: 834, y: 310), controlPoint1: NSPoint(x: 578, y: 329), controlPoint2: NSPoint(x: 724, y: 337))
backing.line(to: NSPoint(x: 780, y: 490))
backing.line(to: NSPoint(x: 512, y: 398))
backing.line(to: NSPoint(x: 244, y: 490))
backing.close()
let bookShadow = NSShadow()
bookShadow.shadowColor = NSColor.black.withAlphaComponent(0.40)
bookShadow.shadowBlurRadius = 22
bookShadow.shadowOffset = NSSize(width: 0, height: -10)
NSGraphicsContext.saveGraphicsState()
bookShadow.set()
NSColor(srgbRed: 0.09, green: 0.31, blue: 0.32, alpha: 1).setFill()
backing.fill()
NSGraphicsContext.restoreGraphicsState()

func page(left: Bool, lower: Bool) -> NSBezierPath {
    func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: left ? x : 1024 - x, y: y) }
    let path = NSBezierPath()
    let offset: CGFloat = lower ? -17 : 0
    path.move(to: p(512, 310 + offset))
    path.curve(to: p(210, 337 + offset), controlPoint1: p(454, 373 + offset), controlPoint2: p(336, 381 + offset))
    path.line(to: p(256, 511 + offset))
    path.curve(to: p(512, 405 + offset), controlPoint1: p(358, 535 + offset), controlPoint2: p(470, 511 + offset))
    path.close()
    return path
}
for isLeft in [true, false] {
    let lower = page(left: isLeft, lower: true)
    NSColor(srgbRed: 0.79, green: 0.75, blue: 0.67, alpha: 1).setFill(); lower.fill()
    let upper = page(left: isLeft, lower: false)
    NSGradient(starting: ivory, ending: NSColor(srgbRed: 0.91, green: 0.87, blue: 0.78, alpha: 1))!
        .draw(in: upper, angle: isLeft ? -35 : 215)
    warmEdge.withAlphaComponent(0.55).setStroke(); upper.lineWidth = 2; upper.stroke()
}
let spine = NSBezierPath()
spine.move(to: NSPoint(x: 512, y: 312)); spine.line(to: NSPoint(x: 512, y: 405))
spine.lineWidth = 3; warmEdge.withAlphaComponent(0.55).setStroke(); spine.stroke()
NSGraphicsContext.restoreGraphicsState()
canvas.unlockFocus()

func export(_ pixels: Int, to url: URL) throws {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    context.imageInterpolation = .high
    NSGraphicsContext.current = context
    canvas.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels), from: .zero, operation: .copy, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    try bitmap.representation(using: .png, properties: [:])!.write(to: url)
}
let destination = project.appendingPathComponent("BookVoiced/Resources/Assets.xcassets/AppIcon.appiconset")
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        try export(size * scale, to: destination.appendingPathComponent("icon_\(size)x\(size)@\(scale)x.png"))
    }
}
try export(512, to: project.appendingPathComponent("BookVoiced/Resources/Assets.xcassets/BrandIcon.imageset/BrandIcon.png"))
