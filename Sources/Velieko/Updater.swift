import AppKit
import CryptoKit

/// Looks on GitHub for a newer version, at most once a day, and installs it
/// when you ask for it. Nothing about the user or the Mac is sent.
enum Updater {
    struct Release: Equatable {
        let version: String
        let download: URL
        /// SHA-256 of the disk image, as GitHub calculated it.
        let digest: String
    }
    enum Result { case newer(Release), upToDate, failed }
    private struct Problem: Error { let text: String }
    private static let lastCheckKey = "lastUpdateCheck"
    /// The newest version seen, so a restart does not hide it until tomorrow.
    private static let newestKey = "newestVersion"

    /// What is known about a new version; the menu bar and Settings › About Velieko show the same.
    enum State: Equatable { case unknown, checking, upToDate, failed, newer(Release), installing(Release) }
    static private(set) var state = State.unknown {
        didSet { if state != oldValue { NotificationCenter.default.post(name: stateChanged, object: nil) } }
    }
    static let stateChanged = Notification.Name("VeliekoUpdateState")
    /// Everyone who asked while the question to GitHub is under way: one question, one answer.
    private static var waiting: [(Result) -> Void] = []

    static func installing(_ release: Release, _ isBusy: Bool) { state = isBusy ? .installing(release) : .newer(release) }

    private static var latest: URL {
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["VELIEKO_UPDATE_TEST"].flatMap(URL.init) { return test }
        #endif
        return URL(string: "https://api.github.com/repos/\(AppInfo.repository)/releases/latest")!
    }

    // MARK: - Checking

    static func checkDaily(_ completion: @escaping (Release) -> Void) {
        let last = UserDefaults.standard.object(forKey: lastCheckKey) as? Date ?? .distantPast
        let forgotten = state == .unknown && UserDefaults.standard.string(forKey: newestKey).map { isNewer($0, than: AppInfo.version) } == true
        // Offline it waits; it is asked again once the Mac is online.
        guard VideoStore.shared.settings.checkForUpdates, Bundle.main.bundleIdentifier == AppInfo.bundleID, NuvikoOnline.shared.isOnline,
              Date().timeIntervalSince(last) > 86_400 || Date() < last || forgotten else { return }
        check(quietly: true) { if case let .newer(release) = $0 { completion(release) } }
    }

    /// On the main thread. `quietly`: nobody asked, so a failure is not shown.
    static func check(quietly: Bool = false, _ completion: @escaping (Result) -> Void) {
        // While a new version is being installed there is nothing to ask.
        if case .installing = state { return }
        waiting.append(completion)
        guard waiting.count == 1 else {
            if !quietly { state = .checking }
            return
        }
        let before = state
        if !quietly { state = .checking }
        var request = URLRequest(url: latest, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Velieko", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { data, response, _ in
            let release = (response as? HTTPURLResponse)?.statusCode == 200 ? data.flatMap(release) : nil
            DispatchQueue.main.async {
                let result: Result
                if let release {
                    UserDefaults.standard.set(Date(), forKey: lastCheckKey)
                    UserDefaults.standard.set(release.version, forKey: newestKey)
                    result = isNewer(release.version, than: AppInfo.version) ? .newer(release) : .upToDate
                } else { result = .failed }
                switch result {
                case let .newer(release): state = .newer(release)
                case .upToDate: state = .upToDate
                // A new version that was already found stays on offer.
                case .failed: if case .newer = before { state = before } else if state == .checking { state = .failed }
                }
                let all = waiting
                waiting = []
                all.forEach { $0(result) }
            }
        }.resume()
    }

