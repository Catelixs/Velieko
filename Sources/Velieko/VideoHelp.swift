import AppKit

/// For who has no video yet: where to get one that may be used, and what to do with it. Velieko only shows
/// the way to these sites; it takes nothing from them, and opens one only when you click it.
enum VideoHelp {
    /// Sites with videos anyone may use for free, without an account or naming the maker.
    static let sites: [(name: String, page: URL)] = [
        ("Pexels", URL(string: "https://www.pexels.com/videos/")!),
        ("Pixabay", URL(string: "https://pixabay.com/videos/")!),
        ("Coverr", URL(string: "https://coverr.co/")!),
    ]

    private(set) static weak var shown: NSPopover?
    /// The self-test looks at what would open, instead of opening it.
    static var open: (URL) -> Void = { NSWorkspace.shared.open($0) }

    /// `isSmall`: only a question mark, where the row is already full.
    static func button(isSmall: Bool) -> NSButton {
        let title = L("How do I get a video?")
        let button = isSmall ? NSButton(title: "", target: nil, action: nil) : PillButton(frame: .zero)
        button.controlSize = .small
        if isSmall {
            button.bezelStyle = .helpButton
            button.toolTip = title
            button.setAccessibilityLabel(title)
        } else {
            button.title = title
            button.font = Look.heading(11, .semibold)
        }
        button.onUse("videoHelp") { show(from: $0) }
        return button
    }

    private static func show(from view: NSView) {
        func step(_ number: Int, _ text: String) -> NSView {
            let mark = NSImageView(image: NSImage(systemSymbolName: "\(number).circle.fill", accessibilityDescription: "\(number)") ?? NSImage())
            mark.symbolConfiguration = .init(pointSize: 13, weight: .medium).applying(.init(paletteColors: [.white, .controlAccentColor]))
            mark.setContentHuggingPriority(.required, for: .horizontal)
            let label = Form.note(text)
            label.font = Look.font(12)
            label.textColor = .labelColor
            let row = Form.row([mark, label])
            row.spacing = 7
            row.alignment = .firstBaseline
            return row
        }
        let links = Form.row(sites.enumerated().map { index, site in
            let button = Form.button("videoSite\(index)", site.name) { _ in open(site.page) }
            button.image = NSImage(systemSymbolName: "arrow.up.forward", accessibilityDescription: nil)
            button.imagePosition = .imageTrailing
            button.toolTip = site.page.absoluteString
            return button
        })
        links.distribution = .fillEqually
        let page = Form.column([
            Form.text(L("How do I get a video?"), weight: .semibold),
            step(1, L("Open one of these sites. You may use their free videos on your Mac.")),
            links,
            OfflineBar(.other(en: "These sites open once you are online again.", nl: "Deze sites openen weer zodra je online bent.")),
            step(2, L("Choose a wide video in which the camera stands still, and download it (.mp4). Full HD is enough for most screens; 4K is sharper.")),
            step(3, L("Drag the video from your Downloads folder into this window.")),
            Form.note(L("A video you made yourself with your phone or camera works too.")),
            Form.note(L("Velieko can't fetch videos from YouTube: YouTube doesn't allow it, and they belong to their makers. May you use someone's video? Then ask for the file itself.")),
        ], spacing: 11)
        shown = Form.popover(page, width: 340, inset: 16, from: view)
    }
}
