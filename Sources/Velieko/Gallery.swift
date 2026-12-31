import AppKit
import AVFoundation

/// Pictures of videos, made once and kept in memory.
enum VideoThumbnails {
    private static let cache = NSCache<NSString, CGImage>()
    /// Everyone who asked for a picture that is still being made.
    private static var waiting: [NSString: [(show: (CGImage) -> Void, fail: (() -> Void)?)]] = [:]

    /// On the main thread. Without a picture only `failed` is called.
    static func load(_ item: VideoItem, failed: (() -> Void)? = nil, _ completion: @escaping (CGImage) -> Void) {
        let key = "\(item.path)|\(Int(item.trimStart))" as NSString
        if let image = cache.object(forKey: key) { return completion(image) }
        waiting[key, default: []].append((completion, failed))
        guard waiting[key]?.count == 1 else { return }
        func finish(_ image: CGImage?) {
            DispatchQueue.main.async {
                if let image { cache.setObject(image, forKey: key) }
                let all = waiting.removeValue(forKey: key) ?? []
                all.forEach { one in if let image { one.show(image) } else { one.fail?() } }
            }
        }
        if item.isPhoto {
            DispatchQueue.global(qos: .userInitiated).async {
                finish(TemplateImages.picture(URL(fileURLWithPath: item.path), pixels: 480))
            }
            return
        }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: item.path)))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        // Many videos fade in from black, so look a little further.
        let times = [item.trimStart + 1, 0].map { NSValue(time: CMTime(seconds: $0, preferredTimescale: 600)) }
        var left = times.count, found = false // only used on the generator's own queue
        generator.generateCGImagesAsynchronously(forTimes: times) { _, image, _, _, _ in
            left -= 1
            guard !found, image != nil || left == 0 else { return }
            found = true
            finish(image)
        }
    }
}

/// Picture with a name below it: a video, a template or the "add" card.
final class WallpaperCardView: NSView {
    enum Content: Equatable { case video(UUID), template(String), add }

    /// As in `WallpaperSettings.Choice`.
    var choice: String? {
        switch content {
        case .video(let id): return id.uuidString
        case .template(let id): return WallpaperSettings.Choice.template(id)
        case .add: return nil
        }
    }

    static var labelHeight: CGFloat { Look.ui.showsNames ? 24 : 6 }
    let content: Content
    var onClick: ((WallpaperCardView) -> Void)?
    /// Only your own videos and photos can be removed: with the bin on the
    /// picture or with a right click.
    var onRemove: (() -> Void)?
    /// What a right click offers, asked at that moment.
    var makeMenu: (() -> NSMenu)?
    private let bin = NSImageView(image: NSImage(systemSymbolName: "trash.fill", accessibilityDescription: nil) ?? NSImage())
    /// Whether it takes turns on the desktop; nil while nothing does.
    var takesTurns: Bool? {
        didSet {
            // Set for every card at each refresh: finding the picture again costs much with many wallpapers.
            guard takesTurns != oldValue else { return }
            tick.isHidden = takesTurns == nil
            tick.image = NSImage(systemSymbolName: takesTurns == true ? "checkmark.circle.fill" : "circle", accessibilityDescription: nil)
            picture.alphaValue = takesTurns == false ? 0.45 : 1
        }
    }
    var onTurns: ((Bool) -> Void)?
    private let tick = NSImageView()
    private static var tickStyle: NSImage.SymbolConfiguration {
        .init(pointSize: 17, weight: .semibold).applying(.init(paletteColors: [Look.onAccent, Look.accent]))
    }
    private var isHovered = false { didSet { refreshBin() } }
    var isSelected = false { didSet { refreshAppearance(); refreshBin() } }
    private let picture = NSView()
    /// Around the chosen one, with a little air in between.
    private let ring = CALayer()
    private let label: NSTextField

