import AppKit

// Background of the Velieko.dmg window: drag to Applications, then how to
// open the app the first time (it is free, so Apple has not checked it).
// Usage: swift build-dmg-background.swift <out.png> <scale>
let width: CGFloat = 640, height: CGFloat = 480
let args = CommandLine.arguments
let out = args.count > 1 ? args[1] : "background.png"
let scale = args.count > 2 ? CGFloat(Double(args[2]) ?? 1) : 1

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: a)
}

// Top-left coordinates, like Finder uses for icon positions.
func y(_ top: CGFloat) -> CGFloat { height - top }

func text(_ string: String, at point: NSPoint, size: CGFloat, weight: NSFont.Weight = .regular,
          color c: NSColor = color(0x1d1d1f), center: Bool = false, width w: CGFloat = 560) {
    let style = NSMutableParagraphStyle()
    style.alignment = center ? .center : .left
    style.lineSpacing = 2
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: c, .paragraphStyle: style]
    let s = NSAttributedString(string: string, attributes: attrs)
    let h = s.boundingRect(with: NSSize(width: w, height: 200), options: .usesLineFragmentOrigin).height
    let x = center ? point.x - w / 2 : point.x
    s.draw(with: NSRect(x: x, y: y(point.y) - h, width: w, height: h), options: .usesLineFragmentOrigin)
}

func rich(_ parts: [(String, Bool)], at point: NSPoint, size: CGFloat, color c: NSColor) {
    let s = NSMutableAttributedString()
    for (part, bold) in parts {
        s.append(NSAttributedString(string: part, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular), .foregroundColor: c]))
    }
    let h = s.size().height
    s.draw(at: NSPoint(x: point.x, y: y(point.y) - h))
}

func badge(_ n: String, at center: NSPoint) {
    let r: CGFloat = 13
    color(0x5b5bd6).setFill()
    NSBezierPath(ovalIn: NSRect(x: center.x - r, y: y(center.y) - r, width: 2 * r, height: 2 * r)).fill()
    text(n, at: NSPoint(x: center.x, y: center.y - 9), size: 14, weight: .bold, color: .white, center: true, width: 26)
}

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: width, height: height)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// Light background, a little colour at the top.
NSGradient(colors: [color(0xeef0ff), color(0xf7f7fa)])!.draw(in: NSRect(x: 0, y: 0, width: width, height: height), angle: -90)

// Step 1: drag.
badge("1", at: NSPoint(x: 40, y: 38))
text("Drag Velieko to Applications", at: NSPoint(x: 62, y: 26), size: 17, weight: .semibold)
text("Sleep Velieko naar Applications", at: NSPoint(x: 62, y: 49), size: 13, color: color(0x6e6e73))

// Arrow between the two icons (icons sit at x 180 and 460, y 150).
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 262, y: y(150)))
arrow.line(to: NSPoint(x: 370, y: y(150)))
arrow.lineWidth = 5
arrow.lineCapStyle = .round
color(0x5b5bd6).setStroke()
arrow.stroke()
let head = NSBezierPath()
head.move(to: NSPoint(x: 380, y: y(150)))
head.line(to: NSPoint(x: 362, y: y(138)))
head.line(to: NSPoint(x: 362, y: y(162)))
head.close()
color(0x5b5bd6).setFill()
head.fill()

// Step 2: open the first time.
let card = NSRect(x: 20, y: 20, width: width - 40, height: 218)
color(0xffffff).setFill()
NSBezierPath(roundedRect: card, xRadius: 14, yRadius: 14).fill()
color(0x000000, 0.08).setStroke()
NSBezierPath(roundedRect: card.insetBy(dx: 0.5, dy: 0.5), xRadius: 14, yRadius: 14).stroke()

badge("2", at: NSPoint(x: 52, y: 278))
text("Open Velieko the first time", at: NSPoint(x: 74, y: 266), size: 17, weight: .semibold)
text("De eerste keer openen", at: NSPoint(x: 74, y: 289), size: 13, color: color(0x6e6e73))

let dark = color(0x1d1d1f), grey = color(0x6e6e73)
rich([("a.  Open Velieko. At the warning, click ", false), ("Done", true), (".", false)],
     at: NSPoint(x: 44, y: 322), size: 14, color: dark)
rich([("     Open Velieko. Klik bij de waarschuwing op ", false), ("Gereed", true), (".", false)],
     at: NSPoint(x: 44, y: 341), size: 12, color: grey)
rich([("b.  ", false), ("System Settings → Privacy & Security", true), (", scroll down, click ", false), ("Open Anyway", true), (".", false)],
     at: NSPoint(x: 44, y: 368), size: 14, color: dark)
rich([("     ", false), ("Systeeminstellingen → Privacy en beveiliging", true), (", scroll omlaag, klik ", false), ("Open toch", true), (".", false)],
     at: NSPoint(x: 44, y: 387), size: 12, color: grey)
text("Only needed once. Velieko is free, so Apple has not checked it; all source code is on GitHub.\nEenmalig. Velieko is gratis, daarom heeft Apple hem niet gecontroleerd; de broncode staat op GitHub.",
     at: NSPoint(x: 44, y: 418), size: 11, color: grey, width: 560)

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
