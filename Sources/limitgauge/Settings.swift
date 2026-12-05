import AppKit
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

    /// Each bar that has a colour of its own.
    enum Bar: String {
        case week, scopedWeek, codex, grok
    }

    /// A bar's chosen colour, or nil for the accent colour, the default.
    static func barColor(_ bar: Bar) -> NSColor? {
        UserDefaults.standard.string(forKey: bar.rawValue + "Color").flatMap(NSColor.init(hex:))
    }

    static func setBarColor(_ color: NSColor?, for bar: Bar) {
        if let hex = color?.hex {
            UserDefaults.standard.set(hex, forKey: bar.rawValue + "Color")
        } else {
            UserDefaults.standard.removeObject(forKey: bar.rawValue + "Color")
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
    private static let menuShortcutKey = "menuShortcut"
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
    static var codexThreshold: Int {
        get { UserDefaults.standard.object(forKey: codexThresholdKey) as? Int ?? defaultProviderThreshold }
        set { UserDefaults.standard.set(newValue, forKey: codexThresholdKey) }
    }

    static var grokThreshold: Int {
        get { UserDefaults.standard.object(forKey: grokThresholdKey) as? Int ?? defaultProviderThreshold }
        set { UserDefaults.standard.set(newValue, forKey: grokThresholdKey) }
    }

    static var codexThresholds: WarningThresholds {
        WarningThresholds(weeklyAll: codexThreshold, weeklyScoped: codexThreshold)
    }

    static var grokThresholds: WarningThresholds {
        WarningThresholds(weeklyAll: grokThreshold, weeklyScoped: grokThreshold)
    }

    /// The chord that opens and closes the menu from any app; none by default.
    static var menuShortcut: KeyboardShortcut? {
        get {
            UserDefaults.standard.data(forKey: menuShortcutKey).flatMap {
                try? JSONDecoder().decode(KeyboardShortcut.self, from: $0)
            }
        }
        set {
            if let newValue {
                UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: menuShortcutKey)
            } else {
                UserDefaults.standard.removeObject(forKey: menuShortcutKey)
            }
        }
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

extension NSColor {
    /// "#RRGGBB" in sRGB, or nil for a colour that has no sRGB form.
    var hex: String? {
        guard let c = usingColorSpace(.sRGB) else { return nil }
        let v = [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
        return String(format: "#%02X%02X%02X", v[0], v[1], v[2])
    }

    convenience init?(hex: String) {
        guard hex.count == 7, hex.first == "#", let v = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}
