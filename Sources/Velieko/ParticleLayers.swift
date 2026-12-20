import AppKit
import QuartzCore

extension CALayer {
    /// Adds an animation that runs at the chosen frame rate. Wallpapers move
    /// slowly; on a 120 Hz display this saves most of the drawing work.
    func addCalm(_ animation: CAAnimation, forKey key: String) {
        if #available(macOS 12.0, *) {
            let rate = PauseController.shared.quality.effectRate
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: min(15, rate), maximum: rate, preferred: rate)
        }
        add(animation, forKey: key)
    }
}

/// Deterministic pseudo-random generator so layouts look the same on every
/// display and in snapshots.
struct ParticleRNG {
    var state: UInt64
    mutating func next() -> CGFloat {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat((state >> 33) & 0xFFFF) / CGFloat(0xFFFF)
    }
    mutating func range(_ lo: CGFloat, _ hi: CGFloat) -> CGFloat { lo + next() * (hi - lo) }
}

/// Small pre-rendered images shared by all particles. Moving or fading a sprite
/// is done entirely by the window server, so it costs the app almost no CPU.
enum Sprites {
    static let flake = radial([(0, 1), (0.45, 0.95), (1, 0)])
    static let star = radial([(0, 1), (0.14, 1), (0.30, 0.28), (1, 0)])
    static let sparkle = makeSparkle()
    static let moon = makeMoon()
    static let drop = makeDrop()

    /// Pale disc with a few darker spots.
    private static func makeMoon() -> CGImage? {
        guard let ctx = context(160, 160) else { return nil }
        ctx.addEllipse(in: CGRect(x: 1, y: 1, width: 158, height: 158))
        ctx.clip()
        ctx.setFillColor(CGColor(red: 0.95, green: 0.95, blue: 0.90, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 160))
        ctx.setFillColor(CGColor(red: 0.80, green: 0.81, blue: 0.80, alpha: 0.6))
        for (x, y, r) in [(52.0, 104.0, 26.0), (94, 116, 17), (106, 74, 22), (62, 54, 15), (118, 40, 10), (34, 74, 11)] {
            ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
        return ctx.makeImage()
    }

    /// Thin streak that fades at the top.
    private static func makeDrop() -> CGImage? {
        guard let ctx = context(6, 96) else { return nil }
        ctx.addPath(CGPath(roundedRect: CGRect(x: 1.5, y: 0, width: 3, height: 96), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
        ctx.clip()
        let colors = [CGColor(red: 0.86, green: 0.93, blue: 1, alpha: 0.9), CGColor(red: 0.86, green: 0.93, blue: 1, alpha: 0)] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else { return nil }
        ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 96), options: [])
        return ctx.makeImage()
    }

    private static func context(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func drawGlow(_ ctx: CGContext, _ stops: [(CGFloat, CGFloat)], size: CGFloat) {
        let colors = stops.map { CGColor(red: 1, green: 1, blue: 1, alpha: $0.1) } as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                        locations: stops.map { $0.0 }) else { return }
        let center = CGPoint(x: size / 2, y: size / 2)
        ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                               endCenter: center, endRadius: size / 2, options: [])
    }

    private static func radial(_ stops: [(CGFloat, CGFloat)]) -> CGImage? {
        guard let ctx = context(48, 48) else { return nil }
        drawGlow(ctx, stops, size: 48)
        return ctx.makeImage()
    }

    /// Four-pointed star with a soft glow.
    private static func makeSparkle() -> CGImage? {
        let size: CGFloat = 96
        guard let ctx = context(96, 96) else { return nil }
        drawGlow(ctx, [(0, 0.55), (0.25, 0.16), (0.7, 0)], size: size)
        let c = size / 2
        let path = CGMutablePath()
        for i in 0..<8 {
            let angle = CGFloat(i) * .pi / 4
            let r = i % 2 == 0 ? size * 0.48 : size * 0.055
            let point = CGPoint(x: c + cos(angle) * r, y: c + sin(angle) * r)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.addPath(path)
        ctx.fillPath()
        return ctx.makeImage()
    }
}

/// Base for particle layers: builds once per size, animates on demand.
class ParticleLayer: CALayer {
    private var builtSize: CGSize = .zero
    private(set) var isAnimating = false
    /// How much there is of it; 1 is normal. Set before the first `resize`.
    var amount: CGFloat = 1

