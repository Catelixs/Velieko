import AppKit
import QuartzCore

/// Animated gradient "live wallpaper" rendered with Core Animation.
/// Colours come from the selected built-in template. All geometry and motion scale with the view
/// size, so the look is the same on any display resolution.
final class WallpaperView: NSView, PausableWallpaper, ClockWallpaper, FittingWallpaper {
    let clock = ClockFace()
    /// A photo and the figure in it, each in a holder that moves along with the mouse.
    private let backHolder = CALayer(), frontHolder = CALayer()
    private let frontLayer = CALayer()
    private var sharpPicture: CGImage?
    private var isCutting = false
    /// Goes up when the user paints the front again, so an older cut is not used.
    private var cutRound = 0
    private(set) var layers: PhotoLayers?
    struct Palette {
        let a: [NSColor]
        let b: [NSColor]
        let blobA: NSColor
        let blobB: NSColor
    }

    private let gradientLayer = CAGradientLayer()
    private let blobLayerA = CAGradientLayer()
    private let blobLayerB = CAGradientLayer()
    private var paletteA: [CGColor] = []
    private var paletteB: [CGColor] = []
    let template: WallpaperTemplate
    private let waitsForPicture: Bool
    private var dayTimer: Timer?
    private var hasStartedAnimations = false

    private let starfield = StarfieldLayer()

    // Free image templates: illustration layer + Ken Burns + animated overlay.
    private let imageLayer = CALayer()
    private var weather: ParticleLayer?
    private let landscape = LandscapeLayer()
    /// Minutes after midnight; `nil` is now.
    private var minute: Double?
    private var isImageBackdrop = false
    /// Which part of the photo is in view.
    lazy var fit = template.fit { didSet { if fit != oldValue { needsLayout = true } } }
    private(set) var pictureShape: CGFloat?

    override init(frame frameRect: NSRect) {
        template = WallpaperTemplates.template(id: nil)
        waitsForPicture = false
        super.init(frame: frameRect)
        commonSetup()
    }

    /// `waitsForPicture` is for stills and movies. On screen a photo starts as a
    /// small version, so choosing it never holds up the window.
    init(frame frameRect: NSRect, template: WallpaperTemplate, waitsForPicture: Bool = false) {
        self.waitsForPicture = waitsForPicture
        self.template = template
        super.init(frame: frameRect)
        commonSetup()
    }

    required init?(coder: NSCoder) {
        template = WallpaperTemplates.template(id: nil)
        waitsForPicture = false
        super.init(coder: coder)
        commonSetup()
    }

    deinit {
        dayTimer?.invalidate()
    }

