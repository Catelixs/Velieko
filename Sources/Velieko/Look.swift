import AppKit
import CoreImage
import SwiftUI

/// Everything you can change about the window on top of a theme (Look tab).
struct UILook: Codable, Equatable {
    /// What a colour follows when it is not one of your own ("#RRGGBB").
    static let theme = "theme", wallpaper = "wallpaper"

    enum Background: String, Codable, CaseIterable {
        case theme, colour, wallpaper
        var label: String {
            switch self {
            case .theme: return L("Theme")
            case .colour: return L("Colour")
            case .wallpaper: return L("Wallpaper")
            }
        }
    }

    enum Letters: String, Codable, CaseIterable {
        case standard, rounded, serif, mono
        var label: String {
            switch self {
            case .standard: return L("Standard")
            case .rounded: return L("Round")
            case .serif: return L("Book")
            case .mono: return L("Typewriter")
            }
        }
        /// For the few parts that are SwiftUI.
        var swiftUI: Font.Design {
            switch self {
            case .standard, .rounded: return .rounded
            case .serif: return .serif
            case .mono: return .monospaced
            }
        }
        var design: NSFontDescriptor.SystemDesign {
            switch self {
            case .standard: return .default
            case .rounded: return .rounded
            case .serif: return .serif
            case .mono: return .monospaced
            }
        }
    }

    enum Effect: String, Codable, CaseIterable {
        case theme, none, snow, stars, rain, mist
        var label: String {
            switch self {
            case .theme: return L("Same as theme")
            case .none: return L("None")
            case .snow: return L("Snow")
            case .stars: return L("Twinkling stars")
            case .rain: return L("Rain")
            case .mist: return L("Mist")
            }
        }
    }

    static let cornerRange = 0.0...24.0, pictureRange = 110.0...240.0
    static let colours = ["#0A84FF", "#A45CFF", "#FF5CA8", "#FF5A52", "#FF9F2E", "#FFD43B", "#34C76A"]

    var accent = theme
    var background = Background.theme
    var colour = "#0A84FF"
    var corners = 14.0
    /// How solid the panels are; 0.5 is as the theme meant it.
    var panels = 0.5
    /// Smallest width of a wallpaper in the list.
    var pictures = 138.0
    var letters = Letters.standard
    var effect = Effect.theme
    var showsNames = true

    init() {}

    /// A value that cannot be read gets its standard value.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), usual = UILook()
        func number(_ key: CodingKeys, _ range: ClosedRange<Double>, _ other: Double) -> Double {
            (try? c.decode(Double.self, forKey: key)).map { min(max($0, range.lowerBound), range.upperBound) } ?? other
        }
        if let text = try? c.decode(String.self, forKey: .accent), [Self.theme, Self.wallpaper].contains(text) || NSColor(hex: text) != nil { accent = text }
        if let text = try? c.decode(String.self, forKey: .colour), NSColor(hex: text) != nil { colour = text }
        background = (try? c.decode(Background.self, forKey: .background)) ?? .theme
        corners = number(.corners, Self.cornerRange, usual.corners)
        panels = number(.panels, 0...1, usual.panels)
        pictures = number(.pictures, Self.pictureRange, usual.pictures)
        letters = (try? c.decode(Letters.self, forKey: .letters)) ?? .standard
        effect = (try? c.decode(Effect.self, forKey: .effect)) ?? .theme
        showsNames = (try? c.decode(Bool.self, forKey: .showsNames)) ?? true
    }

    /// Another theme shows its own colours; shapes and letters stay yours.
    mutating func followTheme() {
        accent = Self.theme
        background = .theme
        effect = .theme
    }

    /// Something new that goes together: one theme, or one colour with its own background.
    static func surprise(_ old: UILook) -> (theme: UITheme, look: UILook) {
        var look = old
        repeat {
            look.accent = ([theme, theme, wallpaper] + colours).randomElement()!
            look.colour = colours.randomElement()!
            look.background = [.theme, .theme, .colour, .wallpaper].randomElement()!
            look.corners = [2, 8, 14, 18, 24].randomElement()!
            look.panels = [0.3, 0.5, 0.5, 0.7].randomElement()!
            look.letters = [.standard, .standard, .rounded, .serif].randomElement()!
            look.effect = [.theme, .theme, .none, .snow, .stars, .mist].randomElement()!
        } while look == old
        return (UITheme.allCases.randomElement()!, look)
    }
}

/// The look as the controls use it now. Set by the window, on the main thread.
enum Look {
    static var accent = NSColor.controlAccentColor
    static var ui = UILook()
    /// The colour of a sheet or a help balloon on top of the window.
    static var ground = NSColor.windowBackgroundColor

    /// Text on top of the accent colour.
    static var onAccent: NSColor { accent.brightnessForEye > 0.185 ? NSColor(white: 0.08, alpha: 1) : .white }

    /// The accent colour for words on the chosen one of a few.
    static func accentInk(_ view: NSView) -> NSColor {
        view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? inkOnDark : inkOnLight
    }
    private static var inkOnDark = NSColor.white, inkOnLight = NSColor.black