    override init() {
        super.init()
        masksToBounds = true
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func action(forKey event: String) -> CAAction? { nil }

    func resize(to rect: CGRect) {
        frame = rect
        guard rect.width > 0, rect.height > 0, rect.size != builtSize else { return }
        builtSize = rect.size
        sublayers?.forEach { $0.removeFromSuperlayer() }
        build(size: rect.size)
        if isAnimating { addAnimations() }
    }

    func start() {
        guard !isAnimating else { return }
        isAnimating = true
        addAnimations()
    }

    func stop() {
        guard isAnimating else { return }
        isAnimating = false
        sublayers?.forEach { $0.removeAllAnimations() }
    }

    func build(size: CGSize) {}
    func addAnimations() {}

    /// Disables implicit animations on a particle.
    static let noActions: [String: CAAction] = [
        "position": NSNull(), "bounds": NSNull(), "opacity": NSNull(),
        "contents": NSNull(), "transform": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull()
    ]

    func addSprite(_ image: CGImage?, side: CGFloat, at point: CGPoint, opacity: CGFloat) -> CALayer {
        let sprite = CALayer()
        sprite.actions = Self.noActions
        sprite.contents = image
        sprite.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        sprite.position = point
        sprite.opacity = Float(opacity)
        addSublayer(sprite)
        return sprite
    }
}

/// Snow falling from top to bottom in a seamless loop. Every flake already has
/// a place on screen at the start, so still frames show snow as well.
final class FallingSnowLayer: ParticleLayer {
    private struct Flake {
        let layer: CALayer
        let phase: Double
        let duration: Double
        let sway: CGFloat
        let swayDuration: Double
    }
    private var flakes: [Flake] = []
    private let margin: CGFloat = 30

    override func build(size: CGSize) {
        var rng = ParticleRNG(state: 0x534E4F57) // "SNOW"
        let unit = max(0.4, min(2.2, max(size.width, size.height) / 1500))
        let count = Int(CGFloat(max(10, min(170, Int(size.width * size.height / (unit * unit * 7900))))) * amount)
        flakes = (0..<count).map { _ in
            // Depth: nearby flakes are larger, brighter and fall faster.
            let depth = pow(rng.next(), 2.2)
            let phase = rng.next()
            let start = CGPoint(x: rng.next() * size.width,
                                y: size.height + margin - phase * (size.height + margin * 2))
            let sprite = addSprite(Sprites.flake, side: (5 + depth * 17) * unit, at: start,
                                   opacity: 0.62 + depth * 0.36)
            return Flake(layer: sprite, phase: Double(phase),
                         duration: Double(24 - depth * 14 + rng.range(-2, 2)),
                         sway: (8 + rng.next() * 26) * unit,
                         swayDuration: Double(rng.range(3, 6.5)))
        }
    }

    override func addAnimations() {
        for flake in flakes {
            let fall = CABasicAnimation(keyPath: "position.y")
            fall.fromValue = bounds.height + margin
            fall.toValue = -margin
            fall.duration = flake.duration
            fall.repeatCount = .infinity
            fall.timeOffset = flake.phase * flake.duration
            flake.layer.addCalm(fall, forKey: "fall")

            let sway = CABasicAnimation(keyPath: "transform.translation.x")
            sway.fromValue = -flake.sway
            sway.toValue = flake.sway
            sway.duration = flake.swayDuration
            sway.autoreverses = true
            sway.repeatCount = .infinity
            sway.timeOffset = flake.phase * flake.swayDuration * 2
            sway.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            flake.layer.addCalm(sway, forKey: "sway")
        }
    }
}

/// Rain falling a little slanted, nearby drops longer and faster.
final class RainLayer: ParticleLayer {
    private var drops: [(layer: CALayer, phase: Double, duration: Double, length: CGFloat)] = []
    private static let slant: CGFloat = 0.09

    override func build(size: CGSize) {
        var rng = ParticleRNG(state: 0x5241494E) // "RAIN"
        let unit = max(0.4, min(2.2, max(size.width, size.height) / 1500))
        let count = Int(max(20, min(190, size.width * size.height / (unit * unit * 7000))) * amount)
        drops = (0..<count).map { _ in
            let depth = pow(rng.next(), 1.8), phase = rng.next(), length = (46 + depth * 100) * unit
            let y = size.height + length - phase * (size.height + length * 2)
            let drop = addSprite(Sprites.drop, side: length, at: CGPoint(x: rng.range(-0.05, 1.12) * size.width + (y - size.height) * Self.slant, y: y), opacity: 0.40 + depth * 0.50)
            drop.bounds.size.width = (3.4 + depth * 3.6) * unit
            drop.setAffineTransform(CGAffineTransform(rotationAngle: -atan(Self.slant)))
            return (drop, Double(phase), Double(1.25 - depth * 0.6 + rng.range(-0.08, 0.08)), length)
        }
    }

