import Foundation
import AppKit

/// Video reference inside a shared wallpaper.
struct SharedVideo: Codable, Equatable {
    var name: String
    var trimStart: Double = 0
    var trimEnd: Double = 0
    /// Optional remote location (http/https) the app can download the video from.
    var url: String? = nil
    /// Optional path inside a `.lwp` package (always `video/<name>`).
    var fileName: String? = nil
    var volume: Double? = nil
    // For photos
    var effect: String? = nil
    var amount: Double? = nil
    var zooms: Bool? = nil
    var depth: Bool? = nil
}

/// Everything that is shared between people: style + playback settings and an
/// optional video. Deliberately excludes machine-local settings such as the
/// target, per-display layout, pause rules and launch-at-login.
struct SharedWallpaper: Codable, Equatable {
    var version: Int = 1
    var name: String? = nil
    var templateID: String? = nil
    var muted: Bool? = nil
    var loop: Bool? = nil
    var speed: Double? = nil
    var rotationEnabled: Bool? = nil
    var rotationIntervalMinutes: Double? = nil
    var rotationShuffle: Bool? = nil
    var video: SharedVideo? = nil
}

/// What a pasted/opened share text turned out to be.
enum ShareInput: Equatable {
    case payload(SharedWallpaper)
    case remote(URL)
}

enum ShareDownloadKind {
    case package
    case video
}

enum ShareError: LocalizedError, Equatable {
    case invalidCode
    case invalidLink
    case unsupportedVersion
    case invalidPackage(String)
    case downloadFailed(String)
    case tooLarge
    case notVideo
    case fileError(String)

    var errorDescription: String? {
        switch self {
        case .invalidCode: return L("Invalid share code")
        case .invalidLink: return L("Invalid link")
        case .unsupportedVersion: return L("This was made with a newer version of Velieko")
        case .invalidPackage(let reason): return L("This .lwp file can't be opened: %@", reason)
        case .downloadFailed(let reason): return L("Download failed: %@", reason)
        case .tooLarge: return L("The file is larger than 1 GB")
        case .notVideo: return L("Only videos (.mp4, .mov, .m4v) and .lwp files are supported")
        case .fileError(let reason): return L("File error: %@", reason)
        }
    }
}

/// Offline sharing: share codes (`LW1:<base64url>`), links
/// (`velieko://share?d=…`), remote links (`velieko://import?url=…`
/// or a plain http(s) URL) and `.lwp` packages (zip with `manifest.json` and
/// an optional `video/<name>`).
enum WallpaperSharing {
    static let codePrefix = "LW1:"
    static let scheme = "velieko"
    /// Links made before the app was renamed keep working.
    private static let schemes = [scheme, "livewallpaper"]
    static let maxDownloadBytes: Int64 = 1_000_000_000
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    // MARK: - Payload

    static func payload(from settings: WallpaperSettings, videoURL: String? = nil) -> SharedWallpaper {
        var payload = SharedWallpaper()
        payload.templateID = settings.templateID
        if settings.mode == .video, let item = settings.selectedVideo {
            var video = SharedVideo(name: item.name, trimStart: item.trimStart, trimEnd: item.trimEnd, volume: item.volume)
            if item.isPhoto {
                video.effect = item.effect.rawValue
                video.amount = item.amount
                video.zooms = item.zooms
                video.depth = item.depth
            }
            payload.speed = item.speed
            payload.muted = item.volume == 0
            if let videoURL, !videoURL.isEmpty, remoteVideoURL(videoURL) != nil {
                video.url = videoURL
            }
            payload.video = video
            payload.name = (item.name as NSString).deletingPathExtension
        } else {
            payload.name = WallpaperTemplates.template(id: settings.templateID).name
        }
        return payload
    }

    // MARK: - Codes & links

    static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func base64URLDecode(_ string: String) -> Data? {
        var s = string.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = s.count % 4
        if remainder == 1 { return nil }
        if remainder > 0 { s += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: s)
    }

