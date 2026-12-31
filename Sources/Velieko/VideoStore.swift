import Foundation
import AppKit
import ImageIO
import UniformTypeIdentifiers

enum WallpaperTarget: String, Codable {
    case desktop
    case lockScreen
    case both
    case none
}

/// Appearance of the app's own windows.
enum UIAppearance: String, Codable, CaseIterable {
    case system
    case light
    case dark

    var label: String {
        switch self {
        case .system: return L("System")
        case .light: return L("Light")
        case .dark: return L("Dark")
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    var index: Int {
        switch self {
        case .system: return 0
        case .light: return 1
        case .dark: return 2
        }
    }

    static func from(index: Int) -> UIAppearance {
        switch index {
        case 1: return .light
        case 2: return .dark
        default: return .system
        }
    }
}

/// Theme for the app's own windows (on top of the light/dark appearance).
/// `standard` keeps the system look; the others give the settings window a
/// recognisable colour mood.
enum UITheme: String, Codable, CaseIterable {
    case standard
    case blur
    case frost
    case space
    case aurora
    case sunset
    case midnight
    case blue
    case green

    var label: String {
        switch self {
        case .standard: return L("Standard")
        case .blur: return L("Blur")
        case .frost: return L("Frost & Snow")
        case .space: return L("Space")
        case .aurora: return L("Aurora")
        case .sunset: return L("Sunset")
        case .midnight: return L("Midnight")
        case .blue: return L("Blue")
        case .green: return L("Green")
        }
    }

    var blurb: String {
        switch self {
        case .standard: return L("Like macOS")
        case .blur: return L("See-through")
        case .frost: return L("Ice and snow")
        case .space: return L("Stars and clouds")
        case .aurora: return L("Northern lights")
        case .sunset: return L("Warm evening sky")
        case .midnight: return L("Calm and almost black")
        case .blue, .green: return L("One colour")
        }
    }

    var index: Int {
        Self.allCases.firstIndex(of: self) ?? 0
    }

    static func from(index: Int) -> UITheme {
        let all = Self.allCases
        return all.indices.contains(index) ? all[index] : .standard
    }
}

/// Moments in which the wallpaper can step back, most common first.
enum Situation: String, CaseIterable {
    case otherApp, otherSound, fullScreen, battery, lowPower, locked, away, lessMotion

    var label: String {
        switch self {
        case .otherApp: return L("When I use another app")
        case .otherSound: return L("When another app plays sound")
        case .fullScreen: return L("When an app fills the screen")
        case .battery: return L("On battery")
        case .lowPower: return L("In Low Power Mode")
        case .locked: return L("When the screen is locked")
        case .away: return L("When I'm away for 10 minutes")
        case .lessMotion: return L("When Reduce motion is on in macOS")
        }
    }

    /// Shown in the menu bar while this pauses the wallpaper.
    var reason: String {
        switch self {
        case .otherApp: return L("other app in use")
        case .otherSound: return L("other app plays sound")
        case .fullScreen: return L("app fills the screen")
        case .battery: return L("on battery")
        case .lowPower: return L("Low Power Mode")
        case .locked: return L("screen locked")
        case .away: return L("away")
        case .lessMotion: return L("Reduce motion is on")
        }
    }

    var standard: Reaction {
        switch self {
        case .otherApp, .otherSound: return .mute
        case .battery, .lowPower: return .save
        case .fullScreen, .locked: return .pause
        // Whoever picks a moving wallpaper wants it to move; standing still is offered, not decided.
        case .away, .lessMotion: return .keep
        }
    }

    /// The lighter profile only makes sense on battery.
    var choices: [Reaction] {
        switch self {
        case .battery, .lowPower: return Reaction.allCases
        case .lessMotion: return [.keep, .pause] // sound has nothing to do with it
        default: return [.keep, .mute, .pause]
        }
    }
}

enum Reaction: String, Codable, CaseIterable {
    case keep, save, mute, pause

    var label: String {
        switch self {
        case .keep: return L("Keep playing")
        case .save: return L("Save battery")
        case .mute: return L("Mute")
        case .pause: return L("Pause")
        }
    }
}

/// One video in the wallpaper library.
struct VideoItem: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var path: String
    var name: String
    var trimStart: Double = 0
    var trimEnd: Double = 0
    /// 0...1; 0 is silent. New videos start silent, so nothing suddenly makes noise.
    var volume: Double = 0
    var speed: Double = 1
    // Only for photos
    var effect = TemplateAnimation.none
    var amount: Double = 1
    var zooms = true
    /// The figure and the background move apart, along with the mouse.
    var depth = false
    /// When it comes with "By time of day"; automatic goes by how light it is.
    var when = DayChoice.automatic
    /// With "At set times": from when it comes, in minutes after midnight.
    /// `nil` until set; then it gets a place spread over the day.
    var startMinute: Int?
    /// Videos only: what stands in front of the clock is known for every picture (`MovingFront`).
    var followsFigure = false

    /// Photos are kept as JPEG, see `importPhoto`.
    var isPhoto: Bool { path.lowercased().hasSuffix(".jpg") }
    var fileExists: Bool { FileManager.default.fileExists(atPath: path) }

    /// Marks a value that an older version did not store per video.
    fileprivate static let missing = -1.0
}

extension VideoItem {
    /// Chosen, and worked out for the part that plays. What the user painted goes first.
    var movingFront: MovingFront? { followsFigure && !isPhoto && !FrontEdits.has(URL(fileURLWithPath: path)) ? MovingFront(URL(fileURLWithPath: path), from: trimStart, to: trimEnd) : nil }

