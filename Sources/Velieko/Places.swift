import AppKit

/// Somewhere a wallpaper can be shown. Every place shows one wallpaper, or
/// nothing from Velieko.
enum Place: Hashable {
    /// The `key` of a `WallpaperScreen`.
    case screen(String)
    case lock, saver

    static var all: [Place] { WallpaperScreen.all.map { .screen($0.key) } + [.lock, .saver] }

    var symbol: String {
        switch self {
        case .screen: return "display"
        case .lock: return "lock.fill"
        case .saver: return "moon.stars.fill"
        }
    }

    var label: String {
        switch self {
        case .screen(let key):
            let screens = WallpaperScreen.all
            return screens.count > 1 ? screens.first { $0.key == key }?.name ?? "" : L("Desktop")
        case .lock: return L("Lock screen")
        case .saver: return L("Screen saver")
        }
    }
}

extension WallpaperSettings {
    /// What a place shows now; `nil` is nothing.
    func choice(at place: Place) -> String? {
        let screens = WallpaperScreen.all
        func shown(on screen: WallpaperScreen?) -> String? {
            guard let screen, let own = choice(for: screen) else { return mainChoice }
            if own == Choice.off { return nil }
            return own == "animated" ? Choice.template(templateID) : content(of: own) == nil ? mainChoice : own
        }
        switch place {
        case .screen(let key): return onDesktop ? shown(on: screens.first { $0.key == key }) : nil
        case .lock: return onLock ? (content(of: lockWallpaper) == nil ? shown(on: screens.first) ?? mainChoice : lockWallpaper) : nil
        case .saver: return useAsScreenSaver ? (content(of: saverWallpaper) == nil ? shown(on: screens.first) ?? mainChoice : saverWallpaper) : nil
        }
    }

    /// What you see first: the main screen, or else the main wallpaper.
    var firstChoice: String { Place.all.first.flatMap(choice(at:)) ?? mainChoice }

    /// Where this wallpaper is shown now.
    func places(of wallpaper: String) -> Set<Place> { Set(Place.all.filter { choice(at: $0) == wallpaper }) }

    /// Shows a wallpaper in one place, or nothing (nil). Other places keep what
    /// they have. Screens that show the same as the first one follow it.
    mutating func set(_ wallpaper: String?, at place: Place) {
        if let wallpaper, content(of: wallpaper) == nil { return }
        switch place {
        case .lock:
            onLock = wallpaper != nil
            lockWallpaper = wallpaper
        case .saver:
            useAsScreenSaver = wallpaper != nil
            saverWallpaper = wallpaper
        case .screen(let key):
            pinSystemPlaces()
            let screens = WallpaperScreen.all
            let wanted = screens.map { $0.key == key ? wallpaper : choice(at: .screen($0.key)) }
            guard let first = wanted.first else { return }
            onDesktop = wanted.contains { $0 != nil }
            if let first { choose(first) }
            for (screen, choice) in zip(screens, wanted) {
                setChoice(!onDesktop || (first != nil && choice == first) ? nil : choice ?? Choice.off, for: screen)
            }
        }
    }

    /// The lock screen and screen saver each have one wallpaper of their own,
    /// so they don't change along when the desktop does. Until 1.0.1 they could
    /// follow it.
    mutating func pinSystemPlaces() {
        if onLock, content(of: lockWallpaper) == nil { lockWallpaper = choice(at: .lock) }
        if useAsScreenSaver, content(of: saverWallpaper) == nil { saverWallpaper = choice(at: .saver) }
    }

    /// Every place shows this wallpaper.
    func isEverywhere(_ wallpaper: String) -> Bool { Place.all.allSatisfy { choice(at: $0) == wallpaper } }

    /// The videos and photos that take turns on the desktop.
    var turns: [VideoItem] { playlist.filter { !skipped.contains($0.id) } }

    /// With "every screen": the other screens show the ones after the main
    /// wallpaper in the turns, so no two screens show the same while there are
    /// enough. A screen that is off or shows a template keeps it.
    mutating func spreadTurns(over screens: [WallpaperScreen] = WallpaperScreen.all) {
        guard rotationEveryScreen, rotationEnabled, mode == .video, onDesktop, screens.count > 1 else { return }
        let list = turns.filter(\.fileExists)
        guard let main = selectedVideo, let start = list.firstIndex(where: { $0.id == main.id }) else { return }
        for (index, screen) in screens.enumerated().dropFirst() {
            let own = choice(for: screen)
            if own == Choice.off { continue }
            if let own, !playlist.contains(where: { $0.id.uuidString == own }) { continue }
            // Fewer wallpapers than screens: the rest shows the main one.
            let next = index < list.count ? list[(start + index) % list.count].id.uuidString : nil
            setChoice(next, for: screen)
        }
    }
}

/// The name below the picture.
private final class PlaceButtonCell: NSButtonCell {
    override func titleRect(forBounds rect: NSRect) -> NSRect { NSRect(x: rect.minX + 4, y: rect.maxY - 18, width: rect.width - 8, height: 15) }
}

/// One place with a picture of what it shows. Click it to pick a wallpaper for
/// that place; the picture changes along with your choice.
final class PlaceButton: NSButton {
    private let picture = NSView()
    private let empty: NSTextField

    /// `isEmpty`: nothing from Velieko is shown there.
    init(_ place: Place, id: String, isOn: Bool, isEmpty: Bool, _ choose: @escaping () -> Void) {
        empty = Form.text(L("Off"), size: 11, secondary: true)
        super.init(frame: .zero)
        title = place.label
        toolTip = L("%@: click to see and change what is shown there.", place.label)
        alignment = .center
        imagePosition = .noImage
        font = Look.font(11, .medium)
        setButtonType(.pushOnPushOff)
        isBordered = false
        (cell as? NSButtonCell)?.showsStateBy = []
        (cell as? NSButtonCell)?.highlightsBy = []
        cell?.lineBreakMode = .byTruncatingTail
        wantsLayer = true
        picture.wantsLayer = true
        picture.layer?.masksToBounds = true
        picture.layer?.contentsGravity = .resizeAspectFill
        addSubview(picture)
        empty.alignment = .center
        empty.isHidden = !isEmpty
        addSubview(empty)
        state = isOn ? .on : .off
        setAccessibilityValue(isEmpty ? L("Off") : "")
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        heightAnchor.constraint(equalToConstant: 60).isActive = true
        onUse(id) { [weak self] control in
            (control as! NSButton).state = .on
            self?.refreshAppearance()
            choose()
        }
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setPicture(_ image: CGImage?) { picture.layer?.contents = image }
    var shownPicture: CGImage? { picture.layer?.contents.map { $0 as! CGImage } }

    override func layout() {
        super.layout()
        // A button's own coordinates start at the top.
        picture.frame = NSRect(x: 4, y: 4, width: bounds.width - 8, height: bounds.height - 25)
        empty.frame = NSRect(x: 4, y: picture.frame.midY - 8, width: bounds.width - 8, height: 16)
    }

    override class var cellClass: AnyClass? { get { PlaceButtonCell.self } set {} }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func refreshAppearance() {
        layer?.cornerRadius = max(4, Look.corner(0.65))
        picture.layer?.cornerRadius = max(2, Look.corner(0.65) - 3)
        let on = state == .on
        contentTintColor = on ? Look.onAccent : .secondaryLabelColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            picture.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.07).cgColor
            layer?.backgroundColor = (on ? Look.accent : NSColor.labelColor.withAlphaComponent(0.08)).cgColor
        }
    }
}
