import AppKit
import AVFoundation
import QuartzCore

/// Plays a video file as the wallpaper, with trim/mute/speed settings
/// and pause support for the smart-pause rules.
final class VideoWallpaperView: NSView, PausableWallpaper {
    private let player = AVQueuePlayer()
    private let playerLayer = AVPlayerLayer()
    private var looper: AVPlayerLooper?
    private var hasStarted = false
    private var isPaused = false

    var onStatus: ((String) -> Void)?
    /// Called once when the video cannot be played (any more).
    var onFailed: (() -> Void)?
    private var hasFailed = false
    private var statusObservers: [NSKeyValueObservation] = []

    private let fileURL: URL
    private let trimStart: Double
    private let trimEnd: Double
    private var muted: Bool
    private var volume: Double
    private var speed: Double

    init(
        fileURL: URL,
        trimStart: Double,
        trimEnd: Double,
        muted: Bool,
        volume: Double,
        speed: Double,
        frame frameRect: NSRect
    ) {
        self.fileURL = fileURL
        self.trimStart = trimStart
        self.trimEnd = trimEnd
        self.muted = muted
        self.volume = volume
        self.speed = speed
        super.init(frame: frameRect)
        wantsLayer = true
        setupPlayer()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        NotificationCenter.default.removeObserver(self)
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        playerLayer.videoGravity = .resizeAspectFill
        CATransaction.commit()
    }

    /// Pauses/resumes playback (used by the smart-pause controller).
    func setPaused(_ paused: Bool) {
        isPaused = paused
        if paused {
            player.pause()
        } else if hasStarted {
            play()
        }
    }

    /// Changes sound and speed without restarting the video.
    func update(muted: Bool, volume: Double, speed: Double) {
        self.muted = muted
        self.volume = volume
        player.isMuted = muted
        player.volume = muted ? 0 : Float(volume)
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
        switch player.timeControlStatus {
        case .playing: state["playback"] = "playing"
        case .paused: state["playback"] = "paused"
        case .waitingToPlayAtSpecifiedRate: state["playback"] = "waiting"
        @unknown default: state["playback"] = "unknown"
        }
        return state
    }

    private func play() {
        guard !isPaused else { return }
        player.play()
        player.rate = Float(speed)
    }

    private func setupPlayer() {
        player.isMuted = muted
        player.volume = muted ? 0 : Float(volume)

        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.frame = bounds
        layer?.addSublayer(playerLayer)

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

        guard trimStart > 0 || trimEnd > 0 else { return startLooper(with: item, durationSeconds: nil) }
        // AVPlayerLooper needs a finite time range, so load the duration first.
        Task { [weak self] in
            let seconds = (try? await item.asset.load(.duration)).map(CMTimeGetSeconds)
            DispatchQueue.main.async { self?.startLooper(with: item, durationSeconds: seconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }) }
        }
    }

    private func startLooper(with item: AVPlayerItem, durationSeconds: Double?) {
        guard looper == nil else { return }
        var timeRange: CMTimeRange?
        if let duration = durationSeconds, duration > 0 {
            let end = trimEnd > trimStart && trimEnd <= duration ? trimEnd : duration
            let startS = min(max(trimStart, 0), max(end - 0.1, 0))
            if startS > 0.01 || end < duration - 0.01 {
                let start = CMTime(seconds: startS, preferredTimescale: 600)
                let length = CMTime(seconds: max(end - startS, 0.1), preferredTimescale: 600)
                timeRange = CMTimeRange(start: start, duration: length)
            }
        }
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
