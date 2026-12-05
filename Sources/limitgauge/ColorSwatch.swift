import AppKit

/// One bar's colour: a colour block over its hex code. Clicking the block opens a popover of
/// preset colours; the code can be typed, here or in the popover. Until a colour is chosen the
/// bar follows the system accent, and the code shows the accent's.
@MainActor
final class ColorSwatch: NSView, NSTextFieldDelegate {
    /// Nil means the accent colour.
    var color: NSColor? {
        didSet { refresh() }
    }
    /// The bar's name, as its row shows it.
    var name: String {
        didSet { refresh() }
    }
    private let onChange: (NSColor?) -> Void
    private let block = ColorBlock()
    private let code = NSTextField()
    private var popover: NSPopover?
    private var picker: ColorPicker?

    private static let width: CGFloat = 72
    private static let blockHeight: CGFloat = 14
    private static let codeHeight: CGFloat = 18

    init(name: String, color: NSColor?, onChange: @escaping (NSColor?) -> Void) {
        self.name = name
        self.color = color
        self.onChange = onChange
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.blockHeight + Self.codeHeight))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        heightAnchor.constraint(equalToConstant: Self.blockHeight + Self.codeHeight).isActive = true
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.borderWidth = 1
        layer?.masksToBounds = true

        block.frame = NSRect(x: 0, y: Self.codeHeight, width: Self.width, height: Self.blockHeight)
        block.onClick = { [weak self] in self?.togglePopover() }
        addSubview(block)

        code.frame = NSRect(x: 0, y: 1, width: Self.width, height: Self.codeHeight - 2)
        code.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        code.alignment = .center
        code.isBordered = false
        code.drawsBackground = false
        code.focusRingType = .none
        code.delegate = self
        addSubview(code)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    private var shown: NSColor { color ?? .controlAccentColor }

    private func refresh() {
        block.color = shown
        effectiveAppearance.performAsCurrentDrawingAppearance {
            code.stringValue = shown.hex ?? ""
            layer?.borderColor = NSColor.separatorColor.cgColor
            layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        }
        code.setAccessibilityLabel("\(name) bar color code")
        setAccessibilityElement(true)
        setAccessibilityRole(.colorWell)
        setAccessibilityLabel("\(name) bar color")
        setAccessibilityValue(code.stringValue)
        picker?.update(name: name, color: color)
    }

    /// A typed code takes effect when editing ends; one that is not a colour is put back.
    func controlTextDidEndEditing(_ obj: Notification) {
        apply(typed: code.stringValue)
    }

    fileprivate func apply(typed: String) {
        var text = typed.trimmingCharacters(in: .whitespaces).uppercased()
        if !text.hasPrefix("#") { text = "#" + text }
        guard let typed = NSColor(hex: text), typed.hex != shown.hex else { refresh(); return }
        pick(typed)
    }

    fileprivate func pick(_ new: NSColor?) {
        color = new
        onChange(new)
    }

    private func togglePopover() {
        if let popover, popover.isShown { popover.close(); return }
        window?.makeFirstResponder(nil)
        let picker = ColorPicker(swatch: self)
        picker.update(name: name, color: color)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = picker
        popover.show(relativeTo: bounds, of: self, preferredEdge: .minY)
        // The popover's appearance is known only once it is shown, and the presets resolve in it.
        picker.update(name: name, color: color)
        self.picker = picker
        self.popover = popover
    }

    func closePopover() {
        popover?.close()
    }

    fileprivate func openPanel() {
        popover?.close()
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.setTarget(self)
        panel.setAction(#selector(panelChanged(_:)))
        panel.color = shown
        panel.orderFront(nil)
    }

    @objc private func panelChanged(_ sender: NSColorPanel) {
        pick(sender.color)
    }
}

/// The clickable colour part of a swatch.
private final class ColorBlock: NSView {
    var color: NSColor = .controlAccentColor { didSet { needsDisplay = true } }
    var onClick: (() -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        bounds.fill()
    }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?()
    }
}

/// The popover a swatch opens: the bar's name and code, the preset colours, and a way to the
/// system Colors panel. The first preset is the accent: picking it makes the bar follow it again.
@MainActor
private final class ColorPicker: NSViewController, NSTextFieldDelegate {
    private weak var swatch: ColorSwatch?
    private let titleLabel = NSTextField(labelWithString: "")
    private let code = NSTextField()
    private var chips: [Chip] = []

