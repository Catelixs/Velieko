import AppKit
import AVFoundation
import CryptoKit

/// What the user painted as standing in front of the clock, per wallpaper file.
/// Used instead of what Velieko finds itself.
///
/// Widiko reads the same files, so its widgets stand behind the same things:
/// `Fronts/index.json` is `{"version": 1, "fronts": {"<path of the wallpaper file>": "<name>.png"}}`,
/// and each PNG is white where something stands in front, see-through everywhere else.
/// It covers the whole picture or video, not one screen.
enum FrontEdits {
    /// Posted on the main thread; `object` is the path of the wallpaper file.
    static let changed = Notification.Name("VeliekoFrontChanged")
    static var folder: URL { AppInfo.supportDirectory.appendingPathComponent("Fronts", isDirectory: true) }
    /// Goes up with every change, so what was worked out before is not used again.
    private(set) static var version = 0
    private static let lock = NSLock()
    private static var masks: [String: CGImage?] = [:], skies: [String: CGImage] = [:]

    static func key(_ url: URL) -> String { url.standardizedFileURL.path }

    private static func fileName(_ path: String) -> String {
        SHA256.hash(data: Data(path.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() + ".png"
    }

    /// White where the user wants something in front; `nil` when they did not paint it.
    static func mask(for url: URL) -> CGImage? {
        let path = key(url)
        lock.lock(); defer { lock.unlock() }
        if let known = masks[path] { return known }
        let file = folder.appendingPathComponent(fileName(path))
        let image = CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        masks[path] = .some(image)
        return image
    }

    static func has(_ url: URL) -> Bool { mask(for: url) != nil }

    /// The other way around: where the clock can be seen, as `SkyFinder` gives it.
    static func sky(for url: URL) -> CGImage? {
        guard let mask = mask(for: url) else { return nil }
        let path = key(url)
        lock.lock()
        if let known = skies[path] { lock.unlock(); return known }
        lock.unlock()
        let area = CGRect(x: 0, y: 0, width: mask.width, height: mask.height)
        let sky = ClockDrawing.picture(area.size, 1) { context in
            context.setFillColor(.white)
            context.fill(area)
            context.setBlendMode(.destinationOut)
            context.draw(mask, in: area)
        }
        lock.lock()
        // Only when it was not changed meanwhile.
        if let sky, masks[path] == .some(mask) { skies[path] = sky }
        lock.unlock()
        return sky
    }

    /// Only the part of the photo that stands in front.
    static func front(of photo: CGImage, for url: URL) -> CGImage? {
        guard let mask = mask(for: url) else { return nil }
        let area = CGRect(x: 0, y: 0, width: photo.width, height: photo.height)
        return ClockDrawing.picture(area.size, 1) { context in
            context.draw(photo, in: area)
            context.setBlendMode(.destinationIn)
            context.draw(mask, in: area)
        }
    }

    /// `nil` goes back to what Velieko finds itself. Main thread.
    static func save(_ mask: CGImage?, for url: URL) {
        let path = key(url), file = folder.appendingPathComponent(fileName(path)), files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        var stored = mask
        if let mask {
            let data = NSMutableData()
            if let target = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) {
                CGImageDestinationAddImage(target, mask, nil)
                if !CGImageDestinationFinalize(target) || (try? data.write(to: file, options: .atomic)) == nil { stored = nil }
            } else {
                stored = nil
            }
        } else {
            try? files.removeItem(at: file)
        }
        lock.lock()
        masks[path] = .some(stored)
        skies[path] = nil
        version += 1
        lock.unlock()
        writeIndex()
        NotificationCenter.default.post(name: changed, object: path)
    }

    /// When the wallpaper itself is removed.
    static func forget(_ url: URL) {
        guard has(url) else { return }
        save(nil, for: url)
    }

    /// For Widiko: which file belongs to which wallpaper.
    private static func writeIndex() {
        let files = FileManager.default
        var fronts: [String: String] = [:]
        if let data = try? Data(contentsOf: folder.appendingPathComponent("index.json")),
           let old = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let known = old["fronts"] as? [String: String] {
            fronts = known
        }
        lock.lock()
        for (path, mask) in masks { fronts[path] = mask == nil ? nil : fileName(path) }
        lock.unlock()
        fronts = fronts.filter { files.fileExists(atPath: folder.appendingPathComponent($0.value).path) }
        guard let data = try? JSONSerialization.data(withJSONObject: ["version": 1, "fronts": fronts], options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: folder.appendingPathComponent("index.json"), options: .atomic)
    }
}

/// A small window to paint what stands in front of the clock, on top of what
/// Velieko found itself.
final class FrontEditor: NSObject, NSWindowDelegate {
    private static var open: FrontEditor?
    /// For tests: the editor that is open now.
    static var shown: FrontEditor? { open }

