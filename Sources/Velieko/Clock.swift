import AppKit

/// The clock on the desktop. One for all wallpapers, so it stays where you put it.
struct ClockStyle: Codable, Equatable {
    static let sizes = 0.05...0.5
    static let colours = ["#FFFFFF", "#1B1B1F", "#FFD43B", "#FF9F2E", "#FF5CA8", "#7DB4FF", "#7BE0A6"]

    enum Kind: String, Codable, CaseIterable {
        case digital, stacked, hands, numbers, words
        var hasHands: Bool { self == .hands || self == .numbers }
        var label: String {
            switch self {
            case .digital: return L("Digital")
            case .stacked: return L("Under each other")
            case .hands: return L("Hands")
            case .numbers: return L("Hands with numbers")
            case .words: return L("In words")
            }
        }
    }
    enum Plate: String, Codable, CaseIterable {
        case none, dark, light
        var label: String { self == .none ? L("None") : self == .dark ? L("Dark") : L("Light") }
    }
    enum Hours: String, Codable, CaseIterable {
        case mac, twelve, twentyFour
        var label: String { self == .mac ? L("Same as my Mac") : self == .twelve ? L("12 hours") : L("24 hours") }
    }
    enum DatePlace: String, Codable, CaseIterable {
        case above, below, own
        var label: String { self == .above ? L("Above the clock") : self == .below ? L("Below the clock") : L("Own place") }
    }
    enum DateForm: String, Codable, CaseIterable {
        case full, short, numbers, weekday
        var template: String { self == .full ? "EEEEdMMMM" : self == .short ? "EEEdMMM" : self == .numbers ? "ddMMyyyy" : "EEEE" }
    }

    var isOn = false
    var kind = Kind.digital
    /// The middle of the clock, as a part of the screen; (0, 0) is the lower left corner.
    var x = 0.5, y = 0.76
    /// Height of the digits, as a part of the height of the screen.
    var size = 0.16
    var letters = UILook.Letters.standard
    /// A family on this Mac, instead of `letters`.
    var family: String?
    /// Index in `ClockDrawing.weights`.
    var thickness = 5
    var colour = "#FFFFFF"
    /// The colour at the bottom, when it is another one.
    var fadesTo: String?
    var isOutlined = false
    var opacity = 1.0
    /// How strong the shadow or the glow is.
    var shadow = 0.28
    var glows = false
    var plate = Plate.none
    var hours = Hours.mac
    var showsSeconds = false
    var showsDate = true
    var datePlace = DatePlace.above
    /// The middle of the date when it has its own place.
    var dateX = 0.5, dateY = 0.9
    var dateSize = 1.0
    var dateForm = DateForm.full
    var dateColour: String?
    /// Next to the date, on the same line.
    var showsBattery = false, showsWeather = false
    var town: Town?
    /// Behind the landscape, or the person or thing in a photo, when that is clear.
    var isBehind = true
    /// The date, the weather and the battery go behind it as well. Off at first:
    /// small letters are hard to read when something covers them.
    var dateBehind = false
    /// A video and the clock move apart along with the mouse. Photos have their own switch.
    var moves = false

    /// Another look by chance; place, size and what it shows stay.
    mutating func surprise() {
        kind = Kind.allCases.randomElement()!
        (letters, family) = (UILook.Letters.allCases.randomElement()!, nil)
        thickness = (1...8).randomElement()!
        colour = Self.colours.filter { $0 != "#1B1B1F" }.randomElement()!
        fadesTo = Bool.random() ? Self.colours.filter { $0 != colour && $0 != "#1B1B1F" }.randomElement() : nil
        isOutlined = thickness > 4 && Int.random(in: 0..<4) == 0
        glows = Int.random(in: 0..<3) == 0
        shadow = glows ? 0.8 : 0.28
        dateColour = nil
    }

    /// The look and place as they were at first.
    mutating func reset() {
        var fresh = ClockStyle()
        (fresh.isOn, fresh.town, fresh.showsWeather, fresh.showsBattery) = (isOn, town, showsWeather, showsBattery)
        self = fresh
    }