    /// The name without the kind of file. Kept as a file name, because sharing makes a file of it.
    var title: String {
        get { (name as NSString).deletingPathExtension }
        set { name = newValue + "." + (path as NSString).pathExtension }
    }

    /// A name someone typed, on one line and not endless; nil when nothing is left of it.
    static func cleanName(_ typed: String) -> String? {
        let line = typed.shortened(to: 1000).replacingOccurrences(of: "/", with: "-").components(separatedBy: CharacterSet.controlCharacters.subtracting(CharacterSet(charactersIn: "\u{200D}")).union(.newlines)).joined(separator: " ")
        let name = line.trimmingCharacters(in: .whitespacesAndNewlines).shortened(to: 80).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// A point in a video, in seconds. Shared codes come from outside: an absurd
    /// number would stop the app.
    static func moment(_ seconds: Double) -> Double { seconds.isFinite ? min(max(seconds, 0), 86_400) : 0 }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        path = try c.decode(String.self, forKey: .path)
        name = (try? c.decode(String.self, forKey: .name)) ?? (path as NSString).lastPathComponent
        trimStart = Self.moment((try? c.decodeIfPresent(Double.self, forKey: .trimStart)) ?? 0)
        trimEnd = Self.moment((try? c.decodeIfPresent(Double.self, forKey: .trimEnd)) ?? 0)
        volume = (try? c.decodeIfPresent(Double.self, forKey: .volume)).map { min(max($0, 0), 1) } ?? Self.missing
        speed = (try? c.decodeIfPresent(Double.self, forKey: .speed)).map { min(max($0, 0.25), 2) } ?? Self.missing
        effect = (try? c.decode(TemplateAnimation.self, forKey: .effect)) ?? .none
        amount = min(max((try? c.decode(Double.self, forKey: .amount)) ?? 1, 0.2), 2)
        zooms = (try? c.decode(Bool.self, forKey: .zooms)) ?? true
        depth = (try? c.decode(Bool.self, forKey: .depth)) ?? false
        when = (try? c.decode(DayChoice.self, forKey: .when)) ?? .automatic
        followsFigure = (try? c.decode(Bool.self, forKey: .followsFigure)) ?? false
        startMinute = (try? c.decodeIfPresent(Int.self, forKey: .startMinute)).flatMap { (0..<1440).contains($0) ? $0 : nil }
    }
}

/// The parts of the day a wallpaper comes in, with "By time of day".
enum DayChoice: String, Codable, CaseIterable {
    case automatic, morning, afternoon, evening, night, daytime, dark

    /// `nil`: Velieko decides by how light the wallpaper is.
    var parts: Set<DayPart>? {
        switch self {
        case .automatic: return nil
        case .morning: return [.morning]
        case .afternoon: return [.afternoon]
        case .evening: return [.evening]
        case .night: return [.night]
        case .daytime: return [.morning, .afternoon]
        case .dark: return [.evening, .night]
        }
    }

    var label: String {
        switch self {
        case .automatic: return L("Automatic")
        case .morning: return L("Morning")
        case .afternoon: return L("Afternoon")
        case .evening: return L("Evening")
        case .night: return L("Night")
        case .daytime: return L("By day")
        case .dark: return L("Evening and night")
        }
    }
}

/// What to do with the wallpaper for one particular app.
struct AppRule: Codable, Equatable {
    enum Action: String, Codable, CaseIterable {
        case pauseInUse, muteInUse, keepInUse, pauseOpen, muteOpen

        var label: String {
            switch self {
            case .pauseInUse: return L("Pause while I use it")
            case .muteInUse: return L("Mute while I use it")
            case .keepInUse: return L("Keep playing while I use it")
            case .pauseOpen: return L("Pause while it is open")
            case .muteOpen: return L("Mute while it is open")
            }
        }

        var isInUse: Bool { self != .pauseOpen && self != .muteOpen }
        var reaction: Reaction {
            switch self {
            case .pauseInUse, .pauseOpen: return .pause
            case .muteInUse, .muteOpen: return .mute
            case .keepInUse: return .keep
            }
        }
    }

    /// Bundle identifier, or the place of the app when it has none (some games).
    var app: String
    var name: String
    var action = Action.pauseInUse

