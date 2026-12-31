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

    #if DEBUG
    /// As on a full disk. For the self-test.
    static var failNextSaveForTest = false

    /// As after a restart: read again from the files. For the self-test.
    static func forgetRemembered() {
        lock.lock(); masks = [:]; skies = [:]; version += 1; lock.unlock()
    }
    #else
    private static let failNextSaveForTest = false
    #endif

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
        // Without the colour of the old background in soft hair, as with what Velieko finds itself.
        if let clean = Cutout.apply(mask, to: photo) { return clean }
        let area = CGRect(x: 0, y: 0, width: photo.width, height: photo.height)
        return ClockDrawing.picture(area.size, 1) { context in
            context.draw(photo, in: area)
            context.setBlendMode(.destinationIn)
            context.draw(mask, in: area)
        }
    }

    /// `nil` goes back to what Velieko finds itself. False when it could not be kept (a full disk):
    /// then the painting from before stays as it was. Main thread.
    @discardableResult static func save(_ mask: CGImage?, for url: URL) -> Bool {
        let path = key(url), file = folder.appendingPathComponent(fileName(path)), files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        if let mask {
            let data = NSMutableData(), fails = failNextSaveForTest
            #if DEBUG
            failNextSaveForTest = false
            #endif
            guard !fails, let target = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return false }
            CGImageDestinationAddImage(target, mask, nil)
            // Written next to the old one first, so that one is still whole when this fails.
            guard CGImageDestinationFinalize(target), (try? data.write(to: file, options: .atomic)) != nil else { return false }
        } else {
            try? files.removeItem(at: file)
        }
        lock.lock()
        masks[path] = .some(mask)
        skies[path] = nil
        version += 1
        lock.unlock()
        writeIndex()
        NotificationCenter.default.post(name: changed, object: path)
        return true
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
    static var isOpen: Bool { open != nil }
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
    private let tool = NSSegmentedControl()
    private var sizeRow = NSStackView(), wandRow = NSStackView(), objectRow = NSStackView(), hairRow = NSStackView()
    private let showColour = AccentSwitch()
    private let undo = NSButton()
    private let automatic = NSButton()
    private let zoomOut = NSButton(), zoomIn = NSButton(), zoomWhole = NSButton()
    private let save = NSButton()
    private let status = Form.note("")

    /// Opens on top of `window`. `done` runs after the change is saved.
    static func open(_ url: URL, video: VideoItem?, clock: ClockStyle, screen: CGSize, fit: WallpaperFit = WallpaperFit(), on window: NSWindow, done: @escaping () -> Void) {
        guard open == nil else { return }
        let editor = FrontEditor(url, isVideo: video != nil, clock: clock, screen: screen, fit: fit, parent: window, done: done)
        open = editor
        window.beginSheet(editor.sheet) { _ in
            open = nil
        }
        editor.load(video)
    }

    private init(_ url: URL, isVideo: Bool, clock: ClockStyle, screen: CGSize, fit: WallpaperFit, parent: NSWindow, done: @escaping () -> Void) {
        self.url = url
        self.isVideo = isVideo
        var style = clock
        style.isOn = true
        clockStyle = style
        self.screen = screen.width > 0 && screen.height > 0 ? screen : CGSize(width: 16, height: 10)
        self.done = done
        self.parent = parent
        canvas = FrontCanvas(clock: style, screen: self.screen, fit: fit)
        canvas.isVideo = isVideo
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

        // Brush, a whole object in one click, or the colours that look alike.
        let tools = FrontCanvas.Tool.allCases
        tool.segmentCount = tools.count
        tool.trackingMode = .selectOne
        for (index, kind) in tools.enumerated() {
            tool.setLabel(kind.label, forSegment: index)
            tool.setImage(NSImage(systemSymbolName: kind.symbol, accessibilityDescription: kind.label), forSegment: index)
            tool.setImageScaling(.scaleProportionallyDown, forSegment: index)
            tool.setWidth(0, forSegment: index)
            tool.setToolTip(kind.tip, forSegment: index)
        }
        if !FrontCanvas.canFindObjects { for kind in [FrontCanvas.Tool.object, .hair] { tool.setEnabled(false, forSegment: tools.firstIndex(of: kind)!) } }
        tool.selectedSegment = 0
        tool.setAccessibilityLabel(L("Tool"))
        tool.onUse("frontTool") { [weak self] control in
            guard let self else { return }
            self.canvas.tool = tools[(control as! NSSegmentedControl).selectedSegment]
            self.update()
        }

        paint.segmentCount = 2
        paint.trackingMode = .selectOne
        for (index, (label, symbol)) in [(L("Add"), "plus.circle"), (L("Take away"), "minus.circle")].enumerated() {
            paint.setLabel(label, forSegment: index)
            paint.setImage(NSImage(systemSymbolName: symbol, accessibilityDescription: label), forSegment: index)
            paint.setImageScaling(.scaleProportionallyDown, forSegment: index)
            paint.setWidth(0, forSegment: index)
        }
        paint.selectedSegment = 0
        paint.setAccessibilityLabel(L("In front or not"))
        paint.toolTip = L("Tip: hold Option, or use the right mouse button, to use the other one for a moment.")
        paint.onUse("frontPaint") { [weak self] control in self?.canvas.erases = (control as! NSSegmentedControl).selectedSegment == 1 }

        let slider = NSSlider(value: Double(canvas.brush), minValue: 0.01, maxValue: 0.15, target: nil, action: nil)
        slider.trackFillColor = Look.accent
        slider.controlSize = .small
        slider.setAccessibilityLabel(L("Size"))
        slider.onUse("frontSize") { [weak self] control in self?.canvas.brush = CGFloat(control.doubleValue) }
        slider.widthAnchor.constraint(equalToConstant: 120).isActive = true
        sizeRow = Form.row([Form.text(L("Size")), slider])
        sizeRow.spacing = 6

        let tolerance = NSSlider(value: canvas.tolerance, minValue: 0.02, maxValue: 0.5, target: nil, action: nil)
        tolerance.trackFillColor = Look.accent
        tolerance.controlSize = .small
        tolerance.setAccessibilityLabel(L("Tolerance"))
        tolerance.toolTip = L("Low: only the same colour. High: also colours that look like it.")
        tolerance.onUse("frontTolerance") { [weak self] control in self?.canvas.tolerance = control.doubleValue }
        tolerance.widthAnchor.constraint(equalToConstant: 120).isActive = true
        let touching = AccentSwitch()
        touching.controlSize = .small
        touching.state = canvas.touching ? .on : .off
        touching.setAccessibilityLabel(L("Only what touches"))
        touching.toolTip = L("On: only the part that touches where you click. Off: that colour everywhere in the picture.")
        touching.onUse("frontTouching") { [weak self] control in self?.canvas.touching = (control as! NSSwitch).state == .on }
        wandRow = Form.row([Form.text(L("Tolerance")), tolerance, Form.text(L("Only what touches")), touching])
        wandRow.spacing = 6
        hairRow = Form.row([Form.text(L("Sweep over the edge of hair or fur."), size: 11, secondary: true)])
        objectRow = Form.row([Form.text(L("Click on a person, animal or thing."), size: 11, secondary: true)])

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
        automatic.title = L("Analyse")
        automatic.image = NSImage(systemSymbolName: "wand.and.stars", accessibilityDescription: nil)
        automatic.imagePosition = .imageLeading
        automatic.bezelStyle = .rounded
        automatic.toolTip = L("Let Velieko look again at what stands in front. Your own painting goes away; Undo brings it back.")
        automatic.onUse("frontAutomatic") { [weak self] _ in self?.canvas.startOver() }

        // Zoom: these buttons, ⌘+ and ⌘-, pinching on the trackpad or the mouse wheel.
        for (button, id, symbol, label, key) in [(zoomOut, "frontZoomOut", "minus.magnifyingglass", L("Zoom out"), "-"),
                                                 (zoomIn, "frontZoomIn", "plus.magnifyingglass", L("Zoom in"), "=")] {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            button.bezelStyle = .rounded
            button.setAccessibilityLabel(label)
            button.toolTip = label + " (⌘" + (key == "=" ? "+" : key) + "). " + L("Pinch on the trackpad or use the mouse wheel too.")
            button.keyEquivalent = key
            button.keyEquivalentModifierMask = .command
            let factor: CGFloat = key == "=" ? 1.5 : 1 / 1.5
            button.onUse(id) { [weak self] _ in guard let self else { return }; self.canvas.setZoom(self.canvas.zoom * factor) }
        }
        zoomWhole.bezelStyle = .rounded
        zoomWhole.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        zoomWhole.toolTip = L("Whole picture") + " (⌘0)"
        zoomWhole.setAccessibilityLabel(L("Whole picture"))
        zoomWhole.keyEquivalent = "0"
        zoomWhole.keyEquivalentModifierMask = .command
        zoomWhole.widthAnchor.constraint(greaterThanOrEqualToConstant: 62).isActive = true
        zoomWhole.onUse("frontZoomWhole") { [weak self] _ in self?.canvas.setZoom(1) }
        let zoomRow = Form.row([zoomOut, zoomWhole, zoomIn])
        zoomRow.spacing = 2

        let choice = Form.row([tool, paint, Form.spacer(), zoomRow])
        choice.spacing = 14
        let options = Form.row([sizeRow, hairRow, wandRow, objectRow, Form.spacer(), colourRow])
        options.spacing = 14
        options.heightAnchor.constraint(greaterThanOrEqualToConstant: 22).isActive = true

        let cancel = Form.button("frontCancel", L("Cancel")) { [weak self] _ in self?.close(saving: false) }
        cancel.keyEquivalent = "\u{1b}"
        save.title = L("Done")
        save.bezelStyle = .rounded
        save.keyEquivalent = "\r"
        save.onUse("frontDone") { [weak self] _ in self?.close(saving: true) }
        save.isEnabled = false
        let buttons = Form.row([undo, automatic, Form.spacer(), cancel, save])

        canvas.translatesAutoresizingMaskIntoConstraints = false
        canvas.heightAnchor.constraint(equalToConstant: 400).isActive = true
        canvas.changed = { [weak self] in self?.update() }
        let column = Form.column([Form.column([title, hint], spacing: 4), Form.column([choice, options], spacing: 8), Form.column([canvas, status], spacing: 6), buttons], spacing: 14)
        let holder = NSView()
        holder.addSubview(column)
        column.pin(to: holder, inset: 20)
        column.widthAnchor.constraint(equalToConstant: 720).isActive = true
        sheet.contentView = holder
        holder.layoutSubtreeIfNeeded()
        sheet.setContentSize(holder.fittingSize)
        sheet.delegate = self
        sheet.setAccessibilityIdentifier("frontEditor")
        sheet.preventsApplicationTerminationWhenModal = false // never holds up shutting down
        update()
    }

    private func update() {
        undo.isEnabled = canvas.canUndo
        automatic.isEnabled = canvas.isReady
        // A sweep that is still being worked out has to come along.
        save.isEnabled = canvas.isReady && canvas.sweeps == 0
        // The hair brush adds and takes away by itself.
        paint.isEnabled = canvas.isReady && canvas.tool != .hair
        tool.isEnabled = canvas.isReady
        sizeRow.isHidden = canvas.tool != .brush && canvas.tool != .hair
        hairRow.isHidden = canvas.tool != .hair
        wandRow.isHidden = canvas.tool != .wand
        objectRow.isHidden = canvas.tool != .object
        zoomOut.isEnabled = canvas.isReady && canvas.zoom > FrontCanvas.zooms.lowerBound
        zoomIn.isEnabled = canvas.isReady && canvas.zoom < FrontCanvas.zooms.upperBound
        zoomWhole.isEnabled = canvas.isReady && canvas.zoom > FrontCanvas.zooms.lowerBound
        zoomWhole.title = "\(Int((canvas.zoom * 100).rounded()))%"
        let state = !canvas.isReady ? L("Looking what is in front…")
            : canvas.isAutomatic ? (canvas.foundNothing ? L("Velieko found nothing in front: paint it yourself.") : L("This is what Velieko found."))
            : L("Your own foreground.")
        status.textColor = .secondaryLabelColor
        status.stringValue = canvas.note ?? (canvas.isReady && canvas.hasEdges ? state + " " + L("The darker edges do not fit on your screen.") : state)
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
                return (picture, video == nil ? TemplateImages.picture(url, pixels: 1024).flatMap { PhotoLayers.automaticFront($0, of: url) } : nil)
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
            let painted = canvas.isAutomatic ? nil : canvas.result()
            guard canvas.isAutomatic || painted != nil, FrontEdits.save(painted, for: url) else {
                // Stay open, so the painting is not lost and can be saved once there is room.
                status.stringValue = L("Your foreground could not be saved. Is the disk full? Make room and try again.")
                status.textColor = .systemRed
                NSAccessibility.post(element: status, notification: .announcementRequested, userInfo: [.announcement: status.stringValue, .priority: NSAccessibilityPriorityLevel.high.rawValue])
                return
            }
            done()
        }
        parent?.endSheet(sheet)
        sheet.orderOut(nil)
        Self.open = nil
    }

    // MARK: - Tests

    var isReady: Bool { canvas.isReady }
    var statusForTest: String { status.stringValue }
    func paintForTest(from: CGPoint, to: CGPoint, erasing: Bool = false) { canvas.strokeForTest(from: from, to: to, erasing: erasing) }
    func coverageForTest(at point: CGPoint) -> CGFloat { canvas.coverage(at: point) }
    func undoForTest() { canvas.undo() }
    func startOverForTest() { canvas.startOver() }
    func zoomForTest(_ zoom: CGFloat) { canvas.setZoom(zoom) }
    /// A click with a tool at a place in the picture, (0, 0) at the lower left.
    func clickForTest(_ tool: FrontCanvas.Tool, at point: CGPoint, erasing: Bool = false, tolerance: Double = 0.15, touching: Bool = true) {
        canvas.tool = tool
        canvas.tolerance = tolerance
        canvas.touching = touching
        canvas.clickForTest(at: point, erasing: erasing)
    }
    func sweepForTest(_ points: [CGPoint]) { canvas.sweepForTest(points) }
    var shownForTest: CGRect { canvas.shownForTest }
    var sweepsForTest: Int { canvas.sweeps }
    var canSaveForTest: Bool { save.isEnabled }
    func resultForTest() -> CGImage? { canvas.result() }
    var toolsReadyForTest: Bool { canvas.toolsReadyForTest }
    var busyForTest: Int { canvas.busyForTest }
    var canUndoForTest: Bool { canvas.canUndo }
    var noteForTest: String? { canvas.note }
    func scrollForTest(_ distance: CGSize) { canvas.pan(by: distance) }
    var zoomForTest: (zoom: CGFloat, label: String, canZoomIn: Bool) { (canvas.zoom, zoomWhole.title, zoomIn.isEnabled) }
    var isAutomaticForTest: Bool { canvas.isAutomatic }
    func finishForTest(saving: Bool) { close(saving: saving) }
}

