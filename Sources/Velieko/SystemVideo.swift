import AppKit
import AVFoundation
import Metal
import QuartzCore
import VideoToolbox

/// What macOS' own wallpaper player needs from a movie.
///
/// When the screen wakes or the screen saver stops, that player slows the movie
/// down to a stop, and for that it drops frames nothing else depends on. Only a
/// movie stored in two layers tells it which frames those are. With any other
/// movie the player gives up for good the first time it has to stop: the lock
/// screen then stays frozen or black until the Mac restarts.
enum SystemMovieFormat {
    static func compression(size: CGSize, framesPerSecond: Double) -> [String: Any] {
        let key = kVTCompressionPropertyKey_BaseLayerFrameRate as String
        var supported: CFDictionary?
        VTCopySupportedPropertyDictionaryForEncoder(width: Int32(size.width), height: Int32(size.height), codecType: kCMVideoCodecType_HEVC,
                                                    encoderSpecification: nil, encoderIDOut: nil, supportedPropertiesOut: &supported)
        // Asking an encoder for something it does not know ends the app.
        guard let supported = supported as? [String: Any], supported[key] != nil else { return [:] }
        return [key: framesPerSecond / 2, AVVideoExpectedSourceFrameRateKey: framesPerSecond]
    }
}

/// Renders the current wallpaper to a short looping HEVC movie, so macOS itself
/// can play it on the lock screen and as the screen saver.
final class WallpaperMovieExporter {
    private var cancelled = false
    private var copy: LighterCopy?

    func cancel() {
        cancelled = true
        copy?.cancel()
    }

    /// How long a quick movie is. It is made in a moment, so the change can be
    /// seen right away while the whole movie is still being made.
    private static let quickSeconds = 8.0
    /// The quick movie turned out to hold everything already.
    private(set) var isWhole = false

    /// Completion runs on the main thread; it is not called after `cancel()`.
    func export(_ source: SystemVideoSource, quick: Bool = false, to url: URL, completion: @escaping (Bool) -> Void) {
        try? FileManager.default.removeItem(at: url)
        let finish: (Bool) -> Void = { [weak self] ok in
            DispatchQueue.main.async {
                guard let self, !self.cancelled else { return }
                completion(ok)
            }
        }
        switch source {
        case let .video(item, speed, quality, fit):
            Task { finish(await self.exportVideo(item, speed: speed, quality: quality, fit: fit, quick: quick, to: url)) }
        case let .drawn(template, part):
            exportDrawn(template, part, seconds: quick ? 4 : 20, to: url, completion: finish)
        }
    }