    var goesBehind: Bool { isOn && isBehind }
    var dateGoesBehind: Bool { goesBehind && dateBehind }
    var leans: Bool { isOn && moves }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), usual = ClockStyle()
        func number(_ key: CodingKeys, _ range: ClosedRange<Double>, _ other: Double) -> Double {
            (try? c.decode(Double.self, forKey: key)).map { min(max($0, range.lowerBound), range.upperBound) } ?? other
        }
        isOn = (try? c.decode(Bool.self, forKey: .isOn)) ?? false
        x = number(.x, 0...1, usual.x)
        y = number(.y, 0...1, usual.y)
        size = number(.size, Self.sizes, usual.size)
        func one<T: Decodable>(_ key: CodingKeys, _ other: T) -> T { (try? c.decode(T.self, forKey: key)) ?? other }
        func hex(_ key: CodingKeys) -> String? { (try? c.decode(String.self, forKey: key)).flatMap { NSColor(hex: $0) == nil ? nil : $0 } }
        kind = one(.kind, usual.kind)
        family = try? c.decode(String.self, forKey: .family)
        thickness = min(max(one(.thickness, usual.thickness), 0), ClockDrawing.weights.count - 1)
        fadesTo = hex(.fadesTo)
        isOutlined = one(.isOutlined, false)
        opacity = number(.opacity, 0.1...1, usual.opacity)
        shadow = number(.shadow, 0...1, usual.shadow)
        glows = one(.glows, false)
        plate = one(.plate, usual.plate)
        hours = one(.hours, usual.hours)
        showsSeconds = one(.showsSeconds, false)
        datePlace = one(.datePlace, usual.datePlace)
        dateX = number(.dateX, 0...1, usual.dateX)
        dateY = number(.dateY, 0...1, usual.dateY)
        dateSize = number(.dateSize, 0.5...3, usual.dateSize)
        dateForm = one(.dateForm, usual.dateForm)
        dateColour = hex(.dateColour)
        letters = (try? c.decode(UILook.Letters.self, forKey: .letters)) ?? .standard
        if let text = try? c.decode(String.self, forKey: .colour), NSColor(hex: text) != nil { colour = text }
        showsDate = (try? c.decode(Bool.self, forKey: .showsDate)) ?? true
        showsBattery = (try? c.decode(Bool.self, forKey: .showsBattery)) ?? false
        if let place = try? c.decode(Town.self, forKey: .town), abs(place.latitude) <= 90, abs(place.longitude) <= 180 { town = place }
        showsWeather = town != nil && (try? c.decode(Bool.self, forKey: .showsWeather)) == true
        isBehind = (try? c.decode(Bool.self, forKey: .isBehind)) ?? true
        dateBehind = one(.dateBehind, false)
        moves = (try? c.decode(Bool.self, forKey: .moves)) ?? false
    }
}

/// A wallpaper that can show the clock.
protocol ClockWallpaper: NSView {
    var clock: ClockFace { get }
    func show(clock style: ClockStyle)
}

/// Shows the time and the date. Draws again once a minute, or once a second
/// when the clock shows seconds and the wallpaper is not paused.
final class ClockFace {
    let layer = CALayer()
    /// The line with the date. Small letters are hard to read when something
    /// covers them, so this stays in front of everything, unless the user wants it behind.
    let front = CALayer()
    private let time = CALayer(), line = CALayer()
    private(set) var style = ClockStyle()
    private var bounds = CGRect.zero, scale: CGFloat = 2
    private var shown = "", shownLine = ""
    private var known: (minute: Int, extras: [(symbol: String, text: String)])?
    /// A paused wallpaper has nobody looking at its seconds.
    var isPaused = false { didSet { if isPaused != oldValue { Ticker.shared.plan(); if !isPaused { tick() } } } }
    fileprivate var countsSeconds: Bool { style.isOn && style.showsSeconds && style.kind != .words && !isPaused }

    init() {
        for part in [layer, front] {
            part.isHidden = true
            part.shadowOffset = .zero
        }
        front.zPosition = 1
        layer.addSublayer(time)
        front.addSublayer(line)
        Ticker.shared.add(self)
    }

    func show(_ style: ClockStyle) {
        guard style != self.style else { return }
        self.style = style
        known = nil
        draw()
        Ticker.shared.plan()
    }

    func resize(to bounds: CGRect, scale: CGFloat) {
        guard bounds != self.bounds || scale != self.scale else { return }
        self.bounds = bounds
        self.scale = scale
        draw()
    }

    /// Only the digits and only the line, for dragging them; `nil` when there is none.
    var digitsFrame: CGRect { box(time.frame, in: layer).insetBy(dx: edge, dy: edge) }
    var lineFrame: CGRect? { line.isHidden ? nil : box(line.frame, in: front) }
    private var edge: CGFloat = 0
    /// How much higher the whole is with the line above or below the digits.
    private var gap: CGFloat = 0