    private let url: URL
    private let isVideo: Bool
    private let clockStyle: ClockStyle
    private let screen: CGSize
    private let done: () -> Void
    private let sheet: NSWindow
    private weak var parent: NSWindow?
    private let canvas: FrontCanvas
    private let paint = NSSegmentedControl()
    private let showColour = AccentSwitch()
    private let undo = NSButton()
    private let automatic = NSButton()
    private let save = NSButton()
    private let status = Form.note("")

    /// Opens on top of `window`. `done` runs after the change is saved.
    static func open(_ url: URL, video: VideoItem?, clock: ClockStyle, screen: CGSize, on window: NSWindow, done: @escaping () -> Void) {
        guard open == nil else { return }
        let editor = FrontEditor(url, isVideo: video != nil, clock: clock, screen: screen, parent: window, done: done)
        open = editor
        window.beginSheet(editor.sheet) { _ in
            open = nil
        }
        editor.load(video)
    }

    private init(_ url: URL, isVideo: Bool, clock: ClockStyle, screen: CGSize, parent: NSWindow, done: @escaping () -> Void) {
        self.url = url
        self.isVideo = isVideo
        var style = clock
        style.isOn = true
        clockStyle = style
        self.screen = screen.width > 0 && screen.height > 0 ? screen : CGSize(width: 16, height: 10)
        self.done = done
        self.parent = parent
        canvas = FrontCanvas(clock: style, screen: self.screen)
        sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
        super.init()
        sheet.appearance = parent.appearance
        build()
    }

    // MARK: - Window

