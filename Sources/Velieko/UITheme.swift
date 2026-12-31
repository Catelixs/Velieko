import AppKit
import QuartzCore

/// Visual style of a `UITheme` for the settings windows.
struct UIThemeStyle {
    /// Appearance the window should use; `nil` follows the saved `UIAppearance`.
    let preferredAppearance: NSAppearance?
    /// Solid fallback behind the scroll/document view (also tints the titlebar).
    var windowBackground: NSColor
    /// Optional background gradient drawn behind the window content.
    var backgroundGradient: [NSColor]?
    /// Optional custom fill/border for section boxes.
    var boxFill: NSColor?
    var boxBorder: NSColor?
    /// Colours for theme selection swatches.
    let swatch: [NSColor]
    /// True for the Blur theme: the window is non-opaque and shows a real
    /// behind-window blur (`NSVisualEffectView`) through a transparent document view.
    var isTranslucent: Bool
    /// Semi-transparent tint drawn over the blur (or over the simulated
    /// backdrop in snapshots) so text keeps enough contrast.
    let documentTint: NSColor?
    /// True for Frost & Snow: a deterministic snowfall overlay is shown in the UI.
    let showsSnow: Bool
    /// True for Space: twinkling stars and nebulae behind the controls.
    var showsStars = false
    /// Colour of the buttons.
    var accent = NSColor.controlAccentColor
    /// Soft picture of the wallpaper behind the window.
    var picture: CGImage?
    var isDark = false
    var sidebarFill = NSColor.clear, sidebarFades = false

