import AppKit
import Vision

/// Tries a clock before it is suggested: draws it for real and measures, at
/// every moment of the wallpaper, whether it can be read. On the main thread.
final class ClockCheck {
    /// The wallpaper at several moments, small, with row 0 the lowest.
    struct Moments {
        static let wide = 320
        let high: Int
        /// Of every moment and every pixel, how light it is.
        var light: [[Float]] = []
        /// What is not covered by the landscape or the figure; `nil` when nothing is.
        var free: [Float]?
        /// Never put a clock over these (0...1).
        var faces: [CGRect] = []

        init(_ pictures: [CGImage], free mask: CGImage?, aspect: CGFloat) {
            high = max(Int(CGFloat(Self.wide) / max(aspect, 0.3)), 24)
            for picture in pictures {
                guard let pixels = ClockMatch.Scene.cells(picture, Self.wide, high) else { continue }
                light.append((0..<Self.wide * high).map { ClockCheck.luminance(pixels[$0 * 4], pixels[$0 * 4 + 1], pixels[$0 * 4 + 2]) })
            }
            if let mask, let cells = ClockMatch.Scene.cells(mask, Self.wide, high) { free = (0..<Self.wide * high).map { Float(cells[$0 * 4 + 3]) / 255 } }
            // Someone can walk into the picture: look at the start, the middle and the end.
            for picture in Set([0, pictures.count / 2, pictures.count - 1]).filter(pictures.indices.contains).map({ pictures[$0] }) {
                let request = VNDetectFaceRectanglesRequest()
                try? VNImageRequestHandler(cgImage: picture).perform([request])
                // From the picture to the screen.
                let place = ClockMatch.Scene.filled(picture, Self.wide, high), toScreen = CGAffineTransform(scaleX: 1 / CGFloat(Self.wide), y: 1 / CGFloat(high)).translatedBy(x: place.minX, y: place.minY).scaledBy(x: place.width, y: place.height)
                faces += (request.results ?? []).map { $0.boundingBox.applying(toScreen) }
            }
        }
    }

    struct Result {
        /// The part that is hard to read at the worst moment (0...1).
        var digits: Float = 1, line: Float = 0
        /// The part that is covered, in the worst fifth of the clock.
        var covered: Float = 0
        var hitsFace = false
        var isFine: Bool { digits < 0.1 && line < 0.04 && covered < 0.42 && !hitsFace }
        var trouble: Float { digits + line + max(0, covered - 0.42) * 2 + (hitsFace ? 2 : 0) }
    }

    private static let luminances: [Float] = (0...255).map { let v = Float($0) / 255; return v <= 0.04 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    private static func luminance(_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> Float {
        let r = luminances[Int(red)] * 0.2126, g = luminances[Int(green)] * 0.7152, b = luminances[Int(blue)] * 0.0722
        return r + g + b
    }

    private let moments: Moments, area: CGRect, face = ClockFace()

    init(_ moments: Moments) {
        self.moments = moments
        area = CGRect(x: 0, y: 0, width: Moments.wide, height: moments.high)
    }

    func result(_ style: ClockStyle) -> Result {
        var plain = style
        (plain.shadow, plain.glows, plain.plate, plain.opacity, plain.isOn) = (0, false, .none, 1, true)
        face.show(plain)
        face.resize(to: area, scale: 1)
        var result = Result()
        result.hitsFace = moments.faces.contains { box in
            [face.digitsFrame, face.lineFrame ?? .null].contains { !$0.isNull && box.intersects(CGRect(x: $0.minX / area.width, y: $0.minY / area.height, width: $0.width / area.width, height: $0.height / area.height)) }
        }
        let digits = ink(face.layer), free = style.isBehind ? moments.free : nil
        if let free, let first = digits.map({ $0 % Moments.wide }).min(), let last = digits.map({ $0 % Moments.wide }).max() {
            var all = [Float](repeating: 0, count: 5), gone = all
            for i in digits {
                let part = (i % Moments.wide - first) * 5 / (last - first + 1)
                all[part] += 1
                if free[i] < 0.5 { gone[part] += 1 }
            }
            result.covered = zip(gone, all).map { $0 / max($1, 1) }.max() ?? 0
        }
        let colours = [style.colour] + (style.fadesTo.map { [$0] } ?? [])
        result.digits = colours.map { unreadable(free.map { free in digits.filter { free[$0] >= 0.5 } } ?? digits, $0, style, 1.9) }.max() ?? 1
        if face.lineFrame != nil { result.line = unreadable(ink(face.front), style.dateColour ?? style.colour, style, 2.4) }
        return result
    }

    /// The pixels that the clock itself covers.
    private func ink(_ layer: CALayer) -> [Int] {
        let wide = Moments.wide, high = moments.high
        var bytes = [UInt8](repeating: 0, count: wide * high)
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return }
            // Upside down, so that row 0 is the lowest.
            context.translateBy(x: 0, y: CGFloat(high))
            context.scaleBy(x: 1, y: -1)
            for part in layer.sublayers ?? [] where !part.isHidden {
                guard let contents = part.contents else { continue }
                context.draw(contents as! CGImage, in: part.frame.offsetBy(dx: layer.frame.minX, dy: layer.frame.minY))
            }
        }
        return bytes.indices.filter { bytes[$0] > 90 }
    }

