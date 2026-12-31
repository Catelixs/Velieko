import AppKit
import AVFoundation

/// Preview with its options on top, all wallpapers below. Everything here only
/// changes the draft; the desktop follows after Save.
final class WallpaperTab: NSView {
    unowned let host: SettingsWindowController
    let preview = WallpaperPreviewView()
    private let gallery = GalleryView()
    private let options = NSView()
    private let listenButton = RoundButton()
    private let fitBar = FitBar()
    private var shownLibrary: [String]?
    private var shownOptions: String?
    private var shownHeader: String?
    /// Kept while you use it: built again, a switch would jump instead of slide.
    private let header = Form.row([])
    private lazy var rotationSwitch: NSSwitch = {
        let toggle = AccentSwitch()
        toggle.controlSize = .small
        toggle.setAccessibilityLabel(L("Switch automatically"))
        toggle.onUse("rotation") { [weak self] control in self?.host.setTakesTurns((control as! NSSwitch).state == .on) }
        return toggle
    }()
    private lazy var powerSwitch: NSSwitch = {
        let power = AccentSwitch()
        power.controlSize = .small
        // Without words next to it, say what it does.
        power.toolTip = L("Turn the wallpaper here on or off")
        power.setAccessibilityLabel(L("Turn the wallpaper here on or off"))
        power.onUse("placeOn") { [weak self] control in self?.host.setPlaceOn((control as! NSSwitch).state == .on) }
        return power
    }()
    /// The panel shows the options of the clock instead of those of the wallpaper.
    private var showsClock = false
    /// Speed, start and end of a video: rarely needed, so on a page of their own.
    private var showsFine = false
    private static let fineIDs: Set<String> = ["speed", "start", "end"]
    var clockPage = ClockPage.style
    /// The controls for the places, while that page is open.
    var placeRows: [ClockPlaceRow] = []
    weak var datePlaceMenu: NSPopUpButton?
    /// The clocks that suit the wallpaper, and which of them is shown.
    var match: (wallpaper: String, ideas: [ClockStyle], index: Int)?
    var isMatching = false
    private lazy var clockSwitch: AccentSwitch = {
        let toggle = AccentSwitch()
        toggle.setAccessibilityLabel(L("Clock"))
        toggle.onUse("clock") { [weak self] control in
            let isOn = (control as! NSSwitch).state == .on
            if !isOn { self?.showsClock = false }
            self?.host.changeClock(refresh: true) { $0.isOn = isOn }
        }
        return toggle
    }()
    private var durations: [UUID: Double] = [:]

    init(host: SettingsWindowController) {
        self.host = host
        super.init(frame: .zero)
        options.translatesAutoresizingMaskIntoConstraints = false
        let panel = Form.panel(options)

        listenButton.isBordered = false
        listenButton.imagePosition = .imageOnly
        listenButton.contentTintColor = .white
        listenButton.wantsLayer = true
        listenButton.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.5).cgColor
        listenButton.layer?.cornerRadius = 15
        listenButton.setAccessibilityLabel(L("Listen"))
        listenButton.translatesAutoresizingMaskIntoConstraints = false
        listenButton.onUse("listen") { [weak host] _ in host.map { $0.isListening.toggle() } }

        preview.onMoveClock = { [weak self] edit in
            guard let self else { return }
            self.host.changeClock(edit)
        }

        preview.onFit = { [weak self] in self?.setFit($0) }
        fitBar.onZoom = { [weak self] zoom in
            guard let self else { return }
            let now = self.shownContent.fit
            self.setFit(WallpaperFit(zoom: zoom, x: now.x, y: now.y))
        }
        fitBar.onReset = { [weak self] in self?.setFit(WallpaperFit()) }