    /// A clock that is only measured, in a screen of this size.
    static func measured(_ style: ClockStyle, in size: CGSize) -> ClockFace {
        let face = ClockFace()
        face.isPaused = true
        face.show(style)
        face.resize(to: CGRect(origin: .zero, size: size.width > 0 && size.height > 0 ? size : CGSize(width: 1600, height: 900)), scale: 1)
        return face
    }

    var size: CGSize { bounds.size }

    /// Where the middle of the line is when it sticks to the digits.
    func lineSpot(_ place: ClockStyle.DatePlace) -> CGPoint? {
        guard let line = lineFrame, place != .own else { return nil }
        let digits = digitsFrame, height = ceil(digits.height + gap), half = ceil(line.height) / 2
        return CGPoint(x: digits.midX, y: place == .above ? digits.minY + height - half : digits.maxY - height + half)
    }

    /// The line goes to another place; the digits stay where they are.
    func putting(_ place: ClockStyle.DatePlace) -> ClockStyle {
        var new = style
        guard place != style.datePlace, style.isOn, bounds.width > 0, bounds.height > 0 else { return new }
        let digits = digitsFrame, height = ceil(digits.height + gap)
        let middle = place == .own ? digits.midY : place == .above ? digits.minY + height / 2 : digits.maxY - height / 2
        (new.datePlace, new.x, new.y) = (place, digits.midX / bounds.width, middle / bounds.height)
        if place == .own, let line = lineFrame { (new.dateX, new.dateY) = (line.midX / bounds.width, line.midY / bounds.height) }
        return new
    }
    private func box(_ frame: CGRect, in parent: CALayer) -> CGRect { frame.offsetBy(dx: parent.frame.minX, dy: parent.frame.minY) }

    /// `j` follows the 12 or 24 hours of the Mac; the language is the one of the app.
    static func texts(_ now: Date, locale: Locale = .current, language: String = VideoStore.shared.settings.language.code, style: ClockStyle = ClockStyle()) -> (time: String, date: String) {
        let clock = DateFormatter()
        clock.locale = locale
        clock.setLocalizedDateFormatFromTemplate((style.hours == .mac ? "j" : style.hours == .twelve ? "h" : "H") + "mm" + (style.showsSeconds ? "ss" : ""))
        // Only the digits: "AM" next to large digits looks messy.
        clock.dateFormat = clock.dateFormat.filter { !"abB".contains($0) }.trimmingCharacters(in: .whitespaces)
        let day = DateFormatter()
        day.locale = Locale(identifier: language)
        day.setLocalizedDateFormatFromTemplate(style.dateForm.template)
        let text = day.string(from: now)
        return (clock.string(from: now).trimmingCharacters(in: .whitespaces), text.prefix(1).uppercased() + text.dropFirst())
    }

    fileprivate func tick(fresh: Bool = false) {
        guard style.isOn else { return }
        if fresh { known = nil }
        draw(onlyWhenChanged: true)
    }

    /// The weather and the battery, as far as they are wanted and known. Looked up once a minute.
    private func extras(_ now: Date) -> [(symbol: String, text: String)] {
        let minute = Int(now.timeIntervalSinceReferenceDate / 60)
        if let known, known.minute == minute { return known.extras }
        let found = Self.extras(style)
        known = (minute, found)
        return found
    }

    static func extras(_ style: ClockStyle) -> [(symbol: String, text: String)] {
        var found: [(symbol: String, text: String)] = []
        if style.showsWeather, let town = style.town, let weather = Weather.shared.now(in: town) { found.append((weather.symbol, Weather.degrees(weather.celsius))) }
        if style.showsBattery, let level = Battery.level { found.append((Battery.symbol(level), "\(level.percent)%")) }
        return found
    }