    private func commonSetup() {
        NotificationCenter.default.addObserver(self, selector: #selector(frontChanged(_:)), name: FrontEdits.changed, object: nil)
        wantsLayer = true
        layer?.masksToBounds = true
        setupLayers()
        applyPalette(force: true)
        startDayTimerIfNeeded()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        if isImageBackdrop {
            layoutImageBackdrop()
        } else {
            // Sizes are relative to the longest side so the composition looks the
            // same on a laptop screen, a 4K/5K monitor or an ultrawide display.
            let longest = max(bounds.width, bounds.height, 1)
            let sizeA = max(320, longest * 0.46)
            let sizeB = max(280, longest * 0.40)
            layoutBlob(blobLayerA, center: CGPoint(x: bounds.midX * 0.6, y: bounds.midY * 1.1), size: sizeA)
            layoutBlob(blobLayerB, center: CGPoint(x: bounds.midX * 1.4, y: bounds.midY * 0.7), size: sizeB)
            switch template.effect {
            case .space: starfield.resize(to: bounds)
            case .landscape:
                landscape.resize(to: bounds)
                landscape.show(phase: phase)
            case .blobs: break
            }
        }
        CATransaction.commit()
        clock.resize(to: bounds, scale: window?.backingScaleFactor ?? 2)

        if !hasStartedAnimations, bounds.width > 0, bounds.height > 0 {
            hasStartedAnimations = true
            startAnimations()
        }
    }

    /// Freezes or resumes the Core Animation animations.
    /// The layer's clock stops where it is and goes on from there: with only
    /// the speed at 0 everything would jump to its beginning.
    func setPaused(_ paused: Bool) {
        clock.isPaused = paused
        guard let layer, (layer.speed == 0) != paused else { return }
        let now = CACurrentMediaTime()
        if paused {
            let moment = layer.convertTime(now, from: nil)
            layer.speed = 0
            layer.timeOffset = moment
        } else {
            let moment = layer.timeOffset
            layer.speed = 1
            layer.timeOffset = 0
            layer.beginTime = 0
            layer.beginTime = layer.convertTime(now, from: nil) - moment
        }
    }

    #if DEBUG
    /// How far a photo has moved, as seen on screen.
    var dateIsBehind: Bool { clockIsBehind && clock.front.zPosition == 0 && (layer?.sublayers?.firstIndex(of: clock.front) ?? 9) < (layer?.sublayers?.firstIndex(of: frontHolder) ?? 0) }
    var clockIsBehind: Bool { !frontHolder.isHidden && (layer?.sublayers?.firstIndex(of: clock.layer) ?? 9) < (layer?.sublayers?.firstIndex(of: frontHolder) ?? 0) }
    /// How far the figure and the background are apart.
    var depthForTest: CGFloat { frontHolder.transform.m41 - backHolder.transform.m41 }
    var movementForTest: CGFloat? { imageLayer.presentation().map { $0.transform.m11 * 1000 + $0.transform.m41 } }
    #endif

    /// Stops timers and animations (used for throwaway snapshot views).
    func stop() {
        dayTimer?.invalidate()
        dayTimer = nil
        gradientLayer.removeAllAnimations()
        blobLayerA.removeAllAnimations()
        blobLayerB.removeAllAnimations()
        starfield.stop()
        landscape.stop()
        imageLayer.removeAllAnimations()
        frontLayer.removeAllAnimations()
        weather?.stop()
        layer?.removeAllAnimations()
    }

    /// Diagnostic snapshot (used by `--diagnostics`).
    func diagnosticState() -> [String: Any] {
        var state: [String: Any] = [
            "kind": "animated",
            "pausedFlag": (layer?.speed ?? 1) == 0,
            "layerSpeed": Double(layer?.speed ?? 1),
            "template": template.id,
            "effect": template.effectName,
            "image": template.photo?.lastPathComponent ?? template.imageName ?? "",
            "imageLoaded": isImageBackdrop,
            "animation": template.animation.animationName
        ]
        if let first = paletteA.first, let color = NSColor(cgColor: first)?.usingColorSpace(.sRGB) {
            state["firstColor"] = [
                "r": Double(color.redComponent),
                "g": Double(color.greenComponent),
                "b": Double(color.blueComponent)
            ]
        }
        return state
    }

    /// 1 = normal template speed; higher template speeds mean shorter durations.
    private var speedScale: CFTimeInterval {
        1.0 / max(0.25, min(3.0, template.speed))
    }

    private func setupLayers() {
        guard let root = layer else { return }
        defer {
            if clock.layer.superlayer == nil { root.addSublayer(clock.layer) }
            root.addSublayer(clock.front)
        }

        gradientLayer.startPoint = CGPoint(x: 0, y: 0)
        gradientLayer.endPoint = CGPoint(x: 1, y: 1)
        gradientLayer.frame = bounds
        root.addSublayer(gradientLayer)

        // Free templates show a bundled illustration with slow Ken Burns
        // motion and an animated overlay. If the artwork is missing we fall
        // back to the classic animated gradient blobs.
        let side = max(bounds.width, bounds.height)
        let pixels = side > 0 ? Int(min(max(3840, 3840 * template.fit.zoom * 0.7), max(1600, side * 2 * 1.1 * template.fit.zoom))) : 3840
        if template.hasPicture, let image = template.picture(pixels: waitsForPicture ? pixels : 480) {
            setupImageBackdrop(image)
            if !waitsForPicture {
                DispatchQueue.global(qos: .userInitiated).async { [weak self, template] in
                    guard let sharp = template.picture(pixels: pixels) else { return }
                    DispatchQueue.main.async {
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        self?.imageLayer.contents = sharp
                        CATransaction.commit()
                        self?.sharpPicture = sharp
                        self?.cutOutIfNeeded()
                    }
                }
            }
            return
        }
        if template.effect == .landscape {
            landscape.scene = template.scene
            root.addSublayer(landscape)
            return
        }

        blobLayerA.type = .radial
        blobLayerA.startPoint = CGPoint(x: 0.5, y: 0.5)
        blobLayerA.endPoint = CGPoint(x: 1, y: 1)
        blobLayerA.locations = [0.0, 1.0]
        root.addSublayer(blobLayerA)

        blobLayerB.type = .radial
        blobLayerB.startPoint = CGPoint(x: 0.5, y: 0.5)
        blobLayerB.endPoint = CGPoint(x: 1, y: 1)
        blobLayerB.locations = [0.0, 1.0]
        root.addSublayer(blobLayerB)

        switch template.effect {
        case .space: root.addSublayer(starfield)
        case .blobs, .landscape: break
        }
    }

    // MARK: - Photo templates

    private func setupImageBackdrop(_ image: CGImage) {
        guard let root = layer else { return }
        isImageBackdrop = true
        if image.width > 0, image.height > 0 { pictureShape = CGFloat(image.width) / CGFloat(image.height) }

        imageLayer.contents = image
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.masksToBounds = true
        imageLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        imageLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        backHolder.addSublayer(imageLayer)
        root.addSublayer(backHolder)
        root.addSublayer(clock.layer)
        frontLayer.contentsGravity = .resizeAspectFill
        frontLayer.masksToBounds = true
        frontLayer.contentsScale = imageLayer.contentsScale
        frontHolder.addSublayer(frontLayer)
        frontHolder.isHidden = true
        root.addSublayer(frontHolder)
        if template.depth, !waitsForPicture {
            lean(to: .zero, animated: false)
            MouseFollower.shared.add(self) { [weak self] in self?.lean(to: $0, animated: true) }
        }

        switch template.animation {
        case .snow: weather = FallingSnowLayer()
        case .rain: weather = RainLayer()
        case .mist: weather = MistLayer()
        case .stars:
            let stars = StarfieldLayer()
            stars.isOverlay = true
            weather = stars
        case .underwater: weather = LightDriftLayer(look: .underwater)
        case .forestLight: weather = LightDriftLayer(look: .forest)
        case .rays: weather = LightDriftLayer(look: .rays)
        case .dust: weather = LightDriftLayer(look: .dust)
        case .none: break
        }
        if let weather {
            weather.amount = CGFloat(template.amount)
            root.addSublayer(weather)
        }
    }

    // MARK: - Clock and depth

    func show(clock style: ClockStyle) {
        clock.show(style)
        cutOutIfNeeded()
        showLayers()
    }

    private var wantsBehind: Bool { clock.style.goesBehind }

    /// Finding the figure takes a moment, so only when something uses it.
    private func cutOutIfNeeded() {
        guard layers == nil, !isCutting, template.depth || wantsBehind, let url = template.photo, let photo = sharpPicture else { return }
        isCutting = true
        let round = cutRound, moves = template.depth
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let layers = PhotoLayers.make(url, photo, moves: moves)
            DispatchQueue.main.async {
                guard let self, round == self.cutRound else { return }
                self.layers = layers // stays nil without a clear figure, and is not tried again
                if layers == nil { self.showWithoutFront() }
                self.showLayers()
            }
        }
    }

