@preconcurrency import AVFoundation

/// Many "live wallpaper" videos are a short clip that is repeated for minutes.
/// Finds where a long video first looks like its beginning again, so the movie
/// for the lock screen and screen saver can stay short.
enum LoopFinder {
    /// Videos up to this length are used as they are.
    static let longest = 60.0
    /// The end and the beginning flow into each other for this long.
    static let fade = 1.0
    private static let earliest = 15.0, latest = 90.0
    private static let width = 64, height = 36

    enum Cut: Equatable {
        case whole
        /// Back to the beginning after so many seconds, with a short fade.
        case after(Double)
    }

    /// Reads at most the first minute and a half.
    static func cut(_ asset: AVAsset, _ track: AVAssetTrack, from start: Double, to end: Double, isCancelled: @escaping @Sendable () -> Bool) async -> Cut {
        let length = end - start
        guard length > longest + 0.05 else { return .whole }
        return await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let frames = read(asset, track, from: start, seconds: min(length, latest + fade + 0.2), isCancelled)
                done.resume(returning: find(frames, length: length))
            }
        }
    }

    private struct Frame {
        let time: Double
        let pixels: [UInt8]
    }

    /// Tiny grey pictures.
    private static func read(_ asset: AVAsset, _ track: AVAssetTrack, from start: Double, seconds: Double, _ isCancelled: () -> Bool) -> [Frame] {
        guard let reader = try? AVAssetReader(asset: asset) else { return [] }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), duration: CMTime(seconds: seconds, preferredTimescale: 600))
        guard reader.startReading() else { return [] }
        var frames: [Frame] = []
        while !isCancelled(), let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { continue }
            let bytes = base.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            let columns = min(width, CVPixelBufferGetWidthOfPlane(buffer, 0)), rows = min(height, CVPixelBufferGetHeightOfPlane(buffer, 0))
            var pixels: [UInt8] = []
            pixels.reserveCapacity(columns * rows)
            for y in 0..<rows { pixels.append(contentsOf: UnsafeBufferPointer(start: bytes + y * row, count: columns)) }
            frames.append(Frame(time: CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample)) - start, pixels: pixels))
        }
        reader.cancelReading()
        return frames
    }

    private static func find(_ frames: [Frame], length: Double) -> Cut {
        let hard = Cut.after(longest - fade)
        guard frames.count > 10, let last = frames.last else { return hard }

        func index(_ time: Double) -> Int {
            var low = 0, high = frames.count - 1
            while low < high {
                let middle = (low + high + 1) / 2
                if frames[middle].time <= time + 0.001 { low = middle } else { high = middle - 1 }
            }
            return low
        }
        func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
            var sum = 0
            for i in 0..<min(a.count, b.count) { sum += abs(Int(a[i]) - Int(b[i])) }
            return Double(sum) / Double(max(a.count, 1))
        }
        // A whole second has to match: the movement too, not just one picture.
        let moments = [0, 0.3, 0.6, 0.9], opening = moments.map { frames[index($0)].pixels }
        func score(_ time: Double) -> Double {
            zip(moments, opening).reduce(0) { $0 + difference($1.1, frames[index(time + $1.0)].pixels) } / Double(moments.count)
        }
        let scores = stride(from: earliest, through: min(latest, last.time - fade), by: 0.1).map { (time: $0, score: score($0)) }
        guard let best = scores.min(by: { $0.score < $1.score }) else { return hard }
        let usual = scores.map(\.score).sorted()[scores.count / 2]
        func matches(_ score: Double) -> Bool { score < 0.15 || (score < 1.5 && score < usual * 0.35) }

        if matches(best.score) {
            // To the exact frame.
            let near = frames[max(0, index(best.time - 0.15))...index(best.time + 0.15)]
            let exact = near.map { (time: $0.time, score: score($0.time)) }.min { $0.score < $1.score } ?? best
            return .after(exact.time)
        }
        // Made to repeat as a whole: the last picture leads back to the first.
        if length - last.time < 0.2, matches(difference(opening[0], last.pixels)) { return .whole }
        return hard
    }
}
