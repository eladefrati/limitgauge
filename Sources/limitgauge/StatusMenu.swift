import AppKit
import LimitGaugeCore

@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let providers: [Provider]
    private let item: NSStatusItem
    private let menu = NSMenu()
    private let warningDot = WarningDotView()
    private let openSettings: () -> Void
    private var isOpen = false
    private var redrawAtPastReset: Timer?
    private var wakeObserver: NSObjectProtocol?
    /// Sections the user opened. Kept across menu closes while the app runs; empty at launch.
    private var expanded: Set<Provider.ID> = []
    /// Called as the menu opens and closes, so the menu shortcut can step aside while it is open.
    var onTrackingChange: ((Bool) -> Void)?

    // The footer is built once and kept. Removing and re-adding standard items while the
    // menu is open leaves AppKit's layout stale: a blank row under Quit, and Settings
    // shifted out of the icon column.
    private let footerSeparator = NSMenuItem.separator()
    private let updatedItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let refreshItem = NSMenuItem()
    // An invisible last row whose key equivalent is the menu shortcut, so pressing it while the
    // menu is open closes the menu the way any key equivalent does.
    private let shortcutCloseItem = NSMenuItem()

    init(providers: [Provider], openSettings: @escaping () -> Void) {
        self.providers = providers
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
        if isOpen { menu.cancelTracking() } else { item.button?.performClick(nil) }
    }

    func updateIconAndOpenRows() {
        updateIcon()
        if isOpen { rebuild() }
    }

    func menuWillOpen(_ menu: NSMenu) {
        isOpen = true
        onTrackingChange?(true)
        let shortcut = Settings.menuShortcut
        shortcutCloseItem.keyEquivalent = shortcut?.menuKeyEquivalent ?? ""
        shortcutCloseItem.keyEquivalentModifierMask = shortcut?.menuModifiers ?? []
        rebuild()
        // Cached rows are already on screen; a stale snapshot refreshes behind them (ADR-0002).
        for provider in enabled { provider.service.refresh(.menuOpen) }
    }

    private var enabled: [Provider] { providers.filter { $0.isEnabled() } }

    func menuDidClose(_ menu: NSMenu) {
        isOpen = false
        onTrackingChange?(false)
    }

    private func addFooter() {
        updatedItem.isEnabled = false
        let settings = NSMenuItem(title: "Settings\u{2026}", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        // Not terminate(_:) directly: macOS 26 gives items with that action an icon of its own.
        let quit = NSMenuItem(title: "Quit limitgauge", action: #selector(self.quit), keyEquivalent: "q")
        quit.target = self
        shortcutCloseItem.target = self
        shortcutCloseItem.action = #selector(closeFromShortcut)
        shortcutCloseItem.view = NSView(frame: .zero)
        [footerSeparator, updatedItem, refreshItem, .separator(), settings, quit, shortcutCloseItem].forEach(menu.addItem)
    }

    private func rebuild() {
        let now = Date()
        replaceContent(with: contentItems(now: now))

        let shown = enabled
        let refreshing = shown.contains { $0.service.isRefreshing }
        // One line for every provider: the oldest update is the one worth knowing.
        if refreshing {
            updatedItem.title = "Updating\u{2026}"
        } else if let oldest = shown.compactMap({ $0.service.snapshot?.fetchedAt }).min() {
            updatedItem.title = "Updated \(ResetText.ago(oldest, now: now))"
        } else {
            updatedItem.title = "No data yet"
        }
        refreshItem.view = MenuRows.action("Refresh", enabled: !refreshing) { [weak self] in
            guard let self else { return }
            for provider in self.enabled { provider.service.refresh(.refreshRow) }
        }
    }

    /// Swaps the rows above the footer. When the new rows have the same shape as the old,
    /// each item stays in place and only its view changes, so an open menu keeps its items.
    private func replaceContent(with items: [NSMenuItem]) {
        let current = Array(menu.items.prefix { $0 !== footerSeparator })
        let sameShape = current.count == items.count
            && zip(current, items).allSatisfy { $0.isSeparatorItem == $1.isSeparatorItem && $0.isEnabled == $1.isEnabled }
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
        let shown = enabled
        guard !shown.isEmpty else {
            return [MenuRows.message("No provider is on. Turn one on in Settings.")]
        }
        var items: [NSMenuItem] = []
        for provider in shown {
            if !items.isEmpty { items.append(.separator()) }
            items.append(contentsOf: section(provider, now: now))
        }
        return items
    }

    /// A provider's heading and its weekly limits; the rest only while the section is open.
    private func section(_ provider: Provider, now: Date) -> [NSMenuItem] {
        let service = provider.service
        let thresholds = provider.thresholds()
        let isOpen = expanded.contains(provider.id)
        let limits = service.snapshot?.limits ?? []
        let weekly = limits.filter(Self.isWeekly)
        let others = limits.filter { !Self.isWeekly($0) }
        let extras = service.snapshot.map(extraGroups) ?? []
        let hasMore = !others.isEmpty || !extras.isEmpty

        var items = [MenuRows.heading(provider.name, plan: service.plan?.displayName,
                                      chevron: hasMore ? (isOpen ? .expanded : .collapsed) : .none) { [weak self] in
            self?.toggle(provider.id)
        }]

        guard service.snapshot != nil else {
            if let problem = service.problem { items.append(MenuRows.message(problem.message)) }
            return items
        }
        for limit in weekly + (isOpen ? others : []) {
            items.append(MenuRows.limit(limit, state: thresholds.state(of: limit, at: now), now: now,
                                        color: provider.barColor(limit)))
        }
        if isOpen {
            for group in extras {
                items.append(.separator())
                items.append(contentsOf: group)
            }
        }
        if let problem = service.problem {
            items.append(.separator())
            items.append(MenuRows.message(problem.message))
        }
        return items
    }

    /// Collapsed, a section shows its weekly limits. A Codex window shorter than a week waits
    /// behind the chevron; every other limit is weekly.
    private static func isWeekly(_ limit: RateLimit) -> Bool {
        CodexUsageReader.windowMinutes(of: limit.kind).map { $0 >= 7 * 24 * 60 } ?? true
    }

    /// The rows below the limits, in groups between separators: credits, then the week's usage by product.
    private func extraGroups(_ snapshot: UsageSnapshot) -> [[NSMenuItem]] {
        var groups: [[NSMenuItem]] = []
        var credits: [NSMenuItem] = []
        if let cloud = snapshot.cloudCredits {
            let value = "\(Money.format(cloud.remainingDollars)) of \(Money.format(cloud.limitDollars)) left"
            let detail = cloud.resetsAt.map { ResetText.expires(at: $0) }
            credits.append(MenuRows.keyValue("Cloud session credits", value, detail: detail))
        }
        if let usage = snapshot.usageCredits {
            var value = "\(Money.format(usage.used, currency: usage.currency)) used"
            if let balance = usage.balance {
                value += ", \(Money.format(balance, currency: usage.currency)) balance"
            }
            credits.append(MenuRows.keyValue("Usage credits", value))
        }
        if let resets = snapshot.limitResets, resets.ineligibleReason == nil {
            let value = resets.grants.isEmpty ? "No resets right now" : resets.grants.joined(separator: ", ")
            credits.append(MenuRows.keyValue("Limit resets", value))
        }
        if !credits.isEmpty { groups.append(credits) }
        if let breakdown = snapshot.weeklyBreakdown, !breakdown.isEmpty {
            groups.append([MenuRows.breakdown(breakdown)])
        }
        return groups
    }

    private func toggle(_ id: Provider.ID) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
        if isOpen { rebuild() }
    }

    @objc private func showSettings() {
        openSettings()
    }

    /// The menu has already closed itself by the time this runs.
    @objc private func closeFromShortcut() {}

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func updateIcon() {
        item.button?.image = StatusIcon.image(for: Settings.icon)
        let now = Date()
        let reset = enabled.compactMap { provider in
            provider.service.snapshot.flatMap { provider.thresholds().earliestPastReset(in: $0, at: now) }
        }.min()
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
