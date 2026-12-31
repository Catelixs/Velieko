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

    static let version = 1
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
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private var isStopped = false
    private var stopped: Bool { lock.lock(); defer { lock.unlock() }; return isStopped }

    func cancel() { lock.lock(); isStopped = true; lock.unlock() }

    /// `small`: the picture at 256 × 256, to see where it changes.
    private struct Still { let mask: [UInt8], usual: [UInt8] }
    private struct Picture { let time: Double, image: CGImage, body: [UInt8]?, small: [UInt8] }

    /// Not on the main thread. `still`: the one mask for the whole video, white around the figure; it helps to decide
    /// where macOS doubts. `progress`: 0...1, on this thread.
    func make(_ url: URL, from start: Double, to end: Double, still: CGImage? = nil, progress: (Double) -> Void) -> Result {
        guard let target = MovingFront.file(for: url), let source = Source(url, start, end) else { return .failed }
        let files = FileManager.default, part = target.appendingPathExtension("part")
        try? files.createDirectory(at: MovingFront.folder, withIntermediateDirectories: true)
        guard files.createFile(atPath: part.path, contents: nil), let output = try? FileHandle(forWritingTo: part) else { return .failed }
        defer { try? output.close(); try? files.removeItem(at: part) }

        // With what the video usually looks like: only there the still mask knows better.
        let still = still.flatMap { Cutout.gray($0) }.flatMap { free -> Still? in
            Cutout.middle(SkyFinder.frames(url, from: start, to: end, width: 640).map(Self.small)).map { Still(mask: free.map { 255 - $0 }, usual: $0) }
        }
        var table: MovingFront.Table?, written = 0, seen = 0, count = 0
        var row: [Picture] = [], first = 0, ready: [(time: Double, image: CGImage, votes: [Picture], at: Int)] = []
        let batch = max(2, ProcessInfo.processInfo.activeProcessorCount / 2)

        /// `index` counts from the start of the video; `row` holds the pictures around it.
        func settle(_ index: Int) {
            let around = stride(from: index - Self.reach, through: index + Self.reach, by: 2).filter { row.indices.contains($0 - first) }
            ready.append((row[index - first].time, row[index - first].image, around.map { row[$0 - first] }, around.firstIndex(of: index)!))
        }
        func write() -> Bool {
            var packed = [Data?](repeating: nil, count: ready.count)
            packed.withUnsafeMutableBufferPointer { packed in
                let packed = packed
                DispatchQueue.concurrentPerform(iterations: ready.count) { i in packed[i] = autoreleasepool { Self.pack(Self.together(ready[i].votes, ready[i].at, still), ready[i].image) } }
            }
            for (i, data) in packed.enumerated() {
                guard let data, (try? output.write(contentsOf: data)) != nil else { return false }
                if table == nil { table = .init(width: ready[i].image.width, height: ready[i].image.height, start: start, end: 0, isWhole: false, times: [], ends: []) }
                written += data.count
                table?.times.append(ready[i].time)
                table?.ends.append(written)
            }
            ready = []
            return true
        }

        while let next = autoreleasepool(invoking: { source.next().map { Picture(time: $0.time, image: $0.image, body: Self.body($0.image), small: Self.small($0.image)) } }) {
            if stopped { return .cancelled }
            if next.body != nil { seen += 1 }
            row.append(next)
            count += 1
            if count > Self.reach { settle(count - 1 - Self.reach) }
            if row.count > Self.reach * 2 { row.removeFirst(); first += 1 }
            if ready.count >= batch, !write() { return .failed }
            progress(source.part(next.time))
        }
        guard !source.failed, !row.isEmpty else { return .failed }
        for index in max(count - Self.reach, 0)..<count { settle(index) }
        guard write(), var table else { return .failed }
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

    /// The rough shape of the figure, at the size of the masks of `Cutout`.
    private static func body(_ picture: CGImage) -> [UInt8]? {
        PhotoLayers.cutOut(picture).flatMap { Cutout.gray($0) }.map { $0.map { $0 > 127 ? 255 : 0 } }
    }

    private static func small(_ picture: CGImage) -> [UInt8] { FrontTools.pixels(of: picture, width: 256, height: 256)?.data ?? [] }

    /// Every picture has a little doubt of its own, and then the edge would flicker. So the ones around it vote, each
    /// place for itself, and only where they look the same: what really moves is decided by the picture itself.
    private static func together(_ votes: [Picture], _ at: Int, _ still: Still?) -> [UInt8]? {
        let side = Cutout.side, cell = side / 256, own = votes[at].small
        var yes = [UInt16](repeating: 0, count: Cutout.count), all = yes, weights = [UInt16](repeating: 0, count: side)
        func add(_ mask: [UInt8], _ small: [UInt8], _ most: Int, _ limit: Int) {
            guard small.count == own.count else { return }
            for y in 0..<256 {
                for x in 0..<256 {
                    let i = (y * 256 + x) * 4
                    var difference = 0
                    for c in i..<i + 3 { difference = max(difference, abs(Int(small[c]) - Int(own[c]))) }
                    let weight = UInt16(max(0, limit - max(0, difference - 3)) * most / limit)
                    for w in x * cell..<(x + 1) * cell { weights[w] = weight }
                }
                for line in y * cell..<(y + 1) * cell {
                    for x in 0..<side {
                        let i = line * side + x
                        all[i] &+= weights[x]
                        yes[i] &+= mask[i] > 127 ? weights[x] : 0
                    }
                }
            }
        }
        for (n, vote) in votes.enumerated() { vote.body.map { add($0, vote.small, n == at ? 24 : 16, 16) } }
        guard votes.contains(where: { $0.body != nil }) else { return nil }
        // The light changes more over a whole video than from one moment to the next.
        if let still { add(still.mask, still.usual, votes.count * 20, 45) }
        var share = [UInt8](repeating: 0, count: Cutout.count)
        for i in 0..<Cutout.count { share[i] = UInt8(Int(yes[i]) * 255 / max(Int(all[i]), 1)) }
        return CutoutEdge.body(share)
    }

    private static func pack(_ body: [UInt8]?, _ picture: CGImage) -> Data? {
        let width = picture.width, height = picture.height, count = width * height
        var free = [UInt8](repeating: 255, count: count)
        if let body, let front = CutoutEdge.alpha(body, on: [picture]) {
            let drawn = free.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
                context.setBlendMode(.destinationOut)
                context.draw(front, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { return nil }
        }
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
