import Accelerate
import CoreGraphics

/// A crisp outline for drawings and videos. First the rough shape: the whole body macOS sees, minus the gaps the model is
/// sure of. Then only a narrow strip along its edge is worked out again on the picture itself, at full sharpness: from
/// inside and from outside both grow until they meet at the strongest line in between.
enum CutoutEdge {
    /// 255 or 0 at each place, at the size of the masks of `Cutout`; rows from the top. `figure`: what macOS sees.
    /// Without `figure` the model decides alone.
    static func body(_ seen: [UInt8], _ figure: [UInt8]?) -> [UInt8] {
        let side = Cutout.side, count = Cutout.count
        guard let figure else { return filled(seen.map { $0 > 127 ? 255 : 0 }, side, side) }
        var body = figure.map { $0 > 127 ? 255 : 0 as UInt8 }
        // A real gap (between an arm and the body) has a sharp edge all around for the model. Where it just does not know,
        // it fades away slowly: that is no gap.
        let empty = (0..<count).map { body[$0] > 0 && seen[$0] < 31 }, sharp = most(seen, side, side, 5)
        var gaps = [UInt8](repeating: 0, count: count)
        for part in parts(empty, side, side) where part.count >= 300 {
            var rim = 0, crisp = 0
            for i in part {
                let x = i % side
                let isRim = x == 0 || x == side - 1 || i < side || i >= count - side || !empty[i - 1] || !empty[i + 1] || !empty[i - side] || !empty[i + side]
                if isRim { rim += 1; if sharp[i] > 229 { crisp += 1 } }
            }
            if Double(crisp) > Double(rim) * 0.85 { for i in part { gaps[i] = 255 } }
        }
        let wide = most(gaps, side, side, 3)
        for i in 0..<count where wide[i] > 0 && seen[i] < 127 { body[i] = 0 }
        return filled(body, side, side)
    }

    /// 255 where the body is see-through without a way to what is around it.
    static func patches(in mask: [UInt8], _ body: [UInt8]) -> [UInt8] {
        let side = Cutout.side
        var result = [UInt8](repeating: 0, count: Cutout.count)
        for part in parts(mask.map { $0 < 230 }, side, side) where part.allSatisfy({ body[$0] > 0 }) { for i in part { result[i] = 255 } }
        return result
    }

    /// Specks inside the body are no gaps, and specks next to it are no figure.
    private static func filled(_ body: [UInt8], _ width: Int, _ height: Int) -> [UInt8] {
        var body = body
        let least = width * height / 2600
        for part in parts(body.map { $0 == 0 }, width, height) where part.count < least { for i in part { body[i] = 255 } }
        for part in parts(body.map { $0 > 0 }, width, height) where part.count < least { for i in part { body[i] = 0 } }
        return body
    }

    /// The body with its edge on the lines of the picture: how much of each place it covers, at the size of the pictures.
    /// More moments of a video: what stands still in all of them counts, water that moves behind it does not.
    static func alpha(_ body: [UInt8], on moments: [CGImage]) -> CGImage? {
        guard let first = moments.first, first.width > 16, first.height > 16, let rough = FrontTools.image(body, width: Cutout.side, height: Cutout.side) else { return nil }
        let width = first.width, height = first.height, count = width * height
        guard let picture = usual(moments, width, height), let shape = covering(rough, width, height) else { return nil }
        let reach = max(3, Int((Double(max(width, height)) / 320).rounded()))
        // 1 is surely in front, 2 surely behind. A thin part, such as a finger, keeps its middle.
        func sure(_ values: [UInt8]) -> [Bool] {
            let core = least(values, width, height, reach), wide = most(core, width, height, reach + 2), slim = least(values, width, height, 1)
            return (0..<count).map { core[$0] > 0 || slim[$0] > 0 && wide[$0] == 0 }
        }
        let front = sure(shape.map { $0 > 127 ? 255 : 0 }), behind = sure(shape.map { $0 > 127 ? 0 : 255 })
        var owner = [UInt8](repeating: 0, count: count), queue = [[Int32]](repeating: [], count: 256)
        for i in 0..<count { owner[i] = front[i] ? 1 : behind[i] ? 2 : 0 }
        picture.withUnsafeBufferPointer { picture in
            owner.withUnsafeMutableBufferPointer { owner in
                func difference(_ a: Int, _ b: Int) -> Int {
                    var most = 0
                    for c in 0..<3 { most = max(most, abs(Int(picture[a * 4 + c]) - Int(picture[b * 4 + c]))) }
                    return most
                }
                func neighbours(_ i: Int, _ visit: (Int) -> Void) {
                    let x = i % width
                    if x > 0 { visit(i - 1) }
                    if x < width - 1 { visit(i + 1) }
                    if i >= width { visit(i - width) }
                    if i < count - width { visit(i + width) }
                }
                // The easiest step first, so the two meet where the picture changes most.
                var waiting = [UInt8](repeating: 0, count: count)
                func offer(_ i: Int, _ level: Int) {
                    neighbours(i) { j in
                        guard owner[j] == 0 else { return }
                        let step = max(level, difference(i, j))
                        if waiting[j] == 0 || step < Int(waiting[j]) - 1 { waiting[j] = UInt8(min(step + 1, 255)); queue[step].append(Int32(j)) }
                    }
                }
                for i in 0..<count where owner[i] != 0 { offer(i, 0) }
                for level in 0..<256 {
                    var position = 0
                    while position < queue[level].count {
                        let i = Int(queue[level][position])
                        position += 1
                        guard owner[i] == 0 else { continue }
                        // Whichever side reaches it most easily.
                        var best = 256, side: UInt8 = 0
                        neighbours(i) { j in if owner[j] != 0 { let step = difference(i, j); if step < best { best = step; side = owner[j] } } }
                        owner[i] = side
                        offer(i, level)
                    }
                    queue[level] = []
                }
            }
        }
        // Without the steps of single pixels, and then as soft as the edge of a letter.
        let smooth = blurred(owner.map { $0 == 1 ? 255 : 0 }, width, height, 5).map { $0 > 127 ? 255 : 0 as UInt8 }
        return FrontTools.image(blurred(smooth, width, height, 3), width: width, height: height)
    }