    override func addAnimations() {
        for drop in drops {
            let top = bounds.height + drop.length, bottom = -drop.length
            let x = drop.layer.position.x - (drop.layer.position.y - bounds.height) * Self.slant
            let fall = CABasicAnimation(keyPath: "position")
            fall.fromValue = NSValue(point: CGPoint(x: x + (top - bounds.height) * Self.slant, y: top))
            fall.toValue = NSValue(point: CGPoint(x: x + (bottom - bounds.height) * Self.slant, y: bottom))
            fall.duration = drop.duration
            fall.repeatCount = .infinity
            fall.timeOffset = drop.phase * drop.duration
            drop.layer.addCalm(fall, forKey: "fall")
        }
    }
}

/// Banks of mist sliding past each other.
final class MistLayer: ParticleLayer {
    private var banks: [(layer: CALayer, travel: CGFloat, duration: Double)] = []

    override func build(size: CGSize) {
        var rng = ParticleRNG(state: 0x4D495354) // "MIST"
        banks = (0..<7).map { index in
            let wide = size.width * rng.range(0.8, 1.3), tall = size.height * rng.range(0.28, 0.48)
            let bank = CAGradientLayer()
            bank.actions = Self.noActions
            bank.type = .radial
            bank.startPoint = CGPoint(x: 0.5, y: 0.5)
            bank.endPoint = CGPoint(x: 1, y: 1)
            let alpha = min(0.9, rng.range(0.20, 0.32) * amount)
            bank.colors = [1.0, 0.5, 0.14, 0].map { CGColor(red: 0.93, green: 0.95, blue: 0.98, alpha: alpha * $0) }
            bank.locations = [0, 0.35, 0.7, 1]
            bank.bounds = CGRect(x: 0, y: 0, width: wide, height: tall)
            bank.position = CGPoint(x: size.width * rng.next(), y: size.height * (0.04 + 0.075 * CGFloat(index)))
            addSublayer(bank)
            return (bank, size.width * rng.range(0.12, 0.26) * (index % 2 == 0 ? 1 : -1), Double(rng.range(22, 44)))
        }
    }

    override func addAnimations() {
        for (index, bank) in banks.enumerated() {
            for (key, from, to, time) in [("transform.translation.x", -bank.travel, bank.travel, bank.duration), ("opacity", 0.55, 1, bank.duration * 0.6)] {
                let animation = CABasicAnimation(keyPath: key)
                animation.fromValue = from
                animation.toValue = to
                animation.duration = time
                animation.autoreverses = true
                animation.repeatCount = .infinity
                animation.timeOffset = Double(index) * 5
                animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                bank.layer.addCalm(animation, forKey: key)
            }
        }
    }
}

/// Night sky: nebula clouds, a fixed field of tiny stars, twinkling stars and
/// an occasional shooting star. Used by the Space UI theme and wallpaper.
final class StarfieldLayer: ParticleLayer {
    /// Over a photo only the twinkling and shooting stars are drawn.
    var isOverlay = false

    private var twinkles: [(layer: CALayer, low: CGFloat, high: CGFloat, duration: Double, offset: Double)] = []
    private var meteors: [(layer: CAGradientLayer, travel: CGSize, offset: Double)] = []

    private static let tints: [(CGFloat, CGFloat, CGFloat)] = [
        (1, 1, 1), (0.76, 0.86, 1), (1, 0.90, 0.78), (0.90, 0.80, 1)
    ]