    private func build() {
        let title = Form.text(L("What stands in front?"), size: 16, weight: .semibold)
        let hint = Form.note(isVideo
            ? L("The coloured part stands in front of the clock. Paint to add to it, erase where you want to see the clock. In a video this only works when the camera stands still.")
            : L("The coloured part stands in front of the clock. Paint to add to it, erase where you want to see the clock."))

        paint.segmentCount = 2
        paint.trackingMode = .selectOne
        for (index, (label, symbol)) in [(L("Paint"), "paintbrush.pointed"), (L("Erase"), "eraser")].enumerated() {
            paint.setLabel(label, forSegment: index)
            paint.setImage(NSImage(systemSymbolName: symbol, accessibilityDescription: label), forSegment: index)
            paint.setImageScaling(.scaleProportionallyDown, forSegment: index)
            paint.setWidth(0, forSegment: index)
        }
        paint.selectedSegment = 0
        paint.setAccessibilityLabel(L("Brush"))
        paint.toolTip = L("Tip: hold Option, or use the right mouse button, to use the other one for a moment.")
        paint.onUse("frontPaint") { [weak self] control in self?.canvas.erases = (control as! NSSegmentedControl).selectedSegment == 1 }

        let slider = NSSlider(value: Double(canvas.brush), minValue: 0.01, maxValue: 0.15, target: nil, action: nil)
        slider.trackFillColor = Look.accent
        slider.controlSize = .small
        slider.setAccessibilityLabel(L("Size"))
        slider.onUse("frontSize") { [weak self] control in self?.canvas.brush = CGFloat(control.doubleValue) }
        slider.widthAnchor.constraint(equalToConstant: 120).isActive = true
        let sizeRow = Form.row([Form.text(L("Size")), slider])
        sizeRow.spacing = 6

        showColour.controlSize = .small
        showColour.state = .on
        showColour.setAccessibilityLabel(L("Show colour"))
        showColour.onUse("frontColour") { [weak self] control in self?.canvas.showsColour = (control as! NSSwitch).state == .on }
        let colourRow = Form.row([Form.text(L("Show colour")), showColour])
        colourRow.spacing = 6

        undo.title = L("Undo")
        undo.bezelStyle = .rounded
        undo.keyEquivalent = "z"
        undo.keyEquivalentModifierMask = .command
        undo.onUse("frontUndo") { [weak self] _ in self?.canvas.undo() }
        automatic.title = L("Start over")
        automatic.bezelStyle = .rounded
        automatic.toolTip = L("Back to what Velieko found itself")
        automatic.onUse("frontAutomatic") { [weak self] _ in self?.canvas.startOver() }

        let tools = Form.row([paint, sizeRow, colourRow, Form.spacer(), undo, automatic])
        tools.spacing = 14

        let cancel = Form.button("frontCancel", L("Cancel")) { [weak self] _ in self?.close(saving: false) }
        cancel.keyEquivalent = "\u{1b}"
        save.title = L("Done")
        save.bezelStyle = .rounded
        save.keyEquivalent = "\r"
        save.onUse("frontDone") { [weak self] _ in self?.close(saving: true) }
        save.isEnabled = false
        let buttons = Form.row([status, Form.spacer(), cancel, save])

        canvas.translatesAutoresizingMaskIntoConstraints = false
        canvas.heightAnchor.constraint(equalToConstant: 400).isActive = true
        canvas.changed = { [weak self] in self?.update() }
        let column = Form.column([Form.column([title, hint], spacing: 4), tools, canvas, buttons], spacing: 14)
        let holder = NSView()
        holder.addSubview(column)
        column.pin(to: holder, inset: 20)
        column.widthAnchor.constraint(equalToConstant: 720).isActive = true
        sheet.contentView = holder
        holder.layoutSubtreeIfNeeded()
        sheet.setContentSize(holder.fittingSize)
        sheet.delegate = self
        sheet.setAccessibilityIdentifier("frontEditor")
        update()
    }

    private func update() {
        undo.isEnabled = canvas.canUndo
        automatic.isEnabled = canvas.isReady && !canvas.isAutomatic
        save.isEnabled = canvas.isReady
        paint.isEnabled = canvas.isReady
        let state = !canvas.isReady ? L("Looking what is in front…")
            : canvas.isAutomatic ? (canvas.foundNothing ? L("Velieko found nothing in front: paint it yourself.") : L("This is what Velieko found."))
            : L("Your own foreground.")
        status.stringValue = canvas.isReady && canvas.hasEdges ? state + " " + L("The darker edges do not fit on your screen.") : state
    }

    // MARK: - Loading

    private func load(_ video: VideoItem?) {
        let url = url, screen = screen
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = autoreleasepool { () -> (CGImage, CGImage?)? in
                guard let picture = video.map({ Self.moment(url, from: $0.trimStart, to: $0.trimEnd) }) ?? TemplateImages.picture(url, pixels: 1600) else { return nil }
                // The picture right away; looking what is in front takes a moment.
                DispatchQueue.main.async { self?.canvas.preview(picture) }
                // The same size as the window looks at, so "what Velieko found" is the same answer.
                return (picture, video == nil ? TemplateImages.picture(url, pixels: 1024).flatMap(PhotoLayers.automaticFront) : nil)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                guard let (picture, front) = found else {
                    self.status.stringValue = L("This wallpaper could not be opened.")
                    return
                }
                if video != nil {
                    // What the window and the wallpaper use, without the own painting.
                    VideoSky.automatic(url, from: video!.trimStart, to: video!.trimEnd) { sky in
                        self.canvas.start(picture, own: FrontEdits.mask(for: url), automatic: sky.flatMap(Self.inverted), screen: screen)
                    }
                } else {
                    self.canvas.start(picture, own: FrontEdits.mask(for: url), automatic: front, screen: screen)
                }
            }
        }
    }

