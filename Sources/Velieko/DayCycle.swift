import AppKit
import QuartzCore

/// The four parts of the day, for the light of Mountain Day.
enum DayPart: String, CaseIterable {
    case morning, afternoon, evening, night

    /// Minutes after midnight.
    private var start: Double {
        switch self {
        case .morning: return 6 * 60
        case .afternoon: return 12 * 60
        case .evening: return 18 * 60
        case .night: return 22 * 60
        }
    }
    private var length: Double { self == .night ? 8 * 60 : self == .evening ? 4 * 60 : 6 * 60 }

    static var now: DayPart { at(minute(of: Date())) }
    static func at(_ minute: Double) -> DayPart { allCases.last { $0.start <= minute } ?? .night }

    static func minute(of date: Date) -> Double {
        let c = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        return Double((c.hour ?? 12) * 60 + (c.minute ?? 0)) + Double(c.second ?? 0) / 60
    }

    /// 0 = the morning starts, 1 = afternoon, 2 = evening, 3 = night, 4 = morning again.
    static func phase(at minute: Double) -> Double {
        let part = at(minute)
        let passed = (minute - part.start + 1440).truncatingRemainder(dividingBy: 1440)
        return Double(allCases.firstIndex(of: part)!) + min(passed / part.length, 0.999)
    }

    /// A moment that shows this part at its best, for pictures that stand still.
    var typicalMinute: Double {
        let share: [DayPart: Double] = [.morning: 0.35, .afternoon: 0.3, .evening: 0.5, .night: 0.4]
        return (start + length * share[self]!).truncatingRemainder(dividingBy: 1440)
    }

    static func nextChange(after date: Date) -> Date {
        allCases.compactMap {
            Calendar.current.nextDate(after: date, matching: DateComponents(hour: Int($0.start) / 60, minute: 0), matchingPolicy: .nextTime)
        }.min() ?? date.addingTimeInterval(3600)
    }
}

/// Colours at a few moments of the day, with smooth steps in between.
struct DayColors {
    typealias Color = (r: Double, g: Double, b: Double, a: Double)
    let keys: [(phase: Double, colors: [Color])]

    func at(_ phase: Double) -> [Color] {
        let after = keys.firstIndex { $0.phase > phase } ?? 0
        let before = (after - 1 + keys.count) % keys.count
        let from = keys[before], to = keys[after]
        let length = (to.phase - from.phase + 4).truncatingRemainder(dividingBy: 4)
        let passed = (phase - from.phase + 4).truncatingRemainder(dividingBy: 4)
        let t = length > 0 ? passed / length : 0
        return zip(from.colors, to.colors).map { Self.mix($0, $1, t * t * (3 - 2 * t)) }
    }

    static func mix(_ x: Color, _ y: Color, _ t: Double) -> Color {
        (x.r + (y.r - x.r) * t, x.g + (y.g - x.g) * t, x.b + (y.b - x.b) * t, x.a + (y.a - x.a) * t)
    }

    static func cg(_ c: Color, alpha: Double = 1) -> CGColor { CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a * alpha) }
}

/// What the drawn landscape shows. All of them live through the day.
enum LandscapeStyle {
    /// Ranges of mountains with trees, clouds and mist.
    case mountains
    /// Smooth sand hills under a wide sky.
    case dunes
    /// A calm sea that moves gently, with the sun or moon on the water.
    case sea
    /// Flowing bands of colour, no sun or moon.
    case waves
}

/// A landscape that lives through the day: sunrise, drifting clouds, sunset, and
/// a night with a moon and twinkling stars. Completely drawn, so always sharp.
final class LandscapeLayer: ParticleLayer {
    /// Set before the first `resize`.
    var scene = LandscapeStyle.mountains

    private var palette: DayColors {
        switch scene {
        case .mountains: return Self.mountainColors
        case .dunes: return Self.duneColors
        case .sea: return Self.seaColors
        case .waves: return Self.waveColors
        }
    }

