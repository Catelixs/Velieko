import AppKit

/// Everything you can change about the clock, on small pages.
enum ClockPage: Int, CaseIterable {
    case style, place, colour, date, more
    var label: String {
        switch self {
        case .style: return L("Style")
        case .place: return L("Place")
        case .colour: return L("Colour")
        case .date: return L("Date")
        case .more: return L("More")
        }
    }
}

extension WallpaperTab {
    private typealias Edit = (inout ClockStyle) -> Void

    func clockOptions() -> [NSView] {
        let clock = host.draft.clock
        // Weak, or the controls would keep this tab and its video alive.
        let change = { [weak self] (edit: @escaping Edit) in _ = self?.host.change { edit(&$0.clock) } }
        // Other controls follow: build them again after the click.
        let update = { [weak self] (edit: @escaping Edit) in _ = self?.host.change(refresh: true) { edit(&$0.clock) } }

        let back = icon("clockBack", "chevron.left", L("Back")) { [weak self] _ in self?.turnPage(false) }
        let surprise = icon("clockSurprise", "dice", L("Surprise me")) { _ in update { $0.surprise() } }
        let reset = icon("clockReset", "arrow.counterclockwise", L("Reset")) { _ in update { $0.reset() } }
        let heading = Form.row([back, title(L("Clock")), Form.text(L("Drag it in the preview"), size: 11, secondary: true), Form.spacer(), surprise, reset])
        placeClockSwitch(in: heading)

        let pages = NSSegmentedControl(labels: ClockPage.allCases.map(\.label), trackingMode: .selectOne, target: nil, action: nil)
        pages.selectedSegment = clockPage.rawValue
        pages.segmentDistribution = .fillEqually
        pages.controlSize = .small
        pages.font = Look.font(11)
        pages.setAccessibilityLabel(L("Clock"))
        pages.onUse("clockPages") { [weak self] control in
            self?.clockPage = ClockPage(rawValue: (control as! NSSegmentedControl).selectedSegment) ?? .style
            self?.turnPage(true)
        }
        let rows: [NSView]
        switch clockPage {
        case .style: rows = stylePage(clock, change, update)
        case .place: rows = placePage(clock)
        case .colour: rows = colourPage(clock, change)
        case .date: rows = datePage(clock, change, update)
        case .more: rows = morePage(clock, change)
        }
        return [heading, pages] + rows
    }

    private func stylePage(_ clock: ClockStyle, _ change: @escaping (@escaping Edit) -> Void, _ update: @escaping (@escaping Edit) -> Void) -> [NSView] {
        let kinds = NSStackView(views: ClockStyle.Kind.allCases.map { kind in ClockKindButton(kind, clock) { update { $0.kind = kind } } })
        kinds.distribution = .fillEqually
        kinds.spacing = 6
        let own = UILook.Letters.allCases, families = ClockDrawing.families
        let selected = clock.family.flatMap(families.firstIndex).map { $0 + own.count } ?? own.firstIndex(of: clock.letters) ?? 0
        let letters = menu("clockLetters", L("Letters"), own.map(\.label) + families, selected) { clock, index in
            if index < own.count { (clock.letters, clock.family) = (own[index], nil) } else { clock.family = families[index - own.count] }
        }
        let lettersPopup = letters.arrangedSubviews.last as? NSPopUpButton
        lettersPopup?.menu?.insertItem(.separator(), at: own.count)
        let search: [NSView] = families.isEmpty ? [] : lettersPopup.map { [FontSearchField($0, firstTag: own.count)] } ?? []
        let most = Double(ClockDrawing.weights.count - 1)
        let thickness = Form.slider("clockThickness", L("Thickness"), 0...most, Double(clock.thickness), shown: "\(clock.thickness + 1)") { raw in
            let step = Int(raw.rounded())
            change { $0.thickness = step }
            return "\(step + 1)"
        }
        return [kinds, slider("clockSize", L("Size"), ClockStyle.sizes, clock.size, of: 0.16) { value in change { $0.size = value } }, letters] + search + [thickness.row, matchRow()]
    }

