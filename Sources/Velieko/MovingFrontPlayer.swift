import Accelerate
import AppKit
import AVFoundation

/// Shows the masks of a `MovingFront` in step with the video. Only works while the video plays and can be seen.
@available(macOS 14, *)
final class MovingFrontPlayer {
    let front: MovingFront
    private let player: AVPlayer
    private weak var layer: CALayer?
    private var link: CADisplayLink?
    /// A few to take turns: macOS may still be showing the one before.
    private var surfaces: [IOSurface] = []
    private var bytes: [UInt8]
    private(set) var shown = -1
    var isPaused = false {
        didSet {
            link?.isPaused = isPaused
            guard isPaused else { return }
            step(at: CACurrentMediaTime())
            // The video may still show one more picture before it really stands still.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self, self.isPaused else { return }
                self.step(at: CACurrentMediaTime())
            }
        }
    }

    /// `layer`: the mask over the clock.
    init(_ front: MovingFront, _ player: AVPlayer, _ layer: CALayer) {
        (self.front, self.player, self.layer) = (front, player, layer)
        bytes = [UInt8](repeating: 0, count: front.table.width * front.table.height)
        step(at: CACurrentMediaTime())
    }

    deinit { link?.invalidate() }

    /// Again for every window: the pictures come at the pace of its screen.
    func follow(_ view: NSView) {
        link?.invalidate()
        link = view.window == nil ? nil : view.displayLink(target: Follower(self), selector: #selector(Follower.tick(_:)))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 60)
        link?.isPaused = isPaused
        link?.add(to: .main, forMode: .common)
    }

    /// The link holds on to its target; this one lets the player go.
    private final class Follower: NSObject {
        weak var player: MovingFrontPlayer?
        init(_ player: MovingFrontPlayer) { self.player = player }
        @objc func tick(_ link: CADisplayLink) { player?.step(at: link.targetTimestamp) }
    }

    /// `moment`: when this will be on the screen.
    func step(at moment: CFTimeInterval) {
        guard let layer else { return }
        let clock = player.currentItem?.timebase
        var time = clock.map { CMTimebaseGetTime($0).seconds } ?? 0
        if !isPaused, let clock { time += max(0, min(moment - CACurrentMediaTime(), 0.05)) * CMTimebaseGetRate(clock) }
        let index = front.index(at: time.isFinite ? time : 0)
        guard index != shown, front.read(index, into: &bytes), let surface = free() else { return }
        shown = index
        let width = front.table.width, height = front.table.height
        surface.lock(options: [], seed: nil)
        bytes.withUnsafeMutableBytes { from in
            var one = vImage_Buffer(data: from.baseAddress!, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
            var four = vImage_Buffer(data: surface.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: surface.bytesPerRow)
            // White that is as see-through as the mask says.
            vImageConvert_Planar8toARGB8888(&one, &one, &one, &one, &four, 0)
        }
        surface.unlock(options: [], seed: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = surface
        CATransaction.commit()
    }

    private func free() -> IOSurface? {
        if let one = surfaces.first(where: { !$0.isInUse }) { return one }
        guard surfaces.count < 4 else { return nil } // the next picture tries again
        let width = front.table.width
        guard let new = IOSurface(properties: [.width: width, .height: front.table.height, .bytesPerElement: 4, .bytesPerRow: IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4),
                                               .pixelFormat: kCVPixelFormatType_32BGRA]) else { return nil }
        surfaces.append(new)
        return new
    }
}

/// Working out a video, one at a time. It goes on when another page or wallpaper is chosen.
final class MovingFrontJob {
    static let shared = MovingFrontJob()
    /// On the main thread: how far it is, and when it starts or stops.
    static let changed = Notification.Name("VeliekoMovingFront")
    enum Outcome { case done, nothing, failed, cancelled }

    private(set) var path: String?
    /// 0...1, and how many seconds are left; nil while that is not known yet.
    private(set) var progress = 0.0, left: Double?
    /// Goes up when it starts or stops.
    private(set) var version = 0
    private var stop: (() -> Void)?

    static var isPossible: Bool { if #available(macOS 14, *) { return true } else { return false } }

    func cancel() { stop?() }

    func start(_ item: VideoItem, _ done: @escaping (Outcome) -> Void) {
        guard #available(macOS 14, *), path == nil else { return }
        let url = URL(fileURLWithPath: item.path), maker = MovingFrontMaker(), begin = Date()
        (path, progress, left, stop) = (item.path, 0, nil, { maker.cancel() })
        tell(true)
        func work(_ still: CGImage?) {
            DispatchQueue.global(qos: .userInitiated).async {
                // Not slowed down while the window is closed.
                let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Following a figure")
                defer { ProcessInfo.processInfo.endActivity(activity) }
                var last = Date.distantPast
                let result = maker.make(url, from: item.trimStart, to: item.trimEnd, still: still) { part in
                    guard Date().timeIntervalSince(last) > 0.25 else { return }
                    last = Date()
                    DispatchQueue.main.async { [self] in
                        guard path == item.path else { return }
                        let spent = Date().timeIntervalSince(begin)
                        (progress, left) = (part, part > 0.04 && spent > 3 ? spent / part * (1 - part) : nil)
                        tell(false)
                    }
                }
                DispatchQueue.main.async { [self] in
                    (path, stop) = (nil, nil)
                    let outcome: Outcome = result == .done ? .done : result == .nothing ? .nothing : result == .cancelled ? .cancelled : .failed
                    done(outcome)
                    tell(true)
                }
            }
        }
        VideoSky.front(of: url, from: item.trimStart, to: item.trimEnd) { front in
            guard front == .figure else { return work(nil) }
            VideoSky.automatic(url, from: item.trimStart, to: item.trimEnd, work)
        }
    }

    private func tell(_ isNew: Bool) {
        if isNew { version += 1 }
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
}