    /// Far and near sand, per moment of `mountainColors`, packed as far.r, far.g, far.b then near.
    private static let duneColors = DayColors(keys: zip(mountainColors.keys, [
        ((0.86, 0.58, 0.50), (0.55, 0.30, 0.27)), ((0.95, 0.78, 0.60), (0.72, 0.45, 0.30)), ((0.96, 0.84, 0.66), (0.80, 0.55, 0.34)),
        ((0.95, 0.82, 0.63), (0.78, 0.52, 0.31)), ((0.98, 0.72, 0.50), (0.70, 0.40, 0.25)), ((0.86, 0.46, 0.36), (0.46, 0.21, 0.19)),
        ((0.36, 0.26, 0.39), (0.15, 0.10, 0.18)), ((0.16, 0.18, 0.31), (0.05, 0.06, 0.12)), ((0.16, 0.18, 0.31), (0.05, 0.06, 0.12))
    ]).map { key, sand in (key.phase, Array(key.colors[0...2]) + [(sand.0.0, sand.0.1, sand.0.2, 1), (sand.1.0, sand.1.1, sand.1.2, 1)]) })

    /// Water at the horizon and nearby.
    private static let seaColors = DayColors(keys: zip(mountainColors.keys, [
        ((0.72, 0.52, 0.56), (0.14, 0.14, 0.30)), ((0.56, 0.66, 0.80), (0.10, 0.25, 0.42)), ((0.46, 0.68, 0.88), (0.05, 0.28, 0.50)),
        ((0.50, 0.68, 0.85), (0.06, 0.27, 0.48)), ((0.78, 0.62, 0.60), (0.12, 0.22, 0.40)), ((0.82, 0.46, 0.40), (0.12, 0.10, 0.25)),
        ((0.26, 0.22, 0.40), (0.04, 0.04, 0.12)), ((0.12, 0.16, 0.30), (0.02, 0.03, 0.08)), ((0.12, 0.16, 0.30), (0.02, 0.03, 0.08))
    ]).map { key, water in (key.phase, Array(key.colors[0...2]) + [(water.0.0, water.0.1, water.0.2, 1), (water.1.0, water.1.1, water.1.2, 1)]) })

    /// Soft pastels by day, warm in the evening, deep violet at night.
    private static let waveColors = DayColors(keys: [
        (0.00, [(0.98, 0.80, 0.70, 1), (0.96, 0.70, 0.72, 1), (0.80, 0.62, 0.85, 1), (0.96, 0.56, 0.60, 1), (0.45, 0.30, 0.66, 1)]),
        (0.80, [(0.76, 0.90, 0.95, 1), (0.60, 0.82, 0.92, 1), (0.56, 0.70, 0.95, 1), (0.30, 0.76, 0.80, 1), (0.12, 0.35, 0.60, 1)]),
        (1.75, [(0.80, 0.90, 0.96, 1), (0.66, 0.80, 0.94, 1), (0.62, 0.68, 0.94, 1), (0.36, 0.72, 0.84, 1), (0.16, 0.32, 0.62, 1)]),
        (2.40, [(0.98, 0.64, 0.46, 1), (0.92, 0.42, 0.55, 1), (0.55, 0.25, 0.60, 1), (0.98, 0.46, 0.40, 1), (0.35, 0.12, 0.45, 1)]),
        (3.10, [(0.07, 0.07, 0.22, 1), (0.18, 0.11, 0.38, 1), (0.33, 0.14, 0.48, 1), (0.52, 0.24, 0.68, 1), (0.09, 0.05, 0.24, 1)]),
        (3.75, [(0.07, 0.07, 0.22, 1), (0.18, 0.11, 0.38, 1), (0.33, 0.14, 0.48, 1), (0.52, 0.24, 0.68, 1), (0.09, 0.05, 0.24, 1)])
    ])

