import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// The app's window: three tabs and one Save button.
///
/// Everything about the wallpaper is changed in `draft` first and shown in the
/// preview. Only `save()` copies it to the store, which changes the desktop.
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    enum Tab: Int, CaseIterable {
        case wallpaper, look, settings

        var title: String {
            switch self {
            case .wallpaper: return L("Wallpaper")
            case .look: return L("Look")
            case .settings: return L("Settings")
            }
        }
    }

    let store = VideoStore.shared
    private(set) var draft = VideoStore.shared.settings
    /// What `draft` started from; a difference means there is something to save.
    private var base = VideoStore.shared.settings
    /// Also when saving failed: then Save stays there to try again.
    var hasChanges: Bool { !base.hasSameWallpaper(as: draft) || !store.isSaved }

    /// The place you are picking a wallpaper for. Every place has one.
    private(set) var place = Place.all[0]
    /// The wallpaper in the preview, as in `WallpaperSettings.Choice`.
    private(set) var picked = VideoStore.shared.settings.firstChoice
    var pickedVideo: VideoItem? { draft.playlist.first { $0.id.uuidString == picked } }
    /// Velieko shows something in this place.
    var isPlaceOn: Bool { draft.choice(at: place) != nil }
    /// Only the desktop can switch between wallpapers by itself.
    var canTakeTurns: Bool { place == Place.all.first }

    /// The preview plays its sound; the desktop is quiet meanwhile.
    var isListening = false {
        didSet {
            guard isListening != oldValue else { return }
            onListening?(isListening)
            wallpaperTab?.refreshPreview()
        }
    }

    /// Hidden test hook (`--auto-confirm`): no questions, save right away.
    var autoConfirmShares = false
    /// A wallpaper was saved, so a hidden wallpaper reappears.
    var onWallpaperChosen: (() -> Void)?
    var onListening: ((Bool) -> Void)?
    var onLanguageChanged: (() -> Void)?
    /// The window was closed; the app keeps running.
    var onClosed: (() -> Void)?
    private let onRefresh: () -> Void
    /// The update button under About Velieko was pressed.
    var onUpdate: () -> Void = {}

    private(set) var tab = Tab.wallpaper
    private var tabs: NSSegmentedControl!
    private var wallpaperTab: WallpaperTab!
    private var lookTab: LookTab!
    private var settingsTab: SettingsTab!
    private var tabViews: [NSView] { [wallpaperTab, lookTab, settingsTab] }
    private var betaBox: NSBox!
    private var statusLabel: NSTextField!
    private var changedLabel: NSTextField!
    private var cancelButton: NSButton!
    private var saveButton: NSButton!
    /// The family's small "buy us a coffee" link; out of the way while something is not saved yet.
    private var coffeeNote: NSView!
    private let background = ThemedDocumentView()
    /// Snow, stars and so on; `nil` when the look has none.
    private var effectView: ParticleView?
    private var shownEffect = UILook.Effect.none
    private var page: NSView?
    private var refreshScheduled = false
    private var isOpening = false
    private var statusTimer: Timer?
    private var pauseText = ""
    private var lookTimer: Timer?
    private var beforeSurprise: (UITheme, UILook)?
    private var onColour: ((NSColor) -> Void)?
    private var mood: WallpaperMood?
    private var moodWanted: String?
    #if DEBUG
    var waitsForMoodForTest: Bool { moodWanted != nil }
    var moodForTest: String? { mood?.choice }
    #endif
    private(set) var problems: [String: String] = [:]

    init(onRefresh: @escaping () -> Void) {
        self.onRefresh = onRefresh
        let room = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1280, height: 800)
        let size = NSSize(width: min(960, room.width - 40), height: min(740, room.height - 60))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false
        )
        window.title = AppInfo.name + " Beta" // still being worked on
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden // the page has its own, next to the tabs
        // Only there to give the top of the window the height of the tabs.
        window.toolbar = NSToolbar()
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = true
        window.contentMinSize = NSSize(width: 880, height: 620)
        window.center()
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        let drop = DropView(frame: NSRect(origin: .zero, size: size))
        drop.autoresizingMask = [.width, .height]
        drop.onDrop = { [weak self] in self?.handleDroppedFiles($0) }
        window.contentView = drop
        background.translatesAutoresizingMaskIntoConstraints = false
        background.isTransparent = true
        drop.addSubview(background)
        background.pin(to: drop)
        prepareLook()
        buildPage()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Whether this Mac could show a moving lock screen when last looked at.
    private var couldMove = SystemVideoController.isPossible

    func show(_ tab: Tab? = nil) {
        // Someone followed the advice to pick a moving wallpaper in System
        // Settings: now the lock screen can move, so apply it again.
        let canMove = SystemVideoController.isPossible
        if canMove, !couldMove { scheduleRefresh() }
        couldMove = canMove
        isOpening = true
        select(tab ?? self.tab)
        isOpening = false
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        applyTheme()
        refreshActivity()
    }

    // MARK: - Building

    /// Made again when the language changes.
    private func buildPage() {
        guard let content = window?.contentView else { return }
        page?.removeFromSuperview()
        isListening = false

        tabs = NSSegmentedControl(labels: Tab.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
        tabs.segmentStyle = .automatic
        tabs.controlSize = .large
        tabs.font = Look.font(13)
        tabs.selectedSegment = tab.rawValue
        tabs.onUse("tabs") { [weak self] control in
            self?.select(Tab(rawValue: (control as! NSSegmentedControl).selectedSegment) ?? .wallpaper)
        }

        statusLabel = Form.text("", size: 12, secondary: true)
        changedLabel = Form.text(L("Not saved yet"), size: 12, weight: .medium)
        changedLabel.textColor = .systemOrange
        changedLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        cancelButton = Form.button("cancel", L("Cancel")) { [weak self] _ in self?.cancel() }
        cancelButton.keyEquivalent = "\u{1b}"
        saveButton = Form.button("save", L("Save")) { [weak self] _ in self?.save() }
        saveButton.keyEquivalent = "\r"
        [cancelButton, saveButton].forEach {
            $0.controlSize = .large
            $0.widthAnchor.constraint(greaterThanOrEqualToConstant: 92).isActive = true
        }
        let coffee = NSHostingView(rootView: CoffeeNote(dutch: store.settings.language.code == "nl"))
        coffee.identifier = NSUserInterfaceItemIdentifier("coffeeNote")
        coffee.setContentHuggingPriority(.required, for: .horizontal)
        coffee.setContentCompressionResistancePriority(.required, for: .horizontal)
        coffeeNote = coffee
        let footer = Form.row([statusLabel, Form.spacer(), coffee, changedLabel, cancelButton, saveButton])
        footer.heightAnchor.constraint(equalToConstant: 32).isActive = true

        wallpaperTab = WallpaperTab(host: self)
        lookTab = LookTab(host: self)
        settingsTab = SettingsTab(host: self)

        let beta = Form.text("Beta", size: 10, weight: .semibold)
        beta.translatesAutoresizingMaskIntoConstraints = false
        betaBox = NSBox()
        betaBox.boxType = .custom
        betaBox.borderWidth = 0
        betaBox.cornerRadius = 5
        betaBox.contentViewMargins = .zero
        betaBox.contentView?.addSubview(beta)
        let magnifier = Form.button("searchButton", "") { [weak self] _ in self?.search() }
        magnifier.isBordered = false
        magnifier.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
        magnifier.toolTip = L("Search (⌘F)")
        magnifier.setAccessibilityLabel(L("Search"))
        magnifier.translatesAutoresizingMaskIntoConstraints = false
        let name = Form.row([Form.text(AppInfo.name, size: 13, weight: .semibold), betaBox])
        name.spacing = 7
        name.translatesAutoresizingMaskIntoConstraints = false

        let page = NSView()
        page.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(page)
        if shownEffect == .snow, let effectView { content.addSubview(effectView, positioned: .above, relativeTo: page); effectView.pin(to: content) }
        page.pin(to: content)
        self.page = page
        tabs.translatesAutoresizingMaskIntoConstraints = false
        footer.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(tabs)
        page.addSubview(name)
        page.addSubview(magnifier)
        page.addSubview(footer)
        NSLayoutConstraint.activate([
            tabs.centerYAnchor.constraint(equalTo: page.topAnchor, constant: 26),
            name.centerYAnchor.constraint(equalTo: tabs.centerYAnchor),
            magnifier.centerYAnchor.constraint(equalTo: tabs.centerYAnchor),
            magnifier.trailingAnchor.constraint(equalTo: page.trailingAnchor, constant: -20),
            magnifier.widthAnchor.constraint(equalToConstant: 28),
            magnifier.heightAnchor.constraint(equalToConstant: 28),
            name.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 86),
            beta.leadingAnchor.constraint(equalTo: betaBox.leadingAnchor, constant: 3),
            beta.trailingAnchor.constraint(equalTo: betaBox.trailingAnchor, constant: -3),
            beta.topAnchor.constraint(equalTo: betaBox.topAnchor, constant: 1),
            beta.bottomAnchor.constraint(equalTo: betaBox.bottomAnchor, constant: -2),
            tabs.centerXAnchor.constraint(equalTo: page.centerXAnchor),
            footer.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 20),
            footer.trailingAnchor.constraint(equalTo: page.trailingAnchor, constant: -20),
            footer.bottomAnchor.constraint(equalTo: page.bottomAnchor, constant: -14)
        ])
        for view in tabViews {
            view.translatesAutoresizingMaskIntoConstraints = false
            page.addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: page.topAnchor, constant: 58),
                view.leadingAnchor.constraint(equalTo: page.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: page.trailingAnchor),
                view.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12)
            ])
        }
        select(tab)
        applyTheme()
    }

    private func select(_ tab: Tab) {
        self.tab = tab
        tabs.selectedSegment = tab.rawValue
        for (index, view) in tabViews.enumerated() { view.isHidden = index != tab.rawValue }
        refresh()
        refreshActivity()
    }

    /// Only the visible tab is kept up to date, and nothing while the window is
    /// closed: most of the time the app runs without it.
    private func refresh() {
        guard window?.isVisible == true || isOpening else { return }
        switch tab {
        case .wallpaper: wallpaperTab.refresh()
        case .look: lookTab.refresh()
        case .settings: settingsTab.refresh()
        }
        followWallpaper()
        refreshFooter()
    }

    private func refreshFooter() {
        let changed = hasChanges
        changedLabel.isHidden = !changed
        coffeeNote.isHidden = changed
        cancelButton.isHidden = !changed
        saveButton.isEnabled = changed
        saveButton.isHidden = !changed && tab != .wallpaper
        colourSaveButton()
    }

    func languageChanged() {
        Translations.use(store.settings.language)
        buildPage()
        onLanguageChanged?()
    }

    // MARK: - Search

    private(set) var searchSheet: SearchSheet?

    /// ⌘F: find a wallpaper or an option.
    func search() {
        guard let window, window.attachedSheet == nil else { return }
        let sheet = SearchSheet(draft) { [weak self] hit in
            guard let self, let sheet = self.searchSheet else { return }
            self.searchSheet = nil
            window.endSheet(sheet.window)
            if let hit { self.open(hit) }
        }
        searchSheet = sheet
        window.beginSheet(sheet.window)
    }

    /// Goes to a search result and lights it up. A wallpaper is only picked in the preview; an option is not changed.
    func open(_ hit: SearchHit) {
        switch hit.jump {
        case .wallpaper(let choice):
            wallpaperTab.open(nil)
            select(.wallpaper)
            choose(choice)
            // After the sheet is gone and the page is laid out.
            DispatchQueue.main.async { [weak self] in self?.wallpaperTab.card(of: choice).map { self?.light($0) } }
        case .option(let tab, let id, let clock):
            if tab == .wallpaper {
                // Only the desktop has options; the lock screen and screen saver just show a wallpaper.
                if !canTakeTurns, let main = Place.all.first {
                    isListening = false
                    place = main
                    picked = draft.choice(at: main) ?? picked
                }
                wallpaperTab.open(clock)
            }
            select(tab)
            if tab == .settings, option(id) == nil { settingsTab.showMore() }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let found = self.option(id) { return self.light(found) }
                // Not there now: show the switch that brings it back, or say what it belongs to.
                if tab == .wallpaper, !self.isPlaceOn { return self.option("placeOn").map(self.light) ?? () }
                if clock != nil { return self.option("clock").map(self.light) ?? () }
                if let hint = hit.hint { self.setStatus(hint) }
            }
        }
    }

    private func option(_ id: String) -> NSView? {
        window?.contentView?.all(NSView.self).first { $0.identifier?.rawValue == id && !$0.isHiddenOrHasHiddenAncestor }
    }

    /// The whole line of an option, with its name; a button by itself.
    private func light(_ view: NSView) {
        let isButton = view is NSButton && !(view is NSPopUpButton) && !(view is SwatchButton) || view.identifier?.rawValue == "placeOn"
        let line = !isButton && view is NSControl ? (view.superview as? NSStackView) ?? view : view
        window?.layoutIfNeeded()
        line.scrollToVisible(line.bounds.insetBy(dx: 0, dy: -50))
        SpotView.show(on: line)
    }

    // MARK: - Draft, Save and Cancel

    /// Changes the draft. `refresh` also rebuilds the options on screen; leave
    /// it out for a control that already shows its new value.
    func change(refresh: Bool = false, _ edit: (inout WallpaperSettings) -> Void) {
        edit(&draft)
        draft.fillStartTimes() // one that takes part again gets a time of its own
        if refresh {
            // After the click: rebuilding during it would remove the clicked control.
            DispatchQueue.main.async { [weak self] in self?.refresh() }
        } else {
            wallpaperTab.valuesChanged()
        }
        refreshFooter()
    }

    /// The clock on the wallpaper in the preview.
    var clock: ClockStyle { draft[clock: picked] }

    func changeClock(refresh: Bool = false, _ edit: (inout ClockStyle) -> Void) {
        change(refresh: refresh) { [picked] in edit(&$0[clock: picked]) }
    }

    /// Shows a wallpaper in the preview and gives it to the current place.
    func choose(_ choice: String) {
        guard draft.content(of: choice) != nil else { return }
        isListening = false
        picked = choice
        draft.set(choice, at: place)
        if canTakeTurns, draft.rotationEnabled {
            if let video = pickedVideo { draft.skipped.remove(video.id) } else { draft.rotationEnabled = false }
        }
        refresh()
    }

    func edit(_ place: Place) {
        isListening = false
        self.place = place
        picked = draft.choice(at: place) ?? picked
        DispatchQueue.main.async { [weak self] in self?.refresh() }
    }

    func setPlaceOn(_ isOn: Bool) {
        isListening = false
        change(refresh: true) { [place, picked] in $0.set(isOn ? picked : nil, at: place) }
    }

    /// From the lock screen panel: the same as the option under Settings.
    func setLiveLockScreen(_ moves: Bool) {
        store.update { $0.liveLockScreen = moves }
        setStatus(moves ? L("The lock screen moves after a moment") : L("The lock screen shows a still picture"))
        scheduleRefresh()
    }

    func useEverywhere() {
        change(refresh: true) { [picked, place] draft in
            // The same part of it as here; every place can still get its own.
            let fit = draft.fit(picked, at: place)
            Place.all.forEach {
                draft.set(picked, at: $0)
                draft.setFit(fit, picked, at: $0)
            }
        }
    }

    func setTakesTurns(_ isOn: Bool) {
        change(refresh: true) { draft in
            draft.rotationEnabled = isOn
            // Templates don't take turns, so begin with one that does.
            if isOn, draft.mode != .video || !draft.onDesktop, let first = draft.turns.first ?? draft.playlist.first {
                draft.set(first.id.uuidString, at: Place.all[0])
            }
            if isOn { draft.spreadTurns() }
        }
        picked = draft.choice(at: place) ?? picked
    }

    func setTakesTurns(_ item: VideoItem, _ isOn: Bool) {
        change(refresh: true) { if isOn { $0.skipped.remove(item.id) } else { $0.skipped.insert(item.id) } }
    }

    static let shortcutTipKey = "shortcutTipShown"
    /// Set on the very first start only: users of an earlier version keep their own choice.
    static let offerLoginKey = "offerOpenAtLogin"

    func save() {
        guard hasChanges else { return }
        setProblem(nil, about: "settings") // a notice about damaged settings has been seen
        isListening = false
        store.update { $0.takeWallpaper(from: draft) }
        let newSaver = draft.useAsScreenSaver && !base.useAsScreenSaver
        discardDraft()
        onWallpaperChosen?()
        guard store.isSaved else {
            // It is shown now, but would be gone after a restart: never say "Saved".
            setStatus(L("This could not be saved, so it is gone after a restart. Is the disk full? Make room and save again."))
            NSSound.beep()
            scheduleRefresh()
            return
        }
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: Self.offerLoginKey), store.settings.target != .none {
            // A wallpaper that is gone after a restart looks broken: from the first save on, Velieko opens at login.
            defaults.removeObject(forKey: Self.offerLoginKey)
            if !LaunchAtLogin.isEnabled {
                LaunchAtLogin.setEnabled(true)
                setStatus(L("Saved. Velieko now also opens when you log in, so your wallpaper stays. You can turn that off under Settings."))
                scheduleRefresh()
                return
            }
        }
        if newSaver && ScreenSaverSettings.idleSeconds == 0 {
            setStatus(L("Saved. Your Mac never starts the screen saver; choose a time under Settings."))
        } else if !defaults.bool(forKey: Self.shortcutTipKey) {
            // Once: the quick keys, for who wants to switch without opening this window.
            defaults.set(true, forKey: Self.shortcutTipKey)
            let keys = (HotKeyCenter.pauseShortcut, HotKeyCenter.nextShortcut)
            setStatus(store.settings.showsMenuIcon ? L("Saved. Tip: %@ pauses, %@ shows the next video, also from the menu bar.", keys.0, keys.1)
                      : L("Saved. Tip: %@ pauses, %@ shows the next video.", keys.0, keys.1))
        } else {
            setStatus(L("Saved"))
        }
        scheduleRefresh()
    }

    func cancel() {
        guard hasChanges else { return }
        discardDraft()
        setStatus(L("Changes undone"))
    }

    private func discardDraft() {
        isListening = false
        base = store.settings
        startAgain()
        refresh()
    }

    private func startAgain() {
        draft = base
        picked = base.choice(at: place) ?? base.firstChoice
    }

    /// The store changed outside this window (rotation, shortcut, added video).
    func reloadFromStore() {
        let saved = store.settings
        // The preview follows when it shows what is on the desktop.
        if !Place.all.contains(place) { place = Place.all[0] }
        let followed = picked == base.choice(at: place)
        if hasChanges {
            // Keep what is being edited, only follow added and removed videos and
            // a switch to the next wallpaper.
            func follow(_ settings: inout WallpaperSettings) {
                let follows = settings.mainChoice == base.mainChoice
                settings.playlist = saved.playlist.map { item in settings.playlist.first { $0.id == item.id } ?? item }
                if settings.mode == .video, settings.selectedVideo == nil { settings.mode = .animated }
                if follows { settings.choose(saved.mainChoice) }
                // Changed in Widiko meanwhile.
                settings.followClocks(from: saved, since: base)
                settings.fillStartTimes() // a video added meanwhile
            }
            follow(&draft)
        } else {
            draft = saved
            if followed { picked = saved.choice(at: place) ?? saved.firstChoice }
        }
        base = saved
        if draft.content(of: picked) == nil { picked = draft.firstChoice }
        refresh()
    }

    /// Also in the Dock: changes made there are not saved yet either.
    var isOpen: Bool { window.map { $0.isVisible || $0.isMiniaturized } ?? false }

    /// Runs `action` after asking what to do with unsaved changes.
    func confirmChanges(then action: @escaping () -> Void) {
        guard let window, isOpen else { return action() }
        // Something else is asked already: that comes first, or the changes or the painting would be gone.
        if window.attachedSheet != nil, hasChanges || FrontEditor.isOpen { show(); return NSSound.beep() }
        guard hasChanges else { return action() }
        if window.isMiniaturized { show() }
        let alert = NSAlert()
        alert.messageText = L("Save your changes?")
        alert.informativeText = L("Your wallpaper stays as it is if you don't save.")
        [L("Save"), L("Don't Save"), L("Cancel")].forEach { alert.addButton(withTitle: $0) }
        alert.ask(on: window) { [weak self] response in
            switch response {
            case .alertFirstButtonReturn: self?.save()
            case .alertSecondButtonReturn: self?.discardDraft()
            default: return
            }
            DispatchQueue.main.async(execute: action)
        }
    }

    /// Applies the store after the current click has been handled.
    func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.refreshScheduled = false
            self?.onRefresh()
        }
    }

    // MARK: - Videos

    private enum Added { case known(UUID), new(VideoItem), problem(String) }
    /// One after the other, so two files never get the same name.
    private static var lastImport: Task<Void, Never>?

    /// Videos, photos and GIFs. Checking, copying and converting takes a moment,
    /// so all of it happens in the background.
    func importVideos(_ urls: [URL]) {
        let files = urls.filter { DropView.isVideo($0) || DropView.isPhoto($0) }
        guard !files.isEmpty else { return setStatus(L("No supported video or photo found")) }
        setStatus(L("Adding…"))
        let screen = (window?.screen ?? NSScreen.main)?.frame.size ?? CGSize(width: 16, height: 10)
        let shape = screen.width / max(screen.height, 1)
        let before = Self.lastImport
        Self.lastImport = Task.detached(priority: .userInitiated) { [weak self] in
            await before?.value
            // Read now, after the import before this one has finished: it may have added the same file.
            var known = await MainActor.run { Dictionary(VideoStore.shared.settings.playlist.map { ($0.path, $0.id) }, uniquingKeysWith: { first, _ in first }) }
            var added: [Added] = []
            for url in files {
                // Made from this same file before, but the copy is gone: a new copy in its place belongs to the wallpaper that is there.
                let before = VideoStore.shared.libraryPath(madeFrom: url, evenGone: true)
                var one = await Self.makeReady(url, known, shape)
                if case let .new(item) = one, item.path == before, let id = known[item.path] { one = .known(id) }
                // The same file twice in one go: the second time it is already there.
                if case let .new(item) = one {
                    known[item.path] = item.id
                    VideoStore.shared.remember(item.path, madeFrom: url)
                }
                added.append(one)
            }
            await self?.finishImport(added)
        }
    }

    private static func makeReady(_ url: URL, _ known: [String: UUID], _ shape: Double) async -> Added {
        let store = VideoStore.shared, path = url.standardizedFileURL.path, name = url.lastPathComponent
        if let id = known[path] { return .known(id) }
        if let made = store.libraryPath(madeFrom: url), let id = known[made] { return .known(id) }
        let failed = Added.problem(L("Could not add %@", name))
        // A moving GIF becomes a video; one that stands still, a photo.
        if GIFMovie.isAnimated(url) {
            let stem = WallpaperSharing.sanitizeFileName(url.deletingPathExtension().lastPathComponent)
            let file = WallpaperSharing.temporaryFile(named: stem + ".mov")
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            if GIFMovie.make(from: url, to: file, screenShape: shape) { return store.importVideo(from: file).map(Added.new) ?? failed }
        }
        if DropView.isPhoto(url) { return store.importVideo(from: url).map(Added.new) ?? failed }
        // Some files look like a video but cannot be played by macOS (.mkv, .avi),
        // or only hold sound. Better to say so now than to show a black screen.
        let asset = AVURLAsset(url: url)
        guard (try? await asset.load(.isPlayable)) == true, (try? await asset.loadTracks(withMediaType: .video))?.isEmpty == false else {
            return .problem(L("macOS can't play %@. Use an .mp4 or .mov video.", name))
        }
        if path.hasPrefix(store.importedVideosDirectory().standardizedFileURL.path + "/") { return .new(VideoItem(path: path, name: name)) }
        return store.importVideo(from: url).map(Added.new) ?? failed
    }

    @MainActor private func finishImport(_ added: [Added]) {
        var chosen: UUID?, problem: String?
        for one in added {
            switch one {
            case let .known(id): if store.settings.playlist.contains(where: { $0.id == id }) { chosen = chosen ?? id }
            case let .new(item):
                addToLibrary(item)
                chosen = chosen ?? item.id
            case let .problem(text): problem = text
            }
        }
        if let chosen { present(chosen.uuidString) }
        if let problem { setStatus(problem) }
    }

    /// The library changes right away; what is on the desktop does not.
    func addToLibrary(_ item: VideoItem) {
        store.update { settings in
            // Keep the selection explicit: "the first video" may be another one now.
            settings.selectedVideoID = settings.selectedVideo?.id ?? item.id
            settings.playlist.append(item)
            settings.fillStartTimes()
        }
        reloadFromStore()
    }

    /// Shows something new in the preview, ready to be saved.
    func present(_ choice: String, edited: VideoItem? = nil) {
        if let edited, let index = draft.playlist.firstIndex(where: { $0.id == edited.id }) { draft.playlist[index] = edited }
        choose(choice)
        select(.wallpaper)
        if autoConfirmShares { return save() }
        if hasChanges { setStatus(L("Added. Click Save to use it.")) }
    }

    func handleDroppedFiles(_ urls: [URL]) {
        let videos = urls.filter { DropView.isVideo($0) || DropView.isPhoto($0) }
        if !videos.isEmpty { importVideos(videos) }
        urls.filter(DropView.isPackage).forEach(importPackage)
    }

    func showAddMenu(from view: NSView) {
        popUpMenu([
            (L("Video or photo…"), { [weak self] in self?.chooseFiles() }),
            (L("Link or share code…"), { [weak self] in self?.askForShareText() }),
            (L("Velieko file (.lwp)…"), { [weak self] in self?.choosePackage() })
        ], from: view)
    }

    func chooseFiles() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.message = L("Choose one or more videos or photos")
        panel.allowedContentTypes = [.movie, .video, .image]
        panel.allowsMultipleSelection = true
        panel.ask(on: window) { [weak self] in if $0 == .OK { self?.importVideos(panel.urls) } }
    }

    func askToRename(_ id: UUID) {
        guard let window, window.attachedSheet == nil, let item = store.settings.playlist.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = L("Rename “%@”", item.title)
        alert.informativeText = L("Only the name in Velieko changes, not your own file.")
        let field = NSTextField(string: item.title)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        field.identifier = NSUserInterfaceItemIdentifier("newName")
        field.setAccessibilityLabel(L("Name"))
        field.cell?.isScrollable = true
        alert.accessoryView = field
        alert.addButton(withTitle: L("Rename"))
        alert.addButton(withTitle: L("Cancel"))
        alert.window.initialFirstResponder = field
        alert.ask(on: window) { [weak self] in if $0 == .alertFirstButtonReturn { self?.rename(id, to: field.stringValue) } }
    }

    /// Right away, like removing: a name is not part of the wallpaper, so it does not wait for Save
    /// and what you were changing stays as it is.
    func rename(_ id: UUID, to wanted: String) {
        guard let name = VideoItem.cleanName(wanted) else { return }
        func edit(_ settings: inout WallpaperSettings) {
            guard let index = settings.playlist.firstIndex(where: { $0.id == id }) else { return }
            settings.playlist[index].title = name
        }
        guard store.settings.playlist.first(where: { $0.id == id }).map({ $0.title != name }) == true else { return }
        edit(&draft)
        edit(&base)
        store.update(edit)
        refresh()
        scheduleRefresh()
    }

    func askToRemove(_ item: VideoItem) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = L("Remove “%@”?", item.title)
        alert.informativeText = L("The copy in Velieko is deleted. Your original file stays where it is.")
        alert.addButton(withTitle: L("Remove")).hasDestructiveAction = true
        alert.addButton(withTitle: L("Cancel"))
        alert.ask(on: window) { [weak self] in if $0 == .alertFirstButtonReturn { self?.remove(item) } }
    }

    func remove(_ item: VideoItem) {
        isListening = false
        if hasChanges {
            draft.forget(item)
            if draft.selectedVideoID == item.id { draft.selectedVideoID = store.settings.playlist.first { $0.id != item.id }?.id }
            draft.pinSystemPlaces()
        }
        store.update { settings in
            let wasSelected = settings.selectedVideo?.id == item.id
            settings.playlist.removeAll { $0.id == item.id }
            settings.forget(item)
            if wasSelected { settings.selectedVideoID = settings.playlist.first?.id }
            if settings.playlist.isEmpty { settings.mode = .animated }
            settings.pinSystemPlaces()
        }
        reloadFromStore()
        FrontEdits.forget(URL(fileURLWithPath: item.path))
        if MovingFrontJob.shared.path == item.path { MovingFrontJob.shared.cancel() }
        MovingFront.forget(URL(fileURLWithPath: item.path))
        store.removeFile(for: item)
        scheduleRefresh()
        setStatus(L("Removed"))
    }

    // MARK: - Status

    /// Short message at the bottom of the window.
    func setStatus(_ text: String) {
        statusLabel.stringValue = text
        statusLabel.toolTip = text
        statusTimer?.invalidate()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.showRestingStatus()
        }
    }

    /// Something does not work: stays in view until it is solved (nil).
    func setProblem(_ text: String?, about subject: String) {
        guard problems[subject] != text else { return }
        problems[subject] = text
        if let text { setStatus(text) } else { showRestingStatus() }
    }

    private func showRestingStatus() {
        let problem = problems.sorted { $0.key < $1.key }.first?.value
        statusLabel.stringValue = problem ?? pauseText
        statusLabel.toolTip = problem
    }

    func setPaused(_ text: String) {
        guard text != pauseText else { return }
        pauseText = text
        // A message that was just shown ("Saved") gets its time first.
        if statusTimer?.isValid != true { showRestingStatus() }
    }

    // MARK: - Look

    /// Called when anything about the look was changed.
    func lookChanged() {
        NSApp.appearance = store.settings.uiAppearance.nsAppearance
        applyTheme()
    }

    /// Theme, colours, shapes. Shown right away; written once you stop dragging.
    func changeLook(_ edit: (inout WallpaperSettings) -> Void) {
        let letters = store.settings.uiLook.letters
        store.update(save: false, edit)
        lookTimer?.invalidate()
        let timer = Timer(timeInterval: 0.3, repeats: false) { [weak self] _ in self?.store.save() }
        RunLoop.main.add(timer, forMode: .common)
        lookTimer = timer
        lookChanged()
        if store.settings.uiLook.letters != letters {
            // After this click: every text is made again.
            DispatchQueue.main.async { [weak self] in self?.buildPage() }
        } else {
            lookTab.refresh()
        }
    }

    var canUndoSurprise: Bool { beforeSurprise != nil }

    func surpriseLook() {
        let old = (store.settings.uiTheme, store.settings.uiLook)
        beforeSurprise = beforeSurprise ?? old
        let new = UILook.surprise(old.1)
        changeLook { ($0.uiTheme, $0.uiLook) = new }
    }

    /// Back to how it was before the first surprise.
    func undoSurprise() {
        guard let old = beforeSurprise else { return }
        beforeSurprise = nil
        changeLook { ($0.uiTheme, $0.uiLook) = old }
    }

    func resetLook() {
        beforeSurprise = nil
        changeLook {
            $0.uiTheme = .standard
            $0.uiLook = UILook()
        }
    }

    func pickColour(_ start: NSColor?, _ use: @escaping (NSColor) -> Void) {
        let panel = NSColorPanel.shared
        panel.setTarget(nil) // the first colour is not a choice yet
        panel.showsAlpha = false
        panel.isContinuous = true
        panel.color = start ?? Look.accent
        onColour = use
        panel.setTarget(self)
        panel.setAction(#selector(colourPicked))
        panel.orderFront(nil)
    }

    @objc private func colourPicked(_ panel: NSColorPanel) { onColour?(panel.color) }

    /// What the look takes from the wallpaper in the preview, once it is known.
    private func followWallpaper() {
        let look = store.settings.uiLook, choice = picked
        guard look.background == .wallpaper || look.accent == UILook.wallpaper, mood?.choice != choice, moodWanted != choice else { return }
        moodWanted = choice
        // No picture (a broken or missing file): not the colours of another wallpaper, and later another try.
        let failed = { [weak self] in
            guard let self, self.moodWanted == choice else { return }
            self.moodWanted = nil
            guard self.mood != nil else { return }
            self.mood = nil
            self.applyTheme()
        }
        WallpaperTab.loadPicture(of: choice, draft, failed: failed) { [weak self] image in
            guard let image else { return failed() }
            DispatchQueue.global(qos: .userInitiated).async {
                let mood = WallpaperMood(choice: choice, image: image)
                DispatchQueue.main.async {
                    guard let self, self.moodWanted == choice else { return }
                    self.moodWanted = nil
                    self.mood = mood
                    self.applyTheme()
                }
            }
        }
    }

    private var style: UIThemeStyle { .style(for: store.settings, mood: mood) }

    /// Before anything is built: new controls take their colours and letters from this.
    private func prepareLook() {
        Look.ui = store.settings.uiLook
        Look.accent = style.accent
    }

    func applyTheme() {
        guard let window, let page else { return }
        prepareLook()
        followWallpaper()
        let style = style
        style.applyWindow(to: window, appearance: store.settings.uiAppearance, background: background)
        applySectionStyle(in: page)
        page.all(WallpaperCardView.self).forEach { $0.refreshAppearance() }
        page.all(UIThemeCardView.self).forEach { $0.refreshAppearance() }
        page.all(PlaceButton.self).forEach { $0.refreshAppearance() }
        page.all(AccentSwitch.self).forEach { $0.refreshAppearance() }
        page.all(NSSlider.self).forEach { $0.trackFillColor = Look.accent }
        wallpaperTab.refreshAppearance()
        lookTab.refreshAppearance(themeAccent: UIThemeStyle.style(for: store.settings.uiTheme, appearance: store.settings.uiAppearance).accent)
        betaBox.fillColor = Look.accent.withAlphaComponent(0.25)
        colourSaveButton()
        showEffect(style)
        refreshActivity()
    }

    private func colourSaveButton() {
        let on = saveButton.isEnabled
        saveButton.bezelColor = on ? Look.accent : nil
        var look: [NSAttributedString.Key: Any] = [.font: Look.font(13, .medium)]
        if on { look[.foregroundColor] = Look.onAccent }
        saveButton.attributedTitle = NSAttributedString(string: L("Save"), attributes: look)
    }

    /// Snow falls in front of the page, everything else stays behind it.
    private func showEffect(_ style: UIThemeStyle) {
        var effect = store.settings.uiLook.effect
        if effect == .theme { effect = style.showsSnow ? .snow : style.showsStars ? .stars : .none }
        guard effect != shownEffect, let content = window?.contentView else { return }
        shownEffect = effect
        effectView?.isAnimating = false
        effectView?.removeFromSuperview()
        effectView = nil
        let layer: ParticleLayer
        switch effect {
        case .theme, .none: return
        case .snow: layer = FallingSnowLayer()
        case .stars: layer = StarfieldLayer()
        case .rain: layer = RainLayer()
        case .mist: layer = MistLayer()
        }
        let view = ParticleView(particles: layer)
        if effect == .snow { content.addSubview(view) } else { content.addSubview(view, positioned: .above, relativeTo: background) }
        view.pin(to: content)
        effectView = view
    }

    func applySectionStyle(in view: NSView) {
        let style = style
        view.all(NSBox.self).filter { $0.identifier == Form.sectionID }.forEach { style.apply(to: $0) }
    }

    /// The preview, snow, stars and so on only move while the window can be seen.
    func refreshActivity() {
        guard let window else { return }
        let visible = window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
        let needed = window.isVisible || window.isMiniaturized
        let cameBack = needed && !wallpaperTab.preview.isNeeded
        wallpaperTab.preview.isNeeded = needed
        if cameBack { wallpaperTab.refreshPreview() } // the user's own desktop picture is shown again
        wallpaperTab.preview.isActive = visible && tab == .wallpaper
        if !visible || tab != .wallpaper { isListening = false }
        effectView?.isAnimating = visible && !PauseController.isMotionReduced
    }

    #if DEBUG
    var isEffectMovingForTest: Bool? { effectView?.isAnimating }
    #endif

    var diagnostics: [String: Any] {
        ["tab": "\(tab)", "hasChanges": hasChanges, "listening": isListening, "title": tabs.label(forSegment: 2) ?? "",
         "draftMode": draft.mode.rawValue, "draftTemplate": draft.templateID, "draftVideo": draft.selectedVideo?.name ?? "", "picked": picked, "place": place.label, "places": draft.places(of: picked).map(\.label).sorted(),
         "previewActive": wallpaperTab.preview.isActive, "status": statusLabel.stringValue]
    }

    // MARK: - NSWindowDelegate

    func windowDidChangeOcclusionState(_ notification: Notification) { refreshActivity() }
    func windowDidMiniaturize(_ notification: Notification) { refreshActivity() }
    func windowDidDeminiaturize(_ notification: Notification) { refreshActivity() }
    func windowWillClose(_ notification: Notification) {
        if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.orderOut(nil) }
        DispatchQueue.main.async { [weak self] in self?.refreshActivity(); self?.onClosed?() }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard hasChanges else { return true }
        confirmChanges { [weak self] in self?.window?.close() }
        return false
    }
}

private final class MenuItemWithAction: NSMenuItem {
    private var run: () -> Void = {}

    convenience init(_ title: String, _ run: @escaping () -> Void) {
        self.init(title: title, action: #selector(fire), keyEquivalent: "")
        self.run = run
        target = self
    }

    @objc private func fire() { run() }
}

extension SettingsWindowController {
    func popUpMenu(_ items: [(String, () -> Void)], from view: NSView) {
        let menu = NSMenu()
        items.forEach { menu.addItem(MenuItemWithAction($0.0, $0.1)) }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY + 4 : -4), in: view)
    }
}
