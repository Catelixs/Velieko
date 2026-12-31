import AppKit

/// Live preview of the chosen wallpaper, exactly as it will look and sound on
/// the desktop. Stands still while nobody can see it.
final class WallpaperPreviewView: NSView {
    private(set) var content: NSView?
    private let placeholder = NSTextField(labelWithString: "")
    private var shownKey = ""
    private var shownSource = ""
    private var pendingUpdate: Timer?

    var isActive = true {
        didSet { if isActive != oldValue { (content as? PausableWallpaper)?.setPaused(!isActive) } }
    }

    /// With the window closed there is nothing to show, so the video is let go:
    /// a player that stands still keeps its pictures in memory.
    var isNeeded = false {
        didSet {
            guard isNeeded != oldValue else { return }
            if isNeeded {
                if let last { show(last.shown, audible: last.audible) }
            } else {
                pendingUpdate?.invalidate()
                (content as? PausableWallpaper)?.setPaused(true)
                content?.removeFromSuperview()
                content = nil
                ownDesktop = nil // set again by the next refresh
                shownKey = ""
                shownSource = ""
            }
        }
    }
    /// The clock or the date was dragged to another place.
    var onMoveClock: ((_ edit: @escaping (inout ClockStyle) -> Void) -> Void)?
    private var clock = ClockStyle()
    /// The wallpaper itself was dragged or pinched.
    var onFit: ((WallpaperFit) -> Void)?
    private var pull: CGPoint?
    /// The wallpaper, when there is something to zoom and move.
    private var fitting: (view: FittingWallpaper, picture: CGFloat)? {
        guard onFit != nil, last?.shown.canFit == true, !showsOwnDesktop, let view = content as? FittingWallpaper, let picture = view.pictureShape else { return nil }
        return (view, picture)
    }

    override func magnify(with event: NSEvent) {
        guard let now = fitting?.view.fit else { return }
        onFit?(WallpaperFit(zoom: now.zoom * (1 + event.magnification), x: now.x, y: now.y))
    }
    private var grip: (offset: CGPoint, isDate: Bool)?

    func show(clock style: ClockStyle) {
        clock = style
        (content as? ClockWallpaper)?.show(clock: style)
        window?.invalidateCursorRects(for: self)
    }

    /// The clock as it is in the preview now.
    var face: ClockFace? { clock.isOn ? (content as? ClockWallpaper)?.clock : nil }
    private var clockFrames: [CGRect] { face.map { [$0.digitsFrame, $0.lineFrame].compactMap { $0 }.filter { $0.width > 0 } } ?? [] }