    private func exportVideo(_ item: VideoItem, speed: Double, quality: Quality, fit: WallpaperFit, quick: Bool, to url: URL) async -> Bool {
        let asset = AVURLAsset(url: URL(fileURLWithPath: item.path))
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let duration = try? await asset.load(.duration),
              let transform = try? await track.load(.preferredTransform) else { return false }
        let length = CMTimeGetSeconds(duration)
        let end = item.trimEnd > item.trimStart ? min(item.trimEnd, length) : length
        let start = min(max(item.trimStart, 0), max(end - 0.1, 0))
        func range(_ from: Double, _ to: Double) -> CMTimeRange {
            CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 60_000), end: CMTime(seconds: to, preferredTimescale: 60_000))
        }
        let cut: LoopFinder.Cut
        if quick, end - start > Self.quickSeconds + 4 {
            cut = .after(Self.quickSeconds)
        } else {
            cut = await LoopFinder.cut(asset, track, from: start, to: end) { [weak self] in self?.cancelled ?? true }
            isWhole = true
        }
        guard !cancelled else { return false }
        let composition = AVMutableComposition()
        func add(_ range: CMTimeRange, at time: CMTime) -> Bool {
            guard let output = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                  (try? output.insertTimeRange(range, of: track, at: time)) != nil else { return false }
            output.preferredTransform = transform
            return true
        }
        let rate = speed > 0 ? speed : 1
        var fade = 0.0
        switch cut {
        case .whole:
            guard add(range(start, end), at: .zero) else { return false }
        case let .after(seconds):
            // Starts a second in. The last second turns into the one that was
            // skipped, so the end runs straight on into the beginning.
            let main = range(start + LoopFinder.fade, start + seconds + LoopFinder.fade)
            let opening = range(start, start + LoopFinder.fade)
            guard add(main, at: .zero), add(opening, at: main.duration - opening.duration) else { return false }
            fade = LoopFinder.fade / rate
        }
        if abs(rate - 1) > 0.02 {
            let all = CMTimeRange(start: .zero, duration: composition.duration)
            composition.scaleTimeRange(all, toDuration: CMTimeMultiplyByFloat64(all.duration, multiplier: 1 / rate))
        }
        // Sound is left out on purpose: a lock screen must stay silent.
        guard !cancelled, let copy = await LighterCopy(of: composition, quality: quality, withSound: false, forSystem: true, fade: fade, part: { fit.isStandard ? nil : fit.seen(of: $0, on: WallpaperFit.systemShape) }) else { return false }
        self.copy = copy
        if cancelled { return false }
        return await copy.write(to: url, type: .mov) == .done
    }

    // MARK: - Templates and photos

    private static let size = CGSize(width: 2560, height: 1440)
    private static let framesPerSecond = 30

    /// Draws the Core Animation layers frame by frame on the GPU.
    private func exportDrawn(_ template: WallpaperTemplate, _ part: DayPart, seconds: Int, to url: URL, completion: @escaping (Bool) -> Void) {
        let size = (template.hasPicture ? template.fit : WallpaperFit()).systemSize(Self.size)
        let width = Int(size.width), height = Int(size.height)
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return completion(false) }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: SystemMovieFormat.compression(size: size, framesPerSecond: Double(Self.framesPerSecond))
                .merging([AVVideoAverageBitRateKey: 24_000_000]) { _, new in new }
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferMetalCompatibilityKey as String: true
        ])
        writer.add(input)
        guard writer.startWriting() else { return completion(false) }
        writer.startSession(atSourceTime: .zero)
        var textureCache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache)

        let view = WallpaperView(frame: CGRect(origin: .zero, size: size), template: template, waitsForPicture: true)
        view.show(minute: part.typicalMinute)
        view.layout()
        guard let textureCache, let layer = view.layer else { return completion(false) }
        layer.frame = CGRect(origin: .zero, size: size)
        // Metal textures start at the top, layers at the bottom: turn it over.
        let flipped = CALayer()
        flipped.frame = layer.frame
        flipped.sublayerTransform = CATransform3DMakeScale(1, -1, 1)
        flipped.addSublayer(layer)

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        guard let first = device.makeTexture(descriptor: descriptor) else { return completion(false) }
        let renderer = CARenderer(mtlTexture: first, options: [
            kCARendererColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            kCARendererMetalCommandQueue: queue
        ])
        renderer.layer = flipped
        renderer.bounds = CGRect(origin: .zero, size: size)
        // Animations only start running once the renderer owns the layers.
        CATransaction.flush()
        let base = CACurrentMediaTime()
        let total = Self.framesPerSecond * seconds
        var frame = 0

        // Runs on the main queue in small steps so the app stays responsive.
        func step() {
            guard !cancelled else { view.stop(); writer.cancelWriting(); return }
            // A full disk, for example: it would wait for ever.
            guard writer.status == .writing else { view.stop(); return completion(false) }
            for _ in 0..<2 where input.isReadyForMoreMediaData && frame < total {
                var buffer: CVPixelBuffer?
                var wrapped: CVMetalTexture?
                guard let pool = adaptor.pixelBufferPool,
                      CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer,
                      CVMetalTextureCacheCreateTextureFromImage(nil, textureCache, buffer, nil, .bgra8Unorm, width, height, 0, &wrapped) == kCVReturnSuccess,
                      let wrapped, let texture = CVMetalTextureGetTexture(wrapped) else {
                    view.stop(); writer.cancelWriting(); return completion(false)
                }
                renderer.setDestination(texture)
                renderer.beginFrame(atTime: base + Double(frame) / Double(Self.framesPerSecond), timeStamp: nil)
                renderer.addUpdate(renderer.bounds)
                renderer.render()
                renderer.endFrame()
                // CARenderer commits on `queue`; an empty buffer behind it tells us it is done.
                if let fence = queue.makeCommandBuffer() { fence.commit(); fence.waitUntilCompleted() }
                adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(Self.framesPerSecond)))
                frame += 1
            }
            if frame < total {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.004) { step() }
            } else {
                view.stop()
                input.markAsFinished()
                writer.finishWriting { completion(writer.status == .completed) }
            }
        }
        DispatchQueue.main.async { step() }
    }
}

enum SystemVideoSource {
    case video(VideoItem, speed: Double, quality: Quality, fit: WallpaperFit)
    /// The part of the day decides the light; it is made again for the next part.
    case drawn(WallpaperTemplate, DayPart)

    init(_ content: WallpaperSettings.Content, settings: WallpaperSettings) {
        if let item = content.movie {
            self = .video(item, speed: item.speed, quality: settings.quality, fit: content.fit)
        } else {
            self = .drawn(content.drawn, .now)
        }
    }

    /// The video or photo it is made from; templates need none.
    var path: String? {
        switch self {
        case let .video(item, _, _, _): return item.path
        case let .drawn(template, _): return template.photo?.path
        }
    }

    /// A part of a wallpaper is cut out for the shape of the screen; the whole one fits every screen.
    private static func key(_ fit: WallpaperFit) -> String { fit.isStandard ? "" : fit.key + String(format: "|%.3f", WallpaperFit.systemShape) }

    /// Changes whenever the movie has to be rendered again.
    var key: String {
        switch self {
        case let .video(item, speed, quality, fit):
            return "video|4|\(item.path)|\(item.trimStart)|\(item.trimEnd)|\(String(format: "%.2f", speed))|\(quality.height)|\(quality.fps)" + Self.key(fit)
        case let .drawn(template, part):
            let light = template.livesThroughDay ? part.rawValue : "off"
            guard let photo = template.photo else { return "template|2|\(template.id)|\(light)" + (template.hasPicture ? Self.key(template.fit) : "") }
            return "photo|2|\(photo.path)|\(template.animation.rawValue)|\(template.amount)|\(template.zooms)|\(light)" + Self.key(template.fit)
        }
    }
}

