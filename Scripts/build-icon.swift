import AppKit

// App icon: a display whose screen is filled with a vivid "live wallpaper"
// (flowing glowing ribbon). Nothing spills outside the screen.
let size: CGFloat = 1024
let canvas = NSRect(x: 0, y: 0, width: size, height: size)

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}

func wavyPolygon(baseY: CGFloat, amplitude: CGFloat, cycles: CGFloat, phase: CGFloat,
                 thickness: CGFloat, xStart: CGFloat, xEnd: CGFloat, step: CGFloat = 5) -> NSBezierPath {
    var points: [NSPoint] = []
    var x = xStart
    while x <= xEnd {
        let t = (x - xStart) / (xEnd - xStart)
        let y = baseY + sin(t * .pi * 2 * cycles + phase) * amplitude
        points.append(NSPoint(x: x, y: y))
        x += step
    }

    let path = NSBezierPath()
    let half = thickness / 2
    path.move(to: NSPoint(x: points[0].x, y: points[0].y + half))
    for p in points { path.line(to: NSPoint(x: p.x, y: p.y + half)) }
    let last = points[points.count - 1]
    path.appendArc(withCenter: last, radius: half, startAngle: 90, endAngle: -90, clockwise: true)
    for p in points.reversed() { path.line(to: NSPoint(x: p.x, y: p.y - half)) }
    let first = points[0]
    path.appendArc(withCenter: first, radius: half, startAngle: -90, endAngle: -270, clockwise: true)
    path.close()
    return path
}

