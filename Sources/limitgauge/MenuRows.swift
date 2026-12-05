import AppKit
import LimitGaugeCore

@MainActor
enum MenuRows {
    static let width: CGFloat = 300
    private static let inset: CGFloat = 14

    /// Title, percent, bar and reset time. A limit whose window has reset since the fetch
    /// shows a dash, an empty bar and no red: its value is unknown (ADR-0005 point 4).
    static func limit(_ limit: RateLimit, state: LimitState, now: Date, color: NSColor) -> NSMenuItem {
        switch state {
        case .below, .past:
            gauge(title: limit.title, percent: limit.percent,
                  caption: ResetText.resets(at: limit.resetsAt, now: now), past: state == .past, color: color)
        case .reset:
            gauge(title: limit.title, percent: nil, caption: "Reset since the last update", past: false, color: color)
        }
    }

    /// `percent` nil: the value is unknown, so the label reads a dash and the bar is empty.
    private static func gauge(title: String, percent: Int?, caption: String?, past: Bool, color: NSColor) -> NSMenuItem {
        let titleLabel = label(title, font: .systemFont(ofSize: 13, weight: .medium))
        let percentLabel = label(percent.map { "\($0)%" } ?? "\u{2013}", font: .monospacedDigitSystemFont(ofSize: 13, weight: .medium))
        percentLabel.textColor = past ? .systemRed : .labelColor
        let header = NSStackView(views: [titleLabel, NSView(), percentLabel])
        header.orientation = .horizontal
        header.distribution = .fill
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        percentLabel.setContentHuggingPriority(.required, for: .horizontal)

        let bar = BarView(fraction: Double(percent ?? 0) / 100, color: past ? .systemRed : color)
        bar.heightAnchor.constraint(equalToConstant: 6).isActive = true

        var rows: [NSView] = [header, bar]
        if let caption {
            let captionLabel = label(caption, font: .systemFont(ofSize: 11))
            captionLabel.textColor = .secondaryLabelColor
            rows.append(captionLabel)
        }
        return item(stack(rows, spacing: 5))
    }

    static func keyValue(_ key: String, _ value: String, detail: String? = nil, quiet: Bool = false) -> NSMenuItem {
        let k = label(key, font: .systemFont(ofSize: 13))
        if quiet { k.textColor = .secondaryLabelColor }
        let v = label(value, font: .systemFont(ofSize: 13))
        v.textColor = .secondaryLabelColor
        v.alignment = .right
        v.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        let row = NSStackView(views: [k, NSView(), v])
        row.orientation = .horizontal
        k.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        var rows: [NSView] = [row]
        if let detail {
            let d = label(detail, font: .systemFont(ofSize: 11))
            d.textColor = .tertiaryLabelColor
            rows.append(d)
        }
        return item(stack(rows, spacing: 2))
    }

    enum Chevron {
        case none, collapsed, expanded
    }

