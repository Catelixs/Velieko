import AppKit

/// Themes on the left, your own changes on the right. Everything here changes
/// the window right away, so the window itself is the preview.
final class LookTab: NSView {
    private unowned let host: SettingsWindowController
    private var store: VideoStore { .shared }
    private var cards: [UIThemeCardView] = []
    private var accents: [SwatchButton] = []
    private var colours: [SwatchButton] = []
    private var colourRow = NSView()
    private var appearanceControl: NSSegmentedControl!
    private var background: NSSegmentedControl!
    private var corners, panels, pictures: (row: NSStackView, slider: NSSlider, label: NSTextField)!
    private var letters, effect: NSPopUpButton!
    private var names: NSStackView!
    private let surprise = SurpriseView()

    init(host: SettingsWindowController) {
        self.host = host
        super.init(frame: .zero)
        build()
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func change(_ edit: @escaping (inout UILook) -> Void) { host.changeLook { edit(&$0.uiLook) } }

    /// The controls show what is saved. Nothing is built again, so a slider that
    /// is being dragged stays where it is.
    func refresh() {
        let s = store.settings, look = s.uiLook
        cards.forEach { $0.isSelected = $0.theme == s.uiTheme }
        appearanceControl.selectedSegment = s.uiAppearance.index
        background.selectedSegment = UILook.Background.allCases.firstIndex(of: look.background) ?? 0
        colourRow.isHidden = look.background != .colour
        SwatchButton.mark(accents, look.accent)
        SwatchButton.mark(colours, look.colour)
        for (control, value, text) in [(corners!, look.corners, Self.points(look.corners)), (panels!, look.panels, Self.percent(look.panels)),
                                       (pictures!, look.pictures, Self.points(look.pictures))] {
            if abs(control.slider.doubleValue - value) > 0.001 { control.slider.doubleValue = value }
            control.label.stringValue = text
        }
        letters.selectItem(at: UILook.Letters.allCases.firstIndex(of: look.letters) ?? 0)
        effect.selectItem(at: UILook.Effect.allCases.firstIndex(of: look.effect) ?? 0)
        let toggle = names.all(NSSwitch.self).first, state: NSControl.StateValue = look.showsNames ? .on : .off
        if toggle?.state != state { toggle?.state = state }
        surprise.canGoBack = host.canUndoSurprise
    }

    private static func points(_ value: Double) -> String { "\(Int(value.rounded()))" }
    private static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    // MARK: - Building

    private func build() {
        let left = Form.column(themes() + [surprise], spacing: 14)
        let right = Form.column([ownHeading()] + ownPanels(), spacing: 14)
        surprise.onTry = { [weak self] in self?.host.surpriseLook() }
        surprise.onBack = { [weak self] in self?.host.undoSurprise() }

        let both = NSView()
        [left, right].forEach(both.addSubview)
        NSLayoutConstraint.activate([
            left.topAnchor.constraint(equalTo: both.topAnchor), right.topAnchor.constraint(equalTo: both.topAnchor),
            left.leadingAnchor.constraint(equalTo: both.leadingAnchor),
            right.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 24),
            right.trailingAnchor.constraint(equalTo: both.trailingAnchor),
            right.widthAnchor.constraint(equalTo: both.widthAnchor, multiplier: 0.455),
            both.bottomAnchor.constraint(greaterThanOrEqualTo: left.bottomAnchor),
            both.bottomAnchor.constraint(greaterThanOrEqualTo: right.bottomAnchor)
        ])
        let page = Form.page([both], widest: 1100)
        addSubview(page)
        page.pin(to: self)
    }

    private func heading(_ title: String, _ control: NSView) -> NSView {
        let row = Form.row([Form.text(title, size: 14, weight: .semibold), Form.spacer(), control])
        row.heightAnchor.constraint(equalToConstant: 24).isActive = true
        return row
    }

