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

    /// The ones for `part`: those you set for it, and the automatic ones
    /// whose lightness fits it among all of them. When nothing is meant for
    /// it, the automatic ones (or else all) by lightness.
    static func candidates(_ items: [VideoItem], for part: DayPart, lightness: (VideoItem) -> Double) -> [VideoItem] {
        func sorted(_ list: [VideoItem]) -> [VideoItem] { list.sorted { (lightness($0), $0.id.uuidString) < (lightness($1), $1.id.uuidString) } }
        let chosen = items.filter { $0.when.parts?.contains(part) == true }
        let found = chosen + fitting(sorted(items), for: part).filter { $0.when.parts == nil }
        guard found.isEmpty else { return found }
        let automatic = items.filter { $0.when.parts == nil }
        return fitting(sorted(automatic.isEmpty ? items : automatic), for: part)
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
            let found = candidates(items, for: part) { known[key($0)] ?? 0.5 }
            if let current, found.contains(where: { $0.id == current }) { return answer(items.first { $0.id == current }) }
            answer(found.randomElement())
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

/// "At set times": each wallpaper comes from its own time, such as 14:00,
/// and stays until the next one's time.
enum TimeTable {
    /// The times to choose from, every half hour.
    static let step = 30
    static var choices: [Int] { Array(stride(from: 0, to: 1440, by: step)) }

    /// The time shown for one without its own: spread over the day from 08:00.
    static func standardMinute(_ index: Int, of count: Int) -> Int {
        (8 * 60 + index * 1440 / max(count, 1)) / step * step % 1440
    }

    static func minute(of item: VideoItem, in items: [VideoItem]) -> Int {
        if let own = item.startMinute { return own }
        return standardMinute(items.firstIndex { $0.id == item.id } ?? 0, of: items.count)
    }

    /// The one whose time came last; before the first time of the day, the
    /// last one of yesterday.
    static func current(_ items: [VideoItem], at minute: Int) -> VideoItem? {
        let timed = items.map { ($0, Self.minute(of: $0, in: items)) }
        let passed = timed.filter { $0.1 <= minute }
        return (passed.isEmpty ? timed : passed).max { $0.1 < $1.1 }?.0
    }

    static func nextChange(_ items: [VideoItem], after date: Date) -> Date {
        Set(items.map { minute(of: $0, in: items) }).compactMap {
            Calendar.current.nextDate(after: date, matching: DateComponents(hour: $0 / 60, minute: $0 % 60), matchingPolicy: .nextTime)
        }.min() ?? date.addingTimeInterval(3600)
    }

    /// The middle of the biggest stretch without a time; 08:00 for the first.
    static func freeMinute(taken: [Int]) -> Int {
        let times = Set(taken).sorted()
        guard let first = times.first, let last = times.last else { return 8 * 60 }
        var best = (start: last, length: first + 1440 - last)
        if times.count > 1 {
            let gaps = zip(times, times.dropFirst()).map { (start: $0, length: $1 - $0) }
            let inside = gaps.max { $0.length < $1.length }!
            if inside.length >= best.length { best = inside }
        }
        return (best.start + best.length / 2) / step * step % 1440
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("jmm")
        return formatter
    }()

    static func label(_ minute: Int) -> String {
        let date = Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date(timeIntervalSinceReferenceDate: 0)) ?? Date()
        return formatter.string(from: date)
    }
}

extension WallpaperSettings {
    /// Gives each one that takes turns at set times a time of its own, in the
    /// biggest free stretch of the day, so the times stay when one is added
    /// or left out later and a new one does not land on another's time.
    mutating func fillStartTimes() {
        guard rotationEnabled, rotationAtTimes else { return }
        for id in turns.map(\.id) {
            guard let index = playlist.firstIndex(where: { $0.id == id }), playlist[index].startMinute == nil else { continue }
            playlist[index].startMinute = TimeTable.freeMinute(taken: turns.compactMap(\.startMinute))
        }
    }
}