    /// A provider's heading: its name and plan, with a chevron at the end of the row when it
    /// has more to show. Clicking a row with a chevron runs `toggle` and keeps the menu open.
    static func heading(_ name: String, plan: String?, chevron: Chevron, toggle: @escaping () -> Void) -> NSMenuItem {
        let k = label(name, font: .systemFont(ofSize: 13))
        k.textColor = .secondaryLabelColor
        let v = label(plan ?? "", font: .systemFont(ofSize: 13))
        v.textColor = .secondaryLabelColor
        v.alignment = .right
        v.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        let row = NSStackView(views: [k, NSView(), v])
        row.orientation = .horizontal
        k.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        if chevron != .none {
            let c = ChevronView(expanded: chevron == .expanded)
            c.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                c.widthAnchor.constraint(equalToConstant: 10),
                c.heightAnchor.constraint(equalToConstant: 10),
            ])
            row.addArrangedSubview(c)
            row.setCustomSpacing(5, after: v)
        }
        let content = stack([row], spacing: 2)
        guard chevron != .none else { return item(content) }
        let clickable = ToggleRowView(content: content, handler: toggle)
        let heading = item(clickable)
        heading.isEnabled = true
        return heading
    }

    static func breakdown(_ rows: [BreakdownRow]) -> NSMenuItem {
        let heading = label("This week\u{2019}s usage by product", font: .systemFont(ofSize: 11, weight: .medium))
        heading.textColor = .secondaryLabelColor
        var views: [NSView] = [heading]
        for row in rows where row.percent > 0 {
            let name = label(row.name, font: .systemFont(ofSize: 12))
            let pct = label("\(row.percent)%", font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular))
            pct.textColor = .secondaryLabelColor
            let line = NSStackView(views: [name, NSView(), pct])
            line.orientation = .horizontal
            name.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            views.append(line)
        }
        return item(stack(views, spacing: 3))
    }

    static func message(_ text: String) -> NSMenuItem {
        let l = label(text, font: .systemFont(ofSize: 12))
        l.textColor = .secondaryLabelColor
        l.lineBreakMode = .byWordWrapping
        l.maximumNumberOfLines = 3
        l.preferredMaxLayoutWidth = width - 2 * inset
        return item(stack([l], spacing: 0))
    }

    /// The view for a clickable row that runs `handler` and keeps the menu open. Standard
    /// menu items always dismiss the menu when they fire; a custom view does not.
    static func action(_ title: String, enabled: Bool, handler: @escaping () -> Void) -> NSView {
        let view = ActionRowView(title: title, enabled: enabled, handler: handler)
        view.frame = NSRect(x: 0, y: 0, width: width, height: 22)
        return view
    }

    private static func label(_ text: String, font: NSFont) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = font
        l.lineBreakMode = .byTruncatingTail
        return l
    }

    private static func stack(_ views: [NSView], spacing: CGFloat) -> NSView {
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = spacing
        s.edgeInsets = NSEdgeInsets(top: 5, left: inset, bottom: 5, right: inset)
        s.translatesAutoresizingMaskIntoConstraints = false
        for v in views {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.widthAnchor.constraint(equalTo: s.widthAnchor, constant: -2 * inset).isActive = true
        }
        let container = NSView()
        container.addSubview(s)
        NSLayoutConstraint.activate([
            s.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            s.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            s.topAnchor.constraint(equalTo: container.topAnchor),
            s.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        container.frame = NSRect(x: 0, y: 0, width: width, height: 0)
        container.layoutSubtreeIfNeeded()
        container.frame.size = NSSize(width: width, height: container.fittingSize.height)
        return container
    }

    private static func item(_ view: NSView) -> NSMenuItem {
        let item = NSMenuItem()
        item.view = view
        item.isEnabled = false
        return item
    }
}

final class ActionRowView: NSView {
    private let handler: () -> Void
    private let enabled: Bool
    private let title: NSTextField
    private var hovered = false { didSet { needsDisplay = true } }

    init(title: String, enabled: Bool, handler: @escaping () -> Void) {
        self.handler = handler
        self.enabled = enabled
        self.title = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        self.title.font = .menuFont(ofSize: 13)
        self.title.textColor = enabled ? .labelColor : .disabledControlTextColor
        self.title.translatesAutoresizingMaskIntoConstraints = false
        addSubview(self.title)
        NSLayoutConstraint.activate([
            self.title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            self.title.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovered = enabled }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func mouseUp(with event: NSEvent) {
        guard enabled, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        handler()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard hovered else { return }
        NSColor.labelColor.withAlphaComponent(0.1).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 0), xRadius: 5, yRadius: 5).fill()
    }
}

/// A clickable row around a built row view: highlights on hover like the Refresh row and runs
/// `handler` on click, keeping the menu open.
final class ToggleRowView: NSView {
    private let handler: () -> Void
    private var hovered = false { didSet { needsDisplay = true } }

    init(content: NSView, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: content.frame)
        addSubview(content)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        handler()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard hovered else { return }
        NSColor.labelColor.withAlphaComponent(0.1).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 0), xRadius: 5, yRadius: 5).fill()
    }
}

/// Points right while a section is collapsed and down while it is open.
final class ChevronView: NSView {
    private let expanded: Bool

    init(expanded: Bool) {
        self.expanded = expanded
        super.init(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath()
        if expanded {
            path.move(to: NSPoint(x: 1.5, y: 3.5))
            path.line(to: NSPoint(x: 5, y: 7))
            path.line(to: NSPoint(x: 8.5, y: 3.5))
        } else {
            path.move(to: NSPoint(x: 3.5, y: 1.5))
            path.line(to: NSPoint(x: 7, y: 5))
            path.line(to: NSPoint(x: 3.5, y: 8.5))
        }
        path.lineWidth = 1.6
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        NSColor.secondaryLabelColor.setStroke()
        path.stroke()
    }
}

final class BarView: NSView {
    private let fraction: Double
    private let color: NSColor

    init(fraction: Double, color: NSColor) {
        self.fraction = min(max(fraction, 0), 1)
        self.color = color
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        NSColor.quaternaryLabelColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        guard fraction > 0 else { return }
        var fill = bounds
        fill.size.width = max(bounds.height, bounds.width * fraction)
        color.setFill()
        NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius).fill()
    }
}