    override func build(size: CGSize) {
        var rng = ParticleRNG(state: 0x5354415253) // "STARS"
        let w = size.width, h = size.height
        // Screens keep the same composition; tall settings windows get more stars.
        let unit = max(0.6, min(2.0, min(w, h) / 900))
        let area = w * h / (unit * unit)

        // Nebula clouds.
        let clouds: [(CGFloat, CGFloat, NSColor)] = [
            (0.12, 0.90, NSColor(srgbRed: 0.52, green: 0.22, blue: 0.95, alpha: 0.42)),
            (0.95, 0.68, NSColor(srgbRed: 0.95, green: 0.25, blue: 0.68, alpha: 0.28)),
            (0.05, 0.40, NSColor(srgbRed: 0.10, green: 0.50, blue: 1.00, alpha: 0.28)),
            (0.88, 0.12, NSColor(srgbRed: 0.48, green: 0.20, blue: 0.90, alpha: 0.36))
        ]
        let cloudSide = max(w, min(h, w * 1.4)) * 0.95
        for (x, y, color) in isOverlay ? [] : clouds {
            let cloud = CAGradientLayer()
            cloud.actions = Self.noActions
            cloud.type = .radial
            cloud.startPoint = CGPoint(x: 0.5, y: 0.5)
            cloud.endPoint = CGPoint(x: 1, y: 1)
            cloud.colors = [1.0, 0.45, 0.12, 0].map {
                color.withAlphaComponent(color.alphaComponent * $0).cgColor
            }
            cloud.locations = [0, 0.35, 0.7, 1]
            cloud.bounds = CGRect(x: 0, y: 0, width: cloudSide, height: cloudSide * 0.8)
            cloud.position = CGPoint(x: x * w, y: y * h)
            addSublayer(cloud)
        }

        // Fixed background stars: one shape per brightness level.
        let dots = isOverlay ? 0 : min(420, max(70, Int(area / 3800)))
        for brightness in [CGFloat(0.35), 0.62] {
            let path = CGMutablePath()
            for _ in 0..<(dots / 2) {
                let r = rng.range(0.4, 0.95) * unit
                path.addEllipse(in: CGRect(x: rng.next() * w - r, y: rng.next() * h - r, width: r * 2, height: r * 2))
            }
            let shape = CAShapeLayer()
            shape.actions = Self.noActions
            shape.frame = CGRect(origin: .zero, size: size)
            shape.path = path
            shape.fillColor = CGColor(red: 0.90, green: 0.93, blue: 1, alpha: brightness)
            addSublayer(shape)
        }

        // Twinkling stars; one in six is a four-pointed sparkle.
        let count = Int(CGFloat(min(130, max(30, Int(area / 11000)))) * amount)
        twinkles = (0..<count).map { index in
            let sparkle = index % 6 == 0
            let side = (sparkle ? rng.range(11, 22) : rng.range(5, 10)) * unit
            let high = rng.range(0.75, 1)
            let star = addSprite(sparkle ? Sprites.sparkle : Sprites.star, side: side,
                                 at: CGPoint(x: rng.next() * w, y: rng.next() * h), opacity: high)
            let tint = Self.tints[Int(rng.next() * 3.99)]
            if tint.0 < 1 || tint.2 < 1 {
                // Colour the glow without an offscreen filter pass.
                star.contents = Self.tinted(sparkle ? Sprites.sparkle : Sprites.star, tint)
            }
            return (star, high * 0.12, high, Double(rng.range(1.1, 3.6)), Double(rng.next() * 7))
        }

        // Shooting stars: short gradient streaks, hidden until their turn.
        meteors = [(CGFloat(0.78), CGFloat(0.93)), (0.55, 0.62), (0.90, 0.36)].enumerated().map { index, start in
            let length = 110 * unit
            let angle: CGFloat = .pi * 1.14
            let streak = CAGradientLayer()
            streak.actions = Self.noActions
            streak.startPoint = CGPoint(x: 0, y: 0.5)
            streak.endPoint = CGPoint(x: 1, y: 0.5)
            streak.colors = [CGColor(red: 0.8, green: 0.88, blue: 1, alpha: 0), CGColor(red: 1, green: 1, blue: 1, alpha: 1)]
            streak.bounds = CGRect(x: 0, y: 0, width: length, height: 1.8 * unit)
            streak.cornerRadius = 0.9 * unit
            streak.position = CGPoint(x: start.0 * w, y: start.1 * h)
            streak.setAffineTransform(CGAffineTransform(rotationAngle: angle))
            streak.opacity = 0
            addSublayer(streak)
            let distance = min(w * 0.6, 520 * unit)
            return (streak, CGSize(width: cos(angle) * distance, height: sin(angle) * distance), Double(index) * 5)
        }
    }

    private static var tintCache: [String: CGImage] = [:]
    private static func tinted(_ image: CGImage?, _ tint: (CGFloat, CGFloat, CGFloat)) -> CGImage? {
        guard let image else { return nil }
        let key = "\(image.width)-\(tint)"
        if let cached = tintCache[key] { return cached }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        ctx.draw(image, in: rect)
        ctx.setBlendMode(.sourceIn)
        ctx.setFillColor(CGColor(red: tint.0, green: tint.1, blue: tint.2, alpha: 1))
        ctx.fill(rect)
        let result = ctx.makeImage()
        tintCache[key] = result
        return result
    }

