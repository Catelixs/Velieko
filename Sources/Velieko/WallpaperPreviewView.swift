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
    /// The clock was dragged to another place.
    var onMoveClock: ((_ x: Double, _ y: Double) -> Void)?
    private var clock = ClockStyle()
    private var grip: CGPoint?

    func show(clock style: ClockStyle) {
        clock = style
        (content as? ClockWallpaper)?.show(clock: style)
        window?.invalidateCursorRects(for: self)
    }

    private var clockFrame: CGRect? {
        guard clock.isOn, let frame = (content as? ClockWallpaper)?.clock.layer.frame, frame.width > 0 else { return nil }
        return frame
    }

    // Dragging the clock moves the clock, everywhere else it moves the window.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { if let clockFrame { addCursorRect(clockFrame.intersection(bounds), cursor: .openHand) } }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let frame = clockFrame, frame.insetBy(dx: -6, dy: -6).contains(point) else { window?.performDrag(with: event); return }
        grip = CGPoint(x: point.x - frame.midX, y: point.y - frame.midY)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let grip, bounds.width > 0, bounds.height > 0 else { return }
        let point = convert(event.locationInWindow, from: nil)
        func part(_ value: CGFloat, _ whole: CGFloat) -> Double {
            let part = Double(min(max(value / whole, 0), 1))
            return abs(part - 0.5) < 0.015 ? 0.5 : part // the middle is easy to find
        }
        onMoveClock?(part(point.x - grip.x, bounds.width), part(point.y - grip.y, bounds.height))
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
