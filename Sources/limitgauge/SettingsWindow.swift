import AppKit
import LimitGaugeCore
import ServiceManagement

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    private let notifier: Notifier
    private let shortcut: GlobalShortcut
    private let scopedLimitName: () -> String?
    private let onChange: () -> Void
    private var window: NSWindow?
    private var generalRows: NSGridView?
    private var general: NSViewController?
    private var tabs: NSTabViewController?
    /// The General tab's height around its grid: the margins and the version line.
    private var generalChrome: CGFloat = 0
    private var recorder: ShortcutRecorder?

    private let notifications = NSButton(checkboxWithTitle: "Notify when a limit passes its threshold", target: nil, action: nil)
    private let permissionNote = NSTextField(wrappingLabelWithString: "")
    private let openSystemSettings = NSButton(title: "Open Notification Settings", target: nil, action: nil)
    private let iconPopup = NSPopUpButton()
    private let dot = NSButton(checkboxWithTitle: "Show a red dot on the icon past a threshold", target: nil, action: nil)
    private let launch = NSButton(checkboxWithTitle: "Launch at login", target: nil, action: nil)

    private let showClaude = NSButton(checkboxWithTitle: "Show Claude in the menu", target: nil, action: nil)
    private let weekField = NSTextField()
    private let scopedLabel = NSTextField(labelWithString: "Model this week")
    private let scopedField = NSTextField()
    private let scopedColorLabel = NSTextField(labelWithString: "Model this week")
    private var weekColor: ColorSwatch?
    private var scopedColor: ColorSwatch?

    private let showCodex = NSButton(checkboxWithTitle: "Show Codex in the menu", target: nil, action: nil)
    private let codexField = NSTextField()
    private var codexColor: ColorSwatch?

    private let showGrok = NSButton(checkboxWithTitle: "Show Grok in the menu", target: nil, action: nil)
    private let grokField = NSTextField()
    private var grokColor: ColorSwatch?

    init(notifier: Notifier, shortcut: GlobalShortcut, scopedLimitName: @escaping () -> String?,
         onChange: @escaping () -> Void) {
        self.notifier = notifier
        self.shortcut = shortcut
        self.scopedLimitName = scopedLimitName
        self.onChange = onChange
        super.init()
    }

    func show() {
        if window == nil { window = makeWindow() }
        load()
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        // Opened from the status menu, this agent app may be refused the cooperative activation
        // and its window would land behind the front app; ordering it front regardless keeps it
        // visible either way.
        window?.orderFrontRegardless()
        NSApp.activate()
    }

    private func makeWindow() -> NSWindow {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        self.tabs = tabs
        let rows = generalGrid()
        let general = tab(rows, label: "General", image: TabIcons.general)
        self.general = general.viewController
        generalChrome = (general.viewController?.preferredContentSize.height ?? 0) - rows.fittingSize.height
        tabs.addTabViewItem(general)
        tabs.addTabViewItem(tab(claudeGrid(), label: "Claude", image: TabIcons.claude))
        tabs.addTabViewItem(tab(providerGrid(name: "Codex", show: showCodex, field: codexField,
                                             bar: .codex, picker: &codexColor),
                                label: "Codex", image: TabIcons.codex))
        tabs.addTabViewItem(tab(providerGrid(name: "Grok", show: showGrok, field: grokField,
                                             bar: .grok, picker: &grokColor),
                                label: "Grok", image: TabIcons.grok))

        let w = NSWindow(contentViewController: tabs)
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.delegate = self
        return w
    }

    /// A tab whose view is `grid` above the version line, sized to fit.
    private func tab(_ grid: NSGridView, label: String, image: NSImage?) -> NSTabViewItem {
        grid.rowSpacing = 8
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 0).width = 150
        grid.yPlacement = .center
        for index in 0..<grid.numberOfRows where grid.row(at: index).numberOfCells == 2
            && grid.cell(atColumnIndex: 0, rowIndex: index).contentView == nil
            && grid.cell(atColumnIndex: 1, rowIndex: index).contentView == nil {
            grid.row(at: index).height = 4
        }

        let shortVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let commit = Bundle.main.object(forInfoDictionaryKey: VersionLabel.commitKey) as? String
        let version = NSTextField(labelWithString: VersionLabel.text(version: shortVersion, commit: commit))
        version.font = .systemFont(ofSize: 11)
        version.textColor = .tertiaryLabelColor
        version.alignment = .right

        let content = NSView()
        grid.translatesAutoresizingMaskIntoConstraints = false
        version.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(grid)
        content.addSubview(version)
        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(equalToConstant: 540),
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -20),
            version.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 16),
            version.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            version.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
        ])
        let controller = NSViewController()
        controller.view = content
        // The tab controller passes the selected tab's title on to the window.
        controller.title = label
        controller.preferredContentSize = content.fittingSize
        let item = NSTabViewItem(viewController: controller)
        item.label = label
        item.image = image
        return item
    }

    private func generalGrid() -> NSGridView {
        let recorder = ShortcutRecorder(shortcut: shortcut) { [weak self] in self?.fitGeneral() }
        self.recorder = recorder
        let grid = NSGridView(views: [
            [label("Notifications"), notifications],
            [NSGridCell.emptyContentView, permissionNote],
            [NSGridCell.emptyContentView, openSystemSettings],
            [NSGridCell.emptyContentView, NSGridCell.emptyContentView],
            [label("Menu bar"), iconPopup],
            [NSGridCell.emptyContentView, dot],
            [NSGridCell.emptyContentView, NSGridCell.emptyContentView],
            [label("Menu shortcut"), recorder],
            [NSGridCell.emptyContentView, NSGridCell.emptyContentView],
            [label("General"), launch],
        ])
        generalRows = grid

        notifications.target = self
        notifications.action = #selector(notificationsChanged)
        openSystemSettings.target = self
        openSystemSettings.action = #selector(openNotificationSettings)
        openSystemSettings.bezelStyle = .accessoryBarAction
        permissionNote.font = .systemFont(ofSize: 11)
        permissionNote.textColor = .secondaryLabelColor
        permissionNote.preferredMaxLayoutWidth = 300
        for icon in Settings.Icon.allCases {
            iconPopup.addItem(withTitle: icon.title)
            iconPopup.lastItem?.representedObject = icon.rawValue
            iconPopup.lastItem?.image = NSImage(systemSymbolName: icon.rawValue, accessibilityDescription: nil)
        }
        iconPopup.target = self
        iconPopup.action = #selector(iconChanged)
        dot.target = self
        dot.action = #selector(dotChanged)
        launch.target = self
        launch.action = #selector(launchChanged)
        return grid
    }

    private func claudeGrid() -> NSGridView {
        let week = ColorSwatch(name: "This week", color: Settings.barColor(.week)) { [weak self] color in
            Settings.setBarColor(color, for: .week)
            self?.onChange()
        }
        let scoped = ColorSwatch(name: "Model this week", color: Settings.barColor(.scopedWeek)) { [weak self] color in
            Settings.setBarColor(color, for: .scopedWeek)
            self?.onChange()
        }
        weekColor = week
        scopedColor = scoped
        for l in [scopedLabel, scopedColorLabel] { l.font = .systemFont(ofSize: 13) }
        for field in [weekField, scopedField] {
            field.target = self
            field.action = #selector(claudeThresholdChanged)
        }
        showClaude.target = self
        showClaude.action = #selector(providersChanged)
        return NSGridView(views: [
            [label("Claude"), showClaude],
            [NSGridCell.emptyContentView, NSGridCell.emptyContentView],
            [label("Warning thresholds"), NSGridCell.emptyContentView],
            [label("This week", secondary: true), percentRow(weekField)],
            [scopedLabel, percentRow(scopedField)],
            [NSGridCell.emptyContentView, NSGridCell.emptyContentView],
            [label("Bar colors"), NSGridCell.emptyContentView],
            [label("This week", secondary: true), week],
            [scopedColorLabel, scoped],
        ])
    }

    /// The Codex and Grok tabs: a switch, one threshold and one bar colour.
    private func providerGrid(name: String, show: NSButton, field: NSTextField, bar: Settings.Bar,
                              picker: inout ColorSwatch?) -> NSGridView {
        let colors = ColorSwatch(name: name, color: Settings.barColor(bar)) { [weak self] color in
            Settings.setBarColor(color, for: bar)
            self?.onChange()
        }
        picker = colors
        show.target = self
        show.action = #selector(providersChanged)
        field.target = self
        field.action = #selector(providerThresholdChanged)
        return NSGridView(views: [
            [label(name), show],
            [NSGridCell.emptyContentView, NSGridCell.emptyContentView],
            [label("Warning threshold"), percentRow(field)],
            [NSGridCell.emptyContentView, NSGridCell.emptyContentView],
            [label("Bar color"), colors],
        ])
    }

    private func label(_ text: String, secondary: Bool = false) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = secondary ? .systemFont(ofSize: 13) : .systemFont(ofSize: 13, weight: .semibold)
        return l
    }

    private func percentRow(_ field: NSTextField) -> NSView {
        field.formatter = {
            let f = NumberFormatter()
            f.minimum = 1
            f.maximum = 100
            f.allowsFloats = false
            return f
        }()
        field.alignment = .right
        field.widthAnchor.constraint(equalToConstant: 48).isActive = true
        let row = NSStackView(views: [field, NSTextField(labelWithString: "%")])
        row.orientation = .horizontal
        row.spacing = 4
        return row
    }

    private func load() {
        let t = Settings.thresholds
        let scoped = scopedLimitName().map { "\($0) this week" } ?? "Model this week"
        scopedLabel.stringValue = scoped
        scopedColorLabel.stringValue = scoped
        scopedColor?.name = scoped
        weekField.integerValue = t.weeklyAll
        scopedField.integerValue = t.weeklyScoped
        codexField.integerValue = Settings.codexThreshold
        grokField.integerValue = Settings.grokThreshold
        showClaude.state = Settings.claudeEnabled ? .on : .off
        showCodex.state = Settings.codexEnabled ? .on : .off
        showGrok.state = Settings.grokEnabled ? .on : .off
        weekColor?.color = Settings.barColor(.week)
        scopedColor?.color = Settings.barColor(.scopedWeek)
        codexColor?.color = Settings.barColor(.codex)
        grokColor?.color = Settings.barColor(.grok)
        notifications.state = Settings.notificationsEnabled ? .on : .off
        iconPopup.selectItem(at: Settings.Icon.allCases.firstIndex(of: Settings.icon) ?? 0)
        dot.state = Settings.showsWarningDot ? .on : .off
        launch.state = SMAppService.mainApp.status == .enabled ? .on : .off
        recorder?.load()
        refreshPermissionNote()
    }

    private func refreshPermissionNote() {
        Task { [weak self] in
            guard let self else { return }
            let status = await notifier.authorizationStatus()
            let denied = status == .denied
            permissionNote.stringValue = denied
                ? "Notifications are turned off for limitgauge in System Settings."
                : (status == .notDetermined
                    ? (Settings.notificationsEnabled
                        ? "macOS asks for permission when limitgauge launches."
                        : "macOS asks for permission when you turn notifications on.")
                    : "")
            // Hide the rows, not just the views, so the grid gives their space back.
            generalRows?.cell(for: permissionNote)?.row?.isHidden = permissionNote.stringValue.isEmpty
            generalRows?.cell(for: openSystemSettings)?.row?.isHidden = !denied
            fitGeneral()
        }
    }

    /// The General tab changes height when the permission rows show or hide. The tab
    /// controller sizes the window only when the tab is selected, so an open General tab is
    /// resized here, keeping the window's top edge in place.
    private func fitGeneral() {
        // Measured from the grid: the tab view pins the tab's own view to its current height.
        guard let general, let generalRows else { return }
        let size = NSSize(width: general.preferredContentSize.width,
                          height: generalRows.fittingSize.height + generalChrome)
        general.preferredContentSize = size
        guard let window, let content = window.contentView, tabs?.selectedTabViewItemIndex == 0 else { return }
        let delta = size.height - content.frame.height
        guard delta != 0 else { return }
        var frame = window.frame
        frame.origin.y -= delta
        frame.size.height += delta
        window.setFrame(frame, display: true)
    }

    @objc private func claudeThresholdChanged() {
        Settings.thresholds = WarningThresholds(
            weeklyAll: clamp(weekField.integerValue),
            weeklyScoped: clamp(scopedField.integerValue)
        )
        load()
        onChange()
    }

    @objc private func providerThresholdChanged() {
        Settings.codexThreshold = clamp(codexField.integerValue)
        Settings.grokThreshold = clamp(grokField.integerValue)
        load()
        onChange()
    }

    @objc private func providersChanged() {
        Settings.claudeEnabled = showClaude.state == .on
        Settings.codexEnabled = showCodex.state == .on
        Settings.grokEnabled = showGrok.state == .on
        onChange()
    }

    private func clamp(_ v: Int) -> Int { min(max(v, 1), 100) }

    @objc private func notificationsChanged() {
        Settings.notificationsEnabled = notifications.state == .on
        Task {
            if Settings.notificationsEnabled { await notifier.requestAuthorizationIfEnabled() }
            // A warning that was due while notifications were off goes out now (ADR-0005).
            onChange()
            refreshPermissionNote()
        }
    }

    @objc private func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func iconChanged() {
        if let raw = iconPopup.selectedItem?.representedObject as? String, let icon = Settings.Icon(rawValue: raw) {
            Settings.icon = icon
        }
        onChange()
    }

    @objc private func dotChanged() {
        Settings.showsWarningDot = dot.state == .on
        onChange()
    }

    @objc private func launchChanged() {
        do {
            if launch.state == .on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            Log.app.error("launch at login: \(error.localizedDescription, privacy: .public)")
            launch.state = SMAppService.mainApp.status == .enabled ? .on : .off
        }
    }

    func windowWillClose(_ notification: Notification) {
        // Commit a threshold that was typed but not confirmed with Return or Tab.
        window?.makeFirstResponder(nil)
        recorder?.cancelRecording()
        // A pick made after the window closes must not change a bar.
        for swatch in [weekColor, scopedColor, codexColor, grokColor] { swatch?.closePopover() }
        NSColorPanel.shared.setTarget(nil)
        NSColorPanel.shared.close()
    }
}