        [preview, panel, gallery, listenButton, fitBar].forEach(addSubview)
        NSLayoutConstraint.activate([
            preview.topAnchor.constraint(equalTo: topAnchor),
            preview.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            panel.topAnchor.constraint(equalTo: preview.topAnchor),
            panel.bottomAnchor.constraint(equalTo: preview.bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: preview.trailingAnchor, constant: 16),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            gallery.topAnchor.constraint(equalTo: preview.bottomAnchor, constant: 16),
            gallery.leadingAnchor.constraint(equalTo: leadingAnchor),
            gallery.trailingAnchor.constraint(equalTo: trailingAnchor),
            gallery.bottomAnchor.constraint(equalTo: bottomAnchor),
            gallery.heightAnchor.constraint(greaterThanOrEqualToConstant: 190),
            listenButton.trailingAnchor.constraint(equalTo: preview.trailingAnchor, constant: -10),
            listenButton.bottomAnchor.constraint(equalTo: preview.bottomAnchor, constant: -10),
            fitBar.leadingAnchor.constraint(equalTo: preview.leadingAnchor, constant: 10),
            fitBar.bottomAnchor.constraint(equalTo: preview.bottomAnchor, constant: -10),
            listenButton.widthAnchor.constraint(equalToConstant: 30),
            listenButton.heightAnchor.constraint(equalToConstant: 30)
        ])
        fitPreview()
    }

    /// Width divided by height of the screen that is being changed.
    var screenShape: CGFloat {
        let screens = WallpaperScreen.all
        var chosen = screens.first
        if case .screen(let key) = host.place { chosen = screens.first { $0.key == key } ?? chosen }
        guard let size = chosen?.frame.size, size.width > 0, size.height > 0 else { return 16.0 / 10 }
        return size.width / size.height
    }

    private var shape: (value: CGFloat, limits: [NSLayoutConstraint])?
    /// The preview has the shape of the screen: then everything is where it will be. Always equally
    /// high, for the options next to it, so very wide or upright screens do not fit completely.
    private func fitPreview() {
        let widest: CGFloat = 16.0 / 9, value = min(max(screenShape, 1.5), widest)
        guard value != shape?.value else { return }
        NSLayoutConstraint.deactivate(shape?.limits ?? [])
        let share = preview.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.565 * value / widest)
        share.priority = .init(490)
        let limits = [share, preview.widthAnchor.constraint(equalTo: preview.heightAnchor, multiplier: value)]
        NSLayoutConstraint.activate(limits)
        shape = (value, limits)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Shows the draft after another wallpaper was chosen or Cancel was pressed.
    func refresh() {
        fitPreview()
        let draft = host.draft
        let library = draft.playlist.map { "\($0.id)\($0.path)|\($0.name)" }
        if library != shownLibrary {
            shownLibrary = library
            buildGallery()
        }
        let headerKey = "\(draft.playlist.count)|\(host.canTakeTurns)|\(draft.rotationEnabled)|\(draft.rotationIntervalMinutes)|\(draft.rotationShuffle)|\(draft.rotationEveryScreen)|\(draft.rotationByDayPart)|\(draft.rotationAtTimes)|\(WallpaperScreen.all.count)"
        if headerKey != shownHeader {
            shownHeader = headerKey
            fillHeader(draft)
        }
        let key = "\(host.picked)|\(host.pickedVideo.map { "\($0)" } ?? "")|\(host.place.label)|\(host.isPlaceOn)|\(Place.all.map { "\($0)=\(draft.choice(at: $0) ?? "")" })|\(VideoStore.shared.settings.liveLockScreen)|\(host.clock)|\(draft.hasOwnClock(host.picked))|\(showsClock)|\(showsFine)|\(clockPage)|\(isMatching)|\(match.map { "\($0.wallpaper)\($0.index)" } ?? "")|\(FrontEdits.version)|\(MovingFrontJob.shared.version)|\(draft.rotationEnabled && draft.rotationByDayPart)|\(draft.rotationEnabled && draft.rotationAtTimes)|\(draft.skipped.count)"
        if key != shownOptions {
            shownOptions = key
            buildOptions()
        }
        refreshMarks()
        refreshPreview()
    }

    /// A control now shows something else than what was built, so the next
    /// refresh (after Cancel, for example) has to build it again.
    func valuesChanged() {
        shownHeader = nil
        shownOptions = nil
        refreshPreview()
    }

    /// Only a value changed (a slider is being dragged): leave the controls alone.
    func refreshPreview() {
        let shown = shownContent
        preview.show(shown, audible: host.isListening)
        var clock = host.clock
        if !showsOptions { clock.isOn = false }
        preview.show(clock: clock)
        showPlaces()
        // Off on the desktop: show what is there now, the user's own picture, instead of a wallpaper that is not used.
        var ownWanted = false
        if case .screen = host.place { ownWanted = !host.isPlaceOn }
        if ownWanted, Date().timeIntervalSince(ownAsked) > 30 {
            ownAsked = Date()
            OwnDesktop.image { [weak self] image in
                self?.ownImage = image
                self?.refreshPreview()
            }
        }
        preview.ownDesktop = ownWanted ? ownImage : nil
        // A dimmed wallpaper would look as if it was chosen already.
        switch host.place {
        case .lock where !host.isPlaceOn: preview.empty = L("No wallpaper from Velieko on your lock screen yet")
        case .saver where !host.isPlaceOn: preview.empty = L("No wallpaper from Velieko as screen saver yet")
        default: preview.empty = nil
        }
        preview.alphaValue = host.isPlaceOn || preview.showsOwnDesktop ? 1 : 0.3
        fitBar.isHidden = !host.isPlaceOn || !shown.canFit
        fitBar.show(shown.fit)
        listenButton.isHidden = !showsOptions || host.pickedVideo == nil || shown.movie == nil || shown.movie?.volume == 0
        listenButton.image = NSImage(systemSymbolName: host.isListening ? "speaker.wave.2.fill" : "speaker.slash.fill", accessibilityDescription: nil)
    }

    private func refreshMarks() {
        let draft = host.draft
        let takesTurns = host.canTakeTurns && draft.rotationEnabled
        for card in gallery.cards {
            let choice = card.choice
            card.isSelected = choice != nil && choice == draft.choice(at: host.place)
            if takesTurns, case .video(let id) = card.content { card.takesTurns = !draft.skipped.contains(id) } else { card.takesTurns = nil }
        }
    }

    /// Sound, speed and effects belong to the desktop. The lock screen and
    /// screen saver only ask which wallpaper.
    private var showsOptions: Bool { if case .screen = host.place { return host.isPlaceOn } else { return false } }

    /// Corners, size and names of the wallpapers changed.
    func refreshAppearance() {
        preview.layer?.cornerRadius = Look.corner()
        gallery.tile()
    }

    // MARK: - Gallery

    private func buildGallery() {
        let draft = host.draft
        var videos = draft.playlist.map { item -> WallpaperCardView in
            let found = FileManager.default.fileExists(atPath: item.path)
            let card = WallpaperCardView(.video(item.id), title: found ? item.title : L("File not found"))
            Self.loadPicture(of: item.id.uuidString, draft) { [weak card] in card?.setPicture($0) }
            card.onClick = { [weak self] _ in self?.host.choose(item.id.uuidString) }
            card.onRemove = { [weak self] in self?.host.askToRemove(item) }
            card.makeMenu = { [weak self] in self?.menu(for: item) ?? NSMenu() }
            card.onTurns = { [weak self] in self?.host.setTakesTurns(item, $0) }
            return card
        }
        if videos.isEmpty { // later there is a button above them
            let add = WallpaperCardView(.add, title: L("Add video or photo"))
            add.onClick = { [weak self] in self?.host.showAddMenu(from: $0) }
            videos.append(add)
        }
        let templates = WallpaperTemplates.all.map { template -> WallpaperCardView in
            let card = WallpaperCardView(.template(template.id), title: template.title)
            Self.loadPicture(of: WallpaperSettings.Choice.template(template.id), draft) { [weak card] in card?.setPicture($0) }
            card.onClick = { [weak self] _ in self?.host.choose(WallpaperSettings.Choice.template(template.id)) }
            card.makeMenu = { [weak self] in
                let menu = NSMenu()
                if let self { menu.items = self.everywhereItem(WallpaperSettings.Choice.template(template.id)) }
                return menu
            }
            return card
        }
        gallery.show([(header, videos), (Form.row([Form.heading(L("Built-in wallpapers"), 15), Form.spacer()]), templates)])
    }

    /// What a right click on one of your own videos or photos offers.
    private func menu(for item: VideoItem) -> NSMenu {
        let menu = NSMenu()
        let exists = item.fileExists
        menu.items = exists ? everywhereItem(item.id.uuidString) : []
        menu.addItem(ActionItem(L("Rename…")) { [weak self] in self?.host.askToRename(item.id) })
        if exists {
            menu.addItem(ActionItem(L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) })
        }
        menu.addItem(.separator())
        menu.addItem(ActionItem(L("Remove…")) { [weak self] in self?.host.askToRemove(item) })
        return menu
    }

    private func everywhereItem(_ choice: String) -> [NSMenuItem] {
        guard !host.draft.isEverywhere(choice) else { return [] }
        return [ActionItem(L("Use everywhere")) { [weak self] in
            self?.host.choose(choice)
            self?.host.useEverywhere()
        }]
    }

    /// The small picture of a wallpaper, as on its card.
    static func loadPicture(of choice: String, _ settings: WallpaperSettings, failed: (() -> Void)? = nil, _ show: @escaping (CGImage?) -> Void) {
        if let item = settings.playlist.first(where: { $0.id.uuidString == choice }) { return VideoThumbnails.load(item, failed: failed, show) }
        let template = WallpaperTemplates.template(id: String(choice.dropFirst(9)))
        if let video = template.video { return VideoThumbnails.load(video, failed: failed, show) }
        guard template.hasPicture else { return show(drawnPicture(template)) }
        if let known = template.knownSmallPicture { return show(known) }
        DispatchQueue.global(qos: .userInitiated).async {
            let image = template.picture(pixels: WallpaperTemplate.small)
            DispatchQueue.main.async { show(image ?? drawnPicture(template)) }
        }
    }

    private static var drawnPictures: [String: CGImage] = [:]

    private static func drawnPicture(_ template: WallpaperTemplate) -> CGImage? {
        if let image = drawnPictures[template.id] { return image }
        let size = CGSize(width: 480, height: 270)
        let view = WallpaperView(frame: CGRect(origin: .zero, size: size), template: template)
        view.show(minute: 19.5 * 60) // shows most of what it can do
        let image = view.snapshotImage(size: size)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        drawnPictures[template.id] = image
        return image
    }

    /// "My videos" with the option to switch between them by itself. Changed in
    /// place, so the switch keeps sliding while the rest appears.
    private func fillHeader(_ draft: WallpaperSettings) {
        let taking = host.canTakeTurns && draft.playlist.count > 1 && draft.rotationEnabled
        var views: [NSView] = [Form.heading(L("My videos and photos"), 15), VideoHelp.button(isSmall: !draft.playlist.isEmpty), Form.spacer()]
        if !draft.playlist.isEmpty, !taking {
            let add = Form.button("addVideo", L("Add")) { [weak self] in self?.host.showAddMenu(from: $0) }
            add.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 10, weight: .bold))
            add.imagePosition = .imageLeading
            views.append(add)
        }
        if host.canTakeTurns, draft.playlist.count > 1 {
            if draft.rotationEnabled {
                views[0] = Form.heading(L("Tick the videos and photos that take turns"), 14)
                var minutes: [Double] = [1, 5, 10, 15, 30, 60]
                if !minutes.contains(draft.rotationIntervalMinutes) { minutes.insert(draft.rotationIntervalMinutes, at: 0) }
                // The last choices: with the time of day, or at times you set,
                // instead of every few minutes.
                let every = Form.popup("rotationInterval", minutes.map { L("%d min", max(1, Int($0))) } + [L("By time of day"), L("At set times")],
                                       selected: draft.rotationAtTimes ? minutes.count + 1 : draft.rotationByDayPart ? minutes.count
                                           : minutes.firstIndex(of: draft.rotationIntervalMinutes) ?? 0) { [weak self] index in
                    self?.host.change(refresh: true) {
                        $0.rotationByDayPart = index == minutes.count
                        $0.rotationAtTimes = index == minutes.count + 1
                        if index < minutes.count { $0.rotationIntervalMinutes = minutes[index] }
                    }
                }
                every.controlSize = .small
                every.font = Look.font(11)
                every.toolTip = L("By time of day: a lighter wallpaper in the morning and afternoon, a darker one in the evening and at night.")
                    + "\n" + L("At set times: you choose from what time each one comes, such as 14:00 and 20:30.")
                func box(_ id: String, _ title: String, _ isOn: Bool, tip: String? = nil, _ change: @escaping (inout WallpaperSettings, Bool) -> Void) -> NSButton {
                    let box = NSButton(checkboxWithTitle: title, target: nil, action: nil)
                    box.controlSize = .small
                    box.font = Look.font(12)
                    box.state = isOn ? .on : .off
                    box.toolTip = tip
                    box.onUse(id) { [weak self] control in
                        let isOn = (control as! NSButton).state == .on
                        self?.host.change(refresh: true) { change(&$0, isOn) }
                    }
                    return box
                }
                if WallpaperScreen.all.count > 1 {
                    views.append(box("rotationEveryScreen", L("Every screen"), draft.rotationEveryScreen,
                                     tip: L("The other screens take turns as well, each with another one. A screen with a template keeps it.")) { draft, isOn in
                        draft.rotationEveryScreen = isOn
                        draft.spreadTurns()
                    })
                }
                if !draft.rotationByDayPart && !draft.rotationAtTimes {
                    views += [box("rotationRandom", L("Random order"), draft.rotationShuffle) { $0.rotationShuffle = $1 },
                              Form.text(L("Every"), size: 12, secondary: true)]
                }
                views.append(every)
            }
            views.append(Form.text(L("Switch automatically"), size: 12, secondary: true))
            let state: NSControl.StateValue = draft.rotationEnabled ? .on : .off
            if rotationSwitch.state != state { rotationSwitch.state = state }
            views.append(rotationSwitch)
        }
        for view in header.arrangedSubviews where view !== rotationSwitch {
            header.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        if !views.contains(rotationSwitch), rotationSwitch.superview != nil { // a stack view stops the app otherwise
            header.removeArrangedSubview(rotationSwitch)
            rotationSwitch.removeFromSuperview()
        }
        for (index, view) in views.enumerated() where view !== rotationSwitch { header.insertArrangedSubview(view, at: index) }
        if views.contains(rotationSwitch), rotationSwitch.superview == nil { header.addArrangedSubview(rotationSwitch) }
    }

    // MARK: - Options of the chosen wallpaper

    private func buildOptions() {
        options.subviews.forEach { $0.removeFromSuperview() }
        placeRows = []
        let isOn = host.isPlaceOn
        let video = host.pickedVideo
        let template = WallpaperTemplates.template(id: String(host.picked.dropFirst(9)))

        // First where, then what: each place shows one wallpaper.
        let places = PlaceBar(Place.all.enumerated().map { index, place in
            let id: String
            switch place {
            case .screen: id = "screen\(index)"
            case .lock: id = "lockScreen"
            case .saver: id = "screenSaver"
            }
            let choice = host.draft.choice(at: place)
            let button = PlaceButton(place, id: id, isOn: host.place == place, isEmpty: choice == nil) { [weak self] in self?.host.edit(place) }
            if let choice { Self.loadPicture(of: choice, host.draft) { [weak button] in button?.setPicture($0) } }
            return button
        })
        if showsClock, showsOptions, host.clock.isOn {
            let column = Form.column([places] + clockOptions() + [Form.spacer()], spacing: 6)
            options.addSubview(column)
            column.pin(to: options)
            return
        }
        showsClock = false
        if showsFine, showsOptions, let video, !video.isPhoto {
            let back = icon("fineBack", "chevron.left", L("Back")) { [weak self] _ in self?.turnFine(false) }
            let column = Form.column([places, Form.row([back, title(L("Speed, start and end")), Form.spacer()])] + fineOptions(video) + [Form.spacer()], spacing: 12)
            options.addSubview(column)
            column.pin(to: options)
            return
        }
        showsFine = false
        let kind = video.map { $0.isPhoto ? L("Photo") : L("Video") } ?? L(template.blurb)
        let subtitle = Form.text(isOn ? kind : L("Click a wallpaper below to try it here."), size: 12, secondary: true)
        subtitle.setContentCompressionResistancePriority(.init(480), for: .horizontal)
        let heading = Form.row([Form.column([title(isOn ? video?.title ?? template.title : L("Off")), subtitle], spacing: 1), Form.spacer()])
        heading.spacing = 14
        let power = powerSwitch
        power.removeFromSuperview()
        if power.state != (isOn ? .on : .off) { power.state = isOn ? .on : .off }
        power.toolTip = isOn ? L("Turn off: Velieko shows nothing here") : L("Turn on: Velieko shows a wallpaper here")
        power.setAccessibilityLabel(host.place.label)
        heading.addArrangedSubview(power)

        var rows = showsOptions ? video.map { $0.isPhoto ? photoOptions($0) : videoOptions($0, subtitle) } ?? [] : []
        if isOn, !showsOptions {
            func note(_ text: String) -> NSTextField {
                let hint = Form.text(text, size: 12, secondary: true)
                hint.lineBreakMode = .byWordWrapping
                hint.maximumNumberOfLines = 4
                hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                return hint
            }
            rows = [note(L("Click another wallpaper below to change it. Sound is always off here."))]
            // Say it when the lock screen or screen saver will not move, and how to change that.
            let settingsButton = Form.button("wallpaperSettings", L("Open Wallpaper settings")) { _ in
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension")!)
            }
            if host.place == .lock, !VideoStore.shared.settings.liveLockScreen {
                rows = [note(L("The lock screen now shows a still picture of it.")),
                        Form.button("makeItMove", L("Make it move")) { [weak self] _ in self?.host.setLiveLockScreen(true) }]
            } else if #unavailable(macOS 14) {
                rows = [note(host.place == .lock ? L("Moving wallpapers need macOS 14 or newer, so the lock screen shows a still picture.")
                                                 : L("Moving wallpapers need macOS 14 or newer, so the screen saver cannot show it."))]
            } else if !SystemVideoController.isPossible {
                rows = [note(host.place == .lock ? L("This Mac cannot show a moving lock screen yet. Choose a moving wallpaper in System Settings once, then open Velieko again.")
                                                 : L("This Mac cannot show it as screen saver yet. Choose a moving wallpaper in System Settings once, then open Velieko again.")),
                        settingsButton]
            } else if host.place == .lock {
                // The app cannot see the lock screen itself, so this is the way out.
                let still = Form.button("keepItStill", L("Show a still picture")) { [weak self] _ in self?.host.setLiveLockScreen(false) }
                rows += [Form.row([Form.text(L("Lock screen black or wrong?"), size: 12, secondary: true), still, Form.spacer()])]
            }
        }
        // Off: trying is safe, and the user should know before the first click.
        if !isOn { rows.insert(Form.text(L("Nothing changes until you press Save."), size: 12, secondary: true), at: 0) }
        if showsOptions, let video, let when = whenRow(video) { rows.append(when) }
        if showsOptions { rows += host.clock.isOn ? [clockRow(), ownClockRow()] : [clockRow()] }
        // At the bottom: what you do not need every day.
        let bottom = Form.row([Form.spacer()])
        if showsOptions, let video, !video.isPhoto {
            let more = Form.button("videoMore", L("More: speed, start and end")) { [weak self] _ in self?.turnFine(true) }
            more.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            bottom.insertArrangedSubview(more, at: 0)
        }
        if isOn { bottom.addArrangedSubview(DotsButton("wallpaperMore") { [weak self] in self?.moreItems() ?? [] }) }
        let column = Form.column([places, heading] + rows + [Form.spacer(), bottom], spacing: 10)
        column.setCustomSpacing(12, after: places)
        options.addSubview(column)
        column.pin(to: options)
    }

    private func turnFine(_ isOn: Bool) {
        showsFine = isOn
        DispatchQueue.main.async { [weak self] in self?.refresh() }
    }

    /// Behind the dots.
    private func moreItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        if !host.draft.isEverywhere(host.picked) {
            let everywhere = ActionItem(L("Use everywhere")) { [weak self] in self?.host.useEverywhere() }
            everywhere.toolTip = Hints.text(for: "everywhere")
            items.append(everywhere)
        }
        if let video = host.pickedVideo {
            items.append(ActionItem(L("Rename…")) { [weak self] in self?.host.askToRename(video.id) })
        }
        items.append(ActionItem(L("Share…")) { [weak self] in
            guard let self, let dots = self.options.all(DotsButton.self).first else { return }
            self.host.showShareMenu(from: dots)
        })
        return items
    }

    func placeClockSwitch(in row: NSStackView) {
        clockSwitch.removeFromSuperview()
        let state: NSControl.StateValue = host.clock.isOn ? .on : .off
        if clockSwitch.state != state { clockSwitch.state = state }
        row.addArrangedSubview(clockSwitch)
    }

    /// One calm line; everything about the clock is one click further.
    private func clockRow() -> NSView {
        let name = Form.text(L("Clock"))
        name.setContentCompressionResistancePriority(.init(480), for: .horizontal)
        let row = Form.row([name, Form.spacer()])
        if host.clock.isOn {
            addStand(to: row)
            let more = Form.button("clockOptions", L("Customise")) { [weak self] _ in self?.turnPage(true) }
            more.controlSize = .small
            more.font = Look.heading(11, .semibold)
            row.addArrangedSubview(more)
        }
        placeClockSwitch(in: row)
        return row
    }

    /// On from the start: what you change about the clock stays with this wallpaper.
    private func ownClockRow() -> NSView {
        let row = Form.toggle("ownClock", L("Own clock for this wallpaper"), host.draft.hasOwnClock(host.picked)) { [weak self] control in
            guard let host = self?.host else { return }
            host.change(refresh: true) { [picked = host.picked] in $0.setOwnClock(control.state == .on, for: picked, saved: VideoStore.shared.settings) }
        }
        return row
    }

    /// The clock goes behind a figure by itself: say so, with the way back next to it. Someone who wants it in front
    /// does not wait for a search; only what was found before can be put back.
    private func addStand(to row: NSStackView) {
        let isBehind = host.clock.isBehind, wallpaper = host.picked
        guard isBehind || foundFronts.contains(wallpaper) else { return }
        let note = Form.text("", size: 11, secondary: true)
        let swap = Form.button("clockStand", isBehind ? L("Put in front") : L("Put behind")) { [weak self] _ in
            self?.host.changeClock(refresh: true) { $0.isBehind = !isBehind }
        }
        swap.controlSize = .small
        swap.font = Look.heading(11, .semibold)
        swap.isHidden = true
        swap.setContentCompressionResistancePriority(.required, for: .horizontal)
        row.insertArrangedSubview(note, at: 1)
        row.addArrangedSubview(swap)
        var isSearching = true
        checkFront { [weak self, weak note, weak swap] found, text in
            // The first answer is that it is looking.
            let isFirst = isSearching
            isSearching = false
            if found { self?.foundFronts.insert(wallpaper) }
            note?.stringValue = found && !isBehind ? L("In front") : found || isFirst ? text : ""
            note?.toolTip = note?.stringValue
            swap?.isHidden = !found
        }
    }

    /// For a search result: the clock on this page, or the wallpaper itself.
    func open(_ page: ClockPage?, option: String = "") {
        showsClock = page != nil
        showsFine = Self.fineIDs.contains(option)
        if let page { clockPage = page }
        FontSearchField.text = ""
    }

    func card(of choice: String) -> NSView? { gallery.cards.first { $0.choice == choice } }

    func turnPage(_ clock: Bool) {
        showsClock = clock
        if !clock { FontSearchField.text = "" }
        DispatchQueue.main.async { [weak self] in self?.refresh() }
    }

    /// Only with something clear in front; otherwise it says why not.
    /// `stands` hears whether the clock stands behind something now.
    func behindRow(_ clock: ClockStyle, _ change: @escaping (@escaping (inout ClockStyle) -> Void) -> Void, stands: ((Bool) -> Void)? = nil) -> NSView {
        let name = Form.text("")
        let toggle = AccentSwitch()
        toggle.state = .off
        toggle.isEnabled = false
        toggle.onUse("clockBehind") { control in
            let isOn = (control as! NSSwitch).state == .on
            change { $0.isBehind = isOn }
            stands?(isOn)
        }
        checkFront { [weak name, weak toggle] found, text in
            toggle?.isEnabled = found
            toggle?.state = found && clock.isBehind ? .on : .off
            stands?(found && clock.isBehind)
            name?.stringValue = text
            toggle?.setAccessibilityLabel(text)
            name?.textColor = found ? .labelColor : .quiet
        }
        var views: [NSView] = [name, DepthHelp.button(), Form.spacer()]
        if let edit = frontEditButton() { views.append(edit) }
        return Form.row(views + [toggle])
    }

    /// For your own videos: the clock stays behind a figure that moves. Takes a minute once, so only when asked for.
    func followRow() -> NSView? {
        guard MovingFrontJob.isPossible, let item = host.pickedVideo, !item.isPhoto, item.fileExists, !FrontEdits.has(URL(fileURLWithPath: item.path)) else { return nil }
        if MovingFrontJob.shared.path == item.path { return MovingFrontRow() }
        let row = Form.toggle("followsFigure", L("Follow a figure that moves"), item.movingFront != nil) { [weak self] control in self?.follow(item, control.state == .on) }
        let toggle = row.arrangedSubviews.last as? NSSwitch
        toggle?.isEnabled = MovingFrontJob.shared.path == nil
        guard item.movingFront == nil else { return row }
        loadDuration(of: item) { [weak toggle] seconds in
            guard #available(macOS 14, *), (item.trimEnd > 0 ? min(item.trimEnd, seconds) : seconds) - item.trimStart > MovingFrontMaker.longest else { return }
            toggle?.isEnabled = false
            toggle?.toolTip = L("Only for videos up to 3 minutes. Make it shorter with Start and End.")
        }
        return row
    }

    private func follow(_ item: VideoItem, _ isOn: Bool) {
        let host = host, change = { (isOn: Bool) in
            host.change(refresh: true) { draft in
                guard let index = draft.playlist.firstIndex(where: { $0.id == item.id }) else { return }
                draft.playlist[index].followsFigure = isOn
                // Only to see the clock behind it, like after painting.
                if isOn { draft[clock: item.id.uuidString].isBehind = true }
            }
        }
        guard isOn, MovingFront(URL(fileURLWithPath: item.path), from: item.trimStart, to: item.trimEnd) == nil else { return change(isOn) }
        MovingFrontJob.shared.start(item) { outcome in
            switch outcome {
            case .done:
                change(true)
                host.setStatus(L("Ready: the clock now follows every movement"))
            case .nothing: host.setStatus(L("Nothing clear to follow in this video"))
            case .failed: host.setStatus(L("That did not work. Is there still room on your disk?"))
            case .cancelled: break
            }
            host.change(refresh: true) { _ in }
        }
        host.change(refresh: true) { _ in }
    }

    /// The wallpaper that can be painted in `FrontEditor`: an own photo or a video.
    private var paintable: (url: URL, video: VideoItem?)? {
        if let movie = shownContent.movie { return (URL(fileURLWithPath: movie.path), movie) }
        if let item = host.pickedVideo, item.isPhoto, item.fileExists { return (URL(fileURLWithPath: item.path), nil) }
        return nil
    }

    private func frontEditButton() -> NSButton? {
        guard paintable != nil else { return nil }
        let button = Form.button("frontEdit", L("Adjust…")) { [weak self] _ in self?.openFrontEditor() }
        button.controlSize = .small
        button.font = Look.heading(11, .semibold)
        button.toolTip = L("Paint yourself what stands in front of the clock")
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }

    func openFrontEditor() {
        guard let (url, video) = paintable, let window = host.window else { return }
        let screen = CGSize(width: screenShape * 1000, height: 1000)
        FrontEditor.open(url, video: video, clock: host.clock, screen: screen, fit: shownContent.fit, on: window) { [weak self] in
            // Painted to stand behind it: then the clock should, like the editor showed.
            guard let self else { return }
            if self.host.clock.isBehind { self.host.change(refresh: true) { _ in } } else { self.host.changeClock(refresh: true) { $0.isBehind = true } }
        }
    }

    /// The wallpapers in which something to stand behind was found while Velieko is open.
    private var foundFronts: Set<String> = []

    /// The user's own desktop picture, looked up at most every 30 seconds.
    private var ownImage: NSImage?
    private var ownAsked = Date.distantPast

    var shownContent: WallpaperSettings.Content {
        host.draft.fitted(host.draft.content(of: host.picked) ?? host.draft.mainContent, host.picked, at: host.place)
    }

    /// Zoomed or moved in the preview: for this wallpaper, in this place.
    private func setFit(_ fit: WallpaperFit) {
        guard host.isPlaceOn, host.draft.choice(at: host.place) == host.picked else { return }
        host.change { [host] in $0.setFit(fit, host.picked, at: host.place) }
    }

    /// Whether the wallpaper in the preview has something to stand behind.
    func checkFront(_ show: @escaping (Bool, String) -> Void) {
        func tell(_ front: PhotoLayers.Front) {
            switch front {
            case .figure: show(true, L("Behind the figure"))
            case .landscape: show(true, L("Behind the landscape"))
            case .own: show(true, L("Behind your own foreground"))
            case .nothing: show(false, L("Nothing clear to stand behind"))
            }
        }
        if shownContent.movie?.movingFront != nil { return show(true, L("Behind the figure")) }
        show(false, L("Looking what is in front…"))
        if let movie = shownContent.movie {
            VideoSky.front(of: URL(fileURLWithPath: movie.path), from: movie.trimStart, to: movie.trimEnd, tell)
        } else if let item = host.pickedVideo, item.isPhoto, item.fileExists {
            PhotoLayers.front(of: URL(fileURLWithPath: item.path), tell)
        } else {
            tell(.nothing)
        }
    }

    func icon(_ id: String, _ symbol: String, _ title: String, _ action: @escaping (NSControl) -> Void) -> NSButton {
        let button = Form.button(id, "", action)
        button.isBordered = false
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        button.contentTintColor = .quiet
        // Only a picture: the name in front of what it does.
        button.toolTip = [title, button.toolTip].compactMap { $0 }.joined(separator: "\n")
        button.setAccessibilityLabel(title)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }

    func title(_ string: String) -> NSTextField {
        let label = Form.heading(string, 17)
        label.toolTip = string
        return label
    }

    private func edit(_ item: VideoItem, _ change: @escaping (inout VideoItem) -> Void) {
        host.change { draft in
            guard let index = draft.playlist.firstIndex(where: { $0.id == item.id }) else { return }
            change(&draft.playlist[index])
        }
    }

    private let percent = { (value: Double) -> String in value == 0 ? L("Off") : "\(Int((value * 100).rounded()))%" }

    /// By time of day: when this one comes. Only for those that take turns.
    private func whenRow(_ item: VideoItem) -> NSView? {
        let draft = host.draft
        guard host.canTakeTurns, draft.rotationEnabled, draft.rotationByDayPart || draft.rotationAtTimes, !draft.skipped.contains(item.id) else { return nil }
        if draft.rotationAtTimes {
            let times = TimeTable.choices, own = TimeTable.minute(of: item, in: draft.turns)
            let row = Form.menu("startTime", L("From"), times.map(TimeTable.label),
                                selected: times.firstIndex(of: own / TimeTable.step * TimeTable.step) ?? 0) { [weak self] index in
                self?.edit(item) { $0.startMinute = times[index] }
            }
            return row
        }
        let choices = DayChoice.allCases
        let row = Form.menu("when", L("When"), choices.map(\.label), selected: choices.firstIndex(of: item.when) ?? 0) { [weak self] index in
            self?.edit(item) { $0.when = choices[index] }
        }
        return row
    }

    private func photoOptions(_ item: VideoItem) -> [NSView] {
        let effects = TemplateAnimation.forPhotos, percent = percent
        let amount = Form.slider("amount", L("Amount"), 0.2...2, item.amount, shown: percent(item.amount)) { [weak self] raw in
            let value = (raw * 20).rounded() / 20
            self?.edit(item) { $0.amount = value }
            return percent(value)
        }
        amount.slider.isEnabled = item.effect != .none
        let effect = Form.menu("effect", L("Effect"), effects.map(\.label), selected: effects.firstIndex(of: item.effect) ?? 0) { [weak self, weak slider = amount.slider] index in
            slider?.isEnabled = effects[index] != .none
            self?.edit(item) { $0.effect = effects[index] }
        }
        let zoom = Form.toggle("zooms", L("Moves slowly"), item.zooms) { [weak self] control in
            self?.edit(item) { $0.zooms = control.state == .on }
        }
        let depth = Form.toggle("depth", L("3D: moves with the mouse"), item.depth) { [weak self] control in
            self?.edit(item) { $0.depth = control.state == .on }
        }
        depth.insertArrangedSubview(DepthHelp.button(), at: 1)
        return [effect, amount.row, zoom, depth]
    }

    /// "0.75×", in Dutch "0,75×".
    static func times(_ value: Double) -> String {
        String(format: "%g×", locale: Locale(identifier: VideoStore.shared.settings.language.code), (value * 100).rounded() / 100)
    }

    private func videoOptions(_ item: VideoItem, _ subtitle: NSTextField) -> [NSView] {
        // Weak, or the sliders would keep this tab and its video alive.
        let edit = { [weak self] (change: @escaping (inout VideoItem) -> Void) in _ = self?.edit(item, change) }
        let percent = percent

        let volume = Form.slider("volume", L("Volume"), 0...1, item.volume, shown: percent(item.volume)) { [weak self] raw in
            let value = raw < 0.01 ? 0 : raw
            self?.host.isListening = value > 0
            edit { $0.volume = value }
            return percent(value)
        }
        loadDuration(of: item) { [weak subtitle] seconds in if seconds > 1 { subtitle?.stringValue = L("Video · %@", Self.time(seconds)) } }
        return [volume.row]
    }

    private func fineOptions(_ item: VideoItem) -> [NSView] {
        let edit = { [weak self] (change: @escaping (inout VideoItem) -> Void) in _ = self?.edit(item, change) }
        let times = Self.times
        let speed = Form.slider("speed", L("Speed"), 0.25...2, item.speed, shown: times(item.speed)) { raw in
            let value = (raw * 20).rounded() / 20
            edit { $0.speed = value }
            return times(value)
        }

        // Start and end keep at least a second between them.
        weak var endSlider: NSSlider?
        weak var startSlider: NSSlider?
        let start = Form.slider("start", L("Start"), 0...1, 0, shown: "0:00") { raw in
            let limit = max(0, (endSlider?.doubleValue ?? raw) - 1)
            let value = min(raw, limit)
            if value != raw { startSlider?.doubleValue = value }
            edit { $0.trimStart = value }
            return Self.time(value)
        }
        let end = Form.slider("end", L("End"), 0...1, 1, shown: "0:00") { raw in
            guard let slider = endSlider else { return "" }
            let value = min(max(raw, (startSlider?.doubleValue ?? 0) + 1), slider.maxValue)
            if value != raw { slider.doubleValue = value }
            edit { $0.trimEnd = value >= slider.maxValue - 0.05 ? 0 : value }
            return Self.time(value)
        }
        startSlider = start.slider
        endSlider = end.slider
        start.slider.isEnabled = false
        end.slider.isEnabled = false
        loadDuration(of: item) { [weak startLabel = start.label, weak endLabel = end.label] seconds in
            guard let startSlider, let endSlider, seconds > 1 else { return }
            startSlider.maxValue = seconds
            endSlider.maxValue = seconds
            startSlider.doubleValue = item.trimStart
            endSlider.doubleValue = item.trimEnd > 0 ? item.trimEnd : seconds
            startLabel?.stringValue = Self.time(startSlider.doubleValue)
            endLabel?.stringValue = Self.time(endSlider.doubleValue)
            startSlider.isEnabled = true
            endSlider.isEnabled = true
        }

        return [speed.row, start.row, end.row, Form.note(L("Start and end choose the part that plays, over and over. Your own file is not changed."))]
    }

    private func loadDuration(of item: VideoItem, _ completion: @escaping (Double) -> Void) {
        if let known = durations[item.id] { return completion(known) }
        Task { @MainActor [weak self] in
            let seconds = (try? await AVURLAsset(url: URL(fileURLWithPath: item.path)).load(.duration)).map(CMTimeGetSeconds) ?? 0
            guard seconds.isFinite else { return }
            self?.durations[item.id] = seconds
            completion(seconds)
        }
    }

    private static func time(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

/// How far the work is, how long it still takes, and a way to stop it.
final class MovingFrontRow: NSStackView {
    private let bar = NSProgressIndicator(), label = Form.text("", size: 11, secondary: true)

    init() {
        super.init(frame: .zero)
        (bar.isIndeterminate, bar.minValue, bar.maxValue, bar.controlSize) = (false, 0, 1, .small)
        bar.setAccessibilityLabel(L("Follow a figure that moves"))
        bar.identifier = NSUserInterfaceItemIdentifier("followProgress")
        let cancel = Form.button("followCancel", L("Cancel")) { _ in MovingFrontJob.shared.cancel() }
        cancel.controlSize = .small
        cancel.font = Look.font(11)
        cancel.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.widthAnchor.constraint(greaterThanOrEqualToConstant: 96).isActive = true
        [bar, label, cancel].forEach(addArrangedSubview)
        // As high as the switch it stands in for, so nothing below it moves.
        heightAnchor.constraint(equalToConstant: 18).isActive = true
        spacing = 8
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: MovingFrontJob.changed, object: nil)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func refresh() {
        let job = MovingFrontJob.shared
        bar.doubleValue = job.progress
        label.stringValue = Self.text(job.left)
    }

    static func text(_ left: Double?) -> String {
        guard let left, left.isFinite else { return L("Looking at every picture…") }
        return left > 90 ? L("About %d minutes left", Int((left / 60).rounded(.up))) : L("About %d seconds left", max(5, Int((left / 5).rounded(.up)) * 5))
    }
}