/// macOS' own record of wallpapers and screen savers
/// (`com.apple.wallpaper/Store/Index.plist`). The format is undocumented:
/// everything here is careful to leave unknown content untouched.
enum WallpaperIndex {
    enum Slot: String { case desktop = "Desktop", idle = "Idle" }
    typealias Node = [String: Any]

    static let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.apple.wallpaper", isDirectory: true)
    /// The agent needs a moment to come back after a change.
    private(set) static var lastWrite = Date.distantPast
    static var url: URL { root.appendingPathComponent("Store/Index.plist") }

    static func read(_ url: URL = url) -> Node? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? Node
    }

    static func write(_ node: Node) -> Bool {
        guard let data = try? PropertyListSerialization.data(fromPropertyList: node, format: .binary, options: 0),
              (try? data.write(to: url, options: .atomic)) != nil else { return false }
        guard AppInfo.isRealHome else { return true }
        // The agent restarts by itself and reads the new choice.
        let kill = Process()
        kill.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        kill.arguments = ["WallpaperAgent"]
        kill.standardError = FileHandle.nullDevice
        try? kill.run()
        lastWrite = Date()
        return true
    }

    /// Calls `body` for every screen/Space entry, with its path in the file.
    static func mapEntries(_ node: Node, path: [String] = [], _ body: (Node, [String]) -> Node) -> Node {
        if node["Type"] is String { return body(node, path) }
        var result = node
        for (key, value) in node {
            if let child = value as? Node { result[key] = mapEntries(child, path: path + [key], body) }
        }
        return result
    }

    static func entry(in node: Node?, at path: [String]) -> Node? {
        path.reduce(node) { $0?[$1] as? Node }
    }

    static func content(_ entry: Node?, _ slot: Slot) -> Node? {
        (entry?[slot.rawValue] ?? entry?["Linked"]) as? Node
    }

    static func configuration(_ slot: Node?) -> (provider: String, values: Node)? {
        guard let content = slot?["Content"] as? Node,
              let choice = (content["Choices"] as? [Node])?.first,
              let provider = choice["Provider"] as? String else { return nil }
        let data = choice["Configuration"] as? Data ?? Data()
        let values = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? Node
        return (provider, values ?? [:])
    }

    static func aerial(_ id: String) -> Node {
        choice("com.apple.wallpaper.choice.aerials", ["assetID": id])
    }

    static func image(_ url: URL) -> Node {
        choice("com.apple.wallpaper.choice.image", ["type": "imageFile", "url": ["relative": url.absoluteString]])
    }

    private static func choice(_ provider: String, _ configuration: Node) -> Node {
        func plist(_ value: Any) -> Data {
            (try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)) ?? Data()
        }
        return [
            "Content": [
                "Choices": [["Configuration": plist(configuration), "Files": [Any](), "Provider": provider] as Node],
                "EncodedOptionValues": plist(["values": Node()]),
                "Shuffle": "$null"
            ] as Node,
            "LastSet": Date(), "LastUse": Date()
        ]
    }

    /// Replaces one slot and splits "linked" entries (same picture for desktop
    /// and screen saver) so the other slot keeps what it had.
    static func set(_ value: Node, slot: Slot, in entry: Node) -> Node {
        var entry = entry
        if let linked = entry.removeValue(forKey: "Linked") {
            entry["Desktop"] = linked
            entry["Idle"] = linked
            entry["Type"] = "individual"
        }
        if entry[slot.rawValue] == nil {
            // "AllSpacesAndDisplays" only holds the slot that applies everywhere.
            return entry
        }
        entry[slot.rawValue] = value
        return entry
    }
}

/// The desktop picture the user has in macOS itself, to show in the preview while Velieko is off.
/// Only read, never changed.
enum OwnDesktop {
    /// A still of the user's own desktop, or nil when there is nothing good to show.
    static func image(_ done: @escaping (NSImage?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let image = find()
            DispatchQueue.main.async { done(image) }
        }
    }

    private static func find() -> NSImage? {
        if let id = aerialID() {
            // A moving wallpaper of Apple: a frame of its movie, or its small picture. Ours is not the user's own.
            let movie = WallpaperIndex.root.appendingPathComponent("aerials/videos/\(id).mov")
            if FileManager.default.fileExists(atPath: movie.path) {
                if AssetFile.isOurs(movie) { return nil }
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 1600, height: 1600)
                if let frame = try? generator.copyCGImage(at: CMTime(seconds: 2, preferredTimescale: 600), actualTime: nil) {
                    return NSImage(cgImage: frame, size: .zero)
                }
            }
            return NSImage(contentsOf: WallpaperIndex.root.appendingPathComponent("aerials/thumbnails/\(id).png"))
        }
        guard let screen = NSScreen.main ?? NSScreen.screens.first, let url = NSWorkspace.shared.desktopImageURL(for: screen),
              !url.standardizedFileURL.path.hasPrefix(AppInfo.supportDirectory.standardizedFileURL.path) else { return nil }
        // A desktop picture can be 6K or more; the preview needs far less.
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 1600, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }

    /// The number of Apple's moving wallpaper on the desktop, if that is what macOS shows there.
    private static func aerialID() -> String? {
        guard let index = WallpaperIndex.read() else { return nil }
        var found: String?
        _ = WallpaperIndex.mapEntries(index) { entry, path in
            if found == nil || path.first == "AllSpacesAndDisplays",
               let config = WallpaperIndex.configuration(WallpaperIndex.content(entry, .desktop)), config.provider.hasSuffix(".aerials"),
               let id = config.values["assetID"] as? String, SystemVideoController.isAssetID(id) { found = id }
            return entry
        }
        return found
    }
}