    static func id(_ app: NSRunningApplication) -> String? { app.bundleIdentifier ?? (app.bundleURL ?? app.executableURL)?.path }
}

/// An item of a list that is skipped when it cannot be read.
private struct Readable<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

struct WallpaperSettings: Codable {
    enum Mode: String, Codable {
        case animated
        case video
    }

    var mode: Mode = .animated
    var target: WallpaperTarget = .desktop

    // Video library / playlist
    var playlist: [VideoItem] = []
    var selectedVideoID: UUID?

    // Per-display assignment: displayID -> "animated" or video UUID string.
    var perDisplay: Bool = false
    var screenAssignments: [String: String] = [:]

    // Own wallpaper for the lock screen and screen saver (a `Choice`);
    // see `pinSystemPlaces`.
    var lockWallpaper: String?
    var saverWallpaper: String?

    /// Zoomed or moved wallpapers, per place and wallpaper; see `Fit.swift`. The others fill the screen from the middle.
    var fits: [String: WallpaperFit] = [:]

    /// The clocks of wallpapers that have their own, and the wallpapers that use the shared one (`clock`); see `OwnClock.swift`.
    var ownClocks: [String: ClockStyle] = [:]
    var sharesClock: Set<String> = []

    // Playlist rotation
    var rotationEnabled: Bool = false
    var rotationIntervalMinutes: Double = 10
    var rotationShuffle: Bool = false
    /// With more than one screen: the other screens take turns as well, each
    /// with another one.
    var rotationEveryScreen: Bool = false
    /// Switches in the morning, afternoon, evening and night instead of every
    /// few minutes, to a lighter wallpaper by day and a darker one at night.
    var rotationByDayPart: Bool = false
    /// Switches at times you set yourself, such as 14:00 and 20:30.
    var rotationAtTimes: Bool = false
    /// Videos and photos that don't take part.
    var skipped: Set<UUID> = []

    // Playback
    /// Silences every video; the volume of each video is kept.
    var muted: Bool = false

    /// What to do in each `Situation`; a missing one gets its standard reaction.
    var reactions: [String: Reaction] = [:]

    /// These go before the situations that are about other apps.
    var appRules: [AppRule] = []

    /// Sharpness and smoothness; see `activeQuality` for what is used now.
    var quality = Quality()

    subscript(situation: Situation) -> Reaction {
        // Low Power Mode does what you chose for the battery, until you choose for it yourself.
        get { reactions[situation.rawValue] ?? (situation == .lowPower ? self[.battery] : situation.standard) }
        set { reactions[situation.rawValue] = newValue }
    }

    // Animated visuals: built-in template (palette + animation speed)
    var templateID: String = WallpaperTemplates.defaultID

    // macOS itself plays the wallpaper (lock screen / screen saver)
    /// On from the start: whoever picks a video for the lock screen wants it to move.
    var liveLockScreen: Bool = true
    var useAsScreenSaver: Bool = false

    var checkForUpdates: Bool = true
    /// Without it, opening Velieko again shows the window.
    var showsMenuIcon: Bool = true
    /// 3D moves less far and slower, for photos and videos.
    var calm3D: Bool = false

    // Settings window: how much UI to show and which appearance/theme to use
    var language: AppLanguage = .english
    var uiAppearance: UIAppearance = .system
    var uiTheme: UITheme = .standard
    var uiLook = UILook()

    var clock = ClockStyle()

    init() {}

    var selectedVideo: VideoItem? {
        if let id = selectedVideoID, let item = playlist.first(where: { $0.id == id }) {
            return item
        }
        return playlist.first
    }

    /// What one place shows: a video, or something drawn by the app.
    struct Content {
        /// One of your videos or photos, or the loop of a template.
        var video: VideoItem?
        var templateID: String
        var fit = WallpaperFit()

        /// Something with edges, so there is something to zoom and move. Drawn wallpapers fit every screen.
        var canFit: Bool { video.map(\.fileExists) ?? drawn.hasPicture }

        /// The video to play, if there is one and it can be found.
        var movie: VideoItem? { video.flatMap { !$0.isPhoto && $0.fileExists ? $0 : nil } }
        /// What is drawn when there is no video to play.
        var drawn: WallpaperTemplate {
            var template = WallpaperTemplates.template(id: templateID)
            if let video, video.isPhoto, video.fileExists { template = WallpaperTemplates.photo(video) }
            template.fit = fit
            return template
        }
    }

    /// How a choice for one place is stored: a video's id or `template:<id>`.
    /// Older versions stored `animated`: the template chosen at that moment.
    enum Choice {
        static func template(_ id: String) -> String { "template:\(id)" }
        /// A screen without a wallpaper.
        static let off = "off"
    }

    private func content(_ item: VideoItem) -> Content { Content(video: item, templateID: templateID) }
    private func content(template id: String) -> Content { Content(video: WallpaperTemplates.template(id: id).video, templateID: id) }

    /// What is shown when no screen has its own choice.
    var mainContent: Content { (mode == .video ? selectedVideo : nil).map(content) ?? content(template: templateID) }
    var mainChoice: String { (mode == .video ? selectedVideo : nil)?.id.uuidString ?? Choice.template(templateID) }