    private func colourPage(_ clock: ClockStyle, _ change: @escaping (@escaping Edit) -> Void) -> [NSView] {
        let fill = popup("clockFill", [L("Filled"), L("Outline")], clock.isOutlined ? 1 : 0) { $0.isOutlined = $1 == 1 }
        fill.setAccessibilityLabel(L("Letters"))
        let effect = popup("clockEffect", [L("Shadow"), L("Glow")], clock.glows ? 1 : 0) { $0.glows = $1 == 1 }
        effect.setAccessibilityLabel(L("Effect"))
        return [swatches("clockColour", nil, ClockStyle.colours, clock.colour) { hex in change { $0.colour = hex ?? "#FFFFFF" } },
                swatches("clockFade", L("Fades to"), Array(ClockStyle.colours[1...5]), clock.fadesTo) { hex in change { $0.fadesTo = hex } },
                Form.row([Form.text(L("Effect")), Form.spacer(), fill, effect]),
                slider("clockShadow", L("Strength"), 0...1, clock.shadow) { value in change { $0.shadow = value } },
                slider("clockOpacity", L("Opacity"), 0.1...1, clock.opacity) { value in change { $0.opacity = value } }]
    }

    private func datePage(_ clock: ClockStyle, _ change: @escaping (@escaping Edit) -> Void, _ update: @escaping (@escaping Edit) -> Void) -> [NSView] {
        let forms = ClockStyle.DateForm.allCases, today = Date()
        let examples = forms.map { form -> String in
            var style = ClockStyle()
            style.dateForm = form
            return ClockFace.texts(today, style: style).date
        }
        return [showRow(clock, update)] + (clock.showsWeather ? [OfflineBar(.weather)] : []) + [
                menu("clockDateForm", L("Date"), examples, forms.firstIndex(of: clock.dateForm) ?? 0) { $0.dateForm = forms[$1] },
                slider("clockDateSize", L("Size"), 0.5...3, clock.dateSize) { value in change { $0.dateSize = value } },
                swatches("clockDateColour", L("Colour"), Array(ClockStyle.colours[0...4]), clock.dateColour) { hex in change { $0.dateColour = hex } },
                dateBehindRow(clock, change)]
    }

    private func morePage(_ clock: ClockStyle, _ change: @escaping (@escaping Edit) -> Void) -> [NSView] {
        let hours = ClockStyle.Hours.allCases, plates = ClockStyle.Plate.allCases
        var rows: [NSView] = [
            menu("clockHours", L("Hours"), hours.map(\.label), hours.firstIndex(of: clock.hours) ?? 0) { $0.hours = hours[$1] },
            menu("clockPlate", L("Background"), plates.map(\.label), plates.firstIndex(of: clock.plate) ?? 0) { $0.plate = plates[$1] },
            Form.toggle("clockSeconds", L("Seconds"), clock.showsSeconds) { control in change { $0.showsSeconds = control.state == .on } },
            behindRow(clock, change)
        ]
        // A photo has its own switch, next to its effects.
        if shownContent.movie != nil {
            rows.append(Form.toggle("clockMoves", L("3D: moves with the mouse"), clock.moves) { control in change { $0.moves = control.state == .on } })
        }
        return rows
    }

    /// Only does something while the clock itself stands behind the landscape (More › Behind the landscape).
    private func dateBehindRow(_ clock: ClockStyle, _ change: @escaping (@escaping Edit) -> Void) -> NSStackView {
        let row = Form.toggle("clockDateBehind", L("Behind the foreground, like the clock"), clock.dateBehind) { control in change { $0.dateBehind = control.state == .on } }
        let toggle = row.arrangedSubviews.compactMap { $0 as? NSSwitch }.first
        let name = row.arrangedSubviews.first as? NSTextField
        toggle?.isEnabled = false
        let off = L("First put the clock behind the landscape, under More.")
        toggle?.toolTip = off
        checkFront { [weak toggle, weak name] found, _ in
            let stands = found && clock.isBehind
            toggle?.isEnabled = stands
            name?.textColor = stands ? .labelColor : .secondaryLabelColor
            toggle?.toolTip = stands ? L("Small letters can be hard to read when something stands in front of them.") : off
        }
        return row
    }