/// Marks our movie so macOS leaves it alone, and so we recognise it.
///
/// macOS notes on each moving wallpaper where it was downloaded. When that note
/// is missing or differs from its own list, it downloads Apple's video again and
/// puts it in place of ours.
private enum AssetFile {
    private static let ours = "io.github.catelixs.velieko", address = "SourceURL"

    /// Apple's list of moving wallpapers on this Mac, in its own order.
    static func assets() -> [[String: Any]] {
        let url = WallpaperIndex.root.appendingPathComponent("aerials/manifest/entries.json")
        guard let data = try? Data(contentsOf: url),
              let list = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["assets"] as? [[String: Any]] else { return [] }
        return list
    }

    /// Apple's list: number of the video -> address.
    static func addresses() -> [String: String] {
        assets().reduce(into: [:]) { result, asset in
            guard let id = asset["id"] as? String,
                  let address = asset.first(where: { $0.key.hasPrefix("url-") })?.value as? String else { return }
            result[id] = address
        }
    }

    static func mark(_ file: URL, address text: String?) {
        set(ours, "1", file)
        if let text { set(address, text, file) }
    }

    static func isOurs(_ file: URL) -> Bool { getxattr(file.path, ours, nil, 0, 0, 0) > 0 }

    static func get(_ name: String, _ file: URL) -> String? {
        let size = getxattr(file.path, name, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard getxattr(file.path, name, &bytes, size, 0, 0) == size else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func set(_ name: String, _ value: String, _ file: URL) {
        let bytes = Array(value.utf8)
        setxattr(file.path, name, bytes, bytes.count, 0, 0)
    }
}

/// Movies that were made before, so going back to a wallpaper takes no time.
private final class MovieLibrary {
    /// One movie is about 15 to 40 MB.
    private static let most = 6
    private let folder = AppInfo.supportDirectory.appendingPathComponent("system-videos", isDirectory: true)
    private static let key = "io.github.catelixs.velieko.key", origin = "io.github.catelixs.velieko.origin"
    private var files: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []).filter { $0.pathExtension == "mov" }
    }

    private func url(_ key: String) -> URL { folder.appendingPathComponent(StaticWallpaperRenderer.stableHash(key) + ".mov") }

