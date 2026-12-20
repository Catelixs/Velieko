import AppKit
import UniformTypeIdentifiers

/// "Pause while I use …": the rules for particular apps, under Settings.
final class AppRulesView: NSStackView {
    private let host: SettingsWindowController
    private var store: VideoStore { .shared }

    init(host: SettingsWindowController) {
        self.host = host
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 12
        let rules = store.settings.appRules
        var rows: [NSView] = rules.enumerated().map { row($0.offset, $0.element) }
        if rules.isEmpty { rows.append(Form.note(L("For example: always pause while you play a certain game."))) }
        rows.append(Form.row([Form.button("addApp", L("Add app…")) { [weak self] in self?.showApps(from: $0) }, Form.spacer()]))
        rows.forEach {
            addArrangedSubview($0)
            $0.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func row(_ index: Int, _ rule: AppRule) -> NSView {
        let place = rule.app.hasPrefix("/") ? URL(fileURLWithPath: rule.app) : NSWorkspace.shared.urlForApplication(withBundleIdentifier: rule.app)
        let icon = NSImageView(image: place.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .application))
        icon.widthAnchor.constraint(equalToConstant: 22).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 22).isActive = true
        let actions = AppRule.Action.allCases
        let menu = Form.popup("appRule\(index)", actions.map(\.label), selected: actions.firstIndex(of: rule.action) ?? 0) { [weak self] choice in
            self?.change { if $0.indices.contains(index) { $0[index].action = actions[choice] } }
        }
        menu.setAccessibilityLabel(rule.name)
        let remove = Form.button("removeApp\(index)", "") { [weak self] _ in
            self?.change { if $0.indices.contains(index) { $0.remove(at: index) } }
        }
        remove.image = NSImage(systemSymbolName: "minus.circle", accessibilityDescription: L("Remove"))
        remove.isBordered = false
        remove.toolTip = L("Remove")
        return Form.row([icon, Form.text(rule.name), Form.spacer(), menu, remove])
    }

    private func change(_ edit: (inout [AppRule]) -> Void) {
        store.update { edit(&$0.appRules) }
        host.scheduleRefresh()
    }

    func add(_ id: String, _ name: String) {
        change { rules in
            if !rules.contains(where: { $0.app == id }) { rules.append(AppRule(app: id, name: name)) }
        }
    }

    /// The apps that are open now, or any other app.
    private func showApps(from view: NSView) {
        let known = Set(store.settings.appRules.map(\.app) + ["com.apple.finder", AppInfo.bundleID])
        let open = NSWorkspace.shared.runningApplications.compactMap { app -> (String, () -> Void)? in
            guard app.activationPolicy == .regular, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  let id = AppRule.id(app), !known.contains(id), let name = app.localizedName else { return nil }
            return (name, { [weak self] in self?.add(id, name) })
        }.sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
        host.popUpMenu(open + [(L("Another app…"), { [weak self] in self?.chooseApp() })], from: view)
    }

    private func chooseApp() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: window) { [weak self] in
            guard $0 == .OK else { return }
            for url in panel.urls {
                self?.add(Bundle(url: url)?.bundleIdentifier ?? url.path, FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""))
            }
        }
    }
}