    private func unreadable(_ pixels: [Int], _ colour: String, _ style: ClockStyle, _ enough: Float) -> Float {
        guard !pixels.isEmpty, let ink = NSColor(hex: colour) else { return pixels.isEmpty ? 1 : 0 }
        let own = Self.luminance(UInt8(ink.redComponent * 255), UInt8(ink.greenComponent * 255), UInt8(ink.blueComponent * 255))
        // A dark shadow helps light letters; a plate changes what is behind them.
        let dims: Float = (style.glows ? 1 : 1 - 0.45 * Float(style.shadow)) * (style.plate == .none ? 1 : style.plate == .dark ? 0.5 : 0.62), adds: Float = style.plate == .light ? 0.3 : 0
        return moments.light.map { light in
            Float(pixels.reduce(0) { count, i in
                let other = light[i] * dims + adds
                return count + ((max(own, other) + 0.05) / (min(own, other) + 0.05) < enough ? 1 : 0)
            }) / Float(pixels.count)
        }.max() ?? 0
    }

    // MARK: - Making it better

    /// Tries the places of an idea one by one, then other colours, and at last a plate.
    /// `nil` when it stays hard to read.
    func approve(_ places: [ClockStyle]) -> ClockStyle? {
        for style in places {
            if let good = repaired(style, all: false) { return good }
        }
        for style in places {
            if let good = repaired(style, all: true) { return good }
        }
        return nil
    }

    private func repaired(_ style: ClockStyle, all: Bool) -> ClockStyle? {
        let first = result(style)
        if first.isFine { return style }
        // Another place is the only help.
        guard first.covered < 0.42, !first.hitsFace else { return nil }
        var tries: [ClockStyle] = []
        func add(_ change: (inout ClockStyle) -> Void) { var new = style; change(&new); tries.append(new) }
        if first.digits < 0.1 {
            for colour in ["#FFFFFF", "#1B1B1F"] { add { $0.dateColour = colour } }
            add { $0.datePlace = .below }
        }
        if all {
            add { $0.shadow = 0.7; $0.glows = false }
            for (colour, shadow) in [("#FFFFFF", 0.7), ("#1B1B1F", 0.0)] {
                add { ($0.colour, $0.fadesTo, $0.shadow, $0.glows) = (colour, nil, shadow, false) }
            }
            for (colour, plate) in [("#FFFFFF", ClockStyle.Plate.dark), ("#1B1B1F", .light)] {
                add { ($0.colour, $0.fadesTo, $0.shadow, $0.glows, $0.plate) = (colour, nil, plate == .dark ? 0.6 : 0, false, plate) }
            }
        }
        return tries.first { result($0).isFine }
    }
}