    /// Nil is the accent. The system colours are picked at the value the current appearance draws.
    private static let presets: [(String, NSColor?)] = [
        ("Accent color", nil), ("Red", .systemRed), ("Orange", .systemOrange), ("Yellow", .systemYellow),
        ("Green", .systemGreen), ("Cyan", .systemCyan), ("Teal", .systemTeal),
        ("Indigo", .systemIndigo), ("Purple", .systemPurple), ("Pink", .systemPink), ("Brown", .systemBrown),
        ("Gray", .systemGray), ("White", .white), ("Black", .black),
    ]

    private static let width: CGFloat = 232
    private static let inset: CGFloat = 12
    private static let gap: CGFloat = 12
    private static let chip: CGFloat = 22
    private static let rowGap: CGFloat = 8
    private static let columns = 7

    init(swatch: ColorSwatch) {
        self.swatch = swatch
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let view = FlippedView()
        let inner = Self.width - 2 * Self.inset
        var y = Self.inset

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.frame = NSRect(x: Self.inset, y: y + 3, width: inner - 84 - 8, height: 16)
        view.addSubview(titleLabel)

        code.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        code.alignment = .center
        code.bezelStyle = .roundedBezel
        code.delegate = self
        code.frame = NSRect(x: Self.width - Self.inset - 84, y: y, width: 84, height: 22)
        view.addSubview(code)
        y += 22 + Self.gap

        // Each chip's frame leaves room around its circle for the ring of the chosen colour.
        let step = (inner - Self.chip) / CGFloat(Self.columns - 1)
        for (index, preset) in Self.presets.enumerated() {
            let column = CGFloat(index % Self.columns), row = CGFloat(index / Self.columns)
            let chip = Chip(name: preset.0, color: preset.1 ?? .controlAccentColor) { [weak self] resolved in
                self?.swatch?.pick(preset.1 == nil ? nil : resolved)
            }
            chip.frame = NSRect(x: Self.inset + column * step - Chip.margin,
                                y: y + row * (Self.chip + Self.rowGap) - Chip.margin,
                                width: Self.chip + 2 * Chip.margin, height: Self.chip + 2 * Chip.margin)
            chip.isAccent = preset.1 == nil
            chips.append(chip)
            view.addSubview(chip)
        }
        let rows = CGFloat((Self.presets.count + Self.columns - 1) / Self.columns)
        y += rows * Self.chip + (rows - 1) * Self.rowGap + Self.gap

        let other = NSButton(title: "Other Colors\u{2026}", target: self, action: #selector(otherColors))
        other.sizeToFit()
        other.frame.origin = NSPoint(x: Self.inset - 6, y: y)
        view.addSubview(other)
        y += other.frame.height + Self.inset

        view.frame = NSRect(x: 0, y: 0, width: Self.width, height: y)
        self.view = view
    }

    func update(name: String, color: NSColor?) {
        _ = view
        titleLabel.stringValue = name
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            code.stringValue = (color ?? .controlAccentColor).hex ?? ""
            let hex = color?.hex
            for chip in chips {
                chip.isChosen = chip.isAccent ? color == nil : hex != nil && chip.color.hex == hex
            }
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        swatch?.apply(typed: code.stringValue)
    }

    @objc private func otherColors() {
        swatch?.openPanel()
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// One preset: a circle, ringed while it is the bar's colour.
private final class Chip: NSView {
    static let margin: CGFloat = 4
    let color: NSColor
    var isAccent = false
    var isChosen = false {
        didSet { needsDisplay = true; setAccessibilitySelected(isChosen) }
    }
    private let onPick: (NSColor) -> Void

    init(name: String, color: NSColor, onPick: @escaping (NSColor) -> Void) {
        self.color = color
        self.onPick = onPick
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(name)
        toolTip = name
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draw(_ dirtyRect: NSRect) {
        let circle = bounds.insetBy(dx: Self.margin, dy: Self.margin)
        color.setFill()
        NSBezierPath(ovalIn: circle).fill()
        NSColor.separatorColor.setStroke()
        let edge = NSBezierPath(ovalIn: circle.insetBy(dx: 0.25, dy: 0.25))
        edge.lineWidth = 0.5
        edge.stroke()
        if isChosen {
            NSColor.labelColor.setStroke()
            let ring = NSBezierPath(ovalIn: circle.insetBy(dx: -2.75, dy: -2.75))
            ring.lineWidth = 1.5
            ring.stroke()
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        pick()
    }

    override func accessibilityPerformPress() -> Bool {
        pick()
        return true
    }

    /// A system colour is stored at the value the current appearance draws.
    private func pick() {
        var resolved = color
        effectiveAppearance.performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.sRGB) ?? color
        }
        onPick(resolved)
    }
}