/// The picture with the clock behind what is painted, and the brush.
final class FrontCanvas: NSView {
    enum Tool: CaseIterable {
        case brush, hair, object, wand
        var label: String {
            switch self {
            case .brush: return L("Brush")
            case .hair: return L("Hair")
            case .object: return L("Object")
            case .wand: return L("Magic wand")
            }
        }
        var symbol: String {
            switch self {
            case .brush: return "paintbrush.pointed"
            case .hair: return "comb"
            case .object: return "person.crop.rectangle"
            case .wand: return "wand.and.rays"
            }
        }
        var tip: String {
            switch self {
            case .brush: return L("Paint with the mouse.")
            case .hair: return L("Sweep over the edge of hair or fur: Velieko looks closely there and finds the loose hairs.")
            case .object: return L("Click on a person, animal or thing: Velieko chooses all of it.")
            case .wand: return L("Click on a colour: Velieko chooses everything that looks like it.")
            }
        }
    }

    /// Finding objects and hair needs macOS 14.
    static var canFindObjects: Bool { if #available(macOS 14, *) { return true } else { return false } }
    /// One moment of a video: objects get a crisp edge.
    var isVideo = false
    var tool = Tool.brush { didSet { note = nil; moveCursor(to: lastMouse) } }
    /// Magic wand: how different a colour may be, 0...1, and only the part that touches the click.
    var tolerance = 0.15
    var touching = true
    /// Said once under the picture, until the next click.
    private(set) var note: String?
    /// Part of the width of the picture.
    var brush: CGFloat = 0.04 { didSet { moveCursor(to: lastMouse) } }
    var erases = false
    var showsColour = true { didSet { tint.isHidden = !showsColour } }
    var changed: (() -> Void)?
    private(set) var isReady = false
    private(set) var isAutomatic = true
    private(set) var foundNothing = false
    /// 1 shows the whole picture.
    static let zooms: ClosedRange<CGFloat> = 1...8
    private(set) var zoom: CGFloat = 1
    /// The part of the picture in the middle of the view, (0, 0) at the lower left.
    private var centre = CGPoint(x: 0.5, y: 0.5)

    private let clock = ClockFace()
    private let screen: CGSize
    /// Zoomed or moved in the window: then another part of the picture is on the screen.
    private let fit: WallpaperFit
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
    /// For the object and the magic wand, made once in the background.
    private var pixels: FrontTools.Pixels?
    private var objects: FrontTools.Objects?
    private var objectsLooked = false
    private var session = 0
    private let work = DispatchQueue(label: "Velieko.front-tools", qos: .userInitiated)
    /// Clicks with the wand or the object that are still being worked out.
    private var busy = 0
    /// The hair brush: where was swept, until the hairs there are found.
    private let sweepLayer = CALayer(), sweepMask = CALayer()
    private var swept: CGContext?, sweep: [CGPoint] = []
    private var hair: Cutout.HairBrush?
    private let hairWork = DispatchQueue(label: "Velieko.hair-brush", qos: .userInitiated)
    /// Sweeps still being worked out; `round` goes up when they are no longer wanted.
    private(set) var sweeps = 0
    private var round = 0
    private static let mostSweeps = 6

    init(clock style: ClockStyle, screen: CGSize, fit: WallpaperFit) {
        self.screen = screen
        self.fit = fit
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
        sweepMask.contentsGravity = .resize
        sweepLayer.mask = sweepMask
        sweepLayer.backgroundColor = NSColor.systemYellow.withAlphaComponent(0.55).cgColor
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
        for part in [pictureLayer, clockHolder, frontLayer, tint, sweepLayer, dateHolder, outside, cursor] { layer?.addSublayer(part) }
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
        prepareTools(picture)
        hair = Self.canFindObjects ? Cutout.HairBrush(picture) : nil
        forgetSweeps()
        zoom = 1
        centre = CGPoint(x: 0.5, y: 0.5)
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

    var canUndo: Bool { !history.isEmpty || sweeps > 0 }

    func undo() {
        // The newest thing done is a sweep that is not there yet: then that one goes.
        if sweeps > 0 { forgetSweeps(); note = nil; changed?(); return }
        guard let previous = history.popLast() else { return }
        fill(with: previous.image)
        isAutomatic = previous.isAutomatic
        changed?()
    }

    func startOver() {
        guard isReady else { return }
        forgetSweeps()
        note = nil
        if !isAutomatic { remember() }
        fill(with: automatic)
        isAutomatic = true
        changed?()
    }

    private func remember() {
        guard let image = mask?.makeImage() else { return }
        history.append((image, isAutomatic))
        if history.count > 25 { history.removeFirst() }
    }

    // MARK: - Object and magic wand

    private func prepareTools(_ picture: CGImage) {
        session += 1
        let mine = session
        pixels = nil
        objects = nil
        objectsLooked = false
        guard let mask else { return }
        let width = mask.width, height = mask.height
        work.async { [weak self] in
            let pixels = FrontTools.pixels(of: picture, width: width, height: height)
            DispatchQueue.main.async {
                guard let self, self.session == mine else { return }
                self.pixels = pixels
                self.ready(L("One moment…"))
            }
            let objects = Self.canFindObjects ? FrontTools.Objects(picture) : nil
            DispatchQueue.main.async {
                guard let self, self.session == mine else { return }
                self.objects = objects
                self.objectsLooked = true
                self.ready(L("Looking for objects…"))
            }
        }
    }

    /// One click with the object or the magic wand.
    private func choose(at point: CGPoint, erasing: Bool) {
        guard let mask, let spot = pixel(point), spot.x >= 0, spot.y >= 0, spot.x < CGFloat(mask.width), spot.y < CGFloat(mask.height) else { return }
        let mine = session, width = mask.width, height = mask.height
        let part = CGPoint(x: spot.x / CGFloat(width), y: spot.y / CGFloat(height))
        switch tool {
        case .brush, .hair:
            return
        case .wand:
            guard let pixels else { return say(L("One moment…")) }
            let tolerance = tolerance, touching = touching
            // Rows of the picture go from the top.
            let x = Int(spot.x), y = height - 1 - Int(spot.y)
            busy += 1
            work.async { [weak self] in
                let chosen = FrontTools.wand(pixels, x: x, y: y, tolerance: tolerance, touching: touching)
                let image = FrontTools.image(chosen, width: width, height: height)
                DispatchQueue.main.async {
                    self?.busy -= 1
                    if self?.session == mine { self?.add(image, erasing: erasing, nothing: L("Nothing chosen.")) }
                }
            }
        case .object:
            guard objectsLooked else { return say(L("Looking for objects…")) }
            let objects = objects, hair = hair, isVideo = isVideo
            guard objects != nil || hair != nil else { return say(L("Velieko sees no person, animal or thing here. Try the magic wand.")) }
            busy += 1
            // The first time the model looks at the whole picture; that takes seconds.
            say(L("One moment…"))
            work.async { [weak self] in
                let image = autoreleasepool { FrontTools.object(at: part, in: objects, hair, isVideo: isVideo) }
                DispatchQueue.main.async {
                    self?.busy -= 1
                    if self?.session == mine { self?.add(image, erasing: erasing, nothing: L("No object there. Try the magic wand.")) }
                }
            }
        }
    }

    // MARK: - Hair

    private func sweep(to point: CGPoint) {
        guard let mask, let next = pixel(point) else { return }
        if swept == nil {
            swept = CGContext(data: nil, width: mask.width, height: mask.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
            swept?.setLineCap(.round)
        }
        swept?.setLineWidth(sweepWidth)
        swept?.move(to: sweep.last ?? next)
        swept?.addLine(to: next)
        swept?.strokePath()
        sweep.append(next)
        showSweeps()
    }

    /// In pixels of the painting. As with the brush: zoomed in, it is finer.
    private var sweepWidth: CGFloat { brush * CGFloat(mask?.width ?? 0) / zoom }

    private func showSweeps() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sweepMask.contents = swept?.makeImage()
        sweepLayer.isHidden = swept == nil
        CATransaction.commit()
    }

    private func forgetSweeps() {
        round += 1
        sweeps = 0
        swept = nil
        sweep = []
        showSweeps()
    }

    /// The mouse was let go: look for the hairs there.
    private func endSweep() {
        guard !sweep.isEmpty, let mask, let hair, let painted = mask.makeImage() else { return }
        let points = sweep, width = sweepWidth, mine = round
        sweep = []
        guard let line = CGContext(data: nil, width: mask.width, height: mask.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return }
        line.setLineCap(.round)
        line.setLineJoin(.round)
        line.setLineWidth(width)
        line.move(to: points[0])
        (points.count == 1 ? points : Array(points.dropFirst())).forEach { line.addLine(to: $0) }
        let all = CGRect(x: 0, y: 0, width: mask.width, height: mask.height)
        let area = line.boundingBoxOfPath.insetBy(dx: -width / 2, dy: -width / 2).intersection(all)
        line.strokePath()
        guard !area.isEmpty, let shape = line.makeImage() else { return forgetSweeps() }
        let crop = Cutout.HairBrush.crop(for: area, in: all.size)
        sweeps += 1
        say(L("Looking for hairs…"))
        hairWork.async { [weak self] in
            // Taken back meanwhile, or the window is closed: no need to look.
            guard DispatchQueue.main.sync(execute: { self?.round == mine }) else { return }
            let change = autoreleasepool { hair.change(crop, painted: painted, sweep: shape, brush: width) }
            DispatchQueue.main.async {
                guard let self, self.round == mine else { return }
                self.sweeps -= 1
                self.comb(change, crop)
                if self.sweeps == 0, self.sweep.isEmpty { self.swept = nil; self.showSweeps() }
                self.changed?()
            }
        }
    }

    private func comb(_ change: Cutout.HairBrush.Change?, _ crop: CGRect) {
        let side = Cutout.side
        guard let mask, let change, let cut = FrontTools.image(change.cut, width: side, height: side), let add = FrontTools.image(change.add, width: side, height: side) else {
            note = L("No hair found there. Try a wider sweep, or use the brush.")
            return
        }
        remember()
        isAutomatic = false
        note = sweeps > 0 ? note : nil
        mask.interpolationQuality = .high
        mask.setBlendMode(.destinationOut)
        mask.draw(cut, in: crop)
        mask.setBlendMode(.plusLighter)
        mask.draw(add, in: crop)
        mask.setBlendMode(.normal)
        show()
    }

    /// A tool is ready: "wait" goes away, so the window does not keep saying it.
    private func ready(_ waiting: String) {
        if note == waiting { note = nil }
        changed?()
    }

    private func say(_ text: String) {
        note = text
        changed?()
    }

    /// Adds `image` (white where chosen) to what stands in front, or takes it away.
    private func add(_ image: CGImage?, erasing: Bool, nothing: String) {
        guard let mask, let image else { return say(nothing) }
        remember()
        isAutomatic = false
        note = nil
        mask.setBlendMode(erasing ? .destinationOut : .normal)
        mask.interpolationQuality = .high
        mask.draw(image, in: CGRect(x: 0, y: 0, width: mask.width, height: mask.height))
        mask.setBlendMode(.normal)
        show()
        changed?()
    }

    // MARK: - Layout

    /// Where the picture is, zoomed in or not. Zoomed in, it always fills the view.
    private var pictureFrame: CGRect {
        let fit = fitFrame
        guard fit.width > 0 else { return .zero }
        let size = CGSize(width: fit.width * zoom, height: fit.height * zoom)
        func place(_ centre: CGFloat, _ length: CGFloat, _ room: CGFloat) -> CGFloat {
            length <= room ? (room - length) / 2 : min(0, max(room - length, room / 2 - centre * length))
        }
        return CGRect(x: place(centre.x, size.width, bounds.width), y: place(centre.y, size.height, bounds.height), width: size.width, height: size.height)
    }

    /// Zooms in or out around `point` (the middle of the view when nil): what is under it stays there.
    func setZoom(_ value: CGFloat, at point: CGPoint? = nil) {
        let new = min(max(value, Self.zooms.lowerBound), Self.zooms.upperBound), whole = pictureFrame, fit = fitFrame
        guard isReady, whole.width > 0, abs(new - zoom) > 0.001 else { return }
        let p = point ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let part = CGPoint(x: (p.x - whole.minX) / whole.width, y: (p.y - whole.minY) / whole.height)
        zoom = new
        let size = CGSize(width: fit.width * new, height: fit.height * new)
        centre = CGPoint(x: (bounds.midX - (p.x - part.x * size.width)) / size.width, y: (bounds.midY - (p.y - part.y * size.height)) / size.height)
        settle()
    }

    /// Moves the picture by `distance` points, only when zoomed in.
    func pan(by distance: CGSize) {
        let whole = pictureFrame
        guard zoom > Self.zooms.lowerBound, whole.width > 0 else { return }
        centre.x -= distance.width / whole.width
        centre.y -= distance.height / whole.height
        settle()
    }

    /// The middle as it really is after keeping the picture inside the view.
    private func settle() {
        let whole = pictureFrame
        if whole.width > 0 { centre = CGPoint(x: (bounds.midX - whole.minX) / whole.width, y: (bounds.midY - whole.minY) / whole.height) }
        needsLayout = true
        layoutSubtreeIfNeeded()
        moveCursor(to: lastMouse)
        changed?()
    }

    override func magnify(with event: NSEvent) {
        setZoom(zoom * (1 + event.magnification), at: convert(event.locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        // A mouse wheel, or ⌘ with the trackpad, zooms; two fingers on the trackpad move the zoomed picture.
        if !event.hasPreciseScrollingDeltas || event.modifierFlags.contains(.command) {
            let step = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.01 : event.scrollingDeltaY * 0.1
            setZoom(zoom * exp(step), at: point)
        } else {
            pan(by: CGSize(width: event.scrollingDeltaX, height: -event.scrollingDeltaY))
        }
    }

    /// The middle mouse button moves the zoomed picture.
    override func otherMouseDragged(with event: NSEvent) { pan(by: CGSize(width: event.deltaX, height: -event.deltaY)) }

    /// The whole picture, as large as fits.
    private var fitFrame: CGRect {
        guard let picture, picture.width > 0, picture.height > 0 else { return .zero }
        let aspect = CGFloat(picture.width) / CGFloat(picture.height)
        var size = CGSize(width: bounds.width, height: bounds.width / aspect)
        if size.height > bounds.height { size = CGSize(width: bounds.height * aspect, height: bounds.height) }
        return CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
    }

    /// The part of the picture that fills the screen.
    private var screenFrame: CGRect {
        let whole = pictureFrame, aspect = screen.width / screen.height
        guard whole.width > 0, whole.height > 0 else { return .zero }
        let part = fit.seen(of: whole.width / whole.height, on: aspect)
        return CGRect(x: whole.minX + part.minX * whole.width, y: whole.minY + part.minY * whole.height, width: part.width * whole.width, height: part.height * whole.height)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let whole = pictureFrame, shown = screenFrame
        for part in [pictureLayer, frontLayer, tint, sweepLayer] { part.frame = whole }
        frontMask.frame = CGRect(origin: .zero, size: whole.size)
        tintMask.frame = frontMask.frame
        sweepMask.frame = frontMask.frame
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
        // The brush keeps its size on screen: zoomed in, it paints finer.
        mask.setLineWidth(brush * CGFloat(mask.width) / zoom)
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
        guard tool != .hair else { return startSweep(at: point) }
        guard tool == .brush else { return choose(at: point, erasing: erases != event.modifierFlags.contains(.option)) }
        note = nil
        remember()
        isAutomatic = false
        last = point
        // Option or the right button: the other brush for a moment.
        stroke(from: point, to: point, erasing: erases != event.modifierFlags.contains(.option))
        changed?()
    }

    override func mouseDragged(with event: NSEvent) {
        if goOnSweeping(event) { return }
        guard isReady, tool == .brush, let from = last else { return }
        let point = convert(event.locationInWindow, from: nil)
        stroke(from: from, to: point, erasing: erases != event.modifierFlags.contains(.option))
        last = point
        moveCursor(to: point)
    }

    override func mouseUp(with event: NSEvent) { last = nil; endSweep() }

    override func rightMouseDown(with event: NSEvent) {
        guard isReady else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard tool != .hair else { return startSweep(at: point) }
        guard tool == .brush else { return choose(at: point, erasing: !erases) }
        note = nil
        remember()
        isAutomatic = false
        last = point
        stroke(from: point, to: point, erasing: !erases)
        changed?()
    }

    override func rightMouseDragged(with event: NSEvent) {
        if goOnSweeping(event) { return }
        guard isReady, tool == .brush, let from = last else { return }
        let point = convert(event.locationInWindow, from: nil)
        stroke(from: from, to: point, erasing: !erases)
        last = point
        moveCursor(to: point)
    }

    override func rightMouseUp(with event: NSEvent) { last = nil; endSweep() }

    private func startSweep(at point: CGPoint) {
        guard sweeps < Self.mostSweeps else { return }
        note = nil
        sweep(to: point)
        changed?()
    }

    /// The mouse moves with the button down, while sweeping for hair.
    private func goOnSweeping(_ event: NSEvent) -> Bool {
        guard isReady, tool == .hair, !sweep.isEmpty else { return false }
        let point = convert(event.locationInWindow, from: nil)
        sweep(to: point)
        moveCursor(to: point)
        return true
    }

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
        guard let point, isReady, tool == .brush || tool == .hair else { cursor.isHidden = true; return }
        let size = brush * fitFrame.width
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

    /// A sweep with the hair brush along these places.
    func sweepForTest(_ points: [CGPoint]) {
        let whole = pictureFrame
        tool = .hair
        for (index, p) in points.enumerated() {
            let place = CGPoint(x: whole.minX + p.x * whole.width, y: whole.minY + p.y * whole.height)
            if index == 0 { startSweep(at: place) } else if !sweep.isEmpty { sweep(to: place) }
        }
        endSweep()
    }

    func clickForTest(at point: CGPoint, erasing: Bool) {
        let whole = pictureFrame
        choose(at: CGPoint(x: whole.minX + point.x * whole.width, y: whole.minY + point.y * whole.height), erasing: erasing)
    }

    /// The part of the picture that is on the screen, 0...1.
    var shownForTest: CGRect {
        let whole = pictureFrame, shown = screenFrame
        return CGRect(x: (shown.minX - whole.minX) / whole.width, y: (shown.minY - whole.minY) / whole.height, width: shown.width / whole.width, height: shown.height / whole.height)
    }
    var toolsReadyForTest: Bool { pixels != nil && objectsLooked }
    var busyForTest: Int { busy }

    /// How much is in front there, 0...1.
    func coverage(at point: CGPoint) -> CGFloat {
        guard let mask, let data = mask.data else { return 0 }
        let x = min(max(Int(point.x * CGFloat(mask.width)), 0), mask.width - 1)
        // Rows are stored from the top.
        let y = min(max(mask.height - 1 - Int(point.y * CGFloat(mask.height)), 0), mask.height - 1)
        return CGFloat(data.load(fromByteOffset: y * mask.bytesPerRow + x, as: UInt8.self)) / 255
    }
}
