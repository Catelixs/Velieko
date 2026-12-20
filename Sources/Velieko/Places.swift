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

    /// Where a newly picked wallpaper would go: everywhere it is already shown,
    /// or else every place that now looks the same as the main screen.
    func suggestedPlaces(for wallpaper: String) -> Set<Place> {
        let used = places(of: wallpaper)
        guard used.isEmpty else { return used }
        let screens = Place.all.filter { if case .screen = $0 { return true } else { return false } }
        guard let main = screens.first, let current = choice(at: main) else { return Set(screens) }
        return places(of: current)
    }

    /// Shows the wallpaper in exactly these places. Other places keep what they
    /// have; a place it is taken away from shows nothing from Velieko any more.
    mutating func show(_ wallpaper: String, in places: Set<Place>) {
        guard content(of: wallpaper) != nil else { return }
        let before = self
        let screens = WallpaperScreen.all
        var wanted: [String?] = []
        for screen in screens {
            let place = Place.screen(screen.key), now = before.choice(at: place)
            wanted.append(places.contains(place) ? wallpaper : now == wallpaper ? nil : now)
        }
        if let first = wanted.first, wanted.allSatisfy({ $0 == first }) {
            screens.forEach { setChoice(nil, for: $0) }
            onDesktop = first != nil
            if let first { choose(first) }
        } else {
            for (screen, choice) in zip(screens, wanted) {
                // A screen that follows the main wallpaper keeps following it.
                let follows = before.onDesktop && before.choice(for: screen) == nil && choice == before.mainChoice
                setChoice(follows ? nil : choice ?? Choice.off, for: screen)
            }
            onDesktop = true
        }
        // Without a choice of their own, these follow the main screen.
        let main = screens.first.map { Place.screen($0.key) }
        func own(_ place: Place) -> String? {
            guard let now = choice(for: place, wallpaper, places, before) else { return nil }
            return main.map { choice(at: $0) } == now ? nil : now
        }
        onLock = choice(for: .lock, wallpaper, places, before) != nil
        useAsScreenSaver = choice(for: .saver, wallpaper, places, before) != nil
        lockWallpaper = own(.lock)
        saverWallpaper = own(.saver)
    }

    private func choice(for place: Place, _ wallpaper: String, _ places: Set<Place>, _ before: WallpaperSettings) -> String? {
        if places.contains(place) { return wallpaper }
        let now = before.choice(at: place)
        return now == wallpaper ? nil : now
    }
}

/// Symbol and name with the same room around them in every button.
private final class PlaceButtonCell: NSButtonCell {
    override func imageRect(forBounds rect: NSRect) -> NSRect {
        let size = image?.size ?? .zero
        return NSRect(x: rect.midX - size.width / 2, y: rect.minY + 16 - size.height / 2, width: size.width, height: size.height)
    }
    override func titleRect(forBounds rect: NSRect) -> NSRect { NSRect(x: rect.minX, y: rect.minY + 27, width: rect.width, height: 15) }
}

/// Switch for one place, next to the preview.
final class PlaceButton: NSButton {
    init(_ place: Place, id: String, isOn: Bool, _ change: @escaping (Bool) -> Void) {
        super.init(frame: .zero)
        title = place.label
        toolTip = place.label
        image = NSImage(systemSymbolName: place.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
        alignment = .center
        imagePosition = .imageAbove
        font = .systemFont(ofSize: 11, weight: .medium)
        setButtonType(.pushOnPushOff)
        isBordered = false
        (cell as? NSButtonCell)?.showsStateBy = []
        (cell as? NSButtonCell)?.highlightsBy = []
        cell?.lineBreakMode = .byTruncatingTail
        wantsLayer = true
        layer?.cornerRadius = 9
        state = isOn ? .on : .off
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        heightAnchor.constraint(equalToConstant: 46).isActive = true
        onUse(id) { [weak self] control in
            self?.refreshAppearance()
            change((control as! NSButton).state == .on)
        }
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override class var cellClass: AnyClass? { get { PlaceButtonCell.self } set {} }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private func refreshAppearance() {
        let on = state == .on
        contentTintColor = on ? .white : .secondaryLabelColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = (on ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(0.08)).cgColor
        }
    }
}
