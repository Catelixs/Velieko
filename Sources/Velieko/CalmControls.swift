import AppKit
import SwiftUI

/// The button shapes of the family's calm look in AppKit; `NuvikoStyle.swift` has the same for SwiftUI.
/// Clicks, keyboard and VoiceOver stay those of macOS, only the drawing is ours.
typealias Local = SwiftUI.State

extension NSColor {
    /// Explanations: readable on every theme, unlike the grey of macOS.
    static var quiet: NSColor { FamilyColour.quiet }
    static var notice: NSColor { FamilyColour.notice }
    /// A soft area in the colour of the text.
    static func ink(_ part: CGFloat) -> NSColor { labelColor.withAlphaComponent(part) }
    /// The chosen one of a few, on top of a soft area.
    static let chosen = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.14) : .white }
}

/// Something that takes its colours from the look; the window tells it when that changes.
protocol LookFollower: NSView { func refreshAppearance() }

/// A pill. Quiet by itself; `isMain` is for the one thing to do at that spot.
/// Turned on and off (`pushOnPushOff`), it is in colour while it is on.
class PillButton: NSButton, LookFollower {
    var isMain = false { didSet { refreshAppearance() } }
    /// `isBordered = false` leaves only the picture or the words.
    private var hasPill = true
    private var isHovered = false { didSet { refreshAppearance() } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        super.isBordered = false
        wantsLayer = true
        imageHugsTitle = true
        (cell as? NSButtonCell)?.highlightsBy = .contentsCellMask
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isBordered: Bool {
        get { hasPill }
        set { hasPill = newValue; invalidateIntrinsicContentSize(); refreshAppearance() }
    }
    override var isEnabled: Bool { didSet { refreshAppearance() } }
    override var state: NSControl.StateValue { didSet { refreshAppearance() } }
    override var controlSize: NSControl.ControlSize { didSet { invalidateIntrinsicContentSize(); refreshAppearance() } }
    override var mouseDownCanMoveWindow: Bool { false }

    private var height: CGFloat { controlSize == .small || controlSize == .mini ? 22 : controlSize == .large ? 32 : 26 }
    override var intrinsicContentSize: NSSize {
        let size = super.intrinsicContentSize
        guard hasPill else { return size }
        let side: CGFloat = controlSize == .small || controlSize == .mini ? 9 : controlSize == .large ? 17 : 13
        return NSSize(width: ceil(size.width) + side * 2, height: height)
    }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refreshAppearance() }
    override func layout() { super.layout(); layer?.cornerRadius = bounds.height / 2 }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill() }
    override var focusRingMaskBounds: NSRect { bounds }

    func refreshAppearance() {
        guard hasPill else { layer?.backgroundColor = nil; return }
        let isOn = isMain && isEnabled || state == .on
        contentTintColor = isOn ? Look.onAccent : .labelColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = (isOn ? Look.accent : NSColor.ink(isHovered && isEnabled ? 0.14 : 0.085)).cgColor
            layer?.borderWidth = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 1 : 0
            layer?.borderColor = NSColor.ink(0.7).cgColor
        }
        layer?.opacity = isEnabled ? 1 : 0.5
    }
}

/// Exactly as large as asked for: macOS keeps room around its own buttons.
final class RoundButton: NSButton {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
}

/// A few choices next to each other, one of them on a light spot.
final class SegmentBar: NSSegmentedControl, LookFollower {
    convenience init(_ labels: [String], small: Bool = false) {
        self.init(frame: .zero)
        segmentCount = labels.count
        trackingMode = .selectOne
        controlSize = small ? .small : .regular
        font = Look.font(small ? 11 : 12, .semibold)
        for (index, label) in labels.enumerated() { setLabel(label, forSegment: index) }
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.init(240), for: .horizontal) // the words next to it go first, and the window never gets wider
    }

    private var padding: CGFloat { controlSize == .small ? 9 : 13 }
    private func label(_ index: Int, _ colour: NSColor) -> NSAttributedString {
        let middle = NSMutableParagraphStyle()
        middle.alignment = .center
        middle.lineBreakMode = .byTruncatingTail
        return NSAttributedString(string: label(forSegment: index) ?? "", attributes: [.font: font ?? Look.font(12, .semibold), .foregroundColor: colour, .paragraphStyle: middle])
    }
    override var intrinsicContentSize: NSSize {
        let widest = (0..<segmentCount).map { ceil(label($0, .labelColor).size().width) }.max() ?? 0
        return NSSize(width: (widest + padding * 2) * CGFloat(segmentCount) + 6, height: controlSize == .small ? 24 : 28)
    }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override var mouseDownCanMoveWindow: Bool { false }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        subviews.forEach { $0.alphaValue = 0 } // the drawing of macOS
    }

    private func spot(_ index: Int) -> NSRect {
        let wide = (bounds.width - 6) / CGFloat(max(segmentCount, 1))
        return NSRect(x: 3 + wide * CGFloat(index), y: 3, width: wide, height: bounds.height - 6)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard isEnabled, let index = (0..<segmentCount).first(where: { point.x < spot($0).maxX }), isEnabled(forSegment: index) else { return }
        selectedSegment = index
        needsDisplay = true
        sendAction(action, to: target)
    }

    override func draw(_ dirtyRect: NSRect) {
        let round = Look.corner(0.72)
        func fill(_ area: NSRect, _ radius: CGFloat, _ colour: NSColor) {
            colour.setFill()
            NSBezierPath(roundedRect: area, xRadius: min(radius, area.height / 2), yRadius: min(radius, area.height / 2)).fill()
        }
        fill(bounds, round, .ink(0.085))
        for index in 0..<segmentCount {
            let area = spot(index), isOn = index == selectedSegment
            if isOn { fill(area, max(round - 3, 0), .chosen) }
            let text = label(index, isOn ? Look.accentInk(self) : .labelColor), size = text.size()
            text.draw(in: NSRect(x: area.minX + 3, y: area.midY - ceil(size.height) / 2, width: area.width - 6, height: ceil(size.height)))
        }
    }

    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: Look.corner(0.72), yRadius: Look.corner(0.72)).fill() }
    override var focusRingMaskBounds: NSRect { bounds }
    func refreshAppearance() { needsDisplay = true }
}

