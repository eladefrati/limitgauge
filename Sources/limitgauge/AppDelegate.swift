import AppKit
import LimitGaugeCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var providers: [Provider] = []
    private var pollers: [Provider.ID: Poller] = [:]
    private var statusMenu: StatusMenu!
    private var settingsWindow: SettingsWindow!
    private var shortcut: GlobalShortcut!
    /// Providers that were on at the last check, so turning one on fetches it at once.
    private var enabledProviders: Set<Provider.ID> = []
    private let notifier = Notifier()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let claude = UsageService(
            readToken: { () async throws(CredentialError) -> AccessToken in
                try await ClaudeCodeCredentials().read()
            },
            fetcher: UsageAPI(),
            store: SnapshotStore(),
            delivery: notifier,
            thresholds: { Settings.thresholds }
        )
        let codex = UsageService(
            readCodex: { () async throws(CodexUsageError) -> ProviderReading in
                try await CodexUsageReader().read()
            },
            store: SnapshotStore(namespace: "codex"),
            delivery: notifier,
            thresholds: { Settings.codexThresholds }
        )
        // One reader for the app's life: it remembers the token Cursor last rejected (ADR-0009).
        let grokReader = GrokUsageReader()
        let grok = UsageService(
            readGrok: { poll throws(GrokUsageError) -> ProviderReading in
                try await grokReader.read(poll: poll)
            },
            store: SnapshotStore(namespace: "grok"),
            delivery: notifier,
            thresholds: { Settings.grokThresholds }
        )
        providers = [
            Provider(id: .claude, name: "Claude", service: claude,
                     thresholds: { Settings.thresholds }, isEnabled: { Settings.claudeEnabled },
                     barColor: { Settings.barColor($0.kind == .weeklyScoped ? .scopedWeek : .week) ?? .controlAccentColor }),
            Provider(id: .codex, name: "Codex", service: codex,
                     thresholds: { Settings.codexThresholds }, isEnabled: { Settings.codexEnabled },
                     barColor: { _ in Settings.barColor(.codex) ?? .controlAccentColor }),
            Provider(id: .grok, name: "Grok", service: grok,
                     thresholds: { Settings.grokThresholds }, isEnabled: { Settings.grokEnabled },
                     barColor: { _ in Settings.barColor(.grok) ?? .controlAccentColor }),
        ]

        shortcut = GlobalShortcut { [weak self] in self?.statusMenu?.toggleMenu() }
        shortcut.apply(Settings.menuShortcut)
        settingsWindow = SettingsWindow(
            notifier: notifier,
            shortcut: shortcut,
            scopedLimitName: { claude.snapshot?.limit(.weeklyScoped)?.scopeName },
            onChange: { [weak self] in self?.settingsChanged() }
        )
        statusMenu = StatusMenu(providers: providers) { [weak self] in self?.settingsWindow.show() }
        statusMenu.onTrackingChange = { [weak self] tracking in self?.shortcut.setMenuTracking(tracking) }

        for provider in providers {
            let service = provider.service
            pollers[provider.id] = Poller { service.refresh(.poll) }
            service.onChange = { [weak self] in self?.serviceChanged(provider) }
            if provider.isEnabled() {
                enabledProviders.insert(provider.id)
                service.refresh(.launch)
            }
        }
        Task {
            if await notifier.requestAuthorizationIfEnabled() { reevaluateWarnings() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        shortcut.stop()
    }

    private func settingsChanged() {
        for provider in providers {
            let on = provider.isEnabled()
            let wasOn = enabledProviders.contains(provider.id)
            if on == wasOn { continue }
            if on {
                enabledProviders.insert(provider.id)
                provider.service.refresh(.launch)
            } else {
                enabledProviders.remove(provider.id)
            }
            serviceChanged(provider)
        }
        statusMenu.updateIconAndOpenRows()
        reevaluateWarnings()
    }

    private func serviceChanged(_ provider: Provider) {
        statusMenu.updateIconAndOpenRows()
        // A provider that is off is never polled (ADR-0008, ADR-0009).
        pollers[provider.id]?.schedule(at: provider.isEnabled() ? provider.service.nextPoll : nil)
    }

    private func reevaluateWarnings() {
        for provider in providers where provider.isEnabled() {
            provider.service.reevaluateWarnings()
        }
    }
}