    /// The user painted what stands in front: cut again. The old cut stays until the new one is ready.
    @objc private func frontChanged(_ note: Notification) {
        guard let url = template.photo, note.object as? String == FrontEdits.key(url) else { return }
        cutRound += 1
        isCutting = false
        let old = layers
        layers = nil
        cutOutIfNeeded()
        // Nothing to cut now: show the photo without a front.
        if !isCutting, old != nil { showWithoutFront() }
    }

    private func showWithoutFront() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frontHolder.isHidden = true
        frontLayer.contents = nil
        if template.depth, let sharpPicture { imageLayer.contents = sharpPicture }
        CATransaction.commit()
    }

    private func showLayers() {
        guard let layers, let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frontLayer.contents = layers.front
        frontHolder.isHidden = !(template.depth || wantsBehind)
        if template.depth, let back = layers.back { imageLayer.contents = back }
        // The clock goes in front of the figure or behind it.
        let order = layer.sublayers ?? []
        if ((order.firstIndex(of: clock.layer) ?? 0) < (order.firstIndex(of: frontHolder) ?? 0)) != wantsBehind {
            if wantsBehind { layer.insertSublayer(clock.layer, below: frontHolder) } else { layer.insertSublayer(clock.layer, above: frontHolder) }
        }
        // The date line normally stays on top through its zPosition.
        let dateBehind = wantsBehind && clock.style.dateBehind
        clock.front.zPosition = dateBehind ? 0 : 1
        if dateBehind, (layer.sublayers?.firstIndex(of: clock.front) ?? 0) > (layer.sublayers?.firstIndex(of: frontHolder) ?? 0) {
            layer.insertSublayer(clock.front, below: frontHolder)
        }
        CATransaction.commit()
    }

    /// The background goes along with the mouse a little, the figure the other way.
    private func lean(to mouse: CGPoint, animated: Bool) {
        guard layer?.speed != 0 || !animated else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        let strength = MouseFollower.strength
        CATransaction.setAnimationDuration(strength.seconds)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        for (holder, part) in [(backHolder, 0.007), (frontHolder, -0.013)] as [(CALayer, CGFloat)] {
            // A little larger, so no edge comes into view.
            holder.transform = CATransform3DScale(CATransform3DMakeTranslation(mouse.x * part * strength.reach * bounds.width, mouse.y * part * strength.reach * bounds.height, 0), 1.035, 1.035, 1)
        }
        CATransaction.commit()
    }

    private func layoutImageBackdrop() {
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return }
        // Standard: a layer as large as the screen that cuts off what does not fit. Otherwise the whole photo, moved.
        let photo = fit.isStandard ? bounds : pictureShape.map { fit.frame(of: $0, in: bounds) } ?? bounds
        for (part, frame) in [(backHolder, bounds), (frontHolder, bounds), (imageLayer, photo), (frontLayer, photo)] {
            part.bounds = CGRect(origin: .zero, size: frame.size)
            part.position = CGPoint(x: frame.midX, y: frame.midY)
        }
        weather?.resize(to: bounds)
    }

    private func startImageAnimations(scale: CFTimeInterval) {
        weather?.start()
        guard template.zooms else { return }
        let w = max(bounds.width, 1)
        let h = max(bounds.height, 1)

        // Slow Ken Burns pan/zoom over the illustration.
        let zoom = CABasicAnimation(keyPath: "transform.scale")
        zoom.fromValue = 1.05
        zoom.toValue = 1.14
        zoom.duration = 24 * scale
        zoom.autoreverses = true
        zoom.repeatCount = .infinity
        zoom.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        // The figure makes exactly the same movement as its photo.
        func move(_ animation: CAAnimation, _ key: String) {
            animation.beginTime = imageLayer.convertTime(CACurrentMediaTime(), from: nil)
            [imageLayer, frontLayer].forEach { $0.addCalm(animation, forKey: key) }
        }
        move(zoom, "kenBurnsZoom")

        let panX = CABasicAnimation(keyPath: "transform.translation.x")
        panX.fromValue = -w * 0.014
        panX.toValue = w * 0.014
        panX.duration = 28 * scale
        panX.autoreverses = true
        panX.repeatCount = .infinity
        panX.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        move(panX, "kenBurnsPanX")

        let panY = CABasicAnimation(keyPath: "transform.translation.y")
        panY.fromValue = -h * 0.010
        panY.toValue = h * 0.010
        panY.duration = 33 * scale
        panY.autoreverses = true
        panY.repeatCount = .infinity
        panY.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        move(panY, "kenBurnsPanY")
    }

    private func layoutBlob(_ blob: CAGradientLayer, center: CGPoint, size: CGFloat) {
        blob.frame = CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
        blob.cornerRadius = size / 2
    }

    private func startAnimations() {
        let scale = speedScale
        if isImageBackdrop {
            startImageAnimations(scale: scale)
            return
        }
        if template.effect == .landscape { return landscape.start() }
        let longest = max(bounds.width, bounds.height)

        // Animate the base gradient's direction.
        let start = CABasicAnimation(keyPath: "startPoint")
        start.fromValue = CGPoint(x: 0.0, y: 0.0)
        start.toValue = CGPoint(x: 1.0, y: 0.5)
        start.duration = 12 * scale
        start.autoreverses = true
        start.repeatCount = .infinity
        start.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        gradientLayer.addCalm(start, forKey: "startPoint")

        let end = CABasicAnimation(keyPath: "endPoint")
        end.fromValue = CGPoint(x: 1.0, y: 1.0)
        end.toValue = CGPoint(x: 0.0, y: 0.5)
        end.duration = 14 * scale
        end.autoreverses = true
        end.repeatCount = .infinity
        end.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        gradientLayer.addCalm(end, forKey: "endPoint")

        // Drift the blobs around their laid-out positions (offsets relative to
        // the screen size, so the motion feels the same on every display).
        animateBlob(blobLayerA, dx: longest * 0.14, dy: longest * 0.10, duration: 16 * scale)
        animateBlob(blobLayerB, dx: -longest * 0.12, dy: -longest * 0.13, duration: 20 * scale)

        switch template.effect {
        case .space: starfield.start()
        case .blobs, .landscape: break
        }
    }

    private func animateBlob(_ blob: CAGradientLayer, dx: CGFloat, dy: CGFloat, duration: CFTimeInterval) {
        // Translation animations compose with the model position and scale,
        // so they stay correct regardless of when layout happens.
        let moveX = CABasicAnimation(keyPath: "transform.translation.x")
        moveX.fromValue = -dx / 2
        moveX.toValue = dx / 2
        moveX.duration = duration
        moveX.autoreverses = true
        moveX.repeatCount = .infinity
        moveX.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        blob.addCalm(moveX, forKey: "driftX")

        let moveY = CABasicAnimation(keyPath: "transform.translation.y")
        moveY.fromValue = -dy / 2
        moveY.toValue = dy / 2
        moveY.duration = duration * 1.13
        moveY.autoreverses = true
        moveY.repeatCount = .infinity
        moveY.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        blob.addCalm(moveY, forKey: "driftY")

        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.9
        scale.toValue = 1.15
        scale.duration = duration * 0.7
        scale.autoreverses = true
        scale.repeatCount = .infinity
        scale.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        blob.addCalm(scale, forKey: "scale")
    }

    // MARK: - Day / night palette

    private var phase: Double { DayPart.phase(at: minute ?? DayPart.minute(of: Date())) }

    func show(minute: Double?) {
        guard minute != self.minute else { return }
        self.minute = minute
        applyPalette()
    }

    private func applyPalette(force: Bool = false) {
        if template.effect == .landscape {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            landscape.show(phase: phase)
            CATransaction.commit()
            return
        }
        guard !isImageBackdrop else { return }
        // These colours never change, so once is enough.
        if !force && !paletteA.isEmpty { return }
        let palette = template.colors
        paletteA = palette.a.map { $0.cgColor }
        paletteB = palette.b.map { $0.cgColor }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.colors = paletteA
        blobLayerA.colors = [palette.blobA.cgColor, palette.blobA.withAlphaComponent(0).cgColor]
        blobLayerB.colors = [palette.blobB.cgColor, palette.blobB.withAlphaComponent(0).cgColor]
        CATransaction.commit()

        // Gently shift colors on the base gradient between palette A and B.
        let colors = CABasicAnimation(keyPath: "colors")
        colors.fromValue = paletteA
        colors.toValue = paletteB
        colors.duration = 18 * speedScale
        colors.autoreverses = true
        colors.repeatCount = .infinity
        colors.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        gradientLayer.addCalm(colors, forKey: "colors")
    }

    private func startDayTimerIfNeeded() {
        guard template.livesThroughDay, dayTimer == nil else { return }
        let t = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.applyPalette()
        }
        t.tolerance = 20
        dayTimer = t
    }

    /// Renders a still frame of the animated wallpaper, used for the lock
    /// screen / static desktop picture (and for the lock-screen preview).
    func snapshotImage(size: CGSize) -> NSImage? {
        let view = WallpaperView(
            frame: NSRect(origin: .zero, size: size),
            template: template, waitsForPicture: true
        )
        view.show(minute: minute)
        // The throwaway view must not keep a repeating timer or animations alive.
        defer { view.stop() }
        view.layout()
        view.layoutSubtreeIfNeeded()
        view.layer?.layoutIfNeeded()
        guard let layer = view.layer else { return nil }

        let width = Int(size.width)
        let height = Int(size.height)
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        layer.render(in: ctx)
        guard let cgImage = ctx.makeImage() else { return nil }
        return NSImage(cgImage: cgImage, size: size)
    }
}
