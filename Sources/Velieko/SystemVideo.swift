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

    /// Completion runs on the main thread; it is not called after `cancel()`.
    func export(_ source: SystemVideoSource, to url: URL, completion: @escaping (Bool) -> Void) {
        try? FileManager.default.removeItem(at: url)
        let finish: (Bool) -> Void = { [weak self] ok in
            DispatchQueue.main.async {
                guard let self, !self.cancelled else { return }
                completion(ok)
            }
        }
        switch source {
        case let .video(item, speed, quality):
            Task { finish(await self.exportVideo(item, speed: speed, quality: quality, to: url)) }
        case let .drawn(template, part):
            exportDrawn(template, part, to: url, completion: finish)
        }
    }

    private func exportVideo(_ item: VideoItem, speed: Double, quality: Quality, to url: URL) async -> Bool {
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
        let cut = await LoopFinder.cut(asset, track, from: start, to: end) { [weak self] in self?.cancelled ?? true }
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
        guard !cancelled, let copy = await LighterCopy(of: composition, quality: quality, withSound: false, forSystem: true, fade: fade) else { return false }
        self.copy = copy
        if cancelled { return false }
        return await copy.write(to: url, type: .mov) == .done
    }

    // MARK: - Templates and photos

    private static let size = CGSize(width: 2560, height: 1440)
    private static let framesPerSecond = 30
    private static let seconds = 20

    /// Draws the Core Animation layers frame by frame on the GPU.
    private func exportDrawn(_ template: WallpaperTemplate, _ part: DayPart, to url: URL, completion: @escaping (Bool) -> Void) {
        let width = Int(Self.size.width), height = Int(Self.size.height)
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return completion(false) }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: SystemMovieFormat.compression(size: Self.size, framesPerSecond: Double(Self.framesPerSecond))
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

        let view = WallpaperView(frame: CGRect(origin: .zero, size: Self.size), template: template, waitsForPicture: true)
        view.show(minute: part.typicalMinute)
        view.layout()
        guard let textureCache, let layer = view.layer else { return completion(false) }
        layer.frame = CGRect(origin: .zero, size: Self.size)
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
        renderer.bounds = CGRect(origin: .zero, size: Self.size)
        // Animations only start running once the renderer owns the layers.
        CATransaction.flush()
        let base = CACurrentMediaTime()
        let total = Self.framesPerSecond * Self.seconds
        var frame = 0

        // Runs on the main queue in small steps so the app stays responsive.
        func step() {
            guard !cancelled else { view.stop(); writer.cancelWriting(); return }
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
    case video(VideoItem, speed: Double, quality: Quality)
    /// The part of the day decides the light; it is made again for the next part.
    case drawn(WallpaperTemplate, DayPart)

    init(_ content: WallpaperSettings.Content, settings: WallpaperSettings) {
        if let item = content.movie {
            self = .video(item, speed: item.speed, quality: settings.quality)
        } else {
            self = .drawn(content.drawn, .now)
        }
    }

    /// Changes whenever the movie has to be rendered again.
    var key: String {
        switch self {
        case let .video(item, speed, quality):
            return "video|4|\(item.path)|\(item.trimStart)|\(item.trimEnd)|\(String(format: "%.2f", speed))|\(quality.height)|\(quality.fps)"
        case let .drawn(template, part):
            let light = template.livesThroughDay ? part.rawValue : "off"
            guard let photo = template.photo else { return "template|2|\(template.id)|\(light)" }
            return "photo|2|\(photo.path)|\(template.animation.rawValue)|\(template.amount)|\(template.zooms)|\(light)"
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

/// Marks our movie so macOS leaves it alone, and so we recognise it.
///
/// macOS notes on each moving wallpaper where it was downloaded. When that note
/// is missing or differs from its own list, it downloads Apple's video again and
/// puts it in place of ours.
private enum AssetFile {
    private static let ours = "io.github.catelixs.velieko", address = "SourceURL"

    /// Apple's list: number of the video -> address.
    static func addresses() -> [String: String] {
        let url = WallpaperIndex.root.appendingPathComponent("aerials/manifest/entries.json")
        guard let data = try? Data(contentsOf: url),
              let list = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["assets"] as? [[String: Any]] else { return [:] }
        return list.reduce(into: [:]) { result, asset in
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

    private static func set(_ name: String, _ value: String, _ file: URL) {
        let bytes = Array(value.utf8)
        setxattr(file.path, name, bytes, bytes.count, 0, 0)
    }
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
            lock = try c.decodeIfPresent(Movie.self, forKey: .lock)
            saver = try c.decodeIfPresent(Movie.self, forKey: .saver)
            // Until 0.7 both places shared one movie.
            if let id = try c.decodeIfPresent(String.self, forKey: .assetID), !id.isEmpty {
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

    private let support = AppInfo.supportDirectory
    private var stateURL: URL { support.appendingPathComponent("system-video.json") }
    private var backupURL: URL { support.appendingPathComponent("wallpaper-index-backup.plist") }
    private var videos: URL { WallpaperIndex.root.appendingPathComponent("aerials/videos", isDirectory: true) }
    private func file(_ id: String) -> URL { videos.appendingPathComponent("\(id).mov") }

    private var state = State()
    private var exporter: WallpaperMovieExporter?
    /// Starts after a short pause, or checks or repeats something later.
    private var start: DispatchWorkItem?
    private var check: DispatchWorkItem?
    private var failures = 0
    /// What is being made now, for which set of places.
    private var pending: [String]?
    /// Movies that are ready but wait for the other one.
    private var made: [String: String] = [:]
    /// Something was left undone: making it failed (often because the Mac went
    /// to sleep), or it was ready while the lock screen was showing.
    private(set) var isUnfinished = false
    /// Keeps the Mac awake while a movie is being made.
    private var activity: NSObjectProtocol?
    /// macOS' wallpaper process starts again after a change. Doing that behind
    /// the lock screen leaves it black.
    var isLocked: () -> Bool = { false }
    var onStatus: ((String) -> Void)?
    /// What keeps going wrong, or nil once it works.
    var onProblem: ((String?) -> Void)?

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
    var madeKeys: [String] { Array(made.keys) }
    var isBusy: Bool { pending != nil }
    #endif

    var isSupported: Bool {
        FileManager.default.fileExists(atPath: videos.path) && WallpaperIndex.read() != nil
    }
    var diagnostics: [String: Any] {
        ["lock": state.lock?.assetID ?? "", "saver": state.saver?.assetID ?? "", "rendering": pending != nil, "unfinished": isUnfinished,
         "filesAreOurs": state.movies.allSatisfy { AssetFile.isOurs(file($0.assetID)) }]
    }

    /// Keeps a copy of the user's own wallpaper and screen saver choices from
    /// before the app touched them.
    func backUpIfNeeded() {
        guard !FileManager.default.fileExists(atPath: backupURL.path),
              FileManager.default.fileExists(atPath: WallpaperIndex.url.path) else { return }
        try? FileManager.default.copyItem(at: WallpaperIndex.url, to: backupURL)
    }

    func apply(settings: WallpaperSettings) {
        let lock = settings.liveLockScreen && settings.onLock ? SystemVideoSource(settings.lockContent, settings: settings) : nil
        let saver = settings.useAsScreenSaver ? SystemVideoSource(settings.saverContent, settings: settings) : nil
        isUnfinished = false
        guard lock != nil || saver != nil else {
            cancelExport()
            onProblem?(nil)
            if !state.movies.isEmpty { commit(lock: nil, saver: nil) }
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
        after(0.8, &start) { [weak self] in self?.make(lock: lock, saver: saver, wanted: wanted) }
    }

    private func after(_ seconds: Double, _ slot: inout DispatchWorkItem?, _ body: @escaping () -> Void) {
        slot?.cancel()
        let item = DispatchWorkItem(block: body)
        slot = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    /// Gives back the places of movies that are no longer wanted. Without this
    /// the few places there are would run out when switching quickly.
    private func forgetMovies(except wanted: [String]) {
        for (key, id) in made where !wanted.contains(key) {
            made[key] = nil
            if !state.movies.contains(where: { $0.assetID == id }), AssetFile.isOurs(file(id)) { try? FileManager.default.removeItem(at: file(id)) }
        }
    }

    /// Makes the movies that are missing one by one, then uses them together.
    private func make(lock: SystemVideoSource?, saver: SystemVideoSource?, wanted: [String]) {
        forgetMovies(except: wanted)
        guard let source = [lock, saver].compactMap({ $0 }).first(where: { movie(for: $0.key) == nil }) else {
            pending = nil
            let new = (lock: lock.flatMap { movie(for: $0.key) }, saver: saver.flatMap { movie(for: $0.key) })
            endActivity()
            onProblem?(nil)
            guard new.lock != state.lock || new.saver != state.saver || !isStillSelected() else { return }
            if isLocked() { isUnfinished = true } else { commit(lock: new.lock, saver: new.saver) }
            return
        }
        pending = wanted
        onStatus?(L("Preparing lock screen and screen saver…"))
        if activity == nil { activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Making the lock screen movie") }
        let exporter = WallpaperMovieExporter()
        self.exporter = exporter
        let temporary = support.appendingPathComponent("system-video-\(UUID().uuidString).mov")
        exporter.export(source, to: temporary) { [weak self] ok in
            guard let self else { return }
            defer { try? FileManager.default.removeItem(at: temporary) }
            self.exporter = nil
            guard ok, let id = self.freeAssetID() else { return self.failed(lock, saver, wanted) }
            AssetFile.mark(temporary, address: AssetFile.addresses()[id])
            do {
                try? FileManager.default.removeItem(at: self.file(id)) // only ever our own, see `freeAssetID`
                try FileManager.default.moveItem(at: temporary, to: self.file(id))
            } catch {
                return self.failed(lock, saver, wanted)
            }
            self.made[source.key] = id
            // Never try the same movie over and over.
            guard self.movie(for: source.key) != nil else { return self.failed(lock, saver, wanted) }
            self.make(lock: lock, saver: saver, wanted: wanted)
            if self.pending == nil, !self.isUnfinished { self.onStatus?(L("Lock screen and screen saver are ready")) }
        }
    }

    private func endActivity() {
        activity.map(ProcessInfo.processInfo.endActivity)
        activity = nil
    }

    /// Tries twice more by itself. What was on the lock screen stays there.
    private func failed(_ lock: SystemVideoSource?, _ saver: SystemVideoSource?, _ wanted: [String]) {
        failures += 1
        if failures < 3 {
            return after(5, &start) { [weak self] in self?.make(lock: lock, saver: saver, wanted: wanted) }
        }
        pending = nil
        isUnfinished = true
        endActivity()
        onProblem?(L("The lock screen or screen saver could not be changed. Velieko tries again later."))
    }

    /// The movie for this key, if it is still there and still ours.
    private func movie(for key: String) -> Movie? {
        let new = made[key].map { [Movie(key: key, assetID: $0)] } ?? []
        return (new + state.movies).first { $0.key == key && AssetFile.isOurs(file($0.assetID)) }
    }

    private func cancelExport() {
        start?.cancel()
        exporter?.cancel()
        exporter = nil
        pending = nil
        endActivity()
        // A cancelled export never reaches its clean-up.
        for file in (try? FileManager.default.contentsOfDirectory(atPath: support.path)) ?? []
        where file.hasPrefix("system-video-") && file.hasSuffix(".mov") {
            try? FileManager.default.removeItem(at: support.appendingPathComponent(file))
        }
    }

    /// A number without a file, or with a left-over file of ours: a video the
    /// user downloaded is never replaced.
    private func freeAssetID() -> String? {
        let used = Set(state.movies.map(\.assetID) + made.values)
        return Self.pool.first {
            !used.contains($0) && (!FileManager.default.fileExists(atPath: file($0).path) || AssetFile.isOurs(file($0)))
        }
    }

    /// False when the user picked something else in System Settings.
    private func isStillSelected() -> Bool {
        guard let index = WallpaperIndex.read() else { return false }
        var ok = true
        _ = WallpaperIndex.mapEntries(index) { entry, _ in
            for slot in [WallpaperIndex.Slot.desktop, .idle]
            where state[slot] != nil && (entry[slot.rawValue] != nil || entry["Linked"] != nil) && !isOurs(entry, slot) { ok = false }
            return entry
        }
        return ok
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
        let old = Set(state.movies.map(\.assetID) + made.values)
        state = State()
        state.lock = lock
        state.saver = saver
        made = [:]
        if let data = try? JSONEncoder().encode(state) { try? data.write(to: stateURL, options: .atomic) }
        let gone = old.subtracting(state.movies.map(\.assetID))
        for id in gone { try? FileManager.default.removeItem(at: file(id)) }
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
