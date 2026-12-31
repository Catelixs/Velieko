import AppKit
import AVFoundation

/// Borderless windows pinned to the desktop level, one per screen.
/// Respects per-display assignments, templates, day/night colours and smart pause.
final class DesktopWindowController {
    private var windows: [NSWindow] = []
    /// The wallpaper before, kept until the new one has its first picture.
    private var leaving: [NSWindow] = []
    /// Goes up with every switch, so only the newest one decides when the old wallpaper goes.
    private var switches = 0
    #if DEBUG
    /// Called right after a switch, while both wallpapers are there. For the self-test.
    static var switchedForTest: (() -> Void)?
    #endif
    static let leavingID = NSUserInterfaceItemIdentifier("VeliekoLeaving")
    private(set) var isVisible = true
    private var lastSignature: String?
    private var onProblem: ((String?) -> Void)?
    /// The preview in the window is making sound: keep the desktop quiet meanwhile.
    var isPreviewAudible = false {
        didSet { if isPreviewAudible != oldValue { refresh() } }
    }
    private var isSilent: Bool { VideoStore.shared.settings.muted || isPreviewAudible || PauseController.shared.isMuted }
    /// Videos that stopped working: tried once more, then replaced by the
    /// animated wallpaper until another choice is made or the Mac wakes.
    private var failures: [String: Int] = [:]
    private var check: DispatchWorkItem?
    private(set) var recoveries = 0

    func setProblemHandler(_ handler: @escaping (String?) -> Void) {
        onProblem = handler
    }

    func show() {
        isVisible = true
        if lastSignature == nil {
            rebuild()
        }
        guard VideoStore.shared.settings.onDesktop else { return }
        for window in windows {
            // Behind the wallpaper before while that one waits: a new video is black until its first picture.
            if let before = leaving.first(where: { $0.isVisible }) { window.order(.below, relativeTo: before.windowNumber) } else { window.orderFrontRegardless() }
        }
        setPaused(PauseController.shared.isPaused)
    }

    func hide() {
        for window in windows {
            window.orderOut(nil)
        }
        // The wallpaper before may still be waiting for the new one.
        closeLeaving()
        isVisible = false
        // Out of sight is also out of earshot, and costs nothing.
        setPaused(true)
    }

    private static func haveFirstPicture(_ windows: [NSWindow]) -> Bool {
        windows.allSatisfy { ($0.contentView as? VideoWallpaperView)?.hasFirstPicture ?? true }
    }

    private func closeLeaving() {
        leaving.forEach { $0.close() }
        leaving = []
    }

    /// Picking a wallpaper always makes it visible again after "verberg".
    func unhide() { isVisible = true }

    #if DEBUG
    var areWindowsShownForTest: Bool { !windows.isEmpty && windows.allSatisfy(\.isVisible) }
    #endif

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    /// Applies the smart-pause state to every wallpaper view.
    func setPaused(_ paused: Bool) {
        let paused = paused || !isVisible
        for window in windows {
            (window.contentView as? PausableWallpaper)?.setPaused(paused)
        }
    }

    /// Called after settings change so the wallpaper reflects them immediately.
    /// When nothing that affects the wallpaper changed (for example only a
    /// pause rule or an unrelated setting) the existing windows and players
    /// are kept alive, which avoids needless restarts and CPU/GPU work.
    func refresh() {
        let settings = VideoStore.shared.settings
        let signature = Self.signature(for: settings)
        if signature == lastSignature {
            var heard = Set<UUID>()
            for (window, screen) in zip(windows, Self.screens(settings)) {
                guard let item = settings.content(for: screen).movie else { continue }
                (window.contentView as? VideoWallpaperView)?.update(muted: !heard.insert(item.id).inserted || isSilent, volume: item.volume, speed: item.speed)
            }
            showClock()
            // Hidden before, and shown again because something was saved.
            if isVisible { windows.filter { !$0.isVisible }.forEach { $0.orderFrontRegardless() } }
            setPaused(PauseController.shared.isPaused)
            return
        }
        failures.removeAll()
        rebuild()
    }

