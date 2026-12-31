import AppKit
import Vision

/// The tools of `FrontEditor` that choose a part of the picture in one click: an object, or a magic wand
/// that takes the colours that look like the one under the mouse. Everything stays on this Mac.
enum FrontTools {
    /// The colours of a picture, RGBA, rows from the top.
    struct Pixels {
        let width: Int, height: Int
        let data: [UInt8]
    }

    /// The picture at the size of the mask.
    static func pixels(of image: CGImage, width: Int, height: Int) -> Pixels? {
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? Pixels(width: width, height: height, data: data) : nil
    }

    /// Magic wand: 255 where the colour is close to the one at (`x`, `y`), rows from the top. `tolerance` 0...1;
    /// `touching` only takes the part that touches the point, otherwise the same colours everywhere in the picture.
    static func wand(_ pixels: Pixels, x: Int, y: Int, tolerance: Double, touching: Bool) -> [UInt8] {
        let width = pixels.width, height = pixels.height, count = width * height
        var chosen = [UInt8](repeating: 0, count: count)
        guard (0..<width).contains(x), (0..<height).contains(y), pixels.data.count >= count * 4 else { return chosen }
        // Within this distance in RGB; a little tolerance always takes the colour itself.
        let most = Int((max(0.005, tolerance) * 441.7).rounded()), limit = most * most
        pixels.data.withUnsafeBufferPointer { data in
            chosen.withUnsafeMutableBufferPointer { chosen in
                let start = (y * width + x) * 4
                let r = Int(data[start]), g = Int(data[start + 1]), b = Int(data[start + 2])
                @inline(__always) func fits(_ index: Int) -> Bool {
                    let i = index * 4, dr = Int(data[i]) - r, dg = Int(data[i + 1]) - g, db = Int(data[i + 2]) - b
                    return dr * dr + dg * dg + db * db <= limit
                }
                guard touching else {
                    for index in 0..<count where fits(index) { chosen[index] = 255 }
                    return
                }
                // A plain list of places still to look around; no new memory for every pixel.
                var stack = [Int32]()
                stack.reserveCapacity(4096)
                @inline(__always) func visit(_ next: Int) {
                    if chosen[next] == 0 && fits(next) { chosen[next] = 255; stack.append(Int32(next)) }
                }
                chosen[y * width + x] = 255
                stack.append(Int32(y * width + x))
                while let last = stack.popLast() {
                    let index = Int(last), px = index % width
                    if px > 0 { visit(index - 1) }
                    if px < width - 1 { visit(index + 1) }
                    if index >= width { visit(index - width) }
                    if index < count - width { visit(index + width) }
                }
            }
        }
        return chosen
    }

    /// Makes `alpha` (rows from the top) an image that can be drawn into the mask.
    static func image(_ alpha: [UInt8], width: Int, height: Int) -> CGImage? {
        guard alpha.count == width * height else { return nil }
        var copy = alpha
        return copy.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)?.makeImage()
        }
    }

    // MARK: - Objects

    /// The object at a place (0...1, (0, 0) at the lower left), white where it is, of any size: what macOS sees with the soft
    /// edge of the model, or only one of them when the other sees nothing there. Slow: not on the main thread.
    static func object(at point: CGPoint, in objects: Objects?, _ model: Cutout.HairBrush?, isVideo: Bool = false) -> CGImage? {
        let found = objects?.object(at: point)
        guard let model, let seen = model.seen() else { return found }
        if isVideo {
            // Hair that waves has no use for a soft edge from one moment: a crisp one, as with what Velieko finds itself.
            guard let shape = found.flatMap({ Cutout.gray($0) }) ?? Cutout.part(of: seen, at: point) else { return found }
            return CutoutEdge.alpha(CutoutEdge.body(seen, shape), on: [model.picture]) ?? found
        }
        let mask = found.map { Cutout.object($0, others: objects?.others(at: point) ?? [], with: seen, on: model.picture) } ?? Cutout.part(of: seen, at: point)
        return mask.flatMap { image($0, width: Cutout.side, height: Cutout.side) } ?? found
    }

    /// The objects Vision finds in the picture (macOS 14 and later): people, animals and other things in front.
    final class Objects {
        private let handler: VNImageRequestHandler
        private let found: AnyObject
        /// The number of the object at each place, 0 for none; rows from the top.
        private let labels: [UInt8]
        private let width: Int, height: Int

        init?(_ picture: CGImage) {
            guard #available(macOS 14, *) else { return nil }
            let request = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(cgImage: picture)
            guard (try? handler.perform([request])) != nil, let found = request.results?.first, !found.allInstances.isEmpty else { return nil }
            let buffer = found.instanceMask
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
            let wide = CVPixelBufferGetWidth(buffer), high = CVPixelBufferGetHeight(buffer)
            let row = CVPixelBufferGetBytesPerRow(buffer), bytes = base.assumingMemoryBound(to: UInt8.self)
            labels = (0..<high).flatMap { y in (0..<wide).map { x in bytes[y * row + x] } }
            width = wide
            height = high
            self.handler = handler
            self.found = found
        }

        private func label(at point: CGPoint) -> Int {
            let x = min(max(Int(point.x * CGFloat(width)), 0), width - 1), y = min(max(height - 1 - Int(point.y * CGFloat(height)), 0), height - 1)
            return Int(labels[y * width + x])
        }

        /// 255 where another object is than the one at this place, at the size of the masks of `Cutout`; rows from the top.
        func others(at point: CGPoint) -> [UInt8] {
            let own = label(at: point), side = Cutout.side
            return (0..<Cutout.count).map { i in
                let label = Int(labels[i / side * height / side * width + i % side * width / side])
                return label == 0 || label == own ? 0 : 255
            }
        }

        /// The object at a place in the picture, as parts of it with (0, 0) at the lower left; nil when there is none.
        /// White where the object is, at the size of the picture. Slow: not on the main thread.
        func object(at point: CGPoint) -> CGImage? {
            guard #available(macOS 14, *), let found = found as? VNInstanceMaskObservation else { return nil }
            let label = label(at: point)
            guard label > 0, found.allInstances.contains(label),
                  let buffer = try? found.generateScaledMaskForImage(forInstances: IndexSet(integer: label), from: handler) else { return nil }
            let image = CIImage(cvPixelBuffer: buffer)
            // Gray, 0...1: as alpha, white where the object is.
            let alpha = image.applyingFilter("CIMaskToAlpha")
            return CIContext(options: [.useSoftwareRenderer: false]).createCGImage(alpha, from: image.extent)
        }
    }
}
