import AppKit
import CoreImage
import Vision

/// A photo in two layers: the person, animal or thing in front (or the
/// landscape under the sky), and what is behind.
struct PhotoLayers {
    let front: CGImage
    /// The photo with the figure painted away, so nothing shows double when the layers move.
    /// Only made for 3D: a clock behind the figure uses the photo itself, which saves a whole copy in memory.
    let back: CGImage?

    /// Busy pictures give many small pieces, and an outline that is wrong.
    private static let mostFigures = 6
    private static let context = CIContext()
    private static let lock = NSLock()
    /// `own`: what the user painted in `FrontEditor`.
    enum Front { case figure, landscape, own, nothing }
    private static var known: [String: Front] = [:]

    /// What is in front in a photo; answers on the main thread.
    static func front(of url: URL, _ answer: @escaping (Front) -> Void) {
        if FrontEdits.has(url) { return answer(.own) }
        if let known = remembered(url) { return answer(known) }
        DispatchQueue.global(qos: .userInitiated).async {
            let photo = TemplateImages.picture(url, pixels: 1024)
            let found: Front = photo.map { found($0, of: url).front } ?? .nothing
            remember(url, found)
            DispatchQueue.main.async { answer(found) }
        }
    }

    private static func remembered(_ url: URL) -> Front? { lock.lock(); defer { lock.unlock() }; return known[url.path] }
    private static func remember(_ url: URL, _ found: Front) { lock.lock(); known[url.path] = found; lock.unlock() }

