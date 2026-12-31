import AppKit

/// Something ⌘F can find, and where it takes you.
struct SearchHit: Equatable {
    enum Jump: Equatable {
        case wallpaper(String)
        /// The control with this id, for the clock on this page of it.
        case option(SettingsWindowController.Tab, id: String, clock: ClockPage? = nil)
    }

    var title: String, place: String, symbol: String
    var words: [String] = []
    var jump: Jump
    /// What to say when the option is not there now, because it belongs to another kind of wallpaper.
    var hint: String?
}

/// Settings and wallpapers. The settings are a list by hand: a new option needs a line here, and the
/// self-test checks that every line really leads somewhere.
enum SearchIndex {
    static var options: [SearchHit] {
        func hit(_ tab: SettingsWindowController.Tab, _ id: String, _ title: String, _ symbol: String, _ words: [String] = [], hint: String? = nil) -> SearchHit {
            SearchHit(title: title, place: tab.title, symbol: symbol, words: words, jump: .option(tab, id: id), hint: hint)
        }
        func clock(_ page: ClockPage, _ id: String, _ title: String, _ symbol: String, _ words: [String] = [], hint: String? = nil) -> SearchHit {
            SearchHit(title: L("Clock") + ": " + title, place: L("Clock") + " › " + page.label, symbol: symbol, words: words,
                      jump: .option(.wallpaper, id: id, clock: page), hint: hint)
        }
        let video = L("Choose one of your own videos first; then this option appears."), photo = L("Choose one of your own photos first; then this option appears.")
        let turns = L("For this you need two or more videos or photos of your own.")
        return [
            // Wallpaper
            hit(.wallpaper, "videoHelp", L("How do I get a video?"), "questionmark.circle", ["YouTube", "mp4", L("Download"), L("Free videos")]),
            hit(.wallpaper, "fitZoom", L("Zoom and move the wallpaper"), "plus.magnifyingglass", [L("Position"), L("Fit"), L("Move")], hint: L("This wallpaper is drawn to fit every screen; choose a photo or video.")),
            hit(.wallpaper, "volume", L("Volume"), "speaker.wave.2", [L("Sound of the video"), L("Video")], hint: video),
            hit(.wallpaper, "speed", L("Speed"), "speedometer", [L("Slower or faster"), L("Video")], hint: video),
            hit(.wallpaper, "start", L("Start and end"), "scissors", [L("Trim"), L("Video")], hint: video),
            hit(.wallpaper, "effect", L("Effect"), "sparkles", [L("Photo"), L("Snow, rain and more")], hint: photo),
            hit(.wallpaper, "zooms", L("Moves slowly"), "arrow.up.left.and.arrow.down.right", [L("Photo"), L("Zoom")], hint: photo),
            hit(.wallpaper, "depth", L("3D: moves with the mouse"), "cube", [L("Photo"), L("Depth")], hint: photo),
            hit(.wallpaper, "rotation", L("Switch automatically"), "arrow.triangle.2.circlepath", [L("Random order"), L("By time of day"), L("At set times"), L("Slideshow")], hint: turns),
            hit(.wallpaper, "placeOn", L("Turn the wallpaper here on or off"), "power"),
            hit(.wallpaper, "lockScreen", L("Wallpaper on the lock screen"), "lock"),
            hit(.wallpaper, "screenSaver", L("Wallpaper as screen saver"), "moon.stars"),
            hit(.wallpaper, "wallpaperMore", L("Share"), "square.and.arrow.up", [L("Send to someone")]),
            hit(.wallpaper, "wallpaperMore", L("Rename"), "pencil", [L("Name")], hint: L("Choose one of your own videos or photos first; then this option appears.")),
            // Clock
            hit(.wallpaper, "clock", L("Clock"), "clock", [L("Time")]),
            hit(.wallpaper, "ownClock", L("Own clock for this wallpaper"), "clock.badge.checkmark", [L("Clock"), L("Time")]),
            clock(.style, "clockLetters", L("Letters"), "textformat", [L("Font")]),
            clock(.style, "clockThickness", L("Thickness"), "bold", [L("Bold")]),
            clock(.style, "clockSize", L("Size"), "arrow.up.left.and.arrow.down.right", [L("Larger or smaller")]),
            clock(.place, "clockDatePlace", L("Place"), "arrow.up.and.down.and.arrow.left.and.right", [L("Position"), L("Move")]),
            clock(.colour, "clockFill", L("Colour"), "paintpalette", [L("Shadow"), L("Glow"), L("Opacity")]),
            clock(.date, "clockDateForm", L("Date"), "calendar"),
            clock(.date, "clockWeather", L("Weather"), "cloud.sun", [L("Temperature"), L("Town")]),
            clock(.more, "clockHours", L("Hours"), "24.circle", ["12", "24"]),
            clock(.more, "clockSeconds", L("Seconds"), "timer"),
            clock(.more, "clockPlate", L("Background"), "rectangle.fill"),
            clock(.more, "clockBehind", L("Behind the foreground"), "person.and.background.dotted", [L("Depth")]),
            clock(.more, "followsFigure", L("Follow a figure that moves"), "figure.walk", [L("Depth"), L("Video")], hint: video),
            // Look
            hit(.look, "appearance", L("Light or dark"), "circle.lefthalf.filled", [L("Appearance"), L("Dark"), L("Light")]),
            hit(.look, "accentTheme", L("Colour of buttons"), "paintpalette", [L("Accent colour")]),
            hit(.look, "background", L("Background"), "square.fill.on.square.fill"),
            hit(.look, "corners", L("Corners"), "rectangle.roundedtop", [L("Straight or round")]),
            hit(.look, "panels", L("Panels"), "square.stack.3d.down.right", [L("See-through or solid"), L("Transparency")]),
            hit(.look, "pictures", L("Pictures"), "photo.on.rectangle", [L("Size of the wallpapers in the list")]),
            hit(.look, "letters", L("Letters"), "textformat", [L("Font")]),
            hit(.look, "lookEffect", L("Effect"), "snowflake", [L("Snow, rain and more")]),
            hit(.look, "names", L("Names below the wallpapers"), "character.cursor.ibeam"),
            hit(.look, "resetLook", L("Reset the look"), "arrow.counterclockwise", [L("Theme")]),
            // Settings
            hit(.settings, "language", L("Language"), "globe", ["English", "Nederlands", "Language", "Taal"]),
            hit(.settings, "launchAtLogin", L("Open when I log in"), "power", [L("Start up")]),
            hit(.settings, "menuIcon", L("Icon in the menu bar"), "menubar.rectangle", ["menu bar", "menubar", "menubalk"]),
            hit(.settings, "updates", L("Tell me about new versions"), "bell"),
            hit(.settings, "mute", L("Mute all wallpapers"), "speaker.slash", [L("Sound")]),
            hit(.settings, "liveLockScreen", L("Moving lock screen (experimental)"), "lock"),
            hit(.settings, "screenSaverDelay", L("Screen saver starts after"), "moon.stars"),
            hit(.settings, "profile", L("Quality"), "gauge.with.dots.needle.50percent", [L("Battery"), L("Balanced"), L("Energy")]),
            hit(.settings, "qualityHeight", L("Sharpness"), "eye", [L("Quality"), "4K", "1080p"]),
            hit(.settings, "qualityRate", L("Smoothness"), "film", [L("Quality"), "fps"])
        ] + Situation.allCases.filter { $0 != .otherSound || OtherSound.isSupported }.map {
            hit(.settings, $0.rawValue, $0.label, "pause.circle", [L("Sound and pausing"), L("Pause")])
        } + [
            hit(.settings, "calm3D", L("Calmer 3D effect"), "cube", [L("Motion"), L("3D: moves with the mouse"), L("Depth")]),
            hit(.settings, "addApp", L("Rules for an app"), "app.badge", [L("Pause")]),
            hit(.settings, "shortcuts", L("Shortcuts"), "keyboard", [L("Pause or resume"), L("Next video")]),
            hit(.settings, "update", L("Check for updates"), "arrow.down.circle", [L("Version"), L("About Velieko")]),
            hit(.settings, "quit", L("Quit Velieko"), "xmark.circle", ["Exit", "Stoppen", "Afsluiten"])
        ]
    }

