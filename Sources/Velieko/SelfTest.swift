#if DEBUG
import AppKit

/// Clicks through the window with real mouse events and checks the result
/// (`--self-test <report>`). Only part of debug builds.
final class SelfTest {
    private let host: SettingsWindowController
    private var window: NSWindow { host.window! }
    private var lines: [String] = []
    private var slowest: (ms: Double, name: String) = (0, "")
    private var saved: WallpaperSettings { VideoStore.shared.settings }

    init(_ host: SettingsWindowController) { self.host = host }

    func run(report: String) {
        let environment = ProcessInfo.processInfo.environment
        // `SELFTEST_BACKGROUND=1`: do the same clicks while another app is in front.
        if environment["SELFTEST_BACKGROUND"] != nil {
            NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.finder" }?.activate(options: [])
            NSApp.deactivate()
            wait(2) { !NSApp.isActive }
            check(!NSApp.isActive, "app is in the background")
        }
        for (name, test) in [("save", testSaveAndCancel), ("volume", testVolumePerVideo), ("video", testVideoOptions), ("rotation", testRotation),
                             ("places", testPlaces), ("system", testSystem), ("screens", testScreens), ("photo", testPhoto), ("recover", testRecover), ("sound", testSound), ("quick", testQuickSwitching), ("quickLock", testQuickLock), ("appRules", testAppRules), ("settings", testSettings), ("themes", testThemes), ("language", testLanguage),
                             ("add", testAddAndRemove), ("close", testClose)]
        where environment["SELFTEST"] == nil || environment["SELFTEST"] == name {
            autoreleasepool { test() }
            wait(3) { VideoWallpaperView.alive <= 2 }
            // One on the desktop of each screen and one in the preview.
            let most = WallpaperScreen.all.count + 1
            check(VideoWallpaperView.alive <= most, "\(name): no old players kept (\(VideoWallpaperView.alive))")
        }
        check(Updater.isNewer("0.10.0", than: "0.9.2") && Updater.isNewer("1.0", than: "0.9")
              && !Updater.isNewer("0.6.0", than: "0.6.0") && !Updater.isNewer("0.5.9", than: "0.6.0"), "compare versions")
        lines.append(String(format: "slowest click: %.0f ms (%@)", slowest.ms, slowest.name))
        try? lines.joined(separator: "\n").write(toFile: report, atomically: true, encoding: .utf8)
        host.cancel()
        NSApp.terminate(nil)
    }

    // MARK: - Helpers

    private func check(_ ok: Bool, _ text: String) { lines.append((ok ? "OK   " : "FAIL ") + text) }

