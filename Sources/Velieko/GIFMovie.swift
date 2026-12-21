import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Animated GIFs become a short video when they are added: then they play,
/// loop and reach the lock screen like any other video, and use far less
/// power than drawing each picture of a GIF.
enum GIFMovie {
    static func isAnimated(_ url: URL) -> Bool {
        guard UTType(filenameExtension: url.pathExtension.lowercased())?.conforms(to: .gif) == true,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return CGImageSourceGetCount(source) > 1
    }

    /// Writes `file` (.mov). Short GIFs are repeated, so the video lasts a few
    /// seconds: a loop of half a second would restart all the time. A GIF
    /// with another shape than the screen (`screenShape`, width / height) is
    /// shown whole in the middle, on a blurred copy of itself, instead of
    /// being cut off.
    static func make(from url: URL, to file: URL, screenShape: Double = 16.0 / 10) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        let count = CGImageSourceGetCount(source)
        guard count > 1, count <= 5000, let first = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return false }

        // How long each picture stays, as browsers do: very short means 0.1 s.
        let delays = (0..<count).map { index -> Double in
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
            return delay < 0.02 ? 0.1 : delay
        }
        let loop = delays.reduce(0, +)
        guard loop > 0 else { return false }
        let repeats = max(1, Int((6 / loop).rounded(.up)))
        guard loop * Double(repeats) <= 11 * 60 else { return false }

        // Even sizes, at most 4K; small GIFs are made larger so the video
        // looks smooth when it fills the screen.
        let shape = Double(first.width) / Double(first.height)
        let fits = abs(shape - screenShape) / screenShape < 0.12
        var width: Double, height: Double
        if fits {
            width = Double(first.width)
            height = Double(first.height)
            let scale = min(3840 / max(width, height), max(1, 1080 / min(width, height)), 4)
            width *= scale
            height *= scale
        } else {
            height = min(2160, max(1080, Double(first.height)))
            width = height * screenShape
        }
        width = (width / 2).rounded() * 2
        height = (height / 2).rounded() * 2
        guard first.width >= 2, first.height >= 2, width >= 16, height >= 16 else { return false }
        let canvas = fits ? nil : Canvas(width: Int(width), height: Int(height))

        try? FileManager.default.removeItem(at: file)
        guard let writer = try? AVAssetWriter(outputURL: file, fileType: .mov) else { return false }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(width),
            AVVideoHeightKey: Int(height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(width * height * 30 * 0.12)]
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(width),
            kCVPixelBufferHeightKey as String: Int(height)
        ])
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)

        // 30 pictures a second; each GIF picture is shown for as many as its delay.
        let fps = 30.0
        var frame = 0
        var ok = true
        var start = 0.0
        outer: for _ in 0..<repeats {
            for index in 0..<count {
                let end = start + delays[index]
                let drawn = autoreleasepool { () -> CVPixelBuffer? in
                    guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else { return nil }
                    guard let canvas else { return pixelBuffer(image, adaptor.pixelBufferPool, Int(width), Int(height)) }
                    return canvas.draw(image, adaptor.pixelBufferPool)
                }
                guard let buffer = drawn else { ok = false; break outer }
                // A picture that is shorter than one frame still shows once.
                repeat {
                    while !input.isReadyForMoreMediaData, writer.status == .writing { Thread.sleep(forTimeInterval: 0.005) }
                    guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))) else { ok = false; break outer }
                    frame += 1
                } while Double(frame) / fps < end - 0.5 / fps
                start = end
            }
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard ok, writer.status == .completed else {
            try? FileManager.default.removeItem(at: file)
            return false
        }
        return true
    }

    /// The whole GIF in the middle, a dark blurred copy filling the rest.
    private struct Canvas {
        let width: Int, height: Int
        let context = CIContext(options: [.cacheIntermediates: false])

        func draw(_ image: CGImage, _ pool: CVPixelBufferPool?) -> CVPixelBuffer? {
            guard let buffer = GIFMovie.emptyBuffer(pool, width, height) else { return nil }
            let picture = CIImage(cgImage: image)
            let size = picture.extent.size, area = CGRect(x: 0, y: 0, width: width, height: height)
            func placed(_ scale: CGFloat) -> CIImage {
                picture.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                    .transformed(by: CGAffineTransform(translationX: (area.width - size.width * scale) / 2, y: (area.height - size.height * scale) / 2))
            }
            let fill = max(area.width / size.width, area.height / size.height) * 1.1
            let back = placed(fill).clampedToExtent()
                .applyingGaussianBlur(sigma: Double(area.height) / 30)
                .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -1.2])
                .cropped(to: area)
            let front = placed(min(min(area.width / size.width, area.height / size.height), 6))
            let black = CIImage(color: .black).cropped(to: area)
            context.render(front.composited(over: back).composited(over: black), to: buffer, bounds: area, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            return buffer
        }
    }

    fileprivate static func emptyBuffer(_ pool: CVPixelBufferPool?, _ width: Int, _ height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        if let pool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) }
        if buffer == nil {
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &buffer)
        }
        return buffer
    }

    private static func pixelBuffer(_ image: CGImage, _ pool: CVPixelBufferPool?, _ width: Int, _ height: Int) -> CVPixelBuffer? {
        guard let buffer = emptyBuffer(pool, width, height) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        // See-through parts become black, like the space around a wallpaper.
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }
}