    /// Makes this the main wallpaper; nothing happens when it no longer exists.
    mutating func choose(_ choice: String) {
        guard content(of: choice) != nil else { return }
        if let item = playlist.first(where: { $0.id.uuidString == choice }) {
            mode = .video
            selectedVideoID = item.id
        } else {
            mode = .animated
            templateID = WallpaperTemplates.template(id: String(choice.dropFirst(9))).id
        }
    }

    var onDesktop: Bool {
        get { target == .desktop || target == .both }
        set { setTarget(desktop: newValue, lock: onLock) }
    }
    var onLock: Bool {
        get { target == .lockScreen || target == .both }
        set { setTarget(desktop: onDesktop, lock: newValue) }
    }
    private mutating func setTarget(desktop: Bool, lock: Bool) {
        target = desktop ? (lock ? .both : .desktop) : (lock ? .lockScreen : .none)
    }
    func shows(on screen: WallpaperScreen) -> Bool { onDesktop && choice(for: screen) != Choice.off }

    /// `nil` when the choice does not exist (any more).
    func content(of choice: String?) -> Content? {
        guard let choice else { return nil }
        if let item = playlist.first(where: { $0.id.uuidString == choice }) { return content(item) }
        let id = choice == "animated" ? templateID : choice.hasPrefix("template:") ? String(choice.dropFirst(9)) : ""
        guard WallpaperTemplates.exists(id) else { return nil }
        return content(template: WallpaperTemplates.template(id: id).id)
    }

    func choice(for screen: WallpaperScreen) -> String? {
        guard perDisplay else { return nil }
        return screenAssignments[screen.key] ?? screenAssignments[screen.oldKey]
    }

    mutating func setChoice(_ choice: String?, for screen: WallpaperScreen) {
        screenAssignments[screen.oldKey] = nil
        screenAssignments[screen.key] = choice
        perDisplay = !screenAssignments.isEmpty
    }

    /// A removed video: its places take over what is on the desktop.
    mutating func forget(_ item: VideoItem) {
        let id = item.id.uuidString
        screenAssignments = screenAssignments.filter { $0.value != id }
        perDisplay = !screenAssignments.isEmpty
        if lockWallpaper == id { lockWallpaper = nil }
        if saverWallpaper == id { saverWallpaper = nil }
        forgetFits(of: id)
        forgetClock(of: id)
        skipped.remove(item.id)
    }

    func content(for screen: WallpaperScreen) -> Content {
        let own = choice(for: screen), content = content(of: own)
        return fitted(content ?? mainContent, content == nil ? mainChoice : own == "animated" ? Choice.template(templateID) : own, at: .screen(screen.key))
    }

    /// Without its own choice, the lock screen and screen saver show the same
    /// as the main screen.
    private var mainScreenContent: Content { WallpaperScreen.all.first.map(content(for:)) ?? mainContent }
    var lockContent: Content { fitted(content(of: lockWallpaper) ?? mainScreenContent, choice(at: .lock), at: .lock) }
    var saverContent: Content { fitted(content(of: saverWallpaper) ?? mainScreenContent, choice(at: .saver), at: .saver) }

    /// To compare two long lists without searching the whole list for each video.
    private var byID: [UUID: VideoItem] { Dictionary(playlist.map { ($0.id, $0) }) { first, _ in first } }

    // MARK: - Preview first, then save

    /// Copies everything that is chosen with a preview and the Save button.
    /// Videos added or removed in the meantime stay added or removed.
    mutating func takeWallpaper(from other: WallpaperSettings) {
        clock = other.clock
        ownClocks = other.ownClocks.filter { content(of: $0.key) != nil }
        sharesClock = other.sharesClock.filter { content(of: $0) != nil }
        let others = other.byID
        for index in playlist.indices {
            if let edited = others[playlist[index].id] { playlist[index] = edited }
        }
        let videoExists = other.mode == .animated || playlist.contains { $0.id == other.selectedVideo?.id }
        if videoExists {
            mode = other.mode
            selectedVideoID = other.selectedVideoID
            templateID = other.templateID
        }
        rotationEnabled = other.rotationEnabled
        rotationIntervalMinutes = other.rotationIntervalMinutes
        rotationShuffle = other.rotationShuffle
        rotationEveryScreen = other.rotationEveryScreen
        rotationByDayPart = other.rotationByDayPart
        rotationAtTimes = other.rotationAtTimes
        skipped = other.skipped
        perDisplay = other.perDisplay
        screenAssignments = other.screenAssignments.filter { $0.value == Choice.off || content(of: $0.value) != nil }
        lockWallpaper = content(of: other.lockWallpaper) == nil ? nil : other.lockWallpaper
        saverWallpaper = content(of: other.saverWallpaper) == nil ? nil : other.saverWallpaper
        target = other.target
        fits = other.fits.filter { fit in content(of: fit.key.split(separator: "|", maxSplits: 1).last.map(String.init)) != nil }
        useAsScreenSaver = other.useAsScreenSaver
        pinSystemPlaces()
    }

