import Foundation

/// A download that stops as soon as it grows past `maxBytes`, so a file that is far too
/// large never fills the disk first. The file it gives back is the caller's to remove.
final class CappedDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    struct TooLarge: Error {}

    private let maxBytes: Int64
    private let lock = NSLock()
    private var continuation: CheckedContinuation<(URL, URLResponse), Error>?
    private var kept: URL?
    private var tooLarge = false

    private init(maxBytes: Int64) { self.maxBytes = maxBytes }

    static func fetch(_ request: URLRequest, configuration: URLSessionConfiguration = .ephemeral,
                      maxBytes: Int64) async throws -> (URL, URLResponse) {
        let download = CappedDownload(maxBytes: maxBytes)
        let session = URLSession(configuration: configuration, delegate: download, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                download.lock.withLock { download.continuation = continuation }
                task.resume()
            }
        } onCancel: { task.cancel() }
    }

    private func finish(_ result: Result<(URL, URLResponse), Error>) {
        let waiting = lock.withLock { () -> CheckedContinuation<(URL, URLResponse), Error>? in
            defer { continuation = nil }
            return continuation
        }
        guard let waiting else {
            if case .success(let (file, _)) = result { try? FileManager.default.removeItem(at: file) }
            return
        }
        waiting.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesWritten > maxBytes || totalBytesExpectedToWrite > maxBytes else { return }
        lock.withLock { tooLarge = true }
        downloadTask.cancel()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The system removes `location` when this returns: keep it under a name of our own.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Velieko-Download-\(UUID().uuidString)")
        if (try? FileManager.default.moveItem(at: location, to: file)) != nil { lock.withLock { kept = file } }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (file, large) = lock.withLock { (kept, tooLarge) }
        let size = file.flatMap { (try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? NSNumber)?.int64Value } ?? 0
        if large || size > maxBytes {
            if let file { try? FileManager.default.removeItem(at: file) }
            finish(.failure(TooLarge()))
        } else if let error {
            if let file { try? FileManager.default.removeItem(at: file) }
            finish(.failure(error))
        } else if let file, let response = task.response {
            finish(.success((file, response)))
        } else {
            finish(.failure(URLError(.cannotCreateFile)))
        }
    }
}