    // MARK: - Place

    /// Dragging is quick, this is precise: a slider, a number and small steps for every direction.
    private func placePage(_ clock: ClockStyle) -> [NSView] {
        let places = ClockStyle.DatePlace.allCases, hasLine = ClockFace.measured(clock, in: preview.bounds.size).lineFrame != nil
        placeRows = ClockPlaceRow.Part.allCases.map { part in
            let row = ClockPlaceRow(part) { [weak self] in self?.move(part, to: $0) }
            row.isEnabled = !part.isDate || hasLine
            return row
        }
        let menu = menu("clockDatePlace", L("Date"), places.map(\.label), places.firstIndex(of: clock.datePlace) ?? 0) { [weak self] clock, index in
            clock = ClockFace.measured(clock, in: self?.preview.bounds.size ?? .zero).putting(places[index])
        }
        datePlaceMenu = menu.arrangedSubviews.last as? NSPopUpButton
        datePlaceMenu?.isEnabled = hasLine
        showPlaces()
        return [placeRows[0], placeRows[1], menu, placeRows[2], placeRows[3]]
    }

    private func move(_ part: ClockPlaceRow.Part, to value: Double) {
        var face = ClockFace.measured(host.draft.clock, in: preview.bounds.size), style = face.style
        if part.isDate, style.datePlace != .own {
            style = face.putting(.own)
            face = ClockFace.measured(style, in: preview.bounds.size)
        }
        let screen = face.size, frame = part.isDate ? face.lineFrame ?? .zero : face.layer.frame
        func inside(_ length: CGFloat, _ whole: CGFloat) -> Double { length >= whole ? 0.5 : min(max(value, Double(length / whole / 2)), 1 - Double(length / whole / 2)) }
        switch part {
        case .clockX: style.x = inside(frame.width, screen.width)
        case .clockY: style.y = inside(frame.height, screen.height)
        case .dateX: style.dateX = inside(frame.width, screen.width)
        case .dateY: style.dateY = inside(frame.height, screen.height)
        }
        host.change { $0.clock = style }
    }

    /// The numbers go along with dragging, and with each other.
    func showPlaces() {
        guard !placeRows.isEmpty, let face = preview.face, face.size.width > 0 else { return }
        let clock = face.layer.frame, date = face.lineFrame ?? .zero, size = face.size
        for row in placeRows {
            switch row.part {
            case .clockX: row.value = clock.midX / size.width
            case .clockY: row.value = clock.midY / size.height
            case .dateX: row.value = date.midX / size.width
            case .dateY: row.value = date.midY / size.height
            }
        }
        datePlaceMenu?.selectItem(withTag: ClockStyle.DatePlace.allCases.firstIndex(of: face.style.datePlace) ?? 0)
    }

    // MARK: - Find match

