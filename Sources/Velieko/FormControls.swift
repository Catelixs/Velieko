import AppKit

private final class ActionHandler: NSObject {
    let run: (NSControl) -> Void
    init(_ run: @escaping (NSControl) -> Void) { self.run = run }
    @objc func fire(_ sender: NSControl) { run(sender) }
}

private var handlerKey: UInt8 = 0

extension NSControl {
    /// Runs `action` when the control is used. `id` lets tests find the control.
    func onUse(_ id: String, _ action: @escaping (NSControl) -> Void) {
        let handler = ActionHandler(action)
        objc_setAssociatedObject(self, &handlerKey, handler, .OBJC_ASSOCIATION_RETAIN)
        target = handler
        self.action = #selector(ActionHandler.fire(_:))
        identifier = NSUserInterfaceItemIdentifier(id)
        if toolTip == nil { toolTip = Hints.text(for: id) }
    }
}

/// Building blocks shared by all tabs, so every option looks the same. A new
/// option is one line: `Form.toggle(…)`, `Form.slider(…)` or `Form.menu(…)`.
/// Every question and file panel on a window goes through here: none of them ever holds up shutting down or logging out.
extension NSAlert {
    func ask(on parent: NSWindow, _ answer: @escaping (NSApplication.ModalResponse) -> Void) {
        window.preventsApplicationTerminationWhenModal = false
        beginSheetModal(for: parent, completionHandler: answer)
    }

    /// A question of its own, without a window.
    func ask() -> NSApplication.ModalResponse {
        window.preventsApplicationTerminationWhenModal = false
        return runModal()
    }
}

extension NSSavePanel {
    func ask(on parent: NSWindow, _ answer: @escaping (NSApplication.ModalResponse) -> Void) {
        preventsApplicationTerminationWhenModal = false
        beginSheetModal(for: parent, completionHandler: answer)
    }
}

enum Form {
    static let sectionID = NSUserInterfaceItemIdentifier("section")

    static func text(_ string: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, secondary: Bool = false) -> NSTextField {
        let label = NSTextField(labelWithString: string)
        label.font = Look.font(size, weight)
        label.textColor = secondary ? .quiet : .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    static func heading(_ string: String, _ size: CGFloat) -> NSTextField {
        let label = text(string)
        label.font = Look.heading(size)
        return label
    }

    static func note(_ string: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: string)
        label.font = Look.font(11)
        label.textColor = .quiet
        label.isSelectable = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    static func spacer() -> NSView {
        let view = NSView()
        view.setContentHuggingPriority(.init(1), for: .horizontal)
        view.setContentHuggingPriority(.init(1), for: .vertical)
        return view
    }

    static func row(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.spacing = 10
        stack.alignment = .centerY
        return stack
    }

    /// The words in front of a control explain it too.
    static func row(_ title: String, _ control: NSView) -> NSStackView {
        let name = text(title)
        name.toolTip = control.toolTip
        return row([name, spacer(), control])
    }

    static func column(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        views.forEach { $0.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }

    static func toggle(_ id: String, _ title: String, _ isOn: Bool, _ change: @escaping (NSSwitch) -> Void) -> NSStackView {
        let control = AccentSwitch()
        control.controlSize = .small
        control.state = isOn ? .on : .off
        control.setAccessibilityLabel(title)
        control.onUse(id) { change($0 as! NSSwitch) }
        return row(title, control)
    }

    static func popup(_ id: String, _ titles: [String], selected: Int, _ change: @escaping (Int) -> Void) -> NSPopUpButton {
        let popup = NSPopUpButton()
        // One by one: `addItems` drops items with the same title.
        for (index, title) in titles.enumerated() {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.tag = index // stays right when a separator is added
            popup.menu?.addItem(item)
        }
        popup.font = Look.font(13)
        popup.selectItem(at: selected)
        popup.onUse(id) { change(($0 as! NSPopUpButton).selectedTag()) }
        popup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return popup
    }

    static func menu(_ id: String, _ title: String, _ titles: [String], selected: Int, _ change: @escaping (Int) -> Void) -> NSStackView {
        let control = popup(id, titles, selected: selected, change)
        control.setAccessibilityLabel(title)
        return row(title, control)
    }

    /// `change` returns the text that is shown behind the slider.
    static func slider(_ id: String, _ title: String, _ range: ClosedRange<Double>, _ value: Double, shown: String,
                       _ change: @escaping (Double) -> String) -> (row: NSStackView, slider: NSSlider, label: NSTextField) {
        let name = text(title)
        let label = text(shown, secondary: true)
        if Look.ui.letters == .standard { label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular) }
        label.alignment = .right
        let slider = NSSlider(value: value, minValue: range.lowerBound, maxValue: range.upperBound, target: nil, action: nil)
        slider.trackFillColor = Look.accent
        slider.setAccessibilityLabel(title)
        slider.onUse(id) { [weak label] in label?.stringValue = change($0.doubleValue) }
        name.toolTip = slider.toolTip
        name.widthAnchor.constraint(equalToConstant: 76).isActive = true
        label.widthAnchor.constraint(equalToConstant: 46).isActive = true
        return (row([name, slider, label]), slider, label)
    }

    static func button(_ id: String, _ title: String, _ action: @escaping (NSControl) -> Void) -> NSButton {
        let button = PillButton(frame: .zero)
        button.title = title
        button.font = Look.heading(13, .semibold)
        button.onUse(id, action)
        return button
    }

    /// A small window with an arrow to `view`; a click next to it closes it.
    static func popover(_ page: NSView, width: CGFloat, inset: CGFloat, from view: NSView) -> NSPopover {
        let holder = NSView()
        holder.addSubview(page)
        page.pin(to: holder, inset: inset)
        page.widthAnchor.constraint(equalToConstant: width).isActive = true
        let controller = NSViewController()
        controller.view = holder
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.appearance = view.window?.appearance
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
        tint(popover)
        return popover
    }

    /// An open balloon in the colour of the window, its arrow too.
    static func tint(_ popover: NSPopover) {
        guard let content = popover.contentViewController?.view, let frame = content.superview else { return }
        frame.addSubview(ground(frame.bounds), positioned: .below, relativeTo: content)
    }

    /// A sheet in the colour of the window; macOS would mix in what lies behind it.
    static func tint(_ sheet: NSWindow) {
        guard let content = sheet.contentView else { return }
        content.addSubview(ground(content.bounds), positioned: .below, relativeTo: nil)
    }

    private static func ground(_ area: NSRect) -> NSView {
        let view = NSView(frame: area)
        view.wantsLayer = true
        view.layer?.backgroundColor = Look.ground.cgColor
        view.autoresizingMask = [.width, .height]
        return view
    }

    /// Rounded panel; its colours come from the theme.
    static func panel(_ content: NSView, inset: CGFloat = 16) -> NSBox {
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = Look.corner()
        box.borderWidth = 0
        box.titlePosition = .noTitle
        box.contentViewMargins = .zero
        box.identifier = sectionID
        box.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        let holder = NSView()
        box.contentView = holder
        holder.addSubview(content)
        content.pin(to: holder, inset: inset)
        return box
    }

    static func section(_ title: String, _ rows: [NSView]) -> NSStackView {
        column([heading(title, 15), panel(column(rows, spacing: 12))], spacing: 8)
    }

    /// Two columns next to each other, each as high as it needs.
    static func columns(_ left: NSView, _ right: NSView, gap: CGFloat = 22, right share: CGFloat = 0.5) -> NSView {
        let both = NSView()
        [left, right].forEach(both.addSubview)
        NSLayoutConstraint.activate([
            left.topAnchor.constraint(equalTo: both.topAnchor), right.topAnchor.constraint(equalTo: both.topAnchor),
            left.leadingAnchor.constraint(equalTo: both.leadingAnchor),
            right.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: gap),
            right.trailingAnchor.constraint(equalTo: both.trailingAnchor),
            right.widthAnchor.constraint(equalTo: both.widthAnchor, multiplier: share, constant: -gap / 2),
            both.bottomAnchor.constraint(greaterThanOrEqualTo: left.bottomAnchor),
            both.bottomAnchor.constraint(greaterThanOrEqualTo: right.bottomAnchor)
        ])
        // No higher than the longest of the two.
        let low = both.heightAnchor.constraint(equalToConstant: 0)
        low.priority = .init(100)
        low.isActive = true
        return both
    }

