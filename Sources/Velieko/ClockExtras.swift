import AppKit
import Combine
import IOKit.ps

/// The place of the weather, as the user typed it in.
struct Town: Codable, Equatable {
    var name: String
    var latitude: Double
    var longitude: Double
}

/// How full the battery is; `nil` on a Mac without one.
enum Battery {
    struct Level: Equatable { let percent: Int, isCharging: Bool }

    static var level: Level? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let facts = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any], facts[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = facts[kIOPSCurrentCapacityKey] as? Int, let most = facts[kIOPSMaxCapacityKey] as? Int, most > 0 else { continue }
            return Level(percent: min(max(now * 100 / most, 0), 100), isCharging: facts[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }

    static func symbol(_ level: Level) -> String {
        level.isCharging ? "battery.100.bolt" : "battery.\([0, 25, 50, 75, 100].min { abs($0 - level.percent) < abs($1 - level.percent) }!)"
    }
}

/// The weather of Open-Meteo: free, without an account. It gets the place, nothing else.
final class Weather {
    static let shared = Weather()
    struct Report: Equatable { let celsius: Double, symbol: String }

    /// Something changed: clocks draw again.
    static let changed = Notification.Name("VeliekoWeatherChanged")
    private var report: (town: Town, at: Date, report: Report)?
    private var asked: (town: Town, at: Date)?
    /// Half an hour is what the service itself needs for new numbers.
    private static let fresh = 1800.0, old = 3 * 3600.0, retry = 300.0

    /// What is known now; asks for something newer when it is time. Main thread.
    func now(in town: Town) -> Report? {
        let known = report.flatMap { $0.town == town ? $0 : nil }, age = known.map { abs($0.at.timeIntervalSinceNow) } ?? .infinity
        if age > Self.fresh, asked?.town != town || abs(asked!.at.timeIntervalSinceNow) > Self.retry { ask(town) }
        return age < Self.old ? known?.report : nil
    }

    private var backOnline: AnyCancellable?

    private init() {
        // Back online: ask right away instead of waiting for the next try.
        backOnline = NuvikoOnline.shared.$isOnline.removeDuplicates().dropFirst().filter { $0 }.receive(on: RunLoop.main).sink { [weak self] _ in
            self?.asked = nil
            NotificationCenter.default.post(name: Self.changed, object: nil)
        }
    }

    private func ask(_ town: Town) {
        // Offline the last weather stays a while; nothing is asked that cannot work.
        guard NuvikoOnline.shared.isOnline else { return }
        asked = (town, Date())
        Self.get("https://api.open-meteo.com/v1/forecast", ["latitude": "\(town.latitude)", "longitude": "\(town.longitude)", "current": "temperature_2m,weather_code,is_day"]) { [weak self] data in
            guard let self, let found = data.flatMap(Self.report) else { return }
            self.show(found, in: town)
        }
    }

    #if DEBUG
    /// How many towns were looked up, for the stress test.
    static var searches = 0
    static var fakeSearch = false
    #endif

    func show(_ found: Report, in town: Town) {
        report = (town, Date(), found)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    /// Looks up a place by its name. `failed` without internet, `nil` when there is no such place.
    static func find(_ name: String, language: String, _ answer: @escaping (_ town: Town?, _ failed: Bool) -> Void) {
        #if DEBUG
        searches += 1
        // The stress test asks nothing online.
        if fakeSearch { return DispatchQueue.main.asyncAfter(deadline: .now() + 1) { answer(nil, true) } }
        #endif
        get("https://geocoding-api.open-meteo.com/v1/search", ["name": name, "count": "1", "language": language]) { answer($0.flatMap(town), $0 == nil) }
    }

    private static func get(_ address: String, _ values: [String: String], _ answer: @escaping (Data?) -> Void) {
        var parts = URLComponents(string: address)!
        parts.queryItems = values.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: parts.url!, timeoutInterval: 15)
        request.setValue("Velieko", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { data, response, _ in
            let good = (response as? HTTPURLResponse)?.statusCode == 200 ? data : nil
            DispatchQueue.main.async { answer(good) }
        }.resume()
    }

    static func town(from answer: Data) -> Town? {
        guard let json = try? JSONSerialization.jsonObject(with: answer) as? [String: Any], let first = (json["results"] as? [[String: Any]])?.first,
              let name = first["name"] as? String, let latitude = first["latitude"] as? Double, let longitude = first["longitude"] as? Double else { return nil }
        // About a kilometre: enough for the weather.
        return Town(name: name, latitude: (latitude * 100).rounded() / 100, longitude: (longitude * 100).rounded() / 100)
    }

    static func report(from answer: Data) -> Report? {
        guard let json = try? JSONSerialization.jsonObject(with: answer) as? [String: Any], let now = json["current"] as? [String: Any],
              let celsius = now["temperature_2m"] as? Double, (-100...70).contains(celsius), let code = now["weather_code"] as? Int else { return nil }
        return Report(celsius: celsius, symbol: symbol(code, isDay: now["is_day"] as? Int != 0))
    }

    /// Weather codes of the WMO.
    static func symbol(_ code: Int, isDay: Bool) -> String {
        switch code {
        case 0, 1: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...57: return "cloud.drizzle.fill"
        case 61...67, 80...82: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    /// In the degrees of the Mac.
    static func degrees(_ celsius: Double, locale: Locale = .current) -> String {
        // System Settings can ask for other degrees than the region has.
        let chosen = locale == .current ? UserDefaults.standard.string(forKey: "AppleTemperatureUnit") : nil
        let isFahrenheit = chosen.map { $0 == "Fahrenheit" } ?? (locale.measurementSystem == .us)
        return "\(Int((isFahrenheit ? celsius * 9 / 5 + 32 : celsius).rounded()))°"
    }
}

/// Asks for which place the weather is.
enum TownQuestion {
    private(set) static weak var shown: NSPopover?

    /// Both licences ask for a name with a link where their data is used.
    private static func credits() -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.allowsEditingTextAttributes = true
        label.isSelectable = true
        let text = NSMutableAttributedString(string: L("Weather data by %@, places from %@", "Open-Meteo.com", "GeoNames"), attributes: [.font: Look.font(11), .foregroundColor: NSColor.quiet])
        for (name, address) in [("Open-Meteo.com", "https://open-meteo.com/"), ("GeoNames", "https://www.geonames.org/")] {
            let range = (text.string as NSString).range(of: name)
            if range.location != NSNotFound { text.addAttribute(.link, value: URL(string: address)!, range: range) }
        }
        label.attributedStringValue = text
        label.setAccessibilityIdentifier("weatherCredits")
        return label
    }

    static func ask(from view: NSView, _ town: Town?, _ choose: @escaping (Town) -> Void) {
        let field = NSTextField(string: town?.name ?? ""), status = Form.note(L("Weather by Open-Meteo.com. It only gets this place."))
        field.placeholderString = L("Your town")
        field.setAccessibilityLabel(L("Your town"))
        field.font = Look.font(13)
        let popover = NSPopover()
        // Pressed again while it is looking: the question that is on its way counts.
        final class Busy { var asking: String?, latest: String? }
        let busy = Busy()
        let find = { [weak field, weak status, weak popover] in
            guard let field, let status else { return }
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, busy.asking != name else { return }
            busy.asking = name
            busy.latest = name
            status.stringValue = L("Searching…")
            Weather.find(name, language: VideoStore.shared.settings.language.code) { [weak popover, weak status] town, failed in
                if busy.asking == name { busy.asking = nil }
                // Another name was asked for meanwhile: only that answer counts.
                guard busy.latest == name else { return }
                guard let town else {
                    status?.stringValue = failed ? L("No internet. Try again later.") : L("Can't find that place.")
                    return
                }
                // Clicked away meanwhile: then it was not wanted after all.
                guard let popover, popover.isShown else { return }
                popover.close()
                choose(town)
            }
        }
        field.cell?.sendsActionOnEndEditing = false
        field.onUse("town") { _ in find() }
        let button = Form.button("townFind", L("Show")) { _ in find() }
        let page = Form.column([OfflineBar(.other(en: "Finding your town works again once you are online.", nl: "Je plaats zoeken lukt weer zodra je online bent.")),
                                Form.row([field, button]), status, credits()], spacing: 9), holder = NSView()
        holder.addSubview(page)
        page.pin(to: holder, inset: 14)
        page.widthAnchor.constraint(equalToConstant: 250).isActive = true
        let controller = NSViewController()
        controller.view = holder
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.appearance = view.window?.appearance
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
        Form.tint(popover)
        holder.window?.makeFirstResponder(field)
        shown = popover
    }
}
