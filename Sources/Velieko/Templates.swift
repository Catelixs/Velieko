import AppKit
import ImageIO
import QuartzCore

enum WallpaperEffect {
    case blobs
    case space
    case landscape

    var effectName: String {
        switch self {
        case .blobs: return "blobs"
        case .space: return "space"
        case .landscape: return "landscape"
        }
    }
}

/// Moving layer drawn on top of a photo.
enum TemplateAnimation: String, Codable {
    case none
    case snow
    case stars
    case underwater
    case forestLight
    case rain
    case rays
    case dust
    case mist

    var animationName: String { rawValue }

    /// What can be chosen for your own photos, simplest first.
    static let forPhotos: [TemplateAnimation] = [.none, .snow, .rain, .rays, .dust, .mist, .stars]

    var label: String {
        switch self {
        case .none: return L("None")
        case .snow: return L("Snow")
        case .rain: return L("Rain")
        case .rays, .forestLight, .underwater: return L("Light rays")
        case .dust: return L("Floating dust")
        case .mist: return L("Mist")
        case .stars: return L("Twinkling stars")
        }
    }
}

/// Locates the photos in `Resources/FreeImages` and the videos in
/// `Resources/LiveVideos`. Works from the built `.app`, from a plain
/// `swift build` binary and from the repository checkout used by tests.
enum TemplateImages {
    private static func directories(_ folder: String) -> [URL] {
        var urls: [URL] = []
        if let resources = Bundle.main.resourceURL {
            urls.append(resources.appendingPathComponent(folder, isDirectory: true))
        }
        let executable = URL(fileURLWithPath: CommandLine.arguments.first ?? "")
            .resolvingSymlinksInPath()
            .deletingLastPathComponent()
        urls.append(executable.appendingPathComponent("../../Resources/\(folder)", isDirectory: true))
        urls.append(executable.appendingPathComponent("../Resources/\(folder)", isDirectory: true))
        #if DEBUG
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Velieko
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // repository root
        urls.append(repo.appendingPathComponent("Resources/\(folder)", isDirectory: true))
        #endif
        return urls
    }

    static func url(forName name: String) -> URL? {
        file(name.hasSuffix(".jpg") ? name : "\(name).jpg", in: "FreeImages")
    }

    static func videoURL(forName name: String) -> URL? { file("\(name).mp4", in: "LiveVideos") }

    static func file(_ file: String, in folder: String) -> URL? {
        directories(folder).map { $0.appendingPathComponent(file) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Loads a picture, turned the right way and never larger than needed. Not
    /// cached: only the wallpaper in use may keep its picture in memory.
    static func picture(_ url: URL, pixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels
        ] as CFDictionary)
    }
}

/// A built-in animated wallpaper style: its colours plus
/// an animation speed multiplier and an optional visual effect.
struct WallpaperTemplate: Identifiable {
    let id: String
    /// English; `title` is what people see.
    let name: String
    let blurb: String
    /// 1.0 = normal animation speed.
    let speed: Double
    let colors: WallpaperView.Palette
    var effect: WallpaperEffect = .blobs
    /// Optional bundled illustration (`Resources/FreeImages/<name>.jpg`). When
    /// set, the wallpaper shows the image with slow Ken Burns motion plus the
    /// animated overlay selected by `animation`.
    var imageName: String? = nil
    /// Animated overlay drawn over the illustration.
    var animation: TemplateAnimation = .none
    /// Your own photo, instead of a bundled one.
    var photo: URL? = nil
    var amount: Double = 1
    var zooms = true
    var depth = false
    /// Which part of the picture is in view.
    var fit = WallpaperFit()

    /// Bundled loop (`Resources/LiveVideos/<name>.mp4`). The drawn effect is
    /// only used when that file cannot be played.
    var videoName: String? = nil
    /// For `.landscape`: what it shows.
    var scene = LandscapeStyle.mountains

    var title: String { L(name) }
    var hasPicture: Bool { imageName != nil || photo != nil }
    /// Looks different in the morning than at night, without any option.
    var livesThroughDay: Bool { effect == .landscape }

    func picture(pixels: Int) -> CGImage? {
        // Small ones (cards, buttons, the preview) are kept: decoding a large
        // photo each time made clicks slow. They take little memory.
        let key = "\(id)|\(photo?.path ?? "")" as NSString
        if pixels <= Self.small, let image = Self.smallPictures.object(forKey: key) { return image }
        let image = (photo ?? imageName.flatMap(TemplateImages.url)).flatMap { TemplateImages.picture($0, pixels: pixels <= Self.small ? Self.small : pixels) }
        if pixels <= Self.small, let image { Self.smallPictures.setObject(image, forKey: key) }
        return image
    }

    /// The small picture, if it was made before.
    var knownSmallPicture: CGImage? { Self.smallPictures.object(forKey: "\(id)|\(photo?.path ?? "")" as NSString) }
    static let small = 480
    private static let smallPictures = NSCache<NSString, CGImage>()

    /// Plays like one of your own videos, always without sound.
    var video: VideoItem? {
        guard let videoName else { return nil }
        if let known = Self.videos[videoName] { return known }
        guard let url = TemplateImages.videoURL(forName: videoName) else { return nil }
        let item = VideoItem(path: url.path, name: name)
        Self.videos[videoName] = item
        return item
    }
    private static var videos: [String: VideoItem] = [:]

    /// Short identifier used by diagnostics and tests.
    var effectName: String {
        if videoName != nil { return "video" }
        return !hasPicture ? effect.effectName : animation.animationName
    }
}

enum WallpaperTemplates {
    /// Draws stars itself when its video is missing, so it always works.
    static let defaultID = "space"
    /// Drawn by the app itself, with no file at all: used after failed starts.
    static let safeID = "mountain-day"