    // Sky top, middle and horizon, then the farthest and nearest mountains.
    private static let mountainColors = DayColors(keys: [
        (0.00, [(0.09, 0.12, 0.30, 1), (0.40, 0.29, 0.48, 1), (0.96, 0.58, 0.44, 1), (0.50, 0.36, 0.49, 1), (0.05, 0.06, 0.13, 1)]),
        (0.30, [(0.27, 0.47, 0.75, 1), (0.63, 0.72, 0.86, 1), (1.00, 0.85, 0.67, 1), (0.64, 0.64, 0.74, 1), (0.06, 0.13, 0.16, 1)]),
        (0.80, [(0.13, 0.42, 0.78, 1), (0.42, 0.69, 0.92, 1), (0.84, 0.93, 0.98, 1), (0.56, 0.71, 0.84, 1), (0.05, 0.16, 0.15, 1)]),
        (1.75, [(0.15, 0.42, 0.76, 1), (0.48, 0.70, 0.90, 1), (0.92, 0.92, 0.90, 1), (0.60, 0.70, 0.80, 1), (0.06, 0.15, 0.15, 1)]),
        (2.15, [(0.23, 0.36, 0.64, 1), (0.74, 0.62, 0.65, 1), (1.00, 0.77, 0.46, 1), (0.71, 0.55, 0.58, 1), (0.08, 0.10, 0.14, 1)]),
        (2.50, [(0.14, 0.12, 0.35, 1), (0.60, 0.27, 0.43, 1), (1.00, 0.49, 0.27, 1), (0.57, 0.29, 0.41, 1), (0.06, 0.04, 0.11, 1)]),
        (2.90, [(0.04, 0.05, 0.17, 1), (0.13, 0.13, 0.33, 1), (0.36, 0.23, 0.43, 1), (0.20, 0.17, 0.35, 1), (0.03, 0.03, 0.08, 1)]),
        (3.20, [(0.01, 0.02, 0.08, 1), (0.04, 0.07, 0.19, 1), (0.13, 0.19, 0.36, 1), (0.11, 0.16, 0.30, 1), (0.01, 0.02, 0.05, 1)]),
        (3.75, [(0.01, 0.02, 0.08, 1), (0.04, 0.07, 0.19, 1), (0.13, 0.19, 0.36, 1), (0.11, 0.16, 0.30, 1), (0.01, 0.02, 0.05, 1)])
    ])

    private let sky = CAGradientLayer()
    private let stars = StarfieldLayer()
    private let sunGlow = CAGradientLayer()
    private let sun = CALayer()
    private let moon = CALayer()
    private var clouds: [(layer: CALayer, puffs: [CAGradientLayer], from: CGFloat, to: CGFloat, start: Double, duration: Double)] = []
    private var ranges: [CAShapeLayer] = []
    private var haze: [CAGradientLayer] = []
    private var mist: [CAGradientLayer] = []
    /// Water and colour bands that sway: the layer and how far.
    private var swaying: [CALayer] = []
    /// The sun or moon on the water.
    private let reflection = CAGradientLayer()
    private var horizon: CGFloat = 0
    private var shown = -1.0

