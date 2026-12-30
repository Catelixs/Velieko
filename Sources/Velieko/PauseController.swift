import AppKit
import CoreAudio
import CoreGraphics
import IOKit.ps

/// A live wallpaper view that can freeze and resume its animation.
protocol PausableWallpaper: AnyObject {
    func setPaused(_ paused: Bool)
}

/// Decides whether the live wallpaper should pause or be silent right now: the
/// user's own pause, or the reaction chosen for each `Situation`.
final class PauseController {
    static let shared = PauseController()

    private(set) var isPaused = false
    private(set) var reason = ""
    /// Keeps moving, without sound.
    private(set) var isMuted = false
    /// "Save battery" on battery or in Low Power Mode, or the Mac is hot:
    /// the lightest profile is used.
    private(set) var isSaving = false
    /// The Mac is too warm: lighter, whatever the reactions say.
    private(set) var isHot = false

    /// The quality to use right now.
    var quality: Quality {
        let chosen = VideoStore.shared.settings.quality
        guard isSaving else { return chosen }
        let light = Quality.Profile.battery.quality
        func lowest(_ a: Int, _ b: Int) -> Int { a == 0 ? b : min(a, b) }
        return Quality(height: lowest(chosen.height, light.height), fps: lowest(chosen.fps, light.fps))
    }

    /// True when the user pressed the pause hotkey / button.
    private(set) var isUserPaused = false

    /// Set when the user resumes while an automatic rule would otherwise pause;
    /// lets the wallpaper play until that rule clears.
    private var forcePlay = false

    /// Called whenever the paused state or the reason changes.
    var onChange: ((Bool, String) -> Void)?

    /// Called when the screen is back: after sleep, the lock screen or the screen saver.
    var onReturn: (() -> Void)?

    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private(set) var screenLocked = false { didSet { if screenLocked { coveredSince = Date() } } }
    private var saverRuns = false { didSet { if saverRuns { coveredSince = Date() } } }
    /// The display itself is off.
    private var displaySleeps = false { didSet { if displaySleeps { coveredSince = Date() } } }
    private var coveredSince = Date.distantPast
    private var isLockTest = false
    /// The lock screen or the screen saver is showing.
    var isCovered: Bool { screenLocked || saverRuns }
    private var lastNotified: String?
    private var batteryCache: (value: Bool, at: Date)?

    private init() {}

