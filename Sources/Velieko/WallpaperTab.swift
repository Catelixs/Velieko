import AppKit
import AVFoundation

/// Preview with its options on top, all wallpapers below. Everything here only
/// changes the draft; the desktop follows after Save.
final class WallpaperTab: NSView {
    private unowned let host: SettingsWindowController
    let preview = WallpaperPreviewView()
    private let gallery = GalleryView()
    private let options = NSView()
    private let listenButton = NSButton()
    private var shownLibrary: [String]?
    private var shownOptions: String?
    private var durations: [UUID: Double] = [:]

    init(host: SettingsWindowController) {
        self.host = host
        super.init(frame: .zero)
        options.translatesAutoresizingMaskIntoConstraints = false
        let panel = Form.panel(options)

        listenButton.isBordered = false
        listenButton.imagePosition = .imageOnly
        listenButton.contentTintColor = .white
        listenButton.wantsLayer = true
        listenButton.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.5).cgColor
        listenButton.layer?.cornerRadius = 15
        listenButton.toolTip = L("Listen")
        listenButton.setAccessibilityLabel(L("Listen"))
        listenButton.translatesAutoresizingMaskIntoConstraints = false
        listenButton.onUse("listen") { [weak host] _ in host.map { $0.isListening.toggle() } }

        [preview, panel, gallery, listenButton].forEach(addSubview)
        let share = preview.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.54)
        share.priority = .init(490)
        NSLayoutConstraint.activate([
            preview.topAnchor.constraint(equalTo: topAnchor),
            preview.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            preview.heightAnchor.constraint(equalTo: preview.widthAnchor, multiplier: 9.0 / 16.0),
            share,
            panel.topAnchor.constraint(equalTo: preview.topAnchor),
            panel.bottomAnchor.constraint(equalTo: preview.bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: preview.trailingAnchor, constant: 16),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            gallery.topAnchor.constraint(equalTo: preview.bottomAnchor, constant: 16),
            gallery.leadingAnchor.constraint(equalTo: leadingAnchor),
            gallery.trailingAnchor.constraint(equalTo: trailingAnchor),
            gallery.bottomAnchor.constraint(equalTo: bottomAnchor),
            gallery.heightAnchor.constraint(greaterThanOrEqualToConstant: 190),
            listenButton.trailingAnchor.constraint(equalTo: preview.trailingAnchor, constant: -10),
            listenButton.bottomAnchor.constraint(equalTo: preview.bottomAnchor, constant: -10),
            listenButton.widthAnchor.constraint(equalToConstant: 30),
            listenButton.heightAnchor.constraint(equalToConstant: 30)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Shows the draft after another wallpaper was chosen or Cancel was pressed.
    func refresh() {
        let draft = host.draft
        let library = draft.playlist.map { "\($0.id)\($0.path)" } + ["\(draft.mode == .video)", "\(draft.rotationEnabled)|\(draft.rotationIntervalMinutes)|\(draft.rotationShuffle)"]
        if library != shownLibrary {
            shownLibrary = library
            buildGallery()
        }
        let key = "\(host.picked)|\(host.pickedVideo.map { "\($0)" } ?? "")|\(host.places.map(\.label).sorted())|\(WallpaperScreen.all.map(\.key))"
        if key != shownOptions {
            shownOptions = key
            buildOptions()
        }
        refreshMarks()
        refreshPreview()
    }

    /// A control now shows something else than what was built, so the next
    /// refresh (after Cancel, for example) has to build it again.
    func valuesChanged() {
        shownLibrary = nil
        shownOptions = nil
        refreshPreview()
    }

    /// Only a value changed (a slider is being dragged): leave the controls alone.
    func refreshPreview() {
        let shown = host.draft.content(of: host.picked) ?? host.draft.mainContent
        preview.show(shown, audible: host.isListening)
        listenButton.isHidden = host.pickedVideo == nil || shown.movie == nil || shown.movie?.volume == 0
        listenButton.image = NSImage(systemSymbolName: host.isListening ? "speaker.wave.2.fill" : "speaker.slash.fill", accessibilityDescription: nil)
    }

    private func refreshMarks() {
        let saved = VideoStore.shared.settings, all = Place.all.map { ($0, saved.choice(at: $0)) }
        for card in gallery.cards {
            let choice = card.choice
            card.isSelected = choice == host.picked
            card.places = all.filter { $0.1 != nil && $0.1 == choice }.map(\.0)
        }
    }

    // MARK: - Gallery

    private func buildGallery() {
        let draft = host.draft
        var videos = draft.playlist.map { item -> WallpaperCardView in
            let found = FileManager.default.fileExists(atPath: item.path)
            let card = WallpaperCardView(.video(item.id), title: found ? item.title : L("File not found"))
            VideoThumbnails.load(item) { [weak card] in card?.setPicture($0) }
            card.onClick = { [weak self] _ in self?.host.choose(item.id.uuidString) }
            card.onRemove = { [weak self] in self?.host.askToRemove(item) }
            return card
        }
        let add = WallpaperCardView(.add, title: L("Add video or photo"))
        add.onClick = { [weak self] in self?.host.showAddMenu(from: $0) }
        videos.append(add)
        let templates = WallpaperTemplates.all.map { template -> WallpaperCardView in
            let card = WallpaperCardView(.template(template.id), title: template.title)
            if let video = template.video {
                VideoThumbnails.load(video) { [weak card] in card?.setPicture($0) }
            } else {
                card.setPicture(template.picture(pixels: 480) ?? Self.drawnPicture(template))
            }
            card.onClick = { [weak self] _ in self?.host.choose(WallpaperSettings.Choice.template(template.id)) }
            return card
        }
        gallery.show([(videosHeader(draft), videos), (Form.row([Form.text(L("Templates"), weight: .semibold), Form.spacer()]), templates)])
    }

    private static var drawnPictures: [String: CGImage] = [:]

    private static func drawnPicture(_ template: WallpaperTemplate) -> CGImage? {
        if let image = drawnPictures[template.id] { return image }
        let size = CGSize(width: 480, height: 270)
        let view = WallpaperView(frame: CGRect(origin: .zero, size: size), template: template)
        view.show(minute: 19.5 * 60) // shows most of what it can do
        let image = view.snapshotImage(size: size)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        drawnPictures[template.id] = image
        return image
    }

    /// "My videos" with the option to switch between them by itself.
    private func videosHeader(_ draft: WallpaperSettings) -> NSView {
        var views: [NSView] = [Form.text(L("My videos and photos"), weight: .semibold), Form.spacer()]
        if draft.mode == .video, draft.playlist.count > 1 {
            if draft.rotationEnabled {
                var minutes: [Double] = [1, 5, 10, 15, 30, 60]
                if !minutes.contains(draft.rotationIntervalMinutes) { minutes.insert(draft.rotationIntervalMinutes, at: 0) }
                let every = Form.popup("rotationInterval", minutes.map { L("%d min", max(1, Int($0))) },
                                       selected: minutes.firstIndex(of: draft.rotationIntervalMinutes) ?? 0) { [weak self] index in
                    self?.host.change { $0.rotationIntervalMinutes = minutes[index] }
                }
                every.controlSize = .small
                every.font = .systemFont(ofSize: 11)
                let random = NSButton(checkboxWithTitle: L("Random order"), target: nil, action: nil)
                random.controlSize = .small
                random.font = .systemFont(ofSize: 12)
                random.state = draft.rotationShuffle ? .on : .off
                random.onUse("rotationRandom") { [weak self] control in
                    self?.host.change { $0.rotationShuffle = (control as! NSButton).state == .on }
                }
                views += [random, Form.text(L("Every"), size: 12, secondary: true), every]
            }
            views.append(Form.text(L("Switch automatically"), size: 12, secondary: true))
            let toggle = NSSwitch()
            toggle.controlSize = .small
            toggle.state = draft.rotationEnabled ? .on : .off
            toggle.setAccessibilityLabel(L("Switch automatically"))
            toggle.onUse("rotation") { [weak self] control in
                self?.host.change(refresh: true) { $0.rotationEnabled = (control as! NSSwitch).state == .on }
            }
            views.append(toggle)
        }
        return Form.row(views)
    }

    // MARK: - Options of the chosen wallpaper

    private func buildOptions() {
        options.subviews.forEach { $0.removeFromSuperview() }
        let video = host.pickedVideo
        let template = WallpaperTemplates.template(id: String(host.picked.dropFirst(9)))
        let heading = Form.row([title(video?.title ?? template.title), Form.spacer(),
                                icon("share", "square.and.arrow.up", L("Share")) { [weak self] in self?.host.showShareMenu(from: $0) }])
        heading.spacing = 14
        if let video {
            heading.addArrangedSubview(icon("remove", "trash", L("Remove…")) { [weak self] _ in self?.host.askToRemove(video) })
        }
        let subtitle = Form.text(video.map { $0.isPhoto ? L("Photo") : L("Video") } ?? L(template.blurb), size: 12, secondary: true)
        let places = Form.row(Place.all.enumerated().map { index, place in
            let id: String
            switch place {
            case .screen: id = "screen\(index)"
            case .lock: id = "lockScreen"
            case .saver: id = "screenSaver"
            }
            return PlaceButton(place, id: id, isOn: host.places.contains(place)) { [weak self] in self?.host.show($0, at: place) }
        })
        places.distribution = .fillEqually
        places.spacing = 8
        let rows = video.map { $0.isPhoto ? photoOptions($0) : videoOptions($0, subtitle) } ?? []
        let showOn = Form.text(L("Show on"), size: 12, weight: .medium)
        let column = Form.column([heading, subtitle, showOn, places] + rows + [Form.spacer()], spacing: 8)
        column.setCustomSpacing(2, after: heading)
        column.setCustomSpacing(12, after: subtitle)
        column.setCustomSpacing(6, after: showOn)
        column.setCustomSpacing(14, after: places)
        options.addSubview(column)
        column.pin(to: options)
    }

    private func icon(_ id: String, _ symbol: String, _ title: String, _ action: @escaping (NSControl) -> Void) -> NSButton {
        let button = Form.button(id, "", action)
        button.isBordered = false
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = title
        button.setAccessibilityLabel(title)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }

    private func title(_ string: String) -> NSTextField {
        let label = Form.text(string, size: 16, weight: .semibold)
        label.toolTip = string
        return label
    }

    private func edit(_ item: VideoItem, _ change: @escaping (inout VideoItem) -> Void) {
        host.change { draft in
            guard let index = draft.playlist.firstIndex(where: { $0.id == item.id }) else { return }
            change(&draft.playlist[index])
        }
    }

    private func percent(_ value: Double) -> String { value == 0 ? L("Off") : "\(Int((value * 100).rounded()))%" }

    private func photoOptions(_ item: VideoItem) -> [NSView] {
        let effects = TemplateAnimation.forPhotos
        let amount = Form.slider("amount", L("Amount"), 0.2...2, item.amount, shown: percent(item.amount)) { [weak self] raw in
            let value = (raw * 20).rounded() / 20
            self?.edit(item) { $0.amount = value }
            return self?.percent(value) ?? ""
        }
        amount.slider.isEnabled = item.effect != .none
        let effect = Form.menu("effect", L("Effect"), effects.map(\.label), selected: effects.firstIndex(of: item.effect) ?? 0) { [weak self, weak slider = amount.slider] index in
            slider?.isEnabled = effects[index] != .none
            self?.edit(item) { $0.effect = effects[index] }
        }
        let zoom = Form.toggle("zooms", L("Moves slowly"), item.zooms) { [weak self] control in
            self?.edit(item) { $0.zooms = control.state == .on }
        }
        return [effect, amount.row, zoom]
    }

    private func videoOptions(_ item: VideoItem, _ subtitle: NSTextField) -> [NSView] {
        func edit(_ change: @escaping (inout VideoItem) -> Void) { self.edit(item, change) }
        func percent(_ value: Double) -> String { self.percent(value) }
        func times(_ value: Double) -> String { String(format: "%g×", (value * 100).rounded() / 100) }

        let volume = Form.slider("volume", L("Volume"), 0...1, item.volume, shown: percent(item.volume)) { [weak self] raw in
            let value = raw < 0.01 ? 0 : raw
            self?.host.isListening = value > 0
            edit { $0.volume = value }
            return percent(value)
        }
        let speed = Form.slider("speed", L("Speed"), 0.25...2, item.speed, shown: times(item.speed)) { raw in
            let value = (raw * 20).rounded() / 20
            edit { $0.speed = value }
            return times(value)
        }

        // Start and end keep at least a second between them.
        weak var endSlider: NSSlider?
        weak var startSlider: NSSlider?
        let start = Form.slider("start", L("Start"), 0...1, 0, shown: "0:00") { raw in
            let limit = max(0, (endSlider?.doubleValue ?? raw) - 1)
            let value = min(raw, limit)
            if value != raw { startSlider?.doubleValue = value }
            edit { $0.trimStart = value }
            return Self.time(value)
        }
        let end = Form.slider("end", L("End"), 0...1, 1, shown: "0:00") { raw in
            guard let slider = endSlider else { return "" }
            let value = min(max(raw, (startSlider?.doubleValue ?? 0) + 1), slider.maxValue)
            if value != raw { slider.doubleValue = value }
            edit { $0.trimEnd = value >= slider.maxValue - 0.05 ? 0 : value }
            return Self.time(value)
        }
        startSlider = start.slider
        endSlider = end.slider
        start.slider.isEnabled = false
        end.slider.isEnabled = false
        loadDuration(of: item) { [weak subtitle, weak startLabel = start.label, weak endLabel = end.label] seconds in
            guard let startSlider, let endSlider, seconds > 1 else { return }
            subtitle?.stringValue = L("Video · %@", Self.time(seconds))
            startSlider.maxValue = seconds
            endSlider.maxValue = seconds
            startSlider.doubleValue = item.trimStart
            endSlider.doubleValue = item.trimEnd > 0 ? item.trimEnd : seconds
            startLabel?.stringValue = Self.time(startSlider.doubleValue)
            endLabel?.stringValue = Self.time(endSlider.doubleValue)
            startSlider.isEnabled = true
            endSlider.isEnabled = true
        }

        return [volume.row, speed.row, start.row, end.row]
    }

    private func loadDuration(of item: VideoItem, _ completion: @escaping (Double) -> Void) {
        if let known = durations[item.id] { return completion(known) }
        Task { @MainActor [weak self] in
            let seconds = (try? await AVURLAsset(url: URL(fileURLWithPath: item.path)).load(.duration)).map(CMTimeGetSeconds) ?? 0
            guard seconds.isFinite else { return }
            self?.durations[item.id] = seconds
            completion(seconds)
        }
    }

    private static func time(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}