    override func build(size: CGSize) {
        var rng = ParticleRNG(state: 0x48494C4C53) // "HILLS"
        let w = size.width, h = size.height, unit = max(w, h) / 1500
        let all = CGRect(origin: .zero, size: size)
        clouds = []; ranges = []; haze = []; mist = []; swaying = []; shown = -1
        let hasSky = scene != .waves

        sky.actions = Self.noActions
        sky.frame = all
        sky.startPoint = CGPoint(x: 0.5, y: 1)
        sky.endPoint = CGPoint(x: 0.5, y: 0)
        sky.locations = [0, 0.38, 0.68]
        addSublayer(sky)

        if scene == .waves { sky.locations = [0, 0.45, 1] }
        stars.isOverlay = true
        stars.actions = Self.noActions
        stars.resize(to: all)
        addSublayer(stars)

        for (disc, side) in [(sun, 66 * unit), (moon, 50 * unit)] {
            disc.actions = Self.noActions
            disc.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            disc.cornerRadius = side / 2
        }
        sunGlow.actions = Self.noActions
        sunGlow.type = .radial
        sunGlow.startPoint = CGPoint(x: 0.5, y: 0.5)
        sunGlow.endPoint = CGPoint(x: 1, y: 1)
        sunGlow.locations = [0, 0.12, 0.45, 1]
        sunGlow.bounds = CGRect(x: 0, y: 0, width: 900 * unit, height: 900 * unit)
        moon.contents = Sprites.moon
        if hasSky { [sunGlow, sun, moon].forEach(addSublayer) }

        let cloudCount = [LandscapeStyle.mountains: 7, .dunes: 3, .sea: 5, .waves: 0][scene]!
        for index in 0..<cloudCount {
            let width = rng.range(260, 560) * unit
            let cloud = CALayer()
            cloud.actions = Self.noActions
            cloud.bounds = CGRect(x: 0, y: 0, width: width, height: width * 0.3)
            let height = h * (0.60 + 0.34 * (CGFloat(index) + rng.next() * 0.8) / 7)
            cloud.position = CGPoint(x: rng.next() * w, y: height)
            cloud.opacity = Float(rng.range(0.55, 0.95))
            let puffs = (0..<6).map { number -> CAGradientLayer in
                // Wide at the bottom, higher in the middle.
                let place = (CGFloat(number) + 0.5) / 6, middle = 1 - abs(place - 0.5) * 2
                let side = width * (0.30 + middle * 0.18)
                let puff = Self.glow(CGRect(x: place * width - side * 0.75, y: width * (0.02 + middle * 0.05 * rng.next()), width: side * 1.5, height: side * (0.34 + middle * 0.22)))
                cloud.addSublayer(puff)
                return puff
            }
            addSublayer(cloud)
            let duration = Double(rng.range(260, 420))
            let from = -width, to = w + width
            clouds.append((cloud, puffs, from, to, Double((cloud.position.x - from) / (to - from)) * duration, duration))
        }

        switch scene {
        case .mountains: buildMountains(&rng, size: size, unit: unit)
        case .dunes: buildDunes(&rng, size: size)
        case .sea: buildSea(&rng, size: size)
        case .waves: buildWaves(&rng, size: size)
        }
    }

    /// A line from 0 to 1 of smooth waves; `cycles` whole waves fit in the width.
    private static func smooth(_ rng: inout ParticleRNG, points: Int, cycles: [CGFloat], sizes: [CGFloat]) -> [CGFloat] {
        let shifts = cycles.map { _ in rng.next() * .pi * 2 }
        let line = (0..<points).map { index -> CGFloat in
            let x = CGFloat(index) / CGFloat(points - 1)
            return zip(zip(cycles, sizes), shifts).reduce(0) { $0 + $1.0.1 * sin(x * $1.0.0 * .pi * 2 + $1.1) }
        }
        let low = line.min()!, high = line.max()!
        return line.map { ($0 - low) / max(high - low, 0.0001) }
    }

    /// A filled shape from the bottom up to a line, `wide` times the width.
    private func band(_ line: [CGFloat], base: CGFloat, height: CGFloat, size: CGSize, wide: CGFloat = 1) -> CAShapeLayer {
        let shape = CAShapeLayer()
        shape.actions = Self.noActions
        let width = size.width * wide, top = (base + height) * size.height
        shape.frame = CGRect(x: -(width - size.width) / 2, y: 0, width: width, height: top + 2)
        let path = CGMutablePath()
        path.move(to: .zero)
        for (index, value) in line.enumerated() {
            path.addLine(to: CGPoint(x: CGFloat(index) / CGFloat(line.count - 1) * width, y: (base + value * height) * size.height))
        }
        path.addLine(to: CGPoint(x: width, y: 0))
        path.closeSubpath()
        shape.path = path
        addSublayer(shape)
        ranges.append(shape)
        return shape
    }

    private func addHaze(below top: CGFloat, size: CGSize) {
        let strip = CAGradientLayer()
        strip.actions = Self.noActions
        strip.frame = CGRect(x: 0, y: 0, width: size.width, height: top * size.height)
        strip.startPoint = CGPoint(x: 0.5, y: 1)
        strip.endPoint = CGPoint(x: 0.5, y: 0)
        addSublayer(strip)
        haze.append(strip)
    }

