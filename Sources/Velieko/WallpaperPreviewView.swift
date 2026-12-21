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
                shownKey = ""
                shownSource = ""
            }
        }
    }
    /// The clock or the date was dragged to another place.
    var onMoveClock: ((_ edit: @escaping (inout ClockStyle) -> Void) -> Void)?
    private var clock = ClockStyle()
    private var grip: (offset: CGPoint, isDate: Bool)?

    func show(clock style: ClockStyle) {
        clock = style
        (content as? ClockWallpaper)?.show(clock: style)
        window?.invalidateCursorRects(for: self)
    }

    private var face: ClockFace? { clock.isOn ? (content as? ClockWallpaper)?.clock : nil }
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
        } else {
            window?.performDrag(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let grip, bounds.width > 0, bounds.height > 0 else { return }
        let point = convert(event.locationInWindow, from: nil)
        func part(_ value: CGFloat, _ whole: CGFloat) -> Double {
            let part = Double(min(max(value / whole, 0), 1))
            return abs(part - 0.5) < 0.015 ? 0.5 : part // the middle is easy to find
        }
        let x = part(point.x - grip.offset.x, bounds.width), y = part(point.y - grip.offset.y, bounds.height)
        guard grip.isDate else { onMoveClock? { ($0.x, $0.y) = (x, y) }; return }
        let digits = face.map { CGPoint(x: $0.digitsFrame.midX / bounds.width, y: $0.digitsFrame.midY / bounds.height) }
        onMoveClock? { style in
            if style.datePlace != .own, let digits { (style.datePlace, style.x, style.y) = (.own, digits.x, digits.y) }
            (style.dateX, style.dateY) = (x, y)
        }
    }

    override func mouseUp(with event: NSEvent) { grip = nil }

    private var last: (shown: WallpaperSettings.Content, audible: Bool)?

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
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        content?.frame = bounds
        placeholder.frame = NSRect(x: 0, y: (bounds.height - 20) / 2, width: bounds.width, height: 20)
    }

    func show(_ shown: WallpaperSettings.Content, audible: Bool) {
        last = (shown, audible)
        guard isNeeded else { return }
        let video = shown.video
        let source = video.map { $0.id.uuidString + $0.path } ?? shown.templateID
        let key = video.map { "\(source)|\($0.trimStart)|\($0.trimEnd)|\($0.effect)|\($0.amount)|\($0.zooms)|\($0.depth)" } ?? source
        let update = { [weak self] in
            guard let self else { return }
            if key != self.shownKey {
                self.shownKey = key
                self.shownSource = source
                self.rebuild(shown)
            }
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
                muted: true, volume: video.volume, speed: video.speed, frame: bounds
            )
        } else if let item = shown.video, !item.fileExists {
            placeholder.stringValue = L("File not found")
            return
        } else {
            view = WallpaperView(frame: bounds, template: shown.drawn)
        }
        (view as? PausableWallpaper)?.setPaused(!isActive)
        addSubview(view)
        content = view
        (view as? ClockWallpaper)?.show(clock: clock)
    }
}
