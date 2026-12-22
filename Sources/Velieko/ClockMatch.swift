import AppKit
import Vision

/// Looks for clocks that suit a wallpaper. An experiment: it measures the picture
/// (light, colours, calm places, the sky, what draws attention) and scores a
/// number of looks. Everything happens on this Mac, without the internet.
enum ClockMatch {
    /// What is known of a wallpaper: from several moments of it, so also of what moves or changes.
    struct Study {
        let scene: Scene, moments: ClockCheck.Moments

        /// Takes a moment, so not on the main thread.
        init?(_ pictures: [CGImage], free: CGImage?, aspect: CGFloat) {
            moments = ClockCheck.Moments(pictures, free: free, aspect: aspect)
            guard let scene = Scene(pictures, free, aspect) else { return nil }
            self.scene = scene
        }
    }

    /// The best clocks first, each of another look. What the clock tells stays the same.
    /// Every idea is drawn and measured; one that is hard to read is improved or left out. On the main thread.
    static func ideas(for study: Study, keeping style: ClockStyle, families: [String] = ClockDrawing.families, avoiding widgets: [CGRect] = []) -> [ClockStyle] {
        let scene = study.scene
        let all = Recipe.all(families).compactMap { recipe -> (styles: [ClockStyle], score: Float)? in
            guard scene.sky != nil else { return best(recipe, scene, style, avoiding: widgets) }
            // Behind the landscape, smaller if there is little sky; otherwise just in front.
            var found: (styles: [ClockStyle], score: Float)?
            for part in [1, 0.8, 0.6] {
                guard let idea = best(recipe, scene, style, part, isBehind: true, avoiding: widgets) else { continue }
                found = (idea.styles, idea.score - Float(1 - part))
                break
            }
            guard let front = best(recipe, scene, style, avoiding: widgets) else { return found }
            return found.map { ($0.styles + front.styles.prefix(1), $0.score) } ?? (front.styles, front.score - 1.2)
        }.sorted { $0.score > $1.score }
        // No room left between the widgets: then as if they were not there.
        if all.isEmpty, !widgets.isEmpty { return ideas(for: study, keeping: style, families: families) }
        let check = ClockCheck(study.moments), good = all.compactMap { check.approve($0.styles) }
        // A very restless wallpaper: then what comes closest.
        return good.isEmpty ? Array(all.compactMap(\.styles.first).sorted { check.result($0).trouble < check.result($1).trouble }.prefix(3)) : good
    }

    // MARK: - The picture

    /// The wallpaper as a small grid; row 0 is the lowest.
    struct Scene {
        static let wide = 96
        let high: Int, aspect: CGFloat
        var colours: [SIMD3<Float>] = [], light: [Float] = [], darkest: [Float] = [], lightest: [Float] = [], rough: [Float] = [], attention: [Float] = []
        /// How much of each cell is sky; `nil` without a clear sky.
        var sky: [Float]?
        /// Hues in the wallpaper, strongest first.
        var hues: [CGFloat] = []
        var brightness: Float = 0, colourful: Float = 0, busy: Float = 0