    static func token(for payload: SharedWallpaper) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = (try? encoder.encode(payload)) ?? Data("{}".utf8)
        return base64URLEncode(data)
    }

    static func code(for payload: SharedWallpaper) -> String {
        codePrefix + token(for: payload)
    }

    static func link(for payload: SharedWallpaper) -> String {
        "\(scheme)://share?d=\(token(for: payload))"
    }

    static func decodeToken(_ token: String) throws -> SharedWallpaper {
        let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count <= 16_384, let data = base64URLDecode(cleaned),
              let payload = try? JSONDecoder().decode(SharedWallpaper.self, from: data) else {
            throw ShareError.invalidCode
        }
        guard payload.version <= 1 else { throw ShareError.unsupportedVersion }
        return payload
    }

    private static func remoteURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    private static func remoteVideoURL(_ raw: String) -> URL? {
        remoteURL(raw)
    }

    /// Parses a share code, a `velieko://` link, a raw http(s) URL or a
    /// JSON payload. Also finds these inside a longer chat message.
    static func parse(_ text: String) throws -> ShareInput {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ShareError.invalidCode }

        if let range = schemes.lazy.compactMap({ trimmed.range(of: "\($0)://", options: .caseInsensitive) }).first {
            let tail = String(trimmed[range.lowerBound...])
            let token = tail.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).first.map(String.init) ?? tail
            return try parseLink(token)
        }
        if let range = trimmed.range(of: codePrefix, options: .caseInsensitive) {
            let tail = trimmed[range.upperBound...]
            let token = tail.prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "=" }
            return .payload(try decodeToken(String(token)))
        }
        if trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
           let payload = try? JSONDecoder().decode(SharedWallpaper.self, from: data) {
            guard payload.version <= 1 else { throw ShareError.unsupportedVersion }
            return .payload(payload)
        }
        for marker in ["https://", "http://"] {
            if let range = trimmed.range(of: marker, options: .caseInsensitive) {
                let tail = String(trimmed[range.lowerBound...])
                let token = tail.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).first.map(String.init) ?? tail
                guard let url = remoteURL(token) else { throw ShareError.invalidLink }
                return .remote(url)
            }
        }
        if let payload = try? decodeToken(trimmed) { return .payload(payload) }
        throw ShareError.invalidCode
    }

    private static func parseLink(_ raw: String) throws -> ShareInput {
        guard let components = URLComponents(string: raw),
              schemes.contains(components.scheme?.lowercased() ?? "") else { throw ShareError.invalidLink }
        let items = components.queryItems ?? []
        if let d = items.first(where: { $0.name.lowercased() == "d" })?.value {
            return .payload(try decodeToken(d))
        }
        if let u = items.first(where: { $0.name.lowercased() == "url" })?.value {
            let decoded = u.removingPercentEncoding ?? u
            guard let url = remoteURL(decoded) else { throw ShareError.invalidLink }
            return .remote(url)
        }
        let path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !path.isEmpty {
            if path.lowercased().hasPrefix(codePrefix.lowercased()) {
                return .payload(try decodeToken(String(path.dropFirst(codePrefix.count))))
            }
            if let url = remoteURL(path) { return .remote(url) }
        }
        throw ShareError.invalidLink
    }

    // MARK: - Remote downloads

    static func remoteKind(_ url: URL) -> ShareDownloadKind? {
        let ext = url.pathExtension.lowercased()
        if ext == "lwp" { return .package }
        if videoExtensions.contains(ext) { return .video }
        return nil
    }

    /// Downloads an http(s) URL to `destination` with a hard size limit.
    static func download(from url: URL, to destination: URL, maxBytes: Int64 = maxDownloadBytes) async throws {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { throw ShareError.invalidLink }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Velieko/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 600
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let temporaryURL: URL, response: URLResponse
        do { (temporaryURL, response) = try await CappedDownload.fetch(request, configuration: configuration, maxBytes: maxBytes) }
        catch is CappedDownload.TooLarge { throw ShareError.tooLarge }
        defer { try? FileManager.default.removeItem(at: temporaryURL) }

        if let http = response as? HTTPURLResponse {
            guard (200..<300).contains(http.statusCode) else {
                throw ShareError.downloadFailed("HTTP \(http.statusCode)")
            }
            if http.expectedContentLength > maxBytes { throw ShareError.tooLarge }
        }
        if let finalScheme = response.url?.scheme?.lowercased(),
           finalScheme != "http", finalScheme != "https" {
            throw ShareError.invalidLink
        }
        let attributes = try? FileManager.default.attributesOfItem(atPath: temporaryURL.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else { throw ShareError.downloadFailed(L("empty file")) }
        guard size <= maxBytes else { throw ShareError.tooLarge }

        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporaryURL, to: destination)
    }

    static func temporaryFile(named name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Velieko-Share-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }

    /// Together with the folder that `temporaryFile` made for it.
    static func removeTemporary(_ file: URL) {
        let folder = file.deletingLastPathComponent()
        try? FileManager.default.removeItem(at: folder.lastPathComponent.hasPrefix("Velieko-Share-") ? folder : file)
    }

    static func downloadPackage(from url: URL) async throws -> URL {
        let out = temporaryFile(named: "package.lwp")
        try await download(from: url, to: out)
        return out
    }

    /// Downloads a video to a temporary file and returns its URL.
    static func downloadVideo(from url: URL, suggestedName: String?) async throws -> URL {
        let fromURL = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
        var name = suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.isEmpty { name = fromURL }
        name = sanitizeFileName(name)
        var ext = (name as NSString).pathExtension.lowercased()
        if ext.isEmpty {
            let urlExt = url.pathExtension.lowercased()
            guard videoExtensions.contains(urlExt) else { throw ShareError.notVideo }
            ext = urlExt
            name += "." + urlExt
        }
        guard videoExtensions.contains(ext) else { throw ShareError.notVideo }
        let out = temporaryFile(named: name)
        try await download(from: url, to: out)
        return out
    }

    // MARK: - .lwp packages

    static func sanitizeFileName(_ raw: String) -> String {
        // From outside, so it can be anything: first short, then clean.
        var name = raw
        if name.utf16.count > 2000 {
            let ext = (String(name.suffix(20).unicodeScalars.suffix(20)) as NSString).pathExtension
            name = name.shortened(to: 1000) + (ext.isEmpty ? "" : "." + ext)
        }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        name = (name as NSString).lastPathComponent
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        name = name.components(separatedBy: forbidden).joined()
        while name.hasPrefix(".") { name.removeFirst() }
        while name.hasSuffix(" ") || name.hasSuffix(".") { name.removeLast() }
        // The disk takes 255 units; some letters and emoji are many.
        if name.utf16.count > 32 {
            let ext = (name as NSString).pathExtension.shortened(to: 10, units: 20)
            let stem = (name as NSString).deletingPathExtension
            name = stem.shortened(to: 120 - (ext.isEmpty ? 0 : ext.count + 1), units: 180) + (ext.isEmpty ? "" : "." + ext)
        }
        return name.isEmpty ? "wallpaper" : name
    }

    static func suggestedPackageName(for payload: SharedWallpaper) -> String {
        let base = sanitizeFileName(payload.name ?? "Wallpaper")
        let stem = (base as NSString).deletingPathExtension
        return "\(stem.isEmpty ? "Wallpaper" : stem).lwp"
    }

    /// Creates a `.lwp` zip at `destination` containing `manifest.json` and,
    /// when available, the video under `video/<name>`.
    static func makePackage(payload: SharedWallpaper, videoFileURL: URL?, to destination: URL) throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory
            .appendingPathComponent("Velieko-Package-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        var manifest = payload
        manifest.version = 1
        let remoteURL = payload.video?.url
        manifest.video?.url = nil
        manifest.video?.fileName = nil

        if let source = videoFileURL, fm.fileExists(atPath: source.path) {
            var video = manifest.video ?? SharedVideo(name: source.lastPathComponent)
            let sourceExt = source.pathExtension
            var name = sanitizeFileName(video.name.isEmpty ? source.lastPathComponent : video.name)
            if (name as NSString).pathExtension.isEmpty, !sourceExt.isEmpty { name += "." + sourceExt }
            let videoDir = work.appendingPathComponent("video", isDirectory: true)
            try fm.createDirectory(at: videoDir, withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: videoDir.appendingPathComponent(name))
            video.name = name
            video.fileName = "video/" + name
            manifest.video = video
        } else if manifest.video != nil {
            // A plain link share: keep the remote URL so the package stays useful.
            if let remote = remoteURL, let url = remoteVideoURL(remote) {
                manifest.video?.url = url.absoluteString
            } else {
                manifest.video = nil
            }
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: work.appendingPathComponent("manifest.json"), options: .atomic)
        try? fm.removeItem(at: destination)
        try runTool("/usr/bin/ditto", ["-c", "-k", "--norsrc", work.path, destination.path])
    }

    /// Extracts a `.lwp` package after validating its contents. Returns the
    /// manifest and, when present, a copy of the video in a temporary file
    /// (the caller removes that file after use).
    static func extractPackage(at url: URL) throws -> (payload: SharedWallpaper, videoURL: URL?) {
        let fm = FileManager.default
        let work = fm.temporaryDirectory
            .appendingPathComponent("Velieko-Unpack-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        try validateArchive(url, scratch: work)

        let extractDir = work.appendingPathComponent("content", isDirectory: true)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
        try runTool("/usr/bin/ditto", ["-x", "-k", url.path, extractDir.path])

        let manifestURL = extractDir.appendingPathComponent("manifest.json")
        let length = ((try? fm.attributesOfItem(atPath: manifestURL.path))?[.size] as? NSNumber)?.intValue ?? 0
        guard length <= 2_000_000 else { throw ShareError.invalidPackage(L("manifest.json is invalid")) }
        guard let data = try? Data(contentsOf: manifestURL) else {
            throw ShareError.invalidPackage(L("manifest.json is missing"))
        }
        guard let payload = try? JSONDecoder().decode(SharedWallpaper.self, from: data) else {
            throw ShareError.invalidPackage(L("manifest.json is invalid"))
        }
        guard payload.version <= 1 else { throw ShareError.unsupportedVersion }

        guard let video = payload.video, let relative = video.fileName, !relative.isEmpty else {
            return (payload, nil)
        }
        guard let resolved = safeRelativeURL(root: extractDir, relative: relative) else {
            throw ShareError.invalidPackage(L("invalid video path"))
        }
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: resolved.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return (payload, nil)
        }
        // A real video or photo, not a reference to another file on this Mac.
        guard (try? fm.attributesOfItem(atPath: resolved.path))?[.type] as? FileAttributeType == .typeRegular,
              resolved.resolvingSymlinksInPath().path.hasPrefix(extractDir.resolvingSymlinksInPath().path + "/"),
              DropView.isVideo(resolved) || DropView.isPhoto(resolved) else {
            throw ShareError.invalidPackage(L("invalid video path"))
        }
        var outName = sanitizeFileName(video.name.isEmpty ? resolved.lastPathComponent : video.name)
        if (outName as NSString).pathExtension.isEmpty, !resolved.pathExtension.isEmpty {
            outName += "." + resolved.pathExtension
        }
        let out = temporaryFile(named: outName)
        try fm.copyItem(at: resolved, to: out)
        return (payload, out)
    }

    private static func safeRelativeURL(root: URL, relative: String) -> URL? {
        guard !relative.hasPrefix("/"), !relative.contains(".."), !relative.contains("\\"),
              !relative.contains("\0") else { return nil }
        let rootPath = root.standardizedFileURL.path
        let candidate = root.appendingPathComponent(relative).standardizedFileURL
        guard candidate.path.hasPrefix(rootPath + "/") else { return nil }
        return candidate
    }

    private static func validateArchive(_ archive: URL, scratch: URL) throws {
        let fm = FileManager.default
        let listFile = scratch.appendingPathComponent("entries.txt")
        guard fm.createFile(atPath: listFile.path, contents: nil) else {
            throw ShareError.invalidPackage(L("the file can't be read"))
        }
        guard let handle = FileHandle(forWritingAtPath: listFile.path) else {
            throw ShareError.invalidPackage(L("the file can't be read"))
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zipinfo")
        process.arguments = ["-1", archive.path]
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            try? handle.close()
            throw ShareError.invalidPackage(L("the file can't be read"))
        }
        process.waitUntilExit()
        try? handle.close()
        guard process.terminationStatus == 0 else {
            throw ShareError.invalidPackage(L("not a zip file"))
        }
        let attributes = try? fm.attributesOfItem(atPath: listFile.path)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        guard size <= 200_000 else { throw ShareError.invalidPackage(L("too many files")) }
        let listing = (try? String(contentsOf: listFile, encoding: .utf8)) ?? ""
        let entries = listing.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).map(String.init)
        guard entries.count <= 50 else { throw ShareError.invalidPackage(L("too many files")) }
        guard entries.contains(where: { $0.hasSuffix("manifest.json") }) else {
            throw ShareError.invalidPackage(L("manifest.json is missing"))
        }
        for entry in entries where !entry.isEmpty {
            if entry.hasPrefix("/") || entry.contains("..") || entry.contains("\\") {
                throw ShareError.invalidPackage(L("invalid path in the file"))
            }
        }
        // A small file that unpacks to something huge would fill the disk.
        guard let unpacked = unpackedSize(archive), unpacked <= maxDownloadBytes * 2 else { throw ShareError.tooLarge }
    }

    /// What `zipinfo -t` says the files take together once unpacked.
    static func unpackedSize(_ archive: URL) -> Int64? {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zipinfo")
        process.arguments = ["-t", archive.path]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0, let match = output.firstMatch(of: #/(\d+) bytes uncompressed/#) else { return nil }
        return Int64(match.1)
    }

    private static func runTool(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw ShareError.invalidPackage(L("a macOS tool is missing"))
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw ShareError.invalidPackage(L("packing or unpacking failed"))
        }
    }
}

extension String {
    /// At most this many characters, and no more than `units` for the computer: one letter can carry
    /// thousands of accents and still count as one character. Never cuts an emoji in half.
    func shortened(to characters: Int, units: Int? = nil) -> String {
        if utf16.count <= 32, count <= characters { return self }
        let most = units ?? characters * 4
        var result = "", used = 0
        // A letter with more than any language needs keeps a few; the disk refuses such a pile too.
        for (index, character) in String(UnicodeScalarView(unicodeScalars.prefix(max(most * 4, 1000)))).enumerated() {
            let part = character.unicodeScalars.count > 32 ? String(UnicodeScalarView(character.unicodeScalars.prefix(4))) : String(character)
            used += part.utf16.count
            guard index < characters, used <= most else { break }
            result += part
        }
        return result
    }
}
