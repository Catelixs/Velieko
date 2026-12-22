import AppKit

/// Notices when the app keeps crashing right after it starts, so one broken
/// wallpaper cannot keep the app from opening.
///
/// Every start leaves a small file that is removed once the app has been running
/// fine for a while, or quits normally. If it is still there twice in a row, the
/// app starts with a simple built-in wallpaper. The video list is kept.
enum Recovery {
    private static let file = StaticWallpaperRenderer.directory.appendingPathComponent("starting.txt")
    private static let allowedFailures = 2
    private static let healthyAfter: TimeInterval = 20

    /// Call before anything is shown. True when the app starts in its safe state.
    static func begin() -> Bool {
        let failures = (try? String(contentsOf: file, encoding: .utf8)).flatMap { Int($0) } ?? 0
        let safe = failures >= allowedFailures
        if safe {
            NSLog("Recovery: %d failed starts, using the built-in wallpaper", failures)
            VideoStore.shared.update {
                $0.mode = .animated
                // Drawn, without a video: a start that keeps failing may be caused by video playback.
                $0.templateID = WallpaperTemplates.safeID
                $0.rotationEnabled = false
                $0.perDisplay = false
                $0.liveLockScreen = false
                $0.useAsScreenSaver = false
            }
        }
        try? String(safe ? 1 : failures + 1).write(to: file, atomically: true, encoding: .utf8)
        DispatchQueue.main.asyncAfter(deadline: .now() + healthyAfter) { markHealthy() }
        return safe
    }

    static func markHealthy() { try? FileManager.default.removeItem(at: file) }
}