    override func addAnimations() {
        for star in twinkles {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = star.high
            fade.toValue = star.low
            fade.duration = star.duration
            fade.autoreverses = true
            fade.repeatCount = .infinity
            fade.timeOffset = star.offset
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            star.layer.addCalm(fade, forKey: "twinkle")
        }
        // Each streak is visible for about one second out of every fifteen.
        for meteor in meteors {
            let move = CAKeyframeAnimation(keyPath: "position")
            let from = meteor.layer.position
            let to = CGPoint(x: from.x + meteor.travel.width, y: from.y + meteor.travel.height)
            move.values = [from, to, to].map { NSValue(point: $0) }
            move.keyTimes = [0, 0.07, 1]
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 0.8, 0, 0]
            fade.keyTimes = [0, 0.015, 0.045, 0.07, 1]
            let group = CAAnimationGroup()
            group.animations = [move, fade]
            group.duration = 15
            group.repeatCount = .infinity
            group.timeOffset = 13 - meteor.offset
            meteor.layer.addCalm(group, forKey: "shoot")
        }
    }
}

/// Light rays with slowly drifting specks: plankton under water, dust in a
/// beam of sunlight. Brings the photo templates to life.
final class LightDriftLayer: ParticleLayer {
    struct Beam {
        let x: CGFloat, y: CGFloat      // centre, 0...1
        let width: CGFloat, height: CGFloat
        let angle: CGFloat
        let alpha: CGFloat
    }
    struct Style {
        let color: NSColor
        let beams: [Beam]
        /// Where the specks live, 0...1.
        let area: CGRect
        let count: Int
        let rise: CGFloat
        var speck: CGFloat = 1

        static let underwater = Style(
            color: NSColor(srgbRed: 0.72, green: 0.97, blue: 1, alpha: 1),
            beams: [
                Beam(x: 0.30, y: 0.42, width: 0.10, height: 0.75, angle: -0.20, alpha: 0.20),
                Beam(x: 0.42, y: 0.44, width: 0.07, height: 0.80, angle: -0.09, alpha: 0.26),
                Beam(x: 0.53, y: 0.40, width: 0.12, height: 0.85, angle: 0.02, alpha: 0.24),
                Beam(x: 0.64, y: 0.44, width: 0.06, height: 0.75, angle: 0.12, alpha: 0.24),
                Beam(x: 0.75, y: 0.42, width: 0.11, height: 0.72, angle: 0.22, alpha: 0.18)
            ],
            area: CGRect(x: 0, y: 0, width: 1, height: 0.74), count: 70, rise: 0.20
        )
        /// For your own photos: sunlight from the top left, over the whole picture.
        static let rays = Style(
            color: NSColor(srgbRed: 1, green: 0.90, blue: 0.68, alpha: 1),
            beams: [
                Beam(x: 0.08, y: 0.72, width: 0.10, height: 1.10, angle: 0.34, alpha: 0.34),
                Beam(x: 0.24, y: 0.66, width: 0.07, height: 1.30, angle: 0.42, alpha: 0.30),
                Beam(x: 0.40, y: 0.66, width: 0.13, height: 1.40, angle: 0.50, alpha: 0.28),
                Beam(x: 0.58, y: 0.72, width: 0.07, height: 1.30, angle: 0.58, alpha: 0.24),
                Beam(x: 0.74, y: 0.80, width: 0.11, height: 1.20, angle: 0.66, alpha: 0.18)
            ],
            area: CGRect(x: 0, y: 0.1, width: 1, height: 0.9), count: 46, rise: 0.10
        )
        static let dust = Style(
            color: NSColor(srgbRed: 1, green: 0.92, blue: 0.7, alpha: 1), beams: [],
            area: CGRect(x: 0, y: 0, width: 1, height: 1), count: 90, rise: 0.22, speck: 2.4
        )
        static let forest = Style(
            color: NSColor(srgbRed: 1, green: 0.83, blue: 0.52, alpha: 1),
            beams: [
                Beam(x: 0.50, y: 0.52, width: 0.10, height: 0.66, angle: 0.03, alpha: 0.30),
                Beam(x: 0.47, y: 0.50, width: 0.05, height: 0.60, angle: -0.05, alpha: 0.22)
            ],
            area: CGRect(x: 0.34, y: 0.20, width: 0.32, height: 0.55), count: 46, rise: 0.10
        )
    }

    private let look: Style
    private var beams: [CALayer] = []
    private var specks: [(layer: CALayer, phase: Double, duration: Double, sway: CGFloat)] = []

