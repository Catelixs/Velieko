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

/// The places next to each other on one soft bar.
final class PlaceBar: NSStackView, LookFollower {
    convenience init(_ buttons: [PlaceButton]) {
        self.init(views: buttons)
        distribution = .fillEqually
        spacing = 0
        edgeInsets = NSEdgeInsets(top: 3, left: 3, bottom: 3, right: 3)
        wantsLayer = true
        refreshAppearance()
    }

    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refreshAppearance() }

    func refreshAppearance() {
        layer?.cornerRadius = min(Look.corner(0.72), 16)
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = NSColor.ink(0.085).cgColor }
    }
}

/// One place with a small picture of what it shows; no picture means nothing from Velieko. Click it to pick a
/// wallpaper for that place; the picture changes along with your choice.
final class PlaceButton: NSButton, LookFollower {
    private static let small = NSSize(width: 26, height: 17)
    private let picture = NSView()
    private let isEmpty: Bool

    /// `isEmpty`: nothing from Velieko is shown there.
    init(_ place: Place, id: String, isOn: Bool, isEmpty: Bool, _ choose: @escaping () -> Void) {
        self.isEmpty = isEmpty
        super.init(frame: .zero)
        title = place.label
        toolTip = (isEmpty ? place.label + ": " + L("Off") + "\n" : "") + L("%@: click to see and change what is shown there.", place.label)
        setButtonType(.pushOnPushOff)
        isBordered = false
        (cell as? NSButtonCell)?.showsStateBy = []
        (cell as? NSButtonCell)?.highlightsBy = []
        wantsLayer = true
        picture.wantsLayer = true
        picture.layer?.masksToBounds = true
        picture.layer?.contentsGravity = .resizeAspectFill
        addSubview(picture)
        state = isOn ? .on : .off
        setAccessibilityValue(isEmpty ? L("Off") : "")
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        heightAnchor.constraint(equalToConstant: 27).isActive = true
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

    private var words: NSAttributedString {
        let line = NSMutableParagraphStyle()
        line.lineBreakMode = .byTruncatingTail
        let colour = state == .on ? Look.accentInk(self) : isEmpty ? NSColor.quiet : .labelColor
        return NSAttributedString(string: title, attributes: [.font: Look.heading(12, .semibold), .foregroundColor: colour, .paragraphStyle: line])
    }

    /// The picture steps aside when there is no room for the whole name.
    private var parts: (picture: NSRect, words: NSRect) {
        let size = words.size(), wide = ceil(size.width) + 1, gap: CGFloat = 6, room = bounds.width - 10
        let hasPicture = !isEmpty && Self.small.width + gap + wide <= room
        let whole = min(wide + (hasPicture ? Self.small.width + gap : 0), room), x = (bounds.width - whole) / 2
        let first = NSRect(x: x, y: (bounds.height - Self.small.height) / 2, width: hasPicture ? Self.small.width : 0, height: Self.small.height)
        return (first, NSRect(x: hasPicture ? first.maxX + gap : x, y: (bounds.height - ceil(size.height)) / 2, width: hasPicture ? wide : whole, height: ceil(size.height)))
    }

    override func layout() {
        super.layout()
        picture.frame = parts.picture
        picture.isHidden = picture.frame.width == 0
    }

    override func draw(_ dirtyRect: NSRect) {
        if state == .on {
            NSColor.chosen.setFill()
            let round = min(max(Look.corner(0.72) - 3, 0), bounds.height / 2)
            NSBezierPath(roundedRect: bounds, xRadius: round, yRadius: round).fill()
        }
        words.draw(in: parts.words)
    }

    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func refreshAppearance() {
        picture.layer?.cornerRadius = min(4, Look.corner(0.3))
        effectiveAppearance.performAsCurrentDrawingAppearance { picture.layer?.backgroundColor = NSColor.ink(0.1).cgColor }
        needsDisplay = true
    }
}
