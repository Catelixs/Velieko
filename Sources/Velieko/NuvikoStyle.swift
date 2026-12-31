import AppKit
import SwiftUI

// The calm look of the Catelixs apps: round, heavy headings, pill buttons, soft cards in the colour of the app.
// Themes only change the colours; these shapes stay the same in every app.
// Source: Nuviko/Shared. Change it there, then copy it to every app.
//
//   .familyLook(FamilyLook(accent: …, onAccent: …))   // once, around the window
//   Text("Your apps").familyHeading(15)
//   Button("Update") { … }.buttonStyle(.familyMain)   // the one thing to do here; all others stay quiet
//   Slider(…).explained("How round the corners are.")   // on every slider, switch and button that does something

struct FamilyLook {
    /// The colour of the main button, and the text on it.
    var accent = Color(nsColor: FamilyColour.blue)
    var onAccent = Color(nsColor: FamilyColour.onBlue)
    /// The letters of headings and buttons: rounded, unless the user chose other letters.
    var headings = Font.Design.rounded
}

private struct FamilyLookKey: EnvironmentKey { static let defaultValue = FamilyLook() }
extension EnvironmentValues {
    var familyLook: FamilyLook {
        get { self[FamilyLookKey.self] }
        set { self[FamilyLookKey.self] = newValue }
    }
}

/// Colours that follow light and dark by themselves, readable on every theme.
enum FamilyColour {
    static func pair(light: UInt32, dark: UInt32) -> NSColor {
        func colour(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? colour(dark) : colour(light) }
    }
    /// One of the two, for code that already knows whether the window is dark.
    static func fixed(_ colour: NSColor, dark: Bool) -> NSColor {
        var found = colour
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { found = colour.usingColorSpace(.sRGB) ?? colour }
        return found
    }
    static let blue = pair(light: 0x1F5FD0, dark: 0x8AB4FF)
    static let onBlue = pair(light: 0xFFFFFF, dark: 0x10131F)
    /// Explanations and other text that may stay in the background.
    static let quiet = pair(light: 0x3F465A, dark: 0xB9BECC)
    /// Something to look at. Plain orange cannot be read on a light window.
    static let notice = pair(light: 0x7F3B00, dark: 0xFFB04D)

    /// The colour of each app, taken from its icon.
    static let apps: [String: UInt32] = ["velieko": 0x2F7FE0, "curviko": 0x5B4BE0, "widiko": 0xF0702E, "ikooniko": 0xF08A78, "dockiko": 0xF2B632, "nuviko": 0x2F6FE0]
    static func app(_ id: String) -> Color? {
        apps[id].map { Color(nsColor: pair(light: $0, dark: $0)) }
    }
}

extension Color {
    static let quiet = Color(nsColor: FamilyColour.quiet)
    static let notice = Color(nsColor: FamilyColour.notice)
}

/// A pill. Quiet by itself; `isMain` is for the one thing to do at that spot.
struct FamilyButton: ButtonStyle {
    var isMain = false

    func makeBody(configuration: Configuration) -> some View { Pill(configuration: configuration, isMain: isMain) }

    private struct Pill: View {
        let configuration: ButtonStyleConfiguration
        let isMain: Bool
        @Environment(\.familyLook) private var look
        @Environment(\.controlSize) private var size
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.colorSchemeContrast) private var contrast
        @Local private var isHovered = false

        var body: some View {
            let small = size == .small || size == .mini, large = size == .large
            configuration.label
                .font(.system(size: small ? 11.5 : large ? 14 : 13, weight: isMain ? .bold : .semibold, design: look.headings))
                .lineLimit(1)
                .foregroundColor(isMain ? look.onAccent : configuration.role == .destructive ? .red : .primary)
                .padding(.horizontal, small ? 10 : large ? 17 : 13)
                .frame(minHeight: small ? 22 : large ? 34 : 28)
                .background(Capsule().fill(isMain ? look.accent : Color.primary.opacity(isHovered ? 0.14 : 0.085)))
                .overlay(Capsule().strokeBorder(Color.primary.opacity(contrast == .increased ? 0.7 : 0), lineWidth: 1))
                .brightness(isMain && isHovered ? 0.05 : 0)
                .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.7 : 1)
                .contentShape(Capsule())
                .onHover { isHovered = $0 && isEnabled }
        }
    }
}

extension ButtonStyle where Self == FamilyButton {
    static var family: FamilyButton { FamilyButton() }
    static var familyMain: FamilyButton { FamilyButton(isMain: true) }
}

private struct FamilyHeading: ViewModifier {
    let size: CGFloat
    @Environment(\.familyLook) private var look
    func body(content: Content) -> some View { content.font(.system(size: size, weight: .heavy, design: look.headings)) }
}

extension View {
    func familyHeading(_ size: CGFloat) -> some View { modifier(FamilyHeading(size: size)) }
    /// Once, around the whole window: all buttons become quiet pills.
    func familyLook(_ look: FamilyLook) -> some View { environment(\.familyLook, look).buttonStyle(.family) }
}

extension View {
    /// Hold the mouse still on a slider, switch or button: in one short line what it does. VoiceOver reads it too.
    @ViewBuilder func explained(_ text: String?) -> some View {
        if let text { help(text).onAppear(perform: FamilyHint.appearSooner) } else { self }
    }
}

private enum FamilyHint {
    /// macOS waits long before it shows the line; half a second feels like an answer. Only in this app.
    static func appearSooner() { _ = once }
    private static let once: Void = UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 500])
}
