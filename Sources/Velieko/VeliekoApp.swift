import AppKit
import Combine

@main
struct VeliekoApp {
    static func main() {
        if SingleInstance.handOver() { return }
        Migration.run() // before anything reads its files
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // Only in the menu bar: a wallpaper app is not something you switch to.
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

/// Two copies at once (one still in Downloads, one in Applications) would play
/// two wallpapers and both change the lock screen. The second one hands over.
enum SingleInstance {
    static func handOver() -> Bool {
        guard let id = Bundle.main.bundleIdentifier, id == AppInfo.bundleID else { return false }
        let me = ProcessInfo.processInfo.processIdentifier
        guard let other = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .first(where: { $0.processIdentifier != me && !$0.isTerminated }) else { return false }
        // Opened by hand: show the window of the one that runs. At login: just stop.
        if !CommandLine.arguments.contains("--background"), let url = other.bundleURL {
            let done = DispatchSemaphore(value: 0)
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in done.signal() }
            _ = done.wait(timeout: .now() + 3)
        }
        return true
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowController: DesktopWindowController!
    private var settingsWindow: SettingsWindowController!
    private let systemVideo = SystemVideoController()
    private lazy var systemWallpaper = SystemWallpaperController(systemVideo: systemVideo)
    private var appearanceObserver: NSKeyValueObservation?
    private var stillRequest = 0
    /// The lock screen wallpaper whose moving version did not work.
    private var stillLockFor: String?
    private var statusItem: NSStatusItem?
    private var rotationTimer: Timer?
    /// The wallpaper and the time that `rotationTimer` counts for.
    private var rotationKey: String?
    private var dayTimer: Timer?
    private var diagnosticsTimer: Timer?
    private var pendingOpenURLs: [URL] = []
    private var newVersion: Updater.Release?
    private var isUpdating = false
    /// "Check for updates" pressed again while asking: one question to GitHub, one answer.
    private var isChecking = false
    private var backOnline: AnyCancellable?
    private var mayQuit = false
    private var stopSignal: DispatchSourceSignal?
    /// A change of the clock from Widiko that is not shown yet, and whether it has to be saved.
    private var clockChange: Bool?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Hints.appearSooner()
        let safeStart = Recovery.begin()
        // `kill` or `killall Velieko` asks to stop, it is no crash: quit normally, so the next start
        // is not counted as a failed one and the lock screen is put back as on any other quit.
        signal(SIGTERM, SIG_IGN)
        stopSignal = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        stopSignal?.setEventHandler { [weak self] in
            self?.mayQuit = true
            NSApp.terminate(nil)
        }
        stopSignal?.resume()
        VideoStore.shared.saveBackup()
        LaunchAtLogin.updateIfNeeded()
        Translations.use(VideoStore.shared.settings.language)
        // Apply the saved UI appearance before any window is built.
        NSApp.appearance = VideoStore.shared.settings.uiAppearance.nsAppearance
        // Hidden test hook: `--ui-theme standard|blur|frost|space|aurora|…`. Test hooks only exist in debug builds.
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--ui-theme"), i + 1 < CommandLine.arguments.count,
           let theme = UITheme(rawValue: CommandLine.arguments[i + 1]) {
            VideoStore.shared.update { $0.uiTheme = theme }
        }
        #endif

        MovingFront.tidy(keeping: VideoStore.shared.settings.playlist.filter { !$0.isPhoto }.map { URL(fileURLWithPath: $0.path) })
        windowController = DesktopWindowController()
        settingsWindow = SettingsWindowController(onRefresh: { [weak self] in self?.applySettings() })
        settingsWindow.onUpdate = { [weak self] in self?.updateFromSettings() }
        settingsWindow.onWallpaperChosen = { [weak self] in
            self?.stillLockFor = nil // saved again: the moving lock screen gets another try
            self?.windowController.unhide()
        }
        settingsWindow.onListening = { [weak self] in self?.windowController.isPreviewAudible = $0 }
        settingsWindow.onLanguageChanged = { [weak self] in self?.setupMenus() }
        settingsWindow.onClosed = { [weak self] in self?.tellAboutMenuBar() }
        VideoOptimizer.shared.onReady = { [weak self] in self?.windowController.refresh() }
        VideoOptimizer.shared.onStatus = { [weak self] text in self?.settingsWindow.setStatus(text) }
        systemVideo.isLocked = { PauseController.shared.isCovered }
        systemVideo.onProblem = { [weak self] text in self?.settingsWindow.setProblem(text, about: "system") }
        systemVideo.onStatus = { [weak self] text in self?.settingsWindow.setStatus(text) }
        // The moving lock screen does not work here: a still picture instead of
        // whatever was there, until another wallpaper is chosen for it.
        systemVideo.onGaveUp = { [weak self] in
            guard let self else { return }
            let s = VideoStore.shared.settings
            guard s.onLock, s.liveLockScreen, self.stillLockFor != s.choice(at: .lock) else { return }
            self.stillLockFor = s.choice(at: .lock)
            self.applyLockScreen(s)
            self.settingsWindow.setProblem(L("The moving lock screen did not work, so it shows a still picture. Velieko tries again the next time you save."), about: "system")
        }
        // Themes follow the Mac when "System" is selected.
        appearanceObserver = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { self?.settingsWindow.applyTheme() }
        }
        #if DEBUG
        settingsWindow.autoConfirmShares = CommandLine.arguments.contains("--auto-confirm")
        #endif
        windowController.setProblemHandler { [weak self] text in
            self?.settingsWindow.setProblem(text, about: "desktop")
        }

        // Smart pause: freeze/resume the wallpaper views when the state changes.
        PauseController.shared.onChange = { [weak self] paused, _ in
            // Also takes over "muted"; nothing is rebuilt when only that changed.
            self?.windowController.refresh()
            self?.windowController.setPaused(paused)
            self?.updateStatusMenuItem()
        }
        // Snow and the like in the window stand still as soon as "Reduce motion" is turned on.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.settingsWindow.refreshActivity()
        }
        PauseController.shared.onReturn = { [weak self] in self?.screenReturned() }
        PauseController.shared.start()