    /// True when saving `other` would change something you can see or hear.
    func hasSameWallpaper(as other: WallpaperSettings) -> Bool {
        let places = Place.all
        func shown(_ s: WallpaperSettings) -> [String?] {
            // Switching by itself only does something with a video.
            [s.mode == .video ? "\(s.rotationEnabled)|\(s.rotationIntervalMinutes)|\(s.rotationShuffle)|\(s.rotationEveryScreen)|\(s.rotationByDayPart)|\(s.rotationAtTimes)|\(s.skipped.map(\.uuidString).sorted())" : nil] + places.map(s.choice)
        }
        guard shown(self) == shown(other), fits == other.fits, hasSameClocks(as: other) else { return false }
        let others = other.byID
        return playlist.allSatisfy { item in others[item.id].map { $0 == item } ?? true }
    }

    enum CodingKeys: String, CodingKey {
        case mode, target, playlist, selectedVideoID, perDisplay, screenAssignments
        case lockWallpaper, saverWallpaper, fits
        case appRules
        case rotationEnabled, rotationIntervalMinutes, rotationShuffle, rotationEveryScreen, rotationByDayPart, rotationAtTimes, skipped
        case muted
        case reactions, quality
        // Until 0.7 there was only pause or no pause
        case pauseOnBattery, pauseOnFullscreen, pauseOnLock, pauseWhenIdle
        case liveLockScreen, useAsScreenSaver, checkForUpdates, showsMenuIcon, calm3D
        case templateID, language, uiAppearance, uiTheme, uiLook
        case clock, sharedClock, ownClocks, sharesClock
        // Legacy single-video keys
        case videoPath, trimStart, trimEnd
        // Until 0.6 these were the same for all videos
        case volume, speed
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mode, forKey: .mode)
        try c.encode(target, forKey: .target)
        try c.encode(playlist, forKey: .playlist)
        try c.encodeIfPresent(selectedVideoID, forKey: .selectedVideoID)
        try c.encode(perDisplay, forKey: .perDisplay)
        try c.encode(screenAssignments, forKey: .screenAssignments)
        try c.encodeIfPresent(lockWallpaper, forKey: .lockWallpaper)
        try c.encodeIfPresent(saverWallpaper, forKey: .saverWallpaper)
        if !fits.isEmpty { try c.encode(fits, forKey: .fits) }
        try c.encode(appRules, forKey: .appRules)
        try c.encode(rotationEnabled, forKey: .rotationEnabled)
        try c.encode(rotationIntervalMinutes, forKey: .rotationIntervalMinutes)
        try c.encode(rotationShuffle, forKey: .rotationShuffle)
        try c.encode(rotationEveryScreen, forKey: .rotationEveryScreen)
        try c.encode(rotationByDayPart, forKey: .rotationByDayPart)
        try c.encode(rotationAtTimes, forKey: .rotationAtTimes)
        try c.encode(skipped, forKey: .skipped)
        try c.encode(muted, forKey: .muted)
        try c.encode(reactions, forKey: .reactions)
        try c.encode(quality, forKey: .quality)
        try c.encode(liveLockScreen, forKey: .liveLockScreen)
        try c.encode(useAsScreenSaver, forKey: .useAsScreenSaver)
        try c.encode(checkForUpdates, forKey: .checkForUpdates)
        try c.encode(showsMenuIcon, forKey: .showsMenuIcon)
        try c.encode(calm3D, forKey: .calm3D)
        try c.encode(templateID, forKey: .templateID)
        try c.encode(language, forKey: .language)
        try c.encode(uiAppearance, forKey: .uiAppearance)
        try c.encode(uiTheme, forKey: .uiTheme)
        try c.encode(uiLook, forKey: .uiLook)
        // Widiko and versions until 1.8 know one clock: for them this is the one on the main screen.
        let shown = self[clock: firstChoice]
        try c.encode(shown, forKey: .clock)
        if shown != clock { try c.encode(clock, forKey: .sharedClock) }
        if !ownClocks.isEmpty { try c.encode(ownClocks, forKey: .ownClocks) }
        if !sharesClock.isEmpty { try c.encode(sharesClock.sorted(), forKey: .sharesClock) }
    }

    /// One value that cannot be read, for example from a newer version, must not
    /// cost all the others: it gets its standard value.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)

        mode = (try? c.decodeIfPresent(Mode.self, forKey: .mode)) ?? .animated
        target = (try? c.decode(WallpaperTarget.self, forKey: .target)) ?? .desktop

