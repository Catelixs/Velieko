import AppKit
import SwiftUI

// Nuviko Coffee, version 1. The same file in every app of the family; copy it as it is from Nuviko/Shared.
//
// "☕ Buy us a coffee": for whoever likes the apps and wants to treat the makers (ko-fi.com/catelixs).
// Friendly, not pushy:
//   - everything stays free; it is a small link, never a window, never a reminder;
//   - CoffeeNote has a little ×: clicked away, it stays away until the next version of the app;
//   - CoffeeButton is the quiet spot in Settings or About that is always there, for whoever looks for it;
//   - nothing goes online until someone clicks the link, and nothing is counted, not even the ×.
// It has its own texts (English and Dutch), so it needs nothing from the app it is in.
//
// Use:
//   CoffeeNote()                    // a small link with a ×, for example at the bottom of the main window
//   CoffeeNote(dutch: isDutch)      // follow the language of the app
//   CoffeeButton(dutch: isDutch)    // always there, for the About part of the settings

enum NuvikoCoffee {
    static let page = URL(string: "https://ko-fi.com/catelixs")!
    /// The version the note was clicked away in; a new version shows it again.
    static let hiddenKey = "nuvikoCoffeeHiddenIn"
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    static var isDutchMac: Bool { Locale.preferredLanguages.first?.hasPrefix("nl") ?? false }

    static func open() { NSWorkspace.shared.open(page) }
    static func title(dutch: Bool) -> String { dutch ? "☕ Trakteer ons op een koffie" : "☕ Buy us a coffee" }
}

/// The small link with a ×. Away until the next version once someone clicks the ×.
struct CoffeeNote: View {
    let dutch: Bool
    @AppStorage(NuvikoCoffee.hiddenKey) private var hiddenIn = ""

    init(dutch: Bool = NuvikoCoffee.isDutchMac) { self.dutch = dutch }

    var body: some View {
        if hiddenIn != NuvikoCoffee.version {
            HStack(spacing: 5) {
                Button(NuvikoCoffee.title(dutch: dutch)) { NuvikoCoffee.open() }
                    .buttonStyle(.link)
                    .help(dutch ? "Alles blijft gratis. Opent Ko-fi in je browser." : "Everything stays free. Opens Ko-fi in your browser.")
                Button { hiddenIn = NuvikoCoffee.version } label: {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                }
                .buttonStyle(.plain)
                .foregroundColor(.secondary)
                .help(dutch ? "Verbergen tot de volgende versie" : "Hide until the next version")
                .accessibilityLabel(dutch ? "Verbergen tot de volgende versie" : "Hide until the next version")
            }
        }
    }
}

/// Always there: for the About part of the settings.
struct CoffeeButton: View {
    let dutch: Bool
    init(dutch: Bool = NuvikoCoffee.isDutchMac) { self.dutch = dutch }

    var body: some View {
        Button(NuvikoCoffee.title(dutch: dutch)) { NuvikoCoffee.open() }
            .help(dutch ? "Alles blijft gratis. Opent Ko-fi in je browser." : "Everything stays free. Opens Ko-fi in your browser.")
    }
}