    /// The screen is back after sleep, the lock screen or the screen saver: makes
    /// sure the videos really move again, and starts them anew when they do not.
    func recover() {
        // What went wrong while the Mac slept says nothing about the video.
        if !failures.isEmpty {
            failures.removeAll()
            rebuild()
        }
        checkPlaying(triesLeft: 3)
    }

    private func checkPlaying(triesLeft: Int) {
        check?.cancel()
        guard triesLeft > 0 else { return }
        after(1.5) { [weak self] in
            guard let self else { return }
            let before = self.windows.map { ($0.contentView as? VideoWallpaperView)?.position }
            let built = self.windows
            // Not a whole second: a video of one second is back where it was then.
            self.after(0.73) { [weak self] in
                // Built again or paused meanwhile: that is already a fresh start.
                guard let self, self.windows == built else { return }
                let stuck = zip(built, before).contains { window, position in
                    guard let position, let view = window.contentView as? VideoWallpaperView else { return false }
                    return view.isStuck(since: position)
                }
                guard stuck else { return }
                NSLog("The wallpaper stood still after the screen came back; starting it again")
                self.recoveries += 1
                self.rebuild()
                self.checkPlaying(triesLeft: triesLeft - 1)
            }
        }
    }

    private func after(_ seconds: Double, _ body: @escaping () -> Void) {
        let item = DispatchWorkItem { [weak self] in
            // It holds on to the windows it looked at, and so to their videos.
            self?.check = nil
            body()
        }
        check = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    /// Diagnostic snapshot of each wallpaper window (used by `--diagnostics`).
    func diagnostics() -> [[String: Any]] {
        windows.map { window in
            var info: [String: Any] = [
                "windowVisible": window.isVisible,
                "windowFrame": NSStringFromRect(window.frame)
            ]
            if let view = window.contentView as? VideoWallpaperView {
                info.merge(view.diagnosticState()) { _, new in new }
            } else if let view = window.contentView as? WallpaperView {
                info.merge(view.diagnosticState()) { _, new in new }
            } else {
                info["kind"] = "unknown"
            }
            return info
        }
    }

    private func videoFailed(_ item: VideoItem, _ file: URL) {
        // The lighter copy may be damaged: then the original gets its turn first.
        if file.path == item.path || !VideoOptimizer.shared.discard(file) { failures[item.path, default: 0] += 1 }
        // Only the kind of file: the name of someone's own video stays out of the system log.
        NSLog("Video could not be played (%d): a .%@ file", failures[item.path] ?? 0, (item.name as NSString).pathExtension)
        let signature = lastSignature
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.lastSignature == signature else { return }
            self.rebuild()
        }
    }

    private func showClock() {
        let settings = VideoStore.shared.settings
        for (window, screen) in zip(windows, Self.screens(settings)) { (window.contentView as? ClockWallpaper)?.show(clock: settings.clock(on: screen)) }
    }

    // MARK: - Building windows

    private func rebuild() {
        let settings = VideoStore.shared.settings
        let wasVisible = isVisible
        // Switching fast: what was still waiting to leave goes now, so old players never pile up.
        // Except when the one in between has no picture yet: then that one goes, and what can still be seen stays.
        switches += 1
        if wasVisible, settings.onDesktop, !leaving.isEmpty, !Self.haveFirstPicture(windows) {
            windows.forEach { ($0.contentView as? PausableWallpaper)?.setPaused(true) }
            windows.forEach { $0.close() }
            windows = leaving
            leaving = []
        } else {
            closeLeaving()
        }
        let old = windows
        windows.removeAll()
        guard wasVisible else {
            // Hidden: nothing is made now; showing it again builds it. A window that is
            // made but never shown is kept by AppKit, with its video, until the app quits.
            lastSignature = nil
            old.forEach { ($0.contentView as? PausableWallpaper)?.setPaused(true) }
            old.forEach { $0.close() }
            return
        }
        lastSignature = Self.signature(for: settings)
        createWindows()
        // Lock-screen-only mode: no desktop overlay; the static picture is set separately.
        if wasVisible && settings.onDesktop {
            // The old wallpaper stays in front until the new one has drawn its first frame, so switching
            // does not flash. A video can need longer: then until its first picture is there (at most 2 seconds).
            let new = windows, mine = switches
            leaving = old
            old.forEach { $0.identifier = Self.leavingID }
            show()
            #if DEBUG
            Self.switchedForTest?()
            #endif
            old.forEach { ($0.contentView as? PausableWallpaper)?.setPaused(true) }
            func closeOld(after tries: Int) {
                guard mine == self.switches, !self.leaving.isEmpty else { return } // a newer switch decides, or it is hidden
                guard (Self.haveFirstPicture(new) && tries >= 2) || tries >= 20 else {
                    return DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { closeOld(after: tries + 1) }
                }
                self.closeLeaving()
            }
            closeOld(after: 0)
        } else {
            setPaused(PauseController.shared.isPaused)
            old.forEach { ($0.contentView as? PausableWallpaper)?.setPaused(true) }
            // Closed, not only out of sight, so AppKit lets go of them and their videos.
            old.forEach { $0.close() }
        }
    }