    static func hits(_ query: String, in settings: WallpaperSettings) -> [SearchHit] {
        // Nobody types more; pasting a whole text should not make every key slow.
        let typed = words(query.shortened(to: 100))
        guard !typed.isEmpty else { return [] }
        /// Every word typed is the start of a word in the texts; case, accents and the order do not matter.
        func fits(_ texts: [String]) -> Bool {
            let known = texts.flatMap(words)
            return typed.allSatisfy { part in known.contains { $0.hasPrefix(part) } }
        }
        let own = settings.playlist.filter(\.fileExists).map {
            SearchHit(title: $0.title, place: L("My videos and photos"), symbol: $0.isPhoto ? "photo" : "play.rectangle", jump: .wallpaper($0.id.uuidString))
        }
        let builtIn = WallpaperTemplates.all.map {
            SearchHit(title: $0.title, place: L("Built-in wallpapers"), symbol: "photo.on.rectangle", words: [$0.name], jump: .wallpaper(WallpaperSettings.Choice.template($0.id)))
        }
        // By its own name before only by its extra words.
        let options = options, named = options.filter { fits([$0.title]) }
        return (own + builtIn).filter { fits([$0.title] + $0.words) } + named + options.filter { !named.contains($0) && fits([$0.title] + $0.words) }
    }

