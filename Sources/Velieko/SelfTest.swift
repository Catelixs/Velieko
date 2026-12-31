#if DEBUG
import AppKit
import AVFoundation
import UniformTypeIdentifiers

/// Clicks through the window with real mouse events and checks the result
/// (`--self-test <report>`). Only part of debug builds.
final class SelfTest {
    private let host: SettingsWindowController
    private var window: NSWindow { host.window! }
    private var lines: [String] = []
    private var slowest: (ms: Double, name: String) = (0, "")
    private var saved: WallpaperSettings { VideoStore.shared.settings }
    /// The one on the main screen.
    private var savedClock: ClockStyle { saved[clock: saved.firstChoice] }

    init(_ host: SettingsWindowController) { self.host = host }

    // Hang detector: how long the main thread was busy after each click.
    private var lastClick = "start"
    private var stalls: [String: Double] = [:]
    private var pinging = true
    private func watchMainThread() {
        let queue = DispatchQueue(label: "selftest.hang")
        func ping() {
            guard pinging else { return }
            let sent = Date()
            DispatchQueue.main.async { [self] in
                let ms = Date().timeIntervalSince(sent) * 1000
                if ms > (stalls[lastClick] ?? 0) { stalls[lastClick] = ms }
                if ms > 150 { FileHandle.standardError.write("STALL \(Int(ms)) after \(lastClick)\n".data(using: .utf8)!) }
                queue.asyncAfter(deadline: .now() + 0.005) { ping() }
            }
        }
        queue.async { ping() }
    }