    private func buildDunes(_ rng: inout ParticleRNG, size: CGSize) {
        horizon = 0.34
        let levels: [(base: CGFloat, height: CGFloat)] = [(0.30, 0.07), (0.22, 0.10), (0.12, 0.12), (0.0, 0.14)]
        for (index, level) in levels.enumerated() {
            let line = Self.smooth(&rng, points: 160, cycles: [rng.range(0.6, 1.1), rng.range(1.6, 2.4), rng.range(3.5, 4.5)], sizes: [1, 0.42, 0.12])
            band(line, base: level.base, height: level.height, size: size)
            if index < levels.count - 1 { addHaze(below: level.base + level.height * 0.4, size: size) }
        }
    }

    private func buildSea(_ rng: inout ParticleRNG, size: CGSize) {
        horizon = 0.38
        reflection.actions = Self.noActions
        reflection.startPoint = CGPoint(x: 0.5, y: 1)
        reflection.endPoint = CGPoint(x: 0.5, y: 0)
        // Soft at the sides, so it looks like light on water instead of a beam.
        let sides = CAGradientLayer()
        sides.actions = Self.noActions
        sides.startPoint = CGPoint(x: 0, y: 0.5)
        sides.endPoint = CGPoint(x: 1, y: 0.5)
        sides.colors = [0, 0.55, 1, 0.55, 0].map { CGColor(gray: 0, alpha: $0) }
        sides.locations = [0, 0.3, 0.5, 0.7, 1]
        reflection.mask = sides
        // Nearer bands are lower and have bigger waves.
        let count = 6
        for index in 0..<count {
            let t = CGFloat(index) / CGFloat(count - 1)
            let top = horizon * (1 - pow(t, 1.3) * 0.82)
            let height = 0.004 + 0.022 * t
            let line = Self.smooth(&rng, points: 200, cycles: [CGFloat(Int(rng.range(5, 8))), CGFloat(Int(rng.range(11, 17)))], sizes: [1, 0.5])
            let shape = band(line, base: top - height, height: height, size: size, wide: 1.14)
            if index > 0 { swaying.append(shape) }
        }
        addSublayer(reflection)
    }

    private func buildWaves(_ rng: inout ParticleRNG, size: CGSize) {
        horizon = 0.62
        let count = 5
        for index in 0..<count {
            let t = CGFloat(index) / CGFloat(count - 1)
            let line = Self.smooth(&rng, points: 200, cycles: [rng.range(0.7, 1.3), rng.range(1.8, 2.6)], sizes: [1, 0.35])
            let shape = band(line, base: 0.50 - 0.40 * t, height: 0.16 - 0.03 * t, size: size, wide: 1.16)
            shape.opacity = 0.92
            swaying.append(shape)
        }
    }

