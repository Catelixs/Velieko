import AVFoundation
import CoreGraphics
import CryptoKit
import ImageIO

/// Finds the sky in a landscape: the calm, open part at the top. The clock can
/// then stand in the sky, behind the mountains, trees or houses.
///
/// Several moments of a video are put together first. Clouds and leaves mostly
/// disappear that way, and it shows whether the camera stands still: only then
/// one mask is right for the whole video.
enum SkyFinder {
    /// Even: finding the sky happens on half of it, the edge gets all of it.
    static let width = 960

    /// White where the sky is, see-through everywhere else. `nil` when there is
    /// no clear sky, or when the picture moves. Takes a moment.
    static func mask(_ frames: [CGImage]) -> CGImage? {
        guard let first = frames.first, first.width > 0, first.height > 0 else { return nil }
        let wide = width, high = min(max(first.height * wide / first.width, 120), 2 * wide) / 2 * 2
        let pictures = frames.compactMap { pixels($0, wide, high) }
        guard pictures.count == frames.count else { return nil }

        // The usual colour of each pixel, and how much it changes.
        var sharp = [Float](repeating: 0, count: wide * high * 3), changes = [Float](repeating: 0, count: wide * high)
        var values = [UInt8](repeating: 0, count: pictures.count)
        for i in 0..<wide * high {
            for c in 0..<3 {
                for (n, picture) in pictures.enumerated() { values[n] = picture[i * 4 + c] }
                if values.count > 1 { values.sort() }
                let middle = Float(values[values.count / 2])
                sharp[i * 3 + c] = middle
                for value in values { changes[i] += abs(Float(value) - middle) }
            }
            changes[i] /= Float(values.count * 3)
        }
        let w = wide / 2, h = high / 2, count = w * h
        var colour = [Float](repeating: 0, count: count * 3), motion = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let corner = i / w * 2 * wide + i % w * 2
            for j in [corner, corner + 1, corner + wide, corner + wide + 1] {
                for c in 0..<3 { colour[i * 3 + c] += sharp[j * 3 + c] / 4 }
                motion[i] += changes[j] / 4
            }
        }
        var light = [Float](repeating: 0, count: count)
        for i in 0..<count { light[i] = colour[i * 3] * 0.3 + colour[i * 3 + 1] * 0.59 + colour[i * 3 + 2] * 0.11 }

        // How rough it is around a pixel, and how strong the edge is there.
        let mean = box(light, w, h, 3), square = box(light.map { $0 * $0 }, w, h, 3)
        var rough = [Float](repeating: 0, count: count)
        for i in 0..<count { rough[i] = max(square[i] - mean[i] * mean[i], 0).squareRoot() }
        var edge = [Float](repeating: 0, count: count)
        for c in 0..<3 {
            let soft = box((0..<count).map { colour[$0 * 3 + c] }, w, h, 1)
            for y in 1..<(h - 1) {
                for x in 1..<(w - 1) {
                    let i = y * w + x, dx = soft[i + 1] - soft[i - 1], dy = soft[i + w] - soft[i - w]
                    edge[i] = max(edge[i], (dx * dx + dy * dy).squareRoot() / 2)
                }
            }
        }

        // The largest smooth part near the top.
        var part = [Int32](repeating: -1, count: count), best: (score: Float, id: Int32) = (0, -1), next: Int32 = 0
        var stack: [Int] = []
        func neighbours(_ i: Int, _ visit: (Int) -> Void) {
            let x = i % w
            if x > 0 { visit(i - 1) }
            if x < w - 1 { visit(i + 1) }
            if i >= w { visit(i - w) }
            if i < count - w { visit(i + w) }
        }
        for start in stride(from: 0, to: count, by: 3) where part[start] < 0 && rough[start] < 4 {
            stack = [start]
            part[start] = next
            var size = 0, height = 0, top = h, sum: Float = 0
            while let i = stack.popLast() {
                size += 1
                height += i / w
                top = min(top, i / w)
                sum += light[i]
                neighbours(i) { j in
                    guard part[j] < 0, rough[j] < 4 else { return }
                    for c in 0..<3 where abs(colour[i * 3 + c] - colour[j * 3 + c]) >= 6 { return }
                    part[j] = next
                    stack.append(j)
                }
            }
            var score = Float(size) * max(0, 1 - 1.5 * Float(height) / Float(size * h))
            if top > h / 8 { score *= 0.2 }
            if score > best.score { best = (score, next) }
            next += 1
        }
        guard best.id >= 0 else { return nil }