    /// Works out the accent colour for words: only as much lighter or darker as it takes to read them.
    static func setInk(for style: UIThemeStyle) {
        func readable(on spots: [NSColor], towards end: NSColor) -> NSColor {
            for step in 0..<10 {
                let colour = accent.blended(withFraction: CGFloat(step) / 10, of: end) ?? end
                if spots.allSatisfy({ colour.contrast(with: $0) >= 4.6 }) { return colour }
            }
            return end
        }
        inkOnLight = readable(on: [.white], towards: .black)
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            inkOnDark = readable(on: style.grounds.map { NSColor.chosen.over(.ink(0.085).over((style.boxFill ?? .clear).over($0))) }, towards: .white)
        }
    }

    /// Headings and buttons are round and heavy, unless you chose other letters.
    static func heading(_ size: CGFloat, _ weight: NSFont.Weight = .heavy) -> NSFont {
        let font = NSFont.systemFont(ofSize: size, weight: weight), design = ui.letters == .standard ? .rounded : ui.letters.design
        return font.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: size) } ?? font
    }

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        guard ui.letters != .standard, let own = font.fontDescriptor.withDesign(ui.letters.design) else { return font }
        return NSFont(descriptor: own, size: size) ?? font
    }

    /// The corner of a panel, or something smaller in the same style.
    static func corner(_ part: CGFloat = 1) -> CGFloat { ui.corners * part }
}

extension NSColor {
    convenience init?(hex: String) {
        guard hex.count == 7, hex.hasPrefix("#"), let value = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(srgbRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
    }

    var hex: String {
        let c = usingColorSpace(.sRGB) ?? .black
        func part(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", part(c.redComponent), part(c.greenComponent), part(c.blueComponent))
    }

    /// Relative luminance, 0 to 1.
    var brightnessForEye: CGFloat {
        guard let c = usingColorSpace(.sRGB) else { return 0.5 }
        func linear(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
    }

    /// How well these two can be told apart; 4.5 is enough for words.
    func contrast(with other: NSColor) -> CGFloat {
        let a = brightnessForEye, b = other.brightnessForEye
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// What you see when this colour, partly see-through, lies on top of another.
    func over(_ under: NSColor) -> NSColor {
        guard let a = usingColorSpace(.sRGB), let b = under.usingColorSpace(.sRGB) else { return under }
        func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x * a.alphaComponent + y * (1 - a.alphaComponent) }
        return NSColor(srgbRed: mix(a.redComponent, b.redComponent), green: mix(a.greenComponent, b.greenComponent), blue: mix(a.blueComponent, b.blueComponent), alpha: 1)
    }

    /// The same colour, just light or dark enough to stand out from the window.
    func visible(onDark dark: Bool) -> NSColor {
        var color = usingColorSpace(.sRGB) ?? self
        for _ in 0..<20 where dark ? color.brightnessForEye < 0.16 : color.brightnessForEye > 0.42 {
            color = color.blended(withFraction: 0.08, of: dark ? .white : .black) ?? color
        }
        return color
    }

    /// A calm window background in this colour that text stays readable on.
    func backdrop(dark: Bool) -> [NSColor] {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        (usingColorSpace(.sRGB) ?? .gray).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        func tone(_ shift: CGFloat, _ part: CGFloat) -> NSColor {
            let hue = (h + shift + 1).truncatingRemainder(dividingBy: 1)
            return dark ? NSColor(hue: hue, saturation: min(s, 0.72), brightness: (0.12 + 0.14 * b) * part, alpha: 1)
                        : NSColor(hue: hue, saturation: min(s, 0.9) * 0.24, brightness: 1 - 0.04 * part, alpha: 1)
        }
        return [tone(0, 1.25), tone(0.03, 1), tone(0.08, 0.7)]
    }
}

/// What the window takes from the wallpaper: a soft picture and a colour.
struct WallpaperMood {
    let choice: String
    let picture: CGImage
    let colour: NSColor?

    init?(choice: String, image: CGImage) {
        let size = CGSize(width: 96, height: 60)
        func context(_ size: CGSize) -> CGContext? {
            CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: Int(size.width) * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        guard let small = context(size) else { return nil }
        small.interpolationQuality = .high
        small.draw(image, in: CGRect(origin: .zero, size: size))
        guard let tiny = small.makeImage() else { return nil }
        let input = CIImage(cgImage: tiny)
        let soft = input.clampedToExtent().applyingGaussianBlur(sigma: 5)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.5]).cropped(to: input.extent)
        self.choice = choice
        picture = CIContext().createCGImage(soft, from: input.extent) ?? tiny
        colour = Self.strongest(small, Int(size.width * size.height))
    }

    /// The colour that stands out most, or nil for a grey picture.
    private static func strongest(_ context: CGContext, _ count: Int) -> NSColor? {
        guard let data = context.data?.bindMemory(to: UInt8.self, capacity: count * 4) else { return nil }
        var groups = [(weight: CGFloat, r: CGFloat, g: CGFloat, b: CGFloat)](repeating: (0, 0, 0, 0), count: 12)
        for index in 0..<count {
            let r = CGFloat(data[index * 4]) / 255, g = CGFloat(data[index * 4 + 1]) / 255, b = CGFloat(data[index * 4 + 2]) / 255
            let high = max(r, g, b), low = min(r, g, b), spread = high - low
            guard spread > 0.12 else { continue }
            var hue = high == r ? (g - b) / spread : high == g ? 2 + (b - r) / spread : 4 + (r - g) / spread
            if hue < 0 { hue += 6 }
            let weight = spread * spread, group = min(11, Int(hue * 2))
            groups[group].weight += weight
            groups[group].r += r * weight
            groups[group].g += g * weight
            groups[group].b += b * weight
        }
        guard let best = groups.max(by: { $0.weight < $1.weight }), best.weight > CGFloat(count) * 0.0015 else { return nil }
        let mean = NSColor(srgbRed: best.r / best.weight, green: best.g / best.weight, blue: best.b / best.weight, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        mean.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return NSColor(hue: h, saturation: min(max(s, 0.55), 0.82), brightness: max(b, 0.88), alpha: 1)
    }
}
