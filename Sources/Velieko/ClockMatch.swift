import AppKit
import Vision

/// Looks for clocks that suit a wallpaper. An experiment: it measures the picture
/// (light, colours, calm places, the sky, what draws attention) and scores a
/// number of looks. Everything happens on this Mac, without the internet.
enum ClockMatch {
    /// The best clocks first, each of another look. What the clock tells stays the same.
    static func ideas(for picture: CGImage, sky: CGImage?, aspect: CGFloat, keeping style: ClockStyle, families: [String] = ClockDrawing.families) -> [ClockStyle] {
        guard let scene = Scene(picture, sky, aspect) else { return [] }
        return Recipe.all(families).compactMap { recipe in
            guard scene.sky != nil else { return best(recipe, scene, style) }
            // Behind the landscape, smaller if there is little sky; otherwise just in front.
            for part in [1, 0.8, 0.6] {
                if let idea = best(recipe, scene, style, part, isBehind: true) { return (idea.style, idea.score - Float(1 - part)) }
            }
            return best(recipe, scene, style).map { ($0.style, $0.score - 1.2) }
        }.sorted { $0.score > $1.score }.map(\.style)
    }

    // MARK: - The picture

    /// The wallpaper as a small grid; row 0 is the lowest.
    struct Scene {
        static let wide = 96
        let high: Int, aspect: CGFloat
        var colours: [SIMD3<Float>] = [], light: [Float] = [], rough: [Float] = [], attention: [Float] = []
        /// How much of each cell is sky; `nil` without a clear sky.
        var sky: [Float]?
        /// Hues in the wallpaper, strongest first.
        var hues: [CGFloat] = []
        var brightness: Float = 0, colourful: Float = 0, busy: Float = 0

        init?(_ picture: CGImage, _ mask: CGImage?, _ aspect: CGFloat) {
            let wide = Self.wide, high = max(Int(CGFloat(wide) / max(aspect, 0.3)), 8), count = wide * high
            self.high = high
            self.aspect = aspect
            guard let pixels = Self.cells(picture, wide, high) else { return nil }
            colours = (0..<count).map { SIMD3(Float(pixels[$0 * 4]), Float(pixels[$0 * 4 + 1]), Float(pixels[$0 * 4 + 2])) / 255 }
            light = colours.map(Self.luminance)
            rough = [Float](repeating: 0, count: count)
            for y in 0..<high {
                for x in 0..<wide {
                    let i = y * wide + x, right = colours[x < wide - 1 ? i + 1 : i], up = colours[y < high - 1 ? i + wide : i]
                    rough[i] = abs(colours[i] - right).max() + abs(colours[i] - up).max()
                }
            }
            if let mask, let cells = Self.cells(mask, wide, high) { sky = (0..<count).map { Float(cells[$0 * 4 + 3]) / 255 } }
            attention = Self.attention(picture, wide, high, aspect) ?? [Float](repeating: 0, count: count)

            var weights = [Float](repeating: 0, count: 12), turns = [SIMD2<Float>](repeating: .zero, count: 12)
            for colour in colours {
                let spread = colour.max() - colour.min()
                colourful += spread / Float(count)
                guard spread > 0.12 else { continue }
                let hue = Float(Self.hue(colour)), group = min(Int(hue * 12), 11), weight = spread * spread
                weights[group] += weight
                turns[group] += SIMD2(cos(hue * 2 * .pi), sin(hue * 2 * .pi)) * weight
            }
            hues = weights.indices.filter { weights[$0] > Float(count) * 0.002 }.sorted { weights[$0] > weights[$1] }.map {
                let turn = CGFloat(atan2(turns[$0].y, turns[$0].x)) / (2 * .pi)
                return turn < 0 ? turn + 1 : turn
            }
            brightness = light.reduce(0, +) / Float(count)
            busy = rough.reduce(0, +) / Float(count)
        }

        /// Filled the way a wallpaper fills the screen.
        private static func cells(_ image: CGImage, _ wide: Int, _ high: Int) -> [UInt8]? {
            var bytes = [UInt8](repeating: 0, count: wide * high * 4)
            let done = bytes.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.interpolationQuality = .high
                // Upside down, so that row 0 is the lowest.
                context.translateBy(x: 0, y: CGFloat(high))
                context.scaleBy(x: 1, y: -1)
                context.draw(image, in: filled(image, wide, high))
                return true
            }
            return done ? bytes : nil
        }