        // From the sky and from the rough ground, both grow until they meet: at
        // the strongest edge in between. Clouds have soft edges, a ridge does not.
        var owner = [UInt8](repeating: 0, count: count)
        let ground = box(rough.map { $0 > 9 ? 1 : 0 }, w, h, 4)
        var queue = [[Int]](repeating: [], count: 256)
        for i in 0..<count {
            if part[i] == best.id { owner[i] = 1 } else if ground[i] > 0.75 || i / w > h * 4 / 5 { owner[i] = 2 }
            if owner[i] != 0 { queue[0].append(i) }
        }
        for level in 0..<256 {
            var position = 0
            while position < queue[level].count {
                let i = queue[level][position]
                position += 1
                neighbours(i) { j in
                    guard owner[j] == 0 else { return }
                    owner[j] = owner[i]
                    queue[max(level, min(255, Int(edge[j])))].append(j)
                }
            }
            queue[level] = []
        }

        // What changes without being rough is a cloud passing by: also sky.
        stack = (0..<count).filter { owner[$0] == 1 }
        while let i = stack.popLast() {
            neighbours(i) { j in
                guard owner[j] != 1, motion[j] > 1.2, motion[j] > rough[j] * 0.45, rough[j] < 14 else { return }
                owner[j] = 1
                stack.append(j)
            }
        }
        // Is this a sky, and does its edge stay where it is?
        var size = 0, reachesTop = 0, inside: Float = 0, outside: Float = 0, rim: Float = 0, moving: Float = 0, strength: Float = 0
        for i in 0..<count {
            if owner[i] == 1 { size += 1; inside += rough[i]; if i < w { reachesTop += 1 } } else { outside += rough[i] }
            if i >= w, i < count - w, i % w > 0, owner[i] != owner[i + 1] || owner[i] != owner[i + w] {
                rim += 1
                moving += motion[i]
                strength += max(edge[i], edge[i + 1], edge[i + w])
            }
        }
        let share = Float(size) / Float(count)
        // The sea seen from above goes on to the bottom; a sky does not.
        let low = h * 3 / 4 * w, reachesDown = (low..<low + w).filter { owner[$0] == 1 }.count
        #if SKYTEST
        print(String(format: "share %.2f top %.2f rough %.1f / %.1f rim %.1f moves %.1f", share, Float(reachesTop) / Float(w), inside / Float(max(size, 1)), outside / Float(max(count - size, 1)), strength / max(rim, 1), moving / max(rim, 1)))
        #endif
        guard (0.06...0.7).contains(share), reachesTop > w / 50, reachesDown < w / 8, rim > 0, moving / rim < 7, strength / rim > 5,
              outside / Float(count - size) > 3.5 * inside / Float(size) else { return nil }