    init(_ content: Content, title: String) {
        self.content = content
        label = Form.text(title, size: 12)
        super.init(frame: .zero)
        toolTip = title
        picture.wantsLayer = true
        picture.layer?.cornerRadius = 10
        picture.layer?.masksToBounds = true
        picture.layer?.contentsGravity = .resizeAspectFill
        label.alignment = content == .add ? .center : .left
        wantsLayer = true
        ring.borderWidth = 2.5
        clipsToBounds = false // the ring goes around it
        layer?.addSublayer(ring)
        addSubview(picture)
        addSubview(label)
        if content == .add {
            let plus = NSImageView(image: NSImage(systemSymbolName: "plus", accessibilityDescription: nil) ?? NSImage())
            plus.symbolConfiguration = .init(pointSize: 22, weight: .regular)
            plus.contentTintColor = .quiet
            plus.frame = .zero // grows with the picture, so it stays in the middle
            plus.autoresizingMask = [.width, .height]
            picture.addSubview(plus)
        }
        bin.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
        bin.contentTintColor = .white
        bin.wantsLayer = true
        bin.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
        bin.layer?.cornerRadius = 12
        bin.isHidden = true
        addSubview(bin)
        tick.wantsLayer = true
        tick.shadow = NSShadow()
        tick.layer?.shadowOpacity = 0.6
        tick.layer?.shadowRadius = 3
        tick.layer?.shadowOffset = .zero
        tick.isHidden = true
        addSubview(tick)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setPicture(_ image: CGImage?) { picture.layer?.contents = image }
    var hasPicture: Bool { picture.layer?.contents != nil }

    override func layout() {
        super.layout()
        picture.frame = NSRect(x: 0, y: Self.labelHeight, width: bounds.width, height: bounds.height - Self.labelHeight)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.frame = picture.frame.insetBy(dx: -4.5, dy: -4.5)
        CATransaction.commit()
        label.frame = NSRect(x: content == .add ? 2 : -2, y: 2, width: bounds.width - (content == .add ? 4 : 0), height: 17)
        bin.frame = NSRect(x: bounds.width - 31, y: bounds.height - 31, width: 24, height: 24)
        tick.frame = NSRect(x: bounds.width - 32, y: Self.labelHeight + 6, width: 26, height: 26)
    }

    // Clicks belong to the card, not to its text or to moving the window.
    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !bin.isHidden, bin.frame.contains(point) {
            onRemove?()
        } else if let takesTurns, tick.frame.insetBy(dx: -6, dy: -6).contains(point) {
            onTurns?(!takesTurns)
        } else {
            onClick?(self)
        }
    }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = makeMenu?() else { return nil }
        return menu.items.isEmpty ? nil : menu
    }
    private func refreshBin() { bin.isHidden = onRemove == nil || !(isHovered || isSelected) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func accessibilityPerformPress() -> Bool { onClick?(self); return true }
    override func accessibilityPerformShowMenu() -> Bool {
        guard let menu = makeMenu?(), !menu.items.isEmpty else { return false }
        return menu.popUp(positioning: nil, at: NSPoint(x: bounds.midX, y: bounds.midY), in: self)
    }
    override func viewDidChangeEffectiveAppearance() { refreshAppearance() }

    func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            picture.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
            ring.borderColor = Look.accent.cgColor
        }
        ring.isHidden = !isSelected
        label.font = Look.font(12, isSelected ? .semibold : .regular)
        label.isHidden = !Look.ui.showsNames
        picture.layer?.cornerRadius = Look.corner(0.75)
        ring.cornerRadius = Look.corner(0.75) + 4.5
        tick.symbolConfiguration = Self.tickStyle
        needsLayout = true
        setAccessibilityValue(isSelected ? 1 : 0)
    }
}

/// Headings with cards below them; the number of columns follows the width.
final class GalleryView: NSScrollView {
    private struct Section { let header: NSView; let cards: [WallpaperCardView] }
    private var sections: [Section] = []
    private let document = FlippedView()
    var cards: [WallpaperCardView] { sections.flatMap(\.cards) }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        documentView = document
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ new: [(header: NSView, cards: [WallpaperCardView])]) {
        document.subviews.forEach { $0.removeFromSuperview() }
        sections = new.map { Section(header: $0.header, cards: $0.cards) }
        for section in sections {
            section.header.translatesAutoresizingMaskIntoConstraints = true
            document.addSubview(section.header)
            section.cards.forEach { document.addSubview($0) }
        }
        tile()
    }

    override func tile() {
        super.tile()
        let width = contentSize.width
        guard width > 0 else { return }
        let gap: CGFloat = 14, side: CGFloat = 24
        let columns = max(1, floor((width - side * 2 + gap) / (Look.ui.pictures + gap)))
        let card = floor((width - side * 2 - gap * (columns - 1)) / columns)
        let height = floor(card * 9 / 16) + WallpaperCardView.labelHeight
        var y: CGFloat = 0
        for section in sections {
            section.header.frame = NSRect(x: side, y: y, width: width - side * 2, height: 28)
            y += 36
            for (index, view) in section.cards.enumerated() {
                let column = CGFloat(index % Int(columns)), row = CGFloat(index / Int(columns))
                view.frame = NSRect(x: side + column * (card + gap), y: y + row * (height + 8), width: card, height: height)
            }
            y += ceil(CGFloat(section.cards.count) / columns) * (height + 8) + 6
        }
        let size = NSSize(width: width, height: y)
        if document.frame.size != size { document.setFrameSize(size) }
    }
}

/// A menu item that does something right away, without a selector of its own.
final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(act), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// After the menu has closed: a sheet or a new gallery during it would get in its way.
    @objc private func act() { DispatchQueue.main.async(execute: run) }
}