    private func matchRow() -> NSView {
        let button = Form.button("clockMatch", L("Find match")) { [weak self] _ in self?.findMatch() }
        button.image = NSImage(systemSymbolName: "wand.and.stars", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.controlSize = .small
        button.font = Look.font(11)
        button.isEnabled = !isMatching
        button.toolTip = L("Looks for a clock that suits your wallpaper")
        let found = match.flatMap { $0.wallpaper == matchKey ? $0 : nil }
        let name = isMatching ? L("Looking at your wallpaper…") : found.map { $0.ideas.isEmpty ? L("Nothing found for this wallpaper") : L("Idea %d of %d", $0.index + 1, $0.ideas.count) } ?? L("Experiment")
        return Form.row([Form.text(name, size: 11, secondary: true), Form.spacer(), button])
    }

    /// The best idea first; every next click shows another one.
    private func findMatch() {
        guard !isMatching else { return }
        let wallpaper = matchKey
        if let found = match, found.wallpaper == wallpaper, !found.ideas.isEmpty { return showIdea((found.index + 1) % found.ideas.count) }
        isMatching = true
        host.change(refresh: true) { _ in }
        let content = shownContent, style = host.draft.clock
        Self.study(content, host.draft, screenShape) { [weak self] study in
            guard let self else { return }
            self.isMatching = false
            // Another wallpaper was chosen meanwhile, or the clock was turned off.
            guard self.matchKey == wallpaper, self.host.draft.clock.isOn else { return self.host.change(refresh: true) { _ in } }
            let ideas = study.map { ClockMatch.ideas(for: $0, keeping: style, avoiding: Widiko.areas) } ?? []
            self.match = (wallpaper, ideas, 0)
            if ideas.isEmpty { self.host.change(refresh: true) { _ in } } else { self.showIdea(0) }
        }
    }

    /// Looks at the whole wallpaper: moments of a video, times of the day, and what is in front.
    /// Answers on the main thread; `nil` without a picture.
    static func study(_ content: WallpaperSettings.Content, _ settings: WallpaperSettings, _ aspect: CGFloat, _ answer: @escaping (ClockMatch.Study?) -> Void) {
        let fit = content.canFit ? content.fit : WallpaperFit()
        func finish(_ make: @escaping () -> (pictures: [CGImage], free: CGImage?)) {
            DispatchQueue.global(qos: .userInitiated).async {
                let found = autoreleasepool { () -> ClockMatch.Study? in
                    let (whole, open) = make()
                    // Only the part that is on the screen counts.
                    let pictures = whole.map { fit.cut($0, for: aspect) }, free = open.map { fit.cut($0, for: aspect) }
                    return pictures.isEmpty ? nil : ClockMatch.Study(pictures, free: free, aspect: aspect)
                }
                DispatchQueue.main.async { answer(found) }
            }
        }
        if let movie = content.movie {
            let url = URL(fileURLWithPath: movie.path)
            return VideoSky.find(url, from: movie.trimStart, to: movie.trimEnd) { sky in
                finish { (SkyFinder.frames(url, from: movie.trimStart, to: movie.trimEnd, width: 640), sky) }
            }
        }
        if let photo = content.video, photo.isPhoto {
            return finish {
                guard let picture = TemplateImages.picture(URL(fileURLWithPath: photo.path), pixels: 1024) else { return ([], nil) }
                return ([picture], PhotoLayers.free(picture, of: URL(fileURLWithPath: photo.path)))
            }
        }
        // An own video that is gone.
        if settings.playlist.contains(where: { $0.id == content.video?.id }) { return answer(nil) }
        let template = WallpaperTemplates.template(id: content.templateID)
        guard !template.hasPicture else { return loadPicture(of: WallpaperSettings.Choice.template(content.templateID), settings) { picture in finish { (picture.map { [$0] } ?? [], nil) } } }
        // Drawn, and some change with the time of the day.
        let size = CGSize(width: 480, height: 480 / aspect), view = WallpaperView(frame: CGRect(origin: .zero, size: size), template: template)
        let pictures = [8.0, 13, 19.5, 23.5].compactMap { hour -> CGImage? in
            view.show(minute: hour * 60)
            return view.snapshotImage(size: size)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        finish { (pictures, nil) }
    }

    /// Another wallpaper, or a longer line: then other ideas suit.
    private var matchKey: String {
        let clock = host.draft.clock
        return "\(host.picked)|\(screenShape)|\(shownContent.video.map { "\($0.trimStart)|\($0.trimEnd)" } ?? "")|\(clock.showsDate)|\(clock.dateForm)|\(clock.showsWeather)|\(clock.showsBattery)|\(clock.hours)|\(clock.showsSeconds)|\(Widiko.areas)|\(FrontEdits.version)\(shownContent.fit.key)"
    }

    private func showIdea(_ index: Int) {
        guard let idea = match?.ideas[index] else { return }
        match?.index = index
        host.change(refresh: true) {
            // What it tells can have changed since the ideas were made.
            var clock = idea
            let now = $0.clock
            (clock.isOn, clock.showsDate, clock.showsWeather, clock.showsBattery, clock.town) = (now.isOn, now.showsDate, now.showsWeather, now.showsBattery, now.town)
            (clock.hours, clock.showsSeconds, clock.dateForm, clock.moves, clock.dateBehind) = (now.hours, now.showsSeconds, now.dateForm, now.moves, now.dateBehind)
            $0.clock = clock
        }
    }

    // MARK: - Rows

    private func slider(_ id: String, _ title: String, _ range: ClosedRange<Double>, _ value: Double, of usual: Double = 1, _ use: @escaping (Double) -> Void) -> NSView {
        func percent(_ value: Double) -> String { "\(Int((value / usual * 100).rounded()))%" }
        return Form.slider(id, title, range, value, shown: percent(value)) { raw in
            use(raw)
            return percent(raw)
        }.row
    }

    /// The clock in the preview already shows what the mouse points at in the menu.
    private func popup(_ id: String, _ titles: [String], _ selected: Int, _ use: @escaping (inout ClockStyle, Int) -> Void) -> NSPopUpButton {
        let popup = Form.popup(id, titles, selected: selected) { [weak self] index in _ = self?.host.change { use(&$0.clock, index) } }
        let peek = MenuPeek { [weak self] index in
            guard let self else { return }
            var clock = self.host.draft.clock
            if let index { use(&clock, index) }
            self.preview.show(clock: clock)
            CATransaction.flush() // an open menu holds everything else up
        }
        popup.menu?.delegate = peek
        objc_setAssociatedObject(popup, &MenuPeek.key, peek, .OBJC_ASSOCIATION_RETAIN)
        popup.controlSize = .small
        popup.font = Look.font(11)
        popup.widthAnchor.constraint(lessThanOrEqualToConstant: 190).isActive = true
        return popup
    }

    private func menu(_ id: String, _ title: String, _ titles: [String], _ selected: Int, _ use: @escaping (inout ClockStyle, Int) -> Void) -> NSStackView {
        let popup = popup(id, titles, selected, use)
        popup.setAccessibilityLabel(title)
        return Form.row(title, popup)
    }

    /// With a title there is also "none": the first, empty circle.
    private func swatches(_ id: String, _ title: String?, _ colours: [String], _ selected: String?, _ use: @escaping (String?) -> Void) -> NSView {
        let row = SwatchRow(id, (title == nil ? [] : [""]) + colours, selected: selected ?? "", pick: { [weak self] start, use in self?.host.pickColour(start, use) }) { use($0.isEmpty ? nil : $0) }
        guard let title else { return row }
        let name = Form.text(title)
        name.widthAnchor.constraint(equalToConstant: 76).isActive = true
        let whole = NSStackView(views: [name, row])
        whole.distribution = .fill
        row.setHuggingPriority(.init(1), for: .horizontal)
        return whole
    }

    /// What the line with the date tells.
    private func showRow(_ clock: ClockStyle, _ update: @escaping (@escaping Edit) -> Void) -> NSView {
        func pick(_ id: String, _ title: String, _ isOn: Bool, _ use: @escaping (NSControl) -> Void) -> NSButton {
            let button = Form.button(id, title, use)
            button.setButtonType(.pushOnPushOff)
            button.state = isOn ? .on : .off
            button.controlSize = .small
            button.font = Look.font(11)
            button.bezelColor = isOn ? Look.accent : nil
            return button
        }
        var buttons = [pick("clockDate", L("Date"), clock.showsDate) { _ in update { $0.showsDate.toggle() } }]
        buttons.append(pick("clockWeather", L("Weather"), clock.showsWeather) { button in
            guard !clock.showsWeather else { return update { $0.showsWeather = false } }
            (button as? NSButton)?.state = .off
            TownQuestion.ask(from: button, clock.town) { town in update { ($0.town, $0.showsWeather) = (town, true) } }
        })
        if Battery.level != nil { buttons.append(pick("clockBattery", L("Battery"), clock.showsBattery) { _ in update { $0.showsBattery.toggle() } }) }
        let row = Form.row([Form.text(L("Show")), Form.spacer()] + buttons)
        row.spacing = 6
        return row
    }
}

/// One direction of the clock or the date: a slider, a number to type and small steps.
final class ClockPlaceRow: NSStackView, NSTextFieldDelegate {
    enum Part: String, CaseIterable {
        case clockX, clockY, dateX, dateY
        var isDate: Bool { self == .dateX || self == .dateY }
        var isSideways: Bool { self == .clockX || self == .dateX }
    }

    let part: Part
    private let move: (Double) -> Void
    private let slider = NSSlider(value: 0.5, minValue: 0, maxValue: 1, target: nil, action: nil), field = NSTextField(string: ""), stepper = NSStepper()
    private var before = 0.5

    /// The middle, as a part of the screen.
    var value = 0.5 {
        didSet { show() }
    }
    private func show() {
        slider.doubleValue = value
        stepper.doubleValue = value
        // Not while someone is typing in it.
        if field.currentEditor() == nil { field.stringValue = Self.text(value) }
    }
    var isEnabled = true { didSet { [slider, field, stepper].forEach { $0.isEnabled = isEnabled } } }

    init(_ part: Part, _ move: @escaping (Double) -> Void) {
        self.part = part
        self.move = move
        super.init(frame: .zero)
        let title = part.isDate ? L("Date") : L("Clock"), name = Form.text(title + (part.isSideways ? "  ↔" : "  ↕"))
        let label = title + ", " + (part.isSideways ? L("from left to right") : L("from bottom to top"))
        slider.trackFillColor = Look.accent
        slider.controlSize = .small
        // The middle is easy to find here too; the number goes everywhere.
        slider.onUse("place-" + part.rawValue) { [weak self] control in self?.move(abs(control.doubleValue - 0.5) < 0.008 ? 0.5 : control.doubleValue) }
        (stepper.minValue, stepper.maxValue, stepper.increment, stepper.valueWraps) = (0, 1, 0.001, false)
        stepper.controlSize = .small
        stepper.onUse("placeStep-" + part.rawValue) { [weak self] control in
            self?.field.abortEditing()
            self?.move(control.doubleValue)
        }
        field.identifier = NSUserInterfaceItemIdentifier("placeNumber-" + part.rawValue)
        field.delegate = self
        field.alignment = .right
        field.controlSize = .small
        field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        field.toolTip = L("Percent of the screen; 50 is the middle")
        for control in [slider, field, stepper] { control.setAccessibilityLabel(label) }
        name.widthAnchor.constraint(equalToConstant: 76).isActive = true
        field.widthAnchor.constraint(equalToConstant: 44).isActive = true
        [name, slider, field, stepper].forEach(addArrangedSubview)
        spacing = 8
        alignment = .centerY
        setCustomSpacing(3, after: field)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func text(_ value: Double) -> String { String(format: "%.1f", locale: Locale(identifier: VideoStore.shared.settings.language.code), value * 100) }
    /// With a comma or a point, with or without %.
    static func number(_ text: String) -> Double? {
        let plain = text.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
        return Double(plain).flatMap { $0.isFinite ? min(max($0 / 100, 0), 1) : nil }
    }

    func controlTextDidBeginEditing(_ note: Notification) { before = value }
    // Right away, so Save never misses what was typed.
    func controlTextDidChange(_ note: Notification) { if let new = Self.number(field.stringValue) { move(new) } }
    func controlTextDidEndEditing(_ note: Notification) { DispatchQueue.main.async { [weak self] in self?.show() } }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        func step(_ size: Double) {
            move(min(max(value + size, 0), 1))
            textView.string = Self.text(value)
            textView.selectAll(nil)
        }
        switch command {
        case #selector(NSResponder.insertNewline(_:)): // not the Save button
            window?.makeFirstResponder(nil)
        case #selector(NSResponder.cancelOperation(_:)):
            move(before)
            field.abortEditing()
            window?.makeFirstResponder(nil)
            show()
        case #selector(NSResponder.moveUp(_:)): step(0.001)
        case #selector(NSResponder.moveDown(_:)): step(-0.001)
        case #selector(NSResponder.moveUpAndModifySelection(_:)): step(0.01)
        case #selector(NSResponder.moveDownAndModifySelection(_:)): step(-0.01)
        default: return false
        }
        return true
    }
}

/// Tells which item of a menu the mouse points at, and `nil` when it closes.
final class MenuPeek: NSObject, NSMenuDelegate {
    static var key: UInt8 = 0
    private let show: (Int?) -> Void
    init(_ show: @escaping (Int?) -> Void) { self.show = show }
    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) { show(item.flatMap { $0.isSeparatorItem ? nil : $0.tag }) }
    func menuDidClose(_ menu: NSMenu) { show(nil) }
}

/// A small picture of a kind of clock, in the letters that were chosen.
final class ClockKindButton: NSButton {
    private let face: CGImage?

