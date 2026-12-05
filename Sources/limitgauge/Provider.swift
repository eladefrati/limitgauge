import AppKit
import LimitGaugeCore

/// A usage source with a section of its own in the menu.
@MainActor
struct Provider {
    enum ID: String {
        case claude, codex, grok
    }

    let id: ID
    let name: String
    let service: UsageService
    let thresholds: @MainActor () -> WarningThresholds
    let isEnabled: @MainActor () -> Bool
    let barColor: @MainActor (RateLimit) -> NSColor
}