    func start() {
        screenLocked = Self.isSessionLocked

        #if DEBUG
        // `--simulate-lock <file>`: behave as if the lock screen is showing until the file exists.
        if let i = CommandLine.arguments.firstIndex(of: "--simulate-lock"), i + 1 < CommandLine.arguments.count {
            let key = CommandLine.arguments[i + 1]
            screenLocked = true
            isLockTest = true
            Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] timer in
                guard FileManager.default.fileExists(atPath: key) else { return }
                timer.invalidate()
                self?.screenLocked = false
                self?.refresh(force: true)
                self?.onReturn?()
            }
        }
        #endif
        let distributed = DistributedNotificationCenter.default()
        observers.append(distributed.addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in
            self?.screenLocked = true
            self?.refresh(force: true)
        })
        observers.append(distributed.addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { [weak self] _ in
            self?.screenLocked = false
            self?.saverRuns = false
            self?.displaySleeps = false
            self?.refresh(force: true)
            self?.onReturn?()
        })
        observers.append(distributed.addObserver(
            forName: NSNotification.Name("com.apple.screensaver.didstart"), object: nil, queue: .main
        ) { [weak self] _ in self?.saverRuns = true })
        observers.append(distributed.addObserver(
            forName: NSNotification.Name("com.apple.screensaver.didstop"), object: nil, queue: .main
        ) { [weak self] _ in
            self?.saverRuns = false
            self?.refresh(force: true)
            self?.onReturn?()
        })

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.accessibilityDisplayOptionsDidChangeNotification
        ] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refresh(force: true)
            })
        }
        observers.append(workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.displaySleeps = true
            self?.refresh(force: true)
        })
        // Another user takes over the Mac: nobody sees or should hear this one.
        observers.append(workspace.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screenLocked = true
            self?.refresh(force: true)
        })
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                if name != NSWorkspace.didWakeNotification { self.displaySleeps = false }
                if name == NSWorkspace.sessionDidBecomeActiveNotification { self.screenLocked = Self.isSessionLocked }
                self.refresh(force: true)
                self.onReturn?()
            })
        }

        // Low Power Mode and heat: macOS says when they change, so no timer is needed.
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refresh(force: true)
            })
        }

        refresh(force: true)
    }

    /// Low Power Mode is on in macOS.
    static var isLowPower: Bool {
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["VELIEKO_LOW_POWER"] { return test == "1" }
        #endif
        return ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    /// "Reduce motion" is on in macOS (System Settings › Accessibility).
    static var isMotionReduced: Bool {
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["VELIEKO_LESS_MOTION"] { return test == "1" }
        #endif
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// The Mac is getting too warm.
    static var macIsHot: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["VELIEKO_HOT"] != nil { return true }
        #endif
        let state = ProcessInfo.processInfo.thermalState
        return state == .serious || state == .critical
    }

    private static var isSessionLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    /// macOS tells when the screen locks, sleeps and comes back. Should such a
    /// message ever get lost, the wallpaper would stand still for good, so what
    /// was heard a while ago is checked.
    private func checkCover() {
        guard screenLocked || saverRuns || displaySleeps, !isLockTest, Date().timeIntervalSince(coveredSince) > 10 else { return }
        let locked = Self.isSessionLocked || (CGSessionCopyCurrentDictionary() as? [String: Any])?[kCGSessionOnConsoleKey] as? Bool == false
        let asleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        let was = (screenLocked, saverRuns, displaySleeps)
        if screenLocked, !locked { screenLocked = false }
        if displaySleeps, !asleep { displaySleeps = false }
        // Any key or movement ends the screen saver.
        if saverRuns, !locked, !asleep, Self.idleSeconds() < 5 { saverRuns = false }
        if was != (screenLocked, saverRuns, displaySleeps) { DispatchQueue.main.async { [weak self] in self?.onReturn?() } }
    }

    /// Polling is only needed for rules that cannot be event-driven. When all
    /// of them are switched off, no timer runs at all (zero idle wakeups).
    private func syncTimer() {
        let s = VideoStore.shared.settings
        let pollingNeeded = [.battery, .fullScreen, .away, .otherSound].contains { (s[$0] as Reaction) != .keep }
        if pollingNeeded || isCovered || displaySleeps {
            guard timer == nil else { return }
            // 3 s with 1 s tolerance keeps wakeups low while still reacting
            // quickly to a fullscreen app appearing.
            let t = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
                self?.refresh()
            }
            t.tolerance = 1.0
            timer = t
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    func toggleUserPause() {
        if isPaused {
            if isUserPaused {
                isUserPaused = false
            } else {
                // Resume even though an automatic rule (battery/fullscreen/…) applies.
                isUserPaused = false
                forcePlay = true
            }
        } else {
            isUserPaused = true
            forcePlay = false
        }
        refresh(force: true)
    }

    /// Re-evaluates the pause conditions and notifies when something changed.
    func refresh(force: Bool = false) {
        checkCover()
        syncTimer()
        let settings = VideoStore.shared.settings
        // Only situations with a reaction are checked, so the rest costs nothing.
        let rules = Self.matching(settings.appRules)
        // The rule for the app in front replaces the general ones about other apps.
        let general: [Situation] = rules.contains { $0.action.isInUse } ? [.battery, .lowPower, .locked, .away, .lessMotion] : Situation.allCases
        let active = general.filter { settings[$0] != .keep && applies($0, fresh: force) }
        let autoReason = rules.first { $0.action.reaction == .pause }.map { $0.action.isInUse ? L("%@ in use", $0.name) : L("%@ is open", $0.name) }
            ?? active.first { settings[$0] == .pause }.map(reason(for:)) ?? ""
        let autoPaused = !autoReason.isEmpty
        isMuted = active.contains { settings[$0] == .mute } || rules.contains { $0.action.reaction == .mute }
        isHot = Self.macIsHot
        isSaving = active.contains { settings[$0] == .save } || isHot

        // Once the automatic rule no longer applies, drop the manual override.
        if forcePlay && !autoPaused {
            forcePlay = false
        }

        var paused = false
        var cause = ""
        if isUserPaused {
            paused = true
            cause = L("by you")
        } else if autoPaused && !forcePlay {
            paused = true
            cause = autoReason
        } else if displaySleeps, settings[.locked] != .keep {
            paused = true
            cause = Situation.away.reason
        }

        isPaused = paused
        reason = cause

        let stateKey = "\(paused)|\(cause)|\(isMuted)|\(isSaving)|\(isHot)"
        guard force || stateKey != lastNotified else { return }
        lastNotified = stateKey
        onChange?(paused, cause)
    }

    // MARK: - Conditions

    private func applies(_ situation: Situation, fresh: Bool) -> Bool {
        switch situation {
        case .otherApp: return Self.isOtherAppInUse
        case .otherSound: return otherSound.isPlaying()
        case .fullScreen:
            screenFiller = Self.screenFiller()
            return screenFiller != nil
        case .battery: return isOnBattery(fresh: fresh)
        case .lowPower: return Self.isLowPower
        case .locked: return screenLocked
        case .away: return Self.idleSeconds() > 600
        case .lessMotion: return Self.isMotionReduced
        }
    }

    /// The rules that count now.
    private static func matching(_ rules: [AppRule]) -> [AppRule] {
        guard !rules.isEmpty else { return [] }
        let front = NSWorkspace.shared.frontmostApplication.flatMap(AppRule.id)
        let open = rules.contains { !$0.action.isInUse } ? Set(NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }.compactMap(AppRule.id)) : []
        return rules.filter { $0.action.isInUse ? $0.app == front : open.contains($0.app) }
    }

    private let otherSound = OtherSound()

    /// Finder is in front when you click the desktop, so that does not count.
    private static var isOtherAppInUse: Bool {
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        return app.processIdentifier != ProcessInfo.processInfo.processIdentifier
            && app.bundleIdentifier != "com.apple.finder" && app.bundleIdentifier != "com.apple.loginwindow"
    }

    private func isOnBattery(fresh: Bool) -> Bool {
        let now = Date()
        if !fresh, let cached = batteryCache, now.timeIntervalSince(cached.at) < 10 {
            return cached.value
        }
        let value = Self.isOnBattery()
        batteryCache = (value, now)
        return value
    }

    private static func isOnBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return false
        }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let state = description[kIOPSPowerSourceStateKey] as? String else { continue }
            if state == kIOPSBatteryPowerValue { return true }
            if state == kIOPSACPowerValue { return false }
        }
        return false
    }

    private static func idleSeconds() -> TimeInterval {
        guard let anyEvent = CGEventType(rawValue: UInt32.max) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyEvent)
    }

    /// True when normal windows of other apps cover every screen: full screen, or
    /// as large as the menu bar and Dock allow. With a second screen the
    /// wallpaper can still be seen there, so it keeps playing.
    /// The app that filled a screen at the last check, to say which one pauses the wallpaper.
    private var screenFiller: String?

    /// "Safari fills the screen" instead of "app fills the screen", so you know what to close.
    private func reason(for situation: Situation) -> String {
        if situation == .fullScreen, let name = screenFiller.map(Self.shownName), !name.isEmpty { return L("%@ fills the screen", name) }
        return situation.reason
    }

    /// An app chooses its own name: without invisible characters that turn the text around, and not too long.
    static func shownName(_ name: String) -> String {
        let kept = name.unicodeScalars.filter { $0.properties.generalCategory != .format && !CharacterSet.controlCharacters.contains($0) }
        let text = String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.count > 40 ? String(text.prefix(39)) + "…" : text
    }

    /// The name of the app whose window fills a screen, or nil.
    private static func screenFiller() -> String? {
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return nil }

        let myPID = ProcessInfo.processInfo.processIdentifier
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        let screenRects: [CGRect] = NSScreen.screens.map { screen in
            let f = screen.visibleFrame
            return CGRect(x: f.minX, y: mainHeight - f.maxY, width: f.width, height: f.height)
        }

        var free = screenRects
        var filler: String?
        guard !free.isEmpty else { return nil }
        for window in list {
            guard let layer = window[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            if let pid = window[kCGWindowOwnerPID as String] as? Int32, pid == myPID { continue }
            if let alpha = window[kCGWindowAlpha as String] as? Double, alpha <= 0.01 { continue }
            let owner = window[kCGWindowOwnerName as String] as? String ?? ""
            if owner == "Dock" || owner == "Window Server" || owner == "Wallpaper" { continue }
            guard let boundsInfo = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo as CFDictionary) else { continue }
            let before = free.count
            free.removeAll { bounds.insetBy(dx: -8, dy: -8).contains($0) }
            if free.count < before { filler = owner }
            if free.isEmpty { return filler }
        }
        return nil
    }
}