        private static func filled(_ image: CGImage, _ wide: Int, _ high: Int) -> CGRect {
            let scale = max(CGFloat(wide) / CGFloat(image.width), CGFloat(high) / CGFloat(image.height)), size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            return CGRect(x: (CGFloat(wide) - size.width) / 2, y: (CGFloat(high) - size.height) / 2, width: size.width, height: size.height)
        }

        /// Faces, animals and other things people look at first.
        private static func attention(_ image: CGImage, _ wide: Int, _ high: Int, _ aspect: CGFloat) -> [Float]? {
            let request = VNGenerateAttentionBasedSaliencyImageRequest()
            guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil, let map = request.results?.first?.pixelBuffer else { return nil }
            CVPixelBufferLockBaseAddress(map, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
            guard CVPixelBufferGetPixelFormatType(map) == kCVPixelFormatType_OneComponent32Float, let base = CVPixelBufferGetBaseAddress(map) else { return nil }
            let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map), row = CVPixelBufferGetBytesPerRow(map), place = filled(image, wide, high)
            return (0..<wide * high).map { i in
                let x = (CGFloat(i % wide) + 0.5 - place.minX) / place.width, y = 1 - (CGFloat(i / wide) + 0.5 - place.minY) / place.height
                let line = base.advanced(by: min(max(Int(y * CGFloat(h)), 0), h - 1) * row).assumingMemoryBound(to: Float.self)
                return line[min(max(Int(x * CGFloat(w)), 0), w - 1)]
            }
        }

        static func luminance(_ colour: SIMD3<Float>) -> Float {
            func linear(_ value: Float) -> Float { value <= 0.04 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(colour.x) + 0.7152 * linear(colour.y) + 0.0722 * linear(colour.z)
        }

        static func hue(_ c: SIMD3<Float>) -> CGFloat {
            let high = c.max(), spread = high - c.min()
            guard spread > 0 else { return 0 }
            let hue = high == c.x ? (c.y - c.z) / spread : high == c.y ? 2 + (c.z - c.x) / spread : 4 + (c.x - c.y) / spread
            return CGFloat(hue < 0 ? hue + 6 : hue) / 6
        }

        /// The cells of a part of the screen (0...1).
        func cells(_ area: CGRect) -> [Int] {
            let xs = max(Int(area.minX * CGFloat(Self.wide)), 0)..<max(min(Int(ceil(area.maxX * CGFloat(Self.wide))), Self.wide), 1)
            let ys = max(Int(area.minY * CGFloat(high)), 0)..<max(min(Int(ceil(area.maxY * CGFloat(high))), high), 1)
            return ys.flatMap { y in xs.map { y * Self.wide + $0 } }
        }
    }

    // MARK: - The looks

    struct Recipe {
        var kind = ClockStyle.Kind.digital, letters = UILook.Letters.standard, family: String?, thickness = 5, size = 0.2
        var glows = false, shadow = 0.28, isColourful = false
        /// How well it suits this kind of picture.
        let suits: (Scene) -> Float

