@preconcurrency import AVFoundation
import Foundation

/// How sharp and smooth wallpapers may be. 0 means: as the video was made.
struct Quality: Codable, Equatable {
    var height = 1440
    var fps = 30

    static let heights = [0, 1440, 1080, 720]
    static let rates = [0, 60, 30, 24, 15]

    enum Profile: CaseIterable {
        case battery, balanced, high

        var quality: Quality {
            switch self {
            case .battery: return Quality(height: 1080, fps: 24)
            case .balanced: return Quality(height: 1440, fps: 30)
            case .high: return Quality(height: 0, fps: 0)
            }
        }

        var label: String {
            switch self {
            case .battery: return L("Battery")
            case .balanced: return L("Balanced")
            case .high: return L("Quality")
            }
        }
    }

    /// `nil` when the user made their own combination.
    var profile: Profile? { Profile.allCases.first { $0.quality == self } }

    /// Frame rate for the drawn effects, such as snow and stars.
    var effectRate: Float { fps == 0 ? 60 : Float(fps) }
}

/// Makes lighter copies of videos that are heavier than the chosen quality, so
/// playing them really costs less. Each copy is made once; the original video is
/// never changed and plays until the copy is ready.
final class VideoOptimizer {
    static let shared = VideoOptimizer()

    /// A copy is ready: what is playing can be replaced.
    var onReady: (() -> Void)?
    var onStatus: ((String) -> Void)?

    private let directory = AppInfo.cacheDirectory.appendingPathComponent("Lighter videos", isDirectory: true)
    private var size: [String: (height: Double, fps: Double)] = [:]
    private var waiting: [(source: URL, quality: Quality, target: URL)] = []
    private var copy: LighterCopy?
    private var busy: URL?
    private var busySource: URL?
    private var failed: Set<URL> = []

    /// The file to play now for this video.
    func file(for item: VideoItem, quality: Quality) -> URL {
        let source = URL(fileURLWithPath: item.path)
        guard quality.height > 0 || quality.fps > 0, let target = target(for: source, quality) else { return source }
        if FileManager.default.fileExists(atPath: target.path) { return target }
        if let known = size[item.path] {
            if isHeavier(known, than: quality) { enqueue(source, quality, target) }
        } else {
            measure(source, as: item.path)
        }
        return source
    }

    /// A copy that does not play is not used again. False when it is not a copy.
    func discard(_ file: URL) -> Bool {
        guard file.deletingLastPathComponent().path == directory.path else { return false }
        failed.insert(file)
        try? FileManager.default.removeItem(at: file)
        return true
    }

    /// Anything up to 10% above the limit is not worth a copy.
    private func isHeavier(_ video: (height: Double, fps: Double), than quality: Quality) -> Bool {
        (quality.height > 0 && video.height > Double(quality.height) * 1.1) || (quality.fps > 0 && video.fps > Double(quality.fps) * 1.1)
    }

    /// The name changes with the video and the quality.
    private func target(for source: URL, _ quality: Quality) -> URL? { targets(for: source, [quality]).first }