        if let list = try c.decodeIfPresent([Readable<VideoItem>].self, forKey: .playlist) {
            playlist = list.compactMap(\.value)
        } else if let oldPath = try c.decodeIfPresent(String.self, forKey: .videoPath) {
            let name = (oldPath as NSString).lastPathComponent
            let start = (try? c.decodeIfPresent(Double.self, forKey: .trimStart)) ?? 0
            let end = (try? c.decodeIfPresent(Double.self, forKey: .trimEnd)) ?? 0
            playlist = [VideoItem(path: oldPath, name: name, trimStart: start, trimEnd: end)]
        }
        selectedVideoID = try? c.decodeIfPresent(UUID.self, forKey: .selectedVideoID)
        if selectedVideoID == nil { selectedVideoID = playlist.first?.id }

        perDisplay = (try? c.decodeIfPresent(Bool.self, forKey: .perDisplay)) ?? false
        screenAssignments = (try? c.decodeIfPresent([String: String].self, forKey: .screenAssignments)) ?? [:]
        lockWallpaper = try? c.decodeIfPresent(String.self, forKey: .lockWallpaper)
        saverWallpaper = try? c.decodeIfPresent(String.self, forKey: .saverWallpaper)

        fits = ((try? c.decodeIfPresent([String: WallpaperFit].self, forKey: .fits)) ?? [:]).filter { !$0.value.isStandard }

        appRules = ((try? c.decode([Readable<AppRule>].self, forKey: .appRules)) ?? []).compactMap(\.value)

        rotationEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .rotationEnabled)) ?? false
        rotationIntervalMinutes = min(max((try? c.decodeIfPresent(Double.self, forKey: .rotationIntervalMinutes)) ?? 10, 0.1), 1440)
        rotationShuffle = (try? c.decodeIfPresent(Bool.self, forKey: .rotationShuffle)) ?? false
        rotationEveryScreen = (try? c.decodeIfPresent(Bool.self, forKey: .rotationEveryScreen)) ?? false
        rotationByDayPart = (try? c.decodeIfPresent(Bool.self, forKey: .rotationByDayPart)) ?? false
        rotationAtTimes = (try? c.decodeIfPresent(Bool.self, forKey: .rotationAtTimes)) ?? false
        skipped = (try? c.decodeIfPresent(Set<UUID>.self, forKey: .skipped)) ?? []

        muted = (try? c.decodeIfPresent(Bool.self, forKey: .muted)) ?? false
        let oldSpeed = try? c.decodeIfPresent(Double.self, forKey: .speed)
        let oldVolume = try? c.decodeIfPresent(Double.self, forKey: .volume)
        for index in playlist.indices {
            if playlist[index].volume == VideoItem.missing { playlist[index].volume = muted ? 0 : min(max(oldVolume ?? 1, 0), 1) }
            if playlist[index].speed == VideoItem.missing { playlist[index].speed = min(max(((oldSpeed ?? 1) * 20).rounded() / 20, 0.25), 2) }
        }
        // "Muted" used to be the normal state; now every video has its own volume.
        if oldSpeed != nil { muted = false }

        quality = (try? c.decodeIfPresent(Quality.self, forKey: .quality)) ?? Quality()
        let stored = (try? c.decodeIfPresent([String: String].self, forKey: .reactions)) ?? [:]
        reactions = stored.compactMapValues(Reaction.init)
        for (key, situation) in [(CodingKeys.pauseOnBattery, Situation.battery), (.pauseOnFullscreen, .fullScreen),
                                 (.pauseOnLock, .locked), (.pauseWhenIdle, .away)] {
            if reactions[situation.rawValue] == nil, let pause = try? c.decodeIfPresent(Bool.self, forKey: key) {
                self[situation] = pause ? .pause : .keep
            }
        }

        liveLockScreen = (try? c.decodeIfPresent(Bool.self, forKey: .liveLockScreen)) ?? true
        useAsScreenSaver = (try? c.decodeIfPresent(Bool.self, forKey: .useAsScreenSaver)) ?? false
        checkForUpdates = (try? c.decodeIfPresent(Bool.self, forKey: .checkForUpdates)) ?? true
        showsMenuIcon = (try? c.decodeIfPresent(Bool.self, forKey: .showsMenuIcon)) ?? true
        calm3D = (try? c.decodeIfPresent(Bool.self, forKey: .calm3D)) ?? false

        let storedTemplate = (try? c.decodeIfPresent(String.self, forKey: .templateID)) ?? WallpaperTemplates.defaultID
        templateID = WallpaperTemplates.template(id: storedTemplate).id
        language = AppLanguage(rawValue: (try? c.decodeIfPresent(String.self, forKey: .language)) ?? "") ?? .english
        uiAppearance = (try? c.decodeIfPresent(UIAppearance.self, forKey: .uiAppearance)) ?? .system
        // Renamed themes; unknown values fall back to Standard without
        // discarding the rest of the saved settings.
        let storedTheme = (try? c.decodeIfPresent(String.self, forKey: .uiTheme)) ?? ""
        uiTheme = UITheme(rawValue: ["glass": "blur", "ocean": "blue", "forest": "green"][storedTheme] ?? storedTheme) ?? .standard
        uiLook = (try? c.decodeIfPresent(UILook.self, forKey: .uiLook)) ?? UILook()
        clock = (try? c.decodeIfPresent(ClockStyle.self, forKey: .sharedClock)) ?? (try? c.decodeIfPresent(ClockStyle.self, forKey: .clock)) ?? ClockStyle()
        ownClocks = ((try? c.decodeIfPresent([String: Readable<ClockStyle>].self, forKey: .ownClocks)) ?? [:]).compactMapValues(\.value)
        sharesClock = (try? c.decodeIfPresent(Set<String>.self, forKey: .sharesClock)) ?? []
    }
}