/// Knows whether another app is playing sound. Needs macOS 14.2; it only asks
/// macOS which apps play, it never listens to the sound itself.
final class OtherSound {
    static var isSupported: Bool { if #available(macOS 14.2, *) { return true } else { return false } }

    /// macOS itself: alert sounds, Siri and the like.
    private static let ignored: Set<String> = [AppInfo.bundleID, "com.apple.systemsoundserverd", "com.apple.audio.SystemSoundServer-OSX", "com.apple.CoreSpeech", "com.apple.controlcenter"]
    private var last: (playing: Bool, shown: Bool, at: Date) = (false, false, .distantPast)

    /// A short beep is not enough: it has to be heard twice in a row.
    func isPlaying() -> Bool {
        guard Date().timeIntervalSince(last.at) > 0.8 else { return last.shown }
        let playing = Self.anyAppPlays()
        last = (playing, playing && last.playing, Date())
        return last.shown
    }

    private static func anyAppPlays() -> Bool {
        guard #available(macOS 14.2, *) else { return false }
        func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
            AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        }
        func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
            var address = address(selector), value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : 0
        }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var list = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr, size > 0 else { return false }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &list, 0, nil, &size, &objects) == noErr else { return false }
        let own = UInt32(ProcessInfo.processInfo.processIdentifier)
        return objects.contains { object in
            guard number(object, kAudioProcessPropertyIsRunningOutput) != 0, number(object, kAudioProcessPropertyPID) != own else { return false }
            var address = address(kAudioProcessPropertyBundleID), name: Unmanaged<CFString>?, size = UInt32(MemoryLayout<CFString?>.size)
            guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &name) == noErr, let name else { return true }
            return !ignored.contains(name.takeRetainedValue() as String)
        }
    }
}
