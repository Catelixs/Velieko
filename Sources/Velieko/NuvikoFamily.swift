import AppKit
import SwiftUI

// Nuviko Family, version 1. The same file in every app of the family; copy it as it is from Nuviko/Shared.
//
// Someone who downloaded one app on its own sees, once, which other apps there are and that Nuviko installs them all.
// Friendly, not pushy:
//   - only once ever, and not at the first starts, when people are still finding their way;
//   - never when Nuviko is already installed: then they know;
//   - nothing goes online until someone clicks a link, and nothing is counted.
// `soon: true` until an app has a release on GitHub: then it shows "Soon" instead of a link that goes nowhere.
// It has its own texts (English and Dutch), so it needs nothing from the app it is in.

enum NuvikoFamily {
    private struct App {
        let name, bundleID, repository, symbol: String
        let colours: (UInt32, UInt32)
        let en, nl: String
        var soon = false
    }

    private static let nuviko = App(name: "Nuviko", bundleID: "io.github.catelixs.nuviko", repository: "catelixs/Nuviko", symbol: "square.grid.2x2.fill",
                                    colours: (0x6C6BFF, 0xB04CF0), en: "Installs and updates all these apps with one click.",
                                    nl: "Installeert en werkt al deze apps bij met één klik.", soon: true)
    private static let apps = [
        App(name: "Velieko", bundleID: "io.github.catelixs.velieko", repository: "catelixs/Velieko", symbol: "photo.on.rectangle.angled",
            colours: (0x3FA9F5, 0x7A4DFF), en: "Live wallpapers: your own videos and photos, with a clock.", nl: "Bewegende achtergronden: je eigen video's en foto's, met een klok."),
        App(name: "Curviko", bundleID: "io.github.catelixs.curviko", repository: "catelixs/Curviko", symbol: "cursorarrow.motionlines",
            colours: (0xFF9F2E, 0xFF5CA8), en: "Cursors, trails, click effects and a little buddy.", nl: "Cursors, sporen, klikeffecten en een vriendje dat je muis volgt."),
        App(name: "Widiko", bundleID: "io.github.catelixs.widiko", repository: "catelixs/Widiko", symbol: "square.grid.2x2",
            colours: (0x34C76A, 0x0A84FF), en: "Widgets you design yourself: clocks, weather, photos.", nl: "Widgets die je zelf ontwerpt: klokken, weer, foto's."),
        App(name: "Ikooniko", bundleID: "io.github.catelixs.ikooniko", repository: "catelixs/Ikooniko", symbol: "app.gift.fill",
            colours: (0x6FD3FF, 0xB04CF0), en: "Other icons for your apps and folders, and folder colours.", nl: "Andere iconen voor je apps en mappen, en gekleurde mappen.", soon: true),
        App(name: "Dockiko", bundleID: "io.github.catelixs.dockiko", repository: "catelixs/Dockiko", symbol: "dock.rectangle",
            colours: (0xFFC83D, 0xFF6A3D), en: "Make your Dock your own.", nl: "Maak je Dock van jezelf.", soon: true),
    ]

    private static let startsKey = "nuvikoFamilyStarts", shownKey = "nuvikoFamilyShown"
    private static var window: NSWindow?

    /// Call once at launch. Shows the window at the third start, a little later, if it never showed before.
    /// Tests pass `isOn: false`. `dutch` follows the language of the app; without it, the language of the Mac.
    @MainActor static func start(isOn: Bool = true, dutch: (() -> Bool)? = nil) {
        let defaults = UserDefaults.standard
        guard isOn, !defaults.bool(forKey: shownKey) else { return }
        let starts = defaults.integer(forKey: startsKey) + 1
        defaults.set(starts, forKey: startsKey)
        guard starts >= 3, !isInstalled(nuviko.bundleID) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) {
            // Not in the middle of something: only when the app is in front.
            guard NSApp.isActive, !defaults.bool(forKey: shownKey) else { return }
            show(dutch: dutch?() ?? isDutchMac)
        }
    }

    /// Also for a menu item such as "More apps…".
    @MainActor static func show(dutch: Bool = isDutchMac) {
        UserDefaults.standard.set(true, forKey: shownKey)
        if let window { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let new = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 420), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        new.titlebarAppearsTransparent = true
        new.titleVisibility = .hidden
        new.isReleasedWhenClosed = false
        new.contentView = NSHostingView(rootView: FamilyView(dutch: dutch) { new.close() })
        new.center()
        window = new
        new.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static var isDutchMac: Bool { Locale.preferredLanguages.first?.hasPrefix("nl") ?? false }

    private static func isInstalled(_ bundleID: String) -> Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil }

    private static func colour(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }

    private struct FamilyView: View {
        let dutch: Bool
        let close: () -> Void
        private var me: String? { Bundle.main.bundleIdentifier }

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                Text(dutch ? "Meer apps van dezelfde makers" : "More apps from the same makers").font(.system(size: 18, weight: .bold))
                Text(dutch ? "Klein, gratis en zonder tracking. Ze hebben dezelfde stijl en werken samen."
                           : "Small, free and without tracking. They share one style and work together.")
                    .font(.system(size: 12)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                row(nuviko, highlighted: true)
                Divider()
                ForEach(apps.filter { $0.bundleID != me }, id: \.name) { row($0, highlighted: false) }
                Spacer(minLength: 0)
                HStack {
                    Text(dutch ? "Dit zie je maar één keer." : "You only see this once.").font(.system(size: 11)).foregroundColor(.secondary)
                    Spacer()
                    Button(dutch ? "Sluiten" : "Close", action: close).keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 22).padding(.top, 30).padding(.bottom, 18)
            .frame(width: 460)
        }

        private func row(_ app: App, highlighted: Bool) -> some View {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 9)
                    .fill(LinearGradient(colors: [colour(app.colours.0), colour(app.colours.1)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 38, height: 38)
                    .overlay(Image(systemName: app.symbol).font(.system(size: 17, weight: .semibold)).foregroundColor(.white))
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(.system(size: 13, weight: .semibold))
                    Text(dutch ? app.nl : app.en).font(.system(size: 11.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if app.soon {
                    Text(dutch ? "Binnenkort" : "Soon").font(.system(size: 11)).foregroundColor(.secondary)
                } else if isInstalled(app.bundleID) {
                    Text(dutch ? "Geïnstalleerd" : "Installed").font(.system(size: 11)).foregroundColor(.secondary)
                } else if highlighted {
                    Button(dutch ? "Download" : "Download") { open("https://github.com/\(app.repository)/releases/latest/download/\(app.name).dmg") }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button(dutch ? "Bekijk" : "View") { open("https://github.com/\(app.repository)") }
                }
            }
            .padding(highlighted ? 10 : 0)
            .background(highlighted ? RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.1)) : nil)
        }

        private func open(_ link: String) {
            // Only fixed addresses on github.com; nothing about this Mac goes along.
            if let url = URL(string: link), url.host == "github.com" { NSWorkspace.shared.open(url) }
        }
    }
}
