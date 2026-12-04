import Foundation
import LimitGaugeCore

/// User settings in UserDefaults. Keys are chosen so that the default is the zero value.
enum Settings {
    enum Icon: String, CaseIterable {
        case hourglassCircle = "hourglass.circle"
        case hourglass = "hourglass"
        case dropCircle = "drop.circle"
        case gaugeWithNeedle = "gauge.with.needle"
        case chartBarFill = "chart.bar.fill"
        case timer = "timer"

        var title: String {
            switch self {
            case .hourglassCircle: return "Hourglass in circle"
            case .hourglass: return "Hourglass"
            case .dropCircle: return "Drop in circle"
            case .gaugeWithNeedle: return "Gauge"
            case .chartBarFill: return "Bars"
            case .timer: return "Timer"
            }
        }
    }

    private static let iconKey = "icon"
    private static let hideWarningDotKey = "hideWarningDot"
    private static let notificationsDisabledKey = "notificationsDisabled"
    private static let thresholdsKey = "thresholds"
    private static let claudeDisabledKey = "claudeDisabled"
    private static let codexEnabledKey = "codexEnabled"
    private static let grokEnabledKey = "grokEnabled"
    private static let codexThresholdKey = "codexThreshold"
    private static let grokThresholdKey = "grokThreshold"
    private static let defaultProviderThreshold = 80

    static var claudeEnabled: Bool {
        get { !UserDefaults.standard.bool(forKey: claudeDisabledKey) }
        set { UserDefaults.standard.set(!newValue, forKey: claudeDisabledKey) }
    }

    /// Off by default: until it is turned on, limitgauge never starts Codex (ADR-0008).
    static var codexEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: codexEnabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: codexEnabledKey) }
    }

    /// Off by default: until it is turned on, limitgauge never opens Cursor's database (ADR-0009).
    static var grokEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: grokEnabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: grokEnabledKey) }
    }

    /// One threshold for every Codex window.
    static var codexThresholds: WarningThresholds {
        providerThresholds(UserDefaults.standard.object(forKey: codexThresholdKey) as? Int)
    }

    static var grokThresholds: WarningThresholds {
        providerThresholds(UserDefaults.standard.object(forKey: grokThresholdKey) as? Int)
    }

    private static func providerThresholds(_ stored: Int?) -> WarningThresholds {
        let value = stored ?? defaultProviderThreshold
        return WarningThresholds(weeklyAll: value, weeklyScoped: value)
    }

    static var icon: Icon {
        get { UserDefaults.standard.string(forKey: iconKey).flatMap(Icon.init(rawValue:)) ?? .hourglassCircle }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: iconKey) }
    }

    static var showsWarningDot: Bool {
        get { !UserDefaults.standard.bool(forKey: hideWarningDotKey) }
        set { UserDefaults.standard.set(!newValue, forKey: hideWarningDotKey) }
    }

    static var notificationsEnabled: Bool {
        get { !UserDefaults.standard.bool(forKey: notificationsDisabledKey) }
        set { UserDefaults.standard.set(!newValue, forKey: notificationsDisabledKey) }
    }

    static var thresholds: WarningThresholds {
        get {
            guard let data = UserDefaults.standard.data(forKey: thresholdsKey),
                  let t = try? JSONDecoder().decode(WarningThresholds.self, from: data) else { return .default }
            return t
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: thresholdsKey) }
    }
}
