import AppKit
import AVFoundation

/// Sets and restores the still macOS desktop picture, which is also what the
/// lock screen shows.
final class SystemWallpaperController {
    private let supportDirectory = StaticWallpaperRenderer.directory
    private var originalsURL: URL { supportDirectory.appendingPathComponent("original-wallpapers.json") }

    private let systemVideo: SystemVideoController
    private var imageURL: URL?
    private var observer: NSObjectProtocol?

    init(systemVideo: SystemVideoController) {
        self.systemVideo = systemVideo
        // macOS stores a desktop picture per Space and only changes the one in
        // view, so the other Spaces follow as soon as they are opened.
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.setPicture() }
    }

    deinit {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    var isInUse: Bool { FileManager.default.fileExists(atPath: originalsURL.path) }

    func show(_ url: URL) {
        systemVideo.backUpIfNeeded()
        saveOriginalsIfNeeded()
        imageURL = url
        setPicture()
    }

    /// Stops managing the picture while macOS plays the moving version.
    func suspend() {
        systemVideo.backUpIfNeeded()
        saveOriginalsIfNeeded()
        imageURL = nil
    }

    func restore() {
        imageURL = nil
        guard isInUse else { return }
        if !systemVideo.restoreDesktop() { restoreOriginals() }
        try? FileManager.default.removeItem(at: originalsURL)
    }

    /// macOS sometimes forgets a picture that follows quickly on another, so it
    /// looks a moment later whether it is there.
    private func setPicture(triesLeft: Int = 3) {
        guard let imageURL, AppInfo.isRealHome else { return }
        let wait = 2 - Date().timeIntervalSince(WallpaperIndex.lastWrite)
        guard wait <= 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait + 0.1) { [weak self] in self?.setPicture(triesLeft: triesLeft) }
            return
        }
        let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
            .imageScaling: NSNumber(value: NSImageScaling.scaleProportionallyUpOrDown.rawValue),
            .allowClipping: true
        ]
        let screens = NSScreen.screens.filter { NSWorkspace.shared.desktopImageURL(for: $0) != imageURL }
        if !screens.isEmpty, triesLeft > 1 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                if self?.imageURL == imageURL { self?.setPicture(triesLeft: triesLeft - 1) }
            }
        }
        for screen in screens {
            do {
                try NSWorkspace.shared.setDesktopImageURL(imageURL, for: screen, options: options)
            } catch {
                NSLog("Desktop picture could not be set: %@", error.localizedDescription)
            }
        }
    }

    private func saveOriginalsIfNeeded() {
        guard !isInUse else { return }
        var map: [String: String] = [:]
        for screen in NSScreen.screens {
            if let url = NSWorkspace.shared.desktopImageURL(for: screen) { map[displayID(for: screen)] = url.path }
        }
        if let data = try? JSONEncoder().encode(map) { try? data.write(to: originalsURL, options: .atomic) }
    }

    private func restoreOriginals() {
        guard AppInfo.isRealHome else { return }
        let map = (try? Data(contentsOf: originalsURL)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        for screen in NSScreen.screens {
            if let path = map[displayID(for: screen)], FileManager.default.fileExists(atPath: path) {
                try? NSWorkspace.shared.setDesktopImageURL(URL(fileURLWithPath: path), for: screen, options: [:])
            }
        }
    }
}

/// Renders a still frame of the current wallpaper (animated or video) for the
/// lock screen. Every wallpaper gets its own file name: macOS ignores a new
/// picture that is stored under the name it is already showing.
enum StaticWallpaperRenderer {
    static let directory: URL = {
        let dir = AppInfo.supportDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// Returns the picture through `completion` (main thread); decoding and
    /// compression happen in the background so the windows never freeze.
    static func render(settings: WallpaperSettings, completion: @escaping (URL?) -> Void) {
        let content = settings.lockContent
        let video = content.movie, drawn = content.drawn, part = DayPart.now
        let fit = content.canFit ? content.fit : WallpaperFit(), shape = WallpaperFit.systemShape
        var key: String
        if let video {
            key = "video|\(video.path)|\(stamp(video.path))|\(video.trimStart)"
        } else {
            let light = drawn.livesThroughDay ? part.rawValue : "off"
            key = "animated|renderer=4|\(drawn.id)|\(drawn.animation.rawValue)|\(drawn.amount)|\(light)"
        }
        if !fit.isStandard { key += fit.key + String(format: "|%.3f", shape) }
        let name = "lockscreen-\(stableHash(key)).png"
        let out = directory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: out.path) { return completion(out) }

        let size = fit.systemSize(NSSize(width: 2560, height: 1440))
        let save: (CGImage?) -> Void = { image in
            DispatchQueue.global(qos: .userInitiated).async {
                let png = image.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
                let ok = png.map { (try? $0.write(to: out, options: .atomic)) != nil } ?? false
                DispatchQueue.main.async { completion(ok ? out : nil) }
            }
        }
        if let video {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: video.path)))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 3840, height: 2160)
            let time = CMTime(seconds: max(video.trimStart, 0), preferredTimescale: 600)
            generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { _, image, _, _, _ in
                _ = generator // keep it alive until the frame is ready
                save(image.map { fit.cut($0, for: shape) })
            }
        } else {
            let view = WallpaperView(frame: NSRect(origin: .zero, size: size), template: drawn)
            view.show(minute: part.typicalMinute)
            defer { view.stop() }
            save(view.snapshotImage(size: size)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        }
    }

    /// Other Spaces may still show a recent picture, so keep a few.
    static func removeOldPictures(keeping url: URL) {
        let files = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("lockscreen-") && $0.lastPathComponent != url.lastPathComponent }
            .sorted { modified($0) > modified($1) }
        for file in files.dropFirst(7) { try? FileManager.default.removeItem(at: file) }
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    /// Another file under the same name is another picture.
    private static func stamp(_ path: String) -> String {
        let info = try? FileManager.default.attributesOfItem(atPath: path)
        return "\(info?[.size] as? Int ?? 0)|\(Int((info?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0))"
    }

    /// FNV-1a: unlike `hashValue` it is the same after a restart.
    static func stableHash(_ text: String) -> String {
        String(text.utf8.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 }, radix: 16)
    }
}