    private func themes() -> [NSView] {
        appearanceControl = NSSegmentedControl(labels: UIAppearance.allCases.map(\.label), trackingMode: .selectOne, target: nil, action: nil)
        appearanceControl.font = Look.font(12)
        appearanceControl.onUse("appearance") { [weak self] control in
            self?.host.changeLook { $0.uiAppearance = .from(index: (control as! NSSegmentedControl).selectedSegment) }
        }
        cards = UITheme.allCases.map { theme in
            let card = UIThemeCardView(theme: theme)
            card.onClick = { [weak self] in
                self?.host.changeLook {
                    $0.uiTheme = theme
                    $0.uiLook.followTheme()
                }
            }
            return card
        }
        let rows = stride(from: 0, to: cards.count, by: 3).map { start -> NSView in
            let row = Form.row(Array(cards[start..<min(start + 3, cards.count)]))
            row.distribution = .fillEqually
            row.spacing = 12
            return row
        }
        // "Look" is about this window, not about the wallpaper: say so before anyone searches here for it.
        let about = Form.text(L("How the Velieko window itself looks. Your wallpaper stays the same."), size: 12, secondary: true)
        return [heading(L("Start with a theme"), appearanceControl), about] + rows
    }

    private func hint(_ text: String) -> NSView {
        let label = Form.text(text, size: 11, secondary: true)
        label.setAccessibilityElement(false) // the slider says the same in its tooltip
        return label
    }

    private func ownHeading() -> NSView {
        let reset = Form.button("resetLook", L("Reset")) { [weak self] _ in self?.host.resetLook() }
        reset.controlSize = .small
        reset.font = Look.font(11)
        return heading(L("Make it your own"), reset)
    }

    /// The seven colours and one to choose yourself.
    private func swatches(_ id: String, first: [SwatchButton], _ choose: @escaping (String) -> Void) -> (row: NSView, all: [SwatchButton]) {
        let own = SwatchButton(id + "Own", value: nil, colours: [.systemRed, .systemYellow, .systemGreen, .systemBlue, .systemPurple], tip: L("Your own colour")) { [weak self] button in
            self?.host.pickColour(NSColor(hex: button.value ?? "")) { choose($0.hex) }
        }
        let all = first + UILook.colours.map { hex in
            SwatchButton(id + hex, value: hex, colours: [NSColor(hex: hex)!], tip: nil) { _ in choose(hex) }
        } + [own]
        let row = NSStackView(views: all)
        row.distribution = .equalSpacing
        row.spacing = 4
        return (row, all)
    }