    private func targets(for source: URL, _ qualities: [Quality]) -> [URL] {
        guard let info = try? FileManager.default.attributesOfItem(atPath: source.path), let bytes = info[.size] as? Int else { return [] }
        let changed = Int((info[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
        let hash = StaticWallpaperRenderer.stableHash("\(source.lastPathComponent)|\(bytes)|\(changed)")
        return qualities.map { directory.appendingPathComponent("\(hash)-\($0.height)-\($0.fps).mp4") }
    }

    /// `key`: the path exactly as the video has it, so it is asked only once, also when it is written another way.
    private func measure(_ source: URL, as key: String) {
        size[key] = (0, 0)
        Task { @MainActor [weak self] in
            guard let track = try? await AVURLAsset(url: source).loadTracks(withMediaType: .video).first,
                  let (natural, fps) = try? await track.load(.naturalSize, .nominalFrameRate) else { return }
            self?.size[key] = (Double(min(natural.width, natural.height)), Double(fps))
            self?.onReady?()
        }
    }

    private func enqueue(_ source: URL, _ quality: Quality, _ target: URL) {
        guard !failed.contains(target), busy != target, !waiting.contains(where: { $0.target == target }) else { return }
        // Only the newest choice matters when someone is trying out options.
        waiting.removeAll { $0.source == source }
        // Another video (on a second screen) waits for its turn.
        if busySource == source { copy?.cancel() }
        waiting.append((source, quality, target))
        next()
    }

    private func next() {
        guard busy == nil, let job = waiting.first else { return }
        waiting.removeFirst()
        busy = job.target
        busySource = job.source
        // A built-in wallpaper is not "your video": that copy is made without a word.
        let own = !job.source.path.contains("/Resources/LiveVideos/")
        if own { onStatus?(L("Making a lighter version of your video…")) }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.make(job.source, job.quality, job.target)
            self.copy = nil
            self.busy = nil
            self.busySource = nil
            switch result {
            case .done:
                if own { self.onStatus?(L("The lighter version is ready")) }
                self.onReady?()
            case .failed:
                // The original simply keeps playing.
                self.failed.insert(job.target)
            case .cancelled:
                break
            }
            self.next()
        }
    }

    @MainActor private func make(_ source: URL, _ quality: Quality, _ target: URL) async -> LighterCopy.Outcome {
        guard let copy = await LighterCopy(of: AVURLAsset(url: source), quality: quality, withSound: true) else { return .failed }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let part = directory.appendingPathComponent("part-\(target.lastPathComponent)")
        try? FileManager.default.removeItem(at: part)
        self.copy = copy
        let result = await copy.write(to: part, type: .mp4)
        guard result == .done, (try? FileManager.default.moveItem(at: part, to: target)) != nil else {
            try? FileManager.default.removeItem(at: part)
            return result == .cancelled ? .cancelled : .failed
        }
        return .done
    }

    /// Removes copies that belong to no video or to a quality no longer used.
    func cleanUp(videos: [VideoItem], qualities: [Quality]) {
        // Asked at every switch of wallpaper: without copies there is nothing to look up.
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        guard !files.isEmpty else { return }
        let keep = Set(videos.flatMap { targets(for: URL(fileURLWithPath: $0.path), qualities).map(\.lastPathComponent) })
        for file in files where !keep.contains(file.lastPathComponent) && !(busy.map { file.lastPathComponent.hasSuffix($0.lastPathComponent) } ?? false) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    var diagnostics: [String: Any] { ["busy": busy?.lastPathComponent ?? "", "waiting": waiting.count, "failed": failed.count] }
}

/// Writes one lighter copy: smaller picture, fewer frames, same sound.
/// Runs at low priority on the video chip of the Mac.
final class LighterCopy: @unchecked Sendable {
    enum Outcome { case done, failed, cancelled }

    private let asset: AVAsset
    private let tracks: [AVAssetTrack]
    private let sound: (track: AVAssetTrack, format: CMFormatDescription)?
    private let composition: AVVideoComposition
    private let bitRate: Double
    private let compression: [String: Any]
    private let lock = NSLock()
    private var stopped = false

    /// `nil` when there is no video to copy, or its sound cannot be taken over.
    /// `forSystem`: made for macOS' own player, see `SystemMovieFormat`.
    /// `fade`: the last seconds turn into the second video track.
    /// `part`: what to keep of a picture with this shape (0...1, from the bottom left); nil is everything.
    init?(of asset: AVAsset, quality: Quality, withSound: Bool, forSystem: Bool = false, fade: Double = 0, part: (CGFloat) -> CGRect? = { _ in nil }) async {
        guard let tracks = try? await asset.loadTracks(withMediaType: .video), let track = tracks.first,
              let (natural, nominal, dataRate, turn) = try? await track.load(.naturalSize, .nominalFrameRate, .estimatedDataRate, .preferredTransform),
              let composition = try? await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset) else { return nil }
        let height = Double(min(natural.width, natural.height)), fps = Double(nominal)
        guard height > 0 else { return nil }
        // A phone video is stored on its side with a note to turn it. The size
        // suggested for a cut video ignores that note.
        let turned = CGRect(origin: .zero, size: natural).applying(turn).size
        let whole = CGSize(width: abs(turned.width), height: abs(turned.height))
        guard whole.width > 0, whole.height > 0 else { return nil }
        let kept = part(whole.width / whole.height)
        let full = kept.map { CGSize(width: whole.width * $0.width, height: whole.height * $0.height) } ?? whole
        // Of a part, the sharpness of that part counts.
        let sharp = kept == nil ? height : Double(min(full.width, full.height))
        let shrink = quality.height > 0 ? min(1, Double(quality.height) / sharp) : 1
        // Video needs even sizes.
        composition.renderSize = CGSize(width: (full.width * shrink / 2).rounded() * 2, height: (full.height * shrink / 2).rounded() * 2)
        if shrink < 1 || kept != nil {
            // A video counts from the top left.
            let move = kept.map { CGAffineTransform(translationX: -$0.minX * whole.width, y: -(1 - $0.maxY) * whole.height) } ?? .identity
            let scale = move.concatenating(CGAffineTransform(scaleX: composition.renderSize.width / full.width, y: composition.renderSize.height / full.height))
            for case let instruction as AVMutableVideoCompositionInstruction in composition.instructions {
                for case let layer as AVMutableVideoCompositionLayerInstruction in instruction.layerInstructions {
                    var start = CGAffineTransform.identity
                    _ = layer.getTransformRamp(for: instruction.timeRange.start, start: &start, end: nil, timeRange: nil)
                    layer.setTransform(start.concatenating(scale), at: .zero)
                }
            }
        }
        if fade > 0, tracks.count > 1, let end = composition.instructions.last?.timeRange.end,
           let first = (composition.instructions.first as? AVMutableVideoCompositionInstruction)?.layerInstructions.first {
            var transform = CGAffineTransform.identity
            _ = first.getTransformRamp(for: .zero, start: &transform, end: nil, timeRange: nil)
            let length = CMTime(seconds: fade, preferredTimescale: 60_000), start = end - length
            func layer(_ track: AVAssetTrack) -> AVMutableVideoCompositionLayerInstruction {
                let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
                layer.setTransform(transform, at: .zero)
                return layer
            }
            let alone = AVMutableVideoCompositionInstruction(), both = AVMutableVideoCompositionInstruction()
            alone.timeRange = CMTimeRange(start: .zero, end: start)
            alone.layerInstructions = [layer(track)]
            both.timeRange = CMTimeRange(start: start, end: end)
            let leaving = layer(track) // on top
            leaving.setOpacityRamp(fromStartOpacity: 1, toEndOpacity: 0, timeRange: both.timeRange)
            both.layerInstructions = [leaving, layer(tracks[1])]
            composition.instructions = [alone, both]
        }
        let rate = max(quality.fps > 0 && fps > 0 ? min(Double(quality.fps), fps) : fps, 1)
        // Otherwise the frames keep following the original video.
        composition.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid
        composition.frameDuration = CMTime(value: 1000, timescale: CMTimeScale((rate * 1000).rounded()))
        // Never more data than the original: a copy has to be lighter in every way.
        let pixels = Double(composition.renderSize.width * composition.renderSize.height)
        let original = dataRate > 0 ? Double(dataRate) : .infinity
        bitRate = max(400_000, min(original, pixels * rate * 0.08))
        compression = forSystem ? SystemMovieFormat.compression(size: composition.renderSize, framesPerSecond: rate) : [:]

        var sound: (track: AVAssetTrack, format: CMFormatDescription)?
        if withSound, let track = try? await asset.loadTracks(withMediaType: .audio).first {
            guard let format = try? await track.load(.formatDescriptions).first else { return nil }
            sound = (track, format)
        }
        self.asset = asset
        self.tracks = fade > 0 ? tracks : [track]
        self.sound = sound
        self.composition = composition
    }

    func cancel() { lock.withLock { stopped = true } }
    private var isCancelled: Bool { lock.withLock { stopped } }

    func write(to file: URL, type: AVFileType) async -> Outcome {
        guard let reader = try? AVAssetReader(asset: asset), let writer = try? AVAssetWriter(outputURL: file, fileType: type) else { return .failed }

        let picture = AVAssetReaderVideoCompositionOutput(videoTracks: tracks, videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        picture.videoComposition = composition
        picture.alwaysCopiesSampleData = false
        let pictureInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: Int(composition.renderSize.width),
            AVVideoHeightKey: Int(composition.renderSize.height),
            AVVideoCompressionPropertiesKey: compression.merging([AVVideoAverageBitRateKey: Int(bitRate)]) { _, new in new }
        ])
        pictureInput.expectsMediaDataInRealTime = false
        guard reader.canAdd(picture), writer.canAdd(pictureInput) else { return .failed }
        reader.add(picture)
        writer.add(pictureInput)
        var streams: [(AVAssetReaderOutput, AVAssetWriterInput)] = [(picture, pictureInput)]

        if let sound {
            // Sound is taken over as it is.
            let output = AVAssetReaderTrackOutput(track: sound.track, outputSettings: nil)
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: sound.format)
            input.expectsMediaDataInRealTime = false
            // A copy without its sound would be wrong, so the original is kept then.
            guard reader.canAdd(output), writer.canAdd(input) else { return .failed }
            reader.add(output)
            writer.add(input)
            streams.append((output, input))
        }

        guard writer.startWriting(), reader.startReading() else { return .failed }
        writer.startSession(atSourceTime: .zero)

        await withTaskGroup(of: Void.self) { group in
            for (number, stream) in streams.enumerated() {
                group.addTask { await self.move(stream.0, stream.1, number) }
            }
        }
        if isCancelled {
            reader.cancelReading()
            writer.cancelWriting()
            return .cancelled
        }
        guard reader.status == .completed else {
            writer.cancelWriting()
            return .failed
        }
        await writer.finishWriting()
        return writer.status == .completed ? .done : .failed
    }

    /// Each stream is used by one queue only, which Swift cannot see.
    private struct Stream: @unchecked Sendable {
        let output: AVAssetReaderOutput
        let input: AVAssetWriterInput
    }

    private func move(_ output: AVAssetReaderOutput, _ input: AVAssetWriterInput, _ number: Int) async {
        let queue = DispatchQueue(label: "Velieko.lighter.\(number)", qos: .utility)
        let stream = Stream(output: output, input: input)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            var finished = false
            stream.input.requestMediaDataWhenReady(on: queue) {
                while !finished, stream.input.isReadyForMoreMediaData {
                    if !self.isCancelled, let sample = stream.output.copyNextSampleBuffer(), stream.input.append(sample) { continue }
                    finished = true
                    stream.input.markAsFinished()
                    done.resume()
                }
            }
        }
    }
}