    /// Styles from older versions and the one that replaces them, so saved
    /// settings and shared codes keep working.
    private static let replacements = [
        "zonsondergang": "sunrise-lake", "neon": "space", "melkweg": "space", "foto-space": "space",
        "daglicht": "blue-planet", "noordzee": "blue-planet", "ocean": "blue-planet", "lagune": "blue-planet", "foto-ocean": "blue-planet",
        "woud": "foto-forest", "forest": "foto-forest", "noorderlicht": "aurora",
        "sneeuwland": "sunrise-lake", "foto-winter": "sunrise-lake", "frost": "sunrise-lake"
    ]

    private static func c(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> NSColor {
        NSColor(calibratedRed: r, green: g, blue: b, alpha: a)
    }

    private static func palette(
        _ a: [NSColor], _ b: [NSColor], _ blobA: NSColor, _ blobB: NSColor
    ) -> WallpaperView.Palette {
        WallpaperView.Palette(a: a, b: b, blobA: blobA, blobB: blobB)
    }

    static let all: [WallpaperTemplate] = [
        // Photo: Unsplash. Loops (also Black Hole): NASA and Wikimedia Commons, public domain or
        // CC0. Sources and makers are listed in the README.
        WallpaperTemplate(
            id: "foto-forest", name: "Forest Road", blurb: "Sunlight and floating dust", speed: 0.8,
            colors: palette([c(0.02, 0.05, 0.03), c(0.08, 0.14, 0.07), c(0.48, 0.36, 0.18)], [c(0.03, 0.06, 0.04), c(0.1, 0.16, 0.08), c(0.45, 0.34, 0.18)], c(1, 0.8, 0.45, 0.3), c(0.4, 0.6, 0.3, 0.25)),
            imageName: "photo-forest", animation: .forestLight
        ),
        WallpaperTemplate(id: "mountain-day", name: "Mountain Day", blurb: "From sunrise to starry night, along with your clock",
                          speed: 1, colors: loopPalette, effect: .landscape),
        // Drawn by Velieko, so they are always sharp and belong to nobody else.
        WallpaperTemplate(id: "dunes", name: "Desert Dunes", blurb: "Soft sand hills from sunrise to starry night",
                          speed: 1, colors: loopPalette, effect: .landscape, scene: .dunes),
        WallpaperTemplate(id: "calm-sea", name: "Calm Sea", blurb: "Gentle waves with the sun or moon on the water",
                          speed: 1, colors: loopPalette, effect: .landscape, scene: .sea),
        WallpaperTemplate(id: "colour-waves", name: "Colour Waves", blurb: "Flowing colours that change through the day",
                          speed: 1, colors: loopPalette, effect: .landscape, scene: .waves),
        loop("aurora", "Aurora", "Northern lights seen from space"),
        loop("blue-planet", "Blue Planet", "Clouds and oceans from the space station"),
        loop("sunrise-lake", "Sunrise Lake", "A red mountain in still water"),
        loop("waterfall", "Waterfall", "Falling water in a green forest"),
        loop("grand-canyon", "Grand Canyon", "Clouds drifting over the canyon"),
        WallpaperTemplate(
            id: "space",
            name: "Black Hole",
            blurb: "Glowing gas bending around a black hole",
            speed: 0.7,
            colors: palette(
                [c(0.01, 0.01, 0.05), c(0.04, 0.03, 0.15), c(0.10, 0.04, 0.24)],
                [c(0.02, 0.02, 0.10), c(0.08, 0.04, 0.22), c(0.18, 0.06, 0.28)],
                c(0.45, 0.35, 1.0, 0.30), c(1.0, 0.30, 0.70, 0.20)
            ),
            effect: .space,
            // NASA's visualization; the drawn stars are only used without it.
            videoName: "black-hole"
        ),
        loop("mountain-cloud", "Mountain Cloud", "A smooth cloud floating over the peaks"),
        loop("misty-river", "Misty River", "Quiet water in soft grey fog"),
        loop("thunderstorm", "Thunderstorm", "Silent lightning far away at night"),
        loop("lava-lake", "Lava Lake", "Glowing lava under an evening sky"),
        loop("the-sun", "The Sun", "Flames dancing on the edge of the sun")
    ]

    /// A bundled video; the palettes are only used when its file is missing.
    private static func loop(_ id: String, _ name: String, _ blurb: String) -> WallpaperTemplate {
        WallpaperTemplate(id: id, name: name, blurb: blurb, speed: 0.8, colors: loopPalette, videoName: id)
    }

    private static let loopPalette = palette([c(0.02, 0.03, 0.08), c(0.05, 0.1, 0.2), c(0.1, 0.2, 0.3)], [c(0.03, 0.05, 0.1), c(0.07, 0.13, 0.24), c(0.13, 0.24, 0.34)],
                                             c(0.3, 0.6, 0.9, 0.25), c(0.3, 0.9, 0.6, 0.2))

    /// One of your own photos, drawn the same way as the built-in ones.
    static func photo(_ item: VideoItem) -> WallpaperTemplate {
        WallpaperTemplate(id: item.id.uuidString, name: item.title, blurb: "", speed: 0.8, colors: loopPalette,
                          animation: item.effect, photo: URL(fileURLWithPath: item.path), amount: item.amount, zooms: item.zooms, depth: item.depth)
    }

    static func template(id: String?) -> WallpaperTemplate {
        let wanted = id.map { replacements[$0] ?? $0 }
        return all.first { $0.id == wanted } ?? all.first { $0.id == defaultID }!
    }

    static func exists(_ id: String) -> Bool {
        replacements[id] != nil || all.contains { $0.id == id }
    }
}