    private func ownPanels() -> [NSView] {
        let mix: [NSColor] = [.systemOrange, .systemPink, .systemPurple, .systemTeal]
        let accent = swatches("accent", first: [
            SwatchButton("accentTheme", value: UILook.theme, colours: [], tip: L("Colour of the theme")) { [weak self] _ in self?.change { $0.accent = UILook.theme } },
            SwatchButton("accentWallpaper", value: UILook.wallpaper, colours: mix, symbol: "photo.fill", tip: L("Colour of the wallpaper")) { [weak self] _ in
                self?.change { $0.accent = UILook.wallpaper }
            }
        ]) { [weak self] hex in self?.change { $0.accent = hex } }
        accents = accent.all
        let colour = swatches("colour", first: []) { [weak self] hex in self?.change { $0.colour = hex } }
        colours = colour.all
        colourRow = colour.row

        let places = UILook.Background.allCases
        background = NSSegmentedControl(labels: places.map(\.label), trackingMode: .selectOne, target: nil, action: nil)
        background.font = Look.font(12)
        background.onUse("background") { [weak self] control in
            let index = (control as! NSSegmentedControl).selectedSegment
            self?.change { $0.background = places[index] }
        }

        func slider(_ id: String, _ title: String, _ range: ClosedRange<Double>, _ step: Double, _ shown: @escaping (Double) -> String,
                    _ path: WritableKeyPath<UILook, Double>) -> (row: NSStackView, slider: NSSlider, label: NSTextField) {
            Form.slider(id, title, range, store.settings.uiLook[keyPath: path], shown: "") { [weak self] raw in
                let value = (raw / step).rounded() * step
                self?.change { $0[keyPath: path] = value }
                return shown(value)
            }
        }
        corners = slider("corners", L("Corners"), UILook.cornerRange, 1, Self.points, \.corners)
        panels = slider("panels", L("Panels"), 0...1, 0.05, Self.percent, \.panels)
        pictures = slider("pictures", L("Pictures"), UILook.pictureRange, 1, Self.points, \.pictures)
        corners.slider.toolTip = L("Straight or round")
        panels.slider.toolTip = L("See-through or solid")
        pictures.slider.toolTip = L("Size of the wallpapers in the list")

        letters = Form.popup("letters", UILook.Letters.allCases.map(\.label), selected: 0) { [weak self] index in
            self?.change { $0.letters = UILook.Letters.allCases[index] }
        }
        effect = Form.popup("lookEffect", UILook.Effect.allCases.map(\.label), selected: 0) { [weak self] index in
            self?.change { $0.effect = UILook.Effect.allCases[index] }
        }
        names = Form.toggle("names", L("Names below the wallpapers"), store.settings.uiLook.showsNames) { [weak self] control in
            self?.change { $0.showsNames = control.state == .on }
        }
        return [
            Form.panel(Form.column([Form.text(L("Colour of buttons")), accent.row, Form.row(L("Background"), background), colourRow], spacing: 12)),
            // What a slider does is written under it, not only shown when the pointer rests on it.
            Form.panel(Form.column([corners.row, hint(L("Straight or round")), panels.row, hint(L("See-through or solid")),
                                    pictures.row, hint(L("Size of the wallpapers in the list"))], spacing: 6)),
            Form.panel(Form.column([Form.row(L("Letters"), letters), Form.row(L("Effect"), effect), names], spacing: 12))
        ]
    }

    /// The first swatch shows the colour the theme has now.
    func refreshAppearance(themeAccent: NSColor) {
        accents.first?.colours = [themeAccent]
        (accents + colours).forEach { $0.needsDisplay = true }
        surprise.layer?.cornerRadius = Look.corner()
    }
}

/// A round colour to choose.
final class SwatchButton: NSButton {
    /// nil until an own colour was chosen.
    private(set) var value: String?
    private let isOwn: Bool
    private let mix: [NSColor]
    var colours: [NSColor] { didSet { needsDisplay = true } }

    init(_ id: String, value: String?, colours: [NSColor], symbol: String? = nil, tip: String?, _ choose: @escaping (SwatchButton) -> Void) {
        self.value = value
        self.colours = colours
        isOwn = value == nil
        mix = colours
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        if isOwn || symbol != nil {
            image = NSImage(systemSymbolName: symbol ?? "plus", accessibilityDescription: tip)?.withSymbolConfiguration(.init(pointSize: 10, weight: .bold))
        }
        toolTip = tip
        setAccessibilityLabel(tip ?? value ?? "")
        widthAnchor.constraint(equalToConstant: 28).isActive = true
        heightAnchor.constraint(equalToConstant: 28).isActive = true
        onUse(id) { [weak self] _ in if let self { choose(self) } }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Selects the one with this value; a colour that is not in the row is your own.
    static func mark(_ all: [SwatchButton], _ value: String) {
        let known = all.first { !$0.isOwn && $0.value == value }
        for button in all {
            if button.isOwn {
                button.value = known == nil ? value : nil
                button.colours = button.value.flatMap(NSColor.init(hex:)).map { [$0] } ?? button.mix
            }
            button.state = button === known || (button.isOwn && known == nil) ? .on : .off
            button.setAccessibilityValue(button.state == .on ? 1 : 0)
            button.needsDisplay = true
        }
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func draw(_ dirtyRect: NSRect) {
        let on = state == .on
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: on ? 5 : 2.5, dy: on ? 5 : 2.5))
        if colours.count > 1 { NSGradient(colors: colours)?.draw(in: circle, angle: 45) } else { (colours.first ?? Look.accent).setFill(); circle.fill() }
        NSColor.labelColor.withAlphaComponent(0.18).setStroke()
        circle.lineWidth = 1
        circle.stroke()
        if value?.isEmpty == true { // none: a line through it
            let line = NSBezierPath()
            line.move(to: NSPoint(x: bounds.midX - 6, y: bounds.midY + 6))
            line.line(to: NSPoint(x: bounds.midX + 6, y: bounds.midY - 6))
            line.lineWidth = 1.5
            NSColor.secondaryLabelColor.setStroke()
            line.stroke()
        }
        if on {
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 1.5, dy: 1.5))
            ring.lineWidth = 2
            NSColor.labelColor.setStroke()
            ring.stroke()
        }
        guard let image, colours.count > 1 else { return }
        let size = image.size, tinted = NSImage(size: size, flipped: false) { rect in
            image.draw(in: rect)
            NSColor.white.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height))
    }
}