    init(look: Style) {
        self.look = look
        super.init()
    }
    override init(layer: Any) {
        look = (layer as? LightDriftLayer)?.look ?? .underwater
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func build(size: CGSize) {
        var rng = ParticleRNG(state: 0x4C49474854) // "LIGHT"
        let unit = max(0.4, min(2.2, max(size.width, size.height) / 1500))
        beams = look.beams.map { beam in
            // A stretched radial glow has soft edges all around.
            let ray = CAGradientLayer()
            ray.actions = Self.noActions
            ray.type = .radial
            ray.startPoint = CGPoint(x: 0.5, y: 0.5)
            ray.endPoint = CGPoint(x: 1, y: 1)
            ray.colors = [1.0, 0.5, 0.14, 0].map { look.color.withAlphaComponent(min(0.9, beam.alpha * amount) * $0).cgColor }
            ray.locations = [0, 0.35, 0.7, 1]
            ray.bounds = CGRect(x: 0, y: 0, width: beam.width * size.width, height: beam.height * size.height)
            ray.position = CGPoint(x: beam.x * size.width, y: beam.y * size.height)
            ray.setAffineTransform(CGAffineTransform(rotationAngle: beam.angle))
            addSublayer(ray)
            return ray
        }
        specks = (0..<Int(CGFloat(look.count) * amount)).map { _ in
            let depth = pow(rng.next(), 2)
            let point = CGPoint(x: (look.area.minX + rng.next() * look.area.width) * size.width,
                                y: (look.area.minY + rng.next() * look.area.height) * size.height)
            let sprite = addSprite(Sprites.star, side: (4 + depth * 9) * unit * look.speck, at: point, opacity: 0.25 + depth * 0.5)
            return (sprite, Double(rng.next()), Double(rng.range(9, 20)), (6 + rng.next() * 22) * unit)
        }
    }

    override func addAnimations() {
        for (index, ray) in beams.enumerated() {
            let duration = 5.5 + Double(index) * 1.3
            let angle = look.beams[index].angle
            for (key, from, to, time) in [("opacity", CGFloat(0.35), CGFloat(1), duration),
                                          ("transform.rotation", angle - 0.035, angle + 0.035, duration * 1.7)] {
                let animation = CABasicAnimation(keyPath: key)
                animation.fromValue = from
                animation.toValue = to
                animation.duration = time
                animation.autoreverses = true
                animation.repeatCount = .infinity
                animation.timeOffset = Double(index) * 2.1
                animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                ray.addCalm(animation, forKey: key)
            }
        }
        for speck in specks {
            let rise = CABasicAnimation(keyPath: "transform.translation.y")
            rise.fromValue = -look.rise * bounds.height / 2
            rise.toValue = look.rise * bounds.height / 2
            let sway = CAKeyframeAnimation(keyPath: "transform.translation.x")
            sway.values = [0, speck.sway, 0, -speck.sway, 0]
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, speck.layer.opacity, speck.layer.opacity, 0]
            fade.keyTimes = [0, 0.25, 0.75, 1]
            let group = CAAnimationGroup()
            group.animations = [rise, sway, fade]
            group.duration = speck.duration
            group.repeatCount = .infinity
            group.timeOffset = speck.phase * speck.duration
            speck.layer.addCalm(group, forKey: "drift")
        }
    }
}

/// Shows a particle layer in the settings windows without getting in the way
/// of the controls. Nothing is built until the matching theme is used.
class ParticleView: NSView {
    private let particles: ParticleLayer

    var isAnimating = false {
        didSet {
            guard isAnimating != oldValue else { return }
            if isAnimating { particles.start() } else { particles.stop() }
        }
    }

    init(particles: ParticleLayer) {
        self.particles = particles
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.addSublayer(particles)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        if !isHidden { particles.resize(to: bounds) }
    }

    override var isHidden: Bool {
        didSet { if !isHidden { needsLayout = true } }
    }
}

/// Falling snow over the windows (Frost & Snow theme).
final class SnowfallView: ParticleView {
    init() { super.init(particles: FallingSnowLayer()) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// Stars behind the controls (Space theme).
final class StarfieldView: ParticleView {
    init() { super.init(particles: StarfieldLayer()) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Pins a star view behind `content` inside `container`.
    static func install(in container: NSView, below content: NSView) -> StarfieldView {
        let view = StarfieldView()
        view.isHidden = true
        container.addSubview(view, positioned: .below, relativeTo: content)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        return view
    }
}