        // Now precisely. A cloud drifts and is soft; a ridge has a sharp edge that
        // is in the same place at every moment. Only such edges stop the sky here.
        let all = wide * high
        var fixed = [Float](repeating: 0, count: all), found = [Float](repeating: 0, count: pictures.count)
        for y in 1..<(high - 1) {
            for x in 1..<(wide - 1) {
                let i = y * wide + x
                for (n, picture) in pictures.enumerated() {
                    var most: Float = 0
                    for c in 0..<3 {
                        let dx = Float(picture[(i + 1) * 4 + c]) - Float(picture[(i - 1) * 4 + c])
                        let dy = Float(picture[(i + wide) * 4 + c]) - Float(picture[(i - wide) * 4 + c])
                        most = max(most, dx * dx + dy * dy)
                    }
                    found[n] = most
                }
                if found.count > 1 { found.sort() }
                fixed[i] = found[found.count / 4].squareRoot() / 2
            }
        }
        // Surely sky: well inside what was found. Surely in front: full of fixed
        // edges, or far from any sky.
        let deep = box((0..<count).map { owner[$0] == 1 ? 1 : 0 }, w, h, 4), full = box(fixed.map { $0 > 9 ? 1 : 0 }, wide, high, 4)
        let far = box((0..<count).map { owner[$0] == 1 ? 1 : 0 }, w, h, h * 7 / 100)
        var side = [UInt8](repeating: 0, count: all)
        for i in 0..<all {
            let x = i % wide, y = i / wide, part = y / 2 * w + x / 2
            if deep[part] > 0.99, full[i] < 0.02 { side[i] = 1 } else if full[i] > 0.55 && fixed[i] > 9 || far[part] < 0.0005 { side[i] = 2 }
            if side[i] != 0 { queue[0].append(i) }
        }
        for level in 0..<256 {
            var position = 0
            while position < queue[level].count {
                let i = queue[level][position], x = i % wide
                position += 1
                func take(_ j: Int) {
                    guard side[j] == 0 else { return }
                    side[j] = side[i]
                    queue[max(level, min(255, Int(fixed[j] * 2)))].append(j)
                }
                if x > 0 { take(i - 1) }
                if x < wide - 1 { take(i + 1) }
                if i >= wide { take(i - wide) }
                if i < all - wide { take(i + wide) }
            }
            queue[level] = []
        }

        // Between leaves the colour decides: like the sky around here, or like what
        // stands in front? Only when that is much darker: snow looks too much like a cloud.
        func isSky(_ i: Int) -> Float { side[i] == 1 ? 1 : 0 }
        let around = 8, colours = (0..<3).map { c in (0..<all).map { sharp[$0 * 3 + c] } }, means = colours.map { box($0, wide, high, around) }
        for _ in 0..<5 {
            let sky = (0..<all).map(isSky), near = box(sky, wide, high, around)
            var toSky = [Float](repeating: 0, count: all), toFront = toSky, darker = toSky
            for c in 0..<3 {
                let own = box((0..<all).map { colours[c][$0] * sky[$0] }, wide, high, around)
                for i in 0..<all where near[i] > 0.05 && near[i] < 0.95 {
                    let above = own[i] / near[i], front = (means[c][i] - own[i]) / (1 - near[i])
                    toSky[i] += abs(colours[c][i] - above)
                    toFront[i] += abs(colours[c][i] - front)
                    darker[i] += above - front
                }
            }
            for i in 0..<all where darker[i] > 150 { side[i] = toSky[i] < toFront[i] * 0.8 ? 1 : toFront[i] < toSky[i] * 0.8 ? 2 : side[i] }
        }