    /// One moment from the middle of the part that plays.
    private static func moment(_ url: URL, from start: Double, to end: Double) -> CGImage? {
        let asset = AVURLAsset(url: url), ready = DispatchSemaphore(value: 0)
        var whole = 0.0
        Task.detached {
            whole = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
            ready.signal()
        }
        ready.wait()
        guard whole.isFinite, whole > 0 else { return nil }
        let last = end > start && end <= whole ? end : whole, first = min(max(start, 0), last)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1600, height: 1600)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try? generator.copyCGImage(at: CMTime(seconds: (first + last) / 2, preferredTimescale: 600), actualTime: nil)
    }

    /// A sky becomes what is in front.
    static func inverted(_ sky: CGImage) -> CGImage? {
        let area = CGRect(x: 0, y: 0, width: sky.width, height: sky.height)
        return ClockDrawing.picture(area.size, 1) { context in
            context.setFillColor(.white)
            context.fill(area)
            context.setBlendMode(.destinationOut)
            context.draw(sky, in: area)
        }
    }

    // MARK: - Closing

    private func close(saving: Bool) {
        if saving, canvas.isReady {
            // Unchanged from what was found: keep following Velieko, also when it gets better.
            FrontEdits.save(canvas.isAutomatic ? nil : canvas.result(), for: url)
            done()
        }
        parent?.endSheet(sheet)
        sheet.orderOut(nil)
        Self.open = nil
    }

    // MARK: - Tests

    var isReady: Bool { canvas.isReady }
    func paintForTest(from: CGPoint, to: CGPoint, erasing: Bool = false) { canvas.strokeForTest(from: from, to: to, erasing: erasing) }
    func coverageForTest(at point: CGPoint) -> CGFloat { canvas.coverage(at: point) }
    func undoForTest() { canvas.undo() }
    func startOverForTest() { canvas.startOver() }
    var isAutomaticForTest: Bool { canvas.isAutomatic }
    func finishForTest(saving: Bool) { close(saving: saving) }
}

/// The picture with the clock behind what is painted, and the brush.
final class FrontCanvas: NSView {
    /// Part of the width of the picture.
    var brush: CGFloat = 0.04 { didSet { moveCursor(to: lastMouse) } }
    var erases = false
    var showsColour = true { didSet { tint.isHidden = !showsColour } }
    var changed: (() -> Void)?
    private(set) var isReady = false
    private(set) var isAutomatic = true
    private(set) var foundNothing = false

    private let clock = ClockFace()
    private let screen: CGSize
    private let pictureLayer = CALayer(), clockHolder = CALayer(), frontLayer = CALayer(), tint = CALayer(), dateHolder = CALayer()
    private let frontMask = CALayer(), tintMask = CALayer(), outside = CAShapeLayer(), cursor = CAShapeLayer()
    private var picture: CGImage?
    private var automatic: CGImage?
    private var mask: CGContext?
    /// Earlier paintings, and whether each was what Velieko found.
    private var history: [(image: CGImage, isAutomatic: Bool)] = []
    private var last: CGPoint?
    private var lastMouse: CGPoint?
    private var tracking: NSTrackingArea?
    private let maskWidth = 1600

    init(clock style: ClockStyle, screen: CGSize) {
        self.screen = screen
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.85).cgColor
        for part in [pictureLayer, frontLayer] {
            part.contentsGravity = .resize
            part.magnificationFilter = .trilinear
        }
        frontMask.contentsGravity = .resize
        tintMask.contentsGravity = .resize
        frontLayer.mask = frontMask
        tint.mask = tintMask
        tint.backgroundColor = Look.accent.withAlphaComponent(0.5).cgColor
        outside.fillRule = .evenOdd
        outside.fillColor = NSColor.black.withAlphaComponent(0.45).cgColor
        cursor.fillColor = nil
        cursor.strokeColor = NSColor.white.cgColor
        cursor.lineWidth = 1.5
        cursor.shadowOpacity = 0.6
        cursor.shadowRadius = 1.5
        cursor.shadowOffset = .zero
        cursor.isHidden = true
        clock.isPaused = true
        clock.show(style)
        clockHolder.addSublayer(clock.layer)
        // Behind like on the desktop: the date only when it goes behind too.
        if style.dateBehind { clockHolder.addSublayer(clock.front) } else { dateHolder.addSublayer(clock.front) }
        for part in [pictureLayer, clockHolder, frontLayer, tint, dateHolder, outside, cursor] { layer?.addSublayer(part) }
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(L("What stands in front?"))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Only the picture, while the rest is not ready yet.
    func preview(_ picture: CGImage) {
        guard !isReady else { return }
        self.picture = picture
        pictureLayer.contents = picture
        needsLayout = true
    }

