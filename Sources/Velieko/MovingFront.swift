import AVFoundation
import Compression
import CoreImage
import CryptoKit
import Vision

/// What stands in front of the clock in every picture of a video, so the clock stays behind a figure that moves.
/// Worked out once, on this Mac, when the user asks for it; kept until the video goes.
///
/// The file: the masks one after the other (LZ4, one byte for each place: 255 is free, 0 is in front), then a table as
/// JSON, then the length of that table in 8 bytes.
final class MovingFront {
    struct Table: Codable, Equatable {
        var version = MovingFront.version, width: Int, height: Int
        /// The part of the video that was worked out, in seconds; `end` is that of the last picture.
        var start: Double, end: Double
        /// Up to the end of the video itself.
        var isWhole: Bool
        /// When each picture comes, and where its mask ends in the file.
        var times: [Double], ends: [Int]
    }

    static let version = 2
    let table: Table
    private let data: Data

    // MARK: - Reading

    /// Nil when there is no good file for this part of the video.
    init?(_ url: URL, from start: Double, to end: Double) {
        guard let file = Self.file(for: url), let facts = try? FileManager.default.attributesOfItem(atPath: file.path), facts[.type] as? FileAttributeType == .typeRegular,
              let data = try? Data(contentsOf: file, options: .mappedIfSafe), let table = Self.table(in: data), table.covers(start, end) else { return nil }
        self.data = data
        self.table = table
    }

    /// Whatever stands in the file: only a table that fits it is used.
    static func table(in data: Data) -> Table? {
        guard data.count > 8 else { return nil }
        let length = data.suffix(8).reduce(0) { $0 << 8 | UInt64($1) }
        guard length > 0, length < 4_000_000, length <= UInt64(data.count - 8) else { return nil }
        let body = data.count - 8 - Int(length)
        guard let table = try? JSONDecoder().decode(Table.self, from: data.subdata(in: data.startIndex + body..<data.startIndex + data.count - 8)),
              table.version == version, (16...4096).contains(table.width), (16...4096).contains(table.height), !table.times.isEmpty, table.times.count == table.ends.count,
              table.ends.last == body, zip([0] + table.ends, table.ends).allSatisfy({ $0 < $1 }),
              table.times.allSatisfy(\.isFinite), zip(table.times, table.times.dropFirst()).allSatisfy({ $0 < $1 }) else { return nil }
        return table
    }

    /// Which picture is shown at a moment.
    func index(at time: Double) -> Int {
        var low = 0, high = table.times.count
        while low < high {
            let middle = (low + high) / 2
            // A hair early, so a moment that is just not rounded up still counts.
            if table.times[middle] <= time + 0.002 { low = middle + 1 } else { high = middle }
        }
        return max(low - 1, 0)
    }

    /// One byte for each place, rows from the top.
    func read(_ index: Int, into bytes: UnsafeMutablePointer<UInt8>) -> Bool {
        guard table.ends.indices.contains(index) else { return false }
        let from = index == 0 ? 0 : table.ends[index - 1], size = table.width * table.height
        return data.withUnsafeBytes { compression_decode_buffer(bytes, size, $0.bindMemory(to: UInt8.self).baseAddress! + from, table.ends[index] - from, nil, COMPRESSION_LZ4) } == size
    }

    // MARK: - The files

    static var folder: URL { AppInfo.supportDirectory.appendingPathComponent("Moving fronts", isDirectory: true) }

