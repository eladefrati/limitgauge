import AppKit
import LimitGaugeCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var providers: [Provider] = []
    private var pollers: [Provider.ID: Poller] = [:]
    private var statusMenu: StatusMenu!
    private var settingsWindow: SettingsWindow!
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
                     thresholds: { Settings.thresholds }, isEnabled: { Settings.claudeEnabled }),
            Provider(id: .codex, name: "Codex", service: codex,
                     thresholds: { Settings.codexThresholds }, isEnabled: { Settings.codexEnabled }),
            Provider(id: .grok, name: "Grok", service: grok,
                     thresholds: { Settings.grokThresholds }, isEnabled: { Settings.grokEnabled }),
        ]

        settingsWindow = SettingsWindow(
            notifier: notifier,
            scopedLimitName: { claude.snapshot?.limit(.weeklyScoped)?.scopeName },
            onChange: { [weak self] in self?.reevaluateWarnings() }
        )
        statusMenu = StatusMenu(providers: providers) { [weak self] in self?.settingsWindow.show() }

        for provider in providers {
            let service = provider.service
            pollers[provider.id] = Poller { service.refresh(.poll) }
            service.onChange = { [weak self] in self?.serviceChanged(provider) }
            if provider.isEnabled() { service.refresh(.launch) }
        }
        Task {
            if await notifier.requestAuthorizationIfEnabled() { reevaluateWarnings() }
        }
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
