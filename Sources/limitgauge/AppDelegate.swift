import AppKit
import LimitGaugeCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var service: UsageService!
    private var codexService: UsageService!
    private var grokService: UsageService!
    private var statusMenu: StatusMenu!
    private var poller: Poller!
    private var codexPoller: Poller!
    private var grokPoller: Poller!
    private var settingsWindow: SettingsWindow!
    private var shortcut: GlobalShortcut!
    private let notifier = Notifier()

    func applicationDidFinishLaunching(_ notification: Notification) {
        service = UsageService(
            readToken: { () async throws(CredentialError) -> AccessToken in
                try await ClaudeCodeCredentials().read()
            },
            fetcher: UsageAPI(),
            store: SnapshotStore(),
            delivery: notifier,
            thresholds: { Settings.thresholds }
        )
        codexService = UsageService(
            readCodex: { () async throws(CodexUsageError) -> CodexUsageReading in
                try await CodexUsageReader().read()
            },
            store: SnapshotStore(namespace: "codex"),
            delivery: notifier,
            thresholds: { Settings.codexThresholds }
        )
        grokService = UsageService(
            readGrok: { () async throws(GrokUsageError) -> ProviderReading in
                try await GrokUsageReader().read()
            },
            store: SnapshotStore(namespace: "grok"),
            delivery: notifier,
            thresholds: { Settings.grokThresholds }
        )
        codexPoller = Poller { [weak self] in self?.codexService.refresh(.poll) }
        grokPoller = Poller { [weak self] in self?.grokService.refresh(.poll) }
        poller = Poller { [weak self] in self?.service.refresh(.poll) }
        shortcut = GlobalShortcut { [weak self] in self?.statusMenu?.toggleMenu() }
        shortcut.apply(Settings.keyboardShortcut)
        settingsWindow = SettingsWindow(
            notifier: notifier,
            shortcut: shortcut,
            scopedLimitName: { [weak self] in self?.service.snapshot?.limit(.weeklyScoped)?.scopeName },
            onChange: { [weak self] in
                self?.service.reevaluateWarnings()
                self?.codexService.reevaluateWarnings()
                self?.grokService.reevaluateWarnings()
            }
        )
        statusMenu = StatusMenu(service: service, codexService: codexService, grokService: grokService) { [weak self] in
            self?.settingsWindow.show()
        }
        statusMenu.onTrackingChange = { [weak self] tracking in self?.shortcut.setMenuTracking(tracking) }
        statusMenu.onViewModeChange = { [weak self] in self?.settingsWindow.reloadIfVisible() }
        service.onChange = { [weak self] in self?.serviceChanged() }
        codexService.onChange = { [weak self] in self?.serviceChanged() }
        grokService.onChange = { [weak self] in self?.serviceChanged() }

        service.refresh(.launch)
        codexService.refresh(.launch)
        grokService.refresh(.launch)
        Task {
            if await notifier.requestAuthorizationIfEnabled() {
                service.reevaluateWarnings()
                codexService.reevaluateWarnings()
                grokService.reevaluateWarnings()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        shortcut.stop()
    }

    private func serviceChanged() {
        statusMenu.updateIconAndOpenRows()
        poller.schedule(at: service.nextPoll)
        codexPoller.schedule(at: codexService.nextPoll)
        grokPoller.schedule(at: grokService.nextPoll)
    }
}