        // Global hotkeys.
        HotKeyCenter.shared.onAction = { [weak self] action in
            switch action {
            case HotKeyCenter.togglePause: self?.togglePause()
            case HotKeyCenter.nextVideo: self?.stepVideo(forward: true)
            case HotKeyCenter.previousVideo: self?.stepVideo(forward: false)
            default: break
            }
        }
        HotKeyCenter.shared.register()

        setupMenus()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        // The time can jump: after sleep, or when the clock is changed.
        for (center, name) in [(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
                               (.default, .NSSystemClockDidChange), (.default, .NSSystemTimeZoneDidChange)] {
            center.addObserver(self, selector: #selector(checkTime), name: name, object: nil)
        }
        for (name, action) in [(Widiko.ask, #selector(widikoAsks)), (Widiko.change, #selector(widikoChangesClock))] {
            DistributedNotificationCenter.default().addObserver(self, selector: action, name: name, object: nil, suspensionBehavior: .deliverImmediately)
        }
        Widiko.answer()
        // Nuviko can see Velieko and give it the same style as the other apps.
        let linked = AppInfo.isRealHome && !CommandLine.arguments.contains("--self-test")
        NuvikoLink.start(isOn: linked, features: [VeliekoLink.feature], theme: { VideoStore.shared.settings.uiTheme.rawValue }) { [weak self] name in
            guard let self, let theme = UITheme(rawValue: name) else { return false }
            self.settingsWindow.changeLook { $0.uiTheme = theme; $0.uiLook.followTheme() }
            return true
        }
        // Dockiko can switch the wallpaper, and colour its theme like the wallpaper.
        VeliekoLink.start(isOn: !CommandLine.arguments.contains("--self-test"), current: { let s = VideoStore.shared.settings; return s.onDesktop ? s.mainContent : nil }) { [weak self] command in
            switch command {
            case .next: self?.stepVideo(forward: true)
            case .previous: self?.stepVideo(forward: false)
            case .pause: self?.togglePause()
            }
        }
        // Once, at the third start: the other apps of the family, and Nuviko that installs them.
        NuvikoFamily.start(isOn: linked, dutch: { let language = VideoStore.shared.settings.language; return language == .dutch || (language == .system && NuvikoFamily.isDutchMac) })
        applySettings()
        if safeStart {
            settingsWindow.setStatus(L("Velieko stopped unexpectedly a few times, so it started with a simple wallpaper. Choose yours again."))
        } else if VideoStore.shared.restoredFromBackup {
            // Stays until the next Save: also seen when Velieko started hidden at login.
            settingsWindow.setProblem(L("Your settings were damaged and have been restored from a backup."), about: "settings")
        } else if VideoStore.shared.startedFresh {
            settingsWindow.setProblem(L("Your settings were damaged, so Velieko started fresh. Your videos are still in Videos › Velieko."), about: "settings")
        }

        Updater.checkDaily { [weak self] in self?.showUpdate($0) }
        // The app often stays open for weeks.
        let updates = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Updater.checkDaily { self?.showUpdate($0) }
        }
        updates.tolerance = 600
        // Offline at the time: look again as soon as the Mac is online.
        backOnline = NuvikoOnline.shared.$isOnline.removeDuplicates().dropFirst().filter { $0 }.receive(on: RunLoop.main).sink { [weak self] _ in
            Updater.checkDaily { self?.showUpdate($0) }
        }

        // Hidden testing hooks: import videos and/or write diagnostics to a file. Only in debug builds:
        // in the real app nobody can make Velieko write a file somewhere by starting it with an argument.
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--import-video"), i + 1 < CommandLine.arguments.count {
            settingsWindow.importVideos([URL(fileURLWithPath: CommandLine.arguments[i + 1])])
        }
        if let i = CommandLine.arguments.firstIndex(of: "--diagnostics"),
           i + 1 < CommandLine.arguments.count {
            let path = CommandLine.arguments[i + 1]
            writeDiagnostics(to: path)
            diagnosticsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.writeDiagnostics(to: path)
            }
        }