    private static func screens(_ settings: WallpaperSettings) -> [WallpaperScreen] { WallpaperScreen.all.filter(settings.shows) }

    /// Compact fingerprint of everything that determines the desktop windows.
    private static func signature(for settings: WallpaperSettings) -> String {
        var parts: [String] = [
            "target=\(settings.target.rawValue)",
            "effects=\(PauseController.shared.quality.effectRate)"
        ]
        for screen in screens(settings) {
            let frame = screen.frame
            var line = "screen=\(screen.key):\(Int(frame.minX)),\(Int(frame.minY)),\(Int(frame.width)),\(Int(frame.height))"
            let resolved = settings.content(for: screen)
            if let item = resolved.movie {
                line += "|video=\(item.id.uuidString)|\(VideoOptimizer.shared.file(for: item, quality: PauseController.shared.quality).path)|\(item.trimStart)|\(item.trimEnd)|\(item.followsFigure)\(resolved.fit.key)"
            } else {
                line += "|animated|\(Self.key(of: resolved.drawn))"
            }
            parts.append(line)
        }
        return parts.joined(separator: "\n")
    }

    private static func key(of drawn: WallpaperTemplate) -> String { "\(drawn.id)|\(drawn.animation.rawValue)|\(drawn.amount)|\(drawn.zooms)|\(drawn.depth)\(drawn.hasPicture ? drawn.fit.key : "")" }

    private func createWindows() {
        let settings = VideoStore.shared.settings
        let paused = PauseController.shared.isPaused
        // The same video on two screens is heard once.
        var heard = Set<UUID>()
        var problem: String?

        for screen in Self.screens(settings) {
            let frame = screen.frame
            let window = NSWindow(
                contentRect: frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )

            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            window.isOpaque = true
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.backgroundColor = .black
            window.isReleasedWhenClosed = false
            window.setFrame(frame, display: true)

            let contentFrame = NSRect(origin: .zero, size: frame.size)
            let resolved = settings.content(for: screen)

            if let item = resolved.movie, failures[item.path, default: 0] < 2 {
                let url = VideoOptimizer.shared.file(for: item, quality: PauseController.shared.quality)
                let videoView = VideoWallpaperView(
                    fileURL: url,
                    original: URL(fileURLWithPath: item.path),
                    trimStart: item.trimStart,
                    trimEnd: item.trimEnd,
                    muted: !heard.insert(item.id).inserted || isSilent,
                    volume: item.volume,
                    speed: item.speed,
                    fit: resolved.fit,
                    followsFigure: item.followsFigure,
                    frame: contentFrame
                )
                videoView.autoresizingMask = [.width, .height]
                videoView.onFailed = { [weak self] in self?.videoFailed(item, url) }
                videoView.setPaused(paused)
                window.contentView = videoView
            } else {
                let animatedView = WallpaperView(
                    frame: contentFrame,
                    template: resolved.drawn
                )
                animatedView.autoresizingMask = [.width, .height]
                animatedView.setPaused(paused)
                window.contentView = animatedView
                if let item = resolved.video, !(item.isPhoto && item.fileExists) {
                    problem = failures[item.path] == nil
                        ? L("File not found: %@", item.title)
                        : L("This video doesn't play, so you see a template for now: %@", item.title)
                }
            }

            windows.append(window)
        }
        showClock()
        onProblem?(problem)
    }
}