/// Where you are in the window, one below the other.
final class Sidebar: NSView, LookFollower {
    static let width: CGFloat = 172
    var fill = NSColor.clear { didSet { needsDisplay = true } }
    /// Runs out towards the page, so stars and snow do not suddenly change at a line.
    var fades = false { didSet { needsDisplay = true } }
    private var items: [SidebarButton] = []
    private let beta = NSView()

    init(_ tabs: [SettingsWindowController.Tab], choose: @escaping (SettingsWindowController.Tab) -> Void, search: @escaping () -> Void) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        items = tabs.map { tab in SidebarButton("tab\(tab.rawValue)", tab.symbol, tab.title) { choose(tab) } }
        let find = SidebarButton("searchButton", "magnifyingglass", L("Search"), search)
        find.toolTip = L("Search (⌘F)")

        let word = Form.text("Beta", size: 10, weight: .semibold)
        word.translatesAutoresizingMaskIntoConstraints = false
        beta.wantsLayer = true
        beta.layer?.cornerRadius = 5
        beta.addSubview(word)
        let name = Form.row([Form.heading(AppInfo.name, 18), beta, Form.spacer()])
        name.spacing = 7
        let list = Form.column(items, spacing: 3)
        name.translatesAutoresizingMaskIntoConstraints = false
        find.translatesAutoresizingMaskIntoConstraints = false
        [name, list, find].forEach(addSubview)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.width),
            name.topAnchor.constraint(equalTo: topAnchor, constant: 44),
            name.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20), name.trailingAnchor.constraint(equalTo: trailingAnchor),
            word.leadingAnchor.constraint(equalTo: beta.leadingAnchor, constant: 5), word.trailingAnchor.constraint(equalTo: beta.trailingAnchor, constant: -5),
            word.topAnchor.constraint(equalTo: beta.topAnchor, constant: 1), word.bottomAnchor.constraint(equalTo: beta.bottomAnchor, constant: -2),
            list.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 12),
            list.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10), list.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            find.leadingAnchor.constraint(equalTo: list.leadingAnchor), find.trailingAnchor.constraint(equalTo: list.trailingAnchor),
            find.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func select(_ tab: SettingsWindowController.Tab) {
        for (index, item) in items.enumerated() { item.state = index == tab.rawValue ? .on : .off }
    }

    func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance { beta.layer?.backgroundColor = Look.accent.withAlphaComponent(0.25).cgColor }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !fades else { NSGradient(colorsAndLocations: (fill, 0), (fill, 0.45), (fill.withAlphaComponent(0), 1))?.draw(in: bounds, angle: 0); return }
        fill.setFill()
        bounds.fill(using: .sourceOver)
    }
}

/// One line of the sidebar: the chosen one is on a light spot, with its picture in colour.
final class SidebarButton: NSButton, LookFollower {
    private var isHovered = false { didSet { needsDisplay = true } }

    init(_ id: String, _ symbol: String, _ title: String, _ run: @escaping () -> Void) {
        super.init(frame: .zero)
        self.title = title
        font = Look.heading(13, .medium)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))
        isBordered = false
        setButtonType(.momentaryChange)
        heightAnchor.constraint(equalToConstant: 34).isActive = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        onUse(id) { _ in run() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override var state: NSControl.StateValue { didSet { setAccessibilityValue(state == .on ? 1 : 0); needsDisplay = true } }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    func refreshAppearance() { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let isOn = state == .on
        if isOn || isHovered {
            (isOn ? NSColor.chosen : .ink(0.05)).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: min(Look.corner(0.72), 17), yRadius: min(Look.corner(0.72), 17)).fill()
        }
        if let image {
            let area = NSRect(x: 21 - image.size.width / 2, y: bounds.midY - image.size.height / 2, width: image.size.width, height: image.size.height)
            let colour = isOn ? Look.accentInk(self) : NSColor.quiet
            NSImage(size: image.size, flipped: false) { rect in
                image.draw(in: rect)
                colour.set()
                rect.fill(using: .sourceAtop)
                return true
            }.draw(in: area, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let text = NSAttributedString(string: title, attributes: [.font: Look.heading(13, isOn ? .bold : .medium), .foregroundColor: NSColor.labelColor]), size = text.size()
        text.draw(in: NSRect(x: 40, y: bounds.midY - ceil(size.height) / 2, width: bounds.width - 46, height: ceil(size.height)))
    }
}

/// The dots: everything you do not need every day, one click away.
final class DotsButton: PillButton {
    private var make: () -> [NSMenuItem] = { [] }

    convenience init(_ id: String, _ make: @escaping () -> [NSMenuItem]) {
        self.init(frame: .zero)
        self.make = make
        title = ""
        image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: L("More"))
        imagePosition = .imageOnly
        setAccessibilityLabel(L("More"))
        onUse(id) { [weak self] _ in
            guard let self else { return }
            let menu = NSMenu()
            menu.items = self.items
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: self.isFlipped ? self.bounds.maxY + 4 : -4), in: self)
        }
    }

    var items: [NSMenuItem] { make() }
}