    /// Takes a moment, so not on the main thread. `nil` without a clear figure.
    static func make(_ url: URL, _ photo: CGImage, moves: Bool = true) -> PhotoLayers? {
        // The answer that the window shows and what the wallpaper does stay the same.
        let kind = remembered(url)
        guard let front = FrontEdits.front(of: photo, for: url) ?? (kind == .nothing ? nil : kind == .landscape ? underSky(photo) : automaticFront(photo, of: url)) else { return nil }
        guard moves else { return PhotoLayers(front: front, back: nil) }
        let image = CIImage(cgImage: photo), figure = CIImage(cgImage: front), area = image.extent, side = max(area.width, area.height)
        // A little wider than the figure: its soft edge has to go as well.
        let hole = figure.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                                                                       "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                                                                       "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
            .clampedToExtent().applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: side * 0.006]).cropped(to: area)
        let around = CIImage.empty().cropped(to: area)
        let rest = around.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: hole])
        // The surroundings flow into the hole: first the wide colours, then the near ones.
        func flow(_ part: CGFloat) -> CIImage { rest.clampedToExtent().applyingGaussianBlur(sigma: side * part).cropped(to: area) }
        let wide = flow(0.12).applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
        let filled = [flow(0.03), flow(0.01), rest].reduce(wide) { $1.composited(over: $0) }
        guard let back = context.createCGImage(filled, from: area) else { return nil }
        return PhotoLayers(front: front, back: back)
    }

    /// What a clock behind the figure or the landscape is not covered by; `nil` when nothing is in front.
    static func free(_ photo: CGImage, of url: URL) -> CGImage? {
        guard let front = FrontEdits.front(of: photo, for: url) ?? automaticFront(photo, of: url) else { return nil }
        let area = CGRect(x: 0, y: 0, width: photo.width, height: photo.height)
        return ClockDrawing.picture(area.size, 1) { context in
            context.fill(area)
            context.setBlendMode(.destinationOut)
            context.draw(front, in: area)
        }
    }

    /// What Velieko finds in front itself: the figure, or else the landscape.
    static func automaticFront(_ photo: CGImage, of url: URL) -> CGImage? { found(photo, of: url).picture }

    private static func found(_ photo: CGImage, of url: URL) -> (front: Front, picture: CGImage?) {
        if let known = keptAnswer(photo, of: url) { return known }
        let figure = cutOut(photo)
        // A landscape needs no hair, so then the model does not have to work.
        if figure == nil, let ground = underSky(photo) { Cutout.keep([], for: url); return (.landscape, ground) }
        Cutout.lock.lock(); defer { Cutout.lock.unlock() }
        // Another screen or the preview may have found it while this one waited.
        if let known = keptAnswer(photo, of: url) { return known }
        guard let mask = Cutout.mask(photo, figure: { figure }) else { return figure.map { (.figure, $0) } ?? (.nothing, nil) }
        // Next to nothing, or nearly everything: then there is nothing to stand behind.
        guard figure != nil || isClear(mask) else { Cutout.keep([], for: url); return (.nothing, nil) }
        Cutout.keep(mask, for: url)
        return Cutout.apply(mask, to: photo).map { (.figure, $0) } ?? (.nothing, nil)
    }

    /// The answer of an earlier time; an empty mask means there is no figure.
    private static func keptAnswer(_ photo: CGImage, of url: URL) -> (front: Front, picture: CGImage?)? {
        guard let mask = Cutout.kept(for: url) else { return nil }
        if !mask.isEmpty { return Cutout.apply(mask, to: photo).map { (.figure, $0) } }
        return underSky(photo).map { (.landscape, $0) } ?? (.nothing, nil)
    }

    /// When macOS itself sees no figure, the model must be sure: one part of the picture, and little haze.
    private static func isClear(_ mask: [UInt8]) -> Bool {
        let share = Cutout.share(mask), hazy = Double(mask.reduce(0) { $0 + ((40...215).contains($1) ? 1 : 0) }) / Double(mask.count)
        return (0.02...0.8).contains(share) && hazy < share * 0.35
    }

    /// The photo without its sky.
    private static func underSky(_ photo: CGImage) -> CGImage? {
        guard let sky = SkyFinder.mask([photo]) else { return nil }
        let image = CIImage(cgImage: photo), area = image.extent
        let mask = CIImage(cgImage: sky).transformed(by: CGAffineTransform(scaleX: area.width / CGFloat(sky.width), y: area.height / CGFloat(sky.height)))
        let ground = image.applyingFilter("CISourceOutCompositing", parameters: [kCIInputBackgroundImageKey: mask]).cropped(to: area)
        return context.createCGImage(ground, from: area)
    }

    enum VideoFigure { case found(CGImage, share: Double), nothing, unknown }

    /// A person, animal or thing that stays in its place in a video, seen at some moments of it: white around it, see-through
    /// where it stands. Nothing when it walks around: one mask is for the whole video. Unknown when the model can't work now.
    static func figure(inMoments moments: [CGImage]) -> VideoFigure {
        guard moments.count > 1, #available(macOS 14, *) else { return .nothing }
        // The memory of the model really goes back to the Mac afterwards.
        defer { malloc_zone_pressure_relief(nil, 0) }
        Cutout.lock.lock(); defer { Cutout.lock.unlock() }
        guard let finder = Cutout.Finder() else { return .unknown }
        var masks: [[UInt8]] = []
        for moment in moments {
            let mask = autoreleasepool { () -> [UInt8]? in
                guard let seen = finder.look(at: moment) else { return nil }
                guard let figure = cutOut(moment).flatMap({ Cutout.gray($0) }) else { return isClear(seen) ? CutoutEdge.body(seen, nil) : nil }
                return CutoutEdge.body(seen, figure)
            }
            // Clearly somewhere else already: no need to look at the rest.
            guard let mask, masks.first.map({ Cutout.overlap($0, mask) > 0.35 }) ?? true else { return .nothing }
            masks.append(mask)
        }
        guard let middle = Cutout.steady(masks), let front = CutoutEdge.alpha(middle, on: moments) else { return .nothing }
        let area = CGRect(x: 0, y: 0, width: front.width, height: front.height)
        let around = ClockDrawing.picture(area.size, 1) { context in
            context.setFillColor(.white)
            context.fill(area)
            context.setBlendMode(.destinationOut)
            context.draw(front, in: area)
        }
        return around.map { .found($0, share: Cutout.share(middle)) } ?? .nothing
    }

    static func cutOut(_ photo: CGImage) -> CGImage? {
        guard #available(macOS 14, *) else { return nil }
        let request = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(cgImage: photo)
        guard (try? handler.perform([request])) != nil, let found = request.results?.first, !found.allInstances.isEmpty, found.allInstances.count <= mostFigures,
              let buffer = try? found.generateMaskedImage(ofInstances: found.allInstances, from: handler, croppedToInstancesExtent: false) else { return nil }
        let figure = CIImage(cvPixelBuffer: buffer)
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(figure.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: figure.extent)]),
                       toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        // Next to nothing, or nearly everything: then there is nothing to stand behind.
        guard (3...205).contains(pixel[3]) else { return nil }
        return context.createCGImage(figure, from: figure.extent)
    }
}

/// Where the mouse is, for wallpapers that move along with it. macOS tells the
/// place of the mouse without asking for permission; it is only used here.
final class MouseFollower {
    static let shared = MouseFollower()
    private struct Listener { weak var view: NSView?; let move: (CGPoint) -> Void }
    private var listeners: [Listener] = []
    private var monitors: [Any] = []
    private var last: TimeInterval = 0

    /// How far 3D goes and how long it takes. Calmer when chosen, and always with "Reduce motion" of macOS.
    static var strength: (reach: CGFloat, seconds: Double) {
        VideoStore.shared.settings.calm3D || PauseController.isMotionReduced ? (0.4, 0.9) : (1, 0.45)
    }

    /// `move` gets -1...1 in both directions, seen from the middle of the view's screen.
    func add(_ view: NSView, _ move: @escaping (CGPoint) -> Void) {
        listeners.append(Listener(view: view, move: move))
        guard monitors.isEmpty else { return }
        let kinds: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let other = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: { [weak self] _ in self?.moved() }) { monitors.append(other) }
        if let own = NSEvent.addLocalMonitorForEvents(matching: kinds, handler: { [weak self] event in self?.moved(); return event }) { monitors.append(own) }
    }

    private func moved() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - last > 0.04 else { return }
        last = now
        tell(NSEvent.mouseLocation)
    }

    func tell(_ mouse: NSPoint) {
        listeners.removeAll { $0.view == nil }
        if listeners.isEmpty {
            monitors.forEach(NSEvent.removeMonitor)
            monitors = []
        }
        for listener in listeners {
            guard let window = listener.view?.window, window.isVisible, let frame = window.screen?.frame, frame.contains(mouse) else { continue }
            listener.move(CGPoint(x: (mouse.x - frame.midX) / (frame.width / 2), y: (mouse.y - frame.midY) / (frame.height / 2)))
        }
    }
}