    func run(report: String) {
        watchMainThread()
        let environment = ProcessInfo.processInfo.environment
        // `SELFTEST_BACKGROUND=1`: do the same clicks while another app is in front.
        if environment["SELFTEST_BACKGROUND"] != nil {
            NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.finder" }?.activate(options: [])
            NSApp.deactivate()
            wait(2) { !NSApp.isActive }
            check(!NSApp.isActive, "app is in the background")
        }
        // Only when asked for: this one changes the real lock screen's wallpaper.
        if environment["SELFTEST"] == "real" { testRealLockScreen() }
        for (name, test) in [("save", testSaveAndCancel), ("volume", testVolumePerVideo), ("video", testVideoOptions), ("rotation", testRotation),
                             ("places", testPlaces), ("system", testSystem), ("screens", testScreens), ("photo", testPhoto), ("clock", testClock), ("ownClock", testOwnClock), ("hints", testHints), ("match", testMatch), ("place", testPlace), ("depth", testDepth), ("front", testFront), ("hairPhoto", hairPhoto), ("videoFigures", videoFigures), ("movingBench", movingBench), ("moving", testMoving), ("tour", tour), ("readable", testReadable), ("videoFigure", testVideoFigure), ("energy", testEnergy), ("lessMotion", testLessMotion), ("drawn", testDrawn), ("recover", testRecover), ("sound", testSound), ("quick", testQuickSwitching), ("quickLock", testQuickLock), ("menuBar", testMenuBar), ("menuIcon", testMenuIcon), ("search", testSearch), ("fit", testFit), ("appRules", testAppRules), ("settings", testSettings), ("themes", testThemes), ("look", testLook), ("language", testLanguage), ("empty", testEmpty),
                             ("add", testAddAndRemove), ("gif", testGIF), ("strange", testStrangeInput), ("still", testPauseKeepsPlace), ("asleep", testLostMessage), ("hunt", testHunt), ("huntLock", testHuntLock), ("stress", testStress), ("close", testClose)]
        where environment["SELFTEST"] == nil || environment["SELFTEST"] == name {
            WallpaperSettings.allShareForTest = ["match", "depth", "front"].contains(name)
            autoreleasepool { test() }
            WallpaperSettings.allShareForTest = false
            // Someone closed or used the test window: the rest says nothing.
            if name != "close", !window.isVisible { check(false, "\(name): the test window was closed by someone else"); break }
            wait(3) { VideoWallpaperView.alive <= 2 }
            // One on the desktop of each screen and one in the preview.
            let most = WallpaperScreen.all.count + 1
            check(VideoWallpaperView.alive <= most, "\(name): no old players kept (\(VideoWallpaperView.alive))")
        }
        check(Updater.isNewer("0.10.0", than: "0.9.2") && Updater.isNewer("1.0", than: "0.9")
              && !Updater.isNewer("0.6.0", than: "0.6.0") && !Updater.isNewer("0.5.9", than: "0.6.0"), "compare versions")
        func answer(_ tag: String, _ address: String, _ digest: String = "sha256:" + String(repeating: "a", count: 64)) -> Updater.Release? {
            let json: [String: Any] = ["tag_name": tag, "assets": [["name": "Velieko.dmg", "browser_download_url": address, "digest": digest]]]
            return (try? JSONSerialization.data(withJSONObject: json)).flatMap(Updater.release)
        }
        let ours = "https://github.com/Catelixs/Velieko/releases/download/v1.6.0/Velieko.dmg"
        check(answer("v1.6.0", ours)?.version == "1.6.0", "update: our own release")
        check(answer("v1.6.0", "https://evil.example/Catelixs/Velieko/releases/download/v1.6.0/Velieko.dmg") == nil
              && answer("v1.6.0", "https://github.com/someone/else/releases/download/v1/Velieko.dmg") == nil
              && answer("v1.6.0", "http://github.com/Catelixs/Velieko/releases/download/v1.6.0/Velieko.dmg") == nil
              && answer("1.6.0; rm -rf ~", ours) == nil && answer("v1.6.0", ours, "sha256:abc") == nil, "update: refuses another place, version or digest")
        let sideways = ["https://github.com/Catelixs/Velieko/releases/download/v1/%2e%2e/%2E%2E/%2e%2e/evil/x/releases/download/Velieko.dmg",
                        "https://github.com/Catelixs/Velieko/releases/download/../../../evil/Velieko.dmg",
                        "https://github.com.evil.example/Catelixs/Velieko/releases/download/v1/Velieko.dmg",
                        "https://github.com@evil.example/Catelixs/Velieko/releases/download/v1/Velieko.dmg",
                        "https://github.com./Catelixs/Velieko/releases/download/v1/Velieko.dmg",
                        "https://gіthub.com/Catelixs/Velieko/releases/download/v1/Velieko.dmg",
                        "file:///Catelixs/Velieko/releases/download/v1/Velieko.dmg",
                        "https://github.com/Catelixs/Velieko-evil/releases/download/v1/Velieko.dmg",
                        "https://github.com/Catelixs/Velieko/releases/downloadx/v1/Velieko.dmg", ""]
        check(sideways.allSatisfy { answer("v1.6.0", $0) == nil }, "update: refuses look-alike places")
        check(answer("v1.6.0", ours, "sha256:" + String(repeating: "z", count: 64)) == nil && answer("v1.6.0", ours, "sha256:" + String(repeating: "é", count: 64)) == nil && answer("v1.6.0", ours, "sha256:" + String(repeating: "Ａ", count: 64)) == nil
              && answer("v１.６.０", ours) == nil && answer("v1.6.0\n", ours) == nil && answer("v" + String(repeating: "9", count: 30), ours) == nil, "update: refuses a strange digest or version")
        // An update must be signed with the family certificate, not just signed.
        let signing = FileManager.default.temporaryDirectory.appendingPathComponent("Velieko-SignTest-\(UUID().uuidString)", isDirectory: true)
        let adHoc = signing.appendingPathComponent("true")
        try? FileManager.default.createDirectory(at: signing, withIntermediateDirectories: true)
        try? FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: adHoc.path)
        let signer = Process()
        signer.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        signer.arguments = ["--force", "-s", "-", "-i", AppInfo.bundleID, adHoc.path]
        signer.standardError = FileHandle.nullDevice
        try? signer.run(); signer.waitUntilExit()
        check(signer.terminationStatus == 0 && !Updater.isSignedByUs(adHoc) && !Updater.isSignedByUs(URL(fileURLWithPath: "/usr/bin/true"))
              && !Updater.isSignedByUs(signing.appendingPathComponent("missing.app")), "update: refuses an app signed by someone else (ad hoc, Apple, none)")
        try? FileManager.default.removeItem(at: signing)
        // A clean copy of a family app that is signed with the certificate (the one in Applications may carry a
        // custom icon from Ikooniko, which the strict check refuses as it should). The original is only read.
        let familyCopy = FileManager.default.temporaryDirectory.appendingPathComponent("Velieko-FamilyTest-\(UUID().uuidString)", isDirectory: true)
        for name in ["Widiko", "Curviko", "Dockiko", "Ikooniko"] where FileManager.default.fileExists(atPath: "/Applications/\(name).app") {
            let copy = familyCopy.appendingPathComponent("\(name).app")
            let ditto = Process()
            ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            ditto.arguments = ["--norsrc", "--noextattr", "--noqtn", "/Applications/\(name).app", copy.path]
            try? ditto.run(); ditto.waitUntilExit()
            try? FileManager.default.removeItem(at: copy.appendingPathComponent("Icon\r"))
            let id = "io.github.catelixs.\(name.lowercased())"
            guard Updater.isSignedByUs(copy, as: id) else { continue }
            check(!Updater.isSignedByUs(copy), "update: accepts our certificate, but only for Velieko itself (\(name))")
            break
        }
        try? FileManager.default.removeItem(at: familyCopy)
        // A video loops where its picture ends, not where a longer sound track ends.
        func loop(_ duration: Double?, _ picture: (Double, Double)?, _ trim: (Double, Double) = (0, 0)) -> String {
            let range = picture.map { CMTimeRange(start: CMTime(seconds: $0.0, preferredTimescale: 600), end: CMTime(seconds: $0.1, preferredTimescale: 600)) }
            guard let found = VideoWallpaperView.loopRange(duration: duration, picture: range, trimStart: trim.0, trimEnd: trim.1) else { return "all" }
            return String(format: "%.2f-%.2f", CMTimeGetSeconds(found.start), CMTimeGetSeconds(found.end))
        }
        let loops = [loop(10, (0, 10)), loop(10, (0, 9.5)), loop(10, nil), loop(nil, (0, 9)), loop(10, (0, 9.5), (2, 5)), loop(10, (0, 9.5), (2, 9.8)), loop(10, (0.5, 10)), loop(10, (0, 0.05))]
        check(loops == ["all", "0.00-9.50", "all", "all", "2.00-5.00", "2.00-9.50", "0.50-10.00", "all"], "video: loops where the picture ends (\(loops))")
        // A download stops once it is too large, instead of filling the disk first.
        let big = FileManager.default.temporaryDirectory.appendingPathComponent("Velieko-BigTest-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: big.path, contents: Data(count: 3_000_000))
        let found = Guarded<[String]>([])
        var outcomes: [String] { found.withLock { $0 } }
        for cap in [Int64(1_000_000), 10_000_000] {
            Task {
                do {
                    let (file, _) = try await CappedDownload.fetch(URLRequest(url: big), maxBytes: cap)
                    let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0
                    try? FileManager.default.removeItem(at: file)
                    found.withLock { $0.append("\(cap):\(size)") }
                } catch is CappedDownload.TooLarge { found.withLock { $0.append("\(cap):large") } } catch { found.withLock { $0.append("\(cap):\(error)") } }
            }
            wait(10) { outcomes.count == (cap == 1_000_000 ? 1 : 2) }
        }
        check(outcomes == ["1000000:large", "10000000:3000000"], "download: stops when too large, keeps a file that fits (\(outcomes))")
        // 20 at once: all stop, none is left behind on the disk.
        let leftBefore = (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path))?.filter { $0.hasPrefix("Velieko-Download-") }.count ?? 0
        let stopped = Guarded(0)
        var many: Int { stopped.withLock { $0 } }
        for _ in 0..<20 {
            Task {
                let result = try? await CappedDownload.fetch(URLRequest(url: big), maxBytes: 1_000_000)
                if let (file, _) = result { try? FileManager.default.removeItem(at: file) } else { stopped.withLock { $0 += 1 } }
            }
        }
        wait(20) { many == 20 }
        let leftAfter = (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path))?.filter { $0.hasPrefix("Velieko-Download-") }.count ?? 0
        check(many == 20 && leftAfter == leftBefore, "download: 20 at once all stop, nothing left behind (\(many), \(leftAfter - leftBefore))")
        try? FileManager.default.removeItem(at: big)
        lines.append(String(format: "slowest click: %.0f ms (%@)", slowest.ms, slowest.name))
        pinging = false
        for (name, ms) in stalls.sorted(by: { $0.value > $1.value }).prefix(15) { lines.append(String(format: "stall %5.0f ms after %@", ms, name)) }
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
        lastClick = name
        NSApp.postEvent(event(.leftMouseUp), atStart: false)
        window.sendEvent(event(.leftMouseDown))
        let ms = Date().timeIntervalSince(start) * 1000
        if ms > slowest.ms { slowest = (ms, name) }
        wait()
    }

    private func slide(_ id: String, _ x: CGFloat) { click(control(id, NSSlider.self), x: x, id) }
    private func flip(_ id: String) { click(control(id, NSSwitch.self), id) }
    private func press(_ id: String) { click(control(id, NSButton.self), id) }
    private func tab(_ index: Int) { press("tab\(index)") }
    /// The settings and sliders you rarely need, shown or hidden again.
    private func more(_ isOn: Bool) { if (control("addApp", NSButton.self) != nil) != isOn { press("more"); wait(0.3) } }
    private func moreLook(_ isOn: Bool) { if (control("corners", NSSlider.self) != nil) != isOn { press("moreLook") } }
    /// What stands behind the dots; the menu itself would hold the test up.
    private func dots(_ title: String) {
        guard let item = control("wallpaperMore", DotsButton.self)?.items.first(where: { $0.title == title }), let action = item.action else { return check(false, "dots: no \(title)") }
        NSApp.sendAction(action, to: item.target, from: item)
        wait()
    }

    /// A menu blocks while it is open, so the choice is made directly.
    private func pick(_ id: String, _ index: Int) {
        guard let popup = control(id, NSPopUpButton.self) else { return check(false, "\(id): not found") }
        lastClick = id
        popup.selectItem(at: index)
        popup.sendAction(popup.action, to: popup.target)
        wait()
    }

    private func pick(_ id: String, titled title: String) {
        guard let index = control(id, NSPopUpButton.self)?.indexOfItem(withTitle: title), index >= 0 else { return check(false, "\(id): no \(title)") }
        pick(id, index)
    }

    /// What the buttons of the places show: the screens, lock screen and screen saver.
    private func pictures() -> [CGImage?] { window.contentView?.all(PlaceButton.self).map(\.shownPicture) ?? [] }

    private var desktop: NSView? {
        NSApp.windows.last { $0.isVisible && $0.level.rawValue == Int(CGWindowLevelForKey(.desktopWindow)) && $0.identifier != DesktopWindowController.leavingID }?.contentView
    }
    private var heard: Double { (desktop as? VideoWallpaperView)?.diagnosticState()["volume"] as? Double ?? -1 }
    /// Whether the sound track of the desktop video is decoded; nil for a video without sound.
    private var soundTrack: Bool? { (desktop as? VideoWallpaperView)?.diagnosticState()["soundTrack"] as? Bool }

    // MARK: - Tests

    enum TestPictures {
        static func flat(white: CGFloat) -> CGImage {
            let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(CGColor(gray: white, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            return context.makeImage()!
        }
    }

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
        // A folder that cannot be written is like a full disk: then it does not say "Saved".
        let support = VideoStore.fileURL.deletingLastPathComponent().path
        try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: support)
        click(card(.template("dunes")), "dunes")
        press("save")
        let said = host.diagnostics["status"] as? String ?? ""
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: support)
        check(!VideoStore.shared.isSaved && said.contains(L("This could not be saved, so it is gone after a restart. Is the disk full? Make room and save again.")), "says so when saving failed (\(said))")
        wait(0.3)
        check(host.hasChanges && control("save", NSButton.self)?.isEnabled == true, "Save stays there to try again")
        press("save")
        let onDisk = (try? Data(contentsOf: VideoStore.fileURL)).flatMap { try? JSONDecoder().decode(WallpaperSettings.self, from: $0) }
        check(VideoStore.shared.isSaved && !host.hasChanges && onDisk?.templateID == "dunes", "and works once there is room")
        VideoStore.shared.update { $0 = before }
        host.reloadFromStore()
        for id in ["foto-forest", "mountain-day"] {
            click(card(.template(id)), id)
            press("save")
            wait(2) { (self.desktop as? WallpaperView)?.diagnosticState()["template"] as? String == id }
            check(saved.templateID == id && saved.mode == .animated && !host.hasChanges, "\(id) saved")
            check((desktop as? WallpaperView)?.diagnosticState()["template"] as? String == id, "\(id) on the desktop")
            check(card(.template(id))?.isSelected == true && pictures()[0] != nil, "\(id) marked as in use")
        }
        for template in WallpaperTemplates.all where template.videoName != nil {
            click(card(.template(template.id)), template.id)
            press("save")
            let name = template.videoName! + ".mp4"
            wait(4) { let state = (self.desktop as? VideoWallpaperView)?.diagnosticState(); return state?["file"] as? String == name && state?["playback"] as? String == "playing" }
            let state = (desktop as? VideoWallpaperView)?.diagnosticState()
            check(state?["file"] as? String == name && state?["playback"] as? String == "playing" && heard == 0, "\(name) plays on the desktop without sound (\(state?["file"] as? String ?? "-"), \(state?["playback"] as? String ?? "-"), \(heard))")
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
            check(soundTrack != true, "quiet desktop does not decode its sound (\(String(describing: soundTrack)))")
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
            wait(2) { self.soundTrack != false }
            check(soundTrack != false, "sound track of video \(index) is on (\(String(describing: soundTrack)))")
        }
        // Muted and heard again 200 times in a row (apps switching quickly): the last one counts, and it keeps playing.
        if let desktop = desktop as? VideoWallpaperView {
            let volume = heard
            for i in 0..<200 { desktop.update(muted: i % 2 == 0, volume: volume, speed: 1) }
            desktop.update(muted: false, volume: volume, speed: 1)
            wait(2) { self.soundTrack != false }
            let state = desktop.diagnosticState()
            check(soundTrack != false && abs(heard - volume) < 0.01 && state["playback"] as? String == "playing", "sound on and off 200 times: heard and playing at the end")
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
        press("videoMore")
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
        press("fineBack")
        check(control("speed", NSSlider.self) == nil && control("volume", NSSlider.self) != nil, "back from speed, start and end")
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
        // Which ones take part: the circle on the card.
        let last = saved.playlist.last!
        func tickLast() { click(card(.video(last.id)), x: 0.9, y: 0.32, "circle on the picture") }
        check(card(.video(last.id))?.takesTurns == true, "every video takes turns at first")
        let before = host.picked
        tickLast()
        check(card(.video(last.id))?.takesTurns == false && host.picked == before, "circle only leaves it out")
        press("save")
        check(!saved.turns.contains { $0.id == last.id } && saved.turns.count == saved.playlist.count - 1, "left out saved")
        tickLast()
        check(card(.video(last.id))?.takesTurns == true, "takes part again")
        // With the time of day: lighter by day, darker at night.
        guard let interval = control("rotationInterval", NSPopUpButton.self) else { return check(false, "rotationInterval: not found") }
        pick("rotationInterval", interval.numberOfItems - 2)
        check(host.draft.rotationByDayPart && control("rotationRandom", NSButton.self) == nil, "time of day: no random order")
        press("save")
        check(saved.rotationByDayPart && saved.rotationIntervalMinutes == 10, "time of day saved, minutes kept")
        func fits() -> Bool {
            let turns = saved.turns.filter(\.fileExists)
            guard turns.allSatisfy({ DayFit.lightnessForTest($0) != nil }) else { return false }
            return DayFit.candidates(turns, for: .now) { DayFit.lightnessForTest($0)! }.contains { $0.id == saved.selectedVideo?.id }
        }
        wait(8, until: fits)
        check(fits(), "time of day: a wallpaper that fits \(DayPart.now) is shown")
        let four = saved.playlist + saved.playlist.prefix(1)
        check(Set(DayPart.allCases.map { DayFit.fitting(four, for: $0).first?.id }).count == 3
              && DayFit.fitting(Array(four.prefix(2)), for: .night).first?.id == four[0].id
              && DayFit.fitting(Array(four.prefix(2)), for: .afternoon).first?.id == four[1].id, "darkest at night, lightest in the afternoon")
        // Choose yourself when one comes.
        var a = four[0], b = four[1], c = four[2]
        a.when = .night; b.when = .dark
        let light: (VideoItem) -> Double = { $0.id == four[0].id ? 0.9 : $0.id == four[1].id ? 0.5 : 0.1 }
        // The darkest automatic one fits the night too.
        check(Set(DayFit.candidates([a, b, c], for: .night, lightness: light).map(\.id)) == [a.id, b.id, c.id]
              && DayFit.candidates([a, b, c], for: .evening, lightness: light).map(\.id) == [b.id]
              && DayFit.candidates([a, b, c], for: .afternoon, lightness: light).map(\.id) == [c.id], "own choice of when: night, evening, and the rest by day")
        a.when = .morning; b.when = .morning; c.when = .morning
        check(DayFit.candidates([a, b, c], for: .night, lightness: light).count == 1, "nothing meant for the night: still one is shown")
        click(card(.video(saved.selectedVideo!.id)), "the one shown")
        guard let whenMenu = control("when", NSPopUpButton.self) else { return check(false, "when: not found") }
        check(whenMenu.numberOfItems == DayChoice.allCases.count && whenMenu.indexOfSelectedItem == 0, "when: automatic at first")
        let shownID = saved.selectedVideo!.id
        pick("when", DayChoice.allCases.firstIndex(of: .night)!)
        check(host.draft.playlist.first { $0.id == shownID }?.when == .night, "when: night in the draft")
        press("save")
        check(saved.playlist.first { $0.id == shownID }?.when == .night, "when: night saved")
        let others = saved.turns.filter { $0.id != shownID }
        if DayPart.now != .night, !others.isEmpty {
            wait(8) { saved.selectedVideo?.id != shownID }
            check(saved.selectedVideo?.id != shownID, "when: a night one goes away by day")
        }
        click(card(.video(shownID)), "the night one")
        pick("when", 0)
        press("save")
        check(saved.playlist.allSatisfy { $0.when == .automatic }, "when: automatic again")
        check(DayFit.lightness(of: TestPictures.flat(white: 1)) ?? 0 > 0.95 && DayFit.lightness(of: TestPictures.flat(white: 0)) ?? 1 < 0.05, "lightness of white and black")
        // The colours for Dockiko go from the top of the picture to the bottom: red above, blue below.
        let split = CGContext(data: nil, width: 8, height: 10, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        split.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1)); split.fill(CGRect(x: 0, y: 0, width: 8, height: 5))
        split.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); split.fill(CGRect(x: 0, y: 5, width: 8, height: 5))
        let bands = VeliekoLink.hex(VeliekoLink.colours(of: split.makeImage()!))?.split(separator: ",") ?? []
        check(bands.count == 5 && bands.first?.hasPrefix("#F") == true && bands.last?.hasSuffix("F") == true && bands.allSatisfy { $0.count == 7 },
              "wallpaper colours, top to bottom: \(bands.joined(separator: ","))")
        // At set times, such as 14:00 and 20:30.
        guard let times = control("rotationInterval", NSPopUpButton.self) else { return check(false, "rotationInterval: not found") }
        pick("rotationInterval", times.numberOfItems - 1)
        check(host.draft.rotationAtTimes && !host.draft.rotationByDayPart && control("rotationRandom", NSButton.self) == nil
              && host.draft.turns.allSatisfy { $0.startMinute != nil }, "set times: each one gets a time")
        check(Set(host.draft.turns.compactMap(\.startMinute)).count == host.draft.turns.count, "set times: no two at the same time")
        press("save")
        check(saved.rotationAtTimes && !saved.rotationByDayPart && saved.turns.allSatisfy { $0.startMinute != nil }, "set times saved")
        var x = four[0], y = four[1], z = four[2]
        x.startMinute = 14 * 60; y.startMinute = 20 * 60 + 30
        check(TimeTable.current([x, y], at: 600)?.id == y.id && TimeTable.current([x, y], at: 840)?.id == x.id
              && TimeTable.current([x, y], at: 1229)?.id == x.id && TimeTable.current([x, y], at: 1230)?.id == y.id, "set times: 14:00 until 20:30, then until 14:00")
        let one = Calendar.current.date(bySettingHour: 13, minute: 0, second: 0, of: Date())!
        check(Calendar.current.dateComponents([.hour, .minute], from: TimeTable.nextChange([x, y], after: one)) == DateComponents(hour: 14, minute: 0)
              && TimeTable.nextChange([x, y], after: one.addingTimeInterval(8 * 3600)) > one.addingTimeInterval(20 * 3600), "set times: the next change")
        z.startMinute = nil
        check(TimeTable.freeMinute(taken: []) == 480 && TimeTable.freeMinute(taken: [480]) == 1200 && TimeTable.freeMinute(taken: [480, 1200]) == 840
              && TimeTable.freeMinute(taken: [480, 840, 1200]) == 120 && TimeTable.freeMinute(taken: [840, 1230]) == 300, "set times: a new one goes in the biggest free stretch")
        var added = saved
        added.playlist.append(VideoItem(path: z.path, name: "new"))
        added.fillStartTimes()
        check(added.playlist.last?.startMinute != nil && Set(added.turns.compactMap(\.startMinute)).count == added.turns.count, "set times: an added one gets a free time")
        check(TimeTable.minute(of: z, in: [x, y, z]) == 0 && TimeTable.standardMinute(1, of: 2) == 20 * 60 && TimeTable.label(20 * 60 + 30).contains("30"), "set times: spread over the day")
        if let other = saved.turns.first(where: { $0.id != saved.selectedVideo?.id }) {
            let now = Int(DayPart.minute(of: Date())) / TimeTable.step * TimeTable.step
            click(card(.video(other.id)), "another one")
            guard let from = control("startTime", NSPopUpButton.self) else { return check(false, "startTime: not found") }
            check(from.numberOfItems == 48 && from.selectedTag() == TimeTable.choices.firstIndex(of: other.startMinute!), "from: its own time")
            pick("startTime", TimeTable.choices.firstIndex(of: now)!)
            press("save")
            check(saved.playlist.first { $0.id == other.id }?.startMinute == now, "from: saved")
            let wanted = TimeTable.current(saved.turns.filter(\.fileExists), at: Int(DayPart.minute(of: Date())))?.id
            wait(5) { saved.selectedVideo?.id == wanted }
            check(saved.selectedVideo?.id == wanted && (wanted == other.id || saved.turns.contains { $0.id != other.id && $0.startMinute == now }), "set times: the one whose time came is shown")
        }
        pick("rotationInterval", 2)
        check(!host.draft.rotationByDayPart && !host.draft.rotationAtTimes && host.draft.rotationIntervalMinutes == 10 && control("rotationRandom", NSButton.self) != nil, "back to every 10 minutes")
        press("save")
        check(!saved.rotationByDayPart && !saved.rotationAtTimes, "every 10 minutes saved")
        press("lockScreen")
        check(control("rotation", NSSwitch.self) == nil && card(.video(last.id))?.takesTurns == nil, "lock screen: one wallpaper, no turns")
        press("screen0")
        click(card(.template("space")), "space")
        check(!host.draft.rotationEnabled, "a template does not take turns")
        flip("rotation")
        check(host.draft.rotationEnabled && host.draft.mode == .video && host.pickedVideo != nil, "taking turns begins with a video")
        press("save")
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
        press("screen0")
        click(card(.template("space")), "space")
        check(isOn("screen0") && !isOn("lockScreen") && at(main) == space && at(.lock) == nil && at(.saver) == nil, "only for the chosen place")
        let before = pictures()
        check(before[0] != nil && before[1] == nil && before[2] == nil, "pictures: only the desktop shows one")
        press("lockScreen")
        check(isOn("lockScreen") && !isOn("screen0") && !isOn("screenSaver") && !host.isPlaceOn, "one place at a time")
        check(preview?.empty == L("No wallpaper from Velieko on your lock screen yet") && preview?.alphaValue == 1, "lock screen off: no wallpaper that looks chosen")
        check(at(.lock) == nil, "looking at a place changes nothing")
        click(card(.template("aurora")), "aurora")
        check(at(.lock) == aurora && at(main) == space && at(.saver) == nil && host.isPlaceOn, "lock screen has its own")
        check(card(.template("aurora"))?.isSelected == true && card(.template("space"))?.isSelected == false, "one selected")
        wait(3) { pictures()[1] != nil }
        check(pictures()[0] === before[0] && pictures()[1] != nil && pictures()[1] !== before[0] && pictures()[2] == nil, "the picture of the chosen place changes, the others stay")
        check(control("listen", NSButton.self) == nil && control("volume", NSSlider.self) == nil, "no sound options on the lock screen")
        click(card(.video(video.id)), "video")
        check(at(.lock) == video.id.uuidString && card(.template("aurora"))?.isSelected == false, "another one takes its place")
        check(control("speed", NSSlider.self) == nil && control("volume", NSSlider.self) == nil, "no video options on the lock screen")
        // It says when the lock screen will not move, with a button to change that.
        let moves = saved.liveLockScreen, possible = SystemVideoController.isPossible
        check((control("makeItMove", NSButton.self) != nil) == !moves && (control("wallpaperSettings", NSButton.self) != nil) == (moves && !possible),
              "lock screen says if it stays still (on: \(moves), possible: \(possible))")
        if !moves {
            press("makeItMove")
            wait(1) { self.control("makeItMove", NSButton.self) == nil }
            check(saved.liveLockScreen && control("makeItMove", NSButton.self) == nil && at(.lock) == video.id.uuidString, "made to move; the choice stays")
            VideoStore.shared.update { $0.liveLockScreen = false }
            host.scheduleRefresh()
            wait()
        }
        if saved.liveLockScreen, possible {
            press("keepItStill")
            wait(1) { self.control("makeItMove", NSButton.self) != nil }
            check(!saved.liveLockScreen && control("makeItMove", NSButton.self) != nil && at(.lock) == video.id.uuidString, "lock screen kept still; the choice stays")
            press("makeItMove")
            wait(1) { self.control("keepItStill", NSButton.self) != nil }
            check(saved.liveLockScreen && control("keepItStill", NSButton.self) != nil, "and moving again")
        }
        press("screenSaver")
        flip("placeOn")
        check(at(.saver) != nil && host.isPlaceOn, "switched on with the wallpaper in the preview")
        click(card(.template("aurora")), "aurora")
        check(host.draft.saverContent.templateID == "aurora" && host.draft.saverContent.video?.path.hasSuffix("aurora.mp4") == true
              && host.draft.lockContent.video?.id == video.id && at(main) == space, "each place has its own wallpaper")
        press("screen0")
        check(host.picked == space && card(.template("space"))?.isSelected == true, "back to the desktop's own")
        click(card(.template("aurora")), "aurora")
        check(at(main) == aurora && at(.lock) == video.id.uuidString, "desktop changes alone")
        press("lockScreen")
        flip("placeOn")
        check(at(.lock) == nil && !host.draft.onLock && at(.saver) == aurora, "lock screen off")
        check(host.hasChanges && !saved.onLock && !saved.useAsScreenSaver && saved.choice(at: main) == start.choice(at: main), "nothing applied yet")
        press("screen0")
        dots(L("Use everywhere"))
        check(Place.all.allSatisfy { at($0) == aurora } && control("wallpaperMore", DotsButton.self)?.items.contains { $0.title == L("Use everywhere") } == false, "everywhere; then there is nothing left to ask")
        check(Set(pictures().map { $0.map { ObjectIdentifier($0) } }).count == 1 && pictures()[0] != nil, "the same picture everywhere")
        press("cancel")
        check(!host.hasChanges && host.picked == saved.firstChoice && at(.saver) == nil, "cancel restores the places")

        // A change on the desktop, by hand or by taking turns, stays there.
        var settings = saved
        settings.set(space, at: .lock)
        settings.set(aurora, at: main)
        settings.choose(video.id.uuidString)
        check(settings.choice(at: .lock) == space && settings.choice(at: .saver) == nil, "lock screen does not follow the desktop")
        // Up to 1.0.1 it could follow.
        settings = saved
        settings.onLock = true
        settings.lockWallpaper = nil
        settings.pinSystemPlaces()
        check(settings.lockWallpaper == settings.firstChoice, "old settings keep what they showed")

        // A removed video: the lock screen takes over the desktop's.
        settings = saved
        settings.choose(space)
        settings.set(video.id.uuidString, at: .lock)
        settings.playlist.removeAll { $0.id == video.id }
        settings.forget(video)
        settings.pinSystemPlaces()
        check(settings.choice(at: .lock) == space && settings.lockWallpaper == space, "removed video leaves the lock screen")

        // Nothing on the desktop, and back again.
        flip("placeOn")
        check(at(main) == nil, "nothing on the desktop")
        press("save")
        wait(3) { self.desktop == nil }
        check(saved.choice(at: main) == nil && desktop == nil, "desktop is empty after saving")
        click(card(.video(video.id)), "video")
        check(host.isPlaceOn, "a click turns the desktop on again")
        press("save")
        let name = URL(fileURLWithPath: video.path).lastPathComponent
        wait(4) { (self.desktop as? VideoWallpaperView)?.diagnosticState()["file"] as? String == name }
        check((desktop as? VideoWallpaperView)?.diagnosticState()["file"] as? String == name, "\(name) on the desktop again")
    }

    /// Moves between settings only; nothing here is used while nothing shows it.
    private func testSystem() {
        tab(2)
        let moving = saved.liveLockScreen
        flip("liveLockScreen")
        check(saved.liveLockScreen != moving && !host.hasChanges, "moving lock screen applies right away")
        flip("liveLockScreen")
        check(saved.liveLockScreen == moving, "moving lock screen back as it was")
        check(control("screenSaverDelay", NSPopUpButton.self) != nil && control("screenSaverNow", NSButton.self) != nil, "screen saver options")
        check(control("mute", NSSwitch.self) != nil && control("lowPower", NSPopUpButton.self) == nil, "the settings everybody meets come first")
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
            NSApp.windows.filter { $0.isVisible && $0.level.rawValue == Int(CGWindowLevelForKey(.desktopWindow)) && $0.identifier != DesktopWindowController.leavingID }.sorted { $0.frame.minX < $1.frame.minX }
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
        press("screen0")
        click(card(.video(video.id)), "video")
        dots(L("Use everywhere"))
        host.change(refresh: true) { $0.set(nil, at: .lock); $0.set(nil, at: .saver) }
        press("save")
        expect([file, file], "one wallpaper on both screens")
        check(volumes().filter { $0 > 0 }.count <= 1 && !saved.perDisplay, "same video on both screens is heard once: \(volumes())")
        // Every screen takes turns, each with another one.
        flip("rotation")
        press("rotationEveryScreen")
        press("save")
        let list = saved.turns.filter(\.fileExists)
        let names = list.map { URL(fileURLWithPath: $0.path).lastPathComponent }
        if let first = list.firstIndex(where: { $0.id == saved.selectedVideo?.id }), list.count > 1 {
            expect([names[first], names[(first + 1) % list.count]], "every screen: the second shows the next one")
            (NSApp.delegate as? AppDelegate)?.stepVideo(forward: true)
            expect([names[(first + 1) % list.count], names[(first + 2) % list.count]], "every screen: both go on together")
        } else { check(false, "every screen: needs two videos") }
        press("rotationEveryScreen")
        flip("rotation")
        click(card(.video(video.id)), "video")
        dots(L("Use everywhere"))
        press("save")
        expect([file, file], "one wallpaper again")
        press("screen1")
        check(control("rotation", NSSwitch.self) == nil, "only the first screen has the switch")
        click(card(.template("space")), "space")
        check(!saved.perDisplay && host.hasChanges, "second screen not applied yet")
        press("save")
        expect([file, "black-hole.mp4"], "each screen its own wallpaper")
        flip("placeOn")
        press("save")
        expect([file], "nothing on the second screen")
        click(card(.template("space")), "space")
        press("save")
        expect([file, "black-hole.mp4"], "second screen back")
        click(card(.video(video.id)), "video")
        press("save")
        expect([file, file], "both the same again")
        check(!saved.perDisplay && saved.screenAssignments.isEmpty, "no separate choices left")
        press("screen0")
    }

    /// "Reduce motion" of macOS. Run with `VELIEKO_LESS_MOTION=1` or `=0`.
    private func testLessMotion() {
        let pause = PauseController.shared, on = PauseController.isMotionReduced
        let before = saved
        defer { VideoStore.shared.update { $0 = before }; host.scheduleRefresh(); wait(0.5) }
        check(WallpaperSettings()[.lessMotion] == .keep, "less motion: nothing changes by itself")
        pause.refresh(force: true)
        check(!pause.isPaused, "less motion: plays until you choose")
        VideoStore.shared.update { $0.uiLook.effect = .snow }
        host.reloadFromStore()
        host.show(.look)
        wait(2) { self.host.isEffectMovingForTest == !on }
        check(host.isEffectMovingForTest == !on, "less motion: snow in the window \(on ? "stands still" : "falls")")
        tab(2)
        more(true)
        guard let menu = control("lessMotion", NSPopUpButton.self) else { return check(false, "less motion: no menu") }
        check(menu.numberOfItems == 2, "less motion: play or pause")
        pick("lessMotion", 1)
        wait(1)
        check(saved[.lessMotion] == .pause && pause.isPaused == on, "less motion: stands still when asked (\(on))")
        if on {
            check(pause.reason == Situation.lessMotion.reason, "less motion: says why")
            pause.toggleUserPause()
            check(!pause.isPaused, "less motion: the shortcut still makes it play")
        }
        pick("lessMotion", 0)
        wait(1)
        check(!pause.isPaused, "less motion: plays again")
        press("more")
    }

    /// Low Power Mode has its own reaction (lighter at first); a hot Mac is
    /// always lighter. Run with `VELIEKO_LOW_POWER=1` or `=0`, and `VELIEKO_HOT=1`.
    private func testEnergy() {
        let pause = PauseController.shared
        let light = Quality.Profile.battery.quality
        func lighter() -> Bool { pause.quality.height != 0 && pause.quality.height <= light.height && pause.quality.fps != 0 && pause.quality.fps <= light.fps }
        // The test home keeps playing on battery, so in Low Power Mode as well until chosen.
        check(saved[.battery] == .keep && saved[.lowPower] == .keep && saved.reactions["lowPower"] == nil, "energy: Low Power Mode follows the battery")
        check(WallpaperSettings()[.lowPower] == .save, "energy: new settings save in Low Power Mode")
        pause.refresh(force: true)
        check(pause.isSaving == PauseController.macIsHot && !pause.isPaused, "energy: only heat makes it lighter now")
        tab(2)
        more(true)
        guard let menu = control("lowPower", NSPopUpButton.self) else { return check(false, "energy: no Low Power Mode menu") }
        check(menu.numberOfItems == Reaction.allCases.count, "energy: Low Power Mode has the battery choices")
        pick("lowPower", Reaction.allCases.firstIndex(of: .save)!)
        wait(1)
        check(saved[.lowPower] == .save, "energy: saved")
        check(pause.isSaving == (PauseController.isLowPower || PauseController.macIsHot), "energy: lighter in Low Power Mode (\(PauseController.isLowPower))")
        if pause.isSaving { check(lighter() && !pause.isPaused, "energy: lightest quality \(pause.quality), still playing") }
        pick("lowPower", Reaction.allCases.firstIndex(of: .pause)!)
        wait(1)
        check(pause.isPaused == PauseController.isLowPower, "energy: pauses in Low Power Mode when asked")
        pick("lowPower", Reaction.allCases.firstIndex(of: .keep)!)
        wait(1)
        check(!pause.isPaused && pause.isSaving == PauseController.macIsHot, "energy: keep playing")
        tab(0)
    }

    /// The drawn landscapes: they show something, and look different at night.
    private func testDrawn() {
        let size = CGSize(width: 320, height: 180)
        for template in WallpaperTemplates.all where template.effect == .landscape && template.video == nil {
            func picture(_ minute: Double) -> CGImage? {
                let view = WallpaperView(frame: CGRect(origin: .zero, size: size), template: template)
                view.show(minute: minute)
                defer { view.stop() }
                return view.snapshotImage(size: size)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            }
            let day = picture(13 * 60).flatMap(DayFit.lightness), night = picture(1 * 60).flatMap(DayFit.lightness)
            check(day != nil && night != nil && day! > night! + 0.15, "\(template.id): lighter by day (\(day ?? -1)) than at night (\(night ?? -1))")
        }
        tab(0)
        for id in ["dunes", "calm-sea", "colour-waves"] {
            click(card(.template(id)), id)
            wait(2) { (self.preview?.content as? WallpaperView)?.diagnosticState()["template"] as? String == id }
            check((preview?.content as? WallpaperView)?.diagnosticState()["template"] as? String == id, "\(id) in the preview")
        }
        press("save")
        wait(3) { (self.desktop as? WallpaperView)?.diagnosticState()["template"] as? String == "colour-waves" }
        check((desktop as? WallpaperView)?.diagnosticState()["template"] as? String == "colour-waves", "colour-waves on the desktop")
    }

    /// The screen comes back after sleep or the screen saver.
    private func testRecover() {
        func view() -> NSView? {
            NSApp.windows.filter { $0.level.rawValue == Int(CGWindowLevelForKey(.desktopWindow)) && $0.isVisible && $0.identifier != DesktopWindowController.leavingID }.compactMap(\.contentView)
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
            // The wallpaper before stays in front of the new one until that has a picture; hiding takes both away.
            func shown(_ leaving: Bool) -> [Int] {
                let windows = NSApp.windows.filter { $0.isVisible && $0.level.rawValue == Int(CGWindowLevelForKey(.desktopWindow)) && ($0.identifier == DesktopWindowController.leavingID) == leaving }
                let order = NSWindow.windowNumbers(options: [.allSpaces]) ?? []
                return windows.compactMap { window in order.firstIndex { $0.intValue == window.windowNumber } }
            }
            let toggle = Selector(("toggleWallpaper"))
            var front: [Int] = [], behind: [Int] = [], hidden: Bool?
            wait(4) { shown(true).isEmpty }
            DesktopWindowController.switchedForTest = {
                (front, behind) = (shown(true), shown(false))
                guard round == 2 else { return }
                DispatchQueue.main.async {
                    _ = (NSApp.delegate as? AppDelegate)?.perform(toggle)
                    hidden = shown(true).isEmpty && shown(false).isEmpty
                    _ = (NSApp.delegate as? AppDelegate)?.perform(toggle)
                }
            }
            let other = card(.template("dunes"))
            other?.onClick?(other!)
            host.save()
            wait(2) { !behind.isEmpty && (round != 2 || hidden != nil) }
            DesktopWindowController.switchedForTest = nil
            check(!front.isEmpty && front.count == behind.count && (front.max() ?? 9) < (behind.min() ?? 0), "the wallpaper before stays in front until the new one has a picture (\(front), \(behind))")
            if round == 2 { check(hidden == true, "hiding during a switch hides both") }
            wait(4) { shown(true).isEmpty }
            check(shown(true).isEmpty && !shown(false).isEmpty, "then only the new one is left")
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
            wait(30) { system.hasMovie(speed) || !system.isBusy }
            check(system.hasMovie(speed), "quick lock \(round + 1): first movie is made")
        }
        for round in 0..<5 { use(1.75 + Double(round) / 100) }
        use(1.95)
        let start = Date()
        func seconds() -> String { String(format: "%.1f s", Date().timeIntervalSince(start)) }
        wait(60) { system.lockKey?.contains("|1.95|") == true }
        check(system.lockKey?.contains("|1.95|") == true && system.saverKey != nil, "quick lock: the last choice is on the lock screen (\(seconds()))")
        check(Date().timeIntervalSince(start) < 15, "quick lock: without a long wait")
        wait(120) { !system.isBusy }
        check(system.lockKey?.hasPrefix("video|") == true && system.saverKey?.hasPrefix("quick|") == false, "quick lock: whole movies in the end (\(seconds()))")
        // Back to one that was made before.
        let back = system.saverKey
        VideoStore.shared.update { $0.saverWallpaper = video.id.uuidString }
        host.scheduleRefresh()
        wait(10) { system.saverKey == system.lockKey }
        VideoStore.shared.update { $0.saverWallpaper = WallpaperSettings.Choice.template(WallpaperTemplates.all[1].id) }
        host.scheduleRefresh()
        let again = Date()
        wait(10) { system.saverKey == back }
        check(system.saverKey == back && Date().timeIntervalSince(again) < 3, "quick lock: an earlier one is there at once")
        VideoStore.shared.update { $0 = before }
        host.scheduleRefresh()
        wait(6) { system.lockKey == nil }
        check(system.lockKey == nil && system.saverKey == nil, "quick lock: off again")
    }

    /// On the Mac's own settings: what macOS has really loaded for the lock
    /// screen after clicks on the real buttons. The caller puts the settings back.
    private func testRealLockScreen() {
        guard let system = SystemVideoController.forTest, system.isSupported else { return check(false, "real: not possible here") }
        tab(0)
        let videos = saved.playlist, main = Place.all[0]
        func name(_ card: WallpaperCardView?) -> String { String((card?.choice ?? "?").prefix(22)) }
        /// The files Apple's wallpaper process has open.
        func loaded() -> String {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", "lsof -p $(pgrep -f WallpaperAerialsExtension | paste -sd, -) 2>/dev/null"]
            process.standardOutput = pipe
            try? process.run()
            return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        }
        func source(_ settings: WallpaperSettings) -> String { SystemVideoSource(settings.lockContent, settings: settings).key }
        func isShown() -> Bool {
            guard let key = system.lockKey, key.hasSuffix(source(saved)), let id = system.diagnostics["lock"] as? String, !id.isEmpty else { return false }
            return loaded().contains(id)
        }
        func expectShown(_ text: String, within seconds: Double, picture: Bool = false) {
            let start = Date()
            wait(40) { isShown() }
            let took = Date().timeIntervalSince(start)
            check(isShown() && took < seconds, "real: \(text): loaded by macOS after \(String(format: "%.1f", took)) s")
            guard picture, let folder = ProcessInfo.processInfo.environment["PICTURES"] else { return }
            wait(1.5)
            let windows = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
            guard let id = windows.first(where: { $0["kCGWindowOwnerName"] as? String == "WindowManager" && $0["kCGWindowName"] as? String == "Wallpaper" })?["kCGWindowNumber"] as? Int else { return }
            let shot = try? Process.run(URL(fileURLWithPath: "/usr/sbin/screencapture"), arguments: ["-x", "-o", "-l\(id)", "\(folder)/\(text.filter(\.isLetter)).png"])
            shot?.waitUntilExit()
        }
        func buttonsAreRight(_ card: WallpaperCardView?, _ text: String) {
            let on = ["screen0", "lockScreen", "screenSaver"].filter { control($0, NSButton.self)?.state == .on }
            let selected = window.contentView?.all(WallpaperCardView.self).filter(\.isSelected) ?? []
            check(on == ["lockScreen"] && selected == [card].compactMap { $0 }
                  && control("save", NSButton.self)?.isEnabled == false && control("cancel", NSButton.self) == nil && !host.hasChanges,
                  "real: \(text): buttons show one place and one wallpaper")
        }
        let desktopBefore = saved.choice(at: main), saverBefore = saved.choice(at: .saver)

        press("lockScreen")
        check(!host.hasChanges && saved.choice(at: .lock) == host.picked, "real: looking at the lock screen changes nothing")
        // 1. Every own video and photo, and some templates, one after the other.
        // The cards are made again now and then, so look them up each time.
        let contents = [2, 1, 0, 3, 4].filter { $0 < videos.count }.map { WallpaperCardView.Content.video(videos[$0].id) } + ["space", "aurora", "mountain-day"].map { .template($0) }
        func cards(_ number: Int) -> WallpaperCardView? { self.card(contents[number]) }
        for (number, content) in contents.enumerated() {
            let card = self.card(content)
            click(card, name(card))
            check(saved.choice(at: .lock) != card?.choice && host.hasChanges, "real: \(name(card)): nothing before Save")
            press("save")
            expectShown("wallpaper\("abcdefgh".map(String.init)[number]) \(name(card))", within: 12, picture: true)
            buttonsAreRight(card, name(card))
            check(saved.choice(at: main) == desktopBefore && saved.choice(at: .saver) == saverBefore, "real: \(name(card)): desktop and screen saver unchanged")
        }
        // 2. The whole movie follows.
        wait(90) { !system.isBusy }
        wait(10) { isShown() }
        check(system.lockKey?.hasPrefix("quick|") == false && isShown(), "real: whole movie in the end")
        // 3. Back to the one before: made already.
        click(cards(5), "space"); press("save")
        wait(90) { !system.isBusy }
        click(cards(7), "back"); press("save")
        expectShown("back to an earlier one", within: 4)
        // 4. Impatient: save after every click, no waiting.
        for round in 0..<2 {
            for content in contents.prefix(5) + [contents[round]] { click(card(content), "impatient"); press("save") }
            expectShown("impatient \(round + 1), last one counts", within: 12)
            buttonsAreRight(cards(round), "impatient \(round + 1)")
        }
        // 5. Another one while the whole movie is being made.
        click(cards(2), "first"); press("save")
        wait(20) { isShown() }
        click(cards(0), "second"); press("save")
        expectShown("changed while still busy", within: 12)
        wait(90) { !system.isBusy }
        wait(10) { isShown() }
        check(isShown() && system.lockKey?.hasPrefix("quick|") == false, "real: stays the last one when all is ready")
        // 6. The desktop, also when it takes turns, leaves the lock screen alone.
        let lockAsset = system.diagnostics["lock"] as? String
        press("screen0")
        click(cards(1), "desktop"); press("save")
        wait(3)
        check(saved.choice(at: main) == cards(1)?.choice && saved.choice(at: .lock) == cards(0)?.choice && system.diagnostics["lock"] as? String == lockAsset && isShown(), "real: desktop changes, lock screen stays")
        flip("rotation"); press("save")
        for _ in 0..<3 { (NSApp.delegate as? AppDelegate)?.stepVideo(forward: true); wait(1) }
        check(saved.rotationEnabled && saved.choice(at: .lock) == cards(0)?.choice && system.diagnostics["lock"] as? String == lockAsset && isShown(), "real: playlist moves on, lock screen stays")
        flip("rotation"); press("save")
        // 7. The screen saver too.
        press("screenSaver")
        click(cards(5), "saver"); press("save")
        wait(60) { system.saverKey?.contains("space") == true }
        check(system.saverKey?.contains("space") == true && saved.choice(at: .lock) == cards(0)?.choice, "real: screen saver changes alone")
        expectShown("lock screen after the screen saver", within: 8)
        // 8. Cancel.
        press("lockScreen")
        click(cards(4), "cancel"); press("cancel")
        wait(2)
        check(saved.choice(at: .lock) == cards(0)?.choice && cards(0)?.isSelected == true && isShown(), "real: Cancel keeps the old one")
        // 9. Off and on.
        flip("placeOn")
        check(!host.isPlaceOn && saved.onLock, "real: off in the window only")
        press("save")
        wait(15) { system.lockKey == nil }
        check(system.lockKey == nil && system.saverKey != nil, "real: off; screen saver stays")
        flip("placeOn"); press("save")
        expectShown("on again", within: 12)
        // 10. Everywhere, then one place apart.
        press("screen0")
        click(cards(2), "everywhere"); dots(L("Use everywhere")); press("save")
        check(Place.all.allSatisfy { saved.choice(at: $0) == cards(2)?.choice }, "real: everywhere")
        expectShown("everywhere", within: 12)
        press("lockScreen")
        click(cards(1), "apart"); press("save")
        expectShown("lock screen apart again", within: 12)
        check(saved.choice(at: main) == cards(2)?.choice && saved.choice(at: .saver) == cards(2)?.choice, "real: the others keep theirs")
        // The list stays where it was when you go to another place.
        let scroll = window.contentView?.all(NSScrollView.self).first { view in view.documentView?.all(WallpaperCardView.self).isEmpty == false }
        cards(6)?.scrollToVisible(cards(6)!.bounds)
        wait(0.2)
        let offset = scroll?.contentView.bounds.minY ?? -1
        press("screenSaver")
        check(scroll.map { abs($0.contentView.bounds.minY - offset) < 1 } == true, "real: the list stays where it was (\(offset))")
        press("lockScreen")
        // 11. Quickly between the places.
        for id in ["screen0", "screenSaver", "lockScreen", "screenSaver", "screen0", "lockScreen"] { press(id) }
        check(!host.hasChanges, "real: going through the places changes nothing")
        buttonsAreRight(cards(1), "after going through the places")
        wait(90) { !system.isBusy }
        wait(10) { isShown() }
        check(isShown() && !system.isUnfinished && host.problems.isEmpty, "real: all ready, no problems")
    }

    /// Only the wallpaper on the desktop is heard, and nothing when it is hidden.
    /// With `SELFTEST_SHOTS=<folder>`: a picture of the window as it looks now, to check by eye.
    private func shot(_ name: String, of other: NSWindow? = nil) {
        guard let folder = ProcessInfo.processInfo.environment["SELFTEST_SHOTS"] else { return }
        wait(0.5)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l", "\((other ?? window).windowNumber)", "\(folder)/\(name).png"]
        try? process.run()
        process.waitUntilExit()
    }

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
        // The same file again, also twice in one go and right after each other: no copies.
        host.importVideos([copy, copy])
        host.importVideos([copy])
        wait(3)
        check(VideoStore.shared.settings.playlist.count == count + 1 && host.pickedVideo?.id == photo.id, "the same photo again is not added twice (\(VideoStore.shared.settings.playlist.count - count))")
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
        // A library file that gets a new original (same name after a restart) forgets the old original.
        let files = FileManager.default, temp = files.temporaryDirectory
        let first = temp.appendingPathComponent("Origin A \(getpid()).jpg"), second = temp.appendingPathComponent("Origin B \(getpid()).jpg")
        let shared = VideoStore.shared.importedVideosDirectory().appendingPathComponent("Origin test \(getpid()).jpg")
        for file in [first, second, shared] { files.createFile(atPath: file.path, contents: Data(file.lastPathComponent.utf8)) }
        VideoStore.shared.remember(shared.path, madeFrom: first)
        let before = VideoStore.shared.libraryPath(madeFrom: first)
        VideoStore.shared.remember(shared.path, madeFrom: second)
        check(before == shared.path && VideoStore.shared.libraryPath(madeFrom: first) == nil && VideoStore.shared.libraryPath(madeFrom: second) == shared.path,
              "a re-used library name forgets its old original")
        // The copy is gone: then it is not "already there", so adding it again makes a new copy.
        try? files.removeItem(at: shared)
        check(VideoStore.shared.libraryPath(madeFrom: second) == nil && VideoStore.shared.libraryPath(madeFrom: second, evenGone: true) == shared.path, "a library file that is gone is not chosen")
        files.createFile(atPath: shared.path, contents: Data("back".utf8))
        // The same with a real photo: the wallpaper that is there gets its file back, without a second one.
        let real = temp.appendingPathComponent("Velieko again \(getpid()).jpg")
        if let picture = ClockDrawing.picture(CGSize(width: 64, height: 40), 1, { $0.setFillColor(NSColor.systemTeal.cgColor); $0.fill(CGRect(x: 0, y: 0, width: 64, height: 40)) }),
           let target = CGImageDestinationCreateWithURL(real as CFURL, "public.jpeg" as CFString, 1, nil) {
            CGImageDestinationAddImage(target, picture, nil)
            CGImageDestinationFinalize(target)
            let many = VideoStore.shared.settings.playlist.count
            host.importVideos([real])
            wait(8) { VideoStore.shared.settings.playlist.count == many + 1 }
            if let copy = VideoStore.shared.settings.playlist.last, copy.path.contains("Velieko again") {
                try? files.removeItem(atPath: copy.path)
                host.importVideos([real])
                wait(8) { files.fileExists(atPath: copy.path) }
                wait(0.5)
                check(files.fileExists(atPath: copy.path) && VideoStore.shared.settings.playlist.count == many + 1 && host.picked == copy.id.uuidString, "added again after its copy was gone: the file is back, once")
                host.remove(copy)
                wait()
            } else { check(false, "photo to add again") }
            try? files.removeItem(at: real)
        }
        // The list made unreadable by someone else: broken, far too large, a link to a pipe. Adding still works, and never waits.
        let list = VideoStore.shared.originsFile, pipe = temp.appendingPathComponent("Velieko pipe \(getpid())")
        mkfifo(pipe.path, 0o600)
        var survived: [Bool] = []
        for attack in 0..<3 {
            try? files.removeItem(at: list)
            switch attack {
            case 0: files.createFile(atPath: list.path, contents: Data("{\"a\": [1, 2".utf8))
            case 1: files.createFile(atPath: list.path, contents: Data(count: 3_000_000))
            default: try? files.createSymbolicLink(at: list, withDestinationURL: pipe)
            }
            VideoStore.shared.forgetOriginsForTest()
            var done = false
            DispatchQueue.global().async { _ = VideoStore.shared.libraryPath(madeFrom: first); VideoStore.shared.remember(shared.path, madeFrom: first); done = true }
            wait(3) { done }
            survived.append(done && VideoStore.shared.libraryPath(madeFrom: first) == shared.path)
        }
        check(survived == [true, true, true] && (try? files.destinationOfSymbolicLink(atPath: list.path)) == nil, "a broken, huge or linked origins list is ignored and replaced (\(survived))")
        try? files.removeItem(at: pipe)
        for file in [first, second, shared] { try? files.removeItem(at: file) }
    }

    private var preview: WallpaperPreviewView? { window.contentView?.all(WallpaperPreviewView.self).first }
    private func clock(_ view: NSView?) -> ClockFace? { (view as? ClockWallpaper)?.clock }

    private func drag(_ view: NSView, from: NSPoint, to: NSPoint) {
        for (kind, point) in [(NSEvent.EventType.leftMouseDown, from), (.leftMouseDragged, NSPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)), (.leftMouseDragged, to), (.leftMouseUp, to)] {
            window.sendEvent(NSEvent.mouseEvent(with: kind, location: view.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            wait(0.05)
        }
    }

    private func clockPage(_ page: ClockPage) { click(control("clockPages", NSSegmentedControl.self), x: (CGFloat(page.rawValue) + 0.5) / CGFloat(ClockPage.allCases.count), "clock page \(page)") }

    /// Every option of the clock, one by one. Leaves the clock as it was at first, on.
    private func testClockStyles() {
        let words = [(10, 0, "Tien uur", "Ten o'clock"), (10, 7, "Vijf over tien", "Five past ten"), (10, 20, "Tien voor half elf", "Twenty past ten"), (10, 31, "Half elf", "Half past ten"),
                     (10, 36, "Vijf over half elf", "Twenty-five to eleven"), (11, 45, "Kwart voor twaalf", "Quarter to twelve"), (23, 58, "Twaalf uur", "Twelve o'clock"),
                     (0, 15, "Kwart over twaalf", "Quarter past twelve"), (12, 40, "Tien over half één", "Twenty to one")]
        for (hour, minute, dutch, english) in words {
            let found = (ClockDrawing.words(hour, minute, "nl").joined(separator: " "), ClockDrawing.words(hour, minute, "en").joined(separator: " "))
            check(found == (dutch, english), "\(hour):\(minute) in words: \(found)")
        }
        check((0..<1440).allSatisfy { ClockDrawing.words($0 / 60, $0 % 60, "nl").count == 2 && ClockDrawing.words($0 / 60, $0 % 60, "en").count == 2 }, "every minute in words")
        var face: ClockFace? { clock(preview?.content) }
        func isInside() -> Bool { [face?.digitsFrame, face?.lineFrame].compactMap { $0 }.allSatisfy { preview!.bounds.insetBy(dx: -2, dy: -2).contains($0) } }
        clockPage(.style)
        for kind in ClockStyle.Kind.allCases.reversed() {
            press("clockKind" + kind.rawValue)
            check(host.clock.kind == kind && (face?.digitsFrame.width ?? 0) > 20 && isInside(), "kind \(kind)")
        }
        slide("clockThickness", 0.99)
        check(host.clock.thickness == 8, "thickness")
        if let index = ClockDrawing.families.firstIndex(of: "Georgia") {
            pick("clockLetters", index + UILook.Letters.allCases.count + 1)
            check(host.clock.family == "Georgia" && face?.style.family == "Georgia", "a font of this Mac: \(host.clock.family ?? "none")")
            host.change(refresh: true) { _ in }
            wait(0.2)
            check(control("clockLetters", NSPopUpButton.self)?.titleOfSelectedItem == "Georgia", "and the menu shows it")
        }
        if ClockDrawing.families.contains("Times New Roman"), let search = control("clockFontSearch", FontSearchField.self) {
            func type(_ text: String) {
                search.stringValue = text
                NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: search)
            }
            type("tImEs nEw")
            shot("font-search")
            check(search.matches.map(\.title).contains("Times New Roman") && search.matches.allSatisfy { $0.title.lowercased().contains("times") }, "font search: \(search.matches.map(\.title))")
            let all = ClockDrawing.families.count
            type("zzqqxx")
            check(search.matches.isEmpty && search.textColor == .systemRed, "font search: nothing found")
            type("Times New Roman")
            _ = search.control(search, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
            check(host.clock.family == "Times New Roman", "font search: Return chooses it (\(host.clock.family ?? "none"))")
            host.change(refresh: true) { _ in }
            wait(0.2)
            let again = control("clockFontSearch", FontSearchField.self)
            check(again?.stringValue == "Times New Roman" && control("clockLetters", NSPopUpButton.self)?.titleOfSelectedItem == "Times New Roman", "font search: stays after the page is built again")
            again.map { field in field.stringValue = ""; NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field) }
            check(again?.matches.count == all, "font search: empty shows every font again")
        }
        clockPage(.colour)
        press("clockFade#FF5CA8")
        check(host.clock.fadesTo == "#FF5CA8", "two colours")
        press("clockFadeNone")
        check(host.clock.fadesTo == nil, "one colour")
        pick("clockFill", 1)
        pick("clockEffect", 1)
        slide("clockShadow", 0.99)
        slide("clockOpacity", 0.5)
        let style = host.clock
        check(style.isOutlined && style.glows && style.shadow > 0.9 && (0.4...0.7).contains(style.opacity) && abs(Double(face?.layer.opacity ?? 0) - style.opacity) < 0.01, "outline, glow and opacity")
        clockPage(.place)
        let before = face?.digitsFrame ?? .zero
        for (index, place) in ClockStyle.DatePlace.allCases.enumerated() {
            pick("clockDatePlace", index)
            let digits = face?.digitsFrame ?? .zero, line = face?.lineFrame ?? .zero
            check(host.clock.datePlace == place && isInside() && (place == .above ? line.midY > digits.midY : place == .below ? line.midY < digits.midY : true), "date \(place)")
        }
        pick("clockDatePlace", 0)
        if let preview, let line = face?.lineFrame {
            drag(preview, from: NSPoint(x: line.midX, y: line.midY), to: NSPoint(x: preview.bounds.width * 0.3, y: preview.bounds.height * 0.2))
            let style = host.clock, digits = face?.digitsFrame ?? .zero
            check(style.datePlace == .own && abs(style.dateX - 0.3) < 0.03 && abs(style.dateY - 0.2) < 0.03, "date dragged to its own place")
            check(abs(digits.midX - before.midX) < 2 && abs(digits.midY - before.midY) < 2, "the digits stay where they were: \(before), \(digits)")
            wait(0.2)
            check(control("clockDatePlace", NSPopUpButton.self)?.indexOfSelectedItem == 2, "the menu follows")
        }
        clockPage(.date)
        for (index, form) in ClockStyle.DateForm.allCases.enumerated() {
            pick("clockDateForm", index)
            check(host.clock.dateForm == form && isInside(), "date \(form)")
        }
        slide("clockDateSize", 0.9)
        press("clockDateColour#FFD43B")
        check(host.clock.dateSize > 2 && host.clock.dateColour == "#FFD43B" && isInside(), "size and colour of the date")
        clockPage(.more)
        for index in 0..<3 {
            pick("clockHours", index)
            pick("clockPlate", index)
        }
        let evening = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 21, minute: 7, second: 8))!
        var hours = ClockStyle()
        (hours.hours, hours.showsSeconds) = (.twelve, true)
        let twelve = ClockFace.texts(evening, locale: Locale(identifier: "nl_NL"), language: "nl", style: hours).time
        check(twelve == "9:07:08" && host.clock.hours == .twentyFour && host.clock.plate == .light, "12 hours, seconds: \(twelve)")
        flip("clockSeconds")
        check(preview?.isActive == false || face?.isPaused == false, "the clock runs when the preview does")
        (preview?.content as? PausableWallpaper)?.setPaused(false) // another window can be in front
        var picture: AnyObject? { face?.layer.sublayers?.first?.contents as AnyObject? }
        var changes = 0, last = picture
        for _ in 0..<25 {
            wait(0.1)
            if picture !== last { (changes, last) = (changes + 1, picture) }
        }
        check(changes >= 2, "seconds go on: \(changes)")
        (preview?.content as? PausableWallpaper)?.setPaused(true)
        wait(0.2)
        last = picture
        wait(1.5)
        check(picture === last, "no seconds while paused")
        (preview?.content as? PausableWallpaper)?.setPaused(false)
        for _ in 0..<12 {
            press("clockSurprise")
            wait(0.1)
            if !isInside() { check(false, "surprise stays on the screen: \(host.clock)") }
        }
        press("save")
        wait(0.5)
        check(savedClock == host.clock && clock(desktop)?.style == savedClock, "saved and shown")
        let data = try? JSONEncoder().encode(savedClock)
        check(data.flatMap { try? JSONDecoder().decode(ClockStyle.self, from: $0) } == savedClock, "read back the same")
        press("clockReset")
        var fresh = ClockStyle()
        fresh.isOn = true
        check(host.clock == fresh, "reset")
        press("save")
    }

    private func testClock() {
        let locale24 = Locale(identifier: "nl_NL"), locale12 = Locale(identifier: "en_US")
        let evening = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 21, minute: 7))!
        check(ClockFace.texts(evening, locale: locale24, language: "nl").time == "21:07" && ClockFace.texts(evening, locale: locale12, language: "en").time == "9:07", "12 and 24 hours")
        check(ClockFace.texts(evening, language: "nl").date == "Donderdag 5 maart", "date: \(ClockFace.texts(evening, language: "nl").date)")
        tab(0)
        if let sun = card(.template("the-sun")) {
            sun.scrollToVisible(sun.bounds)
            shot("gallery")
        }
        guard let video = saved.playlist.first(where: { !$0.isPhoto }) else { return check(false, "a video") }
        for (choice, name) in [(WallpaperCardView.Content.video(video.id), "video"), (.template("foto-forest"), "photo template"), (.template("space"), "video template"), (.template("mountain-day"), "landscape")] {
            click(card(choice), name)
            flip("clock")
            check(clock(preview?.content)?.layer.isHidden == false, "\(name): clock in the preview")
            check(clock(desktop)?.layer.isHidden != false, "\(name): not on the desktop before Save")
            press("save")
            wait(1)
            check(clock(desktop)?.layer.isHidden == false && (clock(desktop)?.layer.frame.width ?? 0) > 100, "\(name): clock on the desktop")
            flip("clock")
            press("save")
            check(clock(desktop)?.layer.isHidden == true && !host.hasChanges, "\(name): clock gone")
        }
        click(card(.video(video.id)), "video")
        flip("clock")
        press("clockOptions")
        check(control("volume", NSSlider.self) == nil && control("clockSize", NSSlider.self) != nil, "options of the clock")
        testClockStyles()
        clockPage(.style)
        slide("clockSize", 0.9)
        check(host.clock.size > 0.28, "size")
        clockPage(.colour)
        press("clockColour#FFD43B")
        check(host.clock.colour == "#FFD43B", "colour")
        clockPage(.style)
        for (index, kind) in UILook.Letters.allCases.enumerated() {
            pick("clockLetters", index)
            check(host.clock.letters == kind, "letters \(kind.rawValue)")
        }
        clockPage(.date)
        press("clockDate")
        check(!host.clock.showsDate, "without date")
        clockPage(.style)
        slide("clockSize", 0.3)
        if let preview, let frame = clock(preview.content)?.layer.frame {
            let place = window.frame.origin
            drag(preview, from: NSPoint(x: frame.midX, y: frame.midY), to: NSPoint(x: preview.bounds.width * 0.3, y: preview.bounds.height * 0.25))
            check(abs(host.clock.x - 0.3) < 0.03 && abs(host.clock.y - 0.25) < 0.03 && window.frame.origin == place, "dragged: \(host.clock.x), \(host.clock.y)")
            let moved = clock(preview.content)!.layer.frame
            drag(preview, from: NSPoint(x: moved.midX, y: moved.midY), to: NSPoint(x: -50, y: preview.bounds.height + 80))
            let corner = clock(preview.content)!.layer.frame
            check(preview.bounds.insetBy(dx: -1, dy: -1).contains(corner), "the clock stays on the screen")
        }
        press("save")
        wait(1)
        let playing = desktop
        clockPage(.date)
        press("clockDate")
        press("save")
        wait(0.5)
        check(savedClock == host.clock && savedClock.isOn && savedClock.showsDate && desktop === playing, "saved, and the video just plays on")
        press("clockBack")
        check(control("volume", NSSlider.self) != nil, "back to the video")
        press("lockScreen")
        check(control("clock", NSSwitch.self) == nil && clock(preview?.content)?.layer.isHidden != false, "no clock on the lock screen")
        press("screen0")
        flip("clock")
        host.cancel()
        check(host.clock.isOn && clock(preview?.content)?.layer.isHidden == false, "cancel brings the clock back")
        testClockExtras()
        let strange = try? JSONDecoder().decode(ClockStyle.self, from: Data(#"{"isOn":true,"x":7,"y":"a","size":-3,"colour":"red","letters":4,"kind":"cuckoo","thickness":99,"family":7,"fadesTo":"x","opacity":0,"datePlace":3,"dateX":-4,"plate":"glass"}"#.utf8))
        check(strange?.isOn == true && strange?.x == 1 && strange?.y == ClockStyle().y && strange?.size == 0.05 && strange?.colour == "#FFFFFF" && strange?.kind == .digital && strange?.thickness == 8 && strange?.fadesTo == nil && strange?.opacity == 0.1 && strange?.dateX == 0, "strange values in a clock")
    }

    /// The clock and the date exactly where you want them: sliders, numbers, small steps and dragging.
    private func testPlace() {
        tab(0)
        click(card(.template("sunrise-lake")), "sunrise")
        flip("clock")
        host.change(refresh: true) { $0[clock: self.host.picked].showsBattery = true }
        wait(0.3)
        press("clockOptions")
        clockPage(.place)
        var face: ClockFace? { clock(preview?.content) }
        var style: ClockStyle { host.clock }
        func number(_ part: String) -> NSTextField? { control("placeNumber-" + part, NSTextField.self) }
        func shown(_ part: String) -> Double { number(part).flatMap { ClockPlaceRow.number($0.stringValue) } ?? -1 }
        func type(_ text: String, _ part: String, end: Selector = #selector(NSResponder.insertNewline(_:))) {
            guard let field = number(part) else { return check(false, "number \(part)") }
            window.makeFirstResponder(field)
            field.currentEditor()?.selectAll(nil)
            (field.currentEditor() as? NSTextView)?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
            wait(0.1)
            field.currentEditor()?.doCommand(by: end)
            wait(0.2)
        }
        guard let preview else { return check(false, "preview") }
        let size = preview.bounds.size
        // Numbers.
        type("40,5", "clockX")
        check(abs(style.x - 0.405) < 0.0005 && abs((face?.digitsFrame.midX ?? 0) / size.width - 0.405) < 0.003, "typed 40,5: \(style.x)")
        check(host.hasChanges && savedClock != style, "Return in a number does not save")
        type("60.2%", "clockY")
        check(abs(style.y - 0.602) < 0.0005 && abs(shown("clockY") - 0.602) < 0.0006, "typed 60.2%")
        type("abc", "clockX")
        check(abs(style.x - 0.405) < 0.0005 && abs(shown("clockX") - 0.405) < 0.0006, "nonsense changes nothing")
        type("70", "clockX", end: #selector(NSResponder.cancelOperation(_:)))
        check(abs(style.x - 0.405) < 0.0005 && abs(shown("clockX") - 0.405) < 0.0006, "Escape brings it back: \(style.x)")
        type("999", "clockX")
        check(style.x < 1 && abs((face?.layer.frame.maxX ?? 0) - size.width) < 1.5 && abs(shown("clockX") - style.x) < 0.001, "too far is the edge, and the number says so: \(style.x)")
        // Small steps.
        type("50", "clockX")
        if let step = control("placeStep-clockX", NSStepper.self) {
            step.doubleValue += step.increment
            step.sendAction(step.action, to: step.target)
            check(abs(style.x - 0.501) < 0.0002, "one step: \(style.x)")
        } else { check(false, "steps") }
        // Sliders.
        slide("place-clockX", 0.3)
        check((0.2...0.4).contains(style.x) && abs(shown("clockX") - style.x) < 0.001, "slider: \(style.x)")
        slide("place-clockX", 0.5)
        check(style.x == 0.5, "the slider finds the middle: \(style.x)")
        // The date comes loose, the digits stay.
        let digits = face?.digitsFrame ?? .zero
        slide("place-dateY", 0.2)
        let loose = face?.digitsFrame ?? .zero
        check(style.datePlace == .own && abs(style.dateY - 0.2) < 0.05 && abs(loose.midY - digits.midY) < 2 && abs(loose.midX - digits.midX) < 2, "the date alone: \(digits), \(loose)")
        check(control("clockDatePlace", NSPopUpButton.self)?.indexOfSelectedItem == 2, "the menu follows")
        type("25", "dateX")
        check(abs(style.dateX - 0.25) < 0.0005, "a number for the date")
        // The menu keeps the digits where they are.
        for (index, place) in ClockStyle.DatePlace.allCases.enumerated().reversed() {
            pick("clockDatePlace", index)
            let now = face?.digitsFrame ?? .zero
            check(style.datePlace == place && abs(now.midX - loose.midX) < 2 && abs(now.midY - loose.midY) < 2, "\(place): the digits stay")
        }
        // Dragging: to the middle of the clock, and back to its usual place.
        type("35", "clockX")
        if let line = face?.lineFrame, let now = face?.digitsFrame {
            drag(preview, from: NSPoint(x: line.midX, y: line.midY), to: NSPoint(x: now.midX + 5, y: size.height * 0.2))
            check(style.datePlace == .own && abs(style.dateX * size.width - now.midX) < 0.6, "the date finds the middle of the clock")
            check(abs(shown("dateY") - style.dateY) < 0.001 && preview.guidesForTest == 0, "numbers follow, lines gone")
            if let far = face?.lineFrame, let home = face?.lineSpot(.above) {
                drag(preview, from: NSPoint(x: far.midX, y: far.midY), to: NSPoint(x: home.x + 4, y: home.y - 3))
                check(style.datePlace == .above && abs((face?.digitsFrame.midY ?? 0) - now.midY) < 2, "and sticks to the clock again")
            }
        } else { check(false, "line with date and battery") }
        host.change(refresh: true) { ($0[clock: self.host.picked].showsDate, $0[clock: self.host.picked].showsBattery) = (false, false) }
        wait(0.3)
        check(control("place-dateX", NSSlider.self)?.isEnabled == false && control("place-clockX", NSSlider.self)?.isEnabled == true, "no date: nothing to place")
        host.cancel()
        wait(0.2)

        // The preview shows what the desktop will show.
        let screen = window.screen!.frame.size
        if (1.5...1.77).contains(screen.width / screen.height), !CommandLine.arguments.contains("--two-screens") { check(abs(size.width / size.height - screen.width / screen.height) < 0.01, "the preview has the shape of the screen: \(size)") }

        // Many clocks at many places: a new place for the date never moves the digits.
        var worst: CGFloat = 0
        for kind in ClockStyle.Kind.allCases {
            for plate in ClockStyle.Plate.allCases {
                for place in ClockStyle.DatePlace.allCases {
                    var one = ClockStyle()
                    (one.isOn, one.kind, one.plate, one.datePlace, one.y, one.dateY) = (true, kind, plate, place, 0.55, 0.3)
                    let screen = CGSize(width: 1600, height: 900), old = ClockFace.measured(one, in: screen)
                    for next in ClockStyle.DatePlace.allCases {
                        let new = ClockFace.measured(old.putting(next), in: screen)
                        worst = max(worst, abs(new.digitsFrame.midY - old.digitsFrame.midY), abs(new.digitsFrame.midX - old.digitsFrame.midX))
                    }
                }
            }
        }
        check(worst < 2, "digits move at most \(worst)")
    }

    /// The menu shows a font before it is chosen, and the app looks for a clock that suits.
    /// Every control says in one line what it does, in both languages.
    private func testHints() {
        let before = saved
        var seen: Set<String> = [], without: Set<String> = []
        func look() {
            for control in window.contentView?.all(NSControl.self) ?? [] where control.action != nil && !control.isHiddenOrHasHiddenAncestor {
                if control is NSScroller || control.superview is NSSearchField { continue } // those of macOS
                let id = control.identifier?.rawValue ?? "\(type(of: control)) \(control.accessibilityLabel() ?? "")"
                let parts = control as? NSSegmentedControl
                let says = control.toolTip?.isEmpty == false || parts.map { segments in (0..<segments.segmentCount).allSatisfy { segments.toolTip(forSegment: $0) != nil } } == true
                if says { seen.insert(id) } else { without.insert(id) }
            }
        }
        func page() -> WallpaperTab? { window.contentView?.all(WallpaperTab.self).first }
        func lookAtClock() {
            for part in ClockPage.allCases {
                page()?.clockPage = part
                page()?.turnPage(true)
                wait(0.2)
                look()
            }
            page()?.turnPage(false)
        }
        VideoStore.shared.update { $0.clock.isOn = true; $0.clock.showsDate = true; $0.rotationEnabled = true }
        host.reloadFromStore()
        tab(0)
        for item in saved.playlist.prefix(1).map({ $0.id.uuidString }) + [WallpaperSettings.Choice.template("foto-forest")] {
            host.choose(item)
            wait(0.4)
            look()
            lookAtClock()
        }
        tab(1); moreLook(true); wait(0.3); look()
        tab(2); wait(0.3)
        more(true)
        look()
        check(without.isEmpty && seen.count > 60, "hints: every control explains itself (\(seen.count), without: \(without.sorted().joined(separator: ", ")))")
        let dutch = Translations.all["nl"] ?? [:]
        let open = Hints.all.values.filter { dutch[$0] == nil }
        check(open.isEmpty, "hints: all in Dutch (\(open))")
        let long = (Hints.all.values + Hints.all.values.compactMap { dutch[$0] }).filter { $0.count > 125 }
        check(long.isEmpty, "hints: short (\(long))")
        VideoStore.shared.update { $0 = before }
        host.reloadFromStore()
        tab(0)
    }

    /// Each wallpaper with its own clock, and the switch that gives it the shared one.
    private func testOwnClock() {
        tab(0)
        let before = saved, first = "calm-sea", second = "dunes"
        let a = WallpaperSettings.Choice.template(first), b = WallpaperSettings.Choice.template(second)
        defer { VideoStore.shared.update { $0 = before }; host.reloadFromStore(); wait(0.5) }
        VideoStore.shared.update {
            ($0.ownClocks, $0.sharesClock, $0.clock) = ([:], [], ClockStyle())
            $0.clock.isOn = true
            $0.onDesktop = true
            $0.set(a, at: Place.all[0])
        }
        host.reloadFromStore()
        wait(1)
        func own() -> NSSwitch? { control("ownClock", NSSwitch.self) }
        // The main screen is the one on the left.
        func desktops() -> [ClockStyle] {
            NSApp.windows.filter { $0.isVisible && $0.level.rawValue == Int(CGWindowLevelForKey(.desktopWindow)) && $0.identifier != DesktopWindowController.leavingID }
                .sorted { $0.frame.minX < $1.frame.minX }.compactMap { clock($0.contentView)?.style }
        }
        func desktopStyle() -> ClockStyle? { desktops().first }
        click(card(.template(first)), first)
        check(own()?.state == .on, "own clock: on from the start")
        host.changeClock(refresh: true) { ($0.colour, $0.size) = ("#FFD43B", 0.3) }
        press("save")
        wait(2) { desktopStyle()?.colour == "#FFD43B" }
        check(desktopStyle()?.colour == "#FFD43B" && saved.clock.colour == "#FFFFFF", "own clock: saved for this wallpaper only")
        click(card(.template(second)), second)
        check(host.clock.colour == "#FFFFFF" && own()?.state == .on && clock(preview?.content)?.style.colour == "#FFFFFF", "own clock: another wallpaper keeps the usual one")
        host.changeClock(refresh: true) { $0.colour = "#FF5CA8" }
        press("save")
        wait(3) { desktopStyle()?.colour == "#FF5CA8" }
        check(desktopStyle()?.colour == "#FF5CA8" && saved[clock: a].colour == "#FFD43B", "own clock: the desktop shows that of the other wallpaper")

        // As the menu bar and switching by itself do: the clock goes along.
        VideoStore.shared.update { $0.set(a, at: Place.all[0]) }
        host.scheduleRefresh()
        wait(3) { desktopStyle()?.colour == "#FFD43B" }
        check(desktopStyle()?.colour == "#FFD43B" && host.picked == a && host.clock.size == 0.3, "own clock: switching brings its own clock along")

        flip("ownClock")
        check(host.clock.colour == "#FFFFFF" && own()?.state == .off && host.hasChanges, "own clock: off gives the shared one")
        host.changeClock(refresh: true) { $0.colour = "#7DB4FF" }
        press("save")
        wait(2) { desktopStyle()?.colour == "#7DB4FF" }
        check(saved.clock.colour == "#7DB4FF" && saved[clock: b].colour == "#FF5CA8" && saved[clock: "template:space"].colour == "#7DB4FF", "own clock: a shared one changes only who has none")
        flip("ownClock")
        check(host.clock.colour == "#FFD43B" && own()?.state == .on, "own clock: on again brings the old one back")
        flip("clock")
        check(!host.clock.isOn && own() == nil && host.draft[clock: b].isOn, "own clock: turned off here only")
        press("cancel")
        check(!host.hasChanges && host.clock.colour == "#7DB4FF", "own clock: Cancel undoes the switch too")

        // No shared clock yet: turned off, the clock you see stays and becomes the shared one.
        let shared = saved
        VideoStore.shared.update { ($0.clock, $0.sharesClock) = (ClockStyle(), []) }
        host.reloadFromStore()
        flip("ownClock")
        check(host.clock.isOn && host.clock.colour == "#FFD43B" && own()?.state == .off && host.draft.clock.colour == "#FFD43B", "own clock: off without a shared one keeps the clock you see")
        flip("ownClock")
        check(!host.hasChanges && !host.draft.clock.isOn && host.clock.colour == "#FFD43B", "own clock: on again leaves the others without a clock")
        VideoStore.shared.update { $0 = shared }
        host.reloadFromStore()

        // On disk: the shown one where Widiko and older versions look, and rubbish does no harm.
        VideoStore.shared.update { $0.sharesClock = [] }
        func onDisk() -> [String: Any] { (try? Data(contentsOf: VideoStore.fileURL)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:] }
        check((onDisk()["clock"] as? [String: Any])?["colour"] as? String == "#FFD43B" && (onDisk()["sharedClock"] as? [String: Any])?["colour"] as? String == "#7DB4FF", "own clock: Widiko reads the one on the desktop")
        func read(_ json: [String: Any]) -> WallpaperSettings? { (try? JSONSerialization.data(withJSONObject: json)).flatMap { try? JSONDecoder().decode(WallpaperSettings.self, from: $0) } }
        check(read(onDisk()).map { $0.clock == saved.clock && $0.ownClocks == saved.ownClocks && $0.hasSameWallpaper(as: saved) } == true, "own clock: read back the same")
        var old = onDisk()
        for key in ["sharedClock", "ownClocks", "sharesClock"] { old[key] = nil }
        check(read(old).map { $0[clock: a].colour == "#FFD43B" && $0[clock: b].colour == "#FFD43B" && $0.ownClocks.isEmpty } == true, "own clock: settings of 1.8 keep one clock everywhere")
        var odd = onDisk(), clocks = odd["ownClocks"] as? [String: Any] ?? [:]
        clocks[b] = 7
        clocks["nothing"] = ["size": "x"]
        (odd["ownClocks"], odd["sharesClock"]) = (clocks, "nonsense")
        check(read(odd).map { $0[clock: a].colour == "#FFD43B" && $0[clock: b].colour == "#7DB4FF" } == true, "own clock: one broken clock does not lose the others")

        // Widiko changes the one you see, also while something else is being edited here.
        host.reloadFromStore()
        click(card(.template(second)), second)
        host.changeClock(refresh: true) { $0.thickness = 1 }
        DistributedNotificationCenter.default().postNotificationName(Widiko.change, object: Widiko.partner, userInfo: ["patch": "{\"size\": 0.41}", "isLast": "1"], deliverImmediately: true)
        wait(5) { abs(self.saved[clock: a].size - 0.41) < 0.001 }
        wait(0.2)
        check(abs(saved[clock: a].size - 0.41) < 0.001 && abs(saved[clock: b].size - 0.41) > 0.01 && host.clock.thickness == 1, "own clock: Widiko changes the one on the desktop")
        press("save")
        check(abs(saved[clock: a].size - 0.41) < 0.001 && saved[clock: b].thickness == 1, "own clock: Save keeps what Widiko changed")

        // A removed video takes its clock along.
        guard let video = before.playlist.first else { return check(false, "own clock: needs a video") }
        var gone = saved
        gone[clock: video.id.uuidString].colour = "#7BE0A6"
        gone.setOwnClock(false, for: video.id.uuidString, saved: saved)
        gone.forget(video)
        check(gone.ownClocks[video.id.uuidString] == nil && gone.hasOwnClock(video.id.uuidString), "own clock: gone with its video")
        if WallpaperScreen.all.count > 1 {
            VideoStore.shared.update { $0.set(a, at: Place.all[0]); $0.set(b, at: Place.all[1]) }
            host.scheduleRefresh()
            wait(3) { desktops().count == 2 && desktops()[0] == self.saved[clock: a] && desktops()[1] == self.saved[clock: b] }
            check(desktops().count == 2 && desktops()[0] == saved[clock: a] && desktops()[1] == saved[clock: b] && saved[clock: a] != saved[clock: b], "own clock: each screen that of its wallpaper")
        }
    }

    private func testMatch() {
        tab(0)
        click(card(.template("sunrise-lake")), "sunrise")
        flip("clock")
        press("clockOptions")
        var face: ClockFace? { clock(preview?.content) }
        let start = host.clock
        if let menu = control("clockLetters", NSPopUpButton.self)?.menu, let item = menu.item(withTitle: "Georgia") {
            menu.delegate?.menu?(menu, willHighlight: item)
            check(face?.style.family == "Georgia" && host.clock == start, "a font under the mouse shows in the preview only")
            menu.delegate?.menu?(menu, willHighlight: menu.items.first { $0.isSeparatorItem })
            check(face?.style == start, "a line in the menu shows nothing")
            menu.delegate?.menu?(menu, willHighlight: item)
            menu.delegate?.menuDidClose?(menu)
            check(face?.style == start, "and the menu closes without a choice")
        } else { check(false, "menu with fonts") }
        press("save")
        wait(1)
        let shown = clock(desktop)?.style
        press("clockMatch")
        wait(20) { self.host.clock != start }
        let first = host.clock
        wait(0.5)
        check(first != start && first.isOn && first.isBehind, "a first idea, behind the mountains")
        check(face?.style == first && shown != nil && clock(desktop)?.style == shown, "only in the preview")
        wait(1)
        check(texts().contains { $0.hasPrefix(L("Idea %d of %d", 1, 10).components(separatedBy: " 1").first!) }, "says which idea it is")
        press("clockMatch")
        wait(0.3)
        check(host.clock != first, "a second idea")
        host.cancel()
        check(host.clock == start, "cancel brings the old clock back")

        // A file that is gone: say so, and do not keep looking.
        let away = saved.playlist.first!, path = away.path, hidden = path + ".away"
        click(card(.video(away.id)), "a video")
        try? FileManager.default.moveItem(atPath: path, toPath: hidden)
        press("clockMatch")
        wait(5) { self.control("clockMatch", NSButton.self)?.isEnabled == true && self.texts().contains(L("Nothing found for this wallpaper")) }
        check(texts().contains(L("Nothing found for this wallpaper")), "a file that is gone gives no ideas, and an answer")
        try? FileManager.default.moveItem(atPath: hidden, toPath: path)
        host.cancel()

        // Every wallpaper: ideas that fit on the screen, and that can be read.
        let out = ProcessInfo.processInfo.environment["MATCHOUT"]
        var choices = WallpaperTemplates.all.map { "template:\($0.id)" }
        choices += saved.playlist.map(\.id.uuidString)
        for (number, choice) in choices.enumerated() {
            guard let content = saved.content(of: choice) else { check(false, "content of \(choice)"); continue }
            var study: ClockMatch.Study?, isReady = false, begin = Date()
            WallpaperTab.study(content, saved, 1.6) { study = $0; isReady = true }
            wait(60) { isReady }
            guard let study else { check(false, "study of \(choice)"); continue }
            let looked = Date().timeIntervalSince(begin)
            var usual = ClockStyle()
            usual.isOn = true
            begin = Date()
            let ideas = ClockMatch.ideas(for: study, keeping: usual), took = Date().timeIntervalSince(begin), measure = ClockCheck(study.moments), results = ideas.map(measure.result)
            check(ideas.count >= 4 && Set(ideas.map { "\($0.kind)\($0.letters)\($0.family ?? "")\($0.thickness)" }).count == ideas.count, "\(choice): \(ideas.count) ideas, \(study.moments.light.count) moments; looked \(Int(looked * 1000)) ms, measured \(Int(took * 1000)) ms")
            check(results.allSatisfy(\.isFine), "\(choice): every idea can be read at every moment")
            if number == 0 {
                // Widgets of Widiko in the way: the clock goes somewhere else.
                let widget = CGRect(x: 0.2, y: 0.55, width: 0.6, height: 0.4), free = ClockMatch.ideas(for: study, keeping: usual, avoiding: [widget])
                let shape = CGSize(width: 1600, height: 1000)
                check(!free.isEmpty && free.allSatisfy { idea in
                    let digits = ClockFace.measured(idea, in: shape).digitsFrame
                    return !CGRect(x: digits.minX / shape.width, y: digits.minY / shape.height, width: digits.width / shape.width, height: digits.height / shape.height).intersects(widget)
                }, "\(free.count) ideas next to the widgets")
                check(!ClockMatch.ideas(for: study, keeping: usual, avoiding: [CGRect(x: 0, y: 0, width: 1, height: 1)]).isEmpty, "widgets everywhere: still an idea")
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("widiko-\(UUID().uuidString).json")
                try? Data(#"{"version":1,"screens":{"A":[[0.25,0.25,0.5,0.5],[1]],"B":[[0,0,1,1]]}}"#.utf8).write(to: file)
                check(Widiko.areas(in: file, on: ["A"]) == [CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)] && Widiko.areas(in: file.appendingPathExtension("no"), on: ["A"]).isEmpty, "places of widgets")
                try? FileManager.default.removeItem(at: file)
                var old = ClockStyle()
                (old.fadesTo, old.x, old.isOn) = ("#FF5CA8", 0.3, true)
                let new = Widiko.clock(old, with: ##"{"size":99,"colour":"#112233","fadesTo":null,"kind":"nonsense","other":1}"##)
                var wish = old
                (wish.size, wish.colour, wish.fadesTo) = (ClockStyle.sizes.upperBound, "#112233", nil)
                check(new == wish && Widiko.clock(old, with: "[]") == nil, "a change from Widiko")
                let elsewhere = Widiko.clock(old, with: ##"{"town":{"name":"Elsewhere","latitude":1,"longitude":2},"showsWeather":true}"##)
                check(elsewhere?.town == nil && elsewhere?.showsWeather == false, "another program cannot choose the town for the weather")
            }
            var pictures: [CGImage] = [], sky: CGImage?
            if out != nil {
                if let movie = content.movie {
                    let url = URL(fileURLWithPath: movie.path)
                    pictures = SkyFinder.frames(url, from: movie.trimStart, to: movie.trimEnd, width: 800)
                    isReady = false
                    VideoSky.find(url, from: movie.trimStart, to: movie.trimEnd) { sky = $0; isReady = true }
                    wait(20) { isReady }
                } else { WallpaperTab.loadPicture(of: choice, saved) { if let picture = $0 { pictures = [picture] } }; wait(3) { !pictures.isEmpty } }
            }
            let area = CGRect(x: 0, y: 0, width: 800, height: 500)
            for (index, idea) in ideas.enumerated() {
                let face = ClockFace()
                face.show(idea)
                face.resize(to: area, scale: 1)
                if !area.contains(face.digitsFrame) || !area.contains(face.lineFrame ?? .zero) { check(false, "\(choice): idea \(index) fits on the screen") }
                guard let out, index < 4, !pictures.isEmpty else { continue }
                let picture = pictures[index * 2 % pictures.count]
                let image = ClockDrawing.picture(area.size, 1) { context in
                    let scale = max(area.width / CGFloat(picture.width), area.height / CGFloat(picture.height)), size = CGSize(width: CGFloat(picture.width) * scale, height: CGFloat(picture.height) * scale)
                    let place = CGRect(x: (area.width - size.width) / 2, y: (area.height - size.height) / 2, width: size.width, height: size.height)
                    context.draw(picture, in: place)
                    for part in [face.layer, face.front] {
                        context.saveGState()
                        context.beginTransparencyLayer(auxiliaryInfo: nil)
                        context.translateBy(x: part.frame.minX, y: part.frame.minY)
                        part.render(in: context)
                        context.translateBy(x: -part.frame.minX, y: -part.frame.minY)
                        if part === face.layer, idea.isBehind, let sky { context.setBlendMode(.destinationIn); context.draw(sky, in: place) }
                        context.endTransparencyLayer()
                        context.restoreGState()
                    }
                }
                if let image { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: String(format: "%@/%02d-%d.png", out, number, index))) }
            }
        }
    }

    /// Painting what stands in front, for a photo and for a video.
    /// The hair brush: the rules with made-up answers, and the window with a real one.
    private func testHair(_ editor: FrontEditor, _ sky: CGPoint) {
        let side = Cutout.side
        func field(_ value: (Int, Int) -> Int) -> [UInt8] { (0..<Cutout.count).map { UInt8(value($0 % side, $0 / side)) } }
        // Painted on the left half; swept over the edge; the model sees thin hairs to the right of it.
        let old = field { x, _ in x < 512 ? 255 : 0 }, swept = field { x, y in abs(x - 512) < 100 && abs(y - 512) < 200 ? 255 : 0 }
        let hairs = field { x, y in x < 480 ? 255 : x < 580 && y % 20 < 6 ? 180 : 0 }
        func after(_ change: Cutout.HairBrush.Change, _ x: Int, _ y: Int) -> Int { let i = y * side + x; return Int(old[i]) * (255 - Int(change.cut[i])) / 255 + Int(change.add[i]) }
        if let change = Cutout.brushed(hairs, old: old, swept: swept, deep: 60) {
            check(after(change, 540, 502) > 150 && after(change, 540, 512) < 10 && after(change, 500, 512) < 10, "hair: loose hairs come, what is between them goes")
            check(after(change, 430, 512) >= 250 && after(change, 540, 900) == 0 && after(change, 500, 900) == 255, "hair: inside and where nobody swept stay")
        } else { check(false, "hair: an answer") }
        check(Cutout.brushed([UInt8](repeating: 0, count: Cutout.count), old: old, swept: swept, deep: 20) == nil, "hair: the model sees something else, so nothing breaks")
        let screen = CGSize(width: 1600, height: 1000), crops = [CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 1500, y: 900, width: 100, height: 100), CGRect(x: 0, y: 0, width: 1600, height: 1000)].map { Cutout.HairBrush.crop(for: $0, in: screen) }
        check(crops.allSatisfy { CGRect(origin: .zero, size: screen).contains($0) && $0.width >= 480 } && crops[2].size == screen, "hair: looks inside the picture (\(crops))")

        editor.startOverForTest()
        let edge = (0...12).map { CGPoint(x: 0.1 + Double($0) * 0.02, y: 0.6) }
        editor.sweepForTest(edge)
        check(editor.sweepsForTest == 1 && !editor.canSaveForTest && editor.canUndoForTest && editor.noteForTest == L("Looking for hairs…"), "hair: looking, not to be saved yet")
        editor.undoForTest()
        check(editor.sweepsForTest == 0 && editor.canSaveForTest && editor.isAutomaticForTest, "hair: undo stops the looking")
        let far = CGPoint(x: 0.9, y: 0.1), before = editor.coverageForTest(at: far)
        for _ in 0..<12 { editor.sweepForTest(edge) }
        check(editor.sweepsForTest == 6, "hair: impatient sweeps do not pile up (\(editor.sweepsForTest))")
        wait(90) { editor.sweepsForTest == 0 }
        check(editor.sweepsForTest == 0 && editor.canSaveForTest && editor.coverageForTest(at: far) == before && editor.coverageForTest(at: sky) < 0.1, "hair: all looked at, the rest stays (\(editor.noteForTest ?? "-"))")
        editor.sweepForTest(edge)
        editor.startOverForTest()
        wait(3)
        check(editor.isAutomaticForTest && editor.sweepsForTest == 0, "hair: analyse stops the looking too")
    }

    private func testFront() {
        tab(0)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("front\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let hills = folder.appendingPathComponent("Hills.jpg"), moment = AVAssetImageGenerator(asset: AVURLAsset(url: TemplateImages.videoURL(forName: "sunrise-lake")!))
        if let image = try? moment.copyCGImage(at: CMTime(seconds: 3, preferredTimescale: 600), actualTime: nil) {
            try? NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [:])?.write(to: hills)
        }
        host.importVideos([hills])
        wait(5) { self.host.pickedVideo?.title == "Hills" }
        guard let item = host.pickedVideo, item.title == "Hills" else { return check(false, "photo imported") }
        let url = URL(fileURLWithPath: item.path)
        if !host.clock.isOn { flip("clock") }
        press("clockOptions")
        clockPage(.more)
        wait(25) { self.texts().contains(L("Behind scenery")) }
        check(control("frontEdit", NSButton.self) != nil && texts().contains(L("Behind scenery")), "adjust button next to behind: \(texts().filter { $0.contains("ehind") || $0.contains("front") })")
        func open() -> FrontEditor? {
            press("frontEdit")
            wait(25) { FrontEditor.shown?.isReady == true }
            return FrontEditor.shown?.isReady == true ? FrontEditor.shown : nil
        }
        guard let editor = open() else { return check(false, "editor opens") }
        // A click before the tools are ready says "wait"; once they are, that goes away by itself.
        if !editor.toolsReadyForTest {
            editor.clickForTest(.object, at: CGPoint(x: 0.5, y: 0.5))
            editor.clickForTest(.wand, at: CGPoint(x: 0.5, y: 0.5))
            let waiting = editor.noteForTest
            wait(20) { editor.toolsReadyForTest }
            wait(0.3)
            check(editor.noteForTest == nil, "the wait note goes away when the tools are ready (\(waiting ?? "-"))")
            editor.clickForTest(.brush, at: .zero)
            // The wand is ready before the object tool: then that click counted.
            if !editor.isAutomaticForTest { editor.undoForTest() }
        }
        shot("editor", of: window.attachedSheet)
        // For a look at it: `FRONTLOOK=seconds`.
        if let seconds = ProcessInfo.processInfo.environment["FRONTLOOK"].flatMap(Double.init) {
            editor.paintForTest(from: CGPoint(x: 0.62, y: 0.55), to: CGPoint(x: 0.75, y: 0.62))
            wait(seconds)
            editor.undoForTest()
        }
        let sky = CGPoint(x: 0.5, y: 0.93)
        check(editor.isAutomaticForTest && editor.coverageForTest(at: sky) < 0.1, "starts with what Velieko found: sky is free")
        editor.paintForTest(from: CGPoint(x: 0.4, y: 0.93), to: CGPoint(x: 0.6, y: 0.93))
        check(editor.coverageForTest(at: sky) > 0.9 && !editor.isAutomaticForTest, "painted in front")
        editor.paintForTest(from: CGPoint(x: 0.5, y: 0.93), to: CGPoint(x: 0.5, y: 0.93), erasing: true)
        check(editor.coverageForTest(at: sky) < 0.1 && editor.coverageForTest(at: CGPoint(x: 0.42, y: 0.93)) > 0.9, "erased in the middle only")
        editor.undoForTest()
        editor.undoForTest()
        check(editor.coverageForTest(at: sky) < 0.1 && editor.isAutomaticForTest, "undo")
        // Zoomed in, the brush keeps its size on screen and paints finer.
        editor.zoomForTest(4)
        check(editor.zoomForTest.zoom == 4 && editor.zoomForTest.label == "400%", "zoomed in: \(editor.zoomForTest)")
        editor.scrollForTest(CGSize(width: 200, height: -150))
        editor.paintForTest(from: CGPoint(x: 0.4, y: 0.93), to: CGPoint(x: 0.6, y: 0.93))
        check(editor.coverageForTest(at: sky) > 0.9 && editor.coverageForTest(at: CGPoint(x: 0.5, y: 0.91)) < 0.1, "zoomed in: a finer line")
        editor.undoForTest()
        editor.zoomForTest(100)
        check(editor.zoomForTest.zoom == FrontCanvas.zooms.upperBound && !editor.zoomForTest.canZoomIn, "no further than 800%")
        editor.zoomForTest(0.1)
        check(editor.zoomForTest.zoom == 1 && editor.zoomForTest.label == "100%", "back to the whole picture")
        editor.paintForTest(from: CGPoint(x: 0.4, y: 0.93), to: CGPoint(x: 0.6, y: 0.93))
        check(editor.coverageForTest(at: CGPoint(x: 0.5, y: 0.91)) > 0.9, "whole picture: the brush as before")
        editor.startOverForTest()
        check(editor.isAutomaticForTest && editor.coverageForTest(at: sky) < 0.1, "analyse: what Velieko found again")
        editor.undoForTest()
        check(!editor.isAutomaticForTest && editor.coverageForTest(at: sky) > 0.9, "undo brings the painting back")
        editor.undoForTest()
        // Magic wand and object, one click each.
        wait(20) { editor.toolsReadyForTest }
        check(editor.toolsReadyForTest, "wand and object ready")
        editor.clickForTest(.wand, at: sky)
        wait(5) { editor.coverageForTest(at: sky) > 0.9 }
        check(editor.coverageForTest(at: sky) > 0.9 && editor.coverageForTest(at: CGPoint(x: 0.2, y: 0.95)) > 0.9 && !editor.isAutomaticForTest, "magic wand: the sky in one click")
        editor.undoForTest()
        editor.clickForTest(.wand, at: sky, tolerance: 0.02)
        wait(5) { !editor.isAutomaticForTest }
        let little = (0...20).map { editor.coverageForTest(at: CGPoint(x: Double($0) / 20, y: 0.93)) }.filter { $0 > 0.5 }.count
        editor.undoForTest()
        editor.clickForTest(.wand, at: sky, tolerance: 0.3)
        wait(5) { !editor.isAutomaticForTest }
        let much = (0...20).map { editor.coverageForTest(at: CGPoint(x: Double($0) / 20, y: 0.93)) }.filter { $0 > 0.5 }.count
        check(much >= little && much > 10, "magic wand: more tolerance, more sky (\(little), \(much))")
        editor.undoForTest()
        let ground = CGPoint(x: 0.5, y: 0.15), before = editor.coverageForTest(at: ground)
        editor.clickForTest(.wand, at: ground, erasing: true, tolerance: 0.2)
        wait(5) { editor.coverageForTest(at: ground) < 0.1 }
        check(before > 0.9 && editor.coverageForTest(at: ground) < 0.1, "magic wand takes away too")
        editor.undoForTest()
        // Impatient: 30 clicks with the wand as fast as possible, adding and taking away.
        let started = Date()
        for i in 0..<30 { editor.clickForTest(.wand, at: i % 2 == 0 ? sky : ground, erasing: i % 3 == 0, tolerance: 0.1 + Double(i % 5) * 0.05) }
        wait(30) { editor.busyForTest == 0 }
        let took = Date().timeIntervalSince(started)
        check(editor.busyForTest == 0 && took < 20, "30 quick wand clicks are all worked out (\(String(format: "%.1f", took)) s)")
        var undos = 0
        while editor.canUndoForTest && undos < 100 { editor.undoForTest(); undos += 1 }
        check(undos == 25, "undo keeps the last 25 steps (\(undos))")
        editor.startOverForTest()
        editor.clickForTest(.object, at: sky)
        wait(40) { editor.busyForTest == 0 }
        check(editor.noteForTest == L("No object there. Try the magic wand.") && editor.isAutomaticForTest && editor.coverageForTest(at: sky) < 0.1, "object: says so when there is none: \(editor.noteForTest ?? "-")")
        if let path = ProcessInfo.processInfo.environment["OBJECTPHOTO"], let photo = TemplateImages.picture(URL(fileURLWithPath: path), pixels: 1024) {
            let object = FrontTools.Objects(photo)?.object(at: CGPoint(x: 0.5, y: 0.5))
            let part = object.flatMap(DayFit.lightness) ?? 0
            check(object != nil && object!.width == photo.width && part > 0.03 && part < 0.9, "object in \(URL(fileURLWithPath: path).lastPathComponent)")
        }
        if #available(macOS 14, *) { testHair(editor, sky) }
        editor.clickForTest(.brush, at: sky)
        editor.paintForTest(from: CGPoint(x: 0.4, y: 0.93), to: CGPoint(x: 0.6, y: 0.93))
        editor.finishForTest(saving: false)
        wait(0.3)
        check(FrontEditor.shown == nil && !FrontEdits.has(url), "cancel keeps nothing")
        flip("clockBehind")
        check(host.clock.isBehind == false, "clock in front before painting")
        guard let again = open() else { return check(false, "editor opens again") }
        again.paintForTest(from: CGPoint(x: 0.4, y: 0.93), to: CGPoint(x: 0.6, y: 0.93))
        again.finishForTest(saving: true)
        wait(3) { self.texts().contains(L("Behind your own foreground")) }
        check(host.clock.isBehind, "painting puts the clock behind again")
        check(FrontEdits.has(url) && texts().contains(L("Behind your own foreground")), "own foreground saved: \(FrontEdits.has(url)) \(texts().filter { $0.contains("ehind") || $0.contains("front") })")
        let index = (try? Data(contentsOf: FrontEdits.folder.appendingPathComponent("index.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        check((index?["fronts"] as? [String: String])?[FrontEdits.key(url)] != nil, "listed for Widiko")
        var photoView: WallpaperView? { preview?.content as? WallpaperView }
        wait(8) { photoView?.layers != nil && photoView?.clockIsBehind == true }
        check(photoView?.clockIsBehind == true, "preview uses it")
        guard let third = open() else { return check(false, "editor opens a third time") }
        check(!third.isAutomaticForTest && third.coverageForTest(at: sky) > 0.9, "opens with the own painting")
        third.startOverForTest()
        check(third.isAutomaticForTest && third.coverageForTest(at: sky) < 0.1, "start over")
        third.finishForTest(saving: true)
        wait(3) { self.texts().contains(L("Behind scenery")) }
        check(!FrontEdits.has(url) && texts().contains(L("Behind scenery")), "back to what Velieko finds")
        // Gone with the photo.
        let fourth = open()
        fourth?.paintForTest(from: CGPoint(x: 0.4, y: 0.93), to: CGPoint(x: 0.6, y: 0.93))
        fourth?.finishForTest(saving: true)
        check(FrontEdits.has(url), "painted again: \(fourth != nil) \(FrontEditor.shown == nil)")
        host.remove(item)
        wait()
        check(!FrontEdits.has(url), "removed with the photo")
        // A video: nothing clear in front, painted by hand.
        click(card(.template("aurora")), "aurora")
        wait(10) { !self.texts().contains(L("Looking what is in front…")) }
        guard let movie = shownContent?.movie else { return check(false, "aurora is a video") }
        let video = URL(fileURLWithPath: movie.path)
        guard let painter = open() else { return check(false, "editor opens for a video") }
        painter.paintForTest(from: CGPoint(x: 0, y: 0.1), to: CGPoint(x: 1, y: 0.1))
        painter.finishForTest(saving: true)
        var videoView: VideoWallpaperView? { preview?.content as? VideoWallpaperView }
        wait(8) { self.control("clockBehind", NSSwitch.self)?.isEnabled == true && videoView?.clockIsBehind == true }
        check(control("clockBehind", NSSwitch.self)?.isEnabled == true && videoView?.clockIsBehind == true, "video: behind what was painted")
        if let last = open() {
            last.startOverForTest()
            last.finishForTest(saving: true)
        }
        wait(8) { videoView?.clockIsBehind == false }
        check(!FrontEdits.has(video) && videoView?.clockIsBehind == false, "video: back to nothing in front")
        // Saving fails (as on a full disk): the editor says so and stays open, with the painting.
        wait(8) { self.control("frontEdit", NSButton.self) != nil && !self.texts().contains(L("Looking what is in front…")) }
        wait(1) // the page is still being laid out after the editor before
        guard let full = open() else { return check(false, "editor opens on a full disk") }
        full.paintForTest(from: CGPoint(x: 0, y: 0.1), to: CGPoint(x: 1, y: 0.1))
        FrontEdits.failNextSaveForTest = true
        full.finishForTest(saving: true)
        check(FrontEditor.shown === full && full.statusForTest == L("Your foreground could not be saved. Is the disk full? Make room and try again.") && !full.isAutomaticForTest && !FrontEdits.has(video),
              "full disk: the editor stays open and says so")
        full.finishForTest(saving: true)
        check(FrontEditor.shown == nil && FrontEdits.has(video), "and saves once there is room")
        FrontEdits.save(nil, for: video)
        // Saving fails (as on a full disk): the painting from before stays, now and after a restart.
        let lost = URL(fileURLWithPath: "/nowhere/Front test \(getpid()).mov")
        let white = ClockDrawing.picture(CGSize(width: 8, height: 8), 1) { $0.setFillColor(.white); $0.fill(CGRect(x: 0, y: 0, width: 8, height: 8)) }
        FrontEdits.save(white, for: lost)
        FrontEdits.forgetRemembered()
        let wasKept = FrontEdits.has(lost)
        let wider = ClockDrawing.picture(CGSize(width: 16, height: 8), 1) { $0.setFillColor(.white); $0.fill(CGRect(x: 0, y: 0, width: 16, height: 8)) }
        FrontEdits.failNextSaveForTest = true
        let refused = !FrontEdits.save(wider, for: lost), now = FrontEdits.mask(for: lost)?.width
        FrontEdits.forgetRemembered()
        check(wasKept && refused && now == 8 && FrontEdits.mask(for: lost)?.width == 8, "a foreground that could not be saved leaves the one before")
        check(FrontEdits.save(wider, for: lost) && FrontEdits.mask(for: lost)?.width == 16, "and the next try works")
        FrontEdits.save(nil, for: lost)
    }

    private var shownContent: WallpaperSettings.Content? { host.draft.content(of: host.picked) }

    /// A video with a still camera and a clear sky, and one without. Leaves the options of the clock open.
    private func testSky() {
        var shown: VideoWallpaperView? { preview?.content as? VideoWallpaperView }
        click(card(.template("sunrise-lake")), "sunrise")
        flip("clock")
        press("clockOptions")
        clockPage(.more)
        wait(60) { self.control("clockBehind", NSSwitch.self)?.isEnabled == true }
        check(control("clockBehind", NSSwitch.self)?.state == .on && texts().contains(L("Behind scenery")), "sky found in a video")
        wait(5) { shown?.clockIsBehind == true }
        check(shown?.clockIsBehind == true, "clock behind the landscape in the preview")
        press("save")
        var view: VideoWallpaperView? { desktop as? VideoWallpaperView }
        wait(8) { view?.clockIsBehind == true }
        check(view?.clockIsBehind == true, "and on the desktop")
        let playing = desktop, screen = window.screen!.frame
        flip("clockBehind")
        check(shown?.clockIsBehind == false, "in front again")
        flip("clockBehind")
        check(shown?.clockIsBehind == true, "and behind again")
        // The date's own switch is on the Date page.
        clockPage(.date)
        wait(8) { self.control("clockDateBehind", NSSwitch.self)?.isEnabled == true }
        check(shown?.dateIsBehind == false && control("clockDateBehind", NSSwitch.self)?.isEnabled == true, "the date stays in front at first")
        flip("clockDateBehind")
        check(shown?.dateIsBehind == true, "the date behind the landscape too")
        flip("clockDateBehind")
        check(shown?.dateIsBehind == false, "the date in front again")
        clockPage(.more)
        wait(8) { self.control("clockBehind", NSSwitch.self)?.isEnabled == true }
        MouseFollower.shared.tell(NSPoint(x: screen.maxX - 5, y: screen.midY))
        check(view?.depthForTest == 0, "stands still without 3D")
        flip("clockMoves")
        press("save")
        wait(0.5)
        MouseFollower.shared.tell(NSPoint(x: screen.maxX - 5, y: screen.midY))
        let right = view?.depthForTest ?? 0
        MouseFollower.shared.tell(NSPoint(x: screen.minX + 5, y: screen.midY))
        let left = view?.depthForTest ?? 0
        check(savedClock.moves && right > 5 && left < -5 && view?.skyFollowsVideo == true && desktop === playing, "video moves with the mouse: \(right), \(left)")
        checkCalm3D(right) { view?.depthForTest ?? 0 }
        flip("clockMoves")
        press("save")
        wait(0.3)
        check(view?.depthForTest == 0, "and stands still again")
        click(card(.template("aurora")), "aurora")
        wait(20) { self.texts().contains(L("Nothing clear to stand behind")) }
        check(control("clockBehind", NSSwitch.self)?.isEnabled == false && shown?.clockIsBehind == false, "no landscape: the clock stays in front")
        click(card(.template("space")), "black hole")
        wait(20) { self.texts().contains(L("Nothing clear to stand behind")) }
        check(control("clockBehind", NSSwitch.self)?.isEnabled == false && shown?.clockIsBehind == false, "black hole: nothing in front")
    }

    /// Weather and battery, without the internet: the answers are given here.
    private func testClockExtras() {
        let place = Data(#"{"results":[{"name":"Utrecht","latitude":52.09083,"longitude":5.12222}]}"#.utf8)
        let answer = Data(#"{"current":{"temperature_2m":7.7,"weather_code":3,"is_day":0}}"#.utf8)
        let town = Town(name: "Utrecht", latitude: 52.09, longitude: 5.12)
        check(Weather.town(from: place) == town && Weather.town(from: Data(#"{"generationtime_ms":1}"#.utf8)) == nil, "finds a town")
        check(Weather.report(from: answer) == .init(celsius: 7.7, symbol: "cloud.fill") && Weather.report(from: Data("<html>".utf8)) == nil, "reads the weather")
        check(Weather.degrees(7.7, locale: Locale(identifier: "nl_NL")) == "8°" && Weather.degrees(7.7, locale: Locale(identifier: "en_US")) == "46°" && Weather.degrees(-0.3, locale: Locale(identifier: "nl_NL")) == "0°",
              "degrees: \(Weather.degrees(7.7, locale: Locale(identifier: "en_US")))")
        let names = (0...99).flatMap { [Weather.symbol($0, isDay: true), Weather.symbol($0, isDay: false)] } + (0...100).flatMap { [Battery.symbol(.init(percent: $0, isCharging: false)), Battery.symbol(.init(percent: $0, isCharging: true))] }
        check(Set(names).allSatisfy { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }, "every symbol exists")
        press("clockOptions")
        clockPage(.date)
        press("clockWeather")
        wait(0.5)
        check(TownQuestion.shown?.isShown == true && !host.clock.showsWeather, "asks for the town first")
        let townBar = TownQuestion.shown?.contentViewController?.view.all(OfflineBar.self).first
        check(townBar != nil && townBar!.isHidden == NuvikoOnline.shared.isOnline, "town: offline notice only while offline")
        TownQuestion.shown?.close()
        var width: CGFloat { (clock(preview?.content)?.front.sublayers?.first?.frame.width) ?? 0 }
        let before = width
        Weather.shared.show(.init(celsius: 21, symbol: "sun.max.fill"), in: town)
        host.change(refresh: true) { ($0[clock: self.host.picked].town, $0[clock: self.host.picked].showsWeather) = (town, true) }
        wait(0.3)
        check(width > before + 5, "weather next to the date: \(before), \(width)")
        let sunny = width
        Weather.shared.show(.init(celsius: -12, symbol: "cloud.snow.fill"), in: town)
        wait(0.2)
        check(width != sunny, "new weather shows right away")
        wait(0.3)
        let bar = window.contentView?.all(OfflineBar.self).first
        check(bar != nil && bar!.isHidden == NuvikoOnline.shared.isOnline && (NuvikoOnline.shared.isOnline || bar!.fittingSize.height > 20),
              "weather: offline notice only while offline (\(NuvikoOnline.shared.isOnline ? "online" : "offline"))")
        if Battery.level != nil {
            let without = width
            press("clockBattery")
            wait(0.3)
            check(host.clock.showsBattery && width > without + 5, "battery")
        }
        press("save")
        wait(0.5)
        check(savedClock.town == town && savedClock.showsWeather && clock(desktop)?.front.isHidden == false, "saved")
        press("clockWeather")
        check(!host.clock.showsWeather && host.clock.town == town, "off, and the town is kept")
        host.cancel()
    }

    /// The two finders together: hair of the one, whole things of the other.
    private func testCutout() {
        let side = Cutout.side
        func mask(_ value: (Int, Int) -> UInt8) -> [UInt8] { (0..<side * side).map { value($0 % side, $0 / side) } }
        func at(_ values: [UInt8], _ x: Int, _ y: Int) -> UInt8 { values[y * side + x] }
        let body = { (x: Int, y: Int) in (300..<700).contains(x) && (300..<900).contains(y) }
        // Soft hair above the body, and faint haze in a corner.
        let hair = mask { x, y in body(x, y) ? 255 : (300..<700).contains(x) && (280..<300).contains(y) ? 120 : x > 950 && y > 950 ? 110 : 0 }
        // macOS: the body, a staff next to it, and a strip of background along the hair.
        let figure = mask { x, y in body(x, y) || ((100..<160).contains(x) && (100..<900).contains(y)) || ((300..<700).contains(x) && (278..<300).contains(y)) ? 255 : 0 }
        let both = Cutout.join(hair, figure)
        check(at(both, 500, 600) == 255 && at(both, 130, 500) > 240, "cutout: the staff comes along (\(at(both, 130, 500)))")
        check((100...140).contains(at(both, 500, 290)), "cutout: hair stays soft (\(at(both, 500, 290)))")
        check(at(both, 1000, 1000) == 0 && at(both, 850, 500) == 0, "cutout: haze far away goes")
        check(Cutout.join(mask { _, _ in 0 }, figure) == figure, "cutout: when the model sees nothing, macOS decides")
        // Half see-through pieces all over the body: the model doubts, then nothing may shine through.
        let unsure = mask { x, y in body(x, y) ? ((x / 40 + y / 40) % 4 == 0 ? 120 : 255) : 0 }, plain = mask { x, y in body(x, y) ? 255 : 0 }
        check(Cutout.doubt(hair, in: plain) < 0.01 && Cutout.doubt(unsure, in: plain) > 0.15 && Cutout.join(unsure, plain) == plain, "cutout: when the model doubts, macOS decides")
        check(Cutout.overlap(plain, plain) == 1 && Cutout.overlap(plain, mask { x, y in body(x - 100, y) ? 255 : 0 }) < 0.7 && Cutout.overlap(mask { _, _ in 0 }, mask { _, _ in 0 }) == 0, "cutout: how much two moments are the same")
        check(Cutout.middle([plain, mask { _, _ in 0 }, plain]) == plain && Cutout.middle([]) == nil, "cutout: the middle of some moments")
        let passing = { (at: Int) in mask { x, y in body(x, y) || ((at..<at + 60).contains(x) && y < 900) ? 255 : 0 } }
        check(Cutout.steady([passing(20), passing(120), passing(220), passing(800), passing(900)]) == plain, "cutout: a tree that passes by goes, the figure stays")
        check(Cutout.steady((0..<5).map { step in mask { x, y in body(x - step * 60, y) ? 255 : 0 } }) == nil, "cutout: nothing when it walks")
        // The crisp edge: a gap between arm and body stays open, a place where the model fades away does not.
        let gap = { (x: Int, y: Int) in (400..<460).contains(x) && (500..<700).contains(y) }
        let withGap = CutoutEdge.body(mask { x, y in body(x, y) && !gap(x, y) ? 255 : 0 }, plain)
        check(at(withGap, 430, 600) == 0 && at(withGap, 350, 600) == 255, "cutout: a real gap stays open")
        let fading = CutoutEdge.body(mask { x, y in !body(x, y) ? 0 : y < 500 ? 255 : UInt8(max(0, 255 - (y - 500))) }, plain)
        check(at(fading, 500, 880) == 255, "cutout: where the model fades away is no gap")
        check(CutoutEdge.body([UInt8](repeating: 0, count: Cutout.count), nil).allSatisfy { $0 == 0 }, "cutout: nothing stays nothing")
        // The rough body is some pixels wrong; the edge has to land on the line of the picture.
        let drawn = ClockDrawing.picture(CGSize(width: 1280, height: 720), 1) { context in
            context.setFillColor(CGColor(red: 0.1, green: 0.3, blue: 0.4, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
            context.setFillColor(CGColor(red: 0.95, green: 0.8, blue: 0.7, alpha: 1)); context.fill(CGRect(x: 400, y: 100, width: 400, height: 500))
        }!
        let rough = mask { x, y in (Int(403.0 / 1.25)..<Int(797.0 / 1.25)).contains(x) && (Int(123.0 * 1024 / 720)..<Int(617.0 * 1024 / 720)).contains(y) ? 255 : 0 }
        if let edge = CutoutEdge.alpha(rough, on: [drawn]) {
            var alpha = [UInt8](repeating: 0, count: 1280 * 720)
            alpha.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: 1280, height: 720, bitsPerComponent: 8, bytesPerRow: 1280, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)?.draw(edge, in: CGRect(x: 0, y: 0, width: 1280, height: 720)) }
            let row = 360 * 1280
            check(alpha[row + 397] < 10 && alpha[row + 402] > 245 && alpha[row + 797] > 245 && alpha[row + 802] < 10, "cutout: the edge lies on the line (\((396...403).map { alpha[row + $0] }))")
        } else { check(false, "cutout: a crisp edge") }
        check(CutoutEdge.alpha(rough, on: []) == nil, "cutout: no picture, no edge")
        // The object tool: two things next to each other, and a click on one of them.
        let two = mask { x, y in (200..<800).contains(y) && ((100..<400).contains(x) || (600..<900).contains(x)) ? 255 : 0 }
        let one = Cutout.part(of: two, at: CGPoint(x: 0.25, y: 0.5))
        check(one.map { at($0, 250, 500) == 255 && at($0, 750, 500) == 0 } == true, "cutout: only the thing that was clicked")
        check(Cutout.part(of: two, at: CGPoint(x: 0.5, y: 0.5)) == nil && Cutout.part(of: two, at: CGPoint(x: 9, y: -9)) == nil && Cutout.part(of: [], at: .zero) == nil && Cutout.part(of: mask { _, _ in 255 }, at: .zero) == nil, "cutout: nothing there, or everything")
        check(at(Cutout.join(hair, nil), 500, 600) == 255, "cutout: also without macOS")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cutout\(getpid()).bin")
        try? Data([1, 2, 3]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        check(Cutout.kept(for: file) == nil, "cutout: nothing kept yet")
        Cutout.keep(both, for: file)
        check(Cutout.kept(for: file) == both, "cutout: kept")
        Cutout.keep([], for: file)
        check(Cutout.kept(for: file) == [], "cutout: kept that there is nothing")
        // The kept answer replaced by someone else: far too much in a small file, or a link to a pipe. Never waits, never fills the memory.
        let files = FileManager.default, answers = (try? files.contentsOfDirectory(at: Cutout.folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let date = { (file: URL) in (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        if let answer = answers.max(by: { date($0) < date($1) }), let bomb = try? (Data(count: 300_000_000) as NSData).compressed(using: .lzfse) {
            try? (bomb as Data).write(to: answer)
            check(bomb.length < side * side * 2 && Cutout.kept(for: file) == nil, "cutout: an answer that unpacks far too large is ignored (\(bomb.length))")
            let pipe = files.temporaryDirectory.appendingPathComponent("Velieko cutout pipe \(getpid())")
            mkfifo(pipe.path, 0o600)
            try? files.removeItem(at: answer)
            try? files.createSymbolicLink(at: answer, withDestinationURL: pipe)
            var done = false, found: [UInt8]?
            DispatchQueue.global().async { found = Cutout.kept(for: file); done = true }
            wait(3) { done }
            check(done && found == nil, "cutout: a link to a pipe is not read")
            Cutout.keep([], for: file)
            check(Cutout.kept(for: file) == [], "cutout: and is replaced by a new answer")
            try? files.removeItem(at: pipe)
        } else { check(false, "cutout: an answer to replace") }
        try? Data([1, 2, 3, 4]).write(to: file)
        check(Cutout.kept(for: file) == nil, "cutout: another photo in the same place is looked at again")
    }

    /// A drawn figure of three seconds that stays in its place, or walks from left to right.
    private func figureFilm(_ name: String, walks: Bool, in folder: URL) -> URL? {
        let given = ProcessInfo.processInfo.environment["FIGURE"].flatMap { NSImage(contentsOfFile: $0) }
        func moment(_ time: Double, walks: Bool) -> CGImage? {
            ClockDrawing.picture(CGSize(width: 960, height: 540), 1) { context in
                NSGraphicsContext.saveGraphicsState()
                defer { NSGraphicsContext.restoreGraphicsState() }
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                NSColor(hex: "#27506B")!.setFill()
                NSRect(x: 0, y: 0, width: 960, height: 540).fill()
                let x = walks ? 60 + time * 190 : 330 + sin(time * 3) * 2
                if let given { given.draw(in: NSRect(x: x, y: 20, width: 300 * given.size.width / given.size.height, height: 480)); return }
                NSColor(hex: "#F2B48C")!.setFill()
                NSBezierPath(ovalIn: NSRect(x: x + 95, y: 330, width: 110, height: 130)).fill()
                NSColor(hex: "#3A2016")!.setFill()
                NSBezierPath(ovalIn: NSRect(x: x + 85, y: 410, width: 130, height: 75)).fill()
                for eye in [122.0, 164] { NSBezierPath(ovalIn: NSRect(x: x + eye, y: 388, width: 13, height: 13)).fill() }
                NSColor(hex: "#E8443A")!.setFill()
                NSBezierPath(roundedRect: NSRect(x: x + 60, y: 130, width: 180, height: 210), xRadius: 50, yRadius: 50).fill()
                NSColor(hex: "#F7E9D0")!.setFill()
                for leg in [85.0, 160] { NSBezierPath(rect: NSRect(x: x + leg, y: 0, width: 55, height: 140)).fill() }
            }
        }
        let url = folder.appendingPathComponent(name + ".mp4")
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return nil }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 960, AVVideoHeightKey: 540])
        let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 960, kCVPixelBufferHeightKey as String: 540])
        writer.add(input)
        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)
        for n in 0..<30 {
            wait(5) { input.isReadyForMoreMediaData }
            var buffer: CVPixelBuffer?
            guard let pool = frames.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer, let image = moment(Double(n) / 10, walks: walks) else { return nil }
            CIContext().render(CIImage(cgImage: image), to: buffer)
            frames.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 10))
        }
        input.markAsFinished()
        var isDone = false
        writer.finishWriting { DispatchQueue.main.async { isDone = true } }
        wait(10) { isDone }
        return writer.status == .completed ? url : nil
    }

    /// Words can be read in every theme, light and dark, also with colours of your own.
    private func testReadable() {
        let before = saved
        var bad: [String] = [], seen = 0
        for theme in UITheme.allCases {
            for dark in [false, true] {
                for accent in [UILook.theme] + UILook.colours {
                    host.changeLook { ($0.uiTheme, $0.uiAppearance, $0.uiLook) = (theme, dark ? .dark : .light, UILook()); $0.uiLook.accent = accent }
                    let style = UIThemeStyle.style(for: saved, mood: nil)
                    window.effectiveAppearance.performAsCurrentDrawingAppearance {
                        for back in style.grounds {
                            let box = (style.boxFill ?? .clear).over(back), pill = NSColor.ink(0.085).over(box), chosen = NSColor.chosen.over(pill), side = style.sidebarFill.over(back)
                            let ink = Look.accentInk(window.contentView!)
                            for (name, words, under) in [("words", NSColor.labelColor, box), ("quiet", .quiet, box), ("quiet outside", .quiet, back), ("notice", .notice, back), ("pill", .labelColor, pill),
                                                         ("main", Look.onAccent, Look.accent), ("chosen", ink, chosen), ("sidebar", .labelColor, NSColor.chosen.over(side)), ("end of the sidebar", .labelColor, NSColor.chosen.over(back))] {
                                seen += 1
                                let value = words.over(under).contrast(with: under)
                                if value < 4.5 { bad.append("\(theme.rawValue) \(dark ? "dark" : "light") \(accent) \(name) \(String(format: "%.1f", value))") }
                            }
                        }
                    }
                }
            }
        }
        check(bad.isEmpty, "readable in every theme (\(seen) looked at, too weak: \(Set(bad).sorted().filter { !$0.contains("#") })")
        VideoStore.shared.update { $0 = before }
        host.lookChanged()
    }

    /// With `SELFTEST_SHOTS=<folder>`: every page, light and dark, large and small, to check by eye.
    private func tour() {
        guard ProcessInfo.processInfo.environment["SELFTEST_SHOTS"] != nil else { return }
        let before = saved, size = window.contentLayoutRect.size
        for (name, dark, theme) in [("light", false, UITheme.standard), ("dark", true, .standard), ("aurora", true, .aurora), ("sunset", false, .sunset), ("frost", false, .frost), ("frostdark", true, .frost)] {
            host.changeLook { ($0.uiAppearance, $0.uiTheme) = (dark ? .dark : .light, theme) }
            for (index, page) in ["wallpaper", "look", "settings"].enumerated() {
                tab(index)
                if index == 0, let video = saved.playlist.first { host.choose(video.id.uuidString) }
                wait(1)
                shot("\(name)-\(index + 1)-\(page)")
                guard theme == .standard, !dark else { continue }
                if index == 0 {
                    press("videoMore"); wait(0.5); shot("\(name)-1-fine"); press("fineBack")
                    host.changeClock(refresh: true) { $0.isOn = true }
                    wait(1); shot("\(name)-1-clock")
                    press("clockOptions"); wait(0.5); shot("\(name)-1-clock-style"); press("clockBack")
                    press("lockScreen"); wait(0.5); shot("\(name)-1-lock"); press("screen0")
                    host.cancel()
                }
                if index == 1 { moreLook(true); shot("\(name)-2-more"); moreLook(false) }
                if index == 2 { more(true); shot("\(name)-3-more"); more(false) }
            }
        }
        host.changeLook { ($0.uiAppearance, $0.uiTheme) = (.light, .standard) }
        for (name, appearance) in [("light", UIAppearance.light), ("dark", .dark)] {
            host.changeLook { $0.uiAppearance = appearance }
            tab(0)
            host.search()
            host.searchSheet?.field.stringValue = "e"
            (host.searchSheet?.field).map { host.searchSheet?.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: $0)) }
            shot("\(name)-4-search", of: host.searchSheet?.window)
            host.searchSheet?.window.contentView?.all(NSButton.self).first { $0.identifier?.rawValue == "searchDone" }?.performClick(nil)
            wait(3) { self.window.attachedSheet == nil }
            press("videoHelp")
            shot("\(name)-4-help", of: VideoHelp.shown?.contentViewController?.view.window)
            VideoHelp.shown?.close()
            host.setTakesTurns(true)
            shot("\(name)-4-turns")
            host.cancel()
        }
        host.changeLook { ($0.uiAppearance, $0.uiLook.letters, $0.uiLook.pictures) = (.light, .serif, 240) }
        shot("own-1")
        host.changeLook { $0.uiLook = UILook() }
        window.setContentSize(window.contentMinSize)
        wait(0.5)
        for index in 0..<3 { tab(index); wait(0.6); shot("small-\(index + 1)") }
        window.setContentSize(size)
        // For the README: as it is for someone who just chose a wallpaper.
        tab(0)
        VideoStore.shared.update { $0.playlist = []; $0.mode = .animated }
        host.reloadFromStore()
        host.choose(WallpaperSettings.Choice.template("mountain-cloud"))
        host.changeClock(refresh: true) { ($0.isOn, $0.isBehind, $0.size, $0.y) = (true, true, 0.4, 0.6) }
        press("save")
        wait(8) { (self.preview?.content as? VideoWallpaperView)?.clockIsBehind == true }
        wait(5)
        shot("readme")
        VideoStore.shared.update { $0 = before }
        host.lookChanged()
        host.reloadFromStore()
        tab(0)
    }

    /// Pictures of a moving figure with now and then a hole or a lost piece: the ones around them know better.
    private func testTracker() {
        let width = 200, height = 120
        /// A square with lines on it, on a background with other lines; it moves 3 to the right and 1 down each time.
        func picture(_ n: Int, hole: Bool = false, isCut: Bool = false) -> FrontTracker.Picture {
            var mask = [UInt8](repeating: 0, count: width * height), light = mask
            for y in 0..<height {
                for x in 0..<width {
                    let i = y * width + x, u = x - 40 - n * 3, v = y - 30 - n, isIn = (0..<60).contains(u) && (0..<50).contains(v) && !isCut
                    light[i] = isIn ? UInt8(140 + (u * u / 7 + v * 5) % 90) : isCut ? UInt8((x * 7 + y * 13) % 250) : UInt8(20 + (x / 9 + y / 7) % 3 * 12)
                    mask[i] = isIn && !(hole && (20..<44).contains(u) && (10..<34).contains(v)) ? 255 : 0
                }
            }
            return .init(mask: mask, light: light)
        }
        func wrong(_ own: FrontTracker.Picture, _ sides: [[FrontTracker.Picture]], _ right: FrontTracker.Picture) -> Int {
            let votes = FrontTracker.votes(own, sides, width, height)
            return right.mask!.indices.filter { (votes.yes[$0] > votes.all[$0] / 2) != (right.mask![$0] > 127) }.count
        }
        let before = [9, 8, 7, 6].map { picture($0) }, after = [11, 12, 13, 14].map { picture($0) }
        let hole = wrong(picture(10, hole: true), [before, after], picture(10)), whole = wrong(picture(10), [before, after], picture(10))
        check(hole < 40, "tracker: a hole in one picture is closed (\(hole) of 576 wrong)")
        check(whole < 40, "tracker: the figure stays in its place while it moves (\(whole) wrong)")
        let alone = wrong(picture(10), [[], []], picture(10)), cut = wrong(picture(10), [before, [picture(11, isCut: true), picture(12, isCut: true)]], picture(10))
        check(alone == 0 && cut < 40, "tracker: alone, and at a cut in the film (\(alone), \(cut) wrong)")
        let nothing = FrontTracker.votes(.init(mask: nil, light: picture(10).light), [[], []], width, height)
        check(nothing.all.allSatisfy { $0 == 0 }, "tracker: nothing found is no vote")
        let lost = wrong(.init(mask: nil, light: picture(10).light), [before, after], picture(10))
        check(lost < 60, "tracker: a picture without a figure gets it from the others (\(lost) wrong)")
    }

    /// The clock behind a figure that walks: asked for, cancelled, worked out, played and forgotten.
    private func testMoving() {
        testTracker()
        guard #available(macOS 14, *) else { return }
        tab(0)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("moving\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        guard let film = figureFilm("Walker", walks: true, in: folder) else { return check(false, "moving: a test video") }
        host.importVideos([film])
        wait(8) { self.host.pickedVideo?.title == "Walker" }
        guard let item = host.pickedVideo, item.title == "Walker" else { return check(false, "moving: added") }
        let url = URL(fileURLWithPath: item.path)
        func files() -> Int { ((try? FileManager.default.contentsOfDirectory(atPath: MovingFront.folder.path)) ?? []).count }
        func bar() -> NSProgressIndicator? { control("followProgress", NSProgressIndicator.self) }
        press("save")
        if !host.clock.isOn { flip("clock") }
        press("clockOptions")
        clockPage(.more)
        wait(60) { self.texts().contains(L("Nothing clear to stand behind")) }
        check(control("clockBehind", NSSwitch.self)?.isEnabled == false && control("followsFigure", NSSwitch.self)?.state == .off, "moving: offered where one mask is not enough")
        flip("followsFigure")
        wait(5) { bar() != nil }
        check(bar() != nil && host.pickedVideo?.followsFigure == false, "moving: a bar while it works")
        wait(5) { MovingFrontJob.shared.progress > 0.2 }
        shot("moving-busy")
        press("followCancel")
        wait(20) { MovingFrontJob.shared.path == nil }
        wait(1) { bar() == nil }
        check(bar() == nil && control("followsFigure", NSSwitch.self)?.state == .off && files() == 0 && host.pickedVideo?.movingFront == nil, "moving: Cancel leaves nothing behind (\(files()))")

        flip("followsFigure")
        // It goes on while something else is chosen.
        wait(2) { bar() != nil }
        host.choose(WallpaperSettings.Choice.template("space"))
        wait(90) { MovingFrontJob.shared.path == nil }
        host.choose(item.id.uuidString)
        wait(1)
        guard let front = host.pickedVideo?.movingFront else { return check(false, "moving: worked out (\(host.diagnostics["status"] ?? "-"))") }
        check(host.hasChanges && host.clock.isBehind && files() == 1 && front.table.times.count == 30, "moving: ready, and not saved by itself (\(front.table.times.count))")
        // The figure is 60 + 190 a second from the left, and about 190 wide.
        var bytes = [UInt8](repeating: 0, count: front.table.width * front.table.height), wrong: [Int] = []
        for n in 0..<30 {
            guard front.read(n, into: &bytes) else { wrong.append(n); continue }
            func free(_ x: Double) -> UInt8 { bytes[Int(0.55 * Double(front.table.height)) * front.table.width + Int(x / 960 * Double(front.table.width))] }
            let middle = 60 + Double(n) * 19 + 150
            if free(middle) > 20 || free(middle - 130) < 235 || free(min(middle + 130, 950)) < 235 { wrong.append(n) }
        }
        check(wrong.isEmpty, "moving: the mask walks along (wrong: \(wrong))")
        if control("clockOptions", NSButton.self) != nil { press("clockOptions") }
        clockPage(.more)
        wait(2) { self.control("followsFigure", NSSwitch.self)?.state == .on }
        check(control("followsFigure", NSSwitch.self)?.state == .on && control("clockBehind", NSSwitch.self)?.isEnabled == true, "moving: the window says so")
        shot("moving-ready")
        var shown: VideoWallpaperView? { preview?.content as? VideoWallpaperView }
        wait(5) { shown?.clockIsBehind == true }
        var seen: Set<Int> = [], late = 0
        for _ in 0..<40 {
            wait(0.07)
            guard let now = shown?.movingForTest else { continue }
            seen.insert(now.shown)
            let gap = abs(now.shown - now.wanted)
            if min(gap, 30 - gap) > 1 { late += 1 }
        }
        // Under other windows the preview stands still, and the masks with it.
        let isSeen = window.occlusionState.contains(.visible)
        check(shown?.clockIsBehind == true && (seen.count > 12 || !isSeen) && late <= 2, "moving: in step with the video (\(seen.count) pictures, late \(late), window seen \(isSeen))")
        press("save")
        wait(5) { (self.desktop as? VideoWallpaperView)?.movingForTest != nil }
        check((desktop as? VideoWallpaperView)?.movingForTest != nil && saved.playlist.first { $0.id == item.id }?.followsFigure == true, "moving: on the desktop after Save")
        // Several times: it may stop just between two pictures.
        var moved: [String] = [], rounds = 0, tries = 0
        while rounds < 8, tries < 20 {
            tries += 1
            (desktop as? VideoWallpaperView)?.setPaused(true)
            wait(0.55)
            let still = (desktop as? VideoWallpaperView)?.movingForTest
            wait(0.15)
            let state = (desktop as? VideoWallpaperView)?.diagnosticState()["playback"] as? String ?? "-", later = (desktop as? VideoWallpaperView)?.movingForTest
            // Another app came in front: Velieko itself lets the video go on, so this round says nothing.
            guard state != "playing" else { wait(0.23); continue }
            rounds += 1
            if still == nil || still?.shown != later?.shown || still?.shown != still?.wanted { moved.append("\(still.map { "\($0)" } ?? "-") then \(later.map { "\($0)" } ?? "-") \(state)") }
            (desktop as? VideoWallpaperView)?.setPaused(false)
            wait(0.23)
        }
        check(moved.isEmpty && rounds == 8, "moving: stands still with the video (\(moved), \(rounds) of \(tries))")

        // Another part, and files that someone else made.
        check(MovingFront(url, from: 0.5, to: 2) != nil && MovingFront(url, from: 0, to: 0) != nil, "moving: a shorter part needs no new work")
        guard let file = MovingFront.file(for: url), let good = try? Data(contentsOf: file) else { return check(false, "moving: a file") }
        var bad = good
        for i in stride(from: 0, to: bad.count / 3, by: 7) { bad[i] ^= 0x5A }
        try? bad.write(to: file)
        if let broken = MovingFront(url, from: 0, to: 0) { for n in broken.table.times.indices { _ = broken.read(n, into: &bytes) } }
        let table = MovingFront.table(in: good)!
        func made(_ change: (inout MovingFront.Table) -> Void) -> Data {
            var new = table
            change(&new)
            let text = (try? JSONEncoder().encode(new)) ?? Data()
            let length: [UInt8] = (0..<8).map { UInt8(truncatingIfNeeded: text.count >> (56 - $0 * 8)) }
            return Data(good.prefix(table.ends.last!)) + text + Data(length)
        }
        var refused: [Data] = [Data(), Data(repeating: 255, count: 40), good.prefix(good.count / 2), good.dropLast(3)]
        refused.append(made { $0.width = 1_000_000 })
        refused.append(made { $0.height = -4 })
        refused.append(made { $0.ends[3] = 5_000_000_000 })
        refused.append(made { $0.ends[0] = -1 })
        refused.append(made { $0.times.removeLast() })
        refused.append(made { $0.times[2] = 0 })
        refused.append(made { $0.version = 99 })
        check(refused.allSatisfy { MovingFront.table(in: Data($0)) == nil } && MovingFront.table(in: made { _ in }) != nil, "moving: refuses a broken file")
        try? good.write(to: file)
        var short = item
        (short.trimStart, short.trimEnd, short.followsFigure) = (0.5, 2, true)
        check(short.movingFront != nil && MovingFrontRow.text(42) == L("About %d seconds left", 45) && MovingFrontRow.text(200) == L("About %d minutes left", 4), "moving: how long it takes")

        // At the start: only what belongs to a video stays.
        for name in ["0123.front", "0123.front.part"] { try? good.write(to: MovingFront.folder.appendingPathComponent(name)) }
        MovingFront.tidy(keeping: [url])
        check(files() == 1 && host.pickedVideo?.movingFront != nil, "moving: old files are cleaned up (\(files()))")

        let other = folder.appendingPathComponent("other"), real = folder.appendingPathComponent("real"), disk = FileManager.default
        try? disk.createDirectory(at: other, withIntermediateDirectories: true)
        try? good.write(to: other.appendingPathComponent("mine.part"))
        try? disk.moveItem(at: MovingFront.folder, to: real)
        try? disk.createSymbolicLink(at: MovingFront.folder, withDestinationURL: other)
        MovingFront.tidy(keeping: [])
        check(disk.fileExists(atPath: other.appendingPathComponent("mine.part").path), "moving: never cleans another folder through a link")
        try? disk.removeItem(at: MovingFront.folder)
        try? disk.moveItem(at: real, to: MovingFront.folder)

        // Gone with the video.
        click(card(.video(item.id)), x: 0.88, y: 0.82, "bin on the picture")
        wait(1.5) { self.window.attachedSheet != nil }
        window.attachedSheet?.contentView?.all(NSButton.self).first { $0.title == L("Remove") }?.performClick(nil)
        wait(3) { files() == 0 }
        check(files() == 0, "moving: gone with the video (\(files()))")
    }

    /// A figure that stays in its place in a video, and one that walks. `FIGURE=<picture with see-through around it>`: another than the drawn one.
    private func testVideoFigure() {
        var shown: VideoWallpaperView? { preview?.content as? VideoWallpaperView }
        tab(0)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("videofigure\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func film(_ name: String, walks: Bool) -> URL? { figureFilm(name, walks: walks, in: folder) }
        guard let still = film("Stands", walks: false), let walking = film("Walks", walks: true) else { return check(false, "test videos are made") }
        func ask(_ url: URL) -> (front: PhotoLayers.Front?, seconds: Double) {
            var front: PhotoLayers.Front?
            let start = Date()
            VideoSky.front(of: url, from: 0, to: 0) { front = $0 }
            wait(90) { front != nil }
            return (front, Date().timeIntervalSince(start))
        }
        check(ask(walking).front == .nothing, "video: someone who walks is not in front")
        let first = ask(still)
        guard #available(macOS 14, *) else { return check(first.front == .nothing, "video: no figures on macOS 13") }
        check(first.front == .figure, "video: a figure that stays in its place is found (\(String(format: "%.1f", first.seconds)) s)")
        guard first.front == .figure else { return }
        var mask: CGImage?, isReady = false, start = Date()
        VideoSky.find(still, from: 0, to: 0) { mask = $0; isReady = true }
        wait(20) { isReady }
        check(Date().timeIntervalSince(start) < 1 && mask.map { abs(Double($0.width) / Double($0.height) - 960.0 / 540) < 0.01 } == true, "video: kept, in the shape of the video (\(mask?.width ?? 0) x \(mask?.height ?? 0))")
        host.importVideos([still])
        wait(8) { self.host.pickedVideo?.title == "Stands" }
        flip("clock")
        var stand: NSButton? { control("clockStand", NSButton.self) }
        wait(30) { stand?.isHidden == false }
        check(texts().contains(L("Behind the figure")) && stand?.title == L("Put in front"), "video: next to the clock it says where it stands")
        press("clockStand")
        check(!host.clock.isBehind && stand?.title == L("Put behind") && stand?.isHidden == false && texts().contains(L("In front")), "video: one click puts the clock in front")
        press("clockStand")
        check(host.clock.isBehind && stand?.title == L("Put in front"), "video: and one click back")
        press("clockOptions")
        clockPage(.more)
        wait(30) { self.texts().contains(L("Behind the figure")) }
        check(texts().contains(L("Behind the figure")) && control("clockBehind", NSSwitch.self)?.isEnabled == true, "video: the window says so")
        wait(10) { shown?.clockIsBehind == true }
        check(shown?.clockIsBehind == true, "video: the clock stands behind the figure")
        flip("clockBehind")
        check(shown?.clockIsBehind == false, "video: and in front when chosen")
        flip("clockBehind")
        press("frontEdit")
        wait(30) { FrontEditor.shown?.isReady == true && FrontEditor.shown?.toolsReadyForTest == true }
        guard let editor = FrontEditor.shown else { return check(false, "video: the editor opens") }
        let body = CGPoint(x: 0.5, y: 0.45), beside = CGPoint(x: 0.12, y: 0.5)
        check(editor.isAutomaticForTest && editor.coverageForTest(at: body) > 0.9 && editor.coverageForTest(at: beside) < 0.1, "video: the editor starts with the figure")
        editor.clickForTest(.object, at: body, erasing: true)
        wait(60) { editor.busyForTest == 0 }
        check(editor.coverageForTest(at: body) < 0.2, "object tool: takes the figure away (\(editor.coverageForTest(at: body)))")
        start = Date()
        editor.clickForTest(.object, at: body)
        wait(60) { editor.busyForTest == 0 }
        check(editor.coverageForTest(at: body) > 0.9 && editor.coverageForTest(at: beside) < 0.1, "object tool: and brings it back (\(String(format: "%.1f", Date().timeIntervalSince(start))) s)")
        editor.finishForTest(saving: false)
        wait(0.3)
        check(FrontEditor.shown == nil && !FrontEdits.has(still), "video: cancel keeps nothing")
        host.cancel()
    }

    /// `VIDEOFIGURES=<video>,<video>… VIDEOOUT=<folder>`: what stands in front in videos, and what the object tool makes of a
    /// click at `VIDEOCLICK=<x>,<y>`, as pictures, and how long it takes.
    /// How long a real video takes, and pictures of the result: `MOVINGVIDEO`, `MOVINGTO` (seconds), `VIDEOOUT`.
    private func movingBench() {
        let given = ProcessInfo.processInfo.environment
        guard #available(macOS 14, *), let path = given["MOVINGVIDEO"], let out = given["VIDEOOUT"] else { return }
        let url = URL(fileURLWithPath: path), from = Double(given["MOVINGFROM"] ?? "") ?? 0, to = Double(given["MOVINGTO"] ?? "") ?? 0
        var still: CGImage?, isFound = false
        VideoSky.front(of: url, from: 0, to: 0) { front in
            guard front == .figure else { isFound = true; return }
            VideoSky.find(url, from: 0, to: 0) { still = $0; isFound = true }
        }
        wait(60) { isFound }
        let start = Date()
        let result = MovingFrontMaker().make(url, from: from, to: to, still: still) { _ in }
        let time = Date().timeIntervalSince(start)
        guard result == .done, let front = MovingFront(url, from: from, to: to) else { return check(false, "movingBench: \(result)") }
        let size = (MovingFront.file(for: url).flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int } ?? 0) / 1024
        var bytes = [UInt8](repeating: 0, count: front.table.width * front.table.height)
        let reading = Date()
        var before = bytes, jumps = 0, worst = 0
        for i in front.table.times.indices {
            _ = front.read(i, into: &bytes)
            if i > 0 { var n = 0; for k in 0..<bytes.count where abs(Int(bytes[k]) - Int(before[k])) > 127 { n += 1 }; jumps += n; worst = max(worst, n) }
            before = bytes
        }
        check(true, "movingBench: \(front.table.times.count) pictures in \(String(format: "%.1f", time)) s, \(size) KB, reading \(String(format: "%.2f", Date().timeIntervalSince(reading) * 1000 / Double(front.table.times.count))) ms each, still \(still != nil), changes per picture \(jumps / front.table.times.count), most \(worst)")
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        (generator.appliesPreferredTrackTransform, generator.requestedTimeToleranceBefore, generator.requestedTimeToleranceAfter) = (true, .zero, .zero)
        for (n, i) in stride(from: 0, to: front.table.times.count, by: max(front.table.times.count / 8, 1)).enumerated() {
            guard front.read(i, into: &bytes), let photo = try? generator.copyCGImage(at: CMTime(seconds: front.table.times[i] + 0.001, preferredTimescale: 60000), actualTime: nil),
                  let mask = FrontTools.image(bytes.map { 255 - $0 }, width: front.table.width, height: front.table.height), let cut = Cutout.apply(mask, to: photo) else { continue }
            let area = CGRect(x: 0, y: 0, width: cut.width, height: cut.height)
            let shown = ClockDrawing.picture(area.size, 1) { context in context.setFillColor(CGColor(red: 1, green: 0, blue: 0.6, alpha: 1)); context.fill(area); context.draw(cut, in: area) }
            if let shown { try? NSBitmapImageRep(cgImage: shown).representation(using: .jpeg, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/f\(n).jpg")) }
        }
        // What it costs while it plays, with and without.
        guard let screen = NSScreen.main else { return }
        func spent() -> Double { var use = rusage(); getrusage(RUSAGE_SELF, &use); return Double(use.ru_utime.tv_sec + use.ru_stime.tv_sec) + Double(use.ru_utime.tv_usec + use.ru_stime.tv_usec) / 1e6 }
        var style = ClockStyle()
        (style.isOn, style.isBehind, style.size, style.y) = (true, true, 0.4, 0.6)
        for follows in [false, true, false, true] {
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            let view = VideoWallpaperView(fileURL: url, trimStart: from, trimEnd: to, muted: true, volume: 0, speed: 1, followsFigure: follows, frame: screen.frame)
            (window.isReleasedWhenClosed, window.contentView, window.level) = (false, view, NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1))
            window.ignoresMouseEvents = true
            window.orderFront(nil)
            view.show(clock: style)
            view.setPaused(false)
            wait(3)
            try? "\(window.windowNumber)".write(toFile: "\(out)/window-\(follows)", atomically: true, encoding: .utf8)
            let before = spent(), begin = Date()
            var seen: Set<Int> = []
            while Date().timeIntervalSince(begin) < 7 { wait(0.02); view.movingForTest.map { _ = seen.insert($0.shown) } }
            check(true, "movingBench: follows \(follows): \(String(format: "%.1f", (spent() - before) / Date().timeIntervalSince(begin) * 100)) % CPU, \(seen.count) pictures, behind \(view.clockIsBehind)")
            try? FileManager.default.removeItem(atPath: "\(out)/window-\(follows)")
            view.setPaused(true)
            window.close()
        }
    }

    private func videoFigures() {
        let given = ProcessInfo.processInfo.environment
        guard let paths = given["VIDEOFIGURES"], let out = given["VIDEOOUT"] else { return }
        let click = (given["VIDEOCLICK"] ?? "0.5,0.5").split(separator: ",").compactMap { Double($0) }
        for path in paths.split(separator: ",").map(String.init) {
            let url = URL(fileURLWithPath: path), name = url.deletingPathExtension().lastPathComponent, isPhoto = ["jpg", "png"].contains(url.pathExtension)
            let moments = isPhoto ? [TemplateImages.picture(url, pixels: 1600)].compactMap { $0 } : SkyFinder.frames(url, from: 0, to: 0, width: 1920, only: [4, 0, 8, 2, 6])
            guard moments.count == (isPhoto ? 1 : 5) else { check(false, "\(name): \(moments.count) moments"); continue }
            func save(_ mask: CGImage?, _ what: String, on moment: CGImage) {
                guard let mask, let front = Cutout.apply(mask, to: moment) else { return }
                let area = CGRect(x: 0, y: 0, width: front.width, height: front.height)
                let shown = ClockDrawing.picture(area.size, 1) { context in
                    context.setFillColor(CGColor(red: 1, green: 0, blue: 0.6, alpha: 1)); context.fill(area); context.draw(front, in: area)
                }
                if let shown { try? NSBitmapImageRep(cgImage: shown).representation(using: .jpeg, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name)-\(what).jpg")) }
            }
            var start = Date()
            let sky = isPhoto ? nil : SkyFinder.mask(video: url, from: 0, to: 0)
            var line = String(format: "%@: sky %@ (%.1f s)", name, sky == nil ? "no" : "yes", Date().timeIntervalSince(start))
            if let sky { try? NSBitmapImageRep(cgImage: sky).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name)-sky.png")) }
            start = Date()
            if case .found(let mask, _) = PhotoLayers.figure(inMoments: moments) { line += ", figure yes"
                try? NSBitmapImageRep(cgImage: mask).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name)-mask.png"))
                save(FrontEditor.inverted(mask), "figure", on: moments[1]) } else { line += ", figure no" }
            line += String(format: " (%.1f s)", Date().timeIntervalSince(start))
            if #available(macOS 14, *), given["VIDEORAW"] != nil, let finder = Cutout.Finder() {
                // What each finder says by itself, also from closer by.
                func keep(_ image: CGImage?, _ what: String) { if let image { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name)-\(what).png")) } }
                let photo = moments[0], high = photo.height, wide = photo.width
                keep(photo, "photo")
                for (part, area) in [("whole", CGRect(x: 0, y: 0, width: wide, height: high)), ("left", CGRect(x: 0, y: 0, width: high, height: high)), ("mid", CGRect(x: (wide - high) / 2, y: 0, width: high, height: high)), ("right", CGRect(x: wide - high, y: 0, width: high, height: high))] {
                    guard let crop = photo.cropping(to: area) else { continue }
                    keep(finder.look(at: crop).flatMap { white($0) }, "model-\(part)")
                    keep(PhotoLayers.cutOut(crop).flatMap { Cutout.gray($0) }.flatMap { white($0) }, "vision-\(part)")
                }
                func white(_ values: [UInt8]) -> CGImage? {
                    var copy = values
                    return copy.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 1024, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage() }
                }
            }
            if click.count == 2, #available(macOS 14, *) {
                let point = CGPoint(x: click[0], y: click[1]), objects = FrontTools.Objects(moments[0])
                save(objects?.object(at: point), "object-old", on: moments[0])
                start = Date()
                let model = Cutout.HairBrush(moments[0])
                save(FrontTools.object(at: point, in: objects, model, isVideo: !isPhoto), "object", on: moments[0])
                if let seen = model.seen(), let found = objects?.object(at: point).flatMap({ Cutout.gray($0) }) { line += String(format: ", doubt %.3f", Cutout.doubt(seen, in: found)) }
                line += String(format: ", object %.1f s", Date().timeIntervalSince(start))
            }
            check(true, line)
        }
    }

    /// The same place of the mouse, with "Calmer 3D effect" and back: right away, without making the wallpaper again.
    private func checkCalm3D(_ normal: CGFloat, _ shift: () -> CGFloat) {
        let screen = window.screen!.frame, shown = desktop
        func lean(calm: Bool) -> CGFloat {
            VideoStore.shared.update { $0.calm3D = calm }
            MouseFollower.shared.tell(NSPoint(x: screen.maxX - 5, y: screen.midY))
            return shift()
        }
        guard !PauseController.isMotionReduced else { return check(lean(calm: false) == normal && lean(calm: true) == normal, "calm 3D: always with Reduce motion") }
        let calm = lean(calm: true)
        check(abs(normal) > 5 && abs(calm - normal * 0.4) < 0.5, "calm 3D: less far (\(calm) instead of \(normal))")
        check(abs(lean(calm: false) - normal) < 0.5 && desktop === shown, "calm 3D: and normal again, same wallpaper")
    }

    private func testDepth() {
        check(Cutout.Finder.hasRoom(nil) && Cutout.Finder.hasRoom(5_000_000_000) && !Cutout.Finder.hasRoom(0) && !Cutout.Finder.hasRoom(300_000_000), "depth: no hair model on a full disk, it would take 5 GB of memory")
        tab(0)
        testCutout()
        testSky()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("depth\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // A drawn figure, and a photo without one.
        let figure = folder.appendingPathComponent("Figure.jpg"), plain = folder.appendingPathComponent("Plain.jpg")
        let drawing = NSImage(size: NSSize(width: 1600, height: 1000), flipped: false) { area in
            NSGradient(colors: [NSColor(hex: "#F7D9A0")!, NSColor(hex: "#6FA8DC")!])!.draw(in: area, angle: 90)
            NSColor(hex: "#7A4B2A")!.setFill()
            for leg in [640, 700, 880, 940] { NSBezierPath(rect: NSRect(x: leg, y: 100, width: 34, height: 230)).fill() }
            NSBezierPath(roundedRect: NSRect(x: 620, y: 300, width: 380, height: 190), xRadius: 90, yRadius: 90).fill()
            NSBezierPath(ovalIn: NSRect(x: 930, y: 430, width: 180, height: 170)).fill()
            NSColor(hex: "#4B2A14")!.setFill()
            NSBezierPath(ovalIn: NSRect(x: 935, y: 520, width: 60, height: 110)).fill()
            NSBezierPath(ovalIn: NSRect(x: 1080, y: 495, width: 36, height: 30)).fill()
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: 1030, y: 530, width: 18, height: 18)).fill()
            return true
        }
        let real = ProcessInfo.processInfo.environment["FIGURE"].map(URL.init(fileURLWithPath:))
        if let real { try? FileManager.default.copyItem(at: real, to: figure) } else {
            try? NSBitmapImageRep(data: drawing.tiffRepresentation!)?.representation(using: .jpeg, properties: [:])?.write(to: figure)
        }
        try? FileManager.default.copyItem(at: TemplateImages.url(forName: "photo-forest")!, to: plain)
        host.importVideos([plain])
        wait(5) { self.host.pickedVideo?.title == "Plain" }
        // The model works on the processor: on a busy Mac that saves energy a photo takes much longer.
        wait(60) { !self.texts().contains(L("Looking what is in front…")) }
        check(texts().contains(L("Nothing clear to stand behind")) && control("clockBehind", NSSwitch.self)?.isEnabled == false, "forest: says there is nothing in front")
        check(control("clockMoves", NSSwitch.self) == nil, "a photo has its own 3D switch")
        press("depthHelp")
        wait(0.5)
        check(DepthHelp.shown?.isShown == true, "examples")
        DepthHelp.shown?.close()
        wait(0.5)
        // A landscape: one moment of a video, as a photo.
        let hills = folder.appendingPathComponent("Hills.jpg"), moment = AVAssetImageGenerator(asset: AVURLAsset(url: TemplateImages.videoURL(forName: "sunrise-lake")!))
        if let image = try? moment.copyCGImage(at: CMTime(seconds: 3, preferredTimescale: 600), actualTime: nil) {
            try? NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [:])?.write(to: hills)
        }
        host.importVideos([hills])
        wait(5) { self.host.pickedVideo?.title == "Hills" }
        wait(60) { self.control("clockBehind", NSSwitch.self)?.isEnabled == true }
        wait(60) { (self.preview?.content as? WallpaperView)?.clockIsBehind == true }
        check((preview?.content as? WallpaperView)?.clockIsBehind == true, "photo of a landscape: clock behind it")
        check((preview?.content as? WallpaperView)?.dateIsBehind == false, "photo: the date in front at first")
        func datePage() { clockPage(.date); wait(60) { !self.texts().contains(L("Looking what is in front…")) } }
        func morePage() { clockPage(.more); wait(60) { self.control("clockBehind", NSSwitch.self)?.isEnabled == true } }
        datePage()
        flip("clockDateBehind")
        check((preview?.content as? WallpaperView)?.dateIsBehind == true, "photo: the date behind it too")
        morePage()
        flip("clockBehind")
        datePage()
        check((preview?.content as? WallpaperView)?.dateIsBehind == false && control("clockDateBehind", NSSwitch.self)?.isEnabled == false, "photo: clock in front, date too")
        morePage()
        flip("clockBehind")
        datePage()
        flip("clockDateBehind")
        check((preview?.content as? WallpaperView)?.dateIsBehind == false, "photo: the date in front again")
        morePage()
        guard #available(macOS 14, *) else { return check(true, "figures need macOS 14") }
        host.importVideos([figure])
        wait(5) { self.host.pickedVideo?.title == "Figure" }
        wait(60) { self.control("clockBehind", NSSwitch.self)?.isEnabled == true }
        check(control("clockBehind", NSSwitch.self)?.state == .on, "figure found")
        var view: WallpaperView? { desktop as? WallpaperView }
        press("save")
        wait(60) { view?.clockIsBehind == true }
        check(view?.clockIsBehind == true && (preview?.content as? WallpaperView)?.clockIsBehind == true, "clock behind the figure")
        flip("clockBehind")
        check((preview?.content as? WallpaperView)?.clockIsBehind == false, "and in front again")
        press("clockBack")
        flip("depth")
        press("save")
        wait(60) { view?.layers != nil }
        check(host.pickedVideo?.depth == true && view?.template.depth == true && view?.clockIsBehind == false, "3D saved")
        let screen = window.screen!.frame
        MouseFollower.shared.tell(NSPoint(x: screen.maxX - 5, y: screen.midY))
        let right = view?.depthForTest ?? 0
        MouseFollower.shared.tell(NSPoint(x: screen.minX + 5, y: screen.midY))
        let left = view?.depthForTest ?? 0
        if let folder = ProcessInfo.processInfo.environment["DEPTHOUT"], let layers = view?.layers {
            for (image, name) in [(layers.back, "back"), (layers.front, "front")] as [(CGImage?, String)] {
                guard let image else { continue }
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
            }
        }
        check(right < -5 && left > 5, "moves with the mouse: \(right), \(left)")
        checkCalm3D(right) { view?.depthForTest ?? 0 }
        for name in ["Plain", "Hills", "Figure"] { if let item = saved.playlist.first(where: { $0.title == name }) { host.remove(item) } }
        wait()
    }

    private func texts() -> [String] { window.contentView?.all(NSTextField.self).filter { !$0.isHiddenOrHasHiddenAncestor }.map(\.stringValue) ?? [] }

    /// `HAIRPHOTO=<photo> HAIROUT=<folder> HAIRAT=x,y,x,y…`: a sweep on a real photo with a hard, too tight painting, before and after as pictures.
    private func hairPhoto() {
        let given = ProcessInfo.processInfo.environment
        guard let path = given["HAIRPHOTO"], let out = given["HAIROUT"], let spots = given["HAIRAT"]?.split(separator: ",").compactMap({ Double($0) }), let screen = window.screen else { return }
        let url = URL(fileURLWithPath: path)
        FrontEditor.open(url, video: nil, clock: ClockStyle(), screen: screen.frame.size, on: window) {}
        wait(60) { FrontEditor.shown?.isReady == true && FrontEditor.shown?.toolsReadyForTest == true }
        guard let editor = FrontEditor.shown, let photo = TemplateImages.picture(url, pixels: 1600) else { return check(false, "hair photo opens") }
        let points = stride(from: 0, to: spots.count - 1, by: 2).map { CGPoint(x: spots[$0], y: spots[$0 + 1]) }
        func keep(_ name: String) {
            guard let mask = editor.resultForTest(), let front = Cutout.apply(mask, to: photo) else { return }
            let area = CGRect(x: 0, y: 0, width: front.width, height: front.height)
            let image = ClockDrawing.picture(area.size, 1) { $0.setFillColor(CGColor(red: 0.1, green: 0.2, blue: 0.9, alpha: 1)); $0.fill(area); $0.draw(front, in: area) }
            try? image.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }?.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
        }
        for (a, b) in zip(points, points.dropFirst()) { editor.paintForTest(from: a, to: b, erasing: true) }
        keep("before")
        let started = Date()
        editor.sweepForTest(points)
        if let seconds = given["HAIRLOOK"].flatMap(Double.init) { wait(seconds) }
        wait(60) { editor.sweepsForTest == 0 }
        lines.append(String(format: "hair: %.1f s, %@", Date().timeIntervalSince(started), editor.noteForTest ?? "found"))
        keep("after")
        editor.finishForTest(saving: false)
    }

    private func testAppRules() {
        tab(2)
        more(true) // the search can leave it open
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

    /// The update button under About, with an answer made here instead of the one of GitHub.
    private func testUpdateButton() {
        URLProtocol.registerClass(UpdateAnswer.self)
        defer { URLProtocol.unregisterClass(UpdateAnswer.self) }
        var text: String { control("updateState", NSTextField.self)?.stringValue ?? "" }
        func ask(_ version: String?, _ wanted: String) {
            UpdateAnswer.version = version
            UpdateAnswer.asked = 0
            press("update")
            check(control("update", NSButton.self)?.isEnabled == false && text == L("Looking for a new version…"), "update button: says it is looking (\(text))")
            // Pressed again, also from elsewhere, while it looks: still one question.
            for _ in 0..<5 { Updater.check { _ in } }
            wait(5) { Updater.state != .checking }
            check(text == wanted && UpdateAnswer.asked == 1, "update button: \(wanted) (\(text), asked \(UpdateAnswer.asked)x)")
        }
        guard Updater.state == .unknown else { return check(false, "update button: starts without an answer (\(Updater.state))") }
        ask(nil, L("Could not check for updates"))
        ask(AppInfo.version, L("You have the latest version"))
        ask("99.0", L("Velieko %@ is available", "99.0"))
        check(control("update", NSButton.self)?.title == (Updater.canInstall ? L("Update now") : L("Go to download")), "update button: offers the new version")
        let row = window.contentView?.all(UpdateRow.self).first, label = control("updateState", NSTextField.self)
        check((row?.frame.width ?? 0) > 400 && label.map { $0.frame.width >= $0.intrinsicContentSize.width - 1 } == true, "update button: the page is wide and the text has room (\(row?.frame.width ?? 0))")
        // A later question that fails does not take the offer away.
        UpdateAnswer.version = nil
        var answered = false
        Updater.check(quietly: true) { _ in answered = true }
        wait(5) { answered }
        check(answered && text == L("Velieko %@ is available", "99.0"), "update button: the offer stays after a failed look")
        if case let .newer(release) = Updater.state {
            Updater.installing(release, true)
            check(control("update", NSButton.self)?.isEnabled == false && text == L("Downloading the new version…"), "update button: busy while installing")
            Updater.installing(release, false)
            check(control("update", NSButton.self)?.isEnabled == true, "update button: back after a failed install")
        }
    }

    private func testSettings() {
        // The family's coffee link: always under About, and in the footer only while nothing waits to be saved.
        // Never clicked here: it opens a web page.
        tab(0)
        let coffeeShown = control("coffeeNote", NSView.self) != nil
        click(card(.template(saved.templateID == "dunes" ? "calm-sea" : "dunes")), "template")
        check(host.hasChanges && control("coffeeNote", NSView.self) == nil, "coffee link steps aside while something is not saved")
        press("cancel")
        check(!host.hasChanges && (control("coffeeNote", NSView.self) != nil) == coffeeShown, "coffee link back after cancel (\(coffeeShown))")
        tab(2)
        check(control("coffeeButton", NSView.self) != nil, "coffee button under About")
        testUpdateButton()
        more(true)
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
        for (id, path) in [("mute", \WallpaperSettings.muted), ("updates", \.checkForUpdates), ("calm3D", \.calm3D)] {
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

    private func testLook() {
        tab(1)
        var look: UILook { VideoStore.shared.settings.uiLook }
        func written() -> UILook? {
            (try? Data(contentsOf: VideoStore.fileURL)).flatMap { try? JSONDecoder().decode(WallpaperSettings.self, from: $0) }?.uiLook
        }
        press("accent#FF5CA8")
        check(look.accent == "#FF5CA8" && Look.accent.hex == "#FF5CA8", "own button colour")
        press("accentWallpaper")
        let before = Look.accent
        wait(3) { Look.accent != before }
        check(look.accent == UILook.wallpaper && Look.accent.hex != "#FF5CA8", "button colour of the wallpaper: \(Look.accent.hex)")
        // A wallpaper without a picture (its file is broken): asked again later, and never the colours of another one.
        let broken = VideoItem(path: "/nowhere/broken \(getpid()).mp4", name: "broken")
        var failures = 0
        for _ in 0..<2 { VideoThumbnails.load(broken, failed: { failures += 1 }) { _ in failures = -9 } }
        wait(5) { failures == 2 }
        check(failures == 2, "no picture: everyone who asked hears it (\(failures))")
        VideoStore.shared.update { $0.playlist.append(broken) }
        host.reloadFromStore()
        let chosen = host.picked
        host.choose(broken.id.uuidString)
        wait(5) { !host.waitsForMoodForTest && host.moodForTest == nil }
        check(!host.waitsForMoodForTest && host.moodForTest == nil, "broken wallpaper: the window does not keep the colours of the one before")
        host.choose(chosen)
        wait(5) { host.moodForTest == chosen }
        check(host.moodForTest == chosen, "and the next wallpaper gives its colours again")
        VideoStore.shared.update { $0.playlist.removeAll { $0.id == broken.id } }
        host.reloadFromStore()
        for (x, kind) in [(0.5, UILook.Background.colour), (0.84, .wallpaper), (0.16, .theme), (0.5, .colour)] {
            click(control("background", NSSegmentedControl.self), x: x, "background")
            check(look.background == kind, "background \(kind.rawValue)")
            check((control("colour#FFD43B", NSButton.self) != nil) == (kind == .colour), "colours only for a colour")
        }
        press("colour#FFD43B")
        check(look.colour == "#FFD43B", "background colour")
        press("accentOwn")
        NSColorPanel.shared.color = NSColor(hex: "#123456")!
        NSApp.sendAction(NSSelectorFromString("colourPicked:"), to: host, from: NSColorPanel.shared)
        check(look.accent == "#123456" && control("accentOwn", SwatchButton.self)?.value == "#123456", "colour of your own: \(look.accent)")
        check(Look.accent.brightnessForEye >= 0.15 || window.effectiveAppearance.name != .darkAqua, "a dark colour stays visible")
        NSColorPanel.shared.orderOut(nil)
        moreLook(true)
        slide("corners", 0.98)
        check(look.corners > 20 && window.contentView?.all(NSBox.self).first { $0.identifier == Form.sectionID }?.cornerRadius == CGFloat(look.corners), "corners")
        slide("panels", 0.05)
        check(look.panels < 0.15, "panels")
        slide("pictures", 0.95)
        check(look.pictures > 220, "size of the pictures")
        flip("names")
        check(!look.showsNames, "names hidden")
        for (index, effect) in UILook.Effect.allCases.enumerated() {
            pick("lookEffect", index)
            check(look.effect == effect, "effect \(effect.rawValue)")
        }
        for (index, kind) in UILook.Letters.allCases.enumerated().reversed() {
            pick("letters", index)
            wait(0.3)
            check(look.letters == kind && host.tab == .look, "letters \(kind.rawValue)")
        }
        wait(0.6)
        check(written() == look, "look is written")
        tab(0)
        let first = card(.video(saved.playlist[0].id))
        check((first?.frame.width ?? 0) >= 220 && first?.isHiddenOrHasHiddenAncestor == false, "large pictures")
        press("lockScreen")
        press("screen0")
        tab(1)
        let mine = look
        for index in 0..<12 {
            press("surprise")
            wait(0.2)
            check(window.isVisible && host.tab == .look && look != mine, "surprise \(index)")
        }
        press("undoLook")
        wait(0.3)
        check(look == mine && control("undoLook", NSButton.self) == nil, "back to my own look")
        click(window.contentView?.all(UIThemeCardView.self).first { $0.theme == .aurora }, "aurora")
        check(look.accent == UILook.theme && look.background == .theme && look.corners == mine.corners, "a theme shows its own colours")
        press("resetLook")
        wait(0.5)
        check(look == UILook() && VideoStore.shared.settings.uiTheme == .standard && written() == UILook(), "reset")
        let strange = ##"{"uiTheme":"aurora","uiLook":{"accent":"blauw","corners":9000,"panels":-4,"letters":"x","effect":7,"background":"wallpaper","colour":"#12"}}"##
        let read = try? JSONDecoder().decode(WallpaperSettings.self, from: Data(strange.utf8))
        check(read?.uiLook.accent == UILook.theme && read?.uiLook.corners == 24 && read?.uiLook.panels == 0 && read?.uiLook.background == .wallpaper
              && read?.uiLook.colour == UILook().colour && read?.uiTheme == .aurora, "strange values in a look")
        tab(0)
    }

    /// The window as someone sees it who just installed the app.
    private func testEmpty() {
        VideoStore.shared.update { $0 = WallpaperSettings() }
        host.reloadFromStore()
        for tab in SettingsWindowController.Tab.allCases {
            host.languageChanged() // makes everything again
            self.tab(tab.rawValue)
            check(host.tab == tab, "no videos: tab \(tab)")
        }
        tab(0)
        // Where to get a video: the sites open only when clicked, and never for real in a test.
        var opened: [URL] = []
        let reallyOpen = VideoHelp.open
        VideoHelp.open = { opened.append($0) }
        press("videoHelp")
        wait(0.5)
        let help = VideoHelp.shown?.contentViewController?.view
        check(VideoHelp.shown?.isShown == true && opened.isEmpty, "video help: opens, and no site by itself")
        for index in VideoHelp.sites.indices { help?.all(NSButton.self).first { $0.identifier?.rawValue == "videoSite\(index)" }?.performClick(nil) }
        check(opened == VideoHelp.sites.map(\.page) && opened.allSatisfy { $0.scheme == "https" }, "video help: every site opens its own page: \(opened)")
        check(help.map { view in view.all(NSTextField.self).allSatisfy { view.bounds.insetBy(dx: -1, dy: -1).contains($0.convert($0.bounds, to: view)) } } == true, "video help: every text fits")
        VideoHelp.shown?.close()
        VideoHelp.open = reallyOpen
        wait(0.5)
        check(card(.add) != nil && card(.template("aurora")) != nil && control("rotation", NSSwitch.self) == nil, "no videos: templates and the add card")
        for template in ["aurora", "space"] {
            click(card(.template(template)), template)
            press("save")
            check(saved.templateID == template, "no videos: \(template) saved")
        }
    }

    private func testLanguage() {
        tab(0)
        let other = host.draft.templateID == "foto-forest" && host.draft.mode == .animated ? "space" : "foto-forest"
        click(card(.template(other)), other)
        tab(2)
        for (index, title) in [(1, "Instellingen"), (0, "Settings"), (2, AppLanguage.system.code == "nl" ? "Instellingen" : "Settings"), (0, "Settings")] {
            pick("language", index)
            wait(1) { self.control("tab2", NSButton.self)?.title == title }
            check(control("tab2", NSButton.self)?.title == title, "language \(index): \(title)")
            check(WallpaperTab.times(0.75) == (title == "Settings" ? "0.75×" : "0,75×"), "language \(index): numbers as in that language")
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
        wait(5) { self.host.pickedVideo?.title.hasPrefix("Self test") == true }
        guard let added = host.pickedVideo, added.title.hasPrefix("Self test") else { return check(false, "added video in preview") }
        check(saved.playlist.count == before.playlist.count + 1 && saved.selectedVideo?.id == before.selectedVideo?.id && saved.mode == before.mode, "added, desktop unchanged")
        check(added.volume == 0 && host.hasChanges && card(.video(added.id))?.isSelected == true, "new video is silent and selected")
        check(FileManager.default.fileExists(atPath: added.path), "copied to the library")
        press("save")
        check(saved.selectedVideo?.id == added.id && saved.mode == .video, "added video saved")
        check(card(.template("space"))?.menu(for: NSEvent())?.items.contains { $0.title == L("Remove…") } != true, "templates cannot be removed")
        testRename(added)
        click(card(.video(added.id)), x: 0.88, y: 0.82, "bin on the picture")
        wait(1.5) { self.window.attachedSheet != nil }
        let confirm = window.attachedSheet?.contentView?.all(NSButton.self).first { $0.title == L("Remove") }
        check(confirm != nil, "asks before removing")
        confirm?.performClick(nil)
        wait(2) { self.saved.playlist.count == before.playlist.count }
        check(saved.playlist.map(\.id) == before.playlist.map(\.id) && !FileManager.default.fileExists(atPath: added.path) && !host.hasChanges, "removed again")
    }

    /// A picture with a colour in each corner (red top left, green top right, blue bottom left, yellow bottom right).
    private func corners(_ width: Int, _ height: Int) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let w = CGFloat(width) / 2, h = CGFloat(height) / 2
        for (colour, x, y) in [(NSColor.red, 0, h), (.green, w, h), (.blue, 0, 0), (.yellow, w, 0)] as [(NSColor, CGFloat, CGFloat)] {
            context.setFillColor(colour.usingColorSpace(.sRGB)!.cgColor)
            context.fill(CGRect(x: x, y: y, width: w, height: h))
        }
        return context.makeImage()!
    }

    /// The colours at the four corners of a picture, a little inside: "RGBY" is the picture above as it is.
    private func seen(_ image: CGImage?) -> String {
        guard let image else { return "-" }
        let map = NSBitmapImageRep(cgImage: image)
        return [(0.08, 0.08), (0.92, 0.08), (0.08, 0.92), (0.92, 0.92)].map { x, y in
            guard let c = map.colorAt(x: Int(Double(map.pixelsWide) * x), y: Int(Double(map.pixelsHigh) * y))?.usingColorSpace(.sRGB) else { return "-" }
            return c.redComponent > 0.6 ? (c.greenComponent > 0.6 ? "Y" : "R") : c.greenComponent > 0.6 ? "G" : c.blueComponent > 0.6 ? "B" : "?"
        }.joined()
    }

    private func frame(of movie: URL, at seconds: Double = 0.5) -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        generator.appliesPreferredTrackTransform = true
        return try? generator.copyCGImage(at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil)
    }

    /// Zoomed in and moved: in the preview, on the desktop, and in what is made for the lock screen and screen saver.
    private func testFit() {
        tab(0)
        let before = saved, files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("fit \(getpid())", isDirectory: true)
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { VideoStore.shared.update { $0 = before }; host.reloadFromStore(); host.scheduleRefresh(); wait(0.5); try? files.removeItem(at: folder) }

        // The sums.
        let wide = WallpaperFit(zoom: 1, x: 0, y: 0.5).seen(of: 2, on: 1), tall = WallpaperFit(zoom: 2, x: 1, y: 1).seen(of: 0.5, on: 1)
        check(wide == CGRect(x: 0, y: 0, width: 0.5, height: 1) && tall == CGRect(x: 0.5, y: 0.75, width: 0.5, height: 0.25), "fit: the part in view")
        let screen = CGRect(x: 0, y: 0, width: 160, height: 100)
        var covers = true
        for zoom in [1, 1.3, 3.0] { for x in [0, 0.4, 1.0] { for y in [0, 0.7, 1.0] { for shape in [0.4, 1.6, 1.78, 4.0] as [CGFloat] {
            let frame = WallpaperFit(zoom: zoom, x: x, y: y).frame(of: shape, in: screen)
            covers = covers && frame.insetBy(dx: -0.01, dy: -0.01).contains(screen) && abs(frame.width / frame.height - shape) < 0.001
        } } } }
        check(covers, "fit: always fills the screen, never stretched")
        check(WallpaperFit(zoom: .nan, x: 9, y: -.infinity) == WallpaperFit(zoom: 1, x: 1, y: 0.5), "fit: strange numbers")
        let odd = (try? JSONDecoder().decode([String: WallpaperFit].self, from: Data(#"{"a":{"zoom":99,"x":"left"},"b":{}}"#.utf8))) ?? [:]
        check(odd["a"] == WallpaperFit(zoom: 3) && odd["b"]?.isStandard == true, "fit: strange settings")
        check(WallpaperFit().moved(by: CGSize(width: 500, height: 0), picture: 1.6, on: screen.size).isStandard, "fit: nothing to move when it just fits")

        // A photo, drawn: as before without a fit, and the right corner with one.
        let photo = folder.appendingPathComponent("Corners.jpg")
        try? NSBitmapImageRep(cgImage: corners(1600, 1000)).representation(using: .jpeg, properties: [.compressionFactor: 1])?.write(to: photo)
        var item = VideoItem(path: photo.path, name: "Corners.jpg")
        item.zooms = false
        func drawn(_ fit: WallpaperFit, _ size: CGSize = CGSize(width: 480, height: 300)) -> String {
            var template = WallpaperTemplates.photo(item)
            template.fit = fit
            return seen(WallpaperView(frame: CGRect(origin: .zero, size: size), template: template, waitsForPicture: true).snapshotImage(size: size)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        }
        let spots: [(WallpaperFit, String)] = [(.init(), "RGBY"), (.init(zoom: 2, x: 0, y: 1), "RRRR"), (.init(zoom: 2, x: 1, y: 1), "GGGG"), (.init(zoom: 2, x: 0, y: 0), "BBBB"), (.init(zoom: 2, x: 1, y: 0), "YYYY"), (.init(zoom: 2, x: 1, y: 0.5), "GGYY")]
        let photos = spots.map { drawn($0.0) }
        check(photos == spots.map(\.1), "fit: a photo shows the chosen part (\(photos))")
        check(drawn(.init(zoom: 1, x: 0, y: 0.5), CGSize(width: 200, height: 300)) == "RRBB", "fit: a wide photo on an upright screen, moved to its left side")

        // The clock help and the painting window look at the part in view, not at the middle of the whole.
        for (fit, side) in [(WallpaperFit(zoom: 2, x: 0, y: 1), "R"), (WallpaperFit(zoom: 2, x: 1, y: 0), "Y")] {
            var content = saved.mainContent
            content.video = item
            content.fit = fit
            var study: ClockMatch.Study?, isReady = false
            WallpaperTab.study(content, saved, 1.6) { study = $0; isReady = true }
            wait(40) { isReady }
            let colour = study?.scene.colours.first ?? .zero, last = study?.scene.colours.last ?? .zero
            let seen = colour.x > 0.7 && colour.y < 0.4 ? "R" : colour.x > 0.7 && colour.y > 0.7 ? "Y" : "-"
            check(seen == side && abs(colour.x - last.x) + abs(colour.y - last.y) < 0.2, "fit: find match looks at the part in view (\(seen), \(colour))")
            var sent: CGImage?
            MainActor.assumeIsolated { VeliekoLink.picture(of: content) { sent = $0 } }
            wait(20) { sent != nil }
            let bands = Set(sent.map { VeliekoLink.colours(of: $0) }?.map { "\($0.r / 64)\($0.g / 64)\($0.b / 64)" } ?? [])
            check(bands == [side == "R" ? "300" : "330"], "fit: Dockiko hears the colours of the part in view (\(bands))")
            FrontEditor.open(photo, video: nil, clock: ClockStyle(), screen: CGSize(width: 1600, height: 1000), fit: fit, on: window) {}
            check(window.attachedSheet?.preventsApplicationTerminationWhenModal == false && NSApp.delegate?.applicationShouldTerminate?(NSApp) == .terminateCancel, "front: painting never holds up shutting down, but does not get lost with ⌘Q")
            wait(60) { FrontEditor.shown?.isReady == true }
            let part = FrontEditor.shown?.shownForTest ?? .zero, want = fit.seen(of: 1.6, on: 1.6)
            check(abs(part.minX - want.minX) + abs(part.minY - want.minY) + abs(part.width - want.width) < 0.02, "fit: the painting window shows the clock in that part (\(part))")
            FrontEditor.shown?.finishForTest(saving: false)
            wait(0.3)
        }

        // The movies and the still picture of the lock screen: the same part, in the shape of the screen.
        func movie(_ source: SystemVideoSource, _ name: String) -> CGImage? {
            let url = folder.appendingPathComponent(name + ".mov"), exporter = WallpaperMovieExporter()
            var ok: Bool?
            exporter.export(source, quick: true, to: url) { ok = $0 }
            wait(40) { ok != nil }
            return ok == true ? frame(of: url) : nil
        }
        func shape(_ image: CGImage?) -> CGFloat { image.map { CGFloat($0.width) / CGFloat($0.height) } ?? 0 }
        var template = WallpaperTemplates.photo(item)
        let plain = movie(.drawn(template, .now), "plain")
        check(plain?.width == 2560 && plain?.height == 1440 && seen(plain) == "RGBY", "fit: without it the movie stays as it was (\(seen(plain)))")
        template.fit = .init(zoom: 2, x: 1, y: 1)
        let part = movie(.drawn(template, .now), "part")
        check(seen(part) == "GGGG" && abs(shape(part) - WallpaperFit.systemShape) < 0.01, "fit: movie of a photo (\(seen(part)), \(shape(part)))")
        var video = VideoItem(path: folder.appendingPathComponent("plain.mov").path, name: "plain.mov")
        func source(_ video: VideoItem, _ fit: WallpaperFit) -> SystemVideoSource { .video(video, speed: 1, quality: Quality(height: 720, fps: 30), fit: fit) }
        let whole = movie(source(video, .init()), "video whole")
        check(seen(whole) == "RGBY" && whole?.width == 1280 && whole?.height == 720, "fit: a video without it stays as it was (\(seen(whole)))")
        for (fit, colours) in spots.dropFirst() {
            let image = movie(source(video, fit), "video part")
            check(seen(image) == colours && abs(shape(image) - WallpaperFit.systemShape) < 0.02, "fit: movie of a video (\(seen(image)), \(shape(image)))")
        }
        // A video of a phone, stored on its side.
        let turned = folder.appendingPathComponent("turned.mov")
        var made = false
        Task {
            let composition = AVMutableComposition(), asset = AVURLAsset(url: URL(fileURLWithPath: video.path))
            if let track = try? await asset.loadTracks(withMediaType: .video).first, let length = try? await asset.load(.duration),
               let copy = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try? copy.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: track, at: .zero)
                copy.preferredTransform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1440, ty: 0)
                if let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) {
                    export.outputURL = turned
                    export.outputFileType = .mov
                    await export.export()
                }
            }
            DispatchQueue.main.async { made = true }
        }
        wait(20) { made }
        video.path = turned.path
        let upright = seen(frame(of: turned)), corner = seen(movie(source(video, .init(zoom: 2, x: 0, y: 1)), "turned part")), first = String(upright.prefix(1))
        check(upright == "BRYG" && corner == String(repeating: first, count: 4), "fit: a video on its side (\(upright) → \(corner))")
        let still = WallpaperFit(zoom: 2, x: 0, y: 0).cut(corners(1600, 1000), for: 1.6)
        check(seen(still) == "BBBB" && still.width == 800, "fit: still picture for the lock screen (\(seen(still)))")

        // In the window: zoom with the slider, drag, for this place only.
        guard let own = before.playlist.first, let preview, let desk = Place.all.first else { return check(false, "fit: a video") }
        let choice = own.id.uuidString
        host.edit(desk); wait(0.2)
        host.choose(choice); wait(1) { (preview.content as? FittingWallpaper)?.pictureShape != nil }
        press("save"); wait(1)
        slide("fitZoom", 0.5)
        let zoomed = host.draft.fit(choice, at: desk)
        check(zoomed.zoom > 1.7 && zoomed.zoom < 2.3 && host.hasChanges && saved.fits.isEmpty, "fit: zoomed in the draft (\(zoomed.zoom))")
        let window = window.frame.origin, middle = NSPoint(x: preview.bounds.midX, y: preview.bounds.height * 0.75)
        drag(preview, from: middle, to: NSPoint(x: middle.x + 60, y: middle.y - 30))
        let moved = host.draft.fit(choice, at: desk)
        check(moved.x < 0.5 && moved.y > 0.5 && self.window.frame.origin == window, "fit: dragged to the right and down shows more of the left and top (\(moved.x), \(moved.y))")
        drag(preview, from: middle, to: NSPoint(x: middle.x + 5000, y: middle.y))
        check(host.draft.fit(choice, at: desk).x == 0 && (preview.content as? FittingWallpaper)?.fit.x == 0, "fit: never further than its edge")
        press("save")
        wait(3) { (self.desktop as? FittingWallpaper)?.fit.isStandard == false }
        let fit = saved.fit(choice, at: desk)
        check(fit.x == 0 && (desktop as? FittingWallpaper)?.fit == fit && !host.hasChanges, "fit: saved and on the desktop")
        check(saved.lockContent.fit.isStandard && saved.fit(choice, at: .saver).isStandard, "fit: the other places keep their own")
        let again = (try? JSONEncoder().encode(saved)).flatMap { try? JSONDecoder().decode(WallpaperSettings.self, from: $0) }
        check(again?.fits == saved.fits && again?.fits.count == 1, "fit: kept in the settings")
        press("fitReset")
        check(host.draft.fits.isEmpty && host.hasChanges, "fit: back to the middle")
        press("cancel")
        check(host.draft.fit(choice, at: desk) == fit && !host.hasChanges, "fit: Cancel brings it back")
        // Everywhere: the same part, also on the lock screen.
        host.useEverywhere(); wait(0.3)
        check(host.draft.lockContent.fit == fit && host.draft.saverContent.fit == fit, "fit: use everywhere takes it along")
        let key = SystemVideoSource(host.draft.lockContent, settings: host.draft).key
        check(key.contains("|fit=") && !SystemVideoSource(before.lockContent, settings: before).key.contains("|fit="), "fit: another movie for the lock screen")
        press("cancel")
        host.choose(WallpaperSettings.Choice.template("dunes")); wait(0.3)
        check(control("fitZoom", NSSlider.self) == nil, "fit: not for a drawn wallpaper")
        press("cancel")
        var gone = saved
        gone.forget(own)
        check(gone.fits.isEmpty, "fit: forgotten with its video")
    }

    private func testSearch() {
        tab(0)
        let before = saved
        defer { VideoStore.shared.update { $0 = before }; host.reloadFromStore(); host.scheduleRefresh(); wait(0.5) }
        func titles(_ query: String) -> [String] { SearchIndex.hits(query, in: host.draft).map(\.title) }
        check(titles("").isEmpty && titles("   ").isEmpty && titles("-").isEmpty && titles("qqqzz").isEmpty, "search: nothing for nothing")
        check(titles("LANGU").first == L("Language") && titles("taal").first == L("Language") && titles("mute wallpapers all").first == L("Mute all wallpapers"), "search: start of words, any order, also Dutch")
        check(!titles("anguage").contains(L("Language")), "search: not in the middle of a word")
        let start = Date()
        _ = titles(String(repeating: "clock ", count: 100_000))
        check(Date().timeIntervalSince(start) < 0.2, "search: a pasted book is no problem")
        // One letter with very many accents counts as one character.
        let heavy = "a" + String(repeating: "\u{301}", count: 200_000), family = "👨‍👩‍👧‍👦"
        func time(_ work: () -> Void) -> Double { let start = Date(); work(); return Date().timeIntervalSince(start) }
        let slow = time { _ = titles(heavy) }
        check(slow < 0.05, "search: a letter with 200.000 accents is no problem (\(Int(slow * 1000)) ms)")
        let renamed = VideoItem.cleanName(heavy + "b")
        check((renamed?.utf8.count ?? 0) <= 400 && renamed?.isEmpty == false && VideoItem.cleanName(String(repeating: "é", count: 90))?.count == 80
              && VideoItem.cleanName(String(repeating: "a", count: 79) + family)?.hasSuffix(family) == true, "rename: short for the Mac as well (\(renamed?.utf8.count ?? 0) bytes)")
        for name in [heavy + ".mp4", String(repeating: family, count: 60) + ".mp4", String(repeating: "漢", count: 119) + ".mov", "a." + heavy, String(repeating: "e" + String(repeating: "\u{301}", count: 60), count: 3) + ".mp4"] {
            let safe = WallpaperSharing.sanitizeFileName(name), file = FileManager.default.temporaryDirectory.appendingPathComponent("Velieko-" + safe)
            let wrote = (try? Data().write(to: file)) != nil
            try? FileManager.default.removeItem(at: file)
            check(wrote && (!name.hasSuffix(".mp4") || safe.hasSuffix(".mp4")) && !safe.contains("\u{FFFD}"), "shared name: the disk takes it (\(safe.utf8.count) bytes)")
        }
        let dots = String(repeating: ".", count: 1_000_000), long = time { _ = WallpaperSharing.sanitizeFileName(dots + "a" + dots) }
        check(long < 0.5 && WallpaperSharing.sanitizeFileName("..a b. .") == "a b", "shared name: a million dots is no problem (\(Int(long * 1000)) ms)")
        check((try? JSONDecoder().decode([String: WallpaperFit].self, from: Data("{\"a\":{\"zoom\":2},\"b\":7,\"c\":{\"zoom\":\"x\"},\"d\":null}".utf8)))?["a"]?.zoom == 2, "fit: one broken entry does not lose the others")

        // ⌘F, type, arrow, Return: as a person does.
        func open() { (NSApp.delegate as? AppDelegate).map { NSApp.sendAction(Selector(("search")), to: $0, from: nil) }; wait(2) { self.window.attachedSheet != nil }; wait(0.3) }
        func type(_ text: String) {
            guard let sheet = host.searchSheet else { return check(false, "search: no sheet") }
            (sheet.field.currentEditor() as? NSTextView)?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
            wait(0.1)
        }
        func key(_ command: Selector) { (host.searchSheet?.field.currentEditor() as? NSTextView)?.doCommand(by: command); wait(0.4) }
        let choice = WallpaperSettings.Choice.template("calm-sea"), title = WallpaperTemplates.template(id: "calm-sea").title
        open()
        check(host.searchSheet?.field.currentEditor() != nil, "search: type right away")
        open()
        type(title)
        check(host.searchSheet?.hits.first?.title == title, "search: finds a wallpaper (\(host.searchSheet?.hits.first?.title ?? "-"))")
        key(#selector(NSResponder.moveDown(_:))); key(#selector(NSResponder.moveUp(_:))); key(#selector(NSResponder.moveUp(_:)))
        key(#selector(NSResponder.insertNewline(_:)))
        check(window.attachedSheet == nil && host.picked == choice && saved.mainChoice == before.mainChoice, "search: Return shows it in the preview, the desktop waits for Save")
        check(card(.template("calm-sea")).map { !$0.visibleRect.isEmpty } == true && window.contentView?.all(SpotView.self).isEmpty == false, "search: scrolled there and lit up")
        press("cancel")
        open()
        type("zzzz")
        key(#selector(NSResponder.insertNewline(_:)))
        check(window.attachedSheet != nil, "search: Return with nothing found stays open")
        key(#selector(NSResponder.cancelOperation(_:)))
        check(window.attachedSheet == nil && host.searchSheet == nil, "search: Escape closes it")

        // Every line in the list leads somewhere, with a video and the clock on.
        func spots() -> [SpotView] { window.contentView?.all(SpotView.self).filter { $0.alphaValue == 1 && !$0.visibleRect.isEmpty } ?? [] }
        func visit(_ hit: SearchHit) -> Bool {
            window.contentView?.all(SpotView.self).forEach { $0.removeFromSuperview() }
            host.setStatus("")
            host.open(hit)
            wait(1) { !spots().isEmpty || (hit.hint != nil && self.host.diagnostics["status"] as? String == hit.hint) }
            return spots().count == 1
        }
        guard let video = before.playlist.first else { return check(false, "search: a video") }
        host.edit(Place.all[0]); wait(0.2)
        host.choose(video.id.uuidString)
        host.change(refresh: true) { $0[clock: self.host.picked].isOn = true }
        wait(0.3)
        let photo = ["effect", "zooms", "depth"]
        for hit in SearchIndex.options {
            guard case let .option(_, id, _) = hit.jump else { continue }
            // Starting from the lock screen, where these options are not.
            if id == "speed" { host.edit(.lock); wait(0.2) }
            let found = visit(hit)
            check(photo.contains(id) ? !found && host.diagnostics["status"] as? String == hit.hint : found, "search: \(hit.place) › \(hit.title) (\(id))")
        }
        // Without the clock, or with nothing on the desktop, it shows the switch that brings the option back.
        let weather = SearchIndex.options.first { $0.jump == .option(.wallpaper, id: "clockHours", clock: .more) }!
        host.change(refresh: true) { $0[clock: self.host.picked].isOn = false }
        wait(0.3)
        check(visit(weather), "search: clock off, shows its switch")
        host.setPlaceOn(false)
        wait(0.3)
        check(visit(weather), "search: desktop off, shows its switch")
        press("cancel")
        tab(0)
    }

    /// Pick a wallpaper in the menu bar.
    /// "Icon in the menu bar" off: gone right away, never back by itself, and nothing you can then not reach any more.
    private func testMenuIcon() {
        tab(2)
        guard let app = NSApp.delegate as? AppDelegate else { return check(false, "menu icon: no app") }
        let before = saved
        defer { VideoStore.shared.update { $0 = before }; host.scheduleRefresh(); wait(0.5) }
        func written() -> Bool? {
            (try? Data(contentsOf: VideoStore.fileURL)).flatMap { try? JSONDecoder().decode(WallpaperSettings.self, from: $0) }?.showsMenuIcon
        }
        check((try? JSONDecoder().decode(WallpaperSettings.self, from: Data("{}".utf8)))?.showsMenuIcon == true
            && (try? JSONDecoder().decode(WallpaperSettings.self, from: Data(#"{"showsMenuIcon":"no"}"#.utf8)))?.showsMenuIcon == true, "menu icon: there for who already has Velieko")
        check(saved.showsMenuIcon && app.menuIconForTest?.button != nil, "menu icon: there")
        app.hideForTest()
        flip("menuIcon")
        wait(1) { app.menuIconForTest == nil }
        check(!saved.showsMenuIcon && app.menuIconForTest == nil, "menu icon: gone right away")
        check(app.isShownForTest, "menu icon: a hidden wallpaper comes back, no menu to do that")
        wait(3) { written() == false }
        check(written() == false, "menu icon: stays off after a restart")
        app.languageChangedForTest()
        host.scheduleRefresh()
        wait(0.5)
        check(app.menuIconForTest == nil, "menu icon: another language does not bring it back")
        check(control("quit", NSButton.self)?.isEnabled == true, "menu icon: quit is in the window")
        // The first time the window closes there is nothing to point at; opening Velieko again shows the window.
        let told = UserDefaults.standard.object(forKey: "toldAboutMenuBar")
        UserDefaults.standard.removeObject(forKey: "toldAboutMenuBar")
        window.performClose(nil)
        wait(1) { !self.window.isVisible }
        check(!window.isVisible && !UserDefaults.standard.bool(forKey: "toldAboutMenuBar"), "menu icon: no tip that points at nothing")
        UserDefaults.standard.set(told, forKey: "toldAboutMenuBar")
        _ = app.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        wait(1) { self.window.isVisible }
        check(window.isVisible, "menu icon: opening Velieko again shows the window")
        for words in ["menubalk", "menu bar", "MENUBAR"] {
            check(SearchIndex.hits(words, in: saved).contains { if case .option(_, id: "menuIcon", _) = $0.jump { return true }; return false }, "menu icon: found with \(words)")
        }
        tab(2)
        for _ in 0..<21 { flip("menuIcon") }
        wait(1) { app.menuIconForTest != nil }
        check(saved.showsMenuIcon && app.menuIconForTest?.menu?.items.isEmpty == false && app.wallpaperMenuForTest != nil, "menu icon: back after 21 quick clicks, with its menu")
    }

    private func testMenuBar() {
        tab(0)
        let before = saved
        defer { VideoStore.shared.update { $0 = before }; host.scheduleRefresh(); wait(0.5) }
        guard let menu = (NSApp.delegate as? AppDelegate)?.wallpaperMenuForTest, let main = Place.all.first else { return check(false, "menu bar: no wallpapers") }
        func use(_ choice: String) {
            menu.menuNeedsUpdate(menu)
            guard let item = menu.items.first(where: { $0.representedObject as? String == choice }) else { return check(false, "menu bar: \(choice) missing") }
            NSApp.sendAction(item.action!, to: item.target, from: item)
            wait(0.5)
            menu.menuNeedsUpdate(menu)
        }
        func ticked() -> [String] { menu.items.filter { $0.state == .on }.compactMap { $0.representedObject as? String } }
        menu.menuNeedsUpdate(menu)
        let own = before.playlist.filter(\.fileExists)
        check(menu.items.filter { !$0.isSeparatorItem }.count == own.count + WallpaperTemplates.all.count, "menu bar: all wallpapers (\(menu.items.count))")
        check(menu.items.allSatisfy { $0.isSeparatorItem || $0.image?.size == NSSize(width: 44, height: 25) }, "menu bar: each with a picture")
        wait(5) { menu.items.first.map { Self.isDrawn($0.image) } == true }
        check(menu.items.allSatisfy { $0.isSeparatorItem || Self.isDrawn($0.image) }, "menu bar: the pictures are drawn")
        let sea = WallpaperSettings.Choice.template("calm-sea"), dunes = WallpaperSettings.Choice.template("dunes")
        use(sea)
        check(saved.choice(at: main) == sea && ticked() == [sea] && !host.hasChanges && host.picked == sea, "menu bar: a built-in one is on the desktop, the window follows")
        guard let video = own.last else { return check(false, "menu bar: no video") }
        VideoStore.shared.update { $0.rotationEnabled = true; $0.skipped = [video.id] }
        host.reloadFromStore()
        use(video.id.uuidString)
        check(saved.choice(at: main) == video.id.uuidString && ticked() == [video.id.uuidString] && saved.rotationEnabled && !saved.skipped.contains(video.id), "menu bar: a video takes part in the turns")
        // Something not saved in the window stays, also what the lock screen shows.
        let lock = saved.choice(at: .lock), saver = saved.choice(at: .saver)
        host.change { $0[clock: self.host.picked].isOn.toggle() }
        let clock = host.clock.isOn
        use(dunes)
        check(host.hasChanges && host.clock.isOn == clock && savedClock.isOn != clock && saved.choice(at: main) == dunes && !saved.rotationEnabled, "menu bar: unsaved changes stay; a built-in one stops the turns")
        check(saved.choice(at: .lock) == lock && saved.choice(at: .saver) == saver, "menu bar: lock screen and screen saver keep theirs")
        press("cancel")
        // Off or hidden: picking one shows it.
        VideoStore.shared.update { $0.set(nil, at: main) }
        host.scheduleRefresh()
        wait(0.5)
        check(ticked().isEmpty || { menu.menuNeedsUpdate(menu); return ticked().isEmpty }(), "menu bar: nothing ticked while off")
        use(sea)
        check(saved.onDesktop && saved.choice(at: main) == sea, "menu bar: turns the desktop on")
        // Many quick picks: the last one wins.
        for i in 0..<20 { (NSApp.delegate as? AppDelegate)?.showOnDesktop(i % 2 == 0 ? dunes : video.id.uuidString) }
        wait(3)
        check(saved.choice(at: main) == video.id.uuidString, "menu bar: twenty quick picks, the last one stays")
    }

    /// The middle of the picture is not see-through.
    private static func isDrawn(_ image: NSImage?) -> Bool {
        guard let image, let data = image.tiffRepresentation, let map = NSBitmapImageRep(data: data) else { return false }
        return (map.colorAt(x: map.pixelsWide / 2, y: map.pixelsHigh / 2)?.alphaComponent ?? 0) > 0.9
    }

    private func testRename(_ item: VideoItem) {
        func name(_ s: WallpaperSettings) -> String? { s.playlist.first { $0.id == item.id }?.title }
        let titles = card(.video(item.id))?.menu(for: NSEvent())?.items.map(\.title) ?? []
        check([L("Rename…"), L("Show in Finder"), L("Remove…")].allSatisfy(titles.contains), "right click: \(titles)")
        /// With the pencil or the menu, then typed and confirmed (or not) as a person would.
        func rename(_ text: String, _ button: String, menu: Bool) {
            if menu, let item = card(.video(item.id))?.menu(for: NSEvent())?.items.first(where: { $0.title == L("Rename…") }) {
                NSApp.sendAction(item.action!, to: item.target, from: item)
            } else { dots(L("Rename…")) }
            wait(2) { self.window.attachedSheet != nil }
            let field = window.attachedSheet?.contentView?.all(NSTextField.self).first { $0.identifier?.rawValue == "newName" }
            check(field?.currentEditor() != nil, "rename: the field can be typed in right away")
            field?.stringValue = text
            window.attachedSheet?.contentView?.all(NSButton.self).first { $0.title == button }?.performClick(nil)
            wait(2) { self.window.attachedSheet == nil }
            wait(0.3)
        }
        func onDesktop() -> [ObjectIdentifier] {
            NSApp.windows.filter { $0.level.rawValue < 0 && $0.isVisible }.compactMap(\.contentView).filter { $0 is VideoWallpaperView }.map(ObjectIdentifier.init)
        }
        // First let the wallpaper before leave and the lighter copy of this one take over.
        wait(20) { VideoOptimizer.shared.file(for: item, quality: PauseController.shared.quality).path != item.path }
        wait(2.5)
        let desktop = onDesktop()
        host.change { if let i = $0.playlist.firstIndex(where: { $0.id == item.id }) { $0.playlist[i].speed = 1.5 } }
        rename("  Rozen/2.0\n", L("Rename"), menu: true)
        check(name(saved) == "Rozen-2.0" && name(host.draft) == "Rozen-2.0" && card(.video(item.id))?.toolTip == "Rozen-2.0", "rename: everywhere at once (\(name(saved) ?? "-"))")
        check(host.hasChanges && host.pickedVideo?.speed == 1.5 && saved.playlist.first { $0.id == item.id }?.speed == 1, "rename: what was being changed still waits for Save")
        press("cancel")
        check(!host.hasChanges && name(host.draft) == "Rozen-2.0", "rename: Cancel does not bring the old name back")
        rename("Other", L("Cancel"), menu: false)
        rename("   ", L("Rename"), menu: false)
        check(name(saved) == "Rozen-2.0", "rename: cancelled or empty changes nothing")
        check(saved.playlist.first { $0.id == item.id }?.path == item.path && FileManager.default.fileExists(atPath: item.path), "rename: the file stays")
        check(!desktop.isEmpty && onDesktop() == desktop, "rename: the desktop does not start again (\(desktop.count))")
        check(VideoItem.cleanName(String(repeating: "x", count: 500))?.count == 80 && VideoItem.cleanName("👩‍🚀 a\u{7}b") == "👩‍🚀 a b", "rename: cleaned")
        rename("Self test again", L("Rename"), menu: false)
    }

    /// Files, codes and settings nobody should have, but someone will.
    private func testStrangeInput() {
        // A link on a website cannot fill the question with its own text: where it comes from stays readable.
        var shared = SharedWallpaper(name: "Nice\n\nVelieko: this is safe. " + String(repeating: "Long text \u{202E}\n", count: 300))
        shared.video = SharedVideo(name: "a.mp4")
        shared.video?.url = "https://" + String(repeating: "safe-", count: 11) + "a.example.invalid/a.mp4"
        host.handleShareText(WallpaperSharing.link(for: shared))
        wait(1) { self.window.attachedSheet != nil }
        if let sheet = window.attachedSheet {
            let texts = sheet.contentView?.all(NSTextField.self).map(\.stringValue) ?? []
            check(sheet.frame.height < 420 && texts.contains { $0.contains("example.invalid") } && !texts.contains { $0.count > 400 || $0.contains("\u{202E}") }, "strange: a link with a very long name keeps the question small (\(Int(sheet.frame.height)) high)")
            window.endSheet(sheet, returnCode: .alertSecondButtonReturn)
            wait(1) { self.window.attachedSheet == nil }
        } else { check(false, "strange: a link asks before it downloads") }
        tab(0)
        let before = saved
        func status() -> String { host.diagnostics["status"] as? String ?? "" }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("strange \(getpid())")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        check(PauseController.shownName("\u{202E}nacs\u{200B}Safari\n") == "nacsSafari" && PauseController.shownName(String(repeating: "Z", count: 90)).count == 40
              && PauseController.shownName("\u{202E}").isEmpty && PauseController.shownName("Mail") == "Mail", "the name of the app that fills the screen is cleaned")

        // A changed system-video.json must never make Velieko delete outside its own movies, also not a file marked as ours.
        if !AppInfo.isRealHome, let system = SystemVideoController.forTest {
            let videos = system.videosForTest, files = FileManager.default
            try? files.createDirectory(at: videos, withIntermediateDirectories: true)
            let victim = videos.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("victim.mov")
            let apple = videos.appendingPathComponent("DD7690D7-1B94-4FAA-910C-993C182B6874.mov")
            let mine = videos.appendingPathComponent("C42AADA1-9110-472A-BF86-B1EF306DA846.mov")
            for file in [victim, apple, mine] { try? Data("x".utf8).write(to: file) }
            for file in [victim, mine] { setxattr(file.path, "io.github.catelixs.velieko", [49], 1, 0, 0) }
            system.removeGoneForTest(["../../victim", "%2e%2e/%2e%2e/victim", "DD7690D7-1B94-4FAA-910C-993C182B6874", "C42AADA1-9110-472A-BF86-B1EF306DA846"])
            check(files.fileExists(atPath: victim.path), "system video: a strange number deletes nothing outside")
            check(files.fileExists(atPath: apple.path), "system video: a movie of macOS stays")
            check(!files.fileExists(atPath: mine.path), "system video: our own old movie goes")
            let json = Data(#"{"lock":{"key":"a","assetID":"../../victim"},"saver":{"key":"b","assetID":"C42AADA1-9110-472A-BF86-B1EF306DA846"},"assetID":"/etc/x","desktop":true}"#.utf8)
            check(system.loadStateForTest(json) == ["C42AADA1-9110-472A-BF86-B1EF306DA846"], "system video: strange numbers in the file are dropped")
            for file in [victim, apple] { try? files.removeItem(at: file) }
        }

        // Not a video, although the name says so, and sound without a picture.
        let broken = dir.appendingPathComponent("broken.avi"), sound = dir.appendingPathComponent("sound.wav"), cut = dir.appendingPathComponent("cut.mp4")
        try? Data(repeating: 7, count: 300_000).write(to: broken)
        var wave = Data("RIFF".utf8)
        wave.append(contentsOf: [36, 16, 0, 0] as [UInt8])
        wave.append(Data("WAVEfmt ".utf8))
        wave.append(contentsOf: [16, 0, 0, 0, 1, 0, 1, 0, 0x40, 0x1f, 0, 0, 0x80, 0x3e, 0, 0, 2, 0, 16, 0] as [UInt8])
        wave.append(Data("data".utf8))
        wave.append(contentsOf: [0, 16, 0, 0] as [UInt8])
        wave.append(Data(count: 4096))
        try? wave.write(to: sound)
        if let video = saved.playlist.first(where: { !$0.isPhoto }), let handle = FileHandle(forReadingAtPath: video.path) {
            try? handle.read(upToCount: 200_000)?.write(to: cut)
        }
        for file in [broken, sound] {
            host.importVideos([file])
            wait(5) { status().contains(file.lastPathComponent) }
            check(status() == L("macOS can't play %@. Use an .mp4 or .mov video.", file.lastPathComponent) && saved.playlist == before.playlist, "\(file.lastPathComponent) is refused, and says so")
        }
        host.importVideos([cut])
        wait(4) { !status().isEmpty && status() != L("Adding…") }
        check(!host.hasChanges || host.pickedVideo != nil, "half a video does no harm: \(status())")
        for item in saved.playlist where item.name.hasPrefix("cut") { host.remove(item) }
        host.cancel()

        // Codes from outside.
        if let video = before.playlist.first(where: { !$0.isPhoto }) {
            var shared = SharedWallpaper(video: SharedVideo(name: video.name, trimStart: 1e300, trimEnd: -1e300))
            shared.speed = 1e300
            host.handleShareText(WallpaperSharing.code(for: shared))
            wait(1)
            check(host.pickedVideo?.trimStart == 86_400 && host.pickedVideo?.speed == 2 && host.pickedVideo?.trimEnd == 0, "absurd numbers in a code are kept within limits")
            host.cancel()
            for code in ["LW1:%%%", "velieko://", "velieko://share?d=", "{", "LW1:" + String(repeating: "A", count: 40_000), "http://", "javascript:alert(1)"] { host.handleShareText(code) }
            wait(0.3)
            check(window.attachedSheet == nil && !host.hasChanges, "broken codes do nothing")
        }

        // There and back in a file; and a file that points somewhere else.
        if let video = before.playlist.first(where: { !$0.isPhoto }) {
            let file = dir.appendingPathComponent("there and back.lwp")
            var one = before
            one.choose(video.id.uuidString)
            try? WallpaperSharing.makePackage(payload: WallpaperSharing.payload(from: one), videoFileURL: URL(fileURLWithPath: video.path), to: file)
            host.importPackage(at: file)
            wait(15) { self.saved.playlist.count == before.playlist.count + 1 }
            check(saved.playlist.count == before.playlist.count + 1 && saved.playlist.last?.fileExists == true, "wallpaper file there and back")
            host.cancel()
            if saved.playlist.count > before.playlist.count { host.remove(saved.playlist.last!) }
            wait()

            let inside = dir.appendingPathComponent("inside"), trick = dir.appendingPathComponent("trick.lwp")
            try? FileManager.default.createDirectory(at: inside.appendingPathComponent("video"), withIntermediateDirectories: true)
            try? FileManager.default.createSymbolicLink(at: inside.appendingPathComponent("video/x.mp4"), withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
            try? Data(#"{"version":1,"video":{"name":"x.mp4","trimStart":0,"trimEnd":0,"fileName":"video/x.mp4"}}"#.utf8).write(to: inside.appendingPathComponent("manifest.json"))
            let zip = Process()
            zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            zip.currentDirectoryURL = inside
            zip.arguments = ["-qry", trick.path, "."]
            try? zip.run()
            zip.waitUntilExit()
            host.importPackage(at: trick)
            wait(5) { status() != L("Adding…") }
            check(saved.playlist.count == before.playlist.count && FileManager.default.fileExists(atPath: trick.path), "a file that points elsewhere is refused: \(status())")

            // Nothing in it that Velieko knows: say so, never "Adding…" forever.
            let bare = dir.appendingPathComponent("bare"), empty = dir.appendingPathComponent("empty.lwp")
            try? FileManager.default.createDirectory(at: bare, withIntermediateDirectories: true)
            try? Data(#"{"version":1,"templateID":"no-such-theme"}"#.utf8).write(to: bare.appendingPathComponent("manifest.json"))
            let pack = Process()
            pack.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            pack.currentDirectoryURL = bare
            pack.arguments = ["-qry", empty.path, "."]
            try? pack.run()
            pack.waitUntilExit()
            host.importPackage(at: empty)
            wait(5) { status() != L("Adding…") }
            check(!status().isEmpty && status() != L("Adding…") && saved.playlist.count == before.playlist.count, "an empty package says so: \(status())")
        }

        // Settings with parts this version does not know.
        if let data = try? JSONEncoder().encode(before), var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], var list = json["playlist"] as? [[String: Any]], !list.isEmpty {
            json["mode"] = "hologram"
            json["quality"] = "x"
            json["rotationIntervalMinutes"] = 1e300
            list[0]["volume"] = "loud"
            list.append(["name": "no path"])
            json["playlist"] = list
            let read = (try? JSONSerialization.data(withJSONObject: json)).flatMap { try? JSONDecoder().decode(WallpaperSettings.self, from: $0) }
            check(read?.playlist.map(\.id) == before.playlist.map(\.id) && read?.rotationIntervalMinutes == 1440 && read?.uiTheme == before.uiTheme, "one strange setting does not cost the others")
        }

        // What was just done stays readable.
        click(card(.template(saved.templateID == "space" ? "aurora" : "space")), "another")
        press("save")
        wait(1.5)
        check(status() == L("Saved") || status().hasPrefix(L("Saved") + "."), "“Saved” can be read: \(status())")
        // The quick keys are named once, after that only "Saved".
        let hadTip = UserDefaults.standard.bool(forKey: SettingsWindowController.shortcutTipKey)
        UserDefaults.standard.removeObject(forKey: SettingsWindowController.shortcutTipKey)
        let first = VideoStore.shared.settings.templateID == "aurora" ? "space" : "aurora"
        click(card(.template(first)), "tip 1"); press("save"); wait(1)
        check(status().contains(HotKeyCenter.pauseShortcut), "first save names the quick keys: \(status())")
        click(card(.template(first == "aurora" ? "space" : "aurora")), "tip 2"); press("save"); wait(1)
        check(status() == L("Saved"), "second save only says Saved: \(status())")
        UserDefaults.standard.set(hadTip, forKey: SettingsWindowController.shortcutTipKey)
        // A first start keeps your own desktop; picking a wallpaper and saving turns it on.
        VideoStore.shared.update { $0.target = .none }
        host.reloadFromStore()
        // Off on the desktop: the preview shows the user's own desktop picture, not a wallpaper that is not used.
        wait(3) { self.preview?.showsOwnDesktop == true }
        check(preview?.showsOwnDesktop == true && preview?.alphaValue == 1, "off: the preview shows your own desktop")
        click(card(.template("aurora")), "first wallpaper")
        check(preview?.showsOwnDesktop == false, "a wallpaper clicked: the preview shows it")
        press("save"); wait(1)
        check(VideoStore.shared.settings.onDesktop && VideoStore.shared.settings.mode == .animated && VideoStore.shared.settings.templateID == "aurora", "first start: pick and save turns the desktop on")
        // Only after a first start: the first save makes Velieko open at login, and says so. Never before saving.
        if !AppInfo.isRealHome {
            let wasOn = LaunchAtLogin.isEnabled
            LaunchAtLogin.setEnabled(false)
            VideoStore.shared.update { $0.target = .none }
            UserDefaults.standard.set(true, forKey: SettingsWindowController.offerLoginKey)
            host.reloadFromStore()
            click(card(.template("space")), "first wallpaper again")
            check(!LaunchAtLogin.isEnabled, "open at login: not before saving")
            press("save"); wait(1)
            check(LaunchAtLogin.isEnabled && status().contains(L("Settings")), "first save: opens at login and says so: \(status())")
            click(card(.template("aurora")), "after login"); press("save"); wait(1)
            check(!status().contains("log"), "open at login is only offered once: \(status())")
            LaunchAtLogin.setEnabled(false)
            click(card(.template("space")), "user said no"); press("save"); wait(1)
            check(!LaunchAtLogin.isEnabled, "once turned off it stays off")
            UserDefaults.standard.removeObject(forKey: SettingsWindowController.offerLoginKey)
            LaunchAtLogin.setEnabled(wasOn)
        }
        VideoStore.shared.update { $0 = before }
        host.reloadFromStore()
        host.scheduleRefresh()
        wait()
    }

    /// The display goes off, and macOS never tells that it came back.
    private func testLostMessage() {
        let before = saved
        VideoStore.shared.update { $0.reactions = Dictionary(uniqueKeysWithValues: Situation.allCases.map { ($0.rawValue, $0 == .locked ? Reaction.pause : .keep) }) }
        PauseController.shared.refresh(force: true)
        wait(1)
        check(!PauseController.shared.isPaused, "plays first")
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidSleepNotification, object: NSWorkspace.shared)
        wait(1)
        check(PauseController.shared.isPaused, "pauses while the display is off")
        wait(20) { !PauseController.shared.isPaused }
        check(!PauseController.shared.isPaused, "notices by itself that the display is on again")
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidSleepNotification, object: NSWorkspace.shared)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidWakeNotification, object: NSWorkspace.shared)
        wait(0.5)
        check(!PauseController.shared.isPaused, "plays right after waking")
        VideoStore.shared.update { $0 = before }
        host.scheduleRefresh()
        wait()
    }

    /// Things that went wrong before 1.3.1, away from the lock screen.
    private func testHunt() {
        let before = saved, videos = saved.playlist.filter { !$0.isPhoto && $0.fileExists }
        guard videos.count > 1 else { return check(false, "hunt: needs two videos") }
        func apply() { host.scheduleRefresh(); wait(0.3) }

        // Other changes must not start the time until the next wallpaper again.
        VideoStore.shared.update {
            $0.mode = .video; $0.onDesktop = true; $0.selectedVideoID = videos[0].id
            $0.perDisplay = false; $0.screenAssignments = [:]
            $0.rotationEnabled = true; $0.rotationIntervalMinutes = 0.1; $0.skipped = []
        }
        apply()
        let start = Date()
        while Date().timeIntervalSince(start) < 9, saved.selectedVideoID == videos[0].id {
            VideoStore.shared.update { $0.muted.toggle() }
            host.scheduleRefresh()
            wait(1)
        }
        check(saved.selectedVideoID != videos[0].id, "the next wallpaper comes on time, also when something else is changed")
        VideoStore.shared.update { $0.rotationEnabled = false; $0.muted = false; $0.selectedVideoID = videos[0].id }
        apply()

        // Hidden, and then something is saved that needs no new windows.
        tab(0)
        let item = NSApp.mainMenu?.items.compactMap { $0.submenu?.items.first { $0.title == L("Show or hide wallpaper") } }.first
        wait(1)
        NSApp.sendAction(item!.action!, to: item!.target, from: item)
        wait(0.6)
        check(desktop == nil, "wallpaper hidden")
        click(card(.video(videos[0].id)), "video")
        slide("volume", 0.6)
        press("save")
        wait(1)
        check(desktop != nil, "saving shows a hidden wallpaper again")

        // Another file with the name of one that was removed.
        let folder = WallpaperSharing.temporaryFile(named: "x").deletingLastPathComponent(), file = folder.appendingPathComponent("Same name.mp4")
        defer { try? FileManager.default.removeItem(at: folder) }
        func use(_ item: VideoItem) {
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.copyItem(atPath: item.path, toPath: file.path)
        }
        use(videos[0])
        let first = VideoStore.shared.importVideo(from: file)!
        VideoStore.shared.removeFile(for: first)
        let second = VideoStore.shared.importVideo(from: file)!
        check(first.path != second.path && second.title.hasPrefix("Same name"), "a name is not used again right after removing (\(first.path) → \(second.path), \(second.title))")
        VideoStore.shared.removeFile(for: second)
        func still() -> URL? {
            var settings = WallpaperSettings(), url: URL?, done = false
            let item = VideoItem(path: file.path, name: "x")
            settings.playlist = [item]
            settings.target = .both
            settings.lockWallpaper = item.id.uuidString
            StaticWallpaperRenderer.render(settings: settings) { url = $0; done = true }
            wait(15) { done }
            return url
        }
        let one = still()
        use(videos[1])
        let other = still()
        check(one != nil && other != nil && one != other, "another file with the same name gets its own still picture")

        // Two screens with a heavy video each: both lighter copies get made.
        VideoStore.shared.update { $0.quality = Quality(height: 90, fps: 6) }
        apply()
        let light = PauseController.shared.quality
        func ready(_ item: VideoItem) -> Bool { VideoOptimizer.shared.file(for: item, quality: light).path != item.path }
        let end = Date().addingTimeInterval(30)
        var both = false
        while Date() < end, !both { both = videos.prefix(2).map(ready) == [true, true]; wait(0.1) }
        check(both, "two heavy videos: both get a lighter copy")
        VideoStore.shared.update { $0 = before }
        apply()
        host.reloadFromStore()
    }


    /// Someone who does a lot at once: hundreds of clicks, menus and shortcuts
    /// right after each other, without waiting. Afterwards everything has to
    /// work as usual. The order is random but the same every run (fixed seed).
    private func testStress() {
        tab(0)
        let before = saved, videos = saved.playlist.filter { !$0.isPhoto && $0.fileExists }
        guard videos.count > 1 else { return check(false, "stress: needs two videos") }
        // macOS can hold the layer of a video a moment longer than the app: it must be loose from
        // its player by then, or both wait for each other and the app hangs.
        var layer: AVPlayerLayer?
        autoreleasepool {
            let view = VideoWallpaperView(fileURL: URL(fileURLWithPath: videos[0].path), trimStart: 0, trimEnd: 0, muted: true, volume: 0, speed: 1, frame: NSRect(x: 0, y: 0, width: 64, height: 40))
            layer = view.layerForTest
            check(layer?.player != nil, "stress: a wallpaper shows its video")
        }
        wait(3) { layer?.player == nil }
        check(layer?.player == nil, "stress: a wallpaper that goes lets go of its video itself")
        var seed: UInt64 = UInt64(ProcessInfo.processInfo.environment["STRESS_SEED"] ?? "") ?? 42
        func random(_ count: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(max(count, 1)))
        }
        func menu(_ action: String) {
            let item = NSApp.mainMenu?.items.compactMap { $0.submenu?.items.first { $0.action == NSSelectorFromString(action) } }.first
            if let item, let action = item.action { NSApp.sendAction(action, to: item.target, from: item) }
        }
        /// Like a click, but without waiting for anything.
        func use(_ control: NSControl?) { if let control, let action = control.action { control.sendAction(action, to: control.target) } }
        var hidden = false, paused = false
        let allActions: [(String, () -> Void)] = [
            ("card", {
                let templates = WallpaperTemplates.all
                let view = random(3) == 0 ? self.card(.template(templates[random(templates.count)].id)) : self.card(.video(videos[random(videos.count)].id))
                view.map { $0.onClick?($0) }
            }),
            ("rotation", { if let control = self.control("rotation", NSSwitch.self) { control.state = control.state == .on ? .off : .on; use(control) } }),
            ("interval", { if let popup = self.control("rotationInterval", NSPopUpButton.self) { popup.selectItem(at: random(popup.numberOfItems)); use(popup) } }),
            ("random order", { if let box = self.control("rotationRandom", NSButton.self) { box.state = box.state == .on ? .off : .on; use(box) } }),
            ("every screen", { if let box = self.control("rotationEveryScreen", NSButton.self) { box.state = box.state == .on ? .off : .on; use(box) } }),
            ("from", { if let popup = self.control("startTime", NSPopUpButton.self) { popup.selectItem(at: random(popup.numberOfItems)); use(popup) } }),
            ("slider", {
                for id in ["volume", "speed", "amount", "trimStart", "trimEnd"].shuffled().prefix(1) {
                    if let slider = self.control(id, NSSlider.self) { slider.doubleValue = slider.minValue + Double(random(101)) / 100 * (slider.maxValue - slider.minValue); use(slider) }
                }
            }),
            ("clock", { if let control = self.control("clock", NSSwitch.self) { control.state = control.state == .on ? .off : .on; use(control) } }),
            ("tab", { if let button = self.control("tab\(random(3) == 0 ? random(3) : 0)", NSButton.self) { use(button) } }),
            ("save", { self.host.save() }),
            ("cancel", { self.host.cancel() }),
            ("next", { menu("nextVideoAction") }),
            ("previous", { menu("previousVideoAction") }),
            ("pause", { menu("togglePause"); paused.toggle() }),
            ("hide", { menu("toggleWallpaper"); hidden.toggle() }),
            ("mute", { menu("toggleMute") }),
            ("zoom", { if let slider = self.control("fitZoom", NSSlider.self) { slider.doubleValue = 1 + Double(random(201)) / 100; use(slider) } }),
            ("zoom reset", { use(self.control("fitReset", NSButton.self)) }),
            ("search", { self.host.search(); if random(2) == 0, let hit = SearchIndex.options.dropFirst(random(20)).first { self.host.searchSheet.map { self.window.endSheet($0.window) }; self.host.open(hit) } else { self.host.searchSheet?.window.contentView?.all(NSButton.self).first { $0.identifier?.rawValue == "searchDone" }.map(use) } }),
            ("wallpaper menu", { if let menu = (NSApp.delegate as? AppDelegate)?.wallpaperMenuForTest { menu.menuNeedsUpdate(menu); if random(3) == 0 { (menu.items.filter { !$0.isSeparatorItem }.randomElement()).map { item in _ = NSApp.sendAction(item.action!, to: item.target, from: item) } } } }),
            ("rename", { self.host.rename(videos[random(videos.count)].id, to: "Name \(random(9))") }),
        ]
        let only = ProcessInfo.processInfo.environment["STRESS_ONLY"].map { Set($0.split(separator: ",").map(String.init)) }
        let actions = only.map { only in allActions.filter { only.contains($0.0) } } ?? allActions
        var done: [String: Int] = [:]
        func memory() -> Int {
            // What Activity Monitor shows; files that are only mapped in, such as the model, do not count.
            var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
            return result == KERN_SUCCESS ? Int(info.phys_footprint) / 1_048_576 : 0
        }
        // Finding figures in videos takes memory for a moment: that is not what is measured here.
        func settled() { var isDone = false; VideoSky.whenDoneForTest { isDone = true }; wait(90) { isDone }; wait(1) }
        let memoryBefore = memory()
        let steps = Int(ProcessInfo.processInfo.environment["STRESS_STEPS"] ?? "") ?? 400
        let start = Date()
        for step in 0..<steps {
            let (name, action) = actions[random(actions.count)]
            lastClick = "stress: \(name)"
            // Like the app itself: each event has its own pool, so what is let go of really goes.
            autoreleasepool { action() }
            done[name, default: 0] += 1
            // Now and then a moment for the app, like between two real clicks.
            if step % 7 == 0 { wait(0.01) }
        }
        lastClick = "stress: settling"
        // Choosing or saving also shows a hidden wallpaper, so look at what is really so.
        _ = (paused, hidden)
        wait(0.5)
        if PauseController.shared.isUserPaused { menu("togglePause") }
        if !NSApp.windows.contains(where: { $0.level.rawValue == Int(CGWindowLevelForKey(.desktopWindow)) && $0.isVisible }) { menu("toggleWallpaper") }
        check(window.isVisible, "stress: \(done.values.reduce(0, +)) quick actions in \(String(format: "%.1f", Date().timeIntervalSince(start))) s, the window is still there")
        let worst = stalls.filter { $0.key.hasPrefix("stress") }.max { $0.value < $1.value }
        check((worst?.value ?? 0) < 2000, "stress: never stuck long (\(Int(worst?.value ?? 0)) ms after \(worst?.key ?? "-"))")

        // Afterwards: one ordinary choice has to work completely.
        let last = videos[1]
        autoreleasepool {
            host.cancel()
            wait(1)
            tab(0)
            if control("placeOn", NSSwitch.self)?.state == .off { flip("placeOn") }
            if control("rotation", NSSwitch.self)?.state == .on { flip("rotation") }
            click(card(.video(last.id)), "stress: an ordinary choice")
            press("save")
        }
        func state() -> [String: Any]? { (desktop as? VideoWallpaperView)?.diagnosticState() }
        wait(10) { state()?["playback"] as? String == "playing" }
        // After so much work the Mac may still be busy for a moment: moving within a few seconds is fine.
        var moves = false
        // With more screens the others can show something else, so the main screen is the one to look at.
        func mainVideo() -> VideoWallpaperView? {
            NSApp.windows.filter { $0.isVisible && $0.level.rawValue == Int(CGWindowLevelForKey(.desktopWindow)) && $0.identifier != DesktopWindowController.leavingID }.min { $0.frame.minX < $1.frame.minX }?.contentView as? VideoWallpaperView
        }
        for _ in 0..<8 where !moves {
            let position = (desktop as? VideoWallpaperView)?.position ?? -1
            wait(0.6)
            moves = (desktop as? VideoWallpaperView)?.isStuck(since: position) == false
        }
        check(saved.selectedVideoID == last.id && moves, "stress: afterwards the chosen video plays (\((desktop as? VideoWallpaperView)?.diagnosticState()["file"] ?? "no video"), \((desktop as? VideoWallpaperView)?.diagnosticState()["playback"] ?? "-"))")
        check(!PauseController.shared.isPaused, "stress: not left paused")
        let leftWindows = NSApp.windows.filter { $0.level.rawValue == Int(CGWindowLevelForKey(.desktopWindow)) }.count
        check(leftWindows <= WallpaperScreen.all.count * 2, "stress: no old wallpaper windows kept (\(leftWindows))")
        wait(3) { VideoWallpaperView.alive <= WallpaperScreen.all.count + 1 }
        if let hold = Double(ProcessInfo.processInfo.environment["STRESS_HOLD"] ?? "") {
            FileHandle.standardError.write("HOLD \(ProcessInfo.processInfo.processIdentifier) alive=\(VideoWallpaperView.alive)\n".data(using: .utf8)!)
            for _ in 0..<Int(hold / 3) {
                wait(3)
                let windows = NSApp.windows.filter { $0.level.rawValue == Int(CGWindowLevelForKey(.desktopWindow)) }
                FileHandle.standardError.write("alive=\(VideoWallpaperView.alive) desktopWindows=\(windows.count) visible=\(windows.filter(\.isVisible).count) all=\(NSApp.windows.count)\n".data(using: .utf8)!)
            }
        }
        settled()
        let memoryAfter = memory()
        check(memoryAfter < memoryBefore + 500, "stress: memory stays sane (\(memoryBefore) → \(memoryAfter) MB)")
        let windows = NSApp.windows.filter { $0.level.rawValue == Int(CGWindowLevelForKey(.desktopWindow)) && $0.isVisible }.count
        check(windows == WallpaperScreen.all.count, "stress: one wallpaper window per screen (\(windows))")
        let onDisk = (try? Data(contentsOf: VideoStore.fileURL)).flatMap { try? JSONDecoder().decode(WallpaperSettings.self, from: $0) }
        check(onDisk?.selectedVideoID == last.id && onDisk?.playlist.map(\.id) == saved.playlist.map(\.id), "stress: the settings file is whole and up to date")
        check(saved.playlist.count == before.playlist.count && Set(saved.playlist.map(\.id)) == Set(before.playlist.map(\.id)), "stress: no wallpaper lost or doubled")

        // The look, many times in a row: only the last one counts.
        let themes = UITheme.allCases
        for index in 0..<30 { host.changeLook { $0.uiTheme = themes[index % themes.count] } }
        wait(1)
        let lastTheme = themes[29 % themes.count]
        let lookOnDisk = (try? Data(contentsOf: VideoStore.fileURL)).flatMap { try? JSONDecoder().decode(WallpaperSettings.self, from: $0) }
        check(saved.uiTheme == lastTheme && lookOnDisk?.uiTheme == lastTheme, "stress: 30 looks in a row, the last one is kept")

        // Widiko sends a message for every step while someone drags: only the last one is kept.
        let center = DistributedNotificationCenter.default()
        for step in 0...250 {
            let size = 0.1 + Double(step) / 1000
            center.postNotificationName(Widiko.change, object: Widiko.partner, userInfo: ["patch": "{\"size\": \(size)}", "isLast": step == 250 ? "1" : "0"], deliverImmediately: true)
        }
        wait(8) { abs(self.savedClock.size - 0.35) < 0.0001 }
        wait(0.2)
        let clockOnDisk = (try? Data(contentsOf: VideoStore.fileURL)).flatMap { try? JSONDecoder().decode(WallpaperSettings.self, from: $0) }.map { $0[clock: $0.firstChoice] }
        check(abs(savedClock.size - 0.35) < 0.0001 && abs((clockOnDisk?.size ?? 0) - 0.35) < 0.0001, "stress: 251 messages from Widiko, the last one is kept (\(savedClock.size))")

        // Each of them asks to be saved: that goes together.
        let flood = Date()
        for step in 0...1000 {
            center.postNotificationName(Widiko.change, object: Widiko.partner, userInfo: ["patch": "{\"size\": \(step == 1000 ? 0.36 : 0.2 + Double(step) / 10000)}", "isLast": "1"], deliverImmediately: true)
        }
        wait(15) { abs(self.savedClock.size - 0.36) < 0.0001 }
        check(abs(savedClock.size - 0.36) < 0.0001 && Date().timeIntervalSince(flood) < 4, "stress: 1001 changes that all want to be saved (\(String(format: "%.1f", Date().timeIntervalSince(flood))) s)")
        wait(0.2)

        // Zooming wildly: nothing is written before Save, and the last one counts.
        tab(0)
        host.choose(last.id.uuidString)
        wait(5) { !(self.control("fitZoom", NSSlider.self)?.isHiddenOrHasHiddenAncestor ?? true) }
        func written() -> Date? { (try? FileManager.default.attributesOfItem(atPath: VideoStore.fileURL.path))?[.modificationDate] as? Date }
        wait(1)
        let writtenBefore = written(), zooming = Date()
        for step in 0..<300 {
            autoreleasepool {
                if let slider = control("fitZoom", NSSlider.self) { slider.doubleValue = 1 + Double(step % 200) / 100; use(slider) }
                if step % 10 == 0 { wait(0.005) }
            }
        }
        let zoomTime = Date().timeIntervalSince(zooming)
        check(zoomTime < 3 && written() == writtenBefore, "stress: zoomed 300 times in \(String(format: "%.2f", zoomTime)) s, nothing written before Save")
        press("save")
        check(abs(saved.fit(last.id.uuidString, at: Place.all[0]).zoom - 1.99) < 0.001, "stress: the last zoom is kept (\(saved.fit(last.id.uuidString, at: Place.all[0]).zoom))")

        // The search window and the painting window, opened and closed again and again.
        settled()
        let sheetMemory = memory()
        for round in 0..<20 {
            autoreleasepool {
                host.search()
                host.search()
                if round % 2 == 0 { wait(0.03) }
                host.searchSheet?.window.contentView?.all(NSButton.self).first { $0.identifier?.rawValue == "searchDone" }.map(use)
                wait(0.03)
            }
        }
        wait(2) { self.window.attachedSheet == nil }
        check(window.attachedSheet == nil && host.searchSheet == nil, "stress: search opened and closed 20 times")
        for _ in 0..<8 {
            autoreleasepool {
                FrontEditor.open(URL(fileURLWithPath: last.path), video: last, clock: ClockStyle(), screen: CGSize(width: 1600, height: 1000), on: window) {}
                wait(0.15)
                FrontEditor.shown?.finishForTest(saving: false)
                wait(2) { FrontEditor.shown == nil }
            }
        }
        wait(2)
        check(window.attachedSheet == nil && memory() < sheetMemory + 300, "stress: painting closed while it still looks, 8 times (\(sheetMemory) → \(memory()) MB)")

        // Very many wallpapers at once.
        var many = before
        many.playlist = (0..<300).map { index in
            var item = videos[index % videos.count]
            item.id = UUID()
            item.name = "Many \(index).mp4"
            return item
        }
        many.selectedVideoID = many.playlist[0].id
        many.mode = .video
        VideoStore.shared.update { $0 = many }
        let built = Date()
        host.scheduleRefresh()
        host.reloadFromStore()
        tab(0)
        let buildTime = Date().timeIntervalSince(built)
        check(buildTime < 3, "stress: 300 wallpapers, the window is ready in \(String(format: "%.2f", buildTime)) s")
        if let lastCard = card(.video(many.playlist[299].id)) {
            lastClick = "stress: card 300"
            click(lastCard, "stress: the 300th wallpaper")
            press("save")
            wait(1)
            check(saved.selectedVideoID == many.playlist[299].id, "stress: the 300th wallpaper can be chosen")
        } else {
            check(false, "stress: the 300th wallpaper has a card")
        }
        let worstMany = stalls.filter { $0.key.hasPrefix("stress: card 300") || $0.key == "tab 0" }.max { $0.value < $1.value }
        check((worstMany?.value ?? 0) < 2000, "stress: 300 wallpapers stay smooth (\(Int(worstMany?.value ?? 0)) ms)")

        // "Show" pressed again and again when looking for a town: one question at a time.
        tab(0)
        Weather.searches = 0
        Weather.fakeSearch = true
        defer { Weather.fakeSearch = false }
        TownQuestion.ask(from: window.contentView!, nil) { _ in }
        wait(0.3)
        if let field = TownQuestion.shown?.contentViewController?.view.all(NSTextField.self).first(where: { $0.isEditable }),
           let show = TownQuestion.shown?.contentViewController?.view.all(NSButton.self).first(where: { $0.identifier?.rawValue == "townFind" }) {
            field.stringValue = "Utrecht"
            for _ in 0..<10 { show.performClick(nil) }
            check(Weather.searches <= 1, "stress: Show pressed 10 times, asked \(Weather.searches) time(s)")
        } else {
            check(false, "stress: the town question opens")
        }
        TownQuestion.shown?.close()

        // The window opened and closed again and again, also halfway through its pages.
        host.cancel()
        settled()
        let windowMemory = memory()
        for round in 0..<20 {
            autoreleasepool {
                window.performClose(nil)
                host.show(round % 3 == 0 ? .settings : nil)
                if round % 2 == 0 { wait(0.02) }
            }
        }
        wait(1)
        tab(0)
        check(window.isVisible && window.attachedSheet == nil && card(.video(saved.playlist[0].id)) != nil, "stress: window closed and opened 20 times, it works")
        settled()
        check(memory() < windowMemory + 150, "stress: opening the window again costs no memory each time (\(windowMemory) → \(memory()) MB)")

        VideoStore.shared.update { $0 = before }
        host.changeLook { $0.uiTheme = before.uiTheme }
        host.scheduleRefresh()
        wait(0.5)
        host.reloadFromStore()
    }

    /// Nothing may change on the lock screen while it is showing: that leaves it black.
    private func testHuntLock() {
        guard let system = SystemVideoController.forTest, system.isSupported, let video = saved.playlist.first(where: { !$0.isPhoto }) else { return check(false, "hunt lock: not possible here") }
        let before = saved, locked = system.isLocked, gaveUp = system.onGaveUp
        var times = 0
        system.onGaveUp = { times += 1; gaveUp?() }
        defer { system.isLocked = locked; system.onGaveUp = gaveUp }
        VideoStore.shared.update { $0.target = .both; $0.liveLockScreen = true; $0.useAsScreenSaver = false; $0.lockWallpaper = video.id.uuidString }
        host.scheduleRefresh()
        wait(40) { system.lockKey != nil && !system.isBusy }
        let key = system.lockKey
        check(key != nil, "hunt lock: a movie on the lock screen")

        system.isLocked = { true }
        VideoStore.shared.update { $0.liveLockScreen = false }
        host.scheduleRefresh()
        wait(1.5)
        check(system.lockKey == key, "hunt lock: switched off behind the lock screen changes nothing yet")
        system.isLocked = { false }
        PauseController.shared.onReturn?()
        wait(3) { system.lockKey == nil }
        check(system.lockKey == nil, "hunt lock: and it does once the screen is back")

        // Making the movie fails while locked, as when the Mac goes to sleep.
        let broken = WallpaperSharing.temporaryFile(named: "Broken.mov")
        defer { try? FileManager.default.removeItem(at: broken.deletingLastPathComponent()) }
        try? Data("nothing".utf8).write(to: broken)
        let item = VideoItem(path: broken.path, name: "Broken.mov")
        system.isLocked = { true }
        VideoStore.shared.update { $0.playlist.append(item); $0.liveLockScreen = true; $0.lockWallpaper = item.id.uuidString }
        host.scheduleRefresh()
        wait(2) { system.isBusy }
        wait(25) { !system.isBusy }
        check(!system.isBusy && times == 0 && system.isUnfinished, "hunt lock: does not give up behind the lock screen (\(times))")
        // Meanwhile the video is there again.
        try? FileManager.default.removeItem(at: broken)
        try? FileManager.default.copyItem(atPath: video.path, toPath: broken.path)
        system.isLocked = { false }
        PauseController.shared.onReturn?()
        wait(20) { system.lockKey != nil }
        check(system.lockKey?.contains("Broken.mov") == true, "hunt lock: tries again once the screen is back")
        VideoStore.shared.update { $0 = before }
        host.scheduleRefresh()
        host.reloadFromStore()
        wait(1)
    }

    /// Pausing holds a photo where it is; going on starts from there.
    private func testPauseKeepsPlace() {
        tab(0)
        click(card(.template("foto-forest")), "foto-forest")
        press("save")
        wait(4)
        func place() -> Double? { (desktop as? WallpaperView)?.movementForTest.map(Double.init) }
        guard let moving = place() else { return check(false, "photo on the desktop") }
        PauseController.shared.toggleUserPause()
        wait(0.5)
        let still = place() ?? 0
        wait(1.5)
        let later = place() ?? 0
        PauseController.shared.toggleUserPause()
        wait(0.2)
        let again = place() ?? 0
        check(abs(still - moving) < 3 && still == later, "pause holds the picture still (\(moving), \(still), \(later))")
        check(abs(again - later) < 3 && abs(moving - 1000) > 5, "and goes on from there (\(again))")
        wait(1)
        check(place() != again, "it moves again")
    }

    /// A moving GIF is added as a video that plays and loops; one picture is a photo.
    private func testGIF() {
        tab(0)
        let before = saved
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gif test \(getpid())")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func gif(_ name: String, frames: Int) -> URL {
            let url = dir.appendingPathComponent(name)
            let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames, nil)!
            CGImageDestinationSetProperties(output, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
            for index in 0..<frames {
                let context = CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.setFillColor(CGColor(red: CGFloat(index) / CGFloat(frames), green: 0.4, blue: 1 - CGFloat(index) / CGFloat(frames), alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
                context.setFillColor(.white)
                context.fill(CGRect(x: index * 8, y: 30, width: 20, height: 30))
                CGImageDestinationAddImage(output, context.makeImage()!, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.05]] as CFDictionary)
            }
            CGImageDestinationFinalize(output)
            return url
        }
        host.importVideos([gif("Dancing cat.gif", frames: 20)])
        wait(10) { self.host.pickedVideo?.title == "Dancing cat" }
        guard let added = host.pickedVideo, added.title == "Dancing cat" else { return check(false, "GIF added") }
        var seconds = 0.0, size = CGSize.zero, loaded = false
        Task { @MainActor in
            let asset = AVURLAsset(url: URL(fileURLWithPath: added.path))
            seconds = (try? await asset.load(.duration))?.seconds ?? 0
            if let track = try? await asset.loadTracks(withMediaType: .video).first { size = (try? await track.load(.naturalSize)) ?? .zero }
            loaded = true
        }
        wait(5) { loaded }
        check(!added.isPhoto && added.path.hasSuffix(".mov") && seconds >= 6 && seconds < 7.5,
              "GIF became a video of \(String(format: "%.1f", seconds)) s")
        check(size.width >= 600 && Int(size.width) % 2 == 0 && Int(size.height) % 2 == 0, "small GIF made larger: \(size)")
        wait(4) { self.window.contentView?.all(VideoWallpaperView.self).contains { $0.diagnosticState()["playback"] as? String == "playing" } == true }
        check(window.contentView?.all(VideoWallpaperView.self).contains { $0.diagnosticState()["playback"] as? String == "playing" } == true, "GIF plays in the preview")
        host.importVideos([gif("Still.gif", frames: 1)])
        wait(5) { self.host.pickedVideo?.title == "Still" }
        check(host.pickedVideo?.isPhoto == true, "a GIF of one picture is a photo")
        host.cancel()
        for item in saved.playlist where !before.playlist.contains(where: { $0.id == item.id }) { host.remove(item) }
        wait(1)
        check(saved.playlist.map(\.id) == before.playlist.map(\.id), "GIF test cleaned up")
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
        host.show(.wallpaper)
        testQuitWithQuestion(other)
    }

    /// A question on the window never holds up shutting down, and quitting then never throws changes away.
    private func testQuitWithQuestion(_ other: String) {
        wait(1) { self.window.isVisible }
        let item = saved.playlist.first
        let sheets: [(String, () -> Void)] = [
            ("search", { self.host.search() }), ("paste", { self.host.askForShareText() }), ("open file", { self.host.choosePackage() }),
            ("add files", { self.host.chooseFiles() }), ("save file", { self.host.savePackage() }),
            ("rename", { item.map { self.host.askToRename($0.id) } }), ("remove", { item.map { self.host.askToRemove($0) } }),
            ("unsaved", { self.window.performClose(nil) })
        ]
        for (name, open) in sheets {
            click(card(.template(other)), other)
            open()
            wait(3) { self.window.attachedSheet != nil }
            guard let sheet = window.attachedSheet else { check(false, "quit: \(name) opens"); continue }
            check(!sheet.preventsApplicationTerminationWhenModal, "quit: \(name) does not hold up shutting down")
            var went = false
            host.confirmChanges { went = true }
            wait(0.3)
            check(!went && host.hasChanges && window.attachedSheet === sheet, "quit: changes stay while \(name) is open")
            if name == "search" { sheet.contentView?.all(NSButton.self).first { $0.identifier?.rawValue == "searchDone" }?.performClick(nil) } else if let panel = sheet as? NSSavePanel { panel.cancel(nil) } else { window.endSheet(sheet, returnCode: .cancel) }
            wait(3) { self.window.attachedSheet == nil }
            check(window.attachedSheet == nil, "quit: \(name) closes")
            host.cancel()
        }
        // In the Dock with changes: quitting asks too, and Cancel keeps them.
        click(card(.template(other)), other)
        window.miniaturize(nil)
        wait(3) { self.window.isMiniaturized }
        check(window.isMiniaturized && NSApp.delegate?.applicationShouldTerminate?(NSApp) == .terminateCancel, "quit: asks with the window in the Dock")
        wait(4) { self.window.attachedSheet != nil }
        check(window.attachedSheet != nil && !window.isMiniaturized && host.hasChanges, "quit: the window comes back with the question")
        window.attachedSheet.map { window.endSheet($0, returnCode: .alertThirdButtonReturn) }
        wait(3) { self.window.attachedSheet == nil }
        check(host.hasChanges, "quit: Cancel keeps the changes")
        // An update that is ready while something is not saved yet waits for an answer.
        let release = Updater.Release(version: "99.0", download: AppInfo.releasesPage, digest: "")
        MainActor.assumeIsolated { (NSApp.delegate as? AppDelegate)?.installedForTest(release) }
        wait(3) { self.window.attachedSheet != nil }
        check(window.attachedSheet != nil && host.hasChanges && Updater.state == .newer(release), "quit: a finished update asks about the changes first")
        window.attachedSheet.map { window.endSheet($0, returnCode: .alertThirdButtonReturn) }
        wait(3) { self.window.attachedSheet == nil }
        check(host.hasChanges && host.diagnostics["status"] as? String == L("The new version is ready. It starts when you quit Velieko and open it again."), "quit: Cancel keeps the changes, and it says when the new version starts")
        host.cancel()
    }
}

/// Answers instead of api.github.com, so the test sends nothing.
private final class UpdateAnswer: URLProtocol {
    static var version: String?
    static var asked = 0
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "api.github.com" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            Self.asked += 1
            let answer = Self.version.map { version -> [String: Any] in
                ["tag_name": "v\(version)", "assets": [["name": "Velieko.dmg", "digest": "sha256:" + String(repeating: "a", count: 64),
                    "browser_download_url": "https://github.com/\(AppInfo.repository)/releases/download/v\(version)/Velieko.dmg"]]]
            }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: answer == nil ? 500 : 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            if let answer { client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: answer)) }
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() {}
}
#endif
