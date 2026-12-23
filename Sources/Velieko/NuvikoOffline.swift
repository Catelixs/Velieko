import Network
import SwiftUI

// Nuviko Offline, version 1. The same file in every app of the family; copy it as it is from Nuviko/Shared.
//
// When something needs the internet and the Mac is offline, the app says so kindly, at that spot:
// "You are offline. The weather comes back when you are online again." Instead of an error, an empty box or a spinner.
//   - It asks nothing online itself: macOS tells whether there is a network (NWPathMonitor). Nothing is sent or counted.
//   - Only where internet is needed: weather, update checks, downloads. Everything that works offline says nothing.
//   - It disappears by itself as soon as the Mac is online again; nobody has to click anything.
// It has its own texts (English and Dutch), so it needs nothing from the app it is in.
//
// Use:
//   OfflineNotice(.weather)                       // a small orange bar, only while offline
//   OfflineNotice(.updates, dutch: isDutch)       // follow the language of the app
//   OfflineNotice(.other(en: "Sharing needs the internet.", nl: "Delen heeft internet nodig."))
//   if NuvikoOnline.shared.isOnline { … }          // for code: skip a question that cannot work now
// Try it in a debug build without going offline: NUVIKO_OFFLINE=1.

/// Whether the Mac has a network right now, as macOS sees it.
final class NuvikoOnline: ObservableObject {
    static let shared = NuvikoOnline()
    @Published private(set) var isOnline = true
    private let monitor = NWPathMonitor()

    private init() {
        #if DEBUG
        // To see the notices without pulling the plug: NUVIKO_OFFLINE=1 (debug builds only).
        if ProcessInfo.processInfo.environment["NUVIKO_OFFLINE"] == "1" { isOnline = false; return }
        #endif
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            DispatchQueue.main.async { if self?.isOnline != online { self?.isOnline = online } }
        }
        monitor.start(queue: DispatchQueue(label: "io.github.catelixs.online"))
    }
}

/// A small notice that is only there while the Mac is offline.
struct OfflineNotice: View {
    enum What {
        /// The weather (Open-Meteo).
        case weather
        /// Looking for a new version of the app.
        case updates
        /// Installing or downloading.
        case downloads
        /// Something else, in the words of the app.
        case other(en: String, nl: String)
    }

    let what: What
    let dutch: Bool
    @ObservedObject private var online = NuvikoOnline.shared

    init(_ what: What, dutch: Bool = Locale.preferredLanguages.first?.hasPrefix("nl") ?? false) {
        self.what = what
        self.dutch = dutch
    }

    var body: some View {
        if !online.isOnline {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "wifi.slash").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text(dutch ? "Je bent offline" : "You are offline").font(.callout.weight(.semibold))
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.orange.opacity(0.13)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.orange.opacity(0.3), lineWidth: 1))
            .accessibilityElement(children: .combine)
        }
    }

    private var detail: String {
        switch what {
        case .weather: return dutch ? "Het weer komt terug zodra je weer online bent." : "The weather comes back as soon as you are online again."
        case .updates: return dutch ? "Nieuwe versies zoeken lukt weer zodra je online bent. De app zelf werkt gewoon." : "Looking for new versions works again once you are online. The app itself works as usual."
        case .downloads: return dutch ? "Installeren en bijwerken lukt weer zodra je online bent. Je apps werken gewoon." : "Installing and updating work again once you are online. Your apps work as usual."
        case .other(let en, let nl): return dutch ? nl : en
        }
    }
}