    private static func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
        NSColor(calibratedRed: r, green: g, blue: b, alpha: a)
    }

    /// What can lie behind the controls. See-through: what is behind the window cannot be known, so the colour of the theme.
    var grounds: [NSColor] { isTranslucent ? [windowBackground] : backgroundGradient ?? [windowBackground] }

    /// Every theme has a light and a dark version, so Systeem/Licht/Donker works for all of them.
    static func style(for theme: UITheme, appearance: UIAppearance) -> UIThemeStyle {
        let dark: Bool
        switch appearance {
        case .light: dark = false
        case .dark: dark = true
        case .system: dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
        var style = plain(theme, dark: dark)
        style.isDark = dark
        switch theme {
        case .standard: style.accent = FamilyColour.fixed(FamilyColour.blue, dark: dark)
        case .blur: style.accent = dark ? c(0.62, 0.80, 1.00) : c(0.16, 0.42, 0.80)
        case .frost: style.accent = dark ? c(0.52, 0.83, 1.00) : c(0.05, 0.40, 0.75)
        case .space: style.accent = dark ? c(0.82, 0.47, 0.96) : c(0.45, 0.22, 0.72)
        case .aurora: style.accent = dark ? c(0.24, 0.88, 0.64) : c(0.00, 0.46, 0.36)
        case .sunset: style.accent = dark ? c(1.00, 0.62, 0.38) : c(0.78, 0.22, 0.34)
        case .midnight: style.accent = dark ? c(0.70, 0.72, 0.82) : c(0.30, 0.32, 0.42)
        case .blue: style.accent = dark ? c(0.40, 0.68, 1.00) : c(0.08, 0.36, 0.78)
        case .green: style.accent = dark ? c(0.42, 0.85, 0.58) : c(0.08, 0.44, 0.26)
        }
        return style
    }

    /// The theme with your own changes on top.
    static func style(for settings: WallpaperSettings, mood: WallpaperMood?) -> UIThemeStyle {
        let look = settings.uiLook
        var style = style(for: settings.uiTheme, appearance: settings.uiAppearance)
        let dark = style.isDark
        if look.background == .colour || (look.background == .wallpaper && mood != nil) {
            let colours = look.background == .colour ? (NSColor(hex: look.colour) ?? .gray).backdrop(dark: dark)
                                                    : [dark ? c(0.08, 0.08, 0.10) : c(0.93, 0.93, 0.95)]
            style.isTranslucent = false
            style.windowBackground = colours[0]
            style.backgroundGradient = colours
            style.boxFill = dark ? c(1, 1, 1, 0.08) : c(1, 1, 1, 0.62)
            style.boxBorder = c(1, 1, 1, dark ? 0.12 : 0.75)
            if look.background == .wallpaper {
                style.picture = mood?.picture
                style.boxFill = dark ? c(0.05, 0.05, 0.07, 0.42) : c(1, 1, 1, 0.55)
            }
        }
        if let fill = style.boxFill {
            // White on a dark window may only become a little lighter, or the text disappears.
            let usual = fill.alphaComponent, most: CGFloat = dark && fill.brightnessForEye > 0.5 ? 0.2 : 1, part = CGFloat(look.panels) * 2
            style.boxFill = fill.withAlphaComponent(part <= 1 ? usual * part : usual + (most - usual) * (part - 1))
        }
        switch look.accent {
        case UILook.theme: break
        case UILook.wallpaper: if let colour = mood?.colour { style.accent = colour.visible(onDark: dark) }
        default: if let colour = NSColor(hex: look.accent) { style.accent = colour.visible(onDark: dark) }
        }
        // Between light and dark neither white nor black letters stand out: a touch darker, and white does.
        while style.accent.brightnessForEye > 0.18, style.accent.brightnessForEye < 0.22,
              let darker = style.accent.usingColorSpace(.sRGB)?.blended(withFraction: 0.03, of: .black) { style.accent = darker }
        if settings.uiTheme == .standard, look.background == .theme {
            style.sidebarFill = FamilyColour.pair(light: FamilyColour.apps["velieko"]!, dark: FamilyColour.apps["velieko"]!).withAlphaComponent(dark ? 0.10 : 0.07)
        } else if let fill = style.boxFill {
            style.sidebarFill = fill.withAlphaComponent(fill.alphaComponent * 0.6)
            style.sidebarFades = true
        }
        return style
    }

    private static func plain(_ theme: UITheme, dark: Bool) -> UIThemeStyle {

        func make(_ gradient: [NSColor], box: NSColor, border: NSColor, swatch: [NSColor],
                  snow: Bool = false, stars: Bool = false) -> UIThemeStyle {
            UIThemeStyle(
                preferredAppearance: NSAppearance(named: dark ? .darkAqua : .aqua),
                windowBackground: gradient[0], backgroundGradient: gradient, boxFill: box, boxBorder: border,
                swatch: swatch, isTranslucent: false, documentTint: nil,
                showsSnow: snow, showsStars: stars
            )
        }

        /// One calm colour.
        func flat(_ color: NSColor, swatch: NSColor) -> UIThemeStyle {
            make([color, color], box: c(1, 1, 1, dark ? 0.07 : 0.62), border: c(1, 1, 1, dark ? 0.12 : 0.8), swatch: [swatch, swatch])
        }

        switch theme {
        case .standard:
            return UIThemeStyle(
                preferredAppearance: nil, windowBackground: dark ? c(0.082, 0.090, 0.129) : c(0.953, 0.961, 0.976), backgroundGradient: nil,
                // Calm: soft areas without lines around them.
                boxFill: dark ? c(1, 1, 1, 0.07) : c(1, 1, 1, 0.92), boxBorder: .clear,
                swatch: [c(0.82, 0.82, 0.84), c(0.62, 0.62, 0.66), c(0.42, 0.42, 0.46)],
                isTranslucent: false, documentTint: nil, showsSnow: false
            )
        case .blur:
            return UIThemeStyle(
                preferredAppearance: NSAppearance(named: dark ? .darkAqua : .aqua),
                windowBackground: dark ? c(0.08, 0.10, 0.16) : c(0.92, 0.94, 0.98),
                backgroundGradient: nil,
                boxFill: dark ? c(0.04, 0.05, 0.10, 0.42) : c(1, 1, 1, 0.52),
                boxBorder: c(1, 1, 1, dark ? 0.24 : 0.65),
                swatch: [c(0.54, 0.68, 0.86), c(0.24, 0.36, 0.54), c(0.86, 0.93, 1.0)],
                isTranslucent: true,
                documentTint: dark ? c(0.05, 0.07, 0.13, 0.30) : c(1, 1, 1, 0.34),
                showsSnow: false
            )
        case .frost:
            return make(
                dark ? [c(0.05, 0.13, 0.26), c(0.08, 0.20, 0.36), c(0.10, 0.24, 0.40)]
                     : [c(0.68, 0.87, 1.00), c(0.52, 0.78, 0.97), c(0.74, 0.90, 1.00)],
                box: dark ? c(0.07, 0.17, 0.31, 0.72) : c(1, 1, 1, 0.72),
                border: c(0.50, 0.76, 0.96, dark ? 0.45 : 0.95),
                swatch: [c(0.60, 0.83, 0.99), c(0.78, 0.92, 1.00), c(0.97, 0.995, 1.00)], snow: true
            )
        case .space:
            return make(
                dark ? [c(0.02, 0.02, 0.08), c(0.05, 0.03, 0.16), c(0.09, 0.04, 0.22)]
                     : [c(0.79, 0.74, 0.96), c(0.85, 0.77, 0.96), c(0.94, 0.82, 0.94)],
                box: dark ? c(0.09, 0.07, 0.24, 0.50) : c(1, 1, 1, 0.62),
                border: dark ? c(0.55, 0.45, 0.95, 0.45) : c(1, 1, 1, 0.75),
                swatch: [c(0.08, 0.06, 0.24), c(0.34, 0.14, 0.60), c(0.82, 0.36, 0.80)], stars: true
            )
        case .aurora:
            return make(
                dark ? [c(0.02, 0.07, 0.15), c(0.03, 0.26, 0.28), c(0.20, 0.12, 0.36)]
                     : [c(0.66, 0.90, 0.86), c(0.72, 0.86, 0.94), c(0.84, 0.78, 0.95)],
                box: dark ? c(0.02, 0.10, 0.18, 0.58) : c(1, 1, 1, 0.62),
                border: dark ? c(0.36, 0.95, 0.74, 0.36) : c(1, 1, 1, 0.8),
                swatch: [c(0.04, 0.20, 0.32), c(0.16, 0.80, 0.60), c(0.50, 0.32, 0.82)], stars: dark
            )
        case .sunset:
            return make(
                dark ? [c(0.13, 0.06, 0.20), c(0.34, 0.11, 0.26), c(0.40, 0.16, 0.15)]
                     : [c(0.99, 0.82, 0.70), c(0.98, 0.72, 0.70), c(0.86, 0.70, 0.88)],
                box: dark ? c(0.13, 0.05, 0.13, 0.58) : c(1, 1, 1, 0.64),
                border: dark ? c(1, 0.66, 0.50, 0.34) : c(1, 1, 1, 0.8),
                swatch: [c(0.42, 0.20, 0.52), c(0.93, 0.38, 0.42), c(1, 0.72, 0.38)]
            )
        case .midnight:
            return flat(dark ? c(0.03, 0.03, 0.05) : c(0.90, 0.91, 0.94), swatch: c(0.06, 0.06, 0.10))
        case .blue:
            return flat(dark ? c(0.05, 0.13, 0.25) : c(0.74, 0.85, 0.97), swatch: c(0.16, 0.44, 0.82))
        case .green:
            return flat(dark ? c(0.05, 0.17, 0.12) : c(0.76, 0.90, 0.80), swatch: c(0.18, 0.58, 0.36))
        }
    }

    /// Styles a section box (or resets it to the system look for `.standard`).
    func apply(to box: NSBox) {
        box.cornerRadius = Look.corner()
        if let fill = boxFill {
            box.fillColor = fill
            box.borderWidth = 1
            box.borderColor = boxBorder ?? .separatorColor
        } else {
            box.fillColor = .controlBackgroundColor
            box.borderWidth = 0
        }
    }

    /// Resolved appearance for a window, combining theme and saved appearance.
    func resolvedAppearance(_ saved: UIAppearance) -> NSAppearance? {
        preferredAppearance ?? saved.nsAppearance
    }

    /// Short appearance name for diagnostics.
    var appearanceName: String {
        if let preferred = preferredAppearance {
            return preferred.name == .darkAqua ? "dark" : "light"
        }
        return "saved"
    }

    /// Solid average colour used behind the content while scrolling.
    var gradientAverage: NSColor {
        guard let gradient = backgroundGradient, !gradient.isEmpty else { return windowBackground }
        let count = CGFloat(gradient.count)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        for color in gradient {
            let converted = color.usingColorSpace(.sRGB) ?? color
            r += converted.redComponent
            g += converted.greenComponent
            b += converted.blueComponent
            a += converted.alphaComponent
        }
        return NSColor(calibratedRed: r / count, green: g / count, blue: b / count, alpha: 1)
    }

    /// Applies the window-level part of the theme: appearance, opacity, the
    /// behind-window blur view (Blur) and the document view's background.
    func applyWindow(to window: NSWindow, appearance saved: UIAppearance, background documentView: ThemedDocumentView) {
        window.appearance = resolvedAppearance(saved)
        window.isOpaque = !isTranslucent
        // The tint lives on the window so the titlebar matches the content.
        window.backgroundColor = isTranslucent ? (documentTint ?? .clear) : gradientAverage
        window.setBlurBackdrop(enabled: isTranslucent)
        documentView.isTransparent = isTranslucent
        documentView.tintColor = nil
        documentView.gradientColors = backgroundGradient ?? [windowBackground]
        documentView.picture = picture
        documentView.pictureTint = isDark ? NSColor(white: 0.03, alpha: 0.45) : NSColor(white: 1, alpha: 0.76)
        documentView.needsDisplay = true
    }

}

