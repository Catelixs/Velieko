import AppKit
import SwiftUI

/// Options of the app itself; these apply right away.
final class SettingsTab: NSView {
    private unowned let host: SettingsWindowController
    private var shown: String?
    private var showsMore = false
    private static let idleMinutes = [1, 2, 5, 10, 20, 30, 60, 0]
    private var store: VideoStore { .shared }

    init(host: SettingsWindowController) {
        self.host = host
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func key(_ s: WallpaperSettings) -> String {
        "\(s.muted)|\(s.checkForUpdates)|\(LaunchAtLogin.isEnabled)|\(Situation.allCases.map { s[$0].rawValue })|\(s.quality)|\(s.appRules)|\(s.liveLockScreen)|\(ScreenSaverSettings.idleSeconds)|\(showsMore)"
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
                Form.section(L("Rules for an app"), [AppRulesView(host: host)]),
                Form.section(L("Shortcuts"), [
                    (L("Pause or resume"), HotKeyCenter.pauseShortcut), (L("Next video"), HotKeyCenter.nextShortcut),
                    (L("Previous video"), HotKeyCenter.previousShortcut)
                ].map { Form.row($0.0, Form.text($0.1, secondary: true)) })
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
        Situation.allCases.filter { $0 != .otherSound || OtherSound.isSupported }.map { situation in
            let choices = situation.choices
            return Form.menu(situation.rawValue, situation.label, choices.map(\.label), selected: choices.firstIndex(of: s[situation]) ?? 0) { [weak self] index in
                self?.apply { $0[situation] = choices[index] }
            }
        }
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
        return [Form.row(L("Version %@", AppInfo.version), coffee)]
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
            Form.toggle("updates", L("Tell me about new versions"), s.checkForUpdates) { [weak self] control in
                self?.apply { $0.checkForUpdates = control.state == .on }
            },
            Form.toggle("mute", L("Mute all wallpapers"), s.muted) { [weak self] control in
                self?.apply { $0.muted = control.state == .on }
            }
        ]
    }
}
