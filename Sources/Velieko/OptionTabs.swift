import AppKit
import Combine
import SwiftUI

/// Options of the app itself; these apply right away.
final class SettingsTab: NSView {
    private unowned let host: SettingsWindowController
    private var shown: String?
    private var showsMore = false
    private static let idleMinutes = [1, 2, 5, 10, 20, 30, 60, 0]
    private var store: VideoStore { .shared }

    private let updateRow = UpdateRow()

    init(host: SettingsWindowController) {
        self.host = host
        super.init(frame: .zero)
        updateRow.onPress = { [weak host] in host?.onUpdate() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func key(_ s: WallpaperSettings) -> String {
        "\(s.muted)|\(s.checkForUpdates)|\(s.showsMenuIcon)|\(s.calm3D)|\(LaunchAtLogin.isEnabled)|\(Situation.allCases.map { s[$0].rawValue })|\(s.quality)|\(s.appRules)|\(s.liveLockScreen)|\(ScreenSaverSettings.idleSeconds)|\(showsMore)"
    }

    /// For a search result that is under "More options".
    func showMore() {
        showsMore = true
        refresh()
    }

    func refresh() {
        let s = store.settings
        let key = key(s)
        guard key != shown else { return }
        shown = key
        // Where you were, also after something was added in the middle.
        let old = subviews.first as? NSScrollView
        var sections = [
            Form.section(L("General"), generalRows(s)),
            Form.section(L("Lock screen and screen saver"), systemRows(s)),
            Form.section(L("Quality"), qualityRows(s))
        ]
        if showsMore {
            sections += [
                Form.section(L("Sound and pausing"), reactionRows(s)),
                Form.section(L("Motion"), motionRows(s)),
                Form.section(L("Rules for an app"), [AppRulesView(host: host)]),
                Form.section(L("Shortcuts"), named("shortcuts", [
                    (L("Pause or resume"), HotKeyCenter.pauseShortcut), (L("Next video"), HotKeyCenter.nextShortcut),
                    (L("Previous video"), HotKeyCenter.previousShortcut)
                ].map { Form.row($0.0, Form.text($0.1, secondary: true)) }))
            ]
        }
        let more = Form.button("more", showsMore ? L("Fewer options") : L("More options")) { [weak self] _ in
            self?.showsMore.toggle()
            DispatchQueue.main.async { self?.refresh() }
        }
        let middle = NSStackView()
        middle.orientation = .vertical // centres what is in it
        middle.addArrangedSubview(more)
        sections.append(middle)
        sections.append(Form.section(L("About Velieko"), aboutRows()))
        let page = Form.page(sections)
        if let old {
            let position = old.contentView.bounds.origin
            old.removeFromSuperview()
            DispatchQueue.main.async { [weak page] in
                page?.layoutSubtreeIfNeeded()
                page?.documentView?.scroll(position)
            }
        }
        addSubview(page)
        page.pin(to: self)
        host.applySectionStyle(in: self)
    }

    /// So a search can find rows without a control.
    private func named(_ id: String, _ rows: [NSView]) -> [NSView] {
        rows.first?.identifier = NSUserInterfaceItemIdentifier(id)
        return rows
    }

    /// macOS shows these two itself, so they have a few options of their own.
    private func systemRows(_ s: WallpaperSettings) -> [NSView] {
        var minutes = Self.idleMinutes
        let current = ScreenSaverSettings.idleSeconds / 60
        if !minutes.contains(current) { minutes.insert(current, at: 0) }
        return [
            Form.toggle("liveLockScreen", L("Moving lock screen (experimental)"), s.liveLockScreen) { [weak self] control in
                self?.apply { $0.liveLockScreen = control.state == .on }
            },
            Form.note(L("Without this, the lock screen shows a still picture. After each change it takes a moment before the moving version is ready.")),
            Form.menu("screenSaverDelay", L("Screen saver starts after"), minutes.map { $0 == 0 ? L("Never") : L("%d min", $0) },
                      selected: minutes.firstIndex(of: current) ?? 0) { ScreenSaverSettings.idleSeconds = minutes[$0] * 60 },
            Form.row(L("Screen saver"), Form.button("screenSaverNow", L("Try it now")) { _ in ScreenSaverSettings.startNow() })
        ]
    }

    private func qualityRows(_ s: WallpaperSettings) -> [NSView] {
        let profiles = Quality.Profile.allCases
        let profile = NSSegmentedControl(labels: profiles.map(\.label), trackingMode: .selectOne, target: nil, action: nil)
        profile.selectedSegment = s.quality.profile.flatMap(profiles.firstIndex) ?? -1
        profile.onUse("profile") { [weak self] control in
            self?.apply(rebuild: true) { $0.quality = profiles[(control as! NSSegmentedControl).selectedSegment].quality }
        }
        let note = Form.note(L("Battery uses the least, Quality looks the sharpest. For a heavy video, Velieko makes a lighter copy once; your own video is not changed. When your Mac gets hot, Velieko plays lighter by itself."))
        guard showsMore else { return [Form.row(L("Profile"), profile), note] }
        return [
            Form.row(L("Profile"), profile),
            Form.menu("qualityHeight", L("Sharpness"), Quality.heights.map { $0 == 0 ? L("Original") : "\($0)p" },
                      selected: Quality.heights.firstIndex(of: s.quality.height) ?? 0) { [weak self] index in
                self?.apply(rebuild: true) { $0.quality.height = Quality.heights[index] }
            },
            Form.menu("qualityRate", L("Smoothness"), Quality.rates.map { $0 == 0 ? L("Original") : L("%d frames per second", $0) },
                      selected: Quality.rates.firstIndex(of: s.quality.fps) ?? 0) { [weak self] index in
                self?.apply(rebuild: true) { $0.quality.fps = Quality.rates[index] }
            },
            note
        ]
    }

    private func reactionRows(_ s: WallpaperSettings) -> [NSView] {
        Situation.allCases.filter { $0 != .lessMotion && ($0 != .otherSound || OtherSound.isSupported) }.map { reactionRow($0, s) }
    }

    private func reactionRow(_ situation: Situation, _ s: WallpaperSettings) -> NSView {
        let choices = situation.choices
        return Form.menu(situation.rawValue, situation.label, choices.map(\.label), selected: choices.firstIndex(of: s[situation]) ?? 0) { [weak self] index in
            self?.apply { $0[situation] = choices[index] }
        }
    }

    private func motionRows(_ s: WallpaperSettings) -> [NSView] {
        [
            Form.toggle("calm3D", L("Calmer 3D effect"), s.calm3D) { [weak self] control in
                self?.apply { $0.calm3D = control.state == .on }
            },
            Form.note(L("For photos and videos that move with the mouse: less far and slower. With Reduce motion on in macOS this happens by itself.")),
            reactionRow(.lessMotion, s)
        ]
    }

    /// The control already shows its new value, so the page stays as it is
    /// (built again, a switch would stop halfway). Quality also changes the
    /// other quality controls.
    private func apply(rebuild: Bool = false, _ change: (inout WallpaperSettings) -> Void) {
        let wasShown = shown == key(store.settings)
        store.update(change)
        if !rebuild, wasShown { shown = key(store.settings) }
        host.scheduleRefresh()
    }

    /// The version, and the family's coffee button: always there, never pushy.
    private func aboutRows() -> [NSView] {
        let coffee = NSHostingView(rootView: CoffeeButton(dutch: store.settings.language.code == "nl"))
        coffee.identifier = NSUserInterfaceItemIdentifier("coffeeButton")
        coffee.setContentHuggingPriority(.required, for: .horizontal)
        updateRow.refresh()
        return [Form.row(L("Version %@", AppInfo.version), coffee), updateRow, OfflineBar(.updates),
                // Also here: without the icon in the menu bar there is no menu to quit from.
                Form.row(L("Closing this window keeps your wallpaper playing"), Form.button("quit", L("Quit Velieko")) { _ in NSApp.terminate(nil) })]
    }

    private func generalRows(_ s: WallpaperSettings) -> [NSView] {
        let languages = AppLanguage.allCases
        return [
            Form.menu("language", L("Language"), languages.map(\.label), selected: languages.firstIndex(of: s.language) ?? 0) { [weak self] index in
                guard let self else { return }
                self.store.update { $0.language = languages[index] }
                // After this click: the window, including this menu, is made again.
                DispatchQueue.main.async { [host = self.host] in host.languageChanged() }
            },
            Form.toggle("launchAtLogin", L("Open when I log in"), LaunchAtLogin.isEnabled) { [weak self] control in
                if control.state == .on, AppInfo.isRunningFromDownload {
                    control.state = .off
                    self?.host.setStatus(L("Drag Velieko to Applications first, then you can turn this on."))
                    return
                }
                LaunchAtLogin.setEnabled(control.state == .on)
                control.state = LaunchAtLogin.isEnabled ? .on : .off
            },
            Form.toggle("menuIcon", L("Icon in the menu bar"), s.showsMenuIcon) { [weak self] control in
                self?.apply { $0.showsMenuIcon = control.state == .on }
            },
            Form.note(L("Without it, open Velieko again to get to this window.")),
            Form.toggle("updates", L("Tell me about new versions"), s.checkForUpdates) { [weak self] control in
                self?.apply { $0.checkForUpdates = control.state == .on }
            },
            Form.toggle("mute", L("Mute all wallpapers"), s.muted) { [weak self] control in
                self?.apply { $0.muted = control.state == .on }
            }
        ]
    }
}

/// Whether there is a new version, with one button: look, or update. It changes by itself, so the page
/// around it does not have to be made again.
final class UpdateRow: NSStackView {
    var onPress: () -> Void = {}
    private let label = Form.text(""), note = Form.note("")
    private lazy var button = Form.button("update", "") { [weak self] _ in self?.onPress() }
    private var watches: [AnyCancellable] = []

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 4
        label.identifier = NSUserInterfaceItemIdentifier("updateState")
        let row = Form.row([label, Form.spacer(), button])
        [row, note].forEach {
            addArrangedSubview($0)
            $0.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
        watches = [
            NotificationCenter.default.publisher(for: Updater.stateChanged).sink { [weak self] _ in self?.refresh() },
            NuvikoOnline.shared.$isOnline.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh() }
        ]
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func refresh() {
        let state: String, title: String
        var detail = "", isNew = false, isBusy = false
        switch Updater.state {
        case .unknown: (state, title) = (L("Is there a new version?"), L("Check for updates"))
        case .checking: (state, title, isBusy) = (L("Looking for a new version…"), L("Check for updates"), true)
        case .upToDate: (state, title) = (L("You have the latest version"), L("Check for updates"))
        case .failed:
            (state, title) = (L("Could not check for updates"), L("Try again"))
            detail = L("Check your internet connection and try again later.")
        case .newer(let release):
            isNew = true
            state = L("Velieko %@ is available", release.version)
            title = Updater.canInstall ? L("Update now") : L("Go to download")
            detail = Updater.canInstall ? L("Velieko restarts for a moment; your wallpapers and settings are kept.")
                : L("Download the new version and drag it to Applications; your settings are kept.")
        case .installing: (state, title, isNew, isBusy) = (L("Downloading the new version…"), L("Update now"), true, true)
        }
        label.stringValue = state
        label.font = Look.font(13, isNew ? .semibold : .regular)
        button.title = title
        button.font = Look.font(13)
        button.isEnabled = !isBusy && NuvikoOnline.shared.isOnline
        note.stringValue = detail
        note.font = Look.font(11)
        note.isHidden = detail.isEmpty
    }
}