    func start(_ picture: CGImage, own: CGImage?, automatic: CGImage?, screen: CGSize) {
        self.picture = picture
        self.automatic = automatic
        foundNothing = automatic == nil
        let width = min(maskWidth, picture.width), height = max(1, Int((CGFloat(picture.height) * CGFloat(width) / CGFloat(picture.width)).rounded()))
        // Only how much, one byte a pixel: the history stays small.
        mask = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
        mask?.setLineCap(.round)
        mask?.setLineJoin(.round)
        pictureLayer.contents = picture
        frontLayer.contents = picture
        fill(with: own ?? automatic)
        isAutomatic = own == nil
        isReady = mask != nil
        history = []
        needsLayout = true
        layoutSubtreeIfNeeded()
        changed?()
    }

    private func fill(with image: CGImage?) {
        guard let mask else { return }
        let area = CGRect(x: 0, y: 0, width: mask.width, height: mask.height)
        mask.setBlendMode(.copy)
        mask.clear(area)
        if let image {
            mask.setBlendMode(.normal)
            mask.interpolationQuality = .high
            // Only its alpha is kept: the mask has no colours.
            mask.draw(image, in: area)
        }
        mask.setBlendMode(.normal)
        show()
    }

    private func show() {
        guard let image = mask?.makeImage() else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frontMask.contents = image
        tintMask.contents = image
        CATransaction.commit()
    }

    /// Part of the picture falls off the screen.
    var hasEdges: Bool { outside.path != nil }

    /// White where it stands in front, as `FrontEdits` keeps it.
    func result() -> CGImage? {
        guard let mask, let image = mask.makeImage() else { return nil }
        let area = CGRect(x: 0, y: 0, width: mask.width, height: mask.height)
        return ClockDrawing.picture(area.size, 1) { context in
            context.draw(image, in: area)
            context.setBlendMode(.sourceIn)
            context.setFillColor(.white)
            context.fill(area)
        }
    }

    var canUndo: Bool { !history.isEmpty }

    func undo() {
        guard let previous = history.popLast() else { return }
        fill(with: previous.image)
        isAutomatic = previous.isAutomatic
        changed?()
    }

    func startOver() {
        guard isReady else { return }
        remember()
        fill(with: automatic)
        isAutomatic = true
        changed?()
    }

    private func remember() {
        guard let image = mask?.makeImage() else { return }
        history.append((image, isAutomatic))
        if history.count > 25 { history.removeFirst() }
    }

    // MARK: - Layout

    /// Where the picture is, whole and as large as fits.
    private var pictureFrame: CGRect {
        guard let picture, picture.width > 0, picture.height > 0 else { return .zero }
        let aspect = CGFloat(picture.width) / CGFloat(picture.height)
        var size = CGSize(width: bounds.width, height: bounds.width / aspect)
        if size.height > bounds.height { size = CGSize(width: bounds.height * aspect, height: bounds.height) }
        return CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
    }

    /// The part of the picture that fills the screen.
    private var screenFrame: CGRect {
        let whole = pictureFrame, aspect = screen.width / screen.height
        guard whole.width > 0 else { return .zero }
        if whole.width / whole.height > aspect {
            let width = whole.height * aspect
            return CGRect(x: whole.midX - width / 2, y: whole.minY, width: width, height: whole.height)
        }
        let height = whole.width / aspect
        return CGRect(x: whole.minX, y: whole.midY - height / 2, width: whole.width, height: height)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let whole = pictureFrame, shown = screenFrame
        for part in [pictureLayer, frontLayer, tint] { part.frame = whole }
        frontMask.frame = CGRect(origin: .zero, size: whole.size)
        tintMask.frame = frontMask.frame
        for part in [clockHolder, dateHolder] { part.frame = shown }
        let path = CGMutablePath()
        path.addRect(whole)
        path.addRect(shown)
        outside.path = shown.width < whole.width - 1 || shown.height < whole.height - 1 ? path : nil
        CATransaction.commit()
        clock.resize(to: CGRect(origin: .zero, size: shown.size), scale: window?.backingScaleFactor ?? 2)
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(tracking!)
    }