private let blurBackdropID = NSUserInterfaceItemIdentifier("Velieko.BlurBackdrop")

/// Window-server blur with an adjustable radius. `NSVisualEffectView` adds an
/// almost opaque tint of its own, so you can barely see through it; this only
/// blurs. The function is undocumented, so it is looked up at runtime and the
/// Blur theme falls back to `NSVisualEffectView` when it is unavailable.
private enum WindowServerBlur {
    private typealias ConnectionFn = @convention(c) () -> Int32
    private typealias BlurFn = @convention(c) (Int32, Int32, Int32) -> Int32

    private static func symbol(_ name: String) -> UnsafeMutableRawPointer? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) // RTLD_DEFAULT
    }
    private static let connection = symbol("CGSMainConnectionID")
        .map { unsafeBitCast($0, to: ConnectionFn.self) }
    private static let setRadius = symbol("CGSSetWindowBackgroundBlurRadius")
        .map { unsafeBitCast($0, to: BlurFn.self) }

    /// Returns false when the blur could not be applied.
    static func apply(radius: Int32, to window: NSWindow) -> Bool {
        guard let connection, let setRadius, window.windowNumber > 0 else { return false }
        return setRadius(connection(), Int32(window.windowNumber), radius) == 0
    }
}

extension NSWindow {
    /// Low enough to recognise shapes and colours behind the window, high
    /// enough to keep the controls readable.
    private static let themeBlurRadius: Int32 = 20