        init?(_ pictures: [CGImage], _ mask: CGImage?, _ aspect: CGFloat) {
            let wide = Self.wide, high = max(Int(CGFloat(wide) / max(aspect, 0.3)), 8), count = wide * high
            self.high = high
            self.aspect = aspect
            rough = [Float](repeating: 0, count: count)
            colours = [SIMD3<Float>](repeating: .zero, count: count)
            (light, darkest, lightest) = (rough, [Float](repeating: 1, count: count), rough)
            let moments = pictures.compactMap { Self.cells($0, wide, high) }, part = 1 / Float(max(moments.count, 1))
            guard !moments.isEmpty else { return nil }
            for pixels in moments {
                let now = (0..<count).map { SIMD3(Float(pixels[$0 * 4]), Float(pixels[$0 * 4 + 1]), Float(pixels[$0 * 4 + 2])) / 255 }
                for y in 0..<high {
                    for x in 0..<wide {
                        let i = y * wide + x, right = now[x < wide - 1 ? i + 1 : i], up = now[y < high - 1 ? i + wide : i], value = Self.luminance(now[i])
                        rough[i] += (abs(now[i] - right).max() + abs(now[i] - up).max()) * part
                        colours[i] += now[i] * part
                        light[i] += value * part
                        darkest[i] = min(darkest[i], value)
                        lightest[i] = max(lightest[i], value)
                    }
                }
            }
            if let mask, let cells = Self.cells(mask, wide, high) { sky = (0..<count).map { Float(cells[$0 * 4 + 3]) / 255 } }
            attention = Self.attention(pictures[pictures.count / 2], wide, high, aspect) ?? [Float](repeating: 0, count: count)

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
        static func cells(_ image: CGImage, _ wide: Int, _ high: Int) -> [UInt8]? {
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

        static func filled(_ image: CGImage, _ wide: Int, _ high: Int) -> CGRect {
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

    private static func best(_ recipe: Recipe, _ scene: Scene, _ old: ClockStyle, _ part: Double = 1, isBehind: Bool = false, avoiding widgets: [CGRect] = []) -> (styles: [ClockStyle], score: Float)? {
        var style = old
        (style.kind, style.letters, style.family, style.thickness, style.size) = (recipe.kind, recipe.letters, recipe.family, recipe.thickness, recipe.size * part)
        (style.glows, style.shadow, style.isOutlined, style.opacity, style.plate) = (recipe.glows, recipe.shadow, false, 1, .none)
        (style.fadesTo, style.dateColour, style.datePlace, style.dateSize) = (nil, nil, .above, 1)
        style.isBehind = isBehind

        // As on a screen of 1000 high.
        let height = 1000 * style.size, drawing = ClockDrawing(style: style, moment: .init(time: style.showsSeconds ? "10:09:36" : "10:09", language: VideoStore.shared.settings.language.code)), digits = drawing.size(height)
        // The whole line: with the weather and the battery it can be wider than the digits.
        let words = drawing.line(style.showsDate ? ClockFace.texts(Date(), style: style).date : "", ClockFace.extras(style), 1000 * min(style.size, 0.34) * 0.2), under = words.length > 0 ? words.size() : .zero
        let part = CGSize(width: digits.width / (1000 * scene.aspect), height: digits.height / 1000), line = under.height * 0.9 / 1000, lineWidth = under.width / (1000 * scene.aspect), widest = max(part.width, lineWidth)
        guard widest < 0.94, part.height + line < 0.9 else { return nil }
        func mean(_ values: [Float], _ cells: [Int]) -> Float { cells.reduce(0) { $0 + values[$1] } / Float(max(cells.count, 1)) }
        /// The best place; with a sky the clock may stand partly behind the landscape.
        func places(_ sky: [Float]?) -> [(score: Float, x: Double, y: Double, cells: [Int])] {
            var all: [(score: Float, x: Double, y: Double, cells: [Int])] = []
            for x in stride(from: 0.14, through: 0.86, by: 0.06) {
                for y in stride(from: 0.2, through: 0.9, by: 0.03) {
                    let whole = CGRect(x: x - widest / 2, y: y - (part.height + line) / 2, width: widest, height: part.height + line)
                    // Room for the menu bar and the Dock.
                    guard whole.minX > 0.03, whole.maxX < 0.97, whole.minY > 0.1, whole.maxY < 0.95, !widgets.contains(where: { $0.insetBy(dx: -0.01, dy: -0.015).intersects(whole) }) else { continue }
                    let area = CGRect(x: x - part.width / 2, y: whole.minY, width: part.width, height: part.height), inside = scene.cells(area)
                    var score = -0.7 * Float(abs(x - 0.5)) - 0.8 * Float(abs(y - 0.72)), seen = inside
                    if let sky {
                        // The upper part free, and the lower edge just behind the mountains.
                        let upper = mean(sky, scene.cells(CGRect(x: area.minX, y: area.minY + area.height * 0.45, width: area.width, height: area.height * 0.55))), free = mean(sky, inside)
                        // So much hidden that nobody can read it.
                        guard upper > 0.93, free > (style.kind == .words ? 0.95 : style.kind == .stacked ? 0.88 : 0.76) else { continue }
                        score -= 6 * max(0, 0.97 - upper) + 5 * max(0, 0.82 - free)
                        if (0.82...0.97).contains(free), upper > 0.95 { score += style.kind == .hands || style.kind == .words ? 0 : 0.7 }
                        if style.kind == .hands || style.kind == .words { score -= 4 * max(0, 0.96 - free) }
                        seen = inside.filter { sky[$0] > 0.5 }
                    } else {
                        score -= 1.2 * mean(scene.attention, inside)
                    }
                    guard seen.count > 4 else { continue }
                    // Restless, or something that comes by.
                    score -= 2.5 * mean(scene.rough, seen) + 1.5 * (mean(scene.lightest, seen) - mean(scene.darkest, seen))
                    let light = mean(scene.light, seen)
                    func uneven(_ cells: [Int]) -> Float { (cells.reduce(0) { $0 + (scene.light[$1] - light) * (scene.light[$1] - light) } / Float(max(cells.count, 1))).squareRoot() }
                    score -= 3 * uneven(seen)
                    // The date has the same colour, and is never behind anything.
                    if line > 0 {
                        let cells = scene.cells(CGRect(x: x - lineWidth / 2, y: area.maxY, width: lineWidth, height: line))
                        score -= 3 * uneven(cells)
                        if let sky { score -= 12 * max(0, 0.99 - mean(sky, cells)) }
                    }
                    all.append((score, x, y, seen))
                }
            }
            // The best ones that are not next to each other.
            var chosen: [(score: Float, x: Double, y: Double, cells: [Int])] = []
            for place in all.sorted(by: { $0.score > $1.score }) where !chosen.contains(where: { abs($0.x - place.x) < 0.11 && abs($0.y - place.y) < 0.08 }) {
                chosen.append(place)
                if chosen.count == 4 { break }
            }
            return chosen
        }

        let found = places(isBehind ? scene.sky : nil)
        guard let top = found.first else { return nil }
        var styles: [ClockStyle] = [], readable: Float = 0
        for place in found {
            (style.x, style.y) = (abs(place.x - 0.5) < 0.02 ? 0.5 : place.x, place.y)
            let ink = colour(recipe, scene, place.cells)
            (style.colour, style.fadesTo) = (ink.first, ink.second)
            // Hard to read: more shadow.
            style.shadow = ink.contrast < 2.2 ? max(recipe.shadow, 0.6) : recipe.shadow
            if styles.isEmpty { readable = min(ink.contrast, 5) }
            styles.append(style)
        }
        return (styles, recipe.suits(scene) + top.score + readable * 0.12)
    }

    /// White, dark, or a colour of the wallpaper itself: what is easy to read wins.
    private static func colour(_ recipe: Recipe, _ scene: Scene, _ cells: [Int]) -> (first: String, second: String?, contrast: Float) {
        // Readable everywhere, not only on average.
        func contrast(_ hex: String) -> Float {
            let own = Scene.luminance(rgb(hex)), all = cells.map { cell -> Float in
                // At the worst moment.
                [scene.darkest[cell], scene.lightest[cell]].map { (max(own, $0) + 0.05) / (min(own, $0) + 0.05) }.min()!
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
