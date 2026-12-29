import Foundation

/// A download that stops as soon as it grows past `maxBytes`, so a file that is far too
/// large never fills the disk first. Velieko writes the file itself, so a download that is
/// stopped, fails or is cancelled leaves nothing behind. The file it gives back is the caller's to remove.
final class CappedDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct TooLarge: Error {}

    private let maxBytes: Int64
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("Velieko-Download-\(UUID().uuidString)")
    private let lock = NSLock()
    private var continuation: CheckedContinuation<(URL, URLResponse), Error>?
    private var handle: FileHandle?
    private var written: Int64 = 0
    private var tooLarge = false
    private var failed: Error?

    private init(maxBytes: Int64) { self.maxBytes = maxBytes }

    static func fetch(_ request: URLRequest, configuration: URLSessionConfiguration = .ephemeral,
                      maxBytes: Int64) async throws -> (URL, URLResponse) {
        let download = CappedDownload(maxBytes: maxBytes)
        let session = URLSession(configuration: configuration, delegate: download, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                download.lock.withLock { download.continuation = continuation }
                task.resume()
            }
        } onCancel: { task.cancel() }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if response.expectedContentLength > maxBytes {
            lock.withLock { tooLarge = true }
            return completionHandler(.cancel)
        }
        guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let opened = try? FileHandle(forWritingTo: file) else {
            lock.withLock { failed = URLError(.cannotCreateFile) }
            return completionHandler(.cancel)
        }
        lock.withLock { handle = opened }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let stop: Bool = lock.withLock {
            guard !tooLarge, failed == nil, let handle else { return true }
            written += Int64(data.count)
            if written > maxBytes { tooLarge = true; return true }
            do { try handle.write(contentsOf: data) } catch { failed = error; return true } // a full disk
            return false
        }
        if stop { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (waiting, large, problem): (CheckedContinuation<(URL, URLResponse), Error>?, Bool, Error?) = lock.withLock {
            try? handle?.close()
            handle = nil
            defer { continuation = nil }
            return (continuation, tooLarge, failed ?? error)
        }
        let result: Result<(URL, URLResponse), Error>
        if large { result = .failure(TooLarge()) }
        else if let problem { result = .failure(problem) }
        else if let response = task.response, FileManager.default.fileExists(atPath: file.path) { result = .success((file, response)) }
        else { result = .failure(URLError(.zeroByteResource)) }
        if case .failure = result { try? FileManager.default.removeItem(at: file) }
        guard let waiting else { try? FileManager.default.removeItem(at: file); return }
        waiting.resume(with: result)
    }
}
