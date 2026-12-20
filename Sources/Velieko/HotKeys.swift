import AppKit
import Carbon

/// Global hotkeys (no accessibility permission needed, via Carbon hot keys):
/// ⌃⌥⌘P = pause/resume, ⌃⌥⌘→ = next video, ⌃⌥⌘← = previous video.
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    static let togglePause = 1
    static let nextVideo = 2
    static let previousVideo = 3

    static let pauseShortcut = "⌃⌥⌘P"
    static let nextShortcut = "⌃⌥⌘→"
    static let previousShortcut = "⌃⌥⌘←"

    var onAction: ((Int) -> Void)?
    private(set) var registeredCount = 0

    private var handlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private let signature: OSType = 0x4C57504C // 'LWPL'

    private init() {}

    func register() {
        guard handlerRef == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let userData, let event else { return noErr }
                let center = Unmanaged<HotKeyCenter>.fromOpaque(userData).takeUnretainedValue()
                var hotKeyID = EventHotKeyID()
                GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                center.onAction?(Int(hotKeyID.id))
                return noErr
            },
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &handlerRef
        )

        let modifiers = UInt32(controlKey | optionKey | cmdKey)
        registerHotKey(id: Self.togglePause, keyCode: UInt32(kVK_ANSI_P), modifiers: modifiers)
        registerHotKey(id: Self.nextVideo, keyCode: UInt32(kVK_RightArrow), modifiers: modifiers)
        registerHotKey(id: Self.previousVideo, keyCode: UInt32(kVK_LeftArrow), modifiers: modifiers)
    }

    private func registerHotKey(id: Int, keyCode: UInt32, modifiers: UInt32) {
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: signature, id: UInt32(id))
        let status = RegisterEventHotKey(
            keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref
        )
        if status == noErr, let ref {
            hotKeyRefs.append(ref)
            registeredCount += 1
        }
    }

    deinit {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
        }
    }
}

/// Launch at login through a per-user LaunchAgent. The agent starts the app
/// with `--background` so it quietly applies the wallpaper at login.
enum LaunchAtLogin {
    static let agentLabel = AppInfo.bundleID

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(agentLabel).plist")
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    /// Brings a start-up item from an older version up to date.
    static func updateIfNeeded() {
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let path = (plist["ProgramArguments"] as? [String])?.first,
              // Made by an older version, or the app was moved to another folder.
              path == executablePath ? plist["KeepAlive"] == nil
                : !FileManager.default.fileExists(atPath: path) && !AppInfo.isRunningFromDownload else { return }
        setEnabled(true)
    }

    static var executablePath: String {
        Bundle.main.executablePath ?? CommandLine.arguments[0]
    }

    static func setEnabled(_ enabled: Bool) {
        if enabled {
            let directory = plistURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "Label": agentLabel,
                "ProgramArguments": [executablePath, "--background"],
                "RunAtLoad": true,
                "LimitLoadToSessionType": "Aqua",
                "ProcessType": "Interactive",
                // macOS starts the app again after a crash, not after "Stop".
                "KeepAlive": ["Crashed": true]
            ]
            if let data = try? PropertyListSerialization.data(
                fromPropertyList: plist, format: .xml, options: 0
            ) {
                try? data.write(to: plistURL, options: .atomic)
            }
        } else {
            try? FileManager.default.removeItem(at: plistURL)
        }
    }
}
