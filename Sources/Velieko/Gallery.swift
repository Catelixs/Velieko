import AppKit
import AVFoundation

/// Pictures of videos, made once and kept in memory.
enum VideoThumbnails {
    private static let cache = NSCache<NSString, CGImage>()

    static func load(_ item: VideoItem, _ completion: @escaping (CGImage) -> Void) {
        let key = "\(item.path)|\(Int(item.trimStart))" as NSString
        if let image = cache.object(forKey: key) { return completion(image) }
        if item.isPhoto {
            DispatchQueue.global(qos: .userInitiated).async {
                guard let image = TemplateImages.picture(URL(fileURLWithPath: item.path), pixels: 480) else { return }
                DispatchQueue.main.async {
                    cache.setObject(image, forKey: key)
                    completion(image)
                }
            }
            return
        }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: item.path)))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        // Many videos fade in from black, so look a little further.
        let time = CMTime(seconds: item.trimStart + 1, preferredTimescale: 600)
        generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: time), NSValue(time: .zero)]) { _, image, _, _, _ in
            guard let image else { return }
            DispatchQueue.main.async {
                if cache.object(forKey: key) == nil {
                    cache.setObject(image, forKey: key)
                    completion(image)
                }
            }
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

    static let labelHeight: CGFloat = 24
    let content: Content
    var onClick: ((WallpaperCardView) -> Void)?
    /// Only your own videos and photos can be removed: with the bin on the
    /// picture or with a right click.
    var onRemove: (() -> Void)?
    private let bin = NSImageView(image: NSImage(systemSymbolName: "trash.fill", accessibilityDescription: nil) ?? NSImage())
    private var isHovered = false { didSet { refreshBin() } }
    var isSelected = false { didSet { refreshAppearance(); refreshBin() } }
    /// Where this wallpaper is shown now, as little symbols on the picture.
    var places: [Place] = [] {
        didSet {
            guard places != oldValue else { return }
            badge.subviews.forEach { $0.removeFromSuperview() }
            var symbols: [String] = []
            for place in places where !symbols.contains(place.symbol) { symbols.append(place.symbol) }
            for (index, symbol) in symbols.enumerated() {
                let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
                icon.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
                icon.contentTintColor = .white
                icon.frame = NSRect(x: 5 + CGFloat(index) * 20, y: 1, width: 18, height: 16)
                badge.addSubview(icon)
            }
            badge.setFrameSize(NSSize(width: CGFloat(symbols.count) * 20 + 8, height: 18))
            badge.isHidden = symbols.isEmpty
            let names = places.map(\.label).joined(separator: ", ")
            toolTip = names.isEmpty ? title : "\(title) · \(names)"
            setAccessibilityLabel(toolTip)
        }
    }

    private let picture = NSView()
    private let label: NSTextField
    private let badge = NSView()
    private let title: String

    init(_ content: Content, title: String) {
        self.content = content
        self.title = title
        label = Form.text(title, size: 12)
        super.init(frame: .zero)
        toolTip = title
        picture.wantsLayer = true
        picture.layer?.cornerRadius = 10
        picture.layer?.masksToBounds = true
        picture.layer?.contentsGravity = .resizeAspectFill
        label.alignment = .center
        addSubview(picture)
        addSubview(label)
        if content == .add {
            let plus = NSImageView(image: NSImage(systemSymbolName: "plus", accessibilityDescription: nil) ?? NSImage())
            plus.symbolConfiguration = .init(pointSize: 22, weight: .regular)
            plus.contentTintColor = .secondaryLabelColor
            plus.frame = .zero // grows with the picture, so it stays in the middle
            plus.autoresizingMask = [.width, .height]
            picture.addSubview(plus)
        }
        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
        badge.layer?.cornerRadius = 9
        badge.isHidden = true
        addSubview(badge)
        bin.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
        bin.contentTintColor = .white
        bin.wantsLayer = true
        bin.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
        bin.layer?.cornerRadius = 12
        bin.isHidden = true
        addSubview(bin)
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
        label.frame = NSRect(x: 2, y: 2, width: bounds.width - 4, height: 17)
        bin.frame = NSRect(x: bounds.width - 31, y: bounds.height - 31, width: 24, height: 24)
        badge.setFrameOrigin(NSPoint(x: 7, y: bounds.height - 25))
    }

    // Clicks belong to the card, not to its text or to moving the window.
    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if !bin.isHidden, bin.frame.contains(convert(event.locationInWindow, from: nil)) { onRemove?() } else { onClick?(self) }
    }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func menu(for event: NSEvent) -> NSMenu? {
        guard onRemove != nil else { return nil }
        let menu = NSMenu()
        menu.addItem(withTitle: L("Remove…"), action: #selector(removeFromMenu), keyEquivalent: "").target = self
        return menu
    }
    @objc private func removeFromMenu() { onRemove?() }
    private func refreshBin() { bin.isHidden = onRemove == nil || !(isHovered || isSelected) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func accessibilityPerformPress() -> Bool { onClick?(self); return true }
    override func viewDidChangeEffectiveAppearance() { refreshAppearance() }

    func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            picture.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
            picture.layer?.borderWidth = isSelected ? 3 : 1
            picture.layer?.borderColor = (isSelected ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(0.12)).cgColor
        }
        label.font = .systemFont(ofSize: 12, weight: isSelected ? .semibold : .regular)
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
        let gap: CGFloat = 14, side: CGFloat = 20
        let columns = max(2, floor((width - side * 2 + gap) / (138 + gap)))
        let card = floor((width - side * 2 - gap * (columns - 1)) / columns)
        let height = floor(card * 9 / 16) + WallpaperCardView.labelHeight
        var y: CGFloat = 0
        for section in sections {
            section.header.frame = NSRect(x: side, y: y, width: width - side * 2, height: 28)
            y += 34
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