        static func all(_ families: [String]) -> [Recipe] {
            func calm(_ s: Scene) -> Float { max(0, 1 - s.busy * 4) }
            func dark(_ s: Scene) -> Float { max(0, 1 - s.brightness * 4) }
            func nature(_ s: Scene) -> Float { s.sky == nil ? 0 : 1 }
            func vivid(_ s: Scene) -> Float { min(s.colourful * 2, 1) }
            func has(_ family: String) -> String? { families.contains(family) ? family : nil }
            var all = [
                Recipe(letters: .serif, thickness: 4) { 0.5 + nature($0) + 0.3 * calm($0) },
                Recipe(thickness: 2, size: 0.24) { 0.5 * calm($0) + 0.5 * nature($0) + 0.2 },
                Recipe(kind: .stacked, letters: .rounded, thickness: 7, size: 0.18, isColourful: true) { 0.4 + 0.9 * vivid($0) },
                Recipe(letters: .rounded, thickness: 6, glows: true, shadow: 0.8, isColourful: true) { 1.1 * dark($0) + 0.6 * vivid($0) },
                Recipe(letters: .mono, thickness: 4, size: 0.17) { 0.7 * dark($0) + 0.6 * (1 - vivid($0)) },
                Recipe(kind: .words, letters: .serif, thickness: 4, size: 0.17) { 0.6 * calm($0) + 0.4 * nature($0) },
                Recipe(kind: .hands, thickness: 3, size: 0.17) { 0.7 * calm($0) + 0.1 },
                Recipe(thickness: 7, size: 0.21, shadow: 0.5) { 0.5 + min($0.busy * 3, 1) * 0.7 }
            ]
            if let didot = has("Didot") { all.append(Recipe(family: didot, thickness: 5, size: 0.21) { 0.7 * dark($0) + 0.5 * calm($0) }) }
            if let futura = has("Futura") { all.append(Recipe(family: futura, thickness: 5, size: 0.19, isColourful: true) { 0.4 * vivid($0) + 0.5 * calm($0) }) }
            return all
        }
    }

    // MARK: - Trying

    private static func best(_ recipe: Recipe, _ scene: Scene, _ old: ClockStyle, _ part: Double = 1, isBehind: Bool = false) -> (style: ClockStyle, score: Float)? {
        var style = old
        (style.kind, style.letters, style.family, style.thickness, style.size) = (recipe.kind, recipe.letters, recipe.family, recipe.thickness, recipe.size * part)
        (style.glows, style.shadow, style.isOutlined, style.opacity, style.plate) = (recipe.glows, recipe.shadow, false, 1, .none)
        (style.fadesTo, style.dateColour, style.datePlace, style.dateSize) = (nil, nil, .above, 1)
        style.isBehind = isBehind

        // As on a screen of 1000 high.
        let height = 1000 * style.size, digits = ClockDrawing(style: style, moment: .init(time: style.showsSeconds ? "10:09:36" : "10:09", language: VideoStore.shared.settings.language.code)).size(height)
        let part = CGSize(width: digits.width / (1000 * scene.aspect), height: digits.height / 1000), line = style.showsDate || style.showsWeather || style.showsBattery ? style.size * 0.24 : 0
        guard part.width < 0.96, part.height + line < 0.9 else { return nil }
        func mean(_ values: [Float], _ cells: [Int]) -> Float { cells.reduce(0) { $0 + values[$1] } / Float(max(cells.count, 1)) }
        /// The best place; with a sky the clock may stand partly behind the landscape.
        func place(_ sky: [Float]?) -> (score: Float, x: Double, y: Double, cells: [Int])? {
            var top: (score: Float, x: Double, y: Double, cells: [Int])?
            for x in stride(from: 0.14, through: 0.86, by: 0.06) {
                for y in stride(from: 0.2, through: 0.9, by: 0.03) {
                    let whole = CGRect(x: x - part.width / 2, y: y - (part.height + line) / 2, width: part.width, height: part.height + line)
                    // Room for the menu bar and the Dock.
                    guard whole.minX > 0.03, whole.maxX < 0.97, whole.minY > 0.1, whole.maxY < 0.95 else { continue }
                    let area = CGRect(x: whole.minX, y: whole.minY, width: part.width, height: part.height), all = scene.cells(area)
                    var score = -0.7 * Float(abs(x - 0.5)) - 0.8 * Float(abs(y - 0.72)), seen = all
                    if let sky {
                        // The upper part free, and the lower edge just behind the mountains.
                        let upper = mean(sky, scene.cells(CGRect(x: area.minX, y: area.minY + area.height * 0.45, width: area.width, height: area.height * 0.55))), free = mean(sky, all)
                        // So much hidden that nobody can read it.
                        guard upper > 0.93, free > (style.kind == .words ? 0.95 : style.kind == .stacked ? 0.88 : 0.76) else { continue }
                        score -= 6 * max(0, 0.97 - upper) + 5 * max(0, 0.82 - free)
                        if (0.82...0.97).contains(free), upper > 0.95 { score += style.kind == .hands || style.kind == .words ? 0 : 0.7 }
                        if style.kind == .hands || style.kind == .words { score -= 4 * max(0, 0.96 - free) }
                        seen = all.filter { sky[$0] > 0.5 }
                    } else {
                        score -= 1.2 * mean(scene.attention, all) + 2.5 * mean(scene.rough, all)
                    }
                    guard seen.count > 4 else { continue }
                    let light = mean(scene.light, seen)
                    func uneven(_ cells: [Int]) -> Float { (cells.reduce(0) { $0 + (scene.light[$1] - light) * (scene.light[$1] - light) } / Float(max(cells.count, 1))).squareRoot() }
                    score -= 3 * uneven(seen)
                    // The date has the same colour, and is never behind anything.
                    if line > 0 {
                        let width = max(part.width, style.size * 2.1 / scene.aspect)
                        let cells = scene.cells(CGRect(x: x - width / 2, y: area.maxY, width: width, height: line))
                        score -= 3 * uneven(cells)
                        if let sky { score -= 12 * max(0, 0.99 - mean(sky, cells)) }
                    }
                    if score > (top?.score ?? -.infinity) { top = (score, x, y, seen) }
                }
            }
            return top
        }

        guard let top = place(isBehind ? scene.sky : nil) else { return nil }
        (style.x, style.y) = (abs(top.x - 0.5) < 0.02 ? 0.5 : top.x, top.y)
        let ink = colour(recipe, scene, top.cells)
        (style.colour, style.fadesTo) = (ink.first, ink.second)
        // Hard to read: more shadow, or a plate behind it.
        if ink.contrast < 2.2 { style.shadow = max(style.shadow, 0.6) }
        if ink.contrast < 1.6 { style.plate = Scene.luminance(rgb(ink.first)) > 0.4 ? .dark : .light }
        return (style, recipe.suits(scene) + top.score + min(ink.contrast, 5) * 0.12)
    }