    init(_ kind: ClockStyle.Kind, _ style: ClockStyle, _ choose: @escaping () -> Void) {
        var small = ClockStyle()
        (small.kind, small.letters, small.family, small.thickness) = (kind, style.letters, style.family, max(style.thickness, 3))
        let drawing = ClockDrawing(style: small, moment: .init(language: VideoStore.shared.settings.language.code)), wish = drawing.size(40)
        let height = 40 * min(50 / wish.width, 30 / wish.height)
        let edge = drawing.edge(height)
        face = drawing.picture(height, scale: 2)
        faceSize = CGSize(width: drawing.size(height).width + 2 * edge, height: drawing.size(height).height + 2 * edge)
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        toolTip = kind.label
        setAccessibilityLabel(kind.label)
        isChosen = kind == style.kind
        setAccessibilityValue(isChosen ? 1 : 0)
        heightAnchor.constraint(equalToConstant: 40).isActive = true
        onUse("clockKind" + kind.rawValue) { _ in choose() }
    }

    private let faceSize: CGSize
    private var isChosen = false

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func draw(_ dirtyRect: NSRect) {
        let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: min(Look.corner(), 10), yRadius: min(Look.corner(), 10))
        NSColor.black.withAlphaComponent(0.45).setFill()
        box.fill()
        if isChosen {
            Look.accent.setStroke()
            box.lineWidth = 2
            box.stroke()
        }
        guard let face else { return }
        // Smaller in a narrow window.
        let fit = min(1, (bounds.width - 6) / faceSize.width), size = CGSize(width: faceSize.width * fit, height: faceSize.height * fit)
        NSImage(cgImage: face, size: size).draw(in: NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height))
    }
}

