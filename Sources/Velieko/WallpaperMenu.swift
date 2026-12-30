import AppKit

/// "Wallpaper" in the menu bar: all your wallpapers with a small picture. One click and it is on
/// the desktop, without opening the window. Filled each time it opens, so it is never behind.
final class WallpaperMenu: NSMenu, NSMenuDelegate {
    private let choose: (String) -> Void

    init(_ choose: @escaping (String) -> Void) {
        self.choose = choose
        super.init(title: L("Wallpaper"))
        delegate = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let settings = VideoStore.shared.settings, shown = Place.all.first.flatMap(settings.choice(at:))
        func entry(_ choice: String, _ title: String) -> NSMenuItem {
            let item = ActionItem(title) { [choose] in choose(choice) }
            item.representedObject = choice
            item.state = choice == shown ? .on : .off
            // Room for the picture from the start, so the menu does not jump when it arrives.
            item.image = NSImage(size: Self.pictureSize)
            WallpaperTab.loadPicture(of: choice, settings) { [weak item] in if let picture = $0 { item?.image = Self.small(picture) } }
            return item
        }
        let own = settings.playlist.filter(\.fileExists).map { entry($0.id.uuidString, Self.short($0.title)) }
        items = own + (own.isEmpty ? [] : [.separator()])
            + WallpaperTemplates.all.map { entry(WallpaperSettings.Choice.template($0.id), $0.title) }
    }

    private static let pictureSize = NSSize(width: 44, height: 25)

    /// A very long name would make the menu as wide as the screen.
    private static func short(_ title: String) -> String { { $0.count > 40 ? $0.prefix(39) + "…" : $0 }(title.shortened(to: 41)) }

    /// Filled, with round corners.
    private static func small(_ picture: CGImage) -> NSImage {
        NSImage(size: pictureSize, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext, picture.width > 0, picture.height > 0 else { return false }
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).addClip()
            let scale = max(rect.width / CGFloat(picture.width), rect.height / CGFloat(picture.height))
            let size = CGSize(width: CGFloat(picture.width) * scale, height: CGFloat(picture.height) * scale)
            context.interpolationQuality = .high
            context.draw(picture, in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
            return true
        }
    }
}
