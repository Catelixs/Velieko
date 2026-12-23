import AppKit

// Nuviko Link, version 1. The same file in every app of the family; copy it as it is from Nuviko/Shared.
//
// Nuviko and the apps talk with distributed notifications, like Widiko and Velieko already do:
//   Nuviko → everyone   io.github.catelixs.nuviko.hello   "who is there?"
//   app → Nuviko        io.github.catelixs.nuviko.here    object: the bundle ID of the app; userInfo: what it is and can do
//   Nuviko → one app    io.github.catelixs.nuviko.style   object: the bundle ID of the app; userInfo: ["theme": name]
//
// An app may have messages of its own (like io.github.catelixs.velieko.next); it names them in `features` through
// `start(features:)`, so other apps only use what a version really can. See Nuviko/docs/KOPPELING.md.
//
// Any program on the Mac can post such a notification, so an app only ever accepts small, harmless values that it checks
// itself, such as the name of one of its own themes. Never paths, links or commands.

/// Lets Nuviko see this app and set the style of its window.
enum NuvikoLink {
    static let version = "1"
    static let hello = Notification.Name("io.github.catelixs.nuviko.hello")
    static let here = Notification.Name("io.github.catelixs.nuviko.here")
    static let style = Notification.Name("io.github.catelixs.nuviko.style")

    @MainActor private static var theme: () -> String = { "" }
    @MainActor private static var applyTheme: (String) -> Bool = { _ in false }
    @MainActor private static var extraFeatures: [String] = []
    private static let listener = Listener()

    /// Call once at launch. `theme` gives the name of the window theme now; `applyTheme` changes it and returns false when
    /// it does not know the name. `features` names what this app can do on top of `status` and `style` (short plain names,
    /// like `wallpaper`). Tests pass `isOn: false`, so they never answer the real Nuviko.
    @MainActor static func start(isOn: Bool = true, features: [String] = [], theme: @escaping () -> String,
                                 applyTheme: @escaping (String) -> Bool) {
        guard isOn, let id = Bundle.main.bundleIdentifier else { return }
        extraFeatures = features.filter { name in
            (1..<30).contains(name.count) && name.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "-" }
        }
        Self.theme = theme
        Self.applyTheme = applyTheme
        let center = DistributedNotificationCenter.default()
        center.addObserver(listener, selector: #selector(Listener.asked), name: hello, object: nil, suspensionBehavior: .deliverImmediately)
        center.addObserver(listener, selector: #selector(Listener.styled(_:)), name: style, object: id, suspensionBehavior: .deliverImmediately)
        announce()
    }

    /// Tells Nuviko that this app is here, and what it can do.
    @MainActor static func announce() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let info: [String: String] = [
            "link": version,
            "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
            "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?",
            "features": (["status", "style"] + extraFeatures).joined(separator: ","),
            "theme": theme()
        ]
        DistributedNotificationCenter.default().postNotificationName(here, object: id, userInfo: info, deliverImmediately: true)
    }

    private final class Listener: NSObject {
        // Any program can post these, also a thousand times a second: answer at most once a second.
        private var lastAnswer = Date.distantPast
        private var lastStyle = Date.distantPast

        @objc func asked() {
            DispatchQueue.main.async {
                guard Date().timeIntervalSince(self.lastAnswer) > 1 else { return }
                self.lastAnswer = Date()
                MainActor.assumeIsolated { NuvikoLink.announce() }
            }
        }

        @objc func styled(_ note: Notification) {
            // Only a short, plain name; the app checks it against its own themes.
            guard let name = note.userInfo?["theme"] as? String, (1..<40).contains(name.count),
                  name.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" }) else { return }
            DispatchQueue.main.async {
                guard Date().timeIntervalSince(self.lastStyle) > 1 else { return }
                self.lastStyle = Date()
                MainActor.assumeIsolated {
                    _ = NuvikoLink.applyTheme(name)
                    NuvikoLink.announce()
                }
            }
        }
    }
}