    func file(_ key: String) -> URL? {
        let url = url(key)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func temporaryFile() -> URL {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("part-\(UUID().uuidString).part.mov")
    }

    func removeTemporaryFiles() {
        for file in files where file.lastPathComponent.hasPrefix("part-") { try? FileManager.default.removeItem(at: file) }
        // Until 1.0.1 they were made here.
        for file in (try? FileManager.default.contentsOfDirectory(atPath: AppInfo.supportDirectory.path)) ?? []
        where file.hasPrefix("system-video-") && file.hasSuffix(".mov") {
            try? FileManager.default.removeItem(at: AppInfo.supportDirectory.appendingPathComponent(file))
        }
    }

    func add(_ temporary: URL, as key: String, from path: String?) -> Bool {
        let url = url(key)
        try? FileManager.default.removeItem(at: url)
        guard (try? FileManager.default.moveItem(at: temporary, to: url)) != nil else { return false }
        AssetFile.set(Self.key, key, url)
        if let path { AssetFile.set(Self.origin, path, url) }
        return true
    }

    /// Keeps the newest ones. Quick movies, and movies of a video that was
    /// removed, go as soon as they are not used.
    func tidy(keeping keys: [String]) {
        let keep = Set(keys.map { url($0).lastPathComponent })
        for name in keep { try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: folder.appendingPathComponent(name).path) }
        func date(_ url: URL) -> Date { (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .distantPast }
        var left = Self.most
        for file in files.sorted(by: { date($0) > date($1) }) {
            left -= 1
            if keep.contains(file.lastPathComponent) { continue }
            let origin = AssetFile.get(Self.origin, file)
            if left < 0 || AssetFile.get(Self.key, file)?.hasPrefix("quick|") != false || origin.map({ !FileManager.default.fileExists(atPath: $0) }) == true {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    func empty() { try? FileManager.default.removeItem(at: folder) }

    #if DEBUG
    var keysForTest: [String] { files.compactMap { AssetFile.get(Self.key, $0) } }
    #endif
}

/// Puts the exported movies on the lock screen and/or screen saver.
///
/// macOS plays its own moving wallpapers from a folder in the user's Library.
/// The app places its movie there under the number of one of Apple's plain
/// "Mac" videos that the user has not downloaded. Nothing of Apple's is
/// changed, and switching the option off removes the movie again.
final class SystemVideoController {
    /// The movie in use for one place.
    private struct Movie: Codable, Equatable {
        var key = ""
        var assetID = ""
    }

    private struct State: Codable {
        var lock: Movie?
        var saver: Movie?

        init() {}
        private enum Keys: String, CodingKey { case lock, saver, key, assetID, desktop, idle }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            // A number that is not one of Apple's (for example `../../file`) is never used as a file name.
            lock = try c.decodeIfPresent(Movie.self, forKey: .lock).flatMap { SystemVideoController.isAssetID($0.assetID) ? $0 : nil }
            saver = try c.decodeIfPresent(Movie.self, forKey: .saver).flatMap { SystemVideoController.isAssetID($0.assetID) ? $0 : nil }
            // Until 0.7 both places shared one movie.
            if let id = try c.decodeIfPresent(String.self, forKey: .assetID), SystemVideoController.isAssetID(id) {
                let movie = Movie(key: try c.decodeIfPresent(String.self, forKey: .key) ?? "", assetID: id)
                if try c.decodeIfPresent(Bool.self, forKey: .desktop) == true { lock = movie }
                if try c.decodeIfPresent(Bool.self, forKey: .idle) == true { saver = movie }
            }
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: Keys.self)
            try c.encodeIfPresent(lock, forKey: .lock)
            try c.encodeIfPresent(saver, forKey: .saver)
        }

        subscript(slot: WallpaperIndex.Slot) -> Movie? { slot == .desktop ? lock : saver }
        var movies: [Movie] { [lock, saver].compactMap { $0 } }
    }

    /// Two in use and two to change to: macOS caches the first frame per file.
    private static let pool = [
        "DD7690D7-1B94-4FAA-910C-993C182B6874", "C42AADA1-9110-472A-BF86-B1EF306DA846",
        "94383DC9-59D3-43EC-9E8E-A783DA633E06", "D8C8FC8B-9D11-4803-944F-DF284B35FE58"
    ]

    /// Numbers macOS knows on this Mac: another macOS version has another
    /// list, and a number it does not know shows nothing. First our usual
    /// ones, then those that never come up by chance in Apple's shuffle.
    static func candidates() -> [String] {
        let assets = AssetFile.assets()
        guard !assets.isEmpty else { return pool }
        let known = assets.compactMap { $0["id"] as? String }
        let quiet = assets.filter { $0["includeInShuffle"] as? Bool == false }.compactMap { $0["id"] as? String }
        var list = pool.filter(known.contains)
        for id in quiet + known where !list.contains(id) { list.append(id) }
        return list
    }

    private let support = AppInfo.supportDirectory
    private var stateURL: URL { support.appendingPathComponent("system-video.json") }
    private var backupURL: URL { support.appendingPathComponent("wallpaper-index-backup.plist") }
    private var videos: URL { WallpaperIndex.root.appendingPathComponent("aerials/videos", isDirectory: true) }
    private func file(_ id: String) -> URL { videos.appendingPathComponent("\(id).mov") }

    /// Apple's numbers for moving wallpapers only have letters, digits and dashes.
    static func isAssetID(_ id: String) -> Bool {
        (1...64).contains(id.count) && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    /// Removes movies of ours that are not used any more; never a file of macOS or of someone else.
    private func removeGone(_ gone: Set<String>) {
        for id in gone where Self.isAssetID(id) && AssetFile.isOurs(file(id)) { try? FileManager.default.removeItem(at: file(id)) }
    }

    private var state = State()
    private let library = MovieLibrary()
    private var exporter: WallpaperMovieExporter?
    /// Starts after a short pause, or checks or repeats something later.
    private var start: DispatchWorkItem?
    private var check: DispatchWorkItem?
    private var failures = 0
    /// What is being made now, for which set of places.
    private var pending: [String]?
    /// Something was left undone: making it failed (often because the Mac went
    /// to sleep), or it was ready while the lock screen was showing.
    private(set) var isUnfinished = false
    /// Keeps the Mac awake while a movie is being made.
    private var activity: NSObjectProtocol?
    /// macOS' wallpaper process starts again after a change. Doing that behind
    /// the lock screen or screen saver leaves it black.
    var isLocked: () -> Bool = { false }
    var onStatus: ((String) -> Void)?
    /// What keeps going wrong, or nil once it works.
    var onProblem: ((String?) -> Void)?
    /// After the last try: the moving version does not work here.
    var onGaveUp: (() -> Void)?

    init() {
        if let data = try? Data(contentsOf: stateURL), let saved = try? JSONDecoder().decode(State.self, from: data) {
            state = saved
        }
        #if DEBUG
        Self.forTest = self
        #endif
    }

    #if DEBUG
    static weak var forTest: SystemVideoController?
    var lockKey: String? { state.lock?.key }
    var saverKey: String? { state.saver?.key }
    func hasMovie(_ text: String) -> Bool { library.keysForTest.contains { $0.contains(text) } }
    var isBusy: Bool { pending != nil }
    func removeGoneForTest(_ ids: Set<String>) { removeGone(ids) }
    func loadStateForTest(_ data: Data) -> [String] { ((try? JSONDecoder().decode(State.self, from: data))?.movies ?? []).map(\.assetID) }
    var videosForTest: URL { videos }
    #endif

    var isSupported: Bool { Self.isPossible }

    /// macOS 14 and newer keep moving wallpapers in a folder that only appears
    /// once the Mac has its list of Apple's moving wallpapers.
    static var isPossible: Bool {
        guard #available(macOS 14, *) else { return false }
        let videos = WallpaperIndex.root.appendingPathComponent("aerials/videos", isDirectory: true)
        return FileManager.default.fileExists(atPath: videos.path) && WallpaperIndex.read() != nil
    }
    var diagnostics: [String: Any] {
        ["lock": state.lock?.assetID ?? "", "saver": state.saver?.assetID ?? "", "rendering": pending != nil, "lockKey": state.lock?.key ?? "", "saverKey": state.saver?.key ?? "", "unfinished": isUnfinished,
         "filesAreOurs": state.movies.allSatisfy { AssetFile.isOurs(file($0.assetID)) }]
    }

    /// Keeps a copy of the user's own wallpaper and screen saver choices from
    /// before the app touched them.
    func backUpIfNeeded() {
        guard !FileManager.default.fileExists(atPath: backupURL.path),
              FileManager.default.fileExists(atPath: WallpaperIndex.url.path) else { return }
        try? FileManager.default.copyItem(at: WallpaperIndex.url, to: backupURL)
    }

    /// `now`: nobody is trying things out, so don't wait for another choice.
    func apply(settings: WallpaperSettings, now: Bool = false) {
        let lock = settings.liveLockScreen && settings.onLock ? SystemVideoSource(settings.lockContent, settings: settings) : nil
        let saver = settings.useAsScreenSaver ? SystemVideoSource(settings.saverContent, settings: settings) : nil
        isUnfinished = false
        guard lock != nil || saver != nil else {
            cancelExport()
            if !state.movies.isEmpty, isLocked() {
                isUnfinished = true // once the screen is back
                return
            }
            onProblem?(nil)
            if !state.movies.isEmpty { commit(lock: nil, saver: nil) }
            library.empty()
            return
        }
        guard isSupported else {
            onProblem?(L("macOS has no moving wallpapers ready on this Mac yet"))
            return
        }
        let wanted = [lock?.key ?? "", saver?.key ?? ""]
        guard pending != wanted else { return }
        cancelExport()
        failures = 0
        pending = wanted
        // Someone trying out wallpapers: only the one they stop at is made.
        after(now ? 0 : 0.6, &start) { [weak self] in self?.make(lock, saver, wanted) }
    }

    private func after(_ seconds: Double, _ slot: inout DispatchWorkItem?, _ body: @escaping () -> Void) {
        slot?.cancel()
        let item = DispatchWorkItem(block: body)
        slot = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private static func quick(_ key: String) -> String { "quick|" + key }

    private func has(_ key: String) -> Bool { library.file(key) != nil || inUse(key) != nil }

    /// In steps: first a quick movie for every place that has none, which is
    /// shown right away; then the whole movies, which take their place.
    private func make(_ lock: SystemVideoSource?, _ saver: SystemVideoSource?, _ wanted: [String]) {
        pending = wanted
        let sources = [lock, saver].compactMap { $0 }
        let missing = sources.filter { !has($0.key) }
        let quick = missing.first { !has(Self.quick($0.key)) }
        if quick == nil {
            func best(_ source: SystemVideoSource?) -> String? { source.map { has($0.key) ? $0.key : Self.quick($0.key) } }
            show(lock: best(lock), saver: best(saver))
        }
        guard let source = quick ?? missing.first else {
            pending = nil
            endActivity()
            if !isUnfinished { onProblem?(nil) }
            library.tidy(keeping: wanted + state.movies.map(\.key))
            return
        }
        if quick != nil { onStatus?(L("Changing the lock screen or screen saver…")) }
        if activity == nil { activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Making the lock screen movie") }
        let exporter = WallpaperMovieExporter()
        self.exporter = exporter
        let temporary = library.temporaryFile()
        exporter.export(source, quick: quick != nil, to: temporary) { [weak self, weak exporter] ok in
            guard let self else { return }
            let key = quick != nil && exporter?.isWhole != true ? Self.quick(source.key) : source.key
            self.exporter = nil
            guard ok, self.library.add(temporary, as: key, from: source.path) else {
                try? FileManager.default.removeItem(at: temporary)
                return self.failed(lock, saver, wanted)
            }
            self.make(lock, saver, wanted)
        }
    }

    /// Puts movies from the library in place, unless they are there already.
    private func show(lock: String?, saver: String?) {
        isUnfinished = false
        let same = state.lock?.key == lock && state.saver?.key == saver
            && state.movies.allSatisfy { AssetFile.isOurs(file($0.assetID)) } && isStillSelected()
        guard !same else { return }
        if isLocked() {
            isUnfinished = true
            return
        }
        var placed: [String: Movie] = [:]
        for key in [lock, saver].compactMap({ $0 }) where placed[key] == nil {
            guard let movie = inUse(key) ?? place(key, besides: placed.values.map(\.assetID)) else {
                isUnfinished = true
                onProblem?(L("The lock screen or screen saver could not be changed. Velieko tries again later."))
                onGaveUp?()
                return
            }
            placed[key] = movie
        }
        commit(lock: lock.flatMap { placed[$0] }, saver: saver.flatMap { placed[$0] })
        if !isUnfinished {
            onProblem?(nil)
            onStatus?(L("Lock screen and screen saver are ready"))
        }
    }

    /// The movie macOS plays now, if it is this one and still ours.
    private func inUse(_ key: String) -> Movie? {
        state.movies.first { $0.key == key && AssetFile.isOurs(file($0.assetID)) }
    }

    /// Copies a movie to a free place. On a Mac's own disk that takes no extra room.
    private func place(_ key: String, besides taken: [String]) -> Movie? {
        guard let source = library.file(key), let id = freeAssetID(besides: taken) else { return nil }
        let target = file(id)
        try? FileManager.default.removeItem(at: target) // only ever our own, see `freeAssetID`
        guard (try? FileManager.default.copyItem(at: source, to: target)) != nil else { return nil }
        AssetFile.mark(target, address: AssetFile.addresses()[id])
        return Movie(key: key, assetID: id)
    }

    private func endActivity() {
        activity.map(ProcessInfo.processInfo.endActivity)
        activity = nil
    }

    /// Tries twice more by itself. What was on the lock screen stays there.
    private func failed(_ lock: SystemVideoSource?, _ saver: SystemVideoSource?, _ wanted: [String]) {
        failures += 1
        if failures < 3 {
            return after(5, &start) { [weak self] in self?.make(lock, saver, wanted) }
        }
        pending = nil
        isUnfinished = true
        endActivity()
        onProblem?(L("The lock screen or screen saver could not be changed. Velieko tries again later."))
        // Behind the lock screen the Mac may just be going to sleep: that says
        // nothing about the movie, so it is made again when the screen is back.
        if !isLocked() { onGaveUp?() }
    }

    private func cancelExport() {
        start?.cancel()
        exporter?.cancel()
        exporter = nil
        pending = nil
        endActivity()
        library.removeTemporaryFiles()
    }

    /// A number without a file, or with a left-over file of ours: a video the
    /// user downloaded is never replaced.
    private func freeAssetID(besides taken: [String]) -> String? {
        let used = Set(state.movies.map(\.assetID) + taken)
        return Self.candidates().first {
            !used.contains($0) && (!FileManager.default.fileExists(atPath: file($0).path) || AssetFile.isOurs(file($0)))
        }
    }

    /// False when anything else than our movie is chosen: something the user
    /// picked in System Settings, or a still picture of ours that stayed behind.
    private func isStillSelected() -> Bool {
        guard let index = WallpaperIndex.read() else { return false }
        var ok = true
        _ = WallpaperIndex.mapEntries(index) { entry, _ in
            for slot in [WallpaperIndex.Slot.desktop, .idle]
            where state[slot] != nil && (entry[slot.rawValue] != nil || entry["Linked"] != nil) && !hasMovie(entry, slot) { ok = false }
            return entry
        }
        return ok
    }

    private func hasMovie(_ entry: WallpaperIndex.Node, _ slot: WallpaperIndex.Slot) -> Bool {
        WallpaperIndex.configuration(WallpaperIndex.content(entry, slot))?.values["assetID"] as? String == state[slot]?.assetID
    }

    /// Something broke without the user choosing it: our movie is gone, a still
    /// picture of ours came in its place, or the chosen picture does not exist
    /// any more (macOS then shows nothing). A picture the user picked stays.
    var isBroken: Bool {
        guard pending == nil, !state.movies.isEmpty, let index = WallpaperIndex.read() else { return false }
        var broken = !state.movies.allSatisfy { AssetFile.isOurs(file($0.assetID)) }
        _ = WallpaperIndex.mapEntries(index) { entry, _ in
            for slot in [WallpaperIndex.Slot.desktop, .idle] where state[slot] != nil {
                guard let content = WallpaperIndex.content(entry, slot), !hasMovie(entry, slot) else { continue }
                if isOurs(entry, slot) || !hasPicture(content) { broken = true }
            }
            return entry
        }
        return broken
    }

    private func isOurs(_ entry: WallpaperIndex.Node?, _ slot: WallpaperIndex.Slot) -> Bool {
        guard let config = WallpaperIndex.configuration(WallpaperIndex.content(entry, slot)) else { return false }
        if let id = config.values["assetID"] as? String { return id == state[slot]?.assetID }
        if let file = (config.values["url"] as? WallpaperIndex.Node)?["relative"] as? String {
            // The second folder is from before the app was renamed.
            return file.contains("/Application%20Support/Velieko/") || file.contains("/Application%20Support/LiveWallpaper/")
        }
        return false
    }

    private func commit(lock: Movie?, saver: Movie?) {
        backUpIfNeeded()
        guard write(lock: lock, saver: saver) else {
            isUnfinished = true
            onProblem?(L("The macOS setting could not be changed"))
            return
        }
        let before = state
        let old = Set(state.movies.map(\.assetID))
        state = State()
        state.lock = lock
        state.saver = saver
        if let data = try? JSONEncoder().encode(state) { try? data.write(to: stateURL, options: .atomic) }
        let gone = old.subtracting(state.movies.map(\.assetID))
        removeGone(gone)
        confirm(before, gone, triesLeft: 2)
    }

    /// macOS' own process can save its older choice over ours just when it
    /// stops, so look whether the change is still there a little later.
    private func confirm(_ before: State, _ gone: Set<String>, triesLeft: Int) {
        after(4, &check) { [weak self] in
            guard let self, triesLeft > 0 else { return }
            guard !self.isStillSelected() || self.isUsed(gone) else { return }
            if self.isLocked() { return self.confirm(before, gone, triesLeft: triesLeft) }
            let now = self.state
            // What is left of the old choice is only recognised as it was then.
            self.state = before
            _ = self.write(lock: now.lock, saver: now.saver)
            self.state = now
            self.confirm(before, gone, triesLeft: triesLeft - 1)
        }
    }

    private func isUsed(_ ids: Set<String>) -> Bool {
        guard !ids.isEmpty, let index = WallpaperIndex.read() else { return false }
        var found = false
        _ = WallpaperIndex.mapEntries(index) { entry, _ in
            for slot in [WallpaperIndex.Slot.desktop, .idle] {
                if let id = WallpaperIndex.configuration(WallpaperIndex.content(entry, slot))?.values["assetID"] as? String, ids.contains(id) { found = true }
            }
            return entry
        }
        return found
    }

    private func write(lock: Movie?, saver: Movie?) -> Bool {
        guard let index = WallpaperIndex.read() else { return false }
        let updated = WallpaperIndex.mapEntries(index) { entry, path in
            var entry = entry
            for (slot, movie) in [(WallpaperIndex.Slot.desktop, lock), (.idle, saver)] {
                if let movie {
                    entry = WallpaperIndex.set(WallpaperIndex.aerial(movie.assetID), slot: slot, in: entry)
                } else if state[slot] != nil, isOurs(entry, slot), let original = original(slot, at: path) {
                    entry = WallpaperIndex.set(original, slot: slot, in: entry)
                }
            }
            return entry
        }
        return WallpaperIndex.write(updated)
    }

    /// False when the picture has been thrown away since: macOS shows nothing then.
    private func hasPicture(_ content: WallpaperIndex.Node) -> Bool {
        guard let address = (WallpaperIndex.configuration(content)?.values["url"] as? WallpaperIndex.Node)?["relative"] as? String,
              let url = URL(string: address), url.isFileURL else { return true }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// The user's own choice for this slot, from before the app changed it.
    private func original(_ slot: WallpaperIndex.Slot, at path: [String]) -> WallpaperIndex.Node? {
        let backup = WallpaperIndex.read(backupURL)
        for candidate in [path, ["SystemDefault"], ["AllSpacesAndDisplays"]] {
            let entry = WallpaperIndex.entry(in: backup, at: candidate)
            if let content = WallpaperIndex.content(entry, slot), !isOurs(entry, slot), hasPicture(content) { return content }
        }
        guard slot == .desktop else { return nil }
        // The backup may date from after the first still picture; the app also
        // remembers the original picture by path.
        let paths = (try? Data(contentsOf: support.appendingPathComponent("original-wallpapers.json")))
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        let path = paths.values.first { FileManager.default.fileExists(atPath: $0) && !$0.hasPrefix(support.path) && !$0.hasPrefix(Migration.oldSupport.path) }
            ?? "/System/Library/CoreServices/DefaultDesktop.heic"
        return WallpaperIndex.image(URL(fileURLWithPath: path))
    }

    /// Restores the user's own desktop picture on every screen and Space.
    /// Returns false when there is no usable backup.
    func restoreDesktop() -> Bool {
        guard let index = WallpaperIndex.read() else { return false }
        var missing = false
        let updated = WallpaperIndex.mapEntries(index) { entry, path in
            guard isOurs(entry, .desktop) else { return entry }
            guard let original = original(.desktop, at: path) else { missing = true; return entry }
            return WallpaperIndex.set(original, slot: .desktop, in: entry)
        }
        return !missing && WallpaperIndex.write(updated)
    }

    /// Forget the backup once nothing of the user's is replaced any more, so a
    /// later wallpaper of their own is backed up afresh.
    func discardBackupIfUnused(desktopInUse: Bool) {
        if !desktopInUse, state.movies.isEmpty { try? FileManager.default.removeItem(at: backupURL) }
    }
}

/// When the Mac starts its screen saver.
enum ScreenSaverSettings {
    private static let domain = "com.apple.screensaver" as CFString
    private static let key = "idleTime" as CFString

    static var idleSeconds: Int {
        get {
            (CFPreferencesCopyValue(key, domain, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) as? Int) ?? 1200
        }
        set {
            CFPreferencesSetValue(key, newValue as CFNumber, domain, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
            CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        }
    }

    static func startNow() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app"))
    }
}