        // The edge follows the picture itself, a little soft (a guided filter).
        let radius = 2
        let sky = (0..<all).map(isSky)
        let guide = (0..<all).map { (sharp[$0 * 3] * 0.3 + sharp[$0 * 3 + 1] * 0.59 + sharp[$0 * 3 + 2] * 0.11) / 255 }
        let guideMean = box(guide, wide, high, radius), skyMean = box(sky, wide, high, radius)
        let both = box((0..<all).map { guide[$0] * sky[$0] }, wide, high, radius), guideSquare = box(guide.map { $0 * $0 }, wide, high, radius)
        var slope = [Float](repeating: 0, count: all), base = slope
        for i in 0..<all {
            slope[i] = (both[i] - guideMean[i] * skyMean[i]) / (guideSquare[i] - guideMean[i] * guideMean[i] + 0.0004)
            base[i] = skyMean[i] - slope[i] * guideMean[i]
        }
        slope = box(slope, wide, high, radius)
        base = box(base, wide, high, radius)
        var bytes = [UInt8](repeating: 0, count: all * 4)
        for i in 0..<all {
            // Harder than the filter gives, so nothing shines through a mountain.
            let value = UInt8(min(max((slope[i] * guide[i] + base[i] - 0.25) * 2, 0), 1) * 255)
            for c in 0..<4 { bytes[i * 4 + c] = value }
        }
        return image(&bytes, wide, high)
    }

    /// The same for a video: some moments between start and end.
    static func mask(video url: URL, from start: Double, to end: Double) -> CGImage? {
        let frames = frames(url, from: start, to: end)
        return frames.count > 5 ? mask(frames) : nil
    }

    /// Nine moments of a video, or only some of those. Takes a moment, so not on the main thread.
    static func frames(_ url: URL, from start: Double, to end: Double, width: Int = width, only moments: [Int] = Array(0..<9)) -> [CGImage] {
        let asset = AVURLAsset(url: url), ready = DispatchSemaphore(value: 0)
        var whole = 0.0
        Task.detached {
            whole = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
            ready.signal()
        }
        ready.wait()
        guard whole.isFinite, whole > 0.2 else { return [] }
        let last = end > start && end <= whole ? end : whole, first = min(max(start, 0), last - 0.1)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: width, height: width)
        return moments.compactMap { n -> CGImage? in
            try? generator.copyCGImage(at: CMTime(seconds: first + (last - first) * (Double(n) + 0.5) / 9, preferredTimescale: 600), actualTime: nil)
        }
    }

    // MARK: - Pixels

    private static func context(_ data: UnsafeMutableRawPointer?, _ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func pixels(_ image: CGImage, _ w: Int, _ h: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let done = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = context(buffer.baseAddress, w, h) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return done ? bytes : nil
    }

    private static func image(_ bytes: inout [UInt8], _ w: Int, _ h: Int) -> CGImage? {
        bytes.withUnsafeMutableBytes { context($0.baseAddress, w, h)?.makeImage() }
    }

    /// The mean of a square around each pixel.
    private static func box(_ values: [Float], _ w: Int, _ h: Int, _ radius: Int) -> [Float] {
        var rows = [Float](repeating: 0, count: values.count), result = rows
        for y in 0..<h {
            var sum: Float = 0, number: Float = 0
            for x in 0..<min(radius, w) { sum += values[y * w + x]; number += 1 }
            for x in 0..<w {
                if x + radius < w { sum += values[y * w + x + radius]; number += 1 }
                if x - radius - 1 >= 0 { sum -= values[y * w + x - radius - 1]; number -= 1 }
                rows[y * w + x] = sum / number
            }
        }
        for x in 0..<w {
            var sum: Float = 0, number: Float = 0
            for y in 0..<min(radius, h) { sum += rows[y * w + x]; number += 1 }
            for y in 0..<h {
                if y + radius < h { sum += rows[(y + radius) * w + x]; number += 1 }
                if y - radius - 1 >= 0 { sum -= rows[(y - radius - 1) * w + x]; number -= 1 }
                result[y * w + x] = sum / number
            }
        }
        return result
    }
}

/// What a clock can stand in for each video: the sky above a landscape, or else everything around a figure that stays in
/// its place. Looked for once and kept on disk: also when there is nothing in front.
enum VideoSky {
    /// Changes when `SkyFinder` gets better, so older answers are not used.
    private static let version = 3
    private static let kept = 80
    private static let queue = DispatchQueue(label: "sky", qos: .utility)
    private static let folder = AppInfo.cacheDirectory.appendingPathComponent("Skies", isDirectory: true)
    /// Main thread only.
    private static var known: [String: PhotoLayers.Front] = [:]