    /// Another file at the same place is another video.
    static func file(for url: URL) -> URL? {
        guard let facts = try? FileManager.default.attributesOfItem(atPath: url.path), let size = facts[.size] as? Int, let date = facts[.modificationDate] as? Date else { return nil }
        let name = "\(url.standardizedFileURL.path)|\(size)|\(date.timeIntervalSince1970)"
        return folder.appendingPathComponent(SHA256.hash(data: Data(name.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() + ".front")
    }

    static func forget(_ url: URL) { file(for: url).map { try? FileManager.default.removeItem(at: $0) } }

    /// At the start: what is left of videos that are gone or changed, or of work that was cut off.
    static func tidy(keeping videos: [URL]) {
        let kept = Set(videos.compactMap { file(for: $0)?.lastPathComponent }), files = FileManager.default
        // A link to another folder is not ours to clean.
        guard (try? files.attributesOfItem(atPath: folder.path))?[.type] as? FileAttributeType == .typeDirectory else { return }
        for one in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where !kept.contains(one.lastPathComponent) && ["front", "part"].contains(one.pathExtension) {
            try? files.removeItem(at: one)
        }
    }
}

extension MovingFront.Table {
    /// `to` 0 is the end of the video. A picture more or less does not matter.
    func covers(_ from: Double, _ to: Double) -> Bool { start <= from + 0.05 && (isWhole || to > 0 && to <= end + 0.1) }
}

/// Works out the masks of a video, picture by picture. Uses the Neural Engine and half of the processor.
@available(macOS 14, *)
final class MovingFrontMaker {
    enum Result { case done, nothing, failed, cancelled }
    /// Faster films have more pictures than anyone sees at the edge of a clock.
    static let rate = 31.0, longest = 180.0
    private static let width = 1920
    /// So many pictures before and after help to decide, every second one.
    private static let reach = 16
    /// And so many for the sharp edge.
    private static let edgeReach = 8
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private var isStopped = false
    private var stopped: Bool { lock.lock(); defer { lock.unlock() }; return isStopped }

    func cancel() { lock.lock(); isStopped = true; lock.unlock() }

    /// `small`: the picture at 256 × 256, to see where it changes.
    private struct Still { let mask: [UInt8], usual: [UInt8] }
    private struct Picture { let time: Double, image: CGImage, shape: FrontTracker.Picture, small: [UInt8] }
    /// A picture with its sharp edge, at the size of the file.
    private struct Edge { let time: Double, width: Int, height: Int, picture: FrontTracker.Picture }

    /// Not on the main thread. `still`: the one mask for the whole video, white around the figure; it helps to decide
    /// where macOS doubts. `progress`: 0...1, on this thread.
    func make(_ url: URL, from start: Double, to end: Double, still: CGImage? = nil, progress: (Double) -> Void) -> Result {
        guard let target = MovingFront.file(for: url), let source = Source(url, start, end) else { return .failed }
        let files = FileManager.default, part = target.appendingPathExtension("part")
        try? files.createDirectory(at: MovingFront.folder, withIntermediateDirectories: true)
        try? files.removeItem(at: part) // never write through a link that someone put there
        guard files.createFile(atPath: part.path, contents: nil), let output = try? FileHandle(forWritingTo: part) else { return .failed }
        defer { try? output.close(); try? files.removeItem(at: part) }

        // With what the video usually looks like: only there the still mask knows better.
        let still = still.flatMap { Cutout.gray($0) }.flatMap { free -> Still? in
            Cutout.middle(SkyFinder.frames(url, from: start, to: end, width: 640).map(Self.small)).map { Still(mask: free.map { 255 - $0 }, usual: $0) }
        }
        var table: MovingFront.Table?, written = 0, seen = 0, count = 0
        var row: [Picture] = [], first = 0, ready: [(picture: Picture, before: [Picture], after: [Picture])] = []
        var edges: [Edge] = [], finished = 0
        let batch = max(2, ProcessInfo.processInfo.activeProcessorCount / 2)

        /// `index` counts from the start of the video; `row` holds the pictures around it.
        func settle(_ index: Int) {
            let at = index - first
            func around(_ way: Int) -> [Picture] { stride(from: 2, through: Self.reach, by: 2).map { at + $0 * way }.filter(row.indices.contains).map { row[$0] } }
            ready.append((row[at], around(-1), around(1)))
        }
        /// First the sharp edge of what is ready, then the ones that have all pictures around them go to the file.
        func write(isLast: Bool) -> Bool {
            let new = Self.each(ready.count) { Self.edge(ready[$0].picture, ready[$0].before, ready[$0].after, still) }
            ready = []
            guard new.allSatisfy({ $0 != nil }) else { return false }
            edges += new.compactMap { $0 }
            let end = isLast ? edges.count : max(edges.count - Self.edgeReach, finished)
            let packed = Self.each(end - finished) { [edges, finished] in Self.pack(edges, finished + $0) }
            for (edge, data) in zip(edges[finished..<end], packed) {
                guard let data, (try? output.write(contentsOf: data)) != nil else { return false }
                if table == nil { table = .init(width: edge.width, height: edge.height, start: start, end: 0, isWhole: false, times: [], ends: []) }
                written += data.count
                table?.times.append(edge.time)
                table?.ends.append(written)
            }
            let old = max(end - Self.edgeReach, 0)
            edges.removeFirst(old)
            finished = end - old
            return true
        }

        while let next = autoreleasepool(invoking: { source.next().map { Picture(time: $0.time, image: $0.image, shape: Self.shape($0.image), small: Self.small($0.image)) } }) {
            if stopped { return .cancelled }
            if next.shape.mask != nil { seen += 1 }
            row.append(next)
            count += 1
            if count > Self.reach { settle(count - 1 - Self.reach) }
            if row.count > Self.reach * 2 { row.removeFirst(); first += 1 }
            if ready.count >= batch, !write(isLast: false) { return .failed }
            progress(source.part(next.time))
        }
        guard !source.failed, !row.isEmpty else { return .failed }
        for index in max(count - Self.reach, 0)..<count { settle(index) }
        guard write(isLast: true), var table else { return .failed }
        if stopped { return .cancelled }
        guard Double(seen) > Double(table.times.count) * 0.5 else { return .nothing }
        table.end = table.times.last ?? 0
        table.isWhole = end <= 0
        guard let last = try? JSONEncoder().encode(table) else { return .failed }
        let length = (0..<8).map { UInt8(UInt64(last.count) >> UInt64(56 - $0 * 8) & 255) }
        guard (try? output.write(contentsOf: last + Data(length))) != nil, (try? output.synchronize()) != nil,
              (try? files.replaceItemAt(target, withItemAt: part)) != nil else { return .failed }
        return .done
    }

    /// The same work for many things at once; `nil` where it did not work.
    private static func each<T>(_ count: Int, _ work: (Int) -> T?) -> [T?] {
        var results = [T?](repeating: nil, count: count)
        results.withUnsafeMutableBufferPointer { results in
            let results = results
            DispatchQueue.concurrentPerform(iterations: count) { i in results[i] = autoreleasepool { work(i) } }
        }
        return results
    }

    /// The rough shape of the figure, at the size of the masks of `Cutout`.
    private static func shape(_ picture: CGImage) -> FrontTracker.Picture {
        .init(mask: PhotoLayers.cutOut(picture).flatMap { Cutout.gray($0) }.map { $0.map { $0 > 127 ? 255 : 0 } }, light: light(picture, Cutout.side, Cutout.side))
    }

    /// Without colour, rows from the top.
    private static func light(_ picture: CGImage, _ width: Int, _ height: Int) -> [UInt8] {
        drawn(picture, width, height, CGImageAlphaInfo.none)
    }

    private static func drawn(_ picture: CGImage, _ width: Int, _ height: Int, _ kind: CGImageAlphaInfo) -> [UInt8] {
        var values = [UInt8](repeating: 0, count: width * height)
        values.withUnsafeMutableBytes { bytes in
            CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: kind.rawValue)?
                .draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return values
    }

    private static func small(_ picture: CGImage) -> [UInt8] { FrontTools.pixels(of: picture, width: 256, height: 256)?.data ?? [] }

    /// What is in front in a picture, decided together with the ones around it, and with a sharp edge.
    private static func edge(_ own: Picture, _ before: [Picture], _ after: [Picture], _ still: Still?) -> Edge? {
        let width = own.image.width, height = own.image.height
        func made(_ mask: [UInt8]) -> Edge { Edge(time: own.time, width: width, height: height, picture: .init(mask: mask, light: light(own.image, width, height))) }
        guard ([own] + before + after).contains(where: { $0.shape.mask != nil }) else { return made([UInt8](repeating: 0, count: width * height)) }
        var votes = FrontTracker.votes(own.shape, [before.map(\.shape), after.map(\.shape)], Cutout.side, Cutout.side)
        if let still { add(still, own.small, Float(before.count + after.count + 1) * 1.25 * 255, &votes) }
        let share = votes.yes.indices.map { votes.all[$0] > 0 ? UInt8(min(votes.yes[$0] / votes.all[$0], 1) * 255) : 0 }
        // Nothing left after the specks are gone is an answer too.
        return made(CutoutEdge.alpha(CutoutEdge.body(share), on: [own.image]).map { drawn($0, width, height, .alphaOnly) } ?? [UInt8](repeating: 0, count: width * height))
    }

    /// The still mask counts where the picture looks as usual. The light changes more over a whole video than from one
    /// moment to the next.
    private static func add(_ still: Still, _ own: [UInt8], _ most: Float, _ votes: inout FrontTracker.Votes) {
        guard still.usual.count == own.count else { return }
        let side = Cutout.side, cell = side / 256, limit = 45
        for y in 0..<256 {
            for x in 0..<256 {
                let i = (y * 256 + x) * 4
                var difference = 0
                for c in i..<i + 3 { difference = max(difference, abs(Int(still.usual[c]) - Int(own[c]))) }
                let weight = Float(max(0, limit - max(0, difference - 3))) / Float(limit) * most
                guard weight > 0 else { continue }
                for line in y * cell..<(y + 1) * cell {
                    for place in line * side + x * cell..<line * side + (x + 1) * cell {
                        votes.all[place] += weight
                        if still.mask[place] > 127 { votes.yes[place] += weight }
                    }
                }
            }
        }
    }

    /// The edge a last time together with the ones around it, so it does not tremble; then as small as it can be.
    private static func pack(_ edges: [Edge], _ at: Int) -> Data? {
        let own = edges[at], width = own.width, height = own.height, count = width * height
        func around(_ way: Int) -> [FrontTracker.Picture] {
            stride(from: 2, through: edgeReach, by: 2).map { at + $0 * way }.filter { edges.indices.contains($0) && edges[$0].width == width && edges[$0].height == height }.map { edges[$0].picture }
        }
        let votes = FrontTracker.votes(own.picture, [around(-1), around(1)], width, height)
        // As soft as it was: an average alone would make it blurry.
        let free = (0..<count).map { UInt8(255 - min(max((votes.yes[$0] / votes.all[$0] - 0.5) * 2 + 0.5, 0), 1) * 255) }
        var packed = [UInt8](repeating: 0, count: count + 65_536)
        let size = compression_encode_buffer(&packed, packed.count, free, count, nil, COMPRESSION_LZ4)
        return size > 0 ? Data(packed.prefix(size)) : nil
    }

    /// The pictures of a video, one by one, the right way up.
    private final class Source {
        private let reader: AVAssetReader, output: AVAssetReaderTrackOutput, turn: CGAffineTransform, start: Double, length: Double
        private var last = -Double.infinity
        var failed: Bool { reader.status == .failed }

        init?(_ url: URL, _ start: Double, _ end: Double) {
            let asset = AVURLAsset(url: url), found = DispatchSemaphore(value: 0)
            var track: AVAssetTrack?, whole = 0.0, turn = CGAffineTransform.identity
            Task {
                track = try? await asset.loadTracks(withMediaType: .video).first
                whole = (try? await asset.load(.duration))?.seconds ?? 0
                turn = (try? await track?.load(.preferredTransform)) ?? .identity
                found.signal()
            }
            found.wait()
            guard let track, whole.isFinite, whole > 0, let reader = try? AVAssetReader(asset: asset) else { return nil }
            let end = end > start ? min(end, whole) : whole
            guard end > start else { return nil }
            reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), end: CMTime(seconds: end, preferredTimescale: 600))
            output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return nil }
            reader.add(output)
            guard reader.startReading() else { return nil }
            (self.reader, self.turn, self.start, length) = (reader, turn, start, end - start)
        }

        deinit { reader.cancelReading() }

        func part(_ time: Double) -> Double { min(max((time - start) / length, 0), 1) }

        func next() -> (time: Double, image: CGImage)? {
            while let sample = output.copyNextSampleBuffer() {
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                guard time.isFinite, time > last, time - last > 1 / MovingFrontMaker.rate, let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                var image = CIImage(cvPixelBuffer: buffer)
                if !turn.isIdentity {
                    // The turn is meant for a picture with its first row on top.
                    let flip = CGAffineTransform(scaleX: 1, y: -1)
                    image = image.transformed(by: flip.concatenating(turn).concatenating(flip))
                }
                let scale = min(1, CGFloat(MovingFrontMaker.width) / max(image.extent.width, image.extent.height))
                image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY).concatenating(CGAffineTransform(scaleX: scale, y: scale)))
                let area = CGRect(x: 0, y: 0, width: (image.extent.width / 2).rounded(.down) * 2, height: (image.extent.height / 2).rounded(.down) * 2)
                guard let picture = MovingFrontMaker.context.createCGImage(image, from: area) else { continue }
                last = time
                return (time, picture)
            }
            return nil
        }
    }
}