/// Stable identifier for an NSScreen (its CGDirectDisplayID).
func displayID(for screen: NSScreen) -> String {
    let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    return String(id ?? 0)
}

/// One connected screen. `key` stays the same when the screen is unplugged or
/// the Mac restarts; `oldKey` is what versions before 0.8 stored.
struct WallpaperScreen {
    let key: String
    let oldKey: String
    let name: String
    let frame: NSRect

    /// The main screen first.
    static var all: [WallpaperScreen] {
        let screens = NSScreen.screens.map { screen -> WallpaperScreen in
            let number = displayID(for: screen)
            let uuid = CGDisplayCreateUUIDFromDisplayID(CGDirectDisplayID(number) ?? 0)
                .flatMap { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String? }
            return WallpaperScreen(key: uuid ?? number, oldKey: number, name: screen.localizedName, frame: screen.frame)
        }
        #if DEBUG
        // Test hook: act as if the screen is two screens next to each other.
        if CommandLine.arguments.contains("--two-screens"), let one = screens.first {
            let (left, right) = one.frame.divided(atDistance: one.frame.width / 2, from: .minXEdge)
            return [WallpaperScreen(key: one.key, oldKey: one.oldKey, name: one.name, frame: left),
                    WallpaperScreen(key: "second", oldKey: "2", name: "Test screen", frame: right)]
        }
        #endif
        return screens
    }
}

/// A value that is used from more than one thread.
final class Guarded<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func withLock<Result>(_ use: (inout Value) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return use(&value)
    }
}

final class VideoStore: NSObject {
    static let shared = VideoStore()

    private static let supportDirectory: URL = {
        let dir = AppInfo.supportDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static let fileURL = supportDirectory.appendingPathComponent("settings.json")
    /// Second copy, used when the first one turns out to be damaged.
    private static let backupURL = supportDirectory.appendingPathComponent("settings-backup.json")

    /// True when the settings file was damaged and the second copy was used.
    private(set) var restoredFromBackup = false
    /// True when the settings file was damaged and there was no good second copy.
    private(set) var startedFresh = false

    private(set) var settings: WallpaperSettings

    private override init() {
        let stored = Self.load(Self.fileURL)
        let backup = stored == nil ? Self.load(Self.backupURL) : nil
        settings = stored ?? backup ?? WallpaperSettings()
        settings.pinSystemPlaces()
        // Until 1.0.1 this stayed on, without effect, for a template.
        if settings.mode != .video { settings.rotationEnabled = false }
        super.init()
        let firstStart = stored == nil && backup == nil && !FileManager.default.fileExists(atPath: Self.fileURL.path)
        if firstStart {
            // The very first start keeps your own desktop: nothing changes before you pick a wallpaper and save.
            settings.target = .none
            // Once something is chosen and saved, Velieko offers to open at login (see SettingsWindowController.save).
            UserDefaults.standard.set(true, forKey: SettingsWindowController.offerLoginKey)
            return
        }
        guard stored == nil else { return }
        // Keep a damaged file for inspection instead of overwriting it.
        let damaged = Self.supportDirectory.appendingPathComponent("settings-damaged.json")
        if FileManager.default.fileExists(atPath: Self.fileURL.path) {
            try? FileManager.default.removeItem(at: damaged)
            try? FileManager.default.moveItem(at: Self.fileURL, to: damaged)
        }
        if backup != nil {
            restoredFromBackup = true
            save()
        } else {
            startedFresh = true
        }
    }

    private static func load(_ url: URL) -> WallpaperSettings? {
        // Real settings are well under a megabyte; a giant file is not read into memory.
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= 50_000_000 else { return nil }
        return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(WallpaperSettings.self, from: $0) }
    }

    /// Makes sure there is a second copy, also when nothing is changed.
    func saveBackup() {
        if let data = try? JSONEncoder().encode(settings) { try? data.write(to: Self.backupURL, options: .atomic) }
    }

    /// `save: false` is for values that change many times a second (a slider
    /// being dragged); call `save()` when that is over.
    func update(save: Bool = true, _ mutate: (inout WallpaperSettings) -> Void) {
        mutate(&settings)
        if save { self.save() }
    }

    /// False when the last change is not on the disk, for example because it is full.
    private(set) var isSaved = true

    func save() {
        isSaved = false
        if let data = try? JSONEncoder().encode(settings) {
            isSaved = (try? data.write(to: Self.fileURL, options: .atomic)) != nil
            try? data.write(to: Self.backupURL, options: .atomic)
        }
    }