func drawIcon() -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    defer { image.unlockFocus() }
    guard NSGraphicsContext.current != nil else { return image }

    let inset: CGFloat = 34
    let rect = canvas.insetBy(dx: inset, dy: inset)
    let radius: CGFloat = 232
    let shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    // Drop shadow under the squircle.
    NSGraphicsContext.saveGraphicsState()
    let drop = NSShadow()
    drop.shadowOffset = NSSize(width: 0, height: -12)
    drop.shadowBlurRadius = 36
    drop.shadowColor = NSColor.black.withAlphaComponent(0.4)
    drop.set()
    NSColor.black.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    shape.addClip()

    // Deep space background outside the screen.
    if let base = NSGradient(colors: [color(8, 12, 40), color(22, 10, 54)]) {
        base.draw(in: rect, angle: 90)
    }
    if let cyanGlow = NSGradient(colors: [color(34, 211, 238, 0.30), color(34, 211, 238, 0)]) {
        cyanGlow.draw(fromCenter: NSPoint(x: 180, y: 840), radius: 0,
                      toCenter: NSPoint(x: 180, y: 840), radius: 600, options: [])
    }
    if let magentaGlow = NSGradient(colors: [color(217, 70, 239, 0.28), color(217, 70, 239, 0)]) {
        magentaGlow.draw(fromCenter: NSPoint(x: 850, y: 200), radius: 0,
                         toCenter: NSPoint(x: 850, y: 200), radius: 580, options: [])
    }

    // Display geometry.
    let screenRect = NSRect(x: 196, y: 300, width: 632, height: 472)
    let screenRadius: CGFloat = 58
    let frameWidth: CGFloat = 28
    let interiorRect = screenRect.insetBy(dx: frameWidth, dy: frameWidth)
    let interiorRadius = screenRadius - frameWidth

    // ---- Everything inside the screen is clipped to the interior ----
    NSGraphicsContext.saveGraphicsState()
    let interior = NSBezierPath(roundedRect: interiorRect, xRadius: interiorRadius, yRadius: interiorRadius)
    interior.addClip()

    // Wallpaper base gradient inside the display.
    if let wall = NSGradient(colors: [
        color(18, 16, 66),
        color(84, 22, 135),
        color(12, 92, 110)
    ]) {
        wall.draw(in: interiorRect, angle: 65)
    }
    // Soft colour pools.
    if let poolA = NSGradient(colors: [color(56, 189, 248, 0.45), color(56, 189, 248, 0)]) {
        poolA.draw(fromCenter: NSPoint(x: 320, y: 700), radius: 0,
                   toCenter: NSPoint(x: 320, y: 700), radius: 330, options: [])
    }
    if let poolB = NSGradient(colors: [color(232, 121, 249, 0.42), color(232, 121, 249, 0)]) {
        poolB.draw(fromCenter: NSPoint(x: 760, y: 420), radius: 0,
                   toCenter: NSPoint(x: 760, y: 420), radius: 330, options: [])
    }

    // Flow ribbon: the "live" wallpaper.
    let ribbon = wavyPolygon(baseY: 585, amplitude: 72, cycles: 0.95, phase: 0.5,
                             thickness: 132, xStart: 170, xEnd: 860)
    NSGraphicsContext.saveGraphicsState()
    let ribbonGlow = NSShadow()
    ribbonGlow.shadowOffset = .zero
    ribbonGlow.shadowBlurRadius = 42
    ribbonGlow.shadowColor = color(56, 189, 248, 0.9)
    ribbonGlow.set()
    if let ribbonGradient = NSGradient(colors: [
        color(34, 211, 238),
        color(99, 102, 241),
        color(232, 121, 249),
        color(251, 146, 60)
    ]) {
        ribbonGradient.draw(in: ribbon, angle: 0)
    }
    NSGraphicsContext.restoreGraphicsState()

    // Thin echo ribbon underneath.
    let echo = wavyPolygon(baseY: 470, amplitude: 50, cycles: 0.95, phase: 2.2,
                           thickness: 38, xStart: 170, xEnd: 860)
    if let echoGradient = NSGradient(colors: [
        color(165, 243, 252, 0.85),
        color(244, 114, 182, 0.85),
        color(253, 186, 116, 0.85)
    ]) {
        echoGradient.draw(in: echo, angle: 0)
    }

    // Glass sheen + bottom vignette.
    if let sheen = NSGradient(colors: [color(255, 255, 255, 0.30), color(255, 255, 255, 0.0)]) {
        sheen.draw(in: interiorRect, angle: 70)
    }
    if let vignette = NSGradient(colors: [color(4, 8, 26, 0.0), color(4, 8, 26, 0.35)]) {
        vignette.draw(in: interiorRect, angle: 90)
    }

    NSGraphicsContext.restoreGraphicsState()
    // ---- end clipped screen content ----

    // Display outline (hollow ring, even-odd).
    NSGraphicsContext.saveGraphicsState()
    let frameGlow = NSShadow()
    frameGlow.shadowOffset = .zero
    frameGlow.shadowBlurRadius = 24
    frameGlow.shadowColor = color(125, 211, 252, 0.55)
    frameGlow.set()
    let ring = NSBezierPath(roundedRect: screenRect, xRadius: screenRadius, yRadius: screenRadius)
    ring.append(NSBezierPath(roundedRect: interiorRect, xRadius: interiorRadius, yRadius: interiorRadius))
    ring.windingRule = .evenOdd
    if let frameGradient = NSGradient(colors: [color(255, 255, 255, 0.98), color(186, 230, 253, 0.94)]) {
        frameGradient.draw(in: ring, angle: 90)
    }
    NSGraphicsContext.restoreGraphicsState()

    // Stand: neck + base.
    let standColor = color(226, 240, 255, 0.95)
    let neck = NSBezierPath()
    neck.move(to: NSPoint(x: 452, y: 302))
    neck.line(to: NSPoint(x: 572, y: 302))
    neck.line(to: NSPoint(x: 548, y: 232))
    neck.line(to: NSPoint(x: 476, y: 232))
    neck.close()
    standColor.setFill()
    neck.fill()

    let base = NSBezierPath(roundedRect: NSRect(x: 376, y: 196, width: 272, height: 42),
                            xRadius: 21, yRadius: 21)
    if let baseGradient = NSGradient(colors: [color(226, 240, 255, 0.98), color(148, 190, 235, 0.95)]) {
        baseGradient.draw(in: base, angle: 90)
    }

    // Inner rim highlight on the squircle.
    color(255, 255, 255, 0.16).setStroke()
    let rim = NSBezierPath(roundedRect: rect.insetBy(dx: 4, dy: 4), xRadius: radius, yRadius: radius)
    rim.lineWidth = 6
    rim.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return image
}

let icon = drawIcon()
let work = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

for s in [16, 32, 128, 256, 512, 1024] {
    let repr = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: s,
        pixelsHigh: s,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: repr)
    icon.draw(in: NSRect(x: 0, y: 0, width: s, height: s))
    NSGraphicsContext.restoreGraphicsState()
    let png = repr.representation(using: .png, properties: [:])!
    try? png.write(to: work.appendingPathComponent("icon_\(s)x\(s).png"))
}

print("Generated icon PNGs in \(work.path)")
