import AppKit

/// Works together with Widiko, the app for widgets: the clock stays clear of them. Only this Mac is involved,
/// and Widiko only tells where its widgets are, not what is in them.
enum Widiko {
    static let bundleID = "io.github.catelixs.widiko"
    /// Widiko asks whether this Velieko lets it change the clock, and Velieko answers.
    static let ask = Notification.Name("io.github.catelixs.velieko.clock.ask")
    static let ready = Notification.Name("io.github.catelixs.velieko.clock.ready")
    /// The settings of the clock that are different now, as JSON in `patch`; `isLast` when someone let go of the mouse.
    static let change = Notification.Name("io.github.catelixs.velieko.clock.change")

    /// Nil in daily use. A Velieko in a test home only listens to tests with the same name.
    static let partner = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"]
    static func isForUs(_ note: Notification) -> Bool { note.object as? String == partner }

    static func answer() { DistributedNotificationCenter.default().postNotificationName(ready, object: partner, userInfo: nil, deliverImmediately: true) }

    /// Only what is in the patch changes. Everything goes through the checks for a damaged file, so nonsense does no harm.
    static func clock(_ clock: ClockStyle, with patch: String) -> ClockStyle? {
        guard patch.utf8.count < 10_000, let changes = (try? JSONSerialization.jsonObject(with: Data(patch.utf8))) as? [String: Any],
              let data = try? JSONEncoder().encode(clock), var all = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        // The town is only chosen in Velieko itself: another program must never make Velieko ask the weather somewhere.
        for (key, value) in changes where key != "town" { all[key] = value is NSNull ? nil : value }
        return (try? JSONSerialization.data(withJSONObject: all)).flatMap { try? JSONDecoder().decode(ClockStyle.self, from: $0) }
    }

    private struct Places: Decodable { let version: Int, screens: [String: [[Double]]] }

    static func areas(in file: URL, on keys: Set<String>) -> [CGRect] {
        guard let data = try? Data(contentsOf: file), let places = try? JSONDecoder().decode(Places.self, from: data), places.version == 1 else { return [] }
        let screen = CGRect(x: 0, y: 0, width: 1, height: 1)
        return places.screens.filter { keys.contains($0.key) }.sorted { $0.key < $1.key }.flatMap(\.value).filter { $0.count == 4 && $0.allSatisfy(\.isFinite) }
            .map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]).intersection(screen) }.filter { !$0.isEmpty }
    }

    /// The widgets on the desktop, as parts of the screen; (0, 0) is the lower left corner.
    static var areas: [CGRect] {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else { return [] }
        let file = AppInfo.supportDirectory.deletingLastPathComponent().appendingPathComponent("Widiko/desktop.json")
        return areas(in: file, on: Set(WallpaperScreen.all.map(\.key)))
    }
}
