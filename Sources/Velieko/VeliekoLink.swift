import AppKit

/// Velieko's own Nuviko Link messages, the feature `wallpaper` (see Nuviko/docs/KOPPELING.md):
///   other app → Velieko   io.github.catelixs.velieko.next / .previous / .pause   only a command, no values
///   Velieko → everyone    io.github.catelixs.velieko.colours   userInfo: ["colours": "#1A2B3C,#…"], top to bottom
///
/// Any program can post these, so the commands carry nothing to check and Velieko follows at most one a second.
/// The colours are those of the wallpaper on the desktop now, also of a video, so Dockiko's theme can match it.
/// A Velieko in a test home (`CFFIXED_USER_HOME`) only hears and sends messages with that home as `object`, so a
/// test never switches the real wallpaper; the real Velieko only hears messages without an `object`.
enum VeliekoLink {
    static let feature = "wallpaper"
    static let next = Notification.Name("io.github.catelixs.velieko.next")
    static let previous = Notification.Name("io.github.catelixs.velieko.previous")
    static let pause = Notification.Name("io.github.catelixs.velieko.pause")
    static let colours = Notification.Name("io.github.catelixs.velieko.colours")
    /// Nil in daily use; the test home otherwise.
    static let partner = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"]

    enum Command { case next, previous, pause }

    private static let listener = Listener()
    @MainActor private static var isOn = false
    @MainActor private static var follow: (Command) -> Void = { _ in }
    @MainActor private static var current: () -> WallpaperSettings.Content? = { nil }

    /// Call once at launch, together with `NuvikoLink.start(features: [VeliekoLink.feature], …)`.
    /// `current` gives what the desktop shows now, or nil when Velieko shows nothing there.
    @MainActor static func start(isOn: Bool, current: @escaping () -> WallpaperSettings.Content?, follow: @escaping (Command) -> Void) {
        guard isOn else { return }
        Self.isOn = true
        Self.current = current
        Self.follow = follow
        let center = DistributedNotificationCenter.default()
        for (name, action) in [(next, #selector(Listener.next(_:))), (previous, #selector(Listener.previous(_:))), (pause, #selector(Listener.pause(_:))),
                               (NuvikoLink.hello, #selector(Listener.hello))] {
            center.addObserver(listener, selector: action, name: name, object: nil, suspensionBehavior: .deliverImmediately)
        }
        wallpaperChanged()
    }

    // MARK: - Colours

    @MainActor private static var lastSent: String?
    @MainActor private static var lastSentAt = Date.distantPast
    @MainActor private static var planned = false
    /// Only the newest picture counts when the wallpaper changes quickly.
    @MainActor private static var request = 0

    /// After every change of the wallpaper. Sends nothing when the colours stay the same.
    @MainActor private static var lastPicture: String?
    /// A drawn landscape changes colour through the day on its own, without a change of the settings.
    @MainActor private static var dayTimer: Timer?

    @MainActor static func wallpaperChanged(always: Bool = false) {
        guard isOn else { return }
        let content = current()
        dayTimer?.invalidate()
        dayTimer = nil
        if let content, content.video == nil, content.drawn.livesThroughDay {
            let timer = Timer(fire: DayPart.nextChange(after: Date()).addingTimeInterval(1), interval: 0, repeats: false) { _ in
                MainActor.assumeIsolated { wallpaperChanged() }
            }
            timer.tolerance = 30
            RunLoop.main.add(timer, forMode: .common)
            dayTimer = timer
        }
        // Most changes (sound, clock, a rule) keep the same picture: then there is nothing to measure.
        let key = content.map { $0.video.map { "\($0.path)|\(Int($0.trimStart))" } ?? "\($0.drawn.id)|\(DayPart.now.rawValue)" + ($0.canFit ? $0.fit.key : "") }
        guard always || key != lastPicture else { return }
        lastPicture = key
        request += 1
        let mine = request
        picture(of: content) { image in
            guard mine == request, let image, let text = hex(colours(of: image)) else { return }
            guard always || text != lastSent else { return }
            send(text)
        }
    }

    /// At most once a second; a change within that second is sent at its end, so the last one always arrives.
    @MainActor private static func send(_ text: String) {
        lastSent = text
        let wait = 1 - Date().timeIntervalSince(lastSentAt)
        guard wait <= 0 else {
            guard !planned else { return }
            planned = true
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                planned = false
                if let text = lastSent { send(text) }
            }
            return
        }
        lastSentAt = Date()
        DistributedNotificationCenter.default().postNotificationName(colours, object: partner, userInfo: ["colours": text], deliverImmediately: true)
    }

    /// A small picture: a frame of the video, the photo, or the drawn wallpaper.
    @MainActor static func picture(of content: WallpaperSettings.Content?, _ done: @escaping (CGImage?) -> Void) {
        guard let content else { return done(nil) }
        if let item = content.video, item.fileExists {
            // Zoomed or moved: only the part on the screen.
            return VideoThumbnails.load(item) { done(content.fit.cut($0, for: WallpaperFit.systemShape)) }
        }
        let size = CGSize(width: 320, height: 180)
        let view = WallpaperView(frame: NSRect(origin: .zero, size: size), template: content.drawn)
        view.show(minute: DayPart.minute(of: Date()))
        defer { view.stop() }
        done(view.snapshotImage(size: size)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
    }

    /// The average colour of five bands, from the top of the picture to the bottom.
    static func colours(of image: CGImage, bands: Int = 5) -> [(r: UInt8, g: UInt8, b: UInt8)] {
        let wide = 16
        var pixels = [UInt8](repeating: 0, count: wide * bands * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: wide, height: bands, bitsPerComponent: 8, bytesPerRow: wide * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: wide, height: bands))
            return true
        }
        guard drawn else { return [] }
        // The first row in memory is the top of the picture.
        return (0..<bands).map { row in
            var total = [0, 0, 0]
            for x in 0..<wide {
                let i = (row * wide + x) * 4
                for c in 0..<3 { total[c] += Int(pixels[i + c]) }
            }
            return (UInt8(total[0] / wide), UInt8(total[1] / wide), UInt8(total[2] / wide))
        }
    }

    static func hex(_ colours: [(r: UInt8, g: UInt8, b: UInt8)]) -> String? {
        guard !colours.isEmpty else { return nil }
        return colours.prefix(5).map { String(format: "#%02X%02X%02X", $0.r, $0.g, $0.b) }.joined(separator: ",")
    }

    // MARK: - Listening

    private final class Listener: NSObject {
        private var lastCommand = Date.distantPast
        private var lastHello = Date.distantPast

        @objc func next(_ note: Notification) { command(.next, note) }
        @objc func previous(_ note: Notification) { command(.previous, note) }
        @objc func pause(_ note: Notification) { command(.pause, note) }

        private func command(_ command: Command, _ note: Notification) {
            guard note.object as? String == VeliekoLink.partner else { return }
            DispatchQueue.main.async {
                guard Date().timeIntervalSince(self.lastCommand) >= 1 else { return }
                self.lastCommand = Date()
                MainActor.assumeIsolated { VeliekoLink.follow(command) }
            }
        }

        /// An app that just started asks who is there: it also gets the colours.
        @objc func hello() {
            DispatchQueue.main.async {
                guard Date().timeIntervalSince(self.lastHello) > 1 else { return }
                self.lastHello = Date()
                MainActor.assumeIsolated { VeliekoLink.wallpaperChanged(always: true) }
            }
        }
    }
}
