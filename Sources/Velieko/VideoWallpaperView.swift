import AppKit
import AVFoundation
import QuartzCore

/// Plays a video file as the wallpaper, with trim/mute/speed settings
/// and pause support for the smart-pause rules.
final class VideoWallpaperView: NSView, PausableWallpaper, ClockWallpaper, FittingWallpaper {
    let clock = ClockFace()
    private let player = AVQueuePlayer()
    private let playerLayer = AVPlayerLayer()
    /// The clock moves in its own holder, seen through the sky of the video.
    private let clockHolder = CALayer(), dateHolder = CALayer(), stage = CALayer(), skyLayer = CALayer()
    private var sky: CGImage?
    private var isLooking = false
    /// `MovingFrontPlayer`, which needs macOS 14.
    private var moving: AnyObject?
    private let followsFigure: Bool
    private var follows = false
    private var looper: AVPlayerLooper?
    private var hasStarted = false
    private var isPaused = false

    /// Called once when the video cannot be played (any more).
    var onFailed: (() -> Void)?
    private var hasFailed = false
    private var statusObservers: [NSKeyValueObservation] = []

    /// Which part of the video is in view.
    var fit: WallpaperFit { didSet { if fit != oldValue { needsLayout = true } } }
    private(set) var pictureShape: CGFloat? { didSet { if !fit.isStandard { needsLayout = true } } }

    private let fileURL: URL
    /// The video as it was added: a lighter copy has the same sky.
    private let original: URL
    private let trimStart: Double
    private let trimEnd: Double
    private var muted: Bool
    private var volume: Double
    private var speed: Double

