import AppKit

/// Which wallpaper fits the part of the day: lighter ones in the morning and
/// afternoon, darker ones in the evening and at night. Velieko measures how
/// light each one is from its small picture.
enum DayFit {
    /// How light a picture is, 0 (black) to 1 (white). Kept per file and start.
    private static var known: [String: Double] = [:]

    private static func key(_ item: VideoItem) -> String { "\(item.path)|\(Int(item.trimStart))" }

    /// Average lightness, as people see it (green counts most).
    static func lightness(of image: CGImage) -> Double? {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var total = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            total += 0.2126 * Double(pixels[index]) + 0.7152 * Double(pixels[index + 1]) + 0.0722 * Double(pixels[index + 2])
        }
        return total / Double(side * side) / 255
    }

    /// The order of the parts from dark to light.
    private static let darkToLight: [DayPart] = [.night, .evening, .morning, .afternoon]

    /// The wallpapers that fit `part`, from a list sorted from dark to light.
    /// With four or more, each part gets its own quarter; with fewer, the one
    /// closest to where the part stands.
    static func fitting(_ sorted: [VideoItem], for part: DayPart) -> [VideoItem] {
        guard !sorted.isEmpty, let place = darkToLight.firstIndex(of: part) else { return sorted }
        let count = sorted.count
        if count < darkToLight.count {
            let index = Int((Double(place) / Double(darkToLight.count - 1) * Double(count - 1)).rounded())
            return [sorted[index]]
        }
        return Array(sorted[place * count / 4 ..< (place + 1) * count / 4])
    }

    /// Measures what is not known yet, then answers on the main thread with a
    /// wallpaper for `part`; `current` stays when it fits. Never waits more
    /// than a few seconds: what could not be measured counts as halfway.
    static func pick(from items: [VideoItem], for part: DayPart, current: UUID?, _ answer: @escaping (VideoItem?) -> Void) {
        let unknown = items.filter { known[key($0)] == nil }
        var left = unknown.count
        var answered = false
        func finish() {
            guard !answered else { return }
            answered = true
            let sorted = items.sorted { (known[key($0)] ?? 0.5, $0.id.uuidString) < (known[key($1)] ?? 0.5, $1.id.uuidString) }
            let candidates = fitting(sorted, for: part)
            if let current, candidates.contains(where: { $0.id == current }) { return answer(items.first { $0.id == current }) }
            answer(candidates.randomElement())
        }
        guard left > 0 else { return finish() }
        for item in unknown {
            VideoThumbnails.load(item) { image in
                if let value = lightness(of: image) { known[key(item)] = value }
                left -= 1
                if left == 0 { finish() }
            }
        }
        // A picture that cannot be made never calls back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { finish() }
    }

    #if DEBUG
    static func lightnessForTest(_ item: VideoItem) -> Double? { known[key(item)] }
    #endif
}