    private func draw(onlyWhenChanged: Bool = false) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer.isHidden = !style.isOn
        front.isHidden = !style.isOn
        guard style.isOn, bounds.width > 0, bounds.height > 0 else { return }
        let now = Date(), texts = Self.texts(now, style: style), extras = extras(now)
        let key = ([texts.time, texts.date] + extras.map { $0.symbol + $0.text }).joined(separator: "|")
        guard !onlyWhenChanged || key != shown else { return }
        shown = key
        let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: now)
        let drawing = ClockDrawing(style: style, moment: .init(hour: parts.hour ?? 0, minute: parts.minute ?? 0, second: parts.second ?? 0, time: texts.time, language: VideoStore.shared.settings.language.code))

        // Never larger than the screen, also not in a narrow window.
        var height = bounds.height * style.size
        let wish = drawing.size(height), fits = min(bounds.width * 0.96 / max(wish.width, 1), bounds.height * 0.96 / max(wish.height, 1))
        if fits < 1 { height *= fits }
        let big = drawing.size(height), day = style.showsDate ? texts.date : ""
        // The date follows the size that was chosen, not the length of the text next to it.
        var small = max(bounds.height * min(style.size, 0.34) * 0.2 * style.dateSize, 5)
        var words = drawing.line(day, extras, small)
        if words.size().width > bounds.width * 0.96 {
            small *= bounds.width * 0.96 / words.size().width
            words = drawing.line(day, extras, small)
        }
        let under = words.length > 0 ? words.size() : .zero

        // Stays on the screen, wherever it was put.
        func place(_ x: Double, _ y: Double, _ size: CGSize) -> CGRect {
            func inside(_ part: CGFloat, _ length: CGFloat, _ whole: CGFloat) -> CGFloat {
                length >= whole ? (whole - length) / 2 : min(max(part * whole - length / 2, 0), whole - length)
            }
            return CGRect(origin: CGPoint(x: inside(x, size.width, bounds.width), y: inside(y, size.height, bounds.height)), size: size)
        }
        edge = drawing.edge(height)
        let isLoose = style.datePlace == .own
        gap = under.height == 0 ? 0 : under.height * 0.9 + (style.plate != .none ? edge : style.kind.hasHands ? height * 0.12 : 0)
        let room = isLoose ? 0 : gap
        let size = CGSize(width: ceil(max(big.width, isLoose ? 0 : under.width)) + 4, height: ceil(big.height + room))
        layer.frame = place(style.x, style.y, size)
        let digits = CGRect(x: (size.width - big.width) / 2, y: style.datePlace == .below ? size.height - big.height : 0, width: big.width, height: big.height)
        time.contents = drawing.picture(height, scale: scale)
        time.frame = digits.insetBy(dx: -edge, dy: -edge)
        front.frame = isLoose ? place(style.dateX, style.dateY, CGSize(width: ceil(under.width), height: ceil(under.height))) : layer.frame
        line.isHidden = words.length == 0
        line.frame = CGRect(x: (front.bounds.width - under.width) / 2, y: style.datePlace == .above ? size.height - ceil(under.height) : 0, width: under.width, height: under.height)
        // With seconds this runs often, and the line is nearly always the same.
        let lineKey = "\(day)|\(extras)|\(small)|\(scale)|\(style)"
        if lineKey != shownLine {
            shownLine = lineKey
            line.contents = line.isHidden ? nil : ClockDrawing.picture(under, scale) { _ in words.draw(at: .zero) }
        }
        for (part, size) in [(layer, height), (front, small * 5)] {
            part.opacity = Float(style.opacity)
            part.shadowOpacity = Float(style.shadow)
            part.shadowColor = style.glows ? NSColor(hex: style.colour)?.cgColor : .black
            part.shadowRadius = size * (style.glows ? 0.12 : part === layer ? 0.07 : 0.05)
        }
    }

    /// Tells all clocks when a new minute starts (or a second, when one shows them), also after sleep.
    private final class Ticker {
        static let shared = Ticker()
        private let clocks = NSHashTable<ClockFace>.weakObjects()
        private var timer: Timer?

        private init() {
            for (center, name) in [(NotificationCenter.default, NSNotification.Name.NSSystemClockDidChange), (.default, .NSSystemTimeZoneDidChange),
                                   (.default, NSLocale.currentLocaleDidChangeNotification), (.default, Weather.changed), (NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification)] {
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.tick(fresh: true) }
            }
        }

        func add(_ clock: ClockFace) {
            clocks.add(clock)
            if timer == nil { plan() }
        }

        private func tick(fresh: Bool = false) {
            clocks.allObjects.forEach { $0.tick(fresh: fresh) }
            plan()
        }

        func plan() {
            timer?.invalidate()
            timer = nil
            guard clocks.anyObject != nil else { return }
            let now = Date().timeIntervalSinceReferenceDate, step = clocks.allObjects.contains { $0.countsSeconds } ? 1.0 : 60
            let next = Timer(fire: Date(timeIntervalSinceReferenceDate: (floor(now / step) + 1) * step + 0.02), interval: 0, repeats: false) { [weak self] _ in self?.tick() }
            RunLoop.main.add(next, forMode: .common)
            timer = next
        }
    }
}