    /// Scrolling page with the sections in one calm column.
    static func page(_ sections: [NSView], widest: CGFloat = 1100) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        let column = column(sections, spacing: 22)
        document.addSubview(column)
        scroll.documentView = document
        let wide = column.widthAnchor.constraint(equalTo: document.widthAnchor, constant: -48)
        wide.priority = .init(490) // below the window size, or the window would shrink
        NSLayoutConstraint.activate([
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            column.topAnchor.constraint(equalTo: document.topAnchor, constant: 8),
            column.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -20),
            column.centerXAnchor.constraint(equalTo: document.centerXAnchor),
            column.widthAnchor.constraint(lessThanOrEqualToConstant: widest),
            wide
        ])
        return scroll
    }
}

/// A switch in the colour of the look; macOS only draws it in its own colour.
/// Clicks, keyboard and VoiceOver stay those of `NSSwitch`.
final class AccentSwitch: NSSwitch {
    private let track = CALayer(), knob = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        controlSize = .small
        wantsLayer = true
        for part in [track, knob] {
            part.zPosition = 10
            layer?.addSublayer(part)
        }
        knob.backgroundColor = .white
        knob.shadowOpacity = 0.25
        knob.shadowRadius = 1.5
        knob.shadowOffset = CGSize(width: 0, height: -0.5)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var state: NSControl.StateValue { didSet { if state != oldValue { place(animated: window != nil) } } }
    override var isEnabled: Bool { didSet { place(animated: false) } }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        place(animated: false)
    }

    override func layout() {
        super.layout()
        subviews.forEach { $0.alphaValue = 0 }
        place(animated: false)
    }

    func refreshAppearance() { place(animated: false) }

    private func place(animated: Bool) {
        guard track.superlayer != nil, bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.18)
        let height = min(bounds.height, 18), width = min(bounds.width, 32)
        track.frame = CGRect(x: bounds.midX - width / 2, y: (bounds.height - height) / 2, width: width, height: height)
        track.cornerRadius = height / 2
        let on = state == .on, size = height - 4
        knob.frame = CGRect(x: on ? track.frame.maxX - size - 2 : track.frame.minX + 2, y: track.frame.minY + 2, width: size, height: size)
        knob.cornerRadius = size / 2
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.backgroundColor = (on ? Look.accent : NSColor.labelColor.withAlphaComponent(0.22)).cgColor
        }
        track.opacity = isEnabled ? 1 : 0.5
        CATransaction.commit()
    }
}

extension NSView {
    func pin(to other: NSView, inset: CGFloat = 0) {
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: other.topAnchor, constant: inset),
            leadingAnchor.constraint(equalTo: other.leadingAnchor, constant: inset),
            trailingAnchor.constraint(equalTo: other.trailingAnchor, constant: -inset),
            bottomAnchor.constraint(equalTo: other.bottomAnchor, constant: -inset)
        ])
    }

    /// This view and everything in it.
    func all<T: NSView>(_ type: T.Type) -> [T] {
        ((self as? T).map { [$0] } ?? []) + subviews.flatMap { $0.all(type) }
    }
}