    init(
        fileURL: URL,
        original: URL? = nil,
        trimStart: Double,
        trimEnd: Double,
        muted: Bool,
        volume: Double,
        speed: Double,
        fit: WallpaperFit = WallpaperFit(),
        followsFigure: Bool = false,
        frame frameRect: NSRect
    ) {
        self.fit = fit
        self.followsFigure = followsFigure
        self.fileURL = fileURL
        self.original = original ?? fileURL
        self.trimStart = trimStart
        self.trimEnd = trimEnd
        self.muted = muted
        self.volume = volume
        self.speed = speed
        super.init(frame: frameRect)
        wantsLayer = true
        #if DEBUG
        Self.all.add(self)
        #endif
        setupPlayer()
        NotificationCenter.default.addObserver(self, selector: #selector(frontChanged(_:)), name: FrontEdits.changed, object: nil)
    }

    /// The user painted what stands in front: look again.
    @objc private func frontChanged(_ note: Notification) {
        guard note.object as? String == FrontEdits.key(original) else { return }
        sky = nil
        moving = nil
        isLooking = false
        showSky()
        let style = clock.style
        guard style.goesBehind else { return }
        lookInFront()
    }

    /// Once: without a clear sky or figure the clock stays in front.
    private func lookInFront() {
        isLooking = true
        if #available(macOS 14, *), followsFigure, !FrontEdits.has(original), let front = MovingFront(original, from: trimStart, to: trimEnd) {
            let new = MovingFrontPlayer(front, player, skyLayer)
            new.isPaused = isPaused
            new.follow(self)
            moving = new
            return
        }
        VideoSky.find(original, from: trimStart, to: trimEnd) { [weak self] mask in
            self?.sky = mask
            self?.showSky()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if #available(macOS 14, *) { (moving as? MovingFrontPlayer)?.follow(self) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        NotificationCenter.default.removeObserver(self)
        // Here, not when the layer goes: macOS can hold the layer a moment longer, and
        // letting go of the player on its own thread made the whole app hang.
        playerLayer.player = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Not `frame`: these can be a little larger and moved.
        let picture = fit.isStandard ? bounds : pictureShape.map { fit.frame(of: $0, in: bounds) } ?? bounds
        for (layer, frame) in [(playerLayer, picture), (stage, bounds), (skyLayer, picture), (clockHolder, bounds), (dateHolder, bounds)] {
            layer.bounds = CGRect(origin: .zero, size: frame.size)
            layer.position = CGPoint(x: frame.midX, y: frame.midY)
        }
        playerLayer.videoGravity = .resizeAspectFill
        CATransaction.commit()
        clock.resize(to: bounds, scale: window?.backingScaleFactor ?? 2)
    }

    // MARK: - Clock and depth

    func show(clock style: ClockStyle) {
        let moved = leans
        clock.show(style)
        if style.goesBehind, sky == nil, !isLooking { lookInFront() }
        showSky()
        guard moved != leans else { return }
        lean(to: .zero, animated: false)
        guard leans, !follows else { return }
        follows = true
        MouseFollower.shared.add(self) { [weak self] mouse in
            guard let self, self.leans, !self.isPaused else { return }
            self.lean(to: mouse, animated: true)
        }
    }

    private var leans: Bool { clock.style.leans }

    private func showSky() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let isBehind = clock.style.goesBehind && (sky != nil || moving != nil)
        if #available(macOS 14, *), let moving = moving as? MovingFrontPlayer {
            moving.isPaused = isPaused || !isBehind // nothing to do while the clock stands in front
        } else {
            skyLayer.contents = isBehind ? sky : nil
        }
        stage.mask = isBehind ? skyLayer : nil
        // Behind: in the stage with the digits, so the same sky cuts it out.
        let home = isBehind && clock.style.dateBehind ? clockHolder : dateHolder
        if clock.front.superlayer !== home { home.addSublayer(clock.front) }
        CATransaction.commit()
    }

    /// The video goes against the mouse a little, the clock along with it.
    private func lean(to mouse: CGPoint, animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        let strength = MouseFollower.strength
        CATransaction.setAnimationDuration(strength.seconds)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        func shift(_ part: CGFloat, _ scale: CGFloat) -> CATransform3D {
            CATransform3DScale(CATransform3DMakeTranslation(mouse.x * part * strength.reach * bounds.width, mouse.y * part * strength.reach * bounds.height, 0), scale, scale, 1)
        }
        // A little larger, so no edge comes into view. The sky stays on the video.
        let video = leans ? shift(-0.013, 1.035) : CATransform3DIdentity
        playerLayer.transform = video
        skyLayer.transform = video
        clockHolder.transform = leans ? shift(0.007, 1) : CATransform3DIdentity
        dateHolder.transform = clockHolder.transform
        CATransaction.commit()
    }

    /// Pauses/resumes playback (used by the smart-pause controller).
    func setPaused(_ paused: Bool) {
        isPaused = paused
        clock.isPaused = paused
        if paused {
            player.pause()
        } else if hasStarted {
            play()
        }
        if moving != nil { showSky() }
    }

    /// Changes sound and speed without restarting the video.
    func update(muted: Bool, volume: Double, speed: Double) {
        self.muted = muted
        self.volume = volume
        player.isMuted = muted || Self.isSilentTest
        player.volume = muted ? 0 : Float(volume)
        applySound()
        guard speed != self.speed else { return }
        self.speed = speed
        if hasStarted, !isPaused { player.rate = Float(speed) }
    }

    /// Diagnostic snapshot (used by `--diagnostics`).
    func diagnosticState() -> [String: Any] {
        let seconds = CMTimeGetSeconds(player.currentTime())
        let rate = Double(player.rate)
        var state: [String: Any] = [
            "kind": "video",
            "pausedFlag": isPaused,
            "rate": rate.isFinite ? rate : 0,
            "volume": Double(player.volume),
            "time": seconds.isFinite ? seconds : 0,
            "file": fileURL.lastPathComponent
        ]
        let sound = player.currentItem?.tracks.filter { $0.assetTrack?.mediaType == .audio } ?? []
        if !sound.isEmpty { state["soundTrack"] = sound.contains { $0.isEnabled } }
        switch player.timeControlStatus {
        case .playing: state["playback"] = "playing"
        case .paused: state["playback"] = "paused"
        case .waitingToPlayAtSpecifiedRate: state["playback"] = "waiting"
        @unknown default: state["playback"] = "unknown"
        }
        return state
    }

    /// The first picture is there, so the wallpaper before it can go.
    var hasFirstPicture: Bool { hasFailed || playerLayer.isReadyForDisplay }

    /// Where the video is now; nil while it is meant to stand still.
    var position: Double? { hasStarted && !isPaused && !hasFailed ? CMTimeGetSeconds(player.currentTime()) : nil }

    /// After sleep macOS can leave a player that says it plays, but stands
    /// still or has nothing to show.
    func isStuck(since earlier: Double) -> Bool {
        guard let position else { return false }
        return !playerLayer.isReadyForDisplay || !position.isFinite || abs(position - earlier) < 0.01
    }

    #if DEBUG
    /// `SILENT=1`: tests make no sound on the Mac they run on.
    private static let isSilentTest = ProcessInfo.processInfo.environment["SILENT"] != nil
    private static let all = NSHashTable<VideoWallpaperView>.weakObjects()
    /// Every player that can be heard, also one that was left behind.
    static var heard: [String] { autoreleasepool { all.allObjects.filter { $0.player.rate > 0 && $0.player.volume > 0 }.map(\.fileURL.lastPathComponent) } }
    var clockIsBehind: Bool { stage.mask != nil && skyLayer.contents != nil }
    var dateIsBehind: Bool { clockIsBehind && clock.front.superlayer === clockHolder }
    /// How far the clock and the video are apart, and whether the sky stays on the video.
    var depthForTest: CGFloat { clockHolder.transform.m41 - playerLayer.transform.m41 }
    var skyFollowsVideo: Bool { CATransform3DEqualToTransform(skyLayer.transform, playerLayer.transform) && skyLayer.position == playerLayer.position }
    /// The layer, to look at after the view is gone.
    var layerForTest: AVPlayerLayer { playerLayer }
    /// Which mask is shown and where the video is, when the figure is followed.
    var movingForTest: (shown: Int, wanted: Int)? {
        guard #available(macOS 14, *), let moving = moving as? MovingFrontPlayer else { return nil }
        return (moving.shown, moving.front.index(at: player.currentTime().seconds))
    }
    static var alive: Int { autoreleasepool { all.allObjects.count } }

    /// What macOS can do during sleep: the player stops, nobody is told.
    func stallForTest() { looper?.disableLooping(); player.removeAllItems() }
    #else
    private static let isSilentTest = false
    #endif

    private func play() {
        guard !isPaused else { return }
        player.play()
        player.rate = Float(speed)
    }

    private func setupPlayer() {
        // A wallpaper must not keep the screen on, as a film does.
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.isMuted = muted || Self.isSilentTest
        player.volume = muted ? 0 : Float(volume)

        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.frame = bounds
        layer?.addSublayer(playerLayer)
        skyLayer.contentsGravity = .resizeAspectFill
        skyLayer.masksToBounds = true
        clockHolder.addSublayer(clock.layer)
        stage.addSublayer(clockHolder)
        layer?.addSublayer(stage)
        dateHolder.addSublayer(clock.front)
        layer?.addSublayer(dateHolder)
        layer?.masksToBounds = true

        let item = AVPlayerItem(url: fileURL)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(itemFailed(_:)),
            name: .AVPlayerItemFailedToPlayToEndTime,
            object: nil // the looper plays copies of `item`
        )
        statusObservers.append(player.observe(\.currentItem?.status, options: [.new]) { [weak self] player, _ in
            if player.currentItem?.status == .failed { self?.reportFailure() }
        })
        // Each loop is a new copy of the item: its tracks are known once it is loaded.
        statusObservers.append(player.observe(\.currentItem?.tracks, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.applySound() }
        })

        // The loop ends where the picture ends, not the sound: a sound track that is a little
        // longer (often so in films from a phone or camera) gave a black moment at every loop.
        Task { [weak self] in
            let asset = item.asset
            let duration = (try? await asset.load(.duration)).map(CMTimeGetSeconds)
            let track = try? await asset.loadTracks(withMediaType: .video).first
            let picture = try? await track?.load(.timeRange)
            // A video of a phone lies on its side, with a note to turn it.
            let size = (try? await track?.load(.naturalSize, .preferredTransform)).map { CGRect(origin: .zero, size: $0.0).applying($0.1).size }
            DispatchQueue.main.async {
                if let size, size.width != 0, size.height != 0 { self?.pictureShape = abs(size.width / size.height) }
                self?.startLooper(with: item, durationSeconds: duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }, picture: picture)
            }
        }
    }

    /// The part of the video that loops: the trimmed part, within where there is a picture.
    static func loopRange(duration: Double?, picture: CMTimeRange?, trimStart: Double, trimEnd: Double) -> CMTimeRange? {
        guard let duration, duration > 0 else { return nil }
        var first = 0.0, last = duration
        if let picture, picture.isValid, !picture.isEmpty {
            let from = CMTimeGetSeconds(picture.start), to = CMTimeGetSeconds(picture.end)
            if from.isFinite, to.isFinite, to - from > 0.1 { first = max(from, 0); last = min(to, duration) }
        }
        let end = trimEnd > trimStart && trimEnd <= last ? trimEnd : last
        let start = min(max(trimStart, first), max(end - 0.1, first))
        guard start > 0.01 || end < duration - 0.01 else { return nil }
        return CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                           duration: CMTime(seconds: max(end - start, 0.1), preferredTimescale: 600))
    }

    private func startLooper(with item: AVPlayerItem, durationSeconds: Double?, picture: CMTimeRange? = nil) {
        guard looper == nil else { return }
        let timeRange = Self.loopRange(duration: durationSeconds, picture: picture, trimStart: trimStart, trimEnd: trimEnd)
        if let timeRange {
            looper = AVPlayerLooper(player: player, templateItem: item, timeRange: timeRange)
        } else {
            looper = AVPlayerLooper(player: player, templateItem: item)
        }
        if let looper {
            statusObservers.append(looper.observe(\.status, options: [.initial, .new]) { [weak self] looper, _ in
                if looper.status == .failed { self?.reportFailure() }
            })
        }
        startIfNeeded()
    }

    /// A silent video still decodes its sound, which costs about a quarter of the
    /// work: while nothing can be heard, the sound track is switched off.
    private func applySound() {
        // `player.volume`, not `isMuted`: a test with SILENT=1 must still see the track switched on.
        let silent = player.volume == 0
        for item in player.items() {
            for track in item.tracks where track.assetTrack?.mediaType == .audio && track.isEnabled == silent {
                track.isEnabled = !silent
            }
        }
    }

    private func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true
        play()
    }

    @objc private func itemFailed(_ notification: Notification) {
        guard let item = notification.object as? AVPlayerItem, player.items().contains(item) else { return }
        reportFailure()
    }

    private func reportFailure() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.hasFailed else { return }
            self.hasFailed = true
            self.onFailed?()
        }
    }
}
