import AppKit
import LimitGaugeCore

@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let service: UsageService
    private let codexService: UsageService
    private let grokService: UsageService
    private let item: NSStatusItem
    private let menu = NSMenu()
    private let warningDot = WarningDotView()
    private let openSettings: () -> Void
    var onTrackingChange: ((Bool) -> Void)?
    var onViewModeChange: (() -> Void)?
    private var isOpen = false
    private var redrawAtPastReset: Timer?
    private var wakeObserver: NSObjectProtocol?

    // The footer is built once and kept. Removing and re-adding standard items while the
    // menu is open leaves AppKit's layout stale: a blank row under Quit, and Settings
    // shifted out of the icon column.
    private let footerSeparator = NSMenuItem.separator()
    private let refreshItem = NSMenuItem()
    private let viewToggleItem = NSMenuItem()
    // Invisible last row whose key equivalent mirrors the global shortcut, so pressing the
    // chord while the menu is open closes it the way any menu key equivalent would.
    private let shortcutCloseItem = NSMenuItem()

    init(service: UsageService, codexService: UsageService, grokService: UsageService,
         openSettings: @escaping () -> Void) {
        self.service = service
        self.codexService = codexService
        self.grokService = grokService
        self.openSettings = openSettings
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        if let button = item.button {
            button.addSubview(warningDot)
            warningDot.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                warningDot.widthAnchor.constraint(equalToConstant: 6),
                warningDot.heightAnchor.constraint(equalToConstant: 6),
                warningDot.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -2),
                warningDot.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -3),
            ])
        }
        addFooter()
        // A timer's clock pauses during sleep, so a reset that passed during sleep is redrawn
        // on wake rather than a sleep's length late.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateIconAndOpenRows() }
        }
        updateIconAndOpenRows()
    }

    func toggleMenu() {
        if isOpen { menu.cancelTracking() }
        else { item.button?.performClick(nil) }
    }

    func updateIconAndOpenRows() {
        updateIcon()
        if isOpen { rebuild() }
    }

    func menuWillOpen(_ menu: NSMenu) {
        isOpen = true
        onTrackingChange?(true)
        let shortcut = Settings.keyboardShortcut
        shortcutCloseItem.keyEquivalent = shortcut?.menuKeyEquivalent ?? ""
        shortcutCloseItem.keyEquivalentModifierMask = shortcut?.menuModifiers ?? []
        rebuild()
        // Cached rows are already on screen; a stale snapshot refreshes behind them (ADR-0002).
        for service in [service, codexService, grokService] { service.refresh(.menuOpen) }
    }

    func menuDidClose(_ menu: NSMenu) {
        isOpen = false
        onTrackingChange?(false)
    }

    private func addFooter() {
        viewToggleItem.target = self
        viewToggleItem.action = #selector(flipViewMode)
        viewToggleItem.keyEquivalent = "\t"
        viewToggleItem.keyEquivalentModifierMask = []
        let settings = NSMenuItem(title: "Settings\u{2026}", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        // Not terminate(_:) directly: macOS 26 gives items with that action an icon of its own.
        let quit = NSMenuItem(title: "Quit limitgauge", action: #selector(self.quit), keyEquivalent: "q")
        quit.target = self
        shortcutCloseItem.target = self
        shortcutCloseItem.action = #selector(closeFromShortcut)
        shortcutCloseItem.view = NSView(frame: .zero)
        [footerSeparator, refreshItem, viewToggleItem, .separator(), settings, quit, shortcutCloseItem].forEach(menu.addItem)
    }

    private func rebuild() {
        let now = Date()
        replaceContent(with: contentItems(now: now))
        viewToggleItem.title = Settings.compactView ? "Detailed view" : "Compact view"

        let services = [service, codexService, grokService]
        refreshItem.view = MenuRows.action("Refresh", enabled: !services.contains(where: \.isRefreshing)) {
            for service in services { service.refresh(.refreshRow) }
        }
    }

    /// Swaps the rows above the footer. When the new rows have the same shape as the old,
    /// each item stays in place and only its view changes, so an open menu keeps its items.
    private func replaceContent(with items: [NSMenuItem]) {
        let current = Array(menu.items.prefix { $0 !== footerSeparator })
        let sameShape = current.count == items.count
            && zip(current, items).allSatisfy { $0.isSeparatorItem == $1.isSeparatorItem }
        if sameShape {
            for (old, new) in zip(current, items) where !old.isSeparatorItem {
                let view = new.view
                new.view = nil
                old.view = view
            }
            return
        }
        current.forEach(menu.removeItem)
        for (index, item) in items.enumerated() {
            menu.insertItem(item, at: index)
        }
    }

    private func contentItems(now: Date) -> [NSMenuItem] {
        if Settings.compactView { return compactItems(now: now) }
        var items: [NSMenuItem] = []
        let thresholds = Settings.thresholds

        items.append(providerHeader("Claude", service: service, now: now))
        items.append(.separator())

        if let problem = service.problem, service.snapshot == nil {
            items.append(MenuRows.message(problem.message))
        }

        if let snapshot = service.snapshot {
            if snapshot.sessionIsIdle {
                items.append(MenuRows.idleSession())
            } else if snapshot.sessionIsUnreadable {
                items.append(MenuRows.unreadableSession())
            }
            for limit in snapshot.limits {
                items.append(MenuRows.limit(limit, state: thresholds.state(of: limit, at: now), now: now, color: limit.kind == .weeklyScoped ? Settings.fableColor.color : Settings.claudeColor.color))
            }

            var extras: [NSMenuItem] = []
            if let cloud = snapshot.cloudCredits {
                let value = "\(Money.format(cloud.remainingDollars)) of \(Money.format(cloud.limitDollars)) left"
                let detail = cloud.resetsAt.map { ResetText.expires(at: $0) }
                extras.append(MenuRows.keyValue("Cloud session credits", value, detail: detail))
            }
            if let credits = snapshot.usageCredits {
                var value = "\(Money.format(credits.used, currency: credits.currency)) used"
                if let balance = credits.balance {
                    value += ", \(Money.format(balance, currency: credits.currency)) balance"
                }
                extras.append(MenuRows.keyValue("Usage credits", value))
            }
            if let resets = snapshot.limitResets, resets.ineligibleReason == nil {
                let value = resets.grants.isEmpty ? "No resets right now" : resets.grants.joined(separator: ", ")
                extras.append(MenuRows.keyValue("Limit resets", value))
            }
            if !extras.isEmpty {
                items.append(.separator())
                items.append(contentsOf: extras)
            }

            if let breakdown = snapshot.weeklyBreakdown, !breakdown.isEmpty {
                items.append(.separator())
                items.append(MenuRows.breakdown(breakdown))
            }

            if let problem = service.problem {
                items.append(.separator())
                items.append(MenuRows.message(problem.message))
            }
        }
        items.append(.separator())
        items += providerSection("Codex", service: codexService, thresholds: Settings.codexThresholds,
                                 color: Settings.codexColor.color, now: now)
        items.append(.separator())
        items += providerSection("Grok", service: grokService, thresholds: Settings.grokThresholds,
                                 color: Settings.grokColor.color, now: now)
        return items
    }

    /// A provider whose limits arrive as a plain list: its header, one row per limit, and its
    /// problem, if any, under the last good rows.
    private func providerSection(_ name: String, service: UsageService, thresholds: WarningThresholds,
                                 color: NSColor, now: Date) -> [NSMenuItem] {
        var items = [providerHeader(name, service: service, now: now)]
        for limit in service.snapshot?.limits ?? [] {
            items.append(MenuRows.limit(limit, state: thresholds.state(of: limit, at: now), now: now, color: color))
        }
        if let problem = service.problem {
            items.append(MenuRows.message(problem.message))
        }
        return items
    }

    /// Four weekly bars, one per quota: Claude across all models, Fable alone, Codex, Grok.
    private func compactItems(now: Date) -> [NSMenuItem] {
        let aggregate = service.snapshot?.limit(.weeklyAll)
        let fable = service.snapshot?.limits.first {
            $0.kind == .weeklyScoped && $0.scopeName?.caseInsensitiveCompare("Fable") == .orderedSame
        }
        return [
            CompactUsageRow.item(title: "Claude", readings: [
                .init(name: "", limit: aggregate, color: Settings.claudeColor.color)
            ], thresholds: Settings.thresholds, service: service, now: now),
            CompactUsageRow.item(title: "Fable", readings: [
                .init(name: "", limit: fable, color: Settings.fableColor.color)
            ], thresholds: Settings.thresholds, service: service, now: now),
            CompactUsageRow.item(title: "Codex", readings: [
                .init(name: "", limit: codexService.snapshot?.codexWeeklyLimit, color: Settings.codexColor.color)
            ], thresholds: Settings.codexThresholds, service: codexService, now: now),
            CompactUsageRow.item(title: "Grok", readings: [
                .init(name: "", limit: grokService.snapshot?.limit(GrokUsageReader.weeklyKind), color: Settings.grokColor.color)
            ], thresholds: Settings.grokThresholds, service: grokService, now: now)
        ]
    }

    private func providerHeader(_ name: String, service: UsageService, now: Date) -> NSMenuItem {
        var detail = service.snapshot.map { "Updated \(ResetText.ago($0.fetchedAt, now: now))" } ?? "No data yet"
        if service.isRefreshing { detail += " · Updating…" }
        return MenuRows.keyValue(name, service.plan?.displayName ?? "", detail: detail, quiet: true)
    }

    @objc private func showSettings() {
        openSettings()
    }

    /// Tab while the menu is open. Performing an item always closes the menu, so reopen it
    /// once tracking has ended to show the other layout right away.
    @objc private func flipViewMode() {
        Settings.compactView.toggle()
        onViewModeChange?()
        DispatchQueue.main.async { [weak self] in self?.item.button?.performClick(nil) }
    }

    /// The menu has already closed itself by the time this runs; nothing else to do.
    @objc private func closeFromShortcut() {}

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func updateIcon() {
        item.button?.image = StatusIcon.image(for: Settings.icon)
        let now = Date()
        let thresholds = Settings.thresholds
        let claudeReset = service.snapshot.flatMap { thresholds.earliestPastReset(in: $0, at: now) }
        let codexReset = codexService.snapshot.flatMap { Settings.codexThresholds.earliestPastReset(in: $0, at: now) }
        let grokReset = grokService.snapshot.flatMap { Settings.grokThresholds.earliestPastReset(in: $0, at: now) }
        let reset = [claudeReset, codexReset, grokReset].compactMap { $0 }.min()
        warningDot.isHidden = !(reset != nil && Settings.showsWarningDot)

        redrawAtPastReset?.invalidate()
        redrawAtPastReset = nil
        guard let reset else { return }
        let timer = Timer(fire: reset, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateIconAndOpenRows() }
        }
        RunLoop.main.add(timer, forMode: .common)
        redrawAtPastReset = timer
    }
}

/// The red dot drawn over the status item while a limit is past its threshold. A separate
/// view keeps the icon itself a template image, so it follows the menu bar appearance.
final class WarningDotView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemRed.setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }
}

enum Money {
    static func format(_ amount: Decimal, currency: String = "USD") -> String {
        amount.formatted(.currency(code: currency).precision(.fractionLength(0...2)))
    }
}