    private func buildMountains(_ rng: inout ParticleRNG, size: CGSize, unit: CGFloat) {
        let w = size.width, h = size.height, all = CGRect(origin: .zero, size: size)
        // From far away to nearby: lower, darker and rounder.
        let levels: [(base: CGFloat, height: CGFloat, rough: CGFloat, trees: Int)] = [
            (0.36, 0.22, 0.52, 0), (0.29, 0.17, 0.50, 0), (0.21, 0.12, 0.46, 0), (0.13, 0.08, 0.40, 130), (0.03, 0.10, 0.34, 74)
        ]
        for (index, level) in levels.enumerated() {
            let shape = CAShapeLayer()
            shape.actions = Self.noActions
            shape.frame = all
            let line = Self.ridge(&rng, rough: level.rough).map { CGFloat($0) }
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: 0))
            let points = line.enumerated().map { CGPoint(x: CGFloat($0) / CGFloat(line.count - 1) * w, y: (level.base + $1 * level.height) * h) }
            points.forEach { path.addLine(to: $0) }
            path.addLine(to: CGPoint(x: w, y: 0))
            path.closeSubpath()
            for _ in 0..<level.trees {
                let spot = rng.next() * CGFloat(points.count - 1), left = points[Int(spot)], right = points[min(Int(spot) + 1, points.count - 1)]
                let t = spot - floor(spot)
                let tall = (index == 4 ? rng.range(46, 105) : rng.range(14, 30)) * unit
                Self.addTree(to: path, at: CGPoint(x: left.x + (right.x - left.x) * t, y: left.y + (right.y - left.y) * t - 4 * unit), tall)
            }
            shape.path = path
            addSublayer(shape)
            ranges.append(shape)
            guard index < 4 else { continue }
            // Haze hangs at the foot of every range.
            let strip = CAGradientLayer()
            strip.actions = Self.noActions
            strip.frame = CGRect(x: 0, y: 0, width: w, height: (level.base + level.height * 0.45) * h)
            strip.startPoint = CGPoint(x: 0.5, y: 1)
            strip.endPoint = CGPoint(x: 0.5, y: 0)
            addSublayer(strip)
            haze.append(strip)
            if index >= 2 {
                let bank = Self.glow(CGRect(x: w * (index == 2 ? 0.05 : 0.35), y: h * (level.base - 0.06), width: w * 0.75, height: h * 0.15))
                addSublayer(bank)
                mist.append(bank)
            }
        }
    }

    private static func glow(_ frame: CGRect) -> CAGradientLayer {
        let layer = CAGradientLayer()
        layer.actions = noActions
        layer.type = .radial
        layer.startPoint = CGPoint(x: 0.5, y: 0.5)
        layer.endPoint = CGPoint(x: 1, y: 1)
        layer.locations = [0, 0.4, 1]
        layer.frame = frame
        return layer
    }

    /// Mountain line from 0 to 1: halve the line again and again, shifting the
    /// middle a little less each time.
    private static func ridge(_ rng: inout ParticleRNG, rough: CGFloat) -> [CGFloat] {
        var line: [CGFloat] = [rng.next(), rng.next(), rng.next(), rng.next(), rng.next()]
        var shift: CGFloat = 0.42
        for _ in 0..<6 {
            var finer: [CGFloat] = []
            for (a, b) in zip(line, line.dropFirst()) { finer += [a, (a + b) / 2 + rng.range(-shift, shift)] }
            line = finer + [line.last!]
            shift *= rough
        }
        let low = line.min()!, high = line.max()!
        return line.map { ($0 - low) / max(high - low, 0.01) }
    }

    private static func addTree(to path: CGMutablePath, at foot: CGPoint, _ tall: CGFloat) {
        let wide = tall * 0.36
        for step in 0..<4 {
            let t = CGFloat(step) / 4, bottom = foot.y + tall * (0.10 + t * 0.74), half = wide * (1 - t * 0.8) / 2
            // Same direction as the hill, or the overlap would become a hole.
            path.move(to: CGPoint(x: foot.x + half, y: bottom))
            path.addLine(to: CGPoint(x: foot.x - half, y: bottom))
            path.addLine(to: CGPoint(x: foot.x, y: min(bottom + tall * 0.36, foot.y + tall)))
            path.closeSubpath()
        }
        path.addRect(CGRect(x: -tall * 0.02, y: 0, width: tall * 0.04, height: tall * 0.25), transform: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: foot.x, ty: foot.y - tall * 0.1))
    }

    /// Puts sun, moon and all colours where they belong at this moment.
    func show(phase: Double) {
        guard !ranges.isEmpty, abs(phase - shown) > 0.001 else { return }
        shown = phase
        let w = bounds.width, h = bounds.height
        let c = palette.at(phase)
        let night = phase >= 3.15 && phase < 3.8 ? 1 : phase >= 2.6 && phase < 3.15 ? (phase - 2.6) / 0.55 : phase >= 3.8 ? 1 - (phase - 3.8) / 0.2 * 0.75 : phase < 0.1 ? 0.25 - phase * 2.5 : 0
        sky.colors = c[0...2].map { DayColors.cg($0) }
        stars.opacity = Float(scene == .waves ? night * 0.8 : night)
        for (index, range) in ranges.enumerated() {
            range.fillColor = DayColors.cg(DayColors.mix(c[3], c[4], pow(Double(index) / Double(max(ranges.count - 1, 1)), 0.85)))
        }
        guard scene != .waves else { return }

        func place(_ t: Double) -> CGPoint { CGPoint(x: w * (0.10 + 0.78 * t), y: h * (0.40 + 0.46 * sin(.pi * t))) }
        let day = phase / 2.62
        let high = day <= 1 ? sin(.pi * day) : 0
        let warm = DayColors.mix((1.00, 0.62, 0.32, 1), (1.00, 0.97, 0.86, 1), min(high * 2, 1))
        sun.isHidden = day > 1
        sunGlow.isHidden = day > 1
        if day <= 1 {
            sun.position = place(day)
            sunGlow.position = sun.position
            sun.backgroundColor = DayColors.cg(DayColors.mix(warm, (1, 1, 1, 1), 0.45))
            sunGlow.colors = [0.75, 0.34, 0.10, 0].map { DayColors.cg(warm, alpha: $0) }
        }
        let path = (phase - 2.85) / 1.1
        moon.isHidden = path < 0 || path > 1
        if !moon.isHidden {
            moon.position = place(path)
            moon.opacity = Float(min(1, min(path, 1 - path) * 8))
        }

        let cloud = DayColors.mix(c[2], (1, 1, 1, 1), (1 - night) * (0.25 + 0.5 * high))
        for item in clouds { item.puffs.forEach { $0.colors = [0.50, 0.26, 0].map { DayColors.cg(cloud, alpha: $0 * (1 - night * 0.78)) } } }
        let air = DayColors.mix(c[3], c[2], 0.55)
        for strip in haze { strip.colors = [DayColors.cg(air, alpha: 0), DayColors.cg(air, alpha: 0.62)] }
        for bank in mist { bank.colors = [0.42, 0.20, 0].map { DayColors.cg(air, alpha: $0) } }

        // The sun, or else the moon, shines a path over the water.
        guard scene == .sea else { return }
        let light: CGPoint? = !sun.isHidden ? sun.position : !moon.isHidden ? moon.position : nil
        reflection.isHidden = light == nil
        if let light {
            let width = w * (sun.isHidden ? 0.07 : 0.13)
            reflection.frame = CGRect(x: light.x - width / 2, y: h * 0.04, width: width, height: h * (horizon - 0.04))
            reflection.mask?.frame = reflection.bounds
            let shine = sun.isHidden ? (0.9, 0.92, 1.0, 1.0) : DayColors.mix(warm, (1, 1, 1, 1), 0.3)
            let strength = sun.isHidden ? 0.28 * Double(moon.opacity) : 0.35 + 0.25 * (1 - high)
            reflection.colors = [strength, strength * 0.55, 0].map { DayColors.cg(shine, alpha: $0) }
        }
    }

    override func addAnimations() {
        stars.start()
        for cloud in clouds {
            let drift = CABasicAnimation(keyPath: "position.x")
            drift.fromValue = cloud.from
            drift.toValue = cloud.to
            drift.duration = cloud.duration
            drift.repeatCount = .infinity
            drift.timeOffset = cloud.start
            cloud.layer.addCalm(drift, forKey: "drift")
        }
        for (index, band) in swaying.enumerated() {
            let sway = CABasicAnimation(keyPath: "transform.translation.x")
            let far = bounds.width * (scene == .waves ? 0.05 : 0.04) * (0.5 + CGFloat(index) / CGFloat(max(swaying.count, 1)))
            sway.fromValue = -far
            sway.toValue = far
            sway.duration = (scene == .waves ? 26 : 9) + Double(index) * (scene == .waves ? 7 : 2.5)
            sway.autoreverses = true
            sway.repeatCount = .infinity
            sway.timeOffset = sway.duration * Double(index) * 0.37
            sway.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            band.addCalm(sway, forKey: "sway")
        }
        for (index, bank) in mist.enumerated() {
            let sway = CABasicAnimation(keyPath: "transform.translation.x")
            sway.fromValue = -bounds.width * 0.12
            sway.toValue = bounds.width * 0.12
            sway.duration = 38 + Double(index) * 13
            sway.autoreverses = true
            sway.repeatCount = .infinity
            sway.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            bank.addCalm(sway, forKey: "sway")
        }
    }

    override func stop() {
        stars.stop()
        super.stop()
    }
}
