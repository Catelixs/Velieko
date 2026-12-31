import Accelerate
import Compression
import CoreImage
import CoreML
import CryptoKit
import Foundation

/// Cuts what is in front out of a photo, with soft hair and fur. Two finders work together: a model that comes with
/// Velieko (BiRefNet, MIT licence) knows hair, and what macOS finds itself adds whole things the model misses, such as
/// a sword or a building. Everything happens on this Mac.
enum Cutout {
    /// The model looks at a square of this size; masks are kept at this size too.
    static let side = 1024
    static let count = side * side
    /// One at a time: with more screens the same photo is asked for more than once, and the model takes memory.
    static let lock = NSLock()
    private static let context = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])

    // MARK: - The mask

    /// How much of each place is in front, rows from the top; nil when the model can't work here. Slow: not on the main thread.
    /// `figure`: what macOS found, at any size, nil when it found nothing.
    static func mask(_ photo: CGImage, figure: () -> CGImage?) -> [UInt8]? {
        // Not tried on macOS 13, where photos had no figure before either: there everything stays as it was.
        guard #available(macOS 14, *) else { return nil }
        guard let hair = autoreleasepool(invoking: { look(at: photo) }) else { return nil }
        return join(hair, figure().flatMap { gray($0) }, on: photo)
    }

    /// How much two masks are the same: 1 when they are, 0 when they have nothing in common.
    static func overlap(_ a: [UInt8], _ b: [UInt8]) -> Double {
        var both = 0, either = 0
        for i in 0..<min(a.count, b.count) {
            both += Int(min(a[i], b[i]))
            either += Int(max(a[i], b[i]))
        }
        return either == 0 ? 0 : Double(both) / Double(either)
    }

    /// What is in front at every moment; things that only pass by go. Nil when hardly anything stays in its place.
    static func steady(_ masks: [[UInt8]]) -> [UInt8]? {
        guard let middle = middle(masks) else { return nil }
        let whole = share(middle)
        guard whole > 0.02 else { return nil }
        for mask in masks {
            var both = 0
            for i in 0..<count { both += Int(min(mask[i], middle[i])) }
            guard Double(both) / Double(count * 255) > whole * 0.93 else { return nil }
        }
        return middle
    }

    /// The middle value at each place, so hair that waves or a hand that moves for a moment does not count.
    static func middle(_ moments: [[UInt8]]) -> [UInt8]? {
        guard var result = moments.first else { return nil }
        let number = moments.count, length = result.count, rows = 64
        guard number > 1, moments.allSatisfy({ $0.count == length }) else { return number == 1 ? result : nil }
        result.withUnsafeMutableBufferPointer { result in
            let result = result
            DispatchQueue.concurrentPerform(iterations: rows) { row in
                var values = [UInt8](repeating: 0, count: number)
                for i in length * row / rows..<length * (row + 1) / rows {
                    for n in 0..<number {
                        // Put each in its place right away: with so few that is quickest.
                        let value = moments[n][i]
                        var at = n
                        while at > 0, values[at - 1] > value { values[at] = values[at - 1]; at -= 1 }
                        values[at] = value
                    }
                    result[i] = values[number / 2]
                }
            }
        }
        return result
    }

    /// The answer of the model. It is loaded for one photo and goes again: the answers are kept, so it is seldom needed.
    private static func look(at photo: CGImage) -> [UInt8]? { Finder()?.look(at: photo) }

    /// The model, loaded. It takes much memory, so only keep one while it is being used. Not on the main thread.
    final class Finder {
        private let model: MLModel

        /// macOS keeps about 180 MB of preparations for the model. When those do not fit on the disk it does without,
        /// but then takes 5 GB of memory: better the plain cut-out of macOS.
        static func hasRoom(_ free: Int64?) -> Bool { free.map { $0 > 700_000_000 } ?? true }
        private static var free: Int64? {
            let facts = try? FileManager.default.homeDirectoryForCurrentUser.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
            guard let now = facts?.volumeAvailableCapacity else { return nil }
            return max(Int64(now), facts?.volumeAvailableCapacityForImportantUsage ?? 0)
        }

        init?() {
            guard Self.hasRoom(Self.free) else { return nil }
            guard let package = TemplateImages.file("Cutout.mlpackage", in: "Models"), let compiled = try? MLModel.compileModel(at: package) else { return nil }
            defer { try? FileManager.default.removeItem(at: compiled) }
            let how = MLModelConfiguration()
            // Preparing this model for the Neural Engine takes minutes, and the graphics chip draws the wallpaper meanwhile.
            how.computeUnits = .cpuOnly
            guard let model = try? MLModel(contentsOf: compiled, configuration: how) else { return nil }
            self.model = model
        }

        /// How much of each place is in front, rows from the top.
        func look(at photo: CGImage) -> [UInt8]? {
            guard let square = square(photo), let image = try? MLFeatureValue(cgImage: square, pixelsWide: side, pixelsHigh: side, pixelFormatType: kCVPixelFormatType_32BGRA, options: nil),
                  let input = try? MLDictionaryFeatureProvider(dictionary: ["image": image]),
                  let answer = try? model.prediction(from: input).featureValue(for: "alpha")?.multiArrayValue, answer.count == count else { return nil }
            // Whatever kind of number this Mac answers with.
            guard let floats = try? MLMultiArray(shape: [1, 1, NSNumber(value: side), NSNumber(value: side)], dataType: .float32) else { return nil }
            copy(answer, to: floats)
            return floats.withUnsafeBufferPointer(ofType: Float.self) { values in
                // The faintest haze goes, and nearly whole becomes whole.
                values.map { $0.isFinite ? UInt8(min(max(($0 - 0.04) / 0.92, 0), 1) * 255 + 0.5) : 0 }
            }
        }
    }

    // MARK: - The hair brush of `FrontEditor`

    /// Looks again, from close by, where someone swept over the edge of hair or fur. Not on the main thread.
    final class HairBrush {
        let picture: CGImage
        private lazy var finder = Finder()
        private lazy var whole = finder?.look(at: picture)
        /// The object tool asks for the whole picture while a sweep may be worked out.
        private let lock = NSLock()

        init(_ picture: CGImage) { self.picture = picture }

        /// What the model sees in the whole picture. The first time takes seconds.
        func seen() -> [UInt8]? { lock.lock(); defer { lock.unlock() }; return whole }

        /// What to do with the painting in `crop`: first take `cut` away, then add `add`. Both rows from the top.
        struct Change { let cut: [UInt8], add: [UInt8] }

        /// The part of the picture to look at for a sweep; both in pixels, (0, 0) at the lower left. Too close by, the
        /// model no longer sees what the hair belongs to.
        static func crop(for sweep: CGRect, in size: CGSize) -> CGRect {
            let length = max(max(sweep.width, sweep.height) * 2, max(size.width, size.height) * 0.3)
            let width = min(length, size.width).rounded(), height = min(length, size.height).rounded()
            return CGRect(x: min(max(sweep.midX - width / 2, 0), size.width - width).rounded(), y: min(max(sweep.midY - height / 2, 0), size.height - height).rounded(),
                          width: width, height: height)
        }

        /// `painted` and `sweep`: images of the size of the whole painting. `brush`: how wide the sweep was, in its pixels.
        /// Nil when the model sees something else than what was painted, or does not work here.
        func change(_ crop: CGRect, painted: CGImage, sweep: CGImage, brush: CGFloat) -> Change? {
            lock.lock(); defer { lock.unlock() }
            let size = CGSize(width: painted.width, height: painted.height)
            let wide = CGFloat(picture.width) / size.width, high = CGFloat(picture.height) / size.height
            let near = CGRect(x: crop.minX * wide, y: (size.height - crop.maxY) * high, width: crop.width * wide, height: crop.height * high).integral
            guard let part = picture.cropping(to: near), let old = Cutout.gray(painted, part: crop), let swept = Cutout.gray(sweep, part: crop) else { return nil }
            let deep = Int(brush * 0.35 * CGFloat(side) / max(crop.width, crop.height))
            if let answer = finder?.look(at: part), let change = Cutout.brushed(answer, old: old, swept: swept, deep: deep) { return change }
            guard let whole, let image = FrontTools.image(whole, width: side, height: side),
                  let answer = Cutout.gray(image, part: CGRect(x: crop.minX / size.width * CGFloat(side), y: crop.minY / size.height * CGFloat(side),
                                                               width: crop.width / size.width * CGFloat(side), height: crop.height / size.height * CGFloat(side))) else { return nil }
            return Cutout.brushed(answer, old: old, swept: swept, deep: deep)
        }
    }

    /// The answer of the model only where someone swept. What lies `deep` inside the painting always stays; when the model
    /// does not see most of that, it is looking at something else.
    static func brushed(_ answer: [UInt8], old: [UInt8], swept: [UInt8], deep: Int) -> HairBrush.Change? {
        let inside = shrunk(old.map { $0 > 200 ? 255 : 0 }, min(max(deep, 2), 80)), kept = blurred(inside, 5)
        // A little wider than the sweep, so no line stays where its soft edge is.
        let cut = blurred(grown(swept, 8), 9)
        var sure = 0, seen = 0
        for i in 0..<count where inside[i] > 0 && swept[i] > 127 { sure += 1; if answer[i] > 127 { seen += 1 } }
        guard sure < 200 || seen * 2 > sure else { return nil }
        var add = [UInt8](repeating: 0, count: count)
        for i in 0..<count { add[i] = UInt8(Int(max(answer[i], min(kept[i], inside[i]))) * Int(cut[i]) / 255) }
        return .init(cut: cut, add: add)
    }

    /// Made small with care: Core ML's own way skips pixels, and then the model sees less.
    private static func square(_ photo: CGImage) -> CGImage? {
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(photo, in: CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()
    }

    private static func copy(_ from: MLMultiArray, to: MLMultiArray) {
        let step = from.strides[2].intValue, one = from.strides[3].intValue
        to.withUnsafeMutableBytes { target, _ in
            let target = target.bindMemory(to: Float.self)
            from.withUnsafeBytes { source in
                for y in 0..<side {
                    let row = y * step
                    switch from.dataType {
                    case .float32:
                        let source = source.bindMemory(to: Float.self)
                        for x in 0..<side { target[y * side + x] = source[row + x * one] }
                    case .double:
                        let source = source.bindMemory(to: Double.self)
                        for x in 0..<side { target[y * side + x] = Float(source[row + x * one]) }
                    default:
                        // Half precision: a whole row at once, `Float16` does not exist on Intel.
                        guard one == 1, let base = source.baseAddress else { return }
                        var half = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: base + row * 2), height: 1, width: vImagePixelCount(side), rowBytes: side * 2)
                        var full = vImage_Buffer(data: target.baseAddress! + y * side, height: 1, width: vImagePixelCount(side), rowBytes: side * 4)
                        vImageConvert_Planar16FtoPlanarF(&half, &full, 0)
                    }
                }
            }
        }
    }

    /// How much the model doubts well inside of what macOS sees: the part that is neither in front nor behind for it, 0...1.
    /// With busy drawings it does, and then pieces of a leg or a coat would become see-through.
    static func doubt(_ hair: [UInt8], in figure: [UInt8]) -> Double {
        let deep = shrunk(figure.map { $0 > 127 ? 255 : 0 }, 12)
        var all = 0, unsure = 0
        for i in 0..<count where deep[i] > 0 { all += 1; if (25...230).contains(hair[i]) { unsure += 1 } }
        return all == 0 ? 0 : Double(unsure) / Double(all)
    }

    /// The hair of the one and the whole things of the other.
    static func join(_ hair: [UInt8], _ figure: [UInt8]?, on photo: CGImage? = nil) -> [UInt8] {
        let solid = hair.map { $0 > 127 ? 255 : 0 as UInt8 }
        // Haze far from anything solid belongs to the background.
        let sure = hair.map { $0 > 200 ? 255 : 0 as UInt8 }, near = blurred(grown(sure, 40), 25)
        var result = [UInt8](repeating: 0, count: count)
        for i in 0..<count { result[i] = UInt8(Int(hair[i]) * min(255, Int(near[i]) * 3 / 2) / 255) }
        guard let figure else { return result }
        var whole = 0, both = 0
        for i in 0..<count where figure[i] > 127 { whole += 1; if solid[i] > 0 { both += 1 } }
        // The model saw much less: with a building or a bridge, for example. Then macOS knows better.
        guard whole > 0, both * 100 > whole * 72 else { return figure }
        // Photos stay under 0.02; with busy drawings it is 0.12 and more. Or the haze lies in thick patches, not along hairs:
        // a blurry kitten has 7000 of those places, a drawing with soft light 18000.
        guard doubt(hair, in: figure) < 0.06, shrunk(hair.map { (25...230).contains($0) ? 255 : 0 }, 6).reduce(0, { $0 + ($1 > 0 ? 1 : 0) }) < 12_000 else {
            return photo.flatMap { CutoutEdge.alpha(CutoutEdge.body(hair, figure), on: [$0]) }.flatMap { gray($0) } ?? figure
        }
        // Only thick parts that are missing or half there: thin strips along the edge are the background between the hairs.
        let reach = grown(sure, 3)
        var missing = [UInt8](repeating: 0, count: count)
        for i in 0..<count where figure[i] > 127 && reach[i] == 0 { missing[i] = 255 }
        let parts = blurred(grown(shrunk(missing, 16), 26), 5)
        // A see-through patch with the body all around it is no background, unless the model is sure that it is a gap.
        let patches = CutoutEdge.patches(in: result, CutoutEdge.body(hair, figure)), filled = blurred(grown(patches, 2), 3)
        for i in 0..<count { result[i] = max(result[i], filled[i], UInt8(Int(parts[i]) * Int(figure[i]) / 255)) }
        return result
    }

    /// One object with the soft edge of the model. `found`: what macOS sees of it; `others`: where it sees something else.
    static func object(_ found: CGImage, others: [UInt8], with seen: [UInt8], on photo: CGImage) -> [UInt8]? {
        guard let figure = gray(found), others.count == count, seen.count == count else { return nil }
        // Only near this object, and not on its neighbour.
        let near = blurred(grown(figure.map { $0 > 127 ? 255 : 0 }, 30), 25)
        var hair = [UInt8](repeating: 0, count: count)
        for i in 0..<count where others[i] == 0 || figure[i] > 127 { hair[i] = UInt8(Int(seen[i]) * Int(near[i]) / 255) }
        return join(hair, figure, on: photo)
    }

    /// The part of what the model sees that touches a place (0...1, (0, 0) at the lower left); nil when it sees nothing there.
    static func part(of seen: [UInt8], at point: CGPoint) -> [UInt8]? {
        let x = min(max(Int(point.x * CGFloat(side)), 0), side - 1), y = min(max(side - 1 - Int(point.y * CGFloat(side)), 0), side - 1), start = y * side + x
        guard seen.count == count, seen[start] > 127 else { return nil }
        var whole = [UInt8](repeating: 0, count: count), stack = [start]
        whole[start] = 255
        while let i = stack.popLast() {
            for (next, fits) in [(i - 1, i % side > 0), (i + 1, i % side < side - 1), (i - side, i >= side), (i + side, i < count - side)] where fits && whole[next] == 0 && seen[next] > 100 {
                whole[next] = 255
                stack.append(next)
            }
        }
        let near = blurred(grown(whole, 12), 9), part = seen.indices.map { UInt8(Int(seen[$0]) * Int(near[$0]) / 255) }
        // A speck, or the whole picture: not a thing someone clicked on.
        return (0.001...0.85).contains(share(part)) ? part : nil
    }

    private typealias Filter = (UnsafePointer<vImage_Buffer>, UnsafePointer<vImage_Buffer>) -> vImage_Error

    private static func filtered(_ values: [UInt8], _ filter: Filter) -> [UInt8] {
        var values = values, result = [UInt8](repeating: 0, count: count)
        values.withUnsafeMutableBytes { from in
            result.withUnsafeMutableBytes { to in
                var a = vImage_Buffer(data: from.baseAddress!, height: vImagePixelCount(side), width: vImagePixelCount(side), rowBytes: side)
                var b = vImage_Buffer(data: to.baseAddress!, height: vImagePixelCount(side), width: vImagePixelCount(side), rowBytes: side)
                _ = filter(&a, &b)
            }
        }
        return result
    }
    private static func grown(_ values: [UInt8], _ radius: Int) -> [UInt8] { let k = vImagePixelCount(radius * 2 + 1); return filtered(values) { vImageMax_Planar8($0, $1, nil, 0, 0, k, k, 0) } }
    private static func shrunk(_ values: [UInt8], _ radius: Int) -> [UInt8] { let k = vImagePixelCount(radius * 2 + 1); return filtered(values) { vImageMin_Planar8($0, $1, nil, 0, 0, k, k, 0) } }
    private static func blurred(_ values: [UInt8], _ size: UInt32) -> [UInt8] { filtered(values) { vImageTentConvolve_Planar8($0, $1, nil, 0, 0, size, size, 0, vImage_Flags(kvImageEdgeExtend)) } }

    /// The part of the picture that is in front, 0...1.
    static func share(_ mask: [UInt8]) -> Double { Double(mask.reduce(0) { $0 + Int($1) }) / Double(mask.count * 255) }

    /// How transparent a picture is at each place, at the size of the masks. `part`: only this part of it, (0, 0) at the lower left.
    static func gray(_ image: CGImage, part: CGRect? = nil) -> [UInt8]? {
        var values = [UInt8](repeating: 0, count: count)
        let drawn = values.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            context.interpolationQuality = .high
            let part = part ?? CGRect(x: 0, y: 0, width: image.width, height: image.height), wide = CGFloat(side) / part.width, high = CGFloat(side) / part.height
            context.draw(image, in: CGRect(x: -part.minX * wide, y: -part.minY * high, width: CGFloat(image.width) * wide, height: CGFloat(image.height) * high))
            return true
        }
        return drawn ? values : nil
    }

    // MARK: - The picture

    /// The photo with only what the mask keeps. The colour of the old background goes out of the soft edge, so hair has no light rim.
    static func apply(_ mask: [UInt8], to photo: CGImage) -> CGImage? {
        guard mask.count == count, let alpha = FrontTools.image(mask, width: side, height: side) else { return nil }
        return apply(alpha, to: photo)
    }

    /// `alpha`: see-through where nothing is in front, of any size.
    static func apply(_ alpha: CGImage, to photo: CGImage) -> CGImage? {
        let width = photo.width, height = photo.height, area = CGRect(x: 0, y: 0, width: width, height: height)
        let space = photo.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        func canvas(_ wide: Int, _ high: Int) -> CGContext? {
            let context = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide * 4, space: space, bitmapInfo: info)
            context?.interpolationQuality = .high
            return context
        }
        // The colours around each place, once of what is in front and once of what is behind; soft, so small is enough.
        let small = CGRect(x: 0, y: 0, width: 512, height: 512)
        guard let front = canvas(512, 512), let behind = canvas(512, 512), let result = canvas(width, height),
              let frontWide = canvas(width, height), let behindWide = canvas(width, height) else { return nil }
        for (context, mode) in [(front, CGBlendMode.destinationIn), (behind, .destinationOut)] {
            context.draw(photo, in: small)
            context.setBlendMode(mode)
            context.draw(alpha, in: small)
        }
        func spread(_ from: CGContext, into: CGContext) -> Bool {
            guard let picture = from.makeImage() else { return false }
            let image = CIImage(cgImage: picture, options: [.colorSpace: NSNull()])
            // The near colours over the wide ones, so little stays empty between them.
            let wide = image.clampedToExtent().applyingGaussianBlur(sigma: 10).cropped(to: small), near = image.clampedToExtent().applyingGaussianBlur(sigma: 2.5).cropped(to: small)
            guard let soft = context.createCGImage(near.composited(over: wide), from: small, format: .RGBA8, colorSpace: space) else { return false }
            into.draw(soft, in: area)
            return true
        }
        guard spread(front, into: frontWide), spread(behind, into: behindWide) else { return nil }
        result.draw(alpha, in: area)
        // Now `result` holds how much is in front; the colours come below.
        guard let sharp = canvas(width, height) else { return nil }
        sharp.draw(photo, in: area)
        guard let out = result.data?.assumingMemoryBound(to: UInt8.self), let original = sharp.data?.assumingMemoryBound(to: UInt8.self),
              let near = frontWide.data?.assumingMemoryBound(to: UInt8.self), let far = behindWide.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        DispatchQueue.concurrentPerform(iterations: height) { y in
            for i in stride(from: y * width * 4, to: (y + 1) * width * 4, by: 4) {
                // A photo that is see-through itself stays so.
                let a = Int(out[i + 3]) * Int(original[i + 3]) / 255
                out[i + 3] = UInt8(a)
                if a == 0 { out[i] = 0; out[i + 1] = 0; out[i + 2] = 0; continue }
                if a == 255 { out[i] = original[i]; out[i + 1] = original[i + 1]; out[i + 2] = original[i + 2]; continue }
                let nearA = max(1, Int(near[i + 3])), farA = Int(far[i + 3])
                for c in i..<i + 3 {
                    let f = min(255, Int(near[c]) * 255 / nearA), b = farA == 0 ? Int(original[c]) : min(255, Int(far[c]) * 255 / farA)
                    // What the photo shows here is a bit of both: take the background out.
                    let rest = Int(original[c]) - (f * a + b * (255 - a)) / 255
                    out[c] = UInt8(min(max(f + rest * a / 255, 0), 255) * a / 255)
                }
            }
        }
        return result.makeImage()
    }

    // MARK: - Kept answers

    /// Finding out takes seconds, so the answer for a photo stays, also after a restart. macOS may clear this folder.
    static var folder: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("io.github.catelixs.velieko/Cutouts", isDirectory: true) }
    private static let most = 60
    private static let version = 1

    private static func file(for url: URL) -> URL? {
        guard let facts = try? FileManager.default.attributesOfItem(atPath: url.path), let size = facts[.size] as? Int, let date = facts[.modificationDate] as? Date else { return nil }
        let name = "\(version)|\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion)|\(url.standardizedFileURL.path)|\(size)|\(date.timeIntervalSince1970)"
        return folder.appendingPathComponent(SHA256.hash(data: Data(name.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() + ".mask")
    }

    /// An empty answer: nothing is in front of this photo.
    static func kept(for url: URL) -> [UInt8]? {
        // A plain, small file only: a link or a pipe put there by someone else could make reading it wait forever.
        guard let file = file(for: url), let facts = try? FileManager.default.attributesOfItem(atPath: file.path), facts[.type] as? FileAttributeType == .typeRegular,
              let size = facts[.size] as? Int, (1..<count * 2).contains(size), let packed = try? Data(contentsOf: file), !packed.isEmpty else { return nil }
        // Never more than there should be, whatever the file says.
        var bytes = [UInt8](repeating: 0, count: count + 1)
        let length = packed.withUnsafeBytes { compression_decode_buffer(&bytes, count + 1, $0.bindMemory(to: UInt8.self).baseAddress!, packed.count, nil, COMPRESSION_LZFSE) }
        guard length == count || length == 1 else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return length == 1 ? [] : Array(bytes.prefix(count))
    }

    static func keep(_ mask: [UInt8], for url: URL) {
        guard let file = file(for: url), let packed = try? (Data(mask.isEmpty ? [0] : mask) as NSData).compressed(using: .lzfse) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? (packed as Data).write(to: file, options: .atomic)
        let date = { (file: URL) in (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        guard let all = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]), all.count > most else { return }
        for old in all.map({ ($0, date($0)) }).sorted(by: { $0.1 > $1.1 }).dropFirst(most) { try? FileManager.default.removeItem(at: old.0) }
    }
}