    /// The answer comes on the main thread; `nil` without a clear sky.
    /// What the user painted in `FrontEditor` comes first.
    static func find(_ url: URL, from start: Double, to end: Double, _ answer: @escaping (CGImage?) -> Void) {
        if FrontEdits.has(url) {
            return queue.async {
                let own = FrontEdits.sky(for: url)
                DispatchQueue.main.async { answer(own) }
            }
        }
        automatic(url, from: start, to: end, answer)
    }

    /// Only what Velieko finds itself.
    static func automatic(_ url: URL, from start: Double, to end: Double, _ answer: @escaping (CGImage?) -> Void) {
        let name = key(url, start, end)
        queue.async {
            let found = autoreleasepool { look(name, url, start, end) }
            DispatchQueue.main.async {
                known[name] = found.front
                answer(found.mask)
            }
        }
    }

    /// What stands in front; right away when that is known.
    static func front(of url: URL, from start: Double, to end: Double, _ answer: @escaping (PhotoLayers.Front) -> Void) {
        if FrontEdits.has(url) { return answer(.own) }
        let name = key(url, start, end)
        if let known = known[name] { return answer(known) }
        automatic(url, from: start, to: end) { _ in answer(known[name] ?? .nothing) }
    }

    #if DEBUG
    /// When everything that was asked is found; the model takes memory while it looks.
    static func whenDoneForTest(_ then: @escaping () -> Void) { queue.async { DispatchQueue.main.async(execute: then) } }
    #endif

    private static func key(_ url: URL, _ start: Double, _ end: Double) -> String {
        let facts = try? FileManager.default.attributesOfItem(atPath: url.path)
        let changed = (facts?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let text = "\(version)|\(url.path)|\(facts?[.size] ?? 0)|\(changed)|\(start)|\(end)"
        return SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    private static func look(_ name: String, _ url: URL, _ start: Double, _ end: Double) -> (front: PhotoLayers.Front, mask: CGImage?) {
        let files = FileManager.default, nothing = folder.appendingPathComponent(name + ".nothing")
        func file(_ front: PhotoLayers.Front) -> URL { folder.appendingPathComponent(name + (front == .figure ? "-figure.png" : ".png")) }
        if files.fileExists(atPath: nothing.path) { return (.nothing, nil) }
        for front in [PhotoLayers.Front.landscape, .figure] {
            if let source = CGImageSourceCreateWithURL(file(front) as CFURL, nil), let saved = CGImageSourceCreateImageAtIndex(source, 0, nil) { return (front, saved) }
        }
        // A clear figure comes first: near one, the finder of skies takes pieces out of it. A small one, such as a boat
        // on a lake, does not: then the landscape does more. The videos that come with Velieko stay as they were made.
        var figure: CGImage?, isLarge = false, isSure = true
        if !url.path.contains("/Resources/LiveVideos/") {
            switch PhotoLayers.figure(inMoments: SkyFinder.frames(url, from: start, to: end, width: 1920, only: [4, 0, 8, 2, 6])) {
            case .found(let mask, let share): (figure, isLarge) = (mask, share > 0.08)
            case .nothing: break
            case .unknown: isSure = false
            }
        }
        let sky = isLarge ? nil : SkyFinder.mask(video: url, from: start, to: end)
        let front: PhotoLayers.Front = sky == nil ? .figure : .landscape, found = sky ?? figure
        // Not kept when the model could not look: next time it may.
        if !isSure { return (found == nil ? .nothing : front, found) }
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        if let found {
            let data = NSMutableData()
            if let target = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) {
                CGImageDestinationAddImage(target, found, nil)
                if CGImageDestinationFinalize(target) { try? data.write(to: file(front), options: .atomic) }
            }
        } else {
            try? Data().write(to: nothing)
        }
        // Small files, but not without end.
        let all = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        if all.count > kept {
            func age(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
            all.sorted { age($0) < age($1) }.prefix(all.count - kept).forEach { try? files.removeItem(at: $0) }
        }
        return (found == nil ? .nothing : front, found)
    }
}