    private func wait(_ seconds: Double = 0.15, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() {
            // The normal loop of an app also lets go of old objects each round.
            autoreleasepool {
                while let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.01), inMode: .default, dequeue: true) {
                    NSApp.sendEvent(event)
                }
            }
        }
    }

    private func control<T: NSView>(_ id: String, _ type: T.Type) -> T? {
        window.contentView?.all(type).first { $0.identifier?.rawValue == id && !$0.isHiddenOrHasHiddenAncestor }
    }

    private func card(_ content: WallpaperCardView.Content) -> WallpaperCardView? {
        window.contentView?.all(WallpaperCardView.self).first { $0.content == content }
    }

    private func click(_ view: NSView?, x: CGFloat = 0.5, y: CGFloat = 0.5, _ name: String) {
        guard let view, let window = view.window else { return check(false, "\(name): not found") }
        view.scrollToVisible(view.bounds)
        wait(0.05)
        let point = view.convert(NSPoint(x: view.bounds.width * x, y: view.bounds.height * y), to: nil)
        let hit = window.contentView?.superview?.hitTest(point)
        if hit.map({ $0.isDescendant(of: view) || view.isDescendant(of: $0) }) != true || view.visibleRect.isEmpty {
            return check(false, "\(name): cannot be clicked")
        }
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let start = Date()
        NSApp.postEvent(event(.leftMouseUp), atStart: false)
        window.sendEvent(event(.leftMouseDown))
        let ms = Date().timeIntervalSince(start) * 1000
        if ms > slowest.ms { slowest = (ms, name) }
        wait()
    }

    private func slide(_ id: String, _ x: CGFloat) { click(control(id, NSSlider.self), x: x, id) }
    private func flip(_ id: String) { click(control(id, NSSwitch.self), id) }
    private func press(_ id: String) { click(control(id, NSButton.self), id) }
    private func tab(_ index: Int) { click(control("tabs", NSSegmentedControl.self), x: (CGFloat(index) + 0.5) / 2, "tab \(index)") }

    /// A menu blocks while it is open, so the choice is made directly.
    private func pick(_ id: String, _ index: Int) {
        guard let popup = control(id, NSPopUpButton.self) else { return check(false, "\(id): not found") }
        popup.selectItem(at: index)
        popup.sendAction(popup.action, to: popup.target)
        wait()
    }

    private func pick(_ id: String, titled title: String) {
        guard let index = control(id, NSPopUpButton.self)?.indexOfItem(withTitle: title), index >= 0 else { return check(false, "\(id): no \(title)") }
        pick(id, index)
    }

    private var desktop: NSView? {
        NSApp.windows.last { $0.isVisible && $0.level.rawValue == Int(CGWindowLevelForKey(.desktopWindow)) }?.contentView
    }
    private var heard: Double { (desktop as? VideoWallpaperView)?.diagnosticState()["volume"] as? Double ?? -1 }

    // MARK: - Tests

    private func testSaveAndCancel() {
        tab(0)
        let before = saved
        for template in WallpaperTemplates.all {
            click(card(.template(template.id)), template.id)
            check(host.draft.templateID == template.id && host.draft.mode == .animated && card(.template(template.id))?.isSelected == true, "\(template.id) in preview")
            check(saved.mode == before.mode && saved.templateID == before.templateID, "\(template.id) not applied yet")
        }
        check(host.hasChanges && control("save", NSButton.self)?.isEnabled == true, "save is available")
        press("cancel")
        check(!host.hasChanges && host.draft.mode == before.mode && control("cancel", NSButton.self) == nil, "cancel restores")
        for id in ["foto-forest", "space"] {
            click(card(.template(id)), id)
            press("save")
            wait(2) { (self.desktop as? WallpaperView)?.diagnosticState()["template"] as? String == id }
            check(saved.templateID == id && saved.mode == .animated && !host.hasChanges, "\(id) saved")
            check((desktop as? WallpaperView)?.diagnosticState()["template"] as? String == id, "\(id) on the desktop")
            check(card(.template(id))?.places.first == Place.all[0], "\(id) marked as in use")
        }
        for template in WallpaperTemplates.all where template.videoName != nil {
            click(card(.template(template.id)), template.id)
            press("save")
            let name = template.videoName! + ".mp4"
            wait(4) { let state = (self.desktop as? VideoWallpaperView)?.diagnosticState(); return state?["file"] as? String == name && state?["playback"] as? String == "playing" }
            let state = (desktop as? VideoWallpaperView)?.diagnosticState()
            check(state?["file"] as? String == name && state?["playback"] as? String == "playing" && heard == 0, "\(name) plays on the desktop without sound")
        }
        click(card(.template("space")), "space")
        press("save")
    }

    private func testVolumePerVideo() {
        tab(0)
        let videos = saved.playlist
        guard videos.count >= 2 else { return check(false, "two videos") }
        for (video, x) in [(videos[0], 0.25), (videos[1], 0.75)] {
            click(card(.video(video.id)), "video")
            let old = heard
            slide("volume", x)
            check(host.isListening, "preview can be heard while changing the volume")
            check(old <= 0 || heard == 0, "desktop is quiet meanwhile (\(old) -> \(heard))")
            press("save")
            wait(2) { self.heard > 0 }
        }
        check(abs(saved.playlist[0].volume - 0.25) < 0.08 && abs(saved.playlist[1].volume - 0.75) < 0.08,
              "each video has its own volume (\(saved.playlist[0].volume), \(saved.playlist[1].volume))")
        for index in [0, 1] {
            click(card(.video(videos[index].id)), "video")
            press("save")
            wait(2) { abs(self.heard - self.saved.playlist[index].volume) < 0.01 }
            check(abs(heard - saved.playlist[index].volume) < 0.01, "desktop plays video \(index) at \(heard)")
        }
        slide("volume", 0.002)
        check(host.pickedVideo?.volume == 0 && !host.isListening && control("listen", NSButton.self) == nil, "volume off")
        press("cancel")
        check(host.pickedVideo?.volume == saved.playlist[1].volume
              && abs((control("volume", NSSlider.self)?.doubleValue ?? -1) - saved.playlist[1].volume) < 0.01, "cancel puts the slider back")
    }

    private func testVideoOptions() {
        tab(0)
        guard let video = saved.playlist.first else { return }
        click(card(.video(video.id)), "video")
        wait(3) { self.control("start", NSSlider.self)?.isEnabled == true }
        slide("speed", 0.8)
        slide("start", 0.3)
        slide("end", 0.6)
        slide("start", 0.9)
        let item = host.pickedVideo!
        check(item.speed > 1.4 && item.trimStart > 0 && item.trimEnd - item.trimStart > 0.99, "speed \(item.speed), from \(item.trimStart) to \(item.trimEnd)")
        check(saved.playlist[0] == video, "video options not applied yet")
        press("save")
        check(saved.playlist[0] == item, "video options saved")
    }

    private func testRotation() {
        tab(0)
        if saved.mode != .video, let video = saved.playlist.first { click(card(.video(video.id)), "video"); press("save") }
        flip("rotation")
        check(host.draft.rotationEnabled && !saved.rotationEnabled, "switching on in draft")
        pick("rotationInterval", 2)
        press("rotationRandom")
        press("save")
        check(saved.rotationEnabled && saved.rotationIntervalMinutes == 10 && saved.rotationShuffle, "switching every 10 minutes saved")
        flip("rotation")
        press("save")
        check(!saved.rotationEnabled, "switching off saved")
    }

    /// Never saved: these would reach the Mac's real lock screen.
    private func testPlaces() {
        tab(0)
        let start = saved, main = Place.all[0], videos = saved.playlist
        let space = WallpaperSettings.Choice.template("space"), aurora = WallpaperSettings.Choice.template("aurora")
        guard let video = videos.last else { return check(false, "a video") }
        func at(_ place: Place) -> String? { host.draft.choice(at: place) }
        func isOn(_ id: String) -> Bool { control(id, NSButton.self)?.state == .on }
        click(card(.template("space")), "space")
        check(isOn("screen0") && !isOn("lockScreen") && !isOn("screenSaver"), "goes to the desktop by itself")
        press("lockScreen")
        check(at(main) == space && at(.lock) == space && isOn("lockScreen") && host.draft.target == .both, "desktop and lock screen")
        press("screen0")
        check(at(main) == start.choice(at: main) && at(.lock) == space, "only the lock screen; the desktop keeps its own")
        click(card(.template("aurora")), "aurora")
        check(at(main) == aurora && at(.lock) == space, "another one for the desktop, the lock screen stays")
        press("screen0"); press("screenSaver")
        check(at(.saver) == aurora && at(main) == start.choice(at: main) && at(.lock) == space, "another one for the screen saver")
        check(host.draft.saverContent.templateID == "aurora" && host.draft.saverContent.video?.path.hasSuffix("aurora.mp4") == true
              && host.draft.lockContent.templateID == "space", "each place has its own wallpaper")
        click(card(.template("space")), "space")
        check(!isOn("screen0") && isOn("lockScreen") && !isOn("screenSaver"), "shows where it is used")
        press("lockScreen")
        check(at(.lock) == nil && !host.draft.onLock && at(.saver) == aurora, "taken off the lock screen")
        check(host.hasChanges && !saved.onLock && !saved.useAsScreenSaver && saved.choice(at: main) == start.choice(at: main), "nothing applied yet")
        press("cancel")
        check(!host.hasChanges && host.picked == saved.firstChoice && isOn("screen0") && !isOn("screenSaver"), "cancel restores the places")
        click(card(.video(video.id)), "video")
        click(card(.template("space")), "space")
        press("screen0")
        check(!host.hasChanges && control("save", NSButton.self)?.isEnabled == false, "nowhere: nothing to save")
        host.cancel()

        // Nothing on the desktop, and back again.
        host.choose(saved.firstChoice)
        wait()
        press("screen0")
        check(at(main) == nil, "nothing on the desktop")
        press("save")
        wait(3) { self.desktop == nil }
        check(saved.choice(at: main) == nil && desktop == nil, "desktop is empty after saving")
        click(card(.video(video.id)), "video")
        check(isOn("screen0"), "a new one goes to the empty desktop")
        press("save")
        let name = URL(fileURLWithPath: video.path).lastPathComponent
        wait(4) { (self.desktop as? VideoWallpaperView)?.diagnosticState()["file"] as? String == name }
        check((desktop as? VideoWallpaperView)?.diagnosticState()["file"] as? String == name, "\(name) on the desktop again")
    }

    /// Moves between settings only; nothing here is used while nothing shows it.
    private func testSystem() {
        tab(1)
        flip("liveLockScreen")
        check(saved.liveLockScreen && !host.hasChanges, "moving lock screen applies right away")
        flip("liveLockScreen")
        check(!saved.liveLockScreen, "moving lock screen off")
        check(control("screenSaverDelay", NSPopUpButton.self) != nil && control("screenSaverNow", NSButton.self) != nil, "screen saver options")
        press("more")
        check(control("mute", NSSwitch.self) != nil && control("addApp", NSButton.self) != nil && control("qualityHeight", NSPopUpButton.self) != nil, "more options")
        press("more")
        check(control("addApp", NSButton.self) == nil && control("qualityHeight", NSPopUpButton.self) == nil, "fewer options")
    }

    /// Needs `--two-screens`.
    private func testScreens() {
        tab(0)
        let screens = WallpaperScreen.all
        guard screens.count > 1, let video = saved.playlist.last else {
            return check(control("screen0", NSButton.self)?.title == L("Desktop") && control("screen1", NSButton.self) == nil, "one screen: just the desktop")
        }
        func windows() -> [NSWindow] {
            NSApp.windows.filter { $0.isVisible && $0.level.rawValue == Int(CGWindowLevelForKey(.desktopWindow)) }.sorted { $0.frame.minX < $1.frame.minX }
        }
        func shown() -> [String] {
            windows().map {
                let state = ($0.contentView as? VideoWallpaperView)?.diagnosticState() ?? ($0.contentView as? WallpaperView)?.diagnosticState()
                return state?["file"] as? String ?? state?["template"] as? String ?? "?"
            }
        }
        func volumes() -> [Double] { windows().compactMap { ($0.contentView as? VideoWallpaperView)?.diagnosticState()["volume"] as? Double } }
        func expect(_ names: [String], _ text: String) {
            wait(4) { shown() == names }
            check(shown() == names, "\(text): \(shown())")
        }
        let file = URL(fileURLWithPath: video.path).lastPathComponent
        click(card(.video(video.id)), "video")
        press("save")
        expect([file, file], "one wallpaper on both screens")
        check(volumes().filter { $0 > 0 }.count <= 1 && !saved.perDisplay, "same video on both screens is heard once: \(volumes())")
        click(card(.template("space")), "space")
        press("screen0")
        check(!saved.perDisplay && host.hasChanges, "second screen not applied yet")
        press("save")
        expect([file, "space"], "each screen its own wallpaper")
        check(saved.lockContent.video?.id == video.id, "lock screen follows the main screen")
        press("screen1")
        press("save")
        expect([file], "nothing on the second screen")
        click(card(.template("space")), "space")
        press("screen0"); press("screen1")
        press("save")
        expect([file, "space"], "second screen back")
        click(card(.video(video.id)), "video")
        press("screen1")
        press("save")
        expect([file, file], "both the same again")
        check(!saved.perDisplay && saved.screenAssignments.isEmpty, "no separate choices left")
    }

    /// The screen comes back after sleep or the screen saver.
    private func testRecover() {
        func view() -> NSView? {
            NSApp.windows.filter { $0.level.rawValue == Int(CGWindowLevelForKey(.desktopWindow)) && $0.isVisible }.compactMap(\.contentView)
                .last { $0 is VideoWallpaperView || $0 is WallpaperView }
        }
        func video() -> VideoWallpaperView? { view() as? VideoWallpaperView }
        func moves() -> Bool {
            guard let before = video()?.position else { return false }
            wait(0.5)
            return video()?.isStuck(since: before) == false
        }
        wait(10) { moves() }
        guard let first = video(), moves() else { return check(false, "recover: no video on the desktop") }
        PauseController.shared.onReturn?()
        wait(3.5)
        check(video() === first && moves(), "a video that plays is left alone after wake")
        first.stallForTest()
        wait(0.5)
        check(!moves(), "the test stops the video")
        PauseController.shared.onReturn?()
        // `refresh` is not called here, so only the check itself can notice it.
        wait(10) { video() !== first && moves() }
        check(video() !== first && moves(), "a video that stood still starts again after wake")
        for _ in 0..<2 {
            let failing = video()
            failing?.onFailed?()
            wait(6) { view() !== failing && view() != nil }
            wait(0.6)
        }
        check(view() is WallpaperView, "a video that keeps failing is replaced")
        PauseController.shared.onReturn?()
        wait(10) { moves() }
        check(moves(), "and gets a new chance after wake")
    }

    /// Trying out wallpapers as fast as the mouse goes: the last one counts.
    private func testQuickSwitching() {
        tab(0)
        let videos = saved.playlist.filter { !$0.isPhoto }
        guard videos.count > 1 else { return check(false, "quick: needs two videos") }
        func state() -> [String: Any]? {
            (desktop as? VideoWallpaperView)?.diagnosticState() ?? (desktop as? WallpaperView)?.diagnosticState()
        }
        for round in 0..<3 {
            for number in 0..<8 {
                let isVideo = number % 3 != 0
                let view = isVideo ? card(.video(videos[number % videos.count].id)) : card(.template(WallpaperTemplates.all[number % WallpaperTemplates.all.count].id))
                view?.onClick?(view!)
                host.save()
                wait(round == 0 ? 0 : 0.05 * Double(round * number))
            }
            let last = videos[round % videos.count]
            let view = card(.video(last.id))
            view?.onClick?(view!)
            host.save()
            let name = URL(fileURLWithPath: last.path).lastPathComponent
            wait(8) { state()?["playback"] as? String == "playing" }
            let before = (desktop as? VideoWallpaperView)?.position ?? -1
            wait(0.5)
            check(saved.selectedVideoID == last.id && (desktop as? VideoWallpaperView)?.isStuck(since: before) == false, "quick switching \(round + 1): \(name) moves on the desktop")
            let windows = NSApp.windows.filter { $0.level.rawValue == Int(CGWindowLevelForKey(.desktopWindow)) && $0.isVisible }.count
            check(windows == 1, "quick switching \(round + 1): no old windows left (\(windows))")
        }
    }

    /// The same for the lock screen and screen saver, which take a while to make
    /// and have only a few places.
    private func testQuickLock() {
        guard let system = SystemVideoController.forTest, system.isSupported, let video = saved.playlist.last(where: { !$0.isPhoto }) else { return check(false, "quick lock: not possible here") }
        let before = saved
        func use(_ speed: Double) {
            VideoStore.shared.update {
                $0.target = .both
                $0.liveLockScreen = true
                $0.useAsScreenSaver = true
                $0.lockWallpaper = video.id.uuidString
                $0.saverWallpaper = WallpaperSettings.Choice.template(WallpaperTemplates.all[Int(speed * 10) % 2].id)
                if let i = $0.playlist.firstIndex(where: { $0.id == video.id }) { $0.playlist[i].speed = speed }
            }
            host.scheduleRefresh()
        }
        // Each time the first of two movies is ready, something else is chosen.
        for round in 0..<6 {
            let speed = String(format: "|%.2f|", 1.1 + Double(round) / 10)
            use(1.1 + Double(round) / 10)
            wait(2) { system.isBusy }
            wait(30) { system.madeKeys.contains { $0.contains(speed) } || !system.isBusy }
            check(system.madeKeys.contains { $0.contains(speed) }, "quick lock \(round + 1): first movie is made")
        }
        for round in 0..<5 { use(1.75 + Double(round) / 100) }
        use(1.95)
        let start = Date()
        wait(120) { system.lockKey?.contains("|1.95|") == true }
        check(system.lockKey?.contains("|1.95|") == true && system.saverKey != nil && system.madeKeys.isEmpty, "quick lock: the last choice is on the lock screen (\(Int(Date().timeIntervalSince(start))) s)")
        VideoStore.shared.update { $0 = before }
        host.scheduleRefresh()
        wait(6) { system.lockKey == nil }
        check(system.lockKey == nil && system.saverKey == nil, "quick lock: off again")
    }

    /// Only the wallpaper on the desktop is heard, and nothing when it is hidden.
    private func testSound() {
        tab(0)
        let videos = saved.playlist.filter { !$0.isPhoto }
        guard videos.count > 1 else { return check(false, "sound: needs two videos") }
        VideoStore.shared.update { s in
            s.muted = false
            for i in s.playlist.indices { s.playlist[i].volume = 0.5 }
        }
        host.reloadFromStore()
        func name(_ item: VideoItem) -> String { URL(fileURLWithPath: item.path).lastPathComponent }
        func use(_ view: WallpaperCardView?) { view?.onClick?(view!); host.save() }
        for item in [videos[0], videos[1], videos[0]] {
            use(card(.video(item.id)))
            wait(8) { (self.desktop as? VideoWallpaperView)?.diagnosticState()["playback"] as? String == "playing" && VideoWallpaperView.heard.count == 1 }
            wait(0.6)
            let shown = (desktop as? VideoWallpaperView)?.diagnosticState()["file"] as? String
            check(VideoWallpaperView.heard.count == 1 && VideoWallpaperView.heard.first == shown, "sound: only \(name(item)) (\(VideoWallpaperView.heard))")
        }
        for number in 0..<10 { autoreleasepool { use(card(.video(videos[number % 2].id))) }; wait(0.05) }
        wait(8) { (self.desktop as? VideoWallpaperView)?.diagnosticState()["playback"] as? String == "playing" }
        wait(1.5)
        check(VideoWallpaperView.heard.count == 1, "sound: one video after quick switching (\(VideoWallpaperView.heard.count))")
        host.isListening = true
        wait(5) { VideoWallpaperView.heard.count == 1 }
        wait(0.5)
        // Behind another window the preview stands still, so it is silent too.
        let inView = window.occlusionState.contains(.visible)
        check(VideoWallpaperView.heard.count == (inView ? 1 : 0), "sound: only the preview while listening (in view: \(inView))")
        host.isListening = false
        wait(0.5)
        NSApp.sendAction(Selector(("toggleWallpaper")), to: NSApp.delegate, from: nil)
        wait(0.6)
        check(VideoWallpaperView.heard.isEmpty, "sound: silent when hidden")
        PauseController.shared.refresh(force: true)
        wait(0.4)
        check(VideoWallpaperView.heard.isEmpty, "sound: stays silent when hidden")
        NSApp.sendAction(Selector(("toggleWallpaper")), to: NSApp.delegate, from: nil)
        wait(3) { VideoWallpaperView.heard.count == 1 }
        check(VideoWallpaperView.heard.count == 1, "sound: back when shown again")
        use(card(.template("space")))
        wait(1.2)
        check(VideoWallpaperView.heard.isEmpty, "sound: none with a template")
    }

    private func testPhoto() {
        tab(0)
        guard let source = TemplateImages.url(forName: "photo-forest") else { return check(false, "a photo") }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("Photo test \(getpid()).jpg")
        try? FileManager.default.copyItem(at: source, to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }
        let count = saved.playlist.count
        host.importVideos([copy])
        wait(5) { self.host.pickedVideo?.title.hasPrefix("Photo test") == true }
        guard let photo = host.pickedVideo, photo.isPhoto else { return check(false, "photo in preview") }
        check(control("volume", NSSlider.self) == nil && control("amount", NSSlider.self)?.isEnabled == false, "photo has its own options")
        press("save")
        for (index, effect) in TemplateAnimation.forPhotos.enumerated() {
            pick("effect", index)
            check(host.pickedVideo?.effect == effect && control("amount", NSSlider.self)?.isEnabled == (effect != .none), "effect \(effect.rawValue)")
            press("save")
            func state() -> [String: Any]? { (desktop as? WallpaperView)?.diagnosticState() }
            wait(3) { state()?["animation"] as? String == effect.rawValue }
            check(state()?["animation"] as? String == effect.rawValue && state()?["imageLoaded"] as? Bool == true, "\(effect.rawValue) over the photo on the desktop")
        }
        slide("amount", 0.8)
        flip("zooms")
        press("save")
        let item = saved.selectedVideo!
        check(item.amount > 1.2 && !item.zooms, "photo options saved")
        host.remove(item)
        wait()
        check(saved.playlist.count == count && !FileManager.default.fileExists(atPath: item.path), "photo removed")
    }

    private func testAppRules() {
        tab(1)
        press("more")
        window.contentView?.all(AppRulesView.self).first?.add("com.apple.finder", "Finder")
        wait()
        check(saved.appRules == [AppRule(app: "com.apple.finder", name: "Finder")], "rule added")
        for (index, action) in AppRule.Action.allCases.enumerated() {
            pick("appRule0", index)
            check(saved.appRules.first?.action == action, "rule \(action.rawValue)")
        }
        press("removeApp0")
        check(saved.appRules.isEmpty && control("appRule0", NSPopUpButton.self) == nil && control("addApp", NSButton.self) != nil, "rule removed")
        press("more")
    }

    private func testSettings() {
        tab(1)
        press("more")
        for situation in Situation.allCases {
            let before = saved[situation]
            for (index, reaction) in situation.choices.enumerated() {
                pick(situation.rawValue, index)
                check(saved[situation] == reaction, "\(situation.rawValue): \(reaction.rawValue)")
            }
            pick(situation.rawValue, situation.choices.firstIndex(of: before)!)
        }
        for (x, profile) in zip([0.1, 0.5, 0.9], Quality.Profile.allCases) {
            click(control("profile", NSSegmentedControl.self), x: x, "profile")
            check(saved.quality == profile.quality, "profile \(profile)")
        }
        pick("qualityHeight", 2)
        check(saved.quality == Quality(height: 1080, fps: 0) && control("profile", NSSegmentedControl.self)?.selectedSegment == -1, "own combination")
        click(control("profile", NSSegmentedControl.self), x: 0.5, "profile")
        for (id, path) in [("mute", \WallpaperSettings.muted), ("updates", \.checkForUpdates)] {
            let before = saved[keyPath: path]
            flip(id)
            check(saved[keyPath: path] != before, "\(id) applies right away")
            flip(id)
            check(saved[keyPath: path] == before, "\(id) back")
        }
        press("more")
    }

    private func testThemes() {
        tab(1)
        for theme in UITheme.allCases {
            click(window.contentView?.all(UIThemeCardView.self).first { $0.theme == theme }, theme.rawValue)
            check(saved.uiTheme == theme, "theme \(theme.rawValue)")
            for (x, dark) in [(0.5, false), (0.84, true)] {
                click(control("appearance", NSSegmentedControl.self), x: x, "appearance")
                check((window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua) == dark, "\(theme.rawValue) dark=\(dark)")
            }
        }
    }

    private func testLanguage() {
        tab(0)
        let other = host.draft.templateID == "foto-forest" && host.draft.mode == .animated ? "space" : "foto-forest"
        click(card(.template(other)), other)
        tab(1)
        for (index, title) in [(1, "Instellingen"), (0, "Settings"), (2, AppLanguage.system.code == "nl" ? "Instellingen" : "Settings"), (0, "Settings")] {
            pick("language", index)
            wait(1) { self.control("tabs", NSSegmentedControl.self)?.label(forSegment: 1) == title }
            check(control("tabs", NSSegmentedControl.self)?.label(forSegment: 1) == title, "language \(index): \(title)")
        }
        check(host.draft.templateID == other && host.hasChanges, "unsaved choice survives a language change")
        host.cancel()
    }

    private func testAddAndRemove() {
        tab(0)
        guard let source = saved.playlist.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else { return check(false, "a video to add") }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("Self test \(getpid()).mp4")
        try? FileManager.default.copyItem(atPath: source.path, toPath: copy.path)
        defer { try? FileManager.default.removeItem(at: copy) }
        let before = saved
        host.importVideos([copy])
        wait()
        guard let added = host.pickedVideo, added.title.hasPrefix("Self test") else { return check(false, "added video in preview") }
        check(saved.playlist.count == before.playlist.count + 1 && saved.selectedVideo?.id == before.selectedVideo?.id && saved.mode == before.mode, "added, desktop unchanged")
        check(added.volume == 0 && host.hasChanges && card(.video(added.id))?.isSelected == true, "new video is silent and selected")
        check(FileManager.default.fileExists(atPath: added.path), "copied to the library")
        press("save")
        check(saved.selectedVideo?.id == added.id && saved.mode == .video, "added video saved")
        check(card(.template("space"))?.menu(for: NSEvent()) == nil, "templates cannot be removed")
        click(card(.video(added.id)), x: 0.88, y: 0.82, "bin on the picture")
        wait(1.5) { self.window.attachedSheet != nil }
        let confirm = window.attachedSheet?.contentView?.all(NSButton.self).first { $0.title == L("Remove") }
        check(confirm != nil, "asks before removing")
        confirm?.performClick(nil)
        wait(2) { self.saved.playlist.count == before.playlist.count }
        check(saved.playlist.map(\.id) == before.playlist.map(\.id) && !FileManager.default.fileExists(atPath: added.path) && !host.hasChanges, "removed again")
    }

    private func testClose() {
        tab(0)
        let other = host.draft.mode == .animated && host.draft.templateID == "foto-forest" ? "space" : "foto-forest"
        let before = saved
        for (answer, stays) in [(L("Cancel"), true), (L("Don't Save"), false)] {
            click(card(.template(other)), other)
            window.performClose(nil)
            wait(1.5) { self.window.attachedSheet != nil }
            let button = window.attachedSheet?.contentView?.all(NSButton.self).first { $0.title == answer }
            check(button != nil, "asks before closing")
            button?.performClick(nil)
            wait(2) { self.window.attachedSheet == nil && self.window.isVisible == stays }
            check(window.isVisible == stays && saved.templateID == before.templateID && saved.mode == before.mode, "\(answer): window open = \(stays)")
        }
        check(!host.hasChanges, "changes dropped")
    }
}
#endif
