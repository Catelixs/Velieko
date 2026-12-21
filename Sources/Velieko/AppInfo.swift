import AppKit

/// Name, folders and web addresses of the app in one place.
enum AppInfo {
    static let name = "Velieko"
    static let bundleID = "io.github.catelixs.velieko"
    static let repository = "catelixs/Velieko"
    static var releasesPage: URL { URL(string: "https://github.com/\(repository)/releases/latest")! }
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private static let home = FileManager.default.homeDirectoryForCurrentUser
    /// False when a test runs with a home folder of its own. The desktop picture
    /// and macOS' wallpaper process are shared by everything on the Mac, so such
    /// a test must leave them alone.
    static let isRealHome: Bool = {
        guard let folder = getpwuid(getuid())?.pointee.pw_dir else { return true }
        return URL(fileURLWithPath: String(cString: folder)).resolvingSymlinksInPath().path == home.resolvingSymlinksInPath().path
    }()
    static let supportDirectory = home.appendingPathComponent("Library/Application Support/Velieko", isDirectory: true)
    /// Can be made again at any time.
    static let cacheDirectory = home.appendingPathComponent("Library/Caches/Velieko", isDirectory: true)
    static let videosDirectory = home.appendingPathComponent("Library/Videos/Velieko", isDirectory: true)

    /// True when the app runs straight from the disk image or from the hidden
    /// temporary place macOS uses for downloads that were not moved yet.
    static var isRunningFromDownload: Bool {
        let path = Bundle.main.bundlePath
        return path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/")
    }
}

/// The app used to be called "LiveWallpaper". Moves the settings, videos and
/// start-up item of that version once.
enum Migration {
    static let oldSupport = AppInfo.supportDirectory.deletingLastPathComponent()
        .appendingPathComponent("LiveWallpaper", isDirectory: true)
    private static let oldVideos = AppInfo.videosDirectory.deletingLastPathComponent()
        .appendingPathComponent("LiveWallpaper", isDirectory: true)
    private static let oldAgent = LaunchAtLogin.plistURL.deletingLastPathComponent()
        .appendingPathComponent("com.example.LiveWallpaper.plist")

    /// Must run before the settings are read.
    static func run() {
        let files = FileManager.default
        if !files.fileExists(atPath: AppInfo.supportDirectory.appendingPathComponent("settings.json").path),
           files.fileExists(atPath: oldSupport.appendingPathComponent("settings.json").path) {
            try? files.createDirectory(at: AppInfo.supportDirectory, withIntermediateDirectories: true)
            var videosMoved = false
            if files.fileExists(atPath: oldVideos.path), !files.fileExists(atPath: AppInfo.videosDirectory.path) {
                videosMoved = (try? files.moveItem(at: oldVideos, to: AppInfo.videosDirectory)) != nil
            }
            // The settings themselves go last: until then a next start tries again.
            let names = ((try? files.contentsOfDirectory(atPath: oldSupport.path)) ?? [])
                // Other Spaces may still show a still picture from the old folder.
                .filter { !$0.hasSuffix(".png") && $0 != "static-wallpaper.key" && $0 != "starting.txt" }
                .sorted { a, _ in a != "settings.json" }
            for name in names {
                let old = oldSupport.appendingPathComponent(name), new = AppInfo.supportDirectory.appendingPathComponent(name)
                if videosMoved, name.hasPrefix("settings"), let text = try? String(contentsOf: old, encoding: .utf8) {
                    let moved = text
                        .replacingOccurrences(of: "Library/Videos/LiveWallpaper/", with: "Library/Videos/Velieko/")
                        .replacingOccurrences(of: "Library\\/Videos\\/LiveWallpaper\\/", with: "Library\\/Videos\\/Velieko\\/")
                    if (try? moved.write(to: new, atomically: true, encoding: .utf8)) != nil { try? files.removeItem(at: old) }
                } else {
                    try? files.moveItem(at: old, to: new)
                }
            }
        }
        if files.fileExists(atPath: oldAgent.path) {
            try? files.removeItem(at: oldAgent)
            LaunchAtLogin.setEnabled(true)
        }
    }
}