/// A row of colours of which one is chosen, with your own colour at the end.
final class SwatchRow: NSStackView {
    convenience init(_ id: String, _ colours: [String], selected: String, pick: @escaping (NSColor?, @escaping (NSColor) -> Void) -> Void, _ choose: @escaping (String) -> Void) {
        self.init(frame: .zero)
        let use = { [weak self] (hex: String) in
            choose(hex)
            SwatchButton.mark(self?.all(SwatchButton.self) ?? [], hex)
        }
        colours.forEach { hex in 
            addArrangedSubview(SwatchButton(id + (hex.isEmpty ? "None" : hex), value: hex, colours: [NSColor(hex: hex) ?? .clear], tip: hex.isEmpty ? L("None") : nil) { _ in use(hex) })
        }
        addArrangedSubview(SwatchButton(id + "Own", value: nil, colours: [.systemRed, .systemYellow, .systemGreen, .systemBlue, .systemPurple], tip: L("Your own colour")) { button in
            pick(NSColor(hex: button.value ?? "")) { use($0.hex) }
        })
        distribution = .equalSpacing
        spacing = 4
        SwatchButton.mark(all(SwatchButton.self), selected)
    }
}

/// Another look with one click, and the way back.
final class SurpriseView: NSView {
    var onTry: (() -> Void)?
    var onBack: (() -> Void)?
    var canGoBack = false { didSet { back.isHidden = !canGoBack } }
    private var back: NSButton!

    init() {
        super.init(frame: .zero)
        let gradient = CAGradientLayer()
        gradient.colors = [NSColor(hex: "#7A4DFF")!, NSColor(hex: "#D0336B")!, NSColor(hex: "#C2521D")!].map(\.cgColor)
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        layer = gradient
        wantsLayer = true
        let title = Form.text(L("Surprise me"), size: 14, weight: .semibold), note = Form.text(L("A new look with one click"), size: 12)
        [title, note].forEach { $0.textColor = .white }
        let text = Form.column([title, note], spacing: 1)
        [title, note].forEach { $0.setContentCompressionResistancePriority(.init(700), for: .horizontal) }
        back = pill("undoLook", L("Back")) { [weak self] in self?.onBack?() }
        back.isHidden = true
        let row = Form.row([text, Form.spacer(), back, pill("surprise", L("Try")) { [weak self] in self?.onTry?() }])
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        heightAnchor.constraint(equalToConstant: 60).isActive = true
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16), row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func pill(_ id: String, _ title: String, _ action: @escaping () -> Void) -> NSButton {
        let button = Form.button(id, title) { _ in action() }
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.24).cgColor
        button.layer?.cornerRadius = 8
        button.attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: NSColor.white, .font: Look.font(13, .semibold)])
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.heightAnchor.constraint(equalToConstant: 30).isActive = true
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 62).isActive = true
        return button
    }
}
