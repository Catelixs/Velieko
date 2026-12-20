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
    }
}

/// Building blocks shared by all tabs, so every option looks the same. A new
/// option is one line: `Form.toggle(…)`, `Form.slider(…)` or `Form.menu(…)`.
enum Form {
    static let sectionID = NSUserInterfaceItemIdentifier("section")

    static func text(_ string: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, secondary: Bool = false) -> NSTextField {
        let label = NSTextField(labelWithString: string)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = secondary ? .secondaryLabelColor : .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    static func note(_ string: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: string)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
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

    static func row(_ title: String, _ control: NSView) -> NSStackView { row([text(title), spacer(), control]) }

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
        let control = NSSwitch()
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
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        label.alignment = .right
        let slider = NSSlider(value: value, minValue: range.lowerBound, maxValue: range.upperBound, target: nil, action: nil)
        slider.setAccessibilityLabel(title)
        slider.onUse(id) { [weak label] in label?.stringValue = change($0.doubleValue) }
        name.widthAnchor.constraint(equalToConstant: 76).isActive = true
        label.widthAnchor.constraint(equalToConstant: 46).isActive = true
        return (row([name, slider, label]), slider, label)
    }

    static func button(_ id: String, _ title: String, _ action: @escaping (NSControl) -> Void) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        button.bezelStyle = .rounded
        button.onUse(id, action)
        return button
    }

    /// Rounded panel; its colours come from the theme.
    static func panel(_ content: NSView, inset: CGFloat = 16) -> NSBox {
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 14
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
        column([text(title, size: 13, weight: .semibold), panel(column(rows, spacing: 12))], spacing: 8)
    }

    /// Scrolling page with the sections in one calm column.
    static func page(_ sections: [NSView]) -> NSScrollView {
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
        let wide = column.widthAnchor.constraint(equalTo: document.widthAnchor, constant: -40)
        wide.priority = .init(490) // below the window size, or the window would shrink
        NSLayoutConstraint.activate([
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            column.topAnchor.constraint(equalTo: document.topAnchor, constant: 8),
            column.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -20),
            column.centerXAnchor.constraint(equalTo: document.centerXAnchor),
            column.widthAnchor.constraint(lessThanOrEqualToConstant: 600),
            wide
        ])
        return scroll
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