        // Hidden test hook: render the selected template's still frame (the
        // same renderer used for lock-screen frames) to a PNG and exit.
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot-wallpaper"),
           i + 1 < CommandLine.arguments.count {
            var size = NSSize(width: 1920, height: 1080)
            if let si = CommandLine.arguments.firstIndex(of: "--snapshot-size"),
               si + 1 < CommandLine.arguments.count {
                let parts = CommandLine.arguments[si + 1].lowercased().split(separator: "x")
                if parts.count == 2, let w = Double(parts[0]), let h = Double(parts[1]), w > 0, h > 0 {
                    size = NSSize(width: w, height: h)
                }
            }
            let view = WallpaperView(
                frame: NSRect(origin: .zero, size: size),
                template: VideoStore.shared.settings.mainContent.drawn
            )
            if let i = CommandLine.arguments.firstIndex(of: "--snapshot-minute"), i + 1 < CommandLine.arguments.count { view.show(minute: Double(CommandLine.arguments[i + 1])) }
            if let image = view.snapshotImage(size: size),
               let tiff = image.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
            }
            NSApp.terminate(nil)
            return
        }

        // Test hooks for sharing: export, import packages and import share texts.
        runShareHooks()
        #endif

        // Files / URLs the app was launched with (double-clicked .lwp, velieko:// link).
        if !pendingOpenURLs.isEmpty {
            let urls = pendingOpenURLs
            pendingOpenURLs.removeAll()
            processOpenURLs(urls)
        }

        // Test hook: simulate the pause hotkey N seconds after launch (may repeat).
        #if DEBUG
        var argIndex = 0
        let arguments = CommandLine.arguments
        while argIndex < arguments.count {
            if arguments[argIndex] == "--toggle-pause-after",
               argIndex + 1 < arguments.count,
               let delay = Double(arguments[argIndex + 1]) {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.togglePause()
                }
                argIndex += 2
            } else {
                argIndex += 1
            }
        }
        #endif

        // Open the window when the user starts the app, so it is obvious that it
        // opened. `--background` is used at login; `--tab 1` or `2` is a test hook.
        if !CommandLine.arguments.contains("--background") {
            #if DEBUG
            let tab = CommandLine.arguments.firstIndex(of: "--tab").flatMap { Int(CommandLine.arguments[min($0 + 1, CommandLine.arguments.count - 1)]) }
            #else
            let tab: Int? = nil
            #endif
            settingsWindow.show(tab.flatMap(SettingsWindowController.Tab.init) ?? .wallpaper)
            if AppInfo.isRunningFromDownload {
                settingsWindow.setStatus(L("Tip: drag Velieko to Applications so everything keeps working."))
            }
        }

        #if DEBUG
        if CommandLine.arguments.contains("--update-now") {
            Updater.check { [weak self] in if case let .newer(release) = $0 { self?.install(release) } }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--place"), i + 1 < CommandLine.arguments.count, let n = Int(CommandLine.arguments[i + 1]), n < Place.all.count {
            settingsWindow.edit(Place.all[n])
        }
        if CommandLine.arguments.contains("--smallest"), let window = settingsWindow.window { window.setContentSize(window.contentMinSize) }
        // For pictures: presses buttons by their id, one after the other.
        for (index, argument) in CommandLine.arguments.enumerated() where argument == "--press" && index + 1 < CommandLine.arguments.count {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 + Double(index) * 0.3) { [weak self] in
                let wish = CommandLine.arguments[index + 1].split(separator: ":"), all = self?.settingsWindow.window?.contentView
                if wish.count == 2, let part = Int(wish[1]), let control = all?.all(NSSegmentedControl.self).first(where: { $0.identifier?.rawValue == String(wish[0]) }) {
                    control.selectedSegment = part
                    control.sendAction(control.action, to: control.target)
                } else {
                    all?.all(NSButton.self).first { $0.identifier?.rawValue == String(wish[0]) && !$0.isHiddenOrHasHiddenAncestor }?.performClick(nil)
                }
            }
        }
        // For pictures of the lower part of a tab.
        if CommandLine.arguments.contains("--scroll-down") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.settingsWindow.window?.contentView?.all(NSScrollView.self).filter { !$0.isHiddenOrHasHiddenAncestor }.forEach {
                    $0.documentView?.scroll(NSPoint(x: 0, y: 100_000))
                }
            }
        }
        // For pictures: ⌘F with these words, and with --pick the first result.
        if let i = CommandLine.arguments.firstIndex(of: "--search"), i + 1 < CommandLine.arguments.count {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let host = self?.settingsWindow else { return }
                host.search()
                guard let sheet = host.searchSheet else { return }
                sheet.field.stringValue = CommandLine.arguments[i + 1]
                sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
                if CommandLine.arguments.contains("--pick") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { _ = sheet.control(sheet.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))) }
                }
            }
        }
        // For a picture of the wallpapers in the menu bar.
        if CommandLine.arguments.contains("--wallpaper-menu") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.wallpaperMenuForTest?.popUp(positioning: nil, at: NSPoint(x: 200, y: 900), in: nil) }
        }
        if CommandLine.arguments.contains("--about") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.showAbout() } }
        if let i = CommandLine.arguments.firstIndex(of: "--self-test"), i + 1 < CommandLine.arguments.count {
            let path = CommandLine.arguments[i + 1]
            // A timer, not the main queue: the app has to keep processing that queue.
            Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
                guard let self else { return }
                SelfTest(self.settingsWindow).run(report: path)
            }
        }
        #endif
    }

    /// Quitting from the menu first asks about unsaved changes.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // The Mac shuts down or you log out: never hold that up with a question.
        let why = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: 0x7768793F) // 'why?'
        // ⌘Q while painting would throw the painting away: first Done or Cancel.
        if why == nil, !mayQuit, FrontEditor.isOpen { NSSound.beep(); return .terminateCancel }
        guard why == nil, !mayQuit, settingsWindow?.hasChanges == true, settingsWindow.isOpen else { return .terminateNow }
        settingsWindow.show()
        settingsWindow.confirmChanges { [weak self] in
            self?.mayQuit = true
            NSApp.terminate(nil)
        }
        return .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindow.show()
        return true
    }

    /// Handles `.lwp` files, videos and `velieko://` URLs opened from
    /// Finder, Dock, a browser, Mail, AirDrop or the `open` command.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard settingsWindow != nil else {
            pendingOpenURLs.append(contentsOf: urls)
            return
        }
        processOpenURLs(urls)
    }

    private func processOpenURLs(_ urls: [URL]) {
        for url in urls {
            if url.isFileURL {
                if DropView.isPackage(url) {
                    settingsWindow.importPackage(at: url)
                } else if DropView.isVideo(url) || DropView.isPhoto(url) {
                    if settingsWindow.window?.isVisible != true { settingsWindow.show(.wallpaper) }
                    settingsWindow.importVideos([url])
                }
            } else {
                settingsWindow.handleShareText(url.absoluteString)
            }
        }
    }

    #if DEBUG
    /// Hidden test hooks: `--export-share <dir> [--share-video-url <url>]`,
    /// `--import-package <file.lwp>` and `--import-share <text>`.
    private func runShareHooks() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--export-share"), i + 1 < args.count {
            var remoteVideo: String?
            if let j = args.firstIndex(of: "--share-video-url"), j + 1 < args.count {
                remoteVideo = args[j + 1]
            }
            settingsWindow.exportShare(
                to: URL(fileURLWithPath: args[i + 1], isDirectory: true),
                remoteVideoURL: remoteVideo
            )
        }
        for (index, arg) in args.enumerated() where arg == "--import-package" && index + 1 < args.count {
            settingsWindow.importPackage(at: URL(fileURLWithPath: args[index + 1]))
        }
        for (index, arg) in args.enumerated() where arg == "--import-share" && index + 1 < args.count {
            settingsWindow.handleShareText(args[index + 1])
        }
    }
    #endif

    func applicationWillTerminate(_ notification: Notification) {
        Recovery.markHealthy()
        VideoStore.shared.save()
        rotationTimer?.invalidate()
        diagnosticsTimer?.invalidate()
    }

    // MARK: - Menus

    /// Made again when the language changes.
    private func setupMenus() {
        NSApp.mainMenu = mainMenu()
        setupStatusItem()
    }

    /// The icon in the menu bar, or none when it is turned off under Settings.
    private func setupStatusItem() {
        guard VideoStore.shared.settings.showsMenuIcon else {
            guard let item = statusItem else { return }
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
            // Hidden from that menu: nothing would be left to show it again.
            if !windowController.isVisible { windowController.show() }
            return
        }
        let item = statusItem ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Self.waveTemplateIcon()
        item.button?.image?.isTemplate = true
        // A name for VoiceOver, not a tooltip: a tooltip on the menu bar icon could stay hanging in the
        // middle of the screen when another app (such as a cursor app with a window over everything)
        // takes the mouse away before macOS hides it.
        item.button?.toolTip = nil
        item.button?.setAccessibilityLabel(AppInfo.name)
        item.menu = statusMenu()
        statusItem = item
        updateStatusMenuItem()
    }

    /// The first time the window closes: where Velieko is now. Without a Dock icon
    /// someone new could think it stopped. Without the icon there is nothing to point at;
    /// who turned it off has read how to come back.
    private func tellAboutMenuBar() {
        let key = "toldAboutMenuBar"
        guard !UserDefaults.standard.bool(forKey: key), let button = statusItem?.button, button.window != nil else { return }
        UserDefaults.standard.set(true, forKey: key)
        let text = Form.note(L("Velieko keeps playing your wallpaper. Click this icon in the menu bar to open it again."))
        text.textColor = .labelColor
        text.font = Look.font(12)
        let holder = NSView()
        holder.addSubview(text)
        text.pin(to: holder, inset: 12)
        text.widthAnchor.constraint(equalToConstant: 230).isActive = true
        let controller = NSViewController()
        controller.view = holder
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak popover] in popover?.close() }
    }

    /// With the makers of the wallpapers that come with the app, as their licences ask.
    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: Self.credits])
    }

    static var credits: NSAttributedString {
        let font = NSFont.systemFont(ofSize: 11), text = NSMutableAttributedString()
        func add(_ string: String, _ link: String? = nil, bold: Bool = false) {
            var attributes: [NSAttributedString.Key: Any] = [.font: bold ? NSFont.boldSystemFont(ofSize: 11) : font, .foregroundColor: NSColor.labelColor]
            if let link { attributes[.link] = URL(string: link) }
            text.append(NSAttributedString(string: string, attributes: attributes))
        }
        add(L("Wallpapers that come with Velieko") + "\n", bold: true)
        for (name, maker, link, licence) in [
            ("Forest Road", "John Towner", "https://unsplash.com/license", "Unsplash"),
            ("Aurora, Blue Planet", "NASA, Expedition 67-68", "https://www.nasa.gov/nasa-brand-center/images-and-media/", L("NASA media")),
            ("Sunrise Lake", "Glacier National Park (NPS)", "https://commons.wikimedia.org/wiki/File:Sunrise_at_Swiftcurrent_Lake_%2826145798446%29.webm", L("public domain")),
            ("Waterfall", "Leonhard Lenz", "https://commons.wikimedia.org/wiki/File:Geroldsauer_Wasserfall_2020-03-13.webm", "CC0"),
            ("Grand Canyon", "Grand Canyon National Park (NPS)", "https://creativecommons.org/licenses/by/4.0/", "CC BY 4.0"),
            ("Mountain Cloud", "Stepleton", "https://commons.wikimedia.org/wiki/File:Lenticular_cloud_over_Longs_Peak,_Colorado_(time_lapse).ogv", "CC0"),
            ("Misty River", "Digitura", "https://commons.wikimedia.org/wiki/File:Misty_river.webm", "CC0"),
            ("Thunderstorm", "NathanScientific", "https://commons.wikimedia.org/wiki/File:Lightning_storm_over_Colorado,_USA.ogg", "CC0"),
            ("Lava Lake", "Hawaii Volcanoes National Park (NPS), J. Wei", "https://commons.wikimedia.org/wiki/File:HAVO_20230607_timeplapse_LAVA_LAKE_VIDEO_J_Wei_(52958939258).webm", L("public domain")),
            ("The Sun", "NASA's Scientific Visualization Studio/SDO", "https://science.nasa.gov/svs/sdo-video-toolkit/", L("NASA media")),
            ("Black Hole", "NASA's Goddard Space Flight Center/Jeremy Schnittman", "https://science.nasa.gov/svs/black-hole-accretion-disk-visualization", L("NASA media"))
        ] {
            add("\(name): \(maker), ")
            add(licence, link)
            add("\n")
        }
        add(L("The videos were cropped, made lighter and turned into loops. NASA and the National Park Service do not endorse Velieko.") + "\n\n")
        add(L("Weather") + ": ", bold: true)
        add("Open-Meteo.com", "https://open-meteo.com/")
        add(" (CC BY 4.0), " + L("places from") + " ")
        add("GeoNames", "https://www.geonames.org/")
        add(" (CC BY 4.0)\n\n")
        add(L("The code is open source under the MIT licence."))
        let middle = NSMutableParagraphStyle()
        middle.alignment = .center
        text.addAttribute(.paragraphStyle, value: middle, range: NSRange(location: 0, length: text.length))
        return text
    }

    private func item(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func playbackItems() -> [NSMenuItem] {
        [
            item(L("Pause or resume (%@)", HotKeyCenter.pauseShortcut), #selector(togglePause)),
            item(L("Next video (%@)", HotKeyCenter.nextShortcut), #selector(nextVideoAction)),
            item(L("Previous video (%@)", HotKeyCenter.previousShortcut), #selector(previousVideoAction)),
            item(L("Show or hide wallpaper"), #selector(toggleWallpaper))
        ]
    }

    private func mainMenu() -> NSMenu {
        let app = NSMenu(title: AppInfo.name)
        app.items = [item(L("About Velieko"), #selector(showAbout)), .separator(), item(L("Settings…"), #selector(openSettings), ","), item(L("Check for updates…"), #selector(checkForUpdates)), .separator()]
            + playbackItems() + [.separator(), item(L("Quit Velieko"), #selector(quit), "q")]

        // Without a target these go to the text field that is being used.
        let edit = NSMenu(title: L("Edit"))
        edit.items = [
            NSMenuItem(title: L("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
            NSMenuItem(title: L("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: L("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
            NSMenuItem(title: L("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"),
            .separator(), item(L("Search…"), #selector(search), "f")
        ]
        let window = NSMenu(title: L("Window"))
        window.items = [
            NSMenuItem(title: L("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"),
            NSMenuItem(title: L("Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        ]

        let menu = NSMenu()
        for submenu in [app, edit, window] {
            let holder = NSMenuItem()
            holder.submenu = submenu
            menu.addItem(holder)
        }
        return menu
    }

    private func statusMenu() -> NSMenu {
        let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        status.isEnabled = false
        status.tag = 9001
        let mute = item(L("Mute sound"), #selector(toggleMute))
        mute.tag = 9003
        let update = item(newVersion.map { L("Update to %@…", $0.version) } ?? L("Check for updates…"), #selector(checkForUpdates))
        update.tag = 9002
        let wallpapers = NSMenuItem(title: L("Wallpaper"), action: nil, keyEquivalent: "")
        wallpapers.submenu = WallpaperMenu { [weak self] in self?.showOnDesktop($0) }
        let menu = NSMenu()
        menu.items = [status, .separator(), item(L("Open Velieko…"), #selector(openWindow)), item(L("Settings…"), #selector(openSettings)), .separator(), wallpapers]
            + playbackItems() + [mute, .separator(), update, item(L("Quit Velieko"), #selector(quit))]
        return menu
    }

    // MARK: - Updates

    @objc private func checkForUpdates() {
        guard !isUpdating else { return }
        guard NuvikoOnline.shared.isOnline else {
            let alert = NSAlert()
            alert.messageText = L("You are offline")
            alert.informativeText = L("Looking for new versions works again once you are online. Velieko itself works as usual.")
            NSApp.activate(ignoringOtherApps: true)
            _ = alert.ask()
            return
        }
        guard !isChecking else { return }
        isChecking = true
        Updater.check { [weak self] result in
            guard let self else { return }
            self.isChecking = false
            let alert = NSAlert()
            var run: () -> Void = {}
            switch result {
            case let .newer(release):
                self.showUpdate(release)
                alert.messageText = L("Velieko %@ is available", release.version)
                if Updater.canInstall {
                    alert.informativeText = L("You have version %@. Velieko restarts for a moment; your wallpapers and settings are kept.", AppInfo.version)
                    alert.addButton(withTitle: L("Update now"))
                    run = { [weak self] in self?.settingsWindow.confirmChanges { self?.install(release) } }
                } else {
                    alert.informativeText = L("You have version %@. Download the new one and drag it to Applications; your settings are kept.", AppInfo.version)
                    alert.addButton(withTitle: L("Go to download"))
                    run = { NSWorkspace.shared.open(AppInfo.releasesPage) }
                }
                alert.addButton(withTitle: L("Later"))
            case .upToDate:
                alert.messageText = L("You have the latest version")
                alert.informativeText = "Velieko \(AppInfo.version)"
            case .failed:
                alert.messageText = L("Could not check for updates")
                alert.informativeText = L("Check your internet connection and try again later.")
            }
            NSApp.activate(ignoringOtherApps: true)
            if alert.ask() == .alertFirstButtonReturn { run() }
        }
    }

    /// The button under Settings › About Velieko: the answer appears next to it, without a pop-up.
    private func updateFromSettings() {
        guard !isUpdating else { return }
        guard case let .newer(release) = Updater.state else {
            Updater.check { [weak self] in if case let .newer(release) = $0 { self?.showUpdate(release) } }
            return
        }
        guard Updater.canInstall else { NSWorkspace.shared.open(AppInfo.releasesPage); return }
        settingsWindow.confirmChanges { [weak self] in self?.install(release) }
    }

    private func install(_ release: Updater.Release) {
        guard !isUpdating else { return }
        isUpdating = true
        Updater.installing(release, true)
        settingsWindow.setStatus(L("Downloading the new version…"))
        Task.detached(priority: .userInitiated) { [weak self] in
            var worked = true
            do { try await Updater.install(release) } catch {
                NSLog("Update failed: %@", "\(error)")
                worked = false
            }
            await self?.installed(worked, release)
        }
    }

    @MainActor private func installed(_ worked: Bool, _ release: Updater.Release) {
        isUpdating = false
        guard worked else {
            Updater.installing(release, false)
            settingsWindow.setStatus(L("The update did not work; you can download it yourself."))
            NSWorkspace.shared.open(AppInfo.releasesPage)
            return
        }
        // Changed something during the download: that is not lost. Until the answer the new version waits.
        Updater.installing(release, false)
        settingsWindow.setStatus(L("The new version is ready. It starts when you quit Velieko and open it again."))
        settingsWindow.confirmChanges { [weak self] in
            Updater.reopenAfterQuit(inBackground: self?.settingsWindow.window?.isVisible != true)
            self?.mayQuit = true
            NSApp.terminate(nil)
        }
    }

    /// Quiet notice in the menu bar and the settings window, no pop-up.
    private func showUpdate(_ release: Updater.Release) {
        newVersion = release
        statusItem?.menu?.item(withTag: 9002)?.title = L("Update to %@…", release.version)
        settingsWindow.setStatus(L("Velieko %@ is available", release.version))
    }

    private func updateStatusMenuItem() {
        let pause = PauseController.shared
        let paused = pause.reason.isEmpty ? L("Paused") : L("Paused: %@", pause.reason)
        statusItem?.menu?.item(withTag: 9001)?.title = pause.isPaused ? paused : pause.isSaving ? L("Playing lighter: saving energy") : L("Playing")
        statusItem?.menu?.item(withTag: 9003)?.state = VideoStore.shared.settings.muted ? .on : .off
        // With Velieko off everywhere nothing plays, so there is nothing paused to tell about.
        let showsSomething = VideoStore.shared.settings.target != .none
        settingsWindow.setPaused(pause.isPaused && showsSomething ? paused : "")
    }

    /// Three flowing waves drawn as a template image for the menu bar.
    private static func waveTemplateIcon() -> NSImage {
        let side: CGFloat = 18
        let image = NSImage(size: NSSize(width: side, height: side))
        image.lockFocus()
        defer { image.unlockFocus() }

        NSColor.black.setStroke()
        let bases: [CGFloat] = [12.2, 9.0, 5.8]
        let phases: [CGFloat] = [0.0, 1.6, 3.2]
        for (index, baseY) in bases.enumerated() {
            let path = NSBezierPath()
            path.lineWidth = 1.7
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            let phase = phases[index]
            var x: CGFloat = 1.4
            var first = true
            while x <= side - 1.4 {
                let y = baseY + sin((x / side) * .pi * 2 + phase) * 1.5
                let point = NSPoint(x: x, y: y)
                if first {
                    path.move(to: point)
                    first = false
                } else {
                    path.line(to: point)
                }
                x += 0.5
            }
            path.stroke()
        }
        return image
    }

    // MARK: - Applying settings

    private func applySettings() {
        let s = VideoStore.shared.settings
        followTime(s)
        windowController.refresh()

        applyLockScreen(s)

        restartRotationTimer()
        PauseController.shared.refresh()
        VideoOptimizer.shared.cleanUp(videos: s.playlist.filter { !$0.isPhoto } + WallpaperTemplates.all.compactMap(\.video), qualities: [s.quality, PauseController.shared.quality, Quality.Profile.battery.quality])
        settingsWindow.reloadFromStore()
        if s.showsMenuIcon != (statusItem != nil) { setupStatusItem() }
        updateStatusMenuItem()
        MainActor.assumeIsolated { VeliekoLink.wallpaperChanged() }
    }

    /// On the lock screen and screen saver, Mountain Day is a picture or movie
    /// that has to be made again for each part of the day.
    private func followTime(_ s: WallpaperSettings) {
        dayTimer?.invalidate()
        dayTimer = nil
        let shown = (s.onLock ? [s.lockContent] : []) + (s.useAsScreenSaver ? [s.saverContent] : [])
        guard shown.contains(where: { $0.video == nil && $0.drawn.livesThroughDay }) else { return }
        let timer = Timer(fire: DayPart.nextChange(after: Date()).addingTimeInterval(1), interval: 0, repeats: false) { [weak self] _ in self?.applySettings() }
        RunLoop.main.add(timer, forMode: .common)
        dayTimer = timer
    }

    /// The screen is back after sleep, the lock screen or the screen saver.
    private func screenReturned() {
        windowController.recover()
        guard !PauseController.shared.isCovered else { return }
        if systemVideo.isUnfinished {
            applyLockScreen(VideoStore.shared.settings, now: true)
        } else if systemVideo.isBroken {
            applyLockScreen(VideoStore.shared.settings)
        }
    }

    @objc private func widikoAsks(_ note: Notification) { if Widiko.isForUs(note) { Widiko.answer() } }

    /// The clock can also be changed in Widiko, next to the widgets.
    @objc private func widikoChangesClock(_ note: Notification) {
        guard Widiko.isForUs(note), let patch = note.userInfo?["patch"] as? String, case let settings = VideoStore.shared.settings,
              let clock = Widiko.clock(settings[clock: settings.firstChoice], with: patch) else { return }
        let isLast = note.userInfo?["isLast"] as? String == "1"
        VideoStore.shared.update(save: false) { $0[clock: $0.firstChoice] = clock }
        // Many at once are shown and saved together, so a flood of them cannot keep Velieko busy.
        let isWaiting = clockChange != nil
        clockChange = clockChange == true || isLast
        guard !isWaiting else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in self?.showClockChange() }
    }

    private func showClockChange() {
        guard let isLast = clockChange else { return }
        clockChange = nil
        if isLast { VideoStore.shared.save() }
        // The clock is only on the desktop: the lock screen and the rest stay as they are.
        windowController.refresh()
        if isLast { settingsWindow.reloadFromStore() }
    }

    @objc private func checkTime() {
        // A timer does not count while the Mac sleeps, so the part of the day is checked again.
        DispatchQueue.main.async { [weak self] in self?.restartRotationTimer() }
        guard dayTimer != nil else { return }
        DispatchQueue.main.async { [weak self] in self?.applySettings() }
    }

    /// Lock screen and screen saver. Only the newest request counts, so quickly
    /// switching between wallpapers always ends on the last one picked.
    private func applyLockScreen(_ s: WallpaperSettings, now: Bool = false) {
        stillRequest += 1
        let request = stillRequest
        if stillLockFor != s.choice(at: .lock) { stillLockFor = nil }
        let gaveUp = stillLockFor != nil
        let live = s.liveLockScreen && s.onLock && systemVideo.isSupported && !gaveUp
        if !s.onLock {
            systemWallpaper.restore()
        } else if live {
            systemWallpaper.suspend()
        }
        var system = s
        if gaveUp { system.liveLockScreen = false }
        systemVideo.apply(settings: system, now: now)
        if s.onLock && !live {
            StaticWallpaperRenderer.render(settings: s) { [weak self] url in
                guard let self, request == self.stillRequest else { return }
                guard let url else {
                    self.settingsWindow.setStatus(L("Could not make the lock screen picture"))
                    return
                }
                self.systemWallpaper.show(url)
                StaticWallpaperRenderer.removeOldPictures(keeping: url)
            }
        }
        systemVideo.discardBackupIfUnused(desktopInUse: systemWallpaper.isInUse)
    }

    /// Starts the time until the next wallpaper. Goes on counting when only
    /// something else changed, such as the sound or a screen.
    private func restartRotationTimer() {
        let s = VideoStore.shared.settings
        let turns = s.rotationEnabled && s.mode == .video && s.onDesktop && s.turns.contains { $0.id != s.selectedVideo?.id }
        // By time of day, only a new part of the day (or another choice of
        // when they come) starts over; a wallpaper you pick yourself stays until then.
        // At set times the same: the one whose time came stays until the next time.
        let atTimes = turns && s.rotationAtTimes
        let byDay = turns && s.rotationByDayPart && !atTimes
        let timed = s.turns.filter(\.fileExists)
        let wanted = !turns ? nil
            : atTimes ? "times|\(TimeTable.current(timed, at: Int(DayPart.minute(of: Date())))?.id.uuidString ?? "")|\(timed.map { "\($0.id)\(TimeTable.minute(of: $0, in: timed))" })"
            : byDay ? "day|\(DayPart.now.rawValue)|\(s.turns.map { "\($0.id)\($0.when.rawValue)" })" : "\(s.rotationIntervalMinutes)|\(s.selectedVideo?.id.uuidString ?? "")"
        guard wanted != rotationKey else { return }
        rotationKey = wanted
        rotationTimer?.invalidate()
        rotationTimer = nil
        guard turns else { return }
        if atTimes {
            // After this round of applying, like the time of day.
            DispatchQueue.main.async { [weak self] in self?.showTimeTable() }
            let timer = Timer(fire: TimeTable.nextChange(timed, after: Date()).addingTimeInterval(1), interval: 0, repeats: false) { [weak self] _ in
                self?.rotationKey = nil
                self?.restartRotationTimer()
            }
            timer.tolerance = 5
            RunLoop.main.add(timer, forMode: .common)
            rotationTimer = timer
            return
        }
        if byDay {
            fitDayPart()
            let timer = Timer(fire: DayPart.nextChange(after: Date()).addingTimeInterval(1), interval: 0, repeats: false) { [weak self] _ in
                // Always plans the next one, also when the clock was set back meanwhile.
                self?.rotationKey = nil
                self?.restartRotationTimer()
            }
            timer.tolerance = 5
            RunLoop.main.add(timer, forMode: .common)
            rotationTimer = timer
            return
        }
        let interval = max(0.1, s.rotationIntervalMinutes) * 60
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.rotate(forward: true, automatic: true)
        }
        timer.tolerance = min(5, interval * 0.1)
        rotationTimer = timer
    }

    // MARK: - Playlist rotation

    func stepVideo(forward: Bool) {
        let s = VideoStore.shared.settings
        guard s.mode == .video else {
            settingsWindow.setStatus(L("Choose a video first to switch between videos"))
            return
        }
        guard s.playlist.count > 1 else {
            settingsWindow.setStatus(L("Add more videos to switch between them"))
            return
        }
        rotate(forward: forward, automatic: false)
    }

    #if DEBUG
    var menuIconForTest: NSStatusItem? { statusItem }
    @MainActor func installedForTest(_ release: Updater.Release) { installed(true, release) }
    func languageChangedForTest() { setupMenus() }
    func hideForTest() { windowController.toggle() }
    var isShownForTest: Bool { windowController.isVisible && windowController.areWindowsShownForTest }
    var wallpaperMenuForTest: WallpaperMenu? { statusItem?.menu?.items.lazy.compactMap { $0.submenu as? WallpaperMenu }.first }
    #endif

    /// Picked in the menu bar: right away, as the next video does. What was being changed in the window stays.
    func showOnDesktop(_ choice: String) {
        guard let place = Place.all.first else { return }
        VideoStore.shared.update { settings in
            settings.set(choice, at: place)
            if settings.rotationEnabled {
                // As in the window: a video takes part from now on, a built-in wallpaper stops the turns.
                if let video = settings.playlist.first(where: { $0.id.uuidString == choice }) {
                    settings.skipped.remove(video.id)
                    settings.fillStartTimes()
                    settings.spreadTurns()
                } else { settings.rotationEnabled = false }
            }
        }
        windowController.unhide()
        applySettings()
        let title = VideoStore.shared.settings.selectedVideo.flatMap { $0.id.uuidString == choice ? $0.title : nil }
        settingsWindow.setStatus(L("Now playing: %@", title ?? WallpaperTemplates.template(id: String(choice.dropFirst(9))).title))
    }

    private func rotate(forward: Bool, automatic: Bool) {
        let s = VideoStore.shared.settings
        let list = (s.rotationEnabled ? s.turns : s.playlist).filter(\.fileExists)
        guard s.mode == .video, list.contains(where: { $0.id != s.selectedVideo?.id }) else { return }
        // Not in the list (any more): begin with the first or last one.
        let currentIndex = list.firstIndex { $0.id == s.selectedVideo?.id } ?? (forward ? -1 : 0)
        var nextIndex: Int
        if automatic && s.rotationShuffle {
            repeat {
                nextIndex = Int.random(in: 0..<list.count)
            } while nextIndex == currentIndex
        } else {
            let step = forward ? 1 : -1
            nextIndex = (currentIndex + step + list.count) % list.count
        }
        let next = list[nextIndex]
        VideoStore.shared.update {
            $0.selectedVideoID = next.id
            $0.spreadTurns()
        }
        applySettings()
        settingsWindow.setStatus(L("Now playing: %@", next.title))
    }

    /// Shows a wallpaper that fits this part of the day: lighter by day,
    /// darker in the evening and at night.
    private func fitDayPart() {
        let s = VideoStore.shared.settings
        let part = DayPart.now
        DayFit.pick(from: s.turns.filter(\.fileExists), for: part, current: s.selectedVideo?.id) { [weak self] item in
            let now = VideoStore.shared.settings
            // Meanwhile switched off, or the wallpaper changed in another way.
            guard let self, let item, now.rotationEnabled, now.rotationByDayPart, !now.rotationAtTimes, now.mode == .video, DayPart.now == part,
                  now.turns.contains(where: { $0.id == item.id }) else { return }
            var spread = now
            spread.selectedVideoID = item.id
            spread.spreadTurns()
            guard item.id != now.selectedVideo?.id || spread.screenAssignments != now.screenAssignments else { return }
            VideoStore.shared.update {
                $0.selectedVideoID = item.id
                $0.spreadTurns()
            }
            self.applySettings()
        }
    }

    /// At set times: shows the one whose time came last.
    private func showTimeTable() {
        let now = VideoStore.shared.settings
        let timed = now.turns.filter(\.fileExists)
        guard now.rotationEnabled, now.rotationAtTimes, now.mode == .video, now.onDesktop, let item = TimeTable.current(timed, at: Int(DayPart.minute(of: Date()))) else { return }
        var spread = now
        spread.selectedVideoID = item.id
        spread.spreadTurns()
        guard item.id != now.selectedVideo?.id || spread.screenAssignments != now.screenAssignments else { return }
        VideoStore.shared.update {
            $0.selectedVideoID = item.id
            $0.spreadTurns()
        }
        applySettings()
    }

    // MARK: - Diagnostics (hidden test hook: --diagnostics <path>)

    private func writeDiagnostics(to path: String) {
        let s = VideoStore.shared.settings
        let pause = PauseController.shared
        let info: [String: Any] = [
            "mode": s.mode.rawValue,
            "target": s.target.rawValue,
            "selectedVideoID": s.selectedVideo?.id.uuidString ?? "",
            "selectedName": s.selectedVideo?.name ?? "",
            "playlist": s.playlist.map { item -> [String: Any] in
                [
                    "id": item.id.uuidString,
                    "name": item.name,
                    "path": item.path,
                    "trimStart": item.trimStart,
                    "trimEnd": item.trimEnd,
                    "volume": item.volume,
                    "speed": item.speed
                ]
            },
            "perDisplay": s.perDisplay,
            "screenAssignments": s.screenAssignments,
            "rotationEnabled": s.rotationEnabled,
            "rotationIntervalMinutes": s.rotationIntervalMinutes,
            "rotationShuffle": s.rotationShuffle,
            "rotationEveryScreen": s.rotationEveryScreen,
            "rotationByDayPart": s.rotationByDayPart,
            "rotationAtTimes": s.rotationAtTimes,
            "rotationTimerActive": rotationTimer != nil,
            "templateID": s.templateID,
            "muted": s.muted,
            "language": s.language.rawValue,
            "window": settingsWindow.diagnostics,
            "uiAppearance": s.uiAppearance.rawValue,
            "uiTheme": s.uiTheme.rawValue,
            "uiThemeAppearance": UIThemeStyle.style(for: s.uiTheme, appearance: s.uiAppearance).appearanceName,
            "effect": s.mainContent.movie == nil ? s.mainContent.drawn.effectName : "video",
            "appRules": s.appRules.map { "\($0.app)|\($0.action.rawValue)" },
            "systemVideo": systemVideo.diagnostics,
            "paused": pause.isPaused,
            "pauseReason": pause.reason,
            "mutedByRule": pause.isMuted,
            "savingBattery": pause.isSaving,
            "hot": pause.isHot,
            "quality": [pause.quality.height, pause.quality.fps],
            "optimizer": VideoOptimizer.shared.diagnostics,
            "reactions": Dictionary(uniqueKeysWithValues: Situation.allCases.map { ($0.rawValue, s[$0].rawValue) }),
            "userPaused": pause.isUserPaused,
            "launchAtLogin": LaunchAtLogin.isEnabled,
            "hotKeysRegistered": HotKeyCenter.shared.registeredCount,
            "screens": windowController.diagnostics()
        ]
        if let data = try? JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
        }
    }

    // MARK: - Actions

    @objc private func openWindow() { settingsWindow.show() }

    @objc private func openSettings() { settingsWindow.show(.settings) }

    @objc private func toggleMute() {
        VideoStore.shared.update { $0.muted.toggle() }
        applySettings()
    }

    @objc private func search() {
        if settingsWindow.window?.isVisible != true { settingsWindow.show() }
        settingsWindow.search()
    }

    @objc private func toggleWallpaper() {
        windowController.toggle()
    }

    @objc private func nextVideoAction() {
        stepVideo(forward: true)
    }

    @objc private func previousVideoAction() {
        stepVideo(forward: false)
    }

    @objc private func screensChanged() {
        applySettings()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    @objc private func togglePause() {
        PauseController.shared.toggleUserPause()
        updateStatusMenuItem()
    }
}