    private var fallbackBlurView: NSView? {
        contentView?.subviews.first { $0.identifier == blurBackdropID }
    }

    /// Blurs whatever is behind the window, or removes that blur again.
    func setBlurBackdrop(enabled: Bool) {
        let applied = WindowServerBlur.apply(radius: enabled ? Self.themeBlurRadius : 0, to: self)
        if !enabled || applied {
            fallbackBlurView?.removeFromSuperview()
            return
        }
        guard fallbackBlurView == nil, let content = contentView else { return }
        let effect = NSVisualEffectView(frame: content.bounds)
        effect.identifier = blurBackdropID
        effect.material = .fullScreenUI
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.autoresizingMask = [.width, .height]
        content.addSubview(effect, positioned: .below, relativeTo: content.subviews.first)
    }
}

/// Document view that paints a themed vertical gradient behind its content,
/// or stays transparent for the Blur theme.
final class ThemedDocumentView: FlippedView {
    var gradientColors: [NSColor]? {
        didSet { needsDisplay = true }
    }

    /// Leaves the view transparent so a blur view behind it shows through.
    var isTransparent = false {
        didSet { needsDisplay = true }
    }

    var picture: CGImage? {
        didSet { needsDisplay = true }
    }
    var pictureTint: NSColor?

    /// Semi-transparent tint drawn over the blur / backdrop.
    var tintColor: NSColor? {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        if isTransparent {
            if let tint = tintColor {
                tint.setFill()
                bounds.fill()
            }
            return
        }
        if let picture {
            // Fills the window, whatever its shape.
            let size = NSSize(width: picture.width, height: picture.height), scale = max(bounds.width / size.width, bounds.height / size.height)
            let area = NSRect(x: bounds.midX - size.width * scale / 2, y: bounds.midY - size.height * scale / 2, width: size.width * scale, height: size.height * scale)
            NSGraphicsContext.current?.imageInterpolation = .high
            NSImage(cgImage: picture, size: size).draw(in: area, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
            pictureTint?.setFill()
            bounds.fill(using: .sourceOver)
        } else if let colors = gradientColors, colors.count >= 2, let gradient = NSGradient(colors: colors) {
            gradient.draw(in: bounds, angle: 90) // flipped: the first colour is on top
        } else {
            (gradientColors?.first ?? .windowBackgroundColor).setFill()
            bounds.fill()
        }
    }
}

/// A theme as a small window, in the light or dark version you use.
final class UIThemeCardView: NSView {
    let theme: UITheme
    var onClick: (() -> Void)?
    var isSelected = false { didSet { refreshAppearance() } }
    private let name: NSTextField
    private static let nameHeight: CGFloat = 20