    /// White, dark, or a colour of the wallpaper itself: what is easy to read wins.
    private static func colour(_ recipe: Recipe, _ scene: Scene, _ cells: [Int]) -> (first: String, second: String?, contrast: Float) {
        // Readable everywhere, not only on average.
        func contrast(_ hex: String) -> Float {
            let own = Scene.luminance(rgb(hex)), all = cells.map { cell -> Float in
                let other = scene.light[cell]
                return (max(own, other) + 0.05) / (min(own, other) + 0.05)
            }.sorted()
            return all[all.count / 5]
        }
        func hex(_ hue: CGFloat, _ saturation: CGFloat, _ brightness: CGFloat) -> String { NSColor(colorSpace: .sRGB, hue: hue, saturation: saturation, brightness: brightness, alpha: 1).hex }
        var tries: [(hex: String, bonus: Float)] = [("#FFFFFF", recipe.isColourful ? 0 : 0.5), ("#1B1B1F", 0)]
        for (index, hue) in scene.hues.prefix(4).enumerated() {
            let bonus = 0.5 - 0.1 * Float(index)
            tries.append((hex(hue, 0.18, 1), bonus + 0.1))
            tries.append((hex(hue, 0.55, 1), bonus + (recipe.isColourful ? 0.9 : -0.2)))
            tries.append((hex(hue, 0.6, 0.22), bonus))
        }
        let scored = tries.map { (hex: $0.hex, contrast: contrast($0.hex), score: min(contrast($0.hex), 4) + $0.bonus) }
        guard let first = scored.max(by: { $0.score < $1.score }) else { return ("#FFFFFF", nil, 1) }
        guard recipe.isColourful else { return (first.hex, nil, first.contrast) }
        // A second colour next to it, as light or dark as the first.
        let isLight = Scene.luminance(rgb(first.hex)) > 0.3
        let second = scored.filter { $0.hex != first.hex && (Scene.luminance(rgb($0.hex)) > 0.3) == isLight && $0.contrast > max(1.8, first.contrast * 0.5) }.max { $0.score < $1.score }
        return (first.hex, second?.hex, first.contrast)
    }

    private static func rgb(_ hex: String) -> SIMD3<Float> {
        let colour = NSColor(hex: hex) ?? .white
        return SIMD3(Float(colour.redComponent), Float(colour.greenComponent), Float(colour.blueComponent))
    }
}
