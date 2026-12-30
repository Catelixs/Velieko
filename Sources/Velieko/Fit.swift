import AppKit
import AVFoundation

/// Which part of a wallpaper is in view: zoomed in, and moved to the part you want to see. A wallpaper
/// always fills the whole screen, so nothing can be moved further than its own edge.
struct WallpaperFit: Codable, Equatable {
    static let zooms = 1.0...3.0
    var zoom = 1.0
    /// What you see of the part that does not fit: 0 is all the way to the left or bottom, 1 to the right or top.
    var x = 0.5, y = 0.5

    init(zoom: Double = 1, x: Double = 0.5, y: Double = 0.5) {
        func inside(_ value: Double, _ range: ClosedRange<Double>, _ standard: Double) -> Double { value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : standard }
        self.zoom = inside(zoom, Self.zooms, 1)
        self.x = inside(x, 0...1, 0.5)
        self.y = inside(y, 0...1, 0.5)
    }

    init(from decoder: Decoder) throws {
        // Never fails, so one broken entry does not take the others with it.
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        func value(_ key: CodingKeys, _ standard: Double) -> Double { (try? c?.decode(Double.self, forKey: key)) ?? standard }
        self.init(zoom: value(.zoom, 1), x: value(.x, 0.5), y: value(.y, 0.5))
    }

    /// As it always was: the middle, filling the screen.
    var isStandard: Bool { self == WallpaperFit() }
    /// Part of the name of pictures and movies; empty for the standard one, so those that exist stay good.
    var key: String { isStandard ? "" : String(format: "|fit=%.3f,%.4f,%.4f", zoom, x, y) }

    /// The part of the picture that is seen on a screen, as parts of the whole (0...1) counted from the bottom left.
    /// Both shapes are width divided by height.
    func seen(of picture: CGFloat, on screen: CGFloat) -> CGRect {
        guard picture > 0, screen > 0, picture.isFinite, screen.isFinite else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let width = min(1, screen / picture) / zoom, height = min(1, picture / screen) / zoom
        return CGRect(x: (1 - width) * x, y: (1 - height) * y, width: width, height: height)
    }

    /// Where the whole picture is, when this part of it fills `screen`.
    func frame(of picture: CGFloat, in screen: CGRect) -> CGRect {
        guard screen.width > 0, screen.height > 0 else { return screen }
        let part = seen(of: picture, on: screen.width / screen.height)
        let size = CGSize(width: screen.width / part.width, height: screen.height / part.height)
        return CGRect(x: screen.minX - part.minX * size.width, y: screen.minY - part.minY * size.height, width: size.width, height: size.height)
    }

    /// Dragged this far over a screen. Where the picture just fits there is nothing to move.
    func moved(by distance: CGSize, picture: CGFloat, on screen: CGSize) -> WallpaperFit {
        let whole = frame(of: picture, in: CGRect(origin: .zero, size: screen)).size
        let left = whole.width - screen.width, over = whole.height - screen.height
        return WallpaperFit(zoom: zoom, x: left > 1 ? x - distance.width / left : x, y: over > 1 ? y - distance.height / over : y)
    }

    /// The part in view of a still picture, for the lock screen.
    func cut(_ image: CGImage, for screen: CGFloat) -> CGImage {
        guard !isStandard, image.width > 0, image.height > 0 else { return image }
        let size = CGSize(width: image.width, height: image.height), part = seen(of: size.width / size.height, on: screen)
        // A picture counts its rows from the top.
        let rect = CGRect(x: part.minX * size.width, y: (1 - part.maxY) * size.height, width: part.width * size.width, height: part.height * size.height)
        return image.cropping(to: rect.integral) ?? image
    }

    /// Width divided by height of the screen that the lock screen and screen saver are made for.
    static var systemShape: CGFloat {
        guard let size = WallpaperScreen.all.first?.frame.size, size.width > 0, size.height > 0 else { return 16.0 / 10 }
        return size.width / size.height
    }

    /// The size to draw in for the system: the shape of the screen when a part was chosen, otherwise as before.
    func systemSize(_ standard: CGSize) -> CGSize {
        guard !isStandard else { return standard }
        let shape = Self.systemShape, longest = max(standard.width, standard.height)
        func even(_ value: CGFloat) -> CGFloat { max(2, (value / 2).rounded() * 2) }
        return shape >= 1 ? CGSize(width: longest, height: even(longest / shape)) : CGSize(width: even(longest * shape), height: longest)
    }
}

/// A wallpaper that can be zoomed and moved while it is shown.
protocol FittingWallpaper: NSView {
    var fit: WallpaperFit { get set }
    /// Width divided by height of the whole picture; nil while that is not known, or when it is drawn to fit any screen.
    var pictureShape: CGFloat? { get }
}

extension WallpaperSettings {
    private static func fitKey(_ place: Place, _ choice: String) -> String {
        switch place {
        case .screen(let key): return "\(key)|\(choice)"
        case .lock: return "lock|\(choice)"
        case .saver: return "saver|\(choice)"
        }
    }

    func fit(_ choice: String?, at place: Place) -> WallpaperFit { choice.flatMap { fits[Self.fitKey(place, $0)] } ?? WallpaperFit() }

    mutating func setFit(_ fit: WallpaperFit, _ choice: String, at place: Place) { fits[Self.fitKey(place, choice)] = fit.isStandard ? nil : fit }

    mutating func forgetFits(of choice: String) { fits = fits.filter { !$0.key.hasSuffix("|" + choice) } }

    /// The content of a place, with the part of it that was chosen there.
    func fitted(_ content: Content, _ choice: String?, at place: Place) -> Content {
        var content = content
        content.fit = fit(choice, at: place)
        return content
    }
}

/// On the preview: zoom in, and back to the middle. Moving is done by dragging the wallpaper itself.
final class FitBar: NSView {
    var onZoom: ((Double) -> Void)?
    var onReset: (() -> Void)?
    private let slider = NSSlider(value: 1, minValue: WallpaperFit.zooms.lowerBound, maxValue: WallpaperFit.zooms.upperBound, target: nil, action: nil)
    private let reset = NSButton()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.5).cgColor
        layer?.cornerRadius = 15
        appearance = NSAppearance(named: .darkAqua) // it lies on a dark pill, also in a light window
        let symbol = NSImageView(image: NSImage(systemSymbolName: "plus.magnifyingglass", accessibilityDescription: nil) ?? NSImage())
        symbol.contentTintColor = .white
        slider.controlSize = .small
        slider.toolTip = L("Zoom in. Drag the wallpaper to move it.")
        slider.setAccessibilityLabel(L("Zoom"))
        slider.onUse("fitZoom") { [weak self] in self?.onZoom?($0.doubleValue) }
        reset.isBordered = false
        reset.image = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: nil)
        reset.imagePosition = .imageOnly
        reset.contentTintColor = .white
        reset.toolTip = L("Back to the middle")
        reset.setAccessibilityLabel(L("Back to the middle"))
        reset.onUse("fitReset") { [weak self] _ in self?.onReset?() }
        let row = Form.row([symbol, slider, reset])
        row.spacing = 7
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 30), slider.widthAnchor.constraint(equalToConstant: 96),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10), row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var mouseDownCanMoveWindow: Bool { false }

    func show(_ fit: WallpaperFit) {
        if abs(slider.doubleValue - fit.zoom) > 0.001 { slider.doubleValue = fit.zoom }
        slider.trackFillColor = Look.accent
        reset.isHidden = fit.isStandard
    }
}
