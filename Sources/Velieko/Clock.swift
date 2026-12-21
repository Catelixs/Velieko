import AppKit

/// The clock on the desktop. One for all wallpapers, so it stays where you put it.
struct ClockStyle: Codable, Equatable {
    static let sizes = 0.06...0.34
    static let colours = ["#FFFFFF", "#1B1B1F", "#FFD43B", "#FF9F2E", "#FF5CA8", "#7DB4FF", "#7BE0A6"]

    /// The clock behind things, and 3D for the clock: not good enough yet for
    /// everyone. To work on it: `defaults write io.github.catelixs.velieko clockDepth -bool YES`.
    #if DEBUG
    static let hasDepth = ProcessInfo.processInfo.environment["CLOCKDEPTH"] != "0"
    #else
    static let hasDepth = UserDefaults.standard.bool(forKey: "clockDepth")
    #endif

    var isOn = false
    /// The middle of the clock, as a part of the screen; (0, 0) is the lower left corner.
    var x = 0.5, y = 0.76
    /// Height of the digits, as a part of the height of the screen.
    var size = 0.16
    var letters = UILook.Letters.standard
    var colour = "#FFFFFF"
    var showsDate = true
    /// Behind the landscape, or the person or thing in a photo, when that is clear.
    var isBehind = true
    /// A video and the clock move apart along with the mouse. Photos have their own switch.
    var moves = false

    var goesBehind: Bool { isOn && isBehind && Self.hasDepth }
    var leans: Bool { isOn && moves && Self.hasDepth }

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
        letters = (try? c.decode(UILook.Letters.self, forKey: .letters)) ?? .standard
        if let text = try? c.decode(String.self, forKey: .colour), NSColor(hex: text) != nil { colour = text }
        showsDate = (try? c.decode(Bool.self, forKey: .showsDate)) ?? true
        isBehind = (try? c.decode(Bool.self, forKey: .isBehind)) ?? true
        moves = (try? c.decode(Bool.self, forKey: .moves)) ?? false
    }
}

/// A wallpaper that can show the clock.
protocol ClockWallpaper: NSView {
    var clock: ClockFace { get }
    func show(clock style: ClockStyle)
}

/// Draws the time and the date. The text only changes once a minute.
final class ClockFace {
    let layer = CALayer()
    private let time = CATextLayer(), date = CATextLayer()
    private(set) var style = ClockStyle()
    private var bounds = CGRect.zero
    private var shown = ""

    init() {
        layer.isHidden = true
        layer.shadowOpacity = 0.28
        layer.shadowOffset = .zero
        for text in [time, date] {
            text.alignmentMode = .center
            layer.addSublayer(text)
        }
        Ticker.shared.add(self)
    }

    func show(_ style: ClockStyle) {
        guard style != self.style else { return }
        self.style = style
        draw()
    }

    func resize(to bounds: CGRect, scale: CGFloat) {
        guard bounds != self.bounds || scale != time.contentsScale else { return }
        self.bounds = bounds
        time.contentsScale = scale
        date.contentsScale = scale
        draw()
    }

    /// `jmm` follows the 12 or 24 hours of the Mac; the language is the one of the app.
    static func texts(_ now: Date, locale: Locale = .current, language: String = VideoStore.shared.settings.language.code) -> (time: String, date: String) {
        let clock = DateFormatter()
        clock.locale = locale
        clock.setLocalizedDateFormatFromTemplate("jmm")
        // Only the digits: "AM" next to large digits looks messy.
        clock.dateFormat = clock.dateFormat.filter { !"abB".contains($0) }.trimmingCharacters(in: .whitespaces)
        let day = DateFormatter()
        day.locale = Locale(identifier: language)
        day.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        let text = day.string(from: now)
        return (clock.string(from: now).trimmingCharacters(in: .whitespaces), text.prefix(1).uppercased() + text.dropFirst())
    }

    fileprivate func tick() {
        guard style.isOn else { return }
        let texts = Self.texts(Date())
        if texts.time + texts.date != shown { draw() }
    }

    private func draw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer.isHidden = !style.isOn
        guard style.isOn, bounds.width > 0, bounds.height > 0 else { return }
        let texts = Self.texts(Date())
        shown = texts.time + texts.date
        let colour = NSColor(hex: style.colour) ?? .white
        func text(_ string: String, _ size: CGFloat, _ weight: NSFont.Weight, _ alpha: CGFloat) -> NSAttributedString {
            let plain = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            let font = style.letters == .standard ? plain : NSFont.systemFont(ofSize: size, weight: weight).fontDescriptor
                .withDesign(style.letters.design).flatMap { NSFont(descriptor: $0, size: size) } ?? plain
            return NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: colour.withAlphaComponent(alpha)])
        }
        // Never wider than the screen, also not in a narrow window.
        var height = bounds.height * style.size
        let wide = text(texts.time, height, .semibold, 1).size().width
        if wide > bounds.width * 0.96 { height *= bounds.width * 0.96 / wide }
        let digits = text(texts.time, height, .semibold, 1), day = text(texts.date, max(height * 0.2, 5), .medium, 0.92)
        let big = digits.size(), small = style.showsDate ? day.size() : .zero
        let size = CGSize(width: ceil(max(big.width, small.width)) + 4, height: ceil(big.height + small.height * 0.9))
        // Stays on the screen, wherever it was put.
        func inside(_ part: CGFloat, _ length: CGFloat, _ whole: CGFloat) -> CGFloat {
            length >= whole ? (whole - length) / 2 : min(max(part * whole - length / 2, 0), whole - length)
        }
        layer.frame = CGRect(x: inside(style.x, size.width, bounds.width), y: inside(style.y, size.height, bounds.height), width: size.width, height: size.height)
        time.string = digits
        time.frame = CGRect(x: 0, y: 0, width: size.width, height: ceil(big.height))
        date.isHidden = !style.showsDate
        date.string = day
        date.frame = CGRect(x: 0, y: size.height - ceil(small.height), width: size.width, height: ceil(small.height))
        layer.shadowRadius = height * 0.07
    }

    /// Tells all clocks when a new minute starts, also after sleep.
    private final class Ticker {
        static let shared = Ticker()
        private let clocks = NSHashTable<ClockFace>.weakObjects()
        private var timer: Timer?

        private init() {
            for (center, name) in [(NotificationCenter.default, NSNotification.Name.NSSystemClockDidChange), (.default, .NSSystemTimeZoneDidChange),
                                   (.default, NSLocale.currentLocaleDidChangeNotification), (NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification)] {
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.tick() }
            }
        }

        func add(_ clock: ClockFace) {
            clocks.add(clock)
            if timer == nil { plan() }
        }

        private func tick() {
            clocks.allObjects.forEach { $0.tick() }
            plan()
        }

        private func plan() {
            timer?.invalidate()
            timer = nil
            guard clocks.anyObject != nil else { return }
            let now = Date().timeIntervalSinceReferenceDate
            let next = Timer(fire: Date(timeIntervalSinceReferenceDate: (floor(now / 60) + 1) * 60 + 0.02), interval: 0, repeats: false) { [weak self] _ in self?.tick() }
            RunLoop.main.add(next, forMode: .common)
            timer = next
        }
    }
}
