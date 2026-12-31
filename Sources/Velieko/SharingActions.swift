import AppKit
import UniformTypeIdentifiers

/// Sharing and importing. Imported wallpapers go to the preview first.
extension SettingsWindowController {
    func showShareMenu(from view: NSView) {
        // A link only holds the options, so a video has to travel as a file.
        guard pickedVideo == nil else { return savePackage() }
        popUpMenu([
            (L("Copy link"), { [weak self] in self?.copy(WallpaperSharing.link, L("Link copied")) }),
            (L("Copy share code"), { [weak self] in self?.copy(WallpaperSharing.code, L("Share code copied")) }),
            (L("Save as file…"), { [weak self] in self?.savePackage() })
        ], from: view)
    }

    /// The wallpaper in the preview, as if it is the main one.
    private var shared: WallpaperSettings {
        var settings = draft
        settings.choose(picked)
        return settings
    }

    private func copy(_ make: (SharedWallpaper) -> String, _ done: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(make(WallpaperSharing.payload(from: shared)), forType: .string)
        setStatus(done)
    }

    private func savePackage() {
        guard let window else { return }
        let shared = shared
        let panel = NSSavePanel()
        panel.nameFieldStringValue = WallpaperSharing.suggestedPackageName(for: WallpaperSharing.payload(from: shared))
        panel.isExtensionHidden = false
        panel.message = L("Anyone with Velieko can open this file.")
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self, var url = panel.url else { return }
            if url.pathExtension.lowercased() != "lwp" { url = url.appendingPathExtension("lwp") }
            // Packing a long video takes a while.
            self.setStatus(L("Saving…"))
            Task { @MainActor [url] in
                do {
                    try await Task.detached(priority: .userInitiated) { try Self.writePackage(shared, to: url) }.value
                    self.setStatus(L("Saved as %@", url.lastPathComponent))
                } catch {
                    self.fail(error)
                }
            }
        }
    }

    private nonisolated static func writePackage(_ settings: WallpaperSettings, to url: URL, remoteVideoURL: String? = nil) throws {
        let video = settings.mode == .video ? settings.selectedVideo : nil
        let file = video.map { URL(fileURLWithPath: $0.path) }.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        try WallpaperSharing.makePackage(payload: WallpaperSharing.payload(from: settings, videoURL: remoteVideoURL), videoFileURL: file, to: url)
    }

    private func fail(_ error: Error) {
        setStatus(error.localizedDescription)
        NSSound.beep()
    }

    // MARK: - Importing

    func askForShareText() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = L("Paste a link or share code")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = "https://…  ·  velieko://…  ·  LW1:…"
        alert.accessoryView = field
        alert.addButton(withTitle: L("Open"))
        alert.addButton(withTitle: L("Cancel"))
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            // After the sheet is gone, so a next question can open.
            if response == .alertFirstButtonReturn { DispatchQueue.main.async { self?.handleShareText(field.stringValue) } }
        }
    }

    func choosePackage() {
        guard let window else { return }
        let panel = NSOpenPanel()
        if let type = UTType(filenameExtension: "lwp") { panel.allowedContentTypes = [type] }
        panel.beginSheetModal(for: window) { [weak self] in
            if $0 == .OK, let url = panel.url { self?.importPackage(at: url) }
        }
    }

    /// A pasted share code, velieko:// link, http(s) link or JSON.
    func handleShareText(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        do {
            switch try WallpaperSharing.parse(text) {
            case .payload(let payload):
                guard let address = payload.video?.url, !address.isEmpty else { return apply(payload, videoFile: nil) }
                guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased()), url.host?.isEmpty == false else {
                    throw ShareError.invalidLink
                }
                confirmDownload(payload.name, from: url) { [weak self] in
                    let file = try await WallpaperSharing.downloadVideo(from: url, suggestedName: payload.video?.name)
                    defer { WallpaperSharing.removeTemporary(file) }
                    self?.apply(payload, videoFile: file)
                }
            case .remote(let url):
                guard let kind = WallpaperSharing.remoteKind(url) else { throw ShareError.notVideo }
                let name = WallpaperSharing.sanitizeFileName(url.lastPathComponent)
                confirmDownload(name, from: url) { [weak self] in
                    if kind == .package {
                        let file = try await WallpaperSharing.downloadPackage(from: url)
                        defer { WallpaperSharing.removeTemporary(file) }
                        try await self?.openPackage(file)
                    } else {
                        let file = try await WallpaperSharing.downloadVideo(from: url, suggestedName: nil)
                        defer { WallpaperSharing.removeTemporary(file) }
                        self?.apply(SharedWallpaper(video: SharedVideo(name: name)), videoFile: file)
                    }
                }
            }
        } catch {
            fail(error)
        }
    }

    /// A `.lwp` file that was opened, dropped or chosen.
    func importPackage(at url: URL) {
        setStatus(L("Adding…"))
        Task { @MainActor in
            do { try await openPackage(url) } catch { fail(error) }
        }
    }

    @MainActor private func openPackage(_ url: URL) async throws {
        let (payload, video) = try await Task.detached(priority: .userInitiated) { try WallpaperSharing.extractPackage(at: url) }.value
        defer { if let video { WallpaperSharing.removeTemporary(video) } }
        apply(payload, videoFile: video)
    }

    /// Nothing is fetched from the internet without a yes.
    private func confirmDownload(_ name: String?, from url: URL, _ download: @escaping @MainActor () async throws -> Void) {
        let start = { [weak self] in
            self?.setStatus(L("Downloading…"))
            Task { @MainActor in
                do { try await download() } catch { self?.fail(error) }
            }
            return
        }
        if autoConfirmShares { return start() }
        show(.wallpaper)
        guard let window else { return }
        let alert = NSAlert()
        // The name comes from outside: on one line and short, so where it comes from stays in view.
        alert.messageText = name.flatMap(VideoItem.cleanName).map { L("Add “%@”?", $0) } ?? L("Add this wallpaper?")
        alert.informativeText = L("The video is downloaded from %@ (1 GB at most).", url.host ?? "?") + "\n"
            + L("You see it in the preview first; nothing changes until you save.")
        alert.addButton(withTitle: L("Download"))
        alert.addButton(withTitle: L("Cancel"))
        alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { start() } }
    }

    /// Puts a shared wallpaper in the preview. A video file is copied to the
    /// library; with only a name, a video you already have is used.
    private func apply(_ payload: SharedWallpaper, videoFile: URL?) {
        var chosen: VideoItem?
        if let shared = payload.video {
            if let videoFile, let item = store.importVideo(from: videoFile, preferredName: shared.name) {
                addToLibrary(item)
                chosen = item
            } else {
                let stem = (shared.name as NSString).deletingPathExtension.lowercased()
                chosen = store.settings.playlist.first { $0.name == shared.name } ?? store.settings.playlist.first { $0.title.lowercased() == stem }
            }
            if var item = chosen {
                let start = VideoItem.moment(shared.trimStart), end = VideoItem.moment(shared.trimEnd)
                item.trimStart = start
                item.trimEnd = end > start + 0.05 ? end : 0
                item.volume = min(max(shared.volume ?? 0, 0), 1)
                item.speed = min(max(payload.speed ?? 1, 0.25), 2)
                item.effect = shared.effect.flatMap(TemplateAnimation.init) ?? .none
                item.amount = min(max(shared.amount ?? 1, 0.2), 2)
                item.zooms = shared.zooms ?? true
                item.depth = shared.depth ?? false
                chosen = item
            }
        }
        if !autoConfirmShares { show(.wallpaper) }
        if let chosen {
            present(chosen.id.uuidString, edited: chosen)
        } else if let name = payload.video?.name {
            setStatus(L("You don't have the video “%@”.", VideoItem.cleanName(name) ?? "?"))
        } else if let template = payload.templateID, WallpaperTemplates.exists(template) {
            present(WallpaperSettings.Choice.template(WallpaperTemplates.template(id: template).id))
        } else {
            setStatus(L("There is no wallpaper in it that Velieko knows."))
        }
    }

    /// Writes every kind of share to a folder (hidden `--export-share` test hook).
    func exportShare(to directory: URL, remoteVideoURL: String? = nil) {
        let payload = WallpaperSharing.payload(from: store.settings, videoURL: remoteVideoURL)
        func write(_ text: String, _ name: String) throws {
            try text.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(payload).write(to: directory.appendingPathComponent("share.json"))
            try write(WallpaperSharing.code(for: payload), "share-code.txt")
            try write(WallpaperSharing.link(for: payload), "share-link.txt")
            try Self.writePackage(store.settings, to: directory.appendingPathComponent("share.lwp"), remoteVideoURL: remoteVideoURL)
        } catch {
            fail(error)
        }
    }
}
