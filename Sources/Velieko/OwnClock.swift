import Foundation

/// Every wallpaper can have a clock of its own: that is how it starts. With the switch next to the clock turned off
/// it shows the shared one (`clock`), as do wallpapers whose clock was never changed.
extension WallpaperSettings {
    private func clockKey(_ choice: String) -> String { choice == "animated" ? Choice.template(templateID) : choice }

    #if DEBUG
    /// As if the switch is off for every wallpaper: for tests that go from one wallpaper to another with the same clock.
    static var allShareForTest = false
    #endif

    func hasOwnClock(_ choice: String) -> Bool {
        #if DEBUG
        if Self.allShareForTest { return false }
        #endif
        return !sharesClock.contains(clockKey(choice))
    }

    /// Its own clock is kept while it is off, so turning it on again brings it back.
    /// Is there no shared clock yet, then the one you see becomes it: turning the switch off never makes a clock
    /// disappear. Turned on again before saving, the shared one is as it was (`saved`).
    mutating func setOwnClock(_ isOwn: Bool, for choice: String, saved: WallpaperSettings) {
        let key = clockKey(choice)
        if isOwn {
            sharesClock.remove(key)
            if sharesClock.isEmpty, !saved.clock.isOn, clock == ownClocks[key] { clock = saved.clock }
        } else {
            if !clock.isOn { clock = self[clock: choice] }
            sharesClock.insert(key)
        }
    }

    /// The clock on a wallpaper. Changing it changes only that wallpaper, or the shared clock when it uses that.
    subscript(clock choice: String) -> ClockStyle {
        get { hasOwnClock(choice) ? ownClocks[clockKey(choice)] ?? clock : clock }
        set {
            guard newValue != self[clock: choice] else { return }
            if hasOwnClock(choice) { ownClocks[clockKey(choice)] = newValue } else { clock = newValue }
        }
    }

    func clock(on screen: WallpaperScreen) -> ClockStyle { self[clock: choice(at: .screen(screen.key)) ?? mainChoice] }

    mutating func forgetClock(of choice: String) {
        ownClocks[choice] = nil
        sharesClock.remove(choice)
    }

    /// Only what was changed in Widiko meanwhile; what is being edited here stays.
    mutating func followClocks(from saved: WallpaperSettings, since base: WallpaperSettings) {
        if clock == base.clock { clock = saved.clock }
        for choice in Set(saved.ownClocks.keys).union(base.ownClocks.keys) where ownClocks[choice] == base.ownClocks[choice] {
            ownClocks[choice] = saved.ownClocks[choice]
        }
    }

    /// Two clocks that are off look the same.
    func hasSameClocks(as other: WallpaperSettings) -> Bool {
        func same(_ a: ClockStyle, _ b: ClockStyle) -> Bool { a == b || (!a.isOn && !b.isOn) }
        return sharesClock == other.sharesClock && same(clock, other.clock)
            && Set(ownClocks.keys).union(other.ownClocks.keys).allSatisfy { same(self[clock: $0], other[clock: $0]) }
    }
}