    // MARK: - Pixels

    /// The usual colour of each place, RGBA, a little soft against noise.
    private static func usual(_ moments: [CGImage], _ width: Int, _ height: Int) -> [UInt8]? {
        let pictures = moments.compactMap { FrontTools.pixels(of: $0, width: width, height: height)?.data }
        guard pictures.count == moments.count, var result = pictures.first else { return nil }
        if pictures.count > 2 {
            let number = pictures.count
            result.withUnsafeMutableBufferPointer { result in
                let result = result
                DispatchQueue.concurrentPerform(iterations: height) { y in
                    var values = [UInt8](repeating: 0, count: number)
                    for i in y * width * 4..<(y + 1) * width * 4 where i % 4 != 3 {
                        for n in 0..<number {
                            // Put each in its place right away: with so few that is quickest.
                            let value = pictures[n][i]
                            var at = n
                            while at > 0, values[at - 1] > value { values[at] = values[at - 1]; at -= 1 }
                            values[at] = value
                        }
                        result[i] = values[number / 2]
                    }
                }
            }
        }
        var soft = [UInt8](repeating: 0, count: result.count)
        let done = result.withUnsafeMutableBytes { from in
            soft.withUnsafeMutableBytes { to -> Bool in
                var a = vImage_Buffer(data: from.baseAddress!, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 4)
                var b = vImage_Buffer(data: to.baseAddress!, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 4)
                return vImageTentConvolve_ARGB8888(&a, &b, nil, 0, 0, 3, 3, nil, vImage_Flags(kvImageEdgeExtend)) == kvImageNoError
            }
        }
        return done ? soft : nil
    }

    /// How much an image covers, at another size; rows from the top.
    private static func covering(_ image: CGImage, _ width: Int, _ height: Int) -> [UInt8]? {
        var values = [UInt8](repeating: 0, count: width * height)
        let drawn = values.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? values : nil
    }

    /// The parts of what is true that hang together, each as a list of places.
    private static func parts(_ values: [Bool], _ width: Int, _ height: Int) -> [[Int]] {
        var left = values, result: [[Int]] = []
        for start in left.indices where left[start] {
            var part = [start], position = 0
            left[start] = false
            while position < part.count {
                let i = part[position], x = i % width
                position += 1
                if x > 0, left[i - 1] { left[i - 1] = false; part.append(i - 1) }
                if x < width - 1, left[i + 1] { left[i + 1] = false; part.append(i + 1) }
                if i >= width, left[i - width] { left[i - width] = false; part.append(i - width) }
                if i + width < left.count, left[i + width] { left[i + width] = false; part.append(i + width) }
            }
            result.append(part)
        }
        return result
    }

    private static func filtered(_ values: [UInt8], _ width: Int, _ height: Int, _ filter: (UnsafePointer<vImage_Buffer>, UnsafePointer<vImage_Buffer>) -> vImage_Error) -> [UInt8] {
        var values = values, result = [UInt8](repeating: 0, count: values.count)
        values.withUnsafeMutableBytes { from in
            result.withUnsafeMutableBytes { to in
                var a = vImage_Buffer(data: from.baseAddress!, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
                var b = vImage_Buffer(data: to.baseAddress!, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
                _ = filter(&a, &b)
            }
        }
        return result
    }
    private static func most(_ v: [UInt8], _ w: Int, _ h: Int, _ radius: Int) -> [UInt8] { let k = vImagePixelCount(radius * 2 + 1); return filtered(v, w, h) { vImageMax_Planar8($0, $1, nil, 0, 0, k, k, 0) } }
    private static func least(_ v: [UInt8], _ w: Int, _ h: Int, _ radius: Int) -> [UInt8] { let k = vImagePixelCount(radius * 2 + 1); return filtered(v, w, h) { vImageMin_Planar8($0, $1, nil, 0, 0, k, k, 0) } }
    private static func blurred(_ v: [UInt8], _ w: Int, _ h: Int, _ size: UInt32) -> [UInt8] { filtered(v, w, h) { vImageBoxConvolve_Planar8($0, $1, nil, 0, 0, size, size, 0, vImage_Flags(kvImageEdgeExtend)) } }
}