    func importedVideosDirectory() -> URL {
        let dir = AppInfo.videosDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Where each imported file came from (the original's path, size and date), so adding the
    /// same file again chooses the one that is already there. Stays on this Mac, never shared.
    private let origins = Guarded<[String: String]?>(nil)
    var originsFile: URL { AppInfo.supportDirectory.appendingPathComponent("imported-from.json") }
    #if DEBUG
    func forgetOriginsForTest() { origins.withLock { $0 = nil } }
    #endif

    /// Changes when the original file changes, so an edited file is added as a new one.
    static func originKey(_ url: URL) -> String? {
        let file = url.standardizedFileURL.resolvingSymlinksInPath()
        guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize, let date = values.contentModificationDate else { return nil }
        return "\(file.path)|\(size)|\(Int(date.timeIntervalSince1970))"
    }

    /// The library file that was made from `url` before, if it is still there.
    func libraryPath(madeFrom url: URL, evenGone: Bool = false) -> String? {
        guard let key = Self.originKey(url) else { return nil }
        return origins.withLock { map in
            // Only a list Velieko wrote itself: small, and broken is the same as empty (it is only a help).
            if map == nil {
                // A plain file only: a link or a pipe put there by someone else could make reading it wait forever.
                let info = try? FileManager.default.attributesOfItem(atPath: originsFile.path)
                let plain = info?[.type] as? FileAttributeType == .typeRegular && ((info?[.size] as? NSNumber)?.intValue ?? 0) <= 2_000_000
                map = plain ? (try? Data(contentsOf: originsFile)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:] : [:]
            }
            return map?[key].flatMap { evenGone || FileManager.default.fileExists(atPath: $0) ? $0 : nil }
        }
    }

    func remember(_ file: String, madeFrom url: URL) {
        guard let key = Self.originKey(url), file != url.standardizedFileURL.path else { return }
        _ = libraryPath(madeFrom: url) // loads what is stored
        let data: Data? = origins.withLock { map in
            // Forget files that are gone, so the list stays small, and an older original of this same
            // library file (a removed wallpaper whose name came back): that one is not here any more.
            map = map?.filter { $0.value != file && FileManager.default.fileExists(atPath: $0.value) }
            map?[key] = file
            return try? JSONEncoder().encode(map ?? [:])
        }
        try? FileManager.default.createDirectory(at: AppInfo.supportDirectory, withIntermediateDirectories: true)
        try? data?.write(to: originsFile, options: .atomic)
    }

    /// Files removed since the app started. Pictures and movies of a wallpaper are
    /// remembered by its file, so a new one does not get the name of an old one.
    private let removed = Guarded<Set<String>>([])

    /// Copies a user video into the app's library folder and returns an item.
    /// `preferredName` lets an imported share keep its original display name.
    func importVideo(from url: URL, preferredName: String? = nil, isReady: Bool = false) -> VideoItem? {
        let photo = DropView.isPhoto(url)
        let dir = importedVideosDirectory()
        let ext = photo ? "jpg" : url.pathExtension
        var baseName = url.deletingPathExtension().lastPathComponent
        if let preferred = preferredName?.trimmingCharacters(in: .whitespacesAndNewlines), !preferred.isEmpty {
            let safe = WallpaperSharing.sanitizeFileName(preferred)
            let stem = (safe as NSString).deletingPathExtension
            if !stem.isEmpty { baseName = stem }
        }
        var dest = dir.appendingPathComponent(ext.isEmpty ? baseName : "\(baseName).\(ext)")
        var counter = 1
        while FileManager.default.fileExists(atPath: dest.path) || removed.withLock({ $0.contains(dest.path) }) {
            dest = dir.appendingPathComponent("\(baseName) \(counter).\(ext)")
            counter += 1
        }
        if photo, !isReady {
            guard Self.writePhoto(url, to: dest) else { return nil }
        } else if (try? FileManager.default.copyItem(at: url, to: dest)) == nil {
            try? FileManager.default.removeItem(at: dest) // half a copy, on a full disk
            return nil
        }
        return VideoItem(path: dest.path, name: dest.lastPathComponent)
    }

    /// Keeps a copy that is no larger than a screen needs. Hidden details, such as
    /// where the photo was taken, are left out, because wallpapers can be shared.
    static func writePhoto(_ url: URL, to file: URL) -> Bool {
        guard let image = TemplateImages.picture(url, pixels: 3840),
              let output = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(output)
    }

    /// Deletes a library file if it lives inside the app's video folder.
    func removeFile(for item: VideoItem) {
        let dir = importedVideosDirectory().standardizedFileURL.path
        let path = URL(fileURLWithPath: item.path).standardizedFileURL.path
        if path.hasPrefix(dir + "/") {
            // Both spellings: tidying a path turns /private/tmp into /tmp.
            removed.withLock { $0.formUnion([path, item.path]) }
            try? FileManager.default.removeItem(atPath: path)
        }
    }
}