    static func release(from answer: Data) -> Release? {
        guard let json = try? JSONSerialization.jsonObject(with: answer) as? [String: Any], let tag = json["tag_name"] as? String,
              let file = (json["assets"] as? [[String: Any]])?.first(where: { $0["name"] as? String == "Velieko.dmg" }),
              let url = (file["browser_download_url"] as? String).flatMap(URL.init), isOurs(url) || latest.scheme == "http",
              let digest = file["digest"] as? String, digest.hasPrefix("sha256:"), digest.count == 71,
              digest.dropFirst(7).allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        let version = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        // Only a version number such as 1.6.0.
        guard (1...20).contains(version.count), version.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) else { return nil }
        return Release(version: version, download: url, digest: String(digest.dropFirst(7)))
    }

    /// Only a disk image of Velieko's own releases on GitHub, over HTTPS.
    static func isOurs(_ url: URL) -> Bool {
        url.scheme == "https" && url.host?.lowercased() == "github.com"
            && url.path.lowercased().hasPrefix("/\(AppInfo.repository.lowercased())/releases/download/") && !url.path.contains("..")
    }

    /// The disk image is about 120 MB; something far larger is not Velieko.
    static let mostBytes: Int64 = 500_000_000

    /// Who may sign a new version: only the family certificate "Catelixs Self-Signed".
    /// To move to another certificate: first a version, signed with this one, that also accepts the new one ("… or certificate leaf = H…").
    static func maker(_ identifier: String = AppInfo.bundleID) -> String {
        "identifier \"\(identifier)\" and certificate leaf = H\"e3d12cf853b529a214309ec7a9113d3fb3a7d3b7\""
    }

    /// True when the app at `url` is complete, is Velieko (or `identifier`) and is signed by us.
    static func isSignedByUs(_ url: URL, as identifier: String = AppInfo.bundleID) -> Bool {
        (try? run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R=\(maker(identifier))", url.path])) != nil
    }

    static func isNewer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }

    // MARK: - Installing

    /// False when the app cannot replace itself: it runs from the disk image, or
    /// is in a folder that belongs to someone else.
    static var canInstall: Bool {
        !AppInfo.isRunningFromDownload && Bundle.main.bundlePath.hasSuffix(".app")
            && FileManager.default.isWritableFile(atPath: appURL.deletingLastPathComponent().path)
    }

    /// The app itself, also when it was opened through a shortcut: the shortcut stays.
    private static var appURL: URL { Bundle.main.bundleURL.resolvingSymlinksInPath() }

    /// Puts the new version in place of this one. The current app stays as it is
    /// until the new one has been checked completely.
    static func install(_ release: Release) async throws {
        let files = FileManager.default, app = appURL
        let work = files.temporaryDirectory.appendingPathComponent("Velieko-Update-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }

        let image = work.appendingPathComponent("Velieko.dmg")
        let download: URL, response: URLResponse
        // A server that sends one byte now and then must not keep "Updating" busy for days.
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 15 * 60
        do { (download, response) = try await CappedDownload.fetch(URLRequest(url: release.download), configuration: configuration, maxBytes: mostBytes) }
        catch is CappedDownload.TooLarge { throw Problem(text: "size") }
        defer { try? files.removeItem(at: download) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem(text: "download") }
        try files.moveItem(at: download, to: image)
        let size = (try? files.attributesOfItem(atPath: image.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0, size <= mostBytes else { throw Problem(text: "size") }
        let hash = SHA256.hash(data: try Data(contentsOf: image, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
        guard hash == release.digest.lowercased() else { throw Problem(text: "digest") }

        let disk = work.appendingPathComponent("disk", isDirectory: true)
        try run("/usr/bin/hdiutil", ["attach", image.path, "-nobrowse", "-readonly", "-noautoopen", "-quiet", "-mountpoint", disk.path])
        defer { try? run("/usr/bin/hdiutil", ["detach", disk.path, "-force", "-quiet"]) }
        // On the same disk as the app, so putting it in place is one step.
        let near = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: near) }
        let new = near.appendingPathComponent("Velieko.app")
        try run("/usr/bin/ditto", [disk.appendingPathComponent("Velieko.app").path, new.path])
        guard isSignedByUs(new) else { throw Problem(text: "signature") }
        let info = NSDictionary(contentsOf: new.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == AppInfo.bundleID,
              info?["CFBundleShortVersionString"] as? String == release.version else { throw Problem(text: "contents") }
        _ = try files.replaceItemAt(app, withItemAt: new)
    }

    /// Opens the new version as soon as this one has stopped.
    static func reopenAfterQuit(inBackground: Bool) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.2; done; if [ \"$2\" = 1 ]; then open -g \"$1\" --args --background; else open \"$1\"; fi",
                             "\(ProcessInfo.processInfo.processIdentifier)", Bundle.main.bundlePath, inBackground ? "1" : "0"]
        try? process.run()
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Problem(text: tool) }
    }
}
