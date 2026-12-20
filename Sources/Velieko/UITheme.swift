import AppKit
import QuartzCore

/// Visual style of a `UITheme` for the settings windows.
struct UIThemeStyle {
    /// Appearance the window should use; `nil` follows the saved `UIAppearance`.
    let preferredAppearance: NSAppearance?
    /// Solid fallback behind the scroll/document view (also tints the titlebar).
    let windowBackground: NSColor
    /// Optional background gradient drawn behind the window content.
    let backgroundGradient: [NSColor]?
    /// Optional custom fill/border for section boxes.
    let boxFill: NSColor?
    let boxBorder: NSColor?
    /// Colours for theme selection swatches.
    let swatch: [NSColor]
    /// True for the Blur theme: the window is non-opaque and shows a real
    /// behind-window blur (`NSVisualEffectView`) through a transparent document view.
    let isTranslucent: Bool
    /// Semi-transparent tint drawn over the blur (or over the simulated
    /// backdrop in snapshots) so text keeps enough contrast.
    let documentTint: NSColor?
    /// True for Frost & Snow: a deterministic snowfall overlay is shown in the UI.
    let showsSnow: Bool
    /// True for Space: twinkling stars and nebulae behind the controls.
    var showsStars = false

    private static func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
        NSColor(calibratedRed: r, green: g, blue: b, alpha: a)
    }

    /// Every theme has a light and a dark version, so Systeem/Licht/Donker
    /// works for all of them.
    static func style(for theme: UITheme, appearance: UIAppearance) -> UIThemeStyle {
        let dark: Bool
        switch appearance {
        case .light: dark = false
        case .dark: dark = true
        case .system: dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }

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
                preferredAppearance: nil, windowBackground: .windowBackgroundColor, backgroundGradient: nil,
                boxFill: nil, boxBorder: nil,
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
                dark ? [c(0.05, 0.13, 0.26), c(0.08, 0.20, 0.36), c(0.13, 0.29, 0.47)]
                     : [c(0.68, 0.87, 1.00), c(0.52, 0.78, 0.97), c(0.74, 0.90, 1.00)],
                box: dark ? c(0.07, 0.17, 0.31, 0.72) : c(1, 1, 1, 0.72),
                border: c(0.50, 0.76, 0.96, dark ? 0.45 : 0.95),
                swatch: [c(0.60, 0.83, 0.99), c(0.78, 0.92, 1.00), c(0.97, 0.995, 1.00)], snow: true
            )
        case .space:
            return make(
                dark ? [c(0.02, 0.02, 0.08), c(0.05, 0.03, 0.16), c(0.09, 0.04, 0.22)]
                     : [c(0.58, 0.50, 0.86), c(0.72, 0.60, 0.90), c(0.88, 0.72, 0.88)],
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
                dark ? [c(0.13, 0.06, 0.20), c(0.34, 0.11, 0.26), c(0.52, 0.22, 0.20)]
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
        documentView.gradientColors = backgroundGradient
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
        if let colors = gradientColors, colors.count >= 2, let gradient = NSGradient(colors: colors) {
            gradient.draw(in: bounds, angle: -90)
        } else {
            NSColor.windowBackgroundColor.setFill()
            bounds.fill()
        }
    }
}

/// Clickable theme card used in the UI settings window.
final class UIThemeCardView: NSView {
    let theme: UITheme
    var onClick: (() -> Void)?

    var isSelected: Bool = false {
        didSet { updateAppearance() }
    }

    private let swatch = NSView()
    private let gradient = CAGradientLayer()
    private let snow = SnowfallView()
    private let stars = StarfieldLayer()

    init(theme: UITheme) {
        self.theme = theme
        let style = UIThemeStyle.style(for: theme, appearance: .dark)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        heightAnchor.constraint(equalToConstant: 56).isActive = true

        swatch.translatesAutoresizingMaskIntoConstraints = false
        swatch.wantsLayer = true
        swatch.layer?.cornerRadius = 8
        swatch.layer?.masksToBounds = true
        gradient.colors = style.swatch.map { $0.cgColor }
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        swatch.layer?.addSublayer(gradient)
        addSubview(swatch)

        let name = NSTextField(labelWithString: theme.label)
        name.font = .systemFont(ofSize: 12, weight: .semibold)
        name.lineBreakMode = .byTruncatingTail

        let blurb = NSTextField(labelWithString: theme.blurb)
        blurb.font = .systemFont(ofSize: 10)
        blurb.textColor = .secondaryLabelColor
        blurb.lineBreakMode = .byTruncatingTail

        let text = NSStackView(views: [name, blurb])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        text.translatesAutoresizingMaskIntoConstraints = false
        addSubview(text)

        NSLayoutConstraint.activate([
            swatch.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            swatch.centerYAnchor.constraint(equalTo: centerYAnchor),
            swatch.widthAnchor.constraint(equalToConstant: 40),
            swatch.heightAnchor.constraint(equalToConstant: 40),
            text.leadingAnchor.constraint(equalTo: swatch.trailingAnchor, constant: 8),
            text.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            text.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        if style.showsStars { swatch.layer?.addSublayer(stars) }

        // Tiny static snow on the Frost & Snow swatch so the card itself hints at it.
        if style.showsSnow {
            snow.translatesAutoresizingMaskIntoConstraints = false
            swatch.addSubview(snow)
            NSLayoutConstraint.activate([
                snow.topAnchor.constraint(equalTo: swatch.topAnchor),
                snow.leadingAnchor.constraint(equalTo: swatch.leadingAnchor),
                snow.trailingAnchor.constraint(equalTo: swatch.trailingAnchor),
                snow.bottomAnchor.constraint(equalTo: swatch.bottomAnchor)
            ])
        }

        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = swatch.bounds
        if stars.superlayer != nil { stars.resize(to: swatch.bounds) }
        CATransaction.commit()
    }

    // The window can be dragged by its background; without these two, a click on
    // the card's text or picture started a drag instead of selecting the card.
    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    /// Re-resolves adaptive colours after a window theme/appearance change.
    func refreshAppearance() {
        updateAppearance()
    }

    private func updateAppearance() {
        var border = NSColor.separatorColor
        var fill = NSColor.windowBackgroundColor.withAlphaComponent(0.35)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            border = isSelected ? NSColor.controlAccentColor : NSColor.separatorColor
            fill = isSelected
                ? NSColor.controlAccentColor.withAlphaComponent(0.16)
                : NSColor.windowBackgroundColor.withAlphaComponent(0.35)
        }
        layer?.borderWidth = isSelected ? 2 : 1
        layer?.borderColor = border.cgColor
        layer?.backgroundColor = fill.cgColor
    }
}