/// Finds a font by (part of) its name: only the fonts that match stay in the
/// Letters menu, and Return chooses the first one.
final class FontSearchField: NSSearchField, NSSearchFieldDelegate {
    /// Kept while the page is built again after a choice.
    static var text = ""
    private weak var popup: NSPopUpButton?
    private let firstTag: Int

    init(_ popup: NSPopUpButton, firstTag: Int) {
        self.popup = popup
        self.firstTag = firstTag
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("clockFontSearch")
        placeholderString = L("Search fonts")
        toolTip = L("Type part of a font name, then choose it at Letters, or press Return for the first one.")
        setAccessibilityLabel(L("Search fonts"))
        controlSize = .small
        font = Look.font(11)
        sendsSearchStringImmediately = true
        delegate = self
        stringValue = Self.text
        filter()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The fonts that are still in the menu.
    var matches: [NSMenuItem] {
        popup?.itemArray.filter { $0.tag >= firstTag && !$0.isSeparatorItem && !$0.isHidden } ?? []
    }

    func controlTextDidChange(_ notification: Notification) {
        Self.text = stringValue
        filter()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        guard !stringValue.isEmpty, let popup, let first = matches.first else { NSSound.beep(); return true }
        popup.select(first)
        popup.sendAction(popup.action, to: popup.target)
        return true
    }

    private func filter() {
        let wanted = Self.squash(stringValue)
        for item in popup?.itemArray ?? [] where item.tag >= firstTag && !item.isSeparatorItem {
            item.isHidden = !wanted.isEmpty && !Self.squash(item.title).contains(wanted)
        }
        // Nothing found: the text says so by its colour, the menu keeps the own styles.
        textColor = !wanted.isEmpty && matches.isEmpty ? .systemRed : .labelColor
    }

    /// "times new" finds "Times New Roman", "avenir" finds "Avenir Next", "e" finds "é".
    private static func squash(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).filter { !$0.isWhitespace }
    }
}