    private static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}

/// The search window of ⌘F, the same as in the other apps of the family: type, then the arrow keys and Return, or click.
final class SearchSheet: NSObject, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
    let field = NSSearchField()
    private let table = NSTableView(), empty = Form.text("", secondary: true)
    private let settings: WallpaperSettings
    private let done: (SearchHit?) -> Void
    private(set) var hits: [SearchHit] = []

    init(_ settings: WallpaperSettings, _ done: @escaping (SearchHit?) -> Void) {
        self.settings = settings
        self.done = done
        super.init()
        window.isReleasedWhenClosed = false
        window.preventsApplicationTerminationWhenModal = false // never holds up shutting down
        field.placeholderString = L("Search wallpapers and settings")
        field.setAccessibilityLabel(L("Search wallpapers and settings"))
        field.identifier = NSUserInterfaceItemIdentifier("search")
        field.controlSize = .large
        field.font = Look.font(14)
        field.delegate = self
        let close = Form.button("searchDone", L("Done")) { [weak self] _ in self?.done(nil) }
        close.keyEquivalent = "\u{1b}"
        close.setContentCompressionResistancePriority(.required, for: .horizontal)

        let column = NSTableColumn(identifier: .init("hit"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 32
        table.style = .inset
        table.backgroundColor = .clear
        table.allowsEmptySelection = true
        table.refusesFirstResponder = true // the arrows work from the field
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.setAccessibilityLabel(L("Found"))
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        empty.alignment = .center

        let top = Form.row([field, close]), content = NSView()
        for view in [top, scroll, empty] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        window.contentView = content
        Form.tint(window)
        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(equalToConstant: 480), content.heightAnchor.constraint(equalToConstant: 420),
            top.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            top.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            top.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            scroll.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            empty.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            empty.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20)
        ])
        window.initialFirstResponder = field
        search()
    }

    private func search() {
        hits = SearchIndex.hits(field.stringValue, in: settings)
        table.reloadData()
        select(0)
        empty.isHidden = !hits.isEmpty
        empty.stringValue = field.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
            ? L("For example: aurora, clock, sound or language.") : L("Nothing found. Try another word.")
    }

    private func select(_ row: Int) {
        guard hits.indices.contains(row) else { return }
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    @objc private func clicked() { if hits.indices.contains(table.clickedRow) { done(hits[table.clickedRow]) } }

    func controlTextDidChange(_ notification: Notification) { search() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        // While a Japanese or Chinese word is being composed, these keys belong to that.
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.moveDown(_:)): select(min(table.selectedRow + 1, hits.count - 1))
        case #selector(NSResponder.moveUp(_:)): select(max(table.selectedRow - 1, 0))
        case #selector(NSResponder.insertNewline(_:)): if hits.indices.contains(table.selectedRow) { done(hits[table.selectedRow]) }
        case #selector(NSResponder.cancelOperation(_:)): done(nil)
        default: return false
        }
        return true
    }

    func numberOfRows(in tableView: NSTableView) -> Int { hits.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let hit = hits[row], cell = NSTableCellView()
        let symbol = NSImageView(image: NSImage(systemSymbolName: hit.symbol, accessibilityDescription: nil) ?? NSImage())
        symbol.contentTintColor = Look.accent
        symbol.widthAnchor.constraint(equalToConstant: 22).isActive = true
        let title = Form.text(hit.title), place = Form.text(hit.place, size: 12, secondary: true)
        place.setContentHuggingPriority(.required, for: .horizontal)
        place.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        let line = Form.row([symbol, title, Form.spacer(), place])
        line.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(line)
        cell.textField = title
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2), line.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            line.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        cell.setAccessibilityLabel(hit.title + ", " + hit.place)
        return cell
    }
}

/// Lights up what was found, for a moment, so the eye goes to it.
final class SpotView: NSView {
    static func show(on view: NSView) {
        guard let parent = view.superview else { return }
        let spot = SpotView(frame: view.frame.insetBy(dx: -6, dy: -4))
        spot.identifier = NSUserInterfaceItemIdentifier("spot")
        spot.wantsLayer = true
        spot.layer?.cornerRadius = 7
        spot.layer?.borderWidth = 2.5
        spot.layer?.borderColor = Look.accent.cgColor
        spot.layer?.backgroundColor = Look.accent.withAlphaComponent(0.18).cgColor
        parent.addSubview(spot)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak spot] in
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.5
                spot?.animator().alphaValue = 0
            }, completionHandler: { spot?.removeFromSuperview() })
        }
    }

    // Only to look at: clicks go to the control under it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
