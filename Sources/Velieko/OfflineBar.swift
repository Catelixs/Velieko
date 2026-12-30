import Combine
import SwiftUI

/// The family's offline notice inside Velieko's AppKit pages: only there while
/// the Mac is offline, in the language of the app, and out of the way otherwise.
final class OfflineBar: NSHostingView<OfflineNotice> {
    private var watch: AnyCancellable?

    convenience init(_ what: OfflineNotice.What) {
        self.init(rootView: OfflineNotice(what, dutch: VideoStore.shared.settings.language.code == "nl"))
        identifier = NSUserInterfaceItemIdentifier("offline")
        show(!NuvikoOnline.shared.isOnline)
        watch = NuvikoOnline.shared.$isOnline.receive(on: RunLoop.main).sink { [weak self] in self?.show(!$0) }
    }

    /// Online the notice is empty and wants to be 0 wide; the page around it is as wide as its rows, so it
    /// would be squeezed flat. Then it has no say in the size.
    private func show(_ isShown: Bool) {
        isHidden = !isShown
        sizingOptions = isShown ? .standardBounds : []
    }
}