    // MARK: - Painting

    /// A point in the view, in pixels of the mask.
    private func pixel(_ point: CGPoint) -> CGPoint? {
        guard let mask else { return nil }
        let whole = pictureFrame
        guard whole.width > 0 else { return nil }
        return CGPoint(x: (point.x - whole.minX) / whole.width * CGFloat(mask.width), y: (point.y - whole.minY) / whole.height * CGFloat(mask.height))
    }

    private func stroke(from: CGPoint, to: CGPoint, erasing: Bool) {
        guard let mask, let a = pixel(from), let b = pixel(to) else { return }
        mask.setLineWidth(brush * CGFloat(mask.width))
        if erasing {
            mask.setBlendMode(.clear)
        } else {
            mask.setBlendMode(.normal)
            mask.setStrokeColor(.white)
        }
        mask.move(to: a)
        mask.addLine(to: b)
        mask.strokePath()
        mask.setBlendMode(.normal)
        show()
    }

    override func mouseDown(with event: NSEvent) {
        guard isReady else { return }
        let point = convert(event.locationInWindow, from: nil)
        remember()
        isAutomatic = false
        last = point
        // Option or the right button: the other brush for a moment.
        stroke(from: point, to: point, erasing: erases != event.modifierFlags.contains(.option))
        changed?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard isReady, let from = last else { return }
        let point = convert(event.locationInWindow, from: nil)
        stroke(from: from, to: point, erasing: erases != event.modifierFlags.contains(.option))
        last = point
        moveCursor(to: point)
    }

    override func mouseUp(with event: NSEvent) { last = nil }

    override func rightMouseDown(with event: NSEvent) {
        guard isReady else { return }
        let point = convert(event.locationInWindow, from: nil)
        remember()
        isAutomatic = false
        last = point
        stroke(from: point, to: point, erasing: !erases)
        changed?()
    }

    override func rightMouseDragged(with event: NSEvent) {
        guard isReady, let from = last else { return }
        let point = convert(event.locationInWindow, from: nil)
        stroke(from: from, to: point, erasing: !erases)
        last = point
        moveCursor(to: point)
    }

    override func rightMouseUp(with event: NSEvent) { last = nil }

    override func mouseMoved(with event: NSEvent) { moveCursor(to: convert(event.locationInWindow, from: nil)) }
    override func mouseEntered(with event: NSEvent) { NSCursor.crosshair.set() }

    override func mouseExited(with event: NSEvent) {
        lastMouse = nil
        cursor.isHidden = true
        NSCursor.arrow.set()
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    private func moveCursor(to point: CGPoint?) {
        lastMouse = point
        guard let point, isReady else { cursor.isHidden = true; return }
        let size = brush * pictureFrame.width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cursor.path = CGPath(ellipseIn: CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size), transform: nil)
        cursor.isHidden = false
        CATransaction.commit()
    }

    // MARK: - Tests

    /// `from` and `to` as parts of the picture, (0, 0) at the lower left.
    func strokeForTest(from: CGPoint, to: CGPoint, erasing: Bool) {
        let whole = pictureFrame
        func place(_ p: CGPoint) -> CGPoint { CGPoint(x: whole.minX + p.x * whole.width, y: whole.minY + p.y * whole.height) }
        remember()
        isAutomatic = false
        stroke(from: place(from), to: place(to), erasing: erasing)
        changed?()
    }

    /// How much is in front there, 0...1.
    func coverage(at point: CGPoint) -> CGFloat {
        guard let mask, let data = mask.data else { return 0 }
        let x = min(max(Int(point.x * CGFloat(mask.width)), 0), mask.width - 1)
        // Rows are stored from the top.
        let y = min(max(mask.height - 1 - Int(point.y * CGFloat(mask.height)), 0), mask.height - 1)
        return CGFloat(data.load(fromByteOffset: y * mask.bytesPerRow + x, as: UInt8.self)) / 255
    }
}