    init(theme: UITheme) {
        self.theme = theme
        name = Form.text(theme.label, size: 12)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = theme.blurb
        name.alignment = .center
        addSubview(name)
        heightAnchor.constraint(equalToConstant: 108).isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(theme.label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        name.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 16)
    }

    // The window can be dragged by its background; without these two, a click on
    // the card started a drag instead of selecting it.
    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    func refreshAppearance() {
        name.font = Look.font(12, isSelected ? .semibold : .regular)
        setAccessibilityValue(isSelected ? 1 : 0)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let style = UIThemeStyle.style(for: theme, appearance: VideoStore.shared.settings.uiAppearance)
        let window = NSRect(x: 0, y: Self.nameHeight, width: bounds.width, height: bounds.height - Self.nameHeight).insetBy(dx: 1.5, dy: 1.5)
        let shape = NSBezierPath(roundedRect: window, xRadius: Look.corner(0.75), yRadius: Look.corner(0.75))
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        let colours = style.isTranslucent ? style.swatch : style.backgroundGradient ?? [style.windowBackground]
        NSGradient(colors: colours.count > 1 ? colours : [colours[0], colours[0]])?.draw(in: window, angle: style.isTranslucent ? 45 : -90)
        if style.showsStars || style.showsSnow {
            NSColor.white.withAlphaComponent(0.85).setFill()
            for index in 0..<16 {
                let x = CGFloat((index * 61) % 100) / 100, y = CGFloat((index * 37 + 11) % 100) / 100, size = (style.showsSnow ? 2 : 1) + CGFloat(index % 3) * 0.5
                NSBezierPath(ovalIn: NSRect(x: window.minX + x * window.width, y: window.minY + y * window.height, width: size, height: size)).fill()
            }
        }
        let ink: NSColor = style.isDark ? .white : .black
        func block(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ colour: NSColor) {
            colour.setFill()
            NSBezierPath(roundedRect: NSRect(x: window.minX + x, y: window.minY + y, width: width, height: height), xRadius: 3, yRadius: 3).fill()
        }
        let inside = window.width - 18, wide = floor(inside * 0.66), top = window.height - 39
        block(9, 29, wide, top, ink.withAlphaComponent(0.20))
        block(9 + wide + 5, 29, inside - wide - 5, top, ink.withAlphaComponent(0.11))
        let small = (inside - 15) / 4
        for index in 0..<4 { block(9 + CGFloat(index) * (small + 5), 9, small, 15, index == 0 ? style.accent : ink.withAlphaComponent(0.15)) }
        NSGraphicsContext.restoreGraphicsState()
        shape.lineWidth = isSelected ? 3 : 1
        (isSelected ? Look.accent : NSColor.labelColor.withAlphaComponent(0.15)).setStroke()
        shape.stroke()
    }
}