    // Dragging the clock moves the clock, everywhere else it moves the window.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { clockFrames.forEach { addCursorRect($0.intersection(bounds), cursor: .openHand) } }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        // The date comes loose by dragging it; the digits stay where they are.
        if let face, let line = face.lineFrame, line.insetBy(dx: -4, dy: -2).contains(point) {
            grip = (CGPoint(x: point.x - line.midX, y: point.y - line.midY), true)
        } else if let frame = face?.digitsFrame, frame.insetBy(dx: -6, dy: -6).contains(point) {
            // With the date on top the middle of the whole is somewhere else.
            let whole = clock.datePlace == .own ? frame : face!.layer.frame
            grip = (CGPoint(x: point.x - whole.midX, y: point.y - whole.midY), false)
        } else if let (view, picture) = fitting, view.fit.moved(by: CGSize(width: 1000, height: 1000), picture: picture, on: bounds.size) != view.fit
                    || view.fit.moved(by: CGSize(width: -1000, height: -1000), picture: picture, on: bounds.size) != view.fit {
            pull = point
            NSCursor.closedHand.push()
        } else {
            window?.performDrag(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if let pull, let (view, picture) = fitting {
            let point = convert(event.locationInWindow, from: nil)
            self.pull = point
            onFit?(view.fit.moved(by: CGSize(width: point.x - pull.x, height: point.y - pull.y), picture: picture, on: bounds.size))
            return
        }
        guard let grip, let face, bounds.width > 0, bounds.height > 0 else { return }
        let point = convert(event.locationInWindow, from: nil), aim = CGPoint(x: point.x - grip.offset.x, y: point.y - grip.offset.y)
        let near: CGFloat = 7, digits = face.digitsFrame
        /// The middle is easy to find; a thin line tells that it is there.
        func snap(_ value: CGFloat, _ spots: [CGFloat]) -> (value: CGFloat, spot: CGFloat?) {
            let spot = spots.min { abs($0 - value) < abs($1 - value) }.flatMap { abs($0 - value) < near ? $0 : nil }
            return (spot ?? value, spot)
        }
        /// Never further than where it is shown.
        func inside(_ value: CGFloat, _ length: CGFloat, _ whole: CGFloat) -> Double { Double(length >= whole ? 0.5 : min(max(value, length / 2), whole - length / 2) / whole) }

        guard grip.isDate, let line = face.lineFrame else {
            let x = snap(aim.x, [bounds.midX]), y = snap(aim.y, [bounds.midY]), size = face.layer.frame.size
            showGuides(x: x.spot, y: y.spot)
            onMoveClock? { [bounds] in ($0.x, $0.y) = (inside(x.value, size.width, bounds.width), inside(y.value, size.height, bounds.height)) }
            return
        }
        // Close to its usual place it sticks to the clock again.
        for place in [ClockStyle.DatePlace.above, .below] {
            guard let spot = face.lineSpot(place), abs(spot.x - aim.x) < near * 1.5, abs(spot.y - aim.y) < near else { continue }
            showGuides(x: digits.midX, y: nil)
            let new = face.putting(place)
            onMoveClock? { $0 = new }
            return
        }
        let x = snap(aim.x, [bounds.midX, digits.midX]), y = snap(aim.y, [bounds.midY, digits.midY]), loose = face.putting(.own)
        showGuides(x: x.spot, y: y.spot)
        onMoveClock? { [bounds] style in
            style = loose
            (style.dateX, style.dateY) = (inside(x.value, line.width, bounds.width), inside(y.value, line.height, bounds.height))
        }
    }

    override func mouseUp(with event: NSEvent) {
        grip = nil
        if pull != nil { NSCursor.pop() }
        pull = nil
        showGuides(x: nil, y: nil)
    }

    private let guides = [CALayer(), CALayer()]
    private func showGuides(x: CGFloat?, y: CGFloat?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for guide in guides {
            if guide.superlayer == nil { layer?.addSublayer(guide) }
            guide.zPosition = 10
            guide.backgroundColor = Look.accent.cgColor
        }
        guides[0].frame = x.map { CGRect(x: $0 - 0.5, y: 0, width: 1, height: bounds.height) } ?? .zero
        guides[1].frame = y.map { CGRect(x: 0, y: $0 - 0.5, width: bounds.width, height: 1) } ?? .zero
        CATransaction.commit()
    }
    #if DEBUG
    var guidesForTest: Int { guides.filter { $0.frame.width > 0 }.count }
    #endif

    private var last: (shown: WallpaperSettings.Content, audible: Bool)?

    /// The user's own desktop picture, over the wallpaper while Velieko is off on the desktop.
    private let ownView = NSView()
    private let ownLabel = NSTextField(labelWithString: "")
    private let ownPill = NSView()
    var ownDesktop: NSImage? {
        didSet {
            guard ownDesktop !== oldValue else { return }
            showInstead()
        }
    }
    /// Nothing is chosen for this place: what to say instead of a wallpaper.
    var empty: String? {
        didSet { if empty != oldValue { showInstead() } }
    }
    var showsOwnDesktop: Bool { !ownView.isHidden }

    private func showInstead() {
        ownLabel.stringValue = empty ?? L("Your own desktop, as it is now")
        ownView.layer?.contents = empty == nil ? ownDesktop : nil
        ownView.layer?.backgroundColor = empty == nil ? nil : NSColor(white: 0.17, alpha: 1).cgColor
        ownView.isHidden = ownDesktop == nil && empty == nil
        needsLayout = true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.black.cgColor
        placeholder.textColor = NSColor.white.withAlphaComponent(0.7)
        placeholder.alignment = .center
        addSubview(placeholder)
        ownView.wantsLayer = true
        ownView.layer?.contentsGravity = .resizeAspectFill
        ownView.layer?.masksToBounds = true
        ownView.isHidden = true
        ownLabel.stringValue = L("Your own desktop, as it is now")
        ownLabel.font = .systemFont(ofSize: 12, weight: .medium)
        ownLabel.textColor = .white
        ownPill.wantsLayer = true
        ownPill.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        ownPill.layer?.cornerRadius = 7
        ownPill.addSubview(ownLabel)
        ownView.addSubview(ownPill)
        addSubview(ownView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        content?.frame = bounds
        ownView.frame = bounds
        let size = ownLabel.intrinsicContentSize
        ownPill.frame = NSRect(x: 12, y: 12, width: ceil(size.width) + 24, height: ceil(size.height) + 8)
        if empty != nil { ownPill.setFrameOrigin(NSPoint(x: ((bounds.width - ownPill.frame.width) / 2).rounded(), y: ((bounds.height - ownPill.frame.height) / 2).rounded())) }
        ownLabel.frame = NSRect(x: 10, y: 4, width: ceil(size.width) + 4, height: ceil(size.height))
        placeholder.frame = NSRect(x: 0, y: (bounds.height - 20) / 2, width: bounds.width, height: 20)
    }

    func show(_ shown: WallpaperSettings.Content, audible: Bool) {
        last = (shown, audible)
        guard isNeeded else { return }
        let video = shown.video
        let source = video.map { $0.id.uuidString + $0.path } ?? shown.templateID
        let key = video.map { "\(source)|\($0.trimStart)|\($0.trimEnd)|\($0.effect)|\($0.amount)|\($0.zooms)|\($0.depth)|\($0.followsFigure)" } ?? source
        let update = { [weak self] in
            guard let self else { return }
            if key != self.shownKey {
                self.shownKey = key
                self.shownSource = source
                self.rebuild(shown)
            }
            (self.content as? FittingWallpaper)?.fit = shown.fit
            if let video {
                (self.content as? VideoWallpaperView)?.update(muted: !audible, volume: video.volume, speed: video.speed)
            }
        }
        pendingUpdate?.invalidate()
        if source == shownSource, key != shownKey, video != nil {
            // A slider is being dragged: start again when it rests.
            let timer = Timer(timeInterval: 0.3, repeats: false) { _ in update() }
            RunLoop.main.add(timer, forMode: .common)
            pendingUpdate = timer
        } else {
            update()
        }
    }

    private func rebuild(_ shown: WallpaperSettings.Content) {
        (content as? PausableWallpaper)?.setPaused(true)
        content?.removeFromSuperview()
        content = nil
        placeholder.stringValue = ""
        let view: NSView
        if let video = shown.movie {
            view = VideoWallpaperView(
                fileURL: URL(fileURLWithPath: video.path), trimStart: video.trimStart, trimEnd: video.trimEnd,
                muted: true, volume: video.volume, speed: video.speed, fit: shown.fit, followsFigure: video.followsFigure, frame: bounds
            )
        } else if let item = shown.video, !item.fileExists {
            placeholder.stringValue = L("File not found")
            return
        } else {
            view = WallpaperView(frame: bounds, template: shown.drawn)
        }
        (view as? PausableWallpaper)?.setPaused(!isActive)
        addSubview(view, positioned: .below, relativeTo: ownView)
        content = view
        (view as? ClockWallpaper)?.show(clock: clock)
    }
}