/// Explains when the figure effects work, with a good and a bad example.
enum DepthHelp {
    static func button() -> NSButton {
        let button = NSButton(title: "", target: nil, action: nil)
        button.bezelStyle = .helpButton
        button.controlSize = .small
        button.toolTip = L("When does this work?")
        button.setAccessibilityLabel(L("When does this work?"))
        button.onUse("depthHelp") { show(from: $0) }
        return button
    }

    private(set) static weak var shown: NSPopover?

    private static func show(from view: NSView) {
        func example(_ isGood: Bool, _ title: String, _ text: String) -> NSView {
            let mark = NSImageView(image: NSImage(systemSymbolName: isGood ? "checkmark.circle.fill" : "xmark.circle.fill", accessibilityDescription: nil) ?? NSImage())
            mark.contentTintColor = isGood ? .systemGreen : .systemRed
            let head = Form.row([mark, Form.text(title, size: 12, weight: .semibold), Form.spacer()])
            head.spacing = 5
            let column = Form.column([DepthExampleView(isGood: isGood), head, Form.note(text)], spacing: 7)
            column.widthAnchor.constraint(equalToConstant: 184).isActive = true
            return column
        }
        let both = Form.row([example(true, L("Works well"), L("A clear sky above mountains, trees or a city, or one clear person, animal or thing.")),
                             example(false, L("Does not work well"), L("Busy pictures, games, and videos in which the camera moves: your Mac can't tell what is in front."))])
        both.alignment = .top
        both.spacing = 18
        let page = Form.column([both, Form.note(L("In a video they have to stay in their place: someone who walks around can't be in front.")),
                                Form.note(L("Not quite right? Click Adjust… and paint it yourself."))], spacing: 12)
        let holder = NSView()
        holder.addSubview(page)
        page.pin(to: holder, inset: 16)
        page.widthAnchor.constraint(equalToConstant: 386).isActive = true
        let controller = NSViewController()
        controller.view = holder
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.appearance = view.window?.appearance
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
        shown = popover
    }
}

/// Drawn here, so there is no picture of someone else in the app.
final class DepthExampleView: NSView {
    private let isGood: Bool

    init(isGood: Bool) {
        self.isGood = isGood
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 104).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).addClip()
        let w = bounds.width, h = bounds.height
        func fill(_ hex: String, _ path: NSBezierPath) { NSColor(hex: hex)!.setFill(); path.fill() }
        func oval(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: x, y: y, width: width, height: height)) }
        func time() {
            let text = NSAttributedString(string: "10:42", attributes: [.font: NSFont.systemFont(ofSize: 46, weight: .bold), .foregroundColor: NSColor.white])
            text.draw(at: NSPoint(x: (w - text.size().width) / 2, y: h * 0.38))
        }
        NSGradient(colors: (isGood ? ["#F7A072", "#7B5BA6"] : ["#7A1F4B", "#2A1440"]).map { NSColor(hex: $0)! })?.draw(in: bounds, angle: 90)
        if isGood {
            fill("#4A3A73", oval(-w * 0.2, -h * 0.75, w * 0.9, h))
            fill("#3B2D61", oval(w * 0.35, -h * 0.8, w, h))
            time()
            let ridge = NSBezierPath()
            ridge.move(to: NSPoint(x: 0, y: 0))
            for (x, y) in [(0, 0.3), (0.14, 0.42), (0.24, 0.34), (0.44, 0.66), (0.55, 0.5), (0.62, 0.54), (0.78, 0.36), (0.9, 0.46), (1, 0.34), (1, 0)] as [(CGFloat, CGFloat)] {
                ridge.line(to: NSPoint(x: x * w, y: y * h))
            }
            ridge.close()
            fill("#1D1733", ridge)
        } else {
            func pieces(_ range: Range<Int>) {
                let colours = ["#E0447C", "#FF9A61", "#A45CFF", "#3DA5D9", "#F2D06B"]
                for index in range {
                    let x = CGFloat((index * 53) % 97) / 97 * w - 8, y = CGFloat((index * 31 + 7) % 89) / 89 * h - 8, size = 12 + CGFloat((index * 7) % 5) * 5
                    fill(colours[index % colours.count], index % 3 == 0 ? oval(x, y, size, size) : NSBezierPath(rect: NSRect(x: x, y: y, width: size * 1.3, height: size * 0.7)))
                }
            }
            pieces(0..<34)
            time()
            pieces(34..<52)
        }
    }
}
