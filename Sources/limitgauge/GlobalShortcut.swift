import AppKit
import Carbon

struct KeyboardShortcut: Codable, Equatable {
    let keyCode: UInt32
    let modifiers: UInt32
    let keyLabel: String

    var isValid: Bool {
        let required = UInt32(cmdKey | controlKey | optionKey)
        let allowed = required | UInt32(shiftKey)
        return keyCode <= 127 && modifiers & required != 0 && modifiers & ~allowed == 0 && !keyLabel.isEmpty
    }

    var title: String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + keyLabel
    }

    /// Modifier flags for an `NSMenuItem` key equivalent carrying this chord.
    var menuModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        return flags
    }

    /// The `NSMenuItem.keyEquivalent` string for this chord, so the open menu itself can
    /// react to it. Shift lives in `menuModifiers`, hence the lowercase letter.
    var menuKeyEquivalent: String {
        if let scalar = Self.functionKeys[UInt16(keyCode)] { return String(Character(scalar)) }
        return keyLabel.lowercased()
    }

    private static let specialLabels: [UInt16: String] = [36: "Return", 48: "Tab", 49: "Space", 51: "Delete", 53: "Esc",
        115: "Home", 119: "End", 116: "Page Up", 121: "Page Down", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7",
        100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13",
        107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20"]

    /// Key equivalents for the keys in `specialLabels` (AppKit's NS*FunctionKey code points).
    private static let functionKeys: [UInt16: Unicode.Scalar] = [36: "\r", 48: "\t", 49: " ", 51: "\u{8}", 53: "\u{1B}",
        115: "\u{F729}", 119: "\u{F72B}", 116: "\u{F72C}", 121: "\u{F72D}", 117: "\u{F728}",
        123: "\u{F702}", 124: "\u{F703}", 125: "\u{F701}", 126: "\u{F700}",
        122: "\u{F704}", 120: "\u{F705}", 99: "\u{F706}", 118: "\u{F707}", 96: "\u{F708}", 97: "\u{F709}", 98: "\u{F70A}",
        100: "\u{F70B}", 101: "\u{F70C}", 109: "\u{F70D}", 103: "\u{F70E}", 111: "\u{F70F}", 105: "\u{F710}",
        107: "\u{F711}", 113: "\u{F712}", 106: "\u{F713}", 64: "\u{F714}", 79: "\u{F715}", 80: "\u{F716}", 90: "\u{F717}"]

    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        // Plain typing keys should never become global shortcuts.
        guard !flags.intersection([.command, .control, .option]).isEmpty else { return nil }
        guard let label = Self.specialLabels[event.keyCode] ?? event.charactersIgnoringModifiers?.uppercased(),
              !label.isEmpty else { return nil }
        keyCode = UInt32(event.keyCode)
        keyLabel = label
        var bits: UInt32 = 0
        if flags.contains(.command) { bits |= UInt32(cmdKey) }
        if flags.contains(.control) { bits |= UInt32(controlKey) }
        if flags.contains(.option) { bits |= UInt32(optionKey) }
        if flags.contains(.shift) { bits |= UInt32(shiftKey) }
        modifiers = bits
    }
}

/// Registers only the chosen chord, without a global keyboard monitor or Accessibility access.
/// AppDelegate owns this for the app lifetime and stops it before termination.
///
/// While the status menu is open the chord is released (see `setMenuTracking`) and the menu
/// closes itself through an ordinary key equivalent instead. Peeking the chord out of NSMenu's
/// tracking loop and cancelling tracking from outside it left the menu unable to match any
/// key equivalent (Settings… ⌘,) for the rest of the process.
@MainActor
final class GlobalShortcut {
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private(set) var active: KeyboardShortcut?
    private var registrationID: UInt32 = 0
    private var keyIsDown = false
    private var isMenuTracking = false
    private let onPress: @MainActor () -> Void
    private(set) var problem: String?
    private static let signature: OSType = 0x4C474155 // LGAU

    init(onPress: @escaping @MainActor () -> Void) {
        self.onPress = onPress
        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let status = InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            guard Thread.isMainThread, let event, let context else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier) == noErr,
                  identifier.signature == 0x4C474155 else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<GlobalShortcut>.fromOpaque(context).takeUnretainedValue()
            let id = identifier.id
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            // A Task can remain queued until NSMenu's nested tracking loop exits, then reopen
            // a menu just dismissed with Escape. Carbon delivers this callback on the main thread.
            return MainActor.assumeIsolated { owner.handleHotKey(id: id, pressed: pressed) }
        }, types.count, &types, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if status != noErr { problem = "Could not enable keyboard shortcuts (\(status))." }
    }

    private func handleHotKey(id: UInt32, pressed: Bool) -> OSStatus {
        guard hotKey != nil, !isMenuTracking, id == registrationID else { return OSStatus(eventNotHandledErr) }
        if pressed {
            keyIsDown = true
        } else if keyIsDown {
            keyIsDown = false
            onPress()
        }
        return noErr
    }

    @discardableResult
    func apply(_ shortcut: KeyboardShortcut?) -> String? {
        guard handler != nil else { return problem ?? "Keyboard shortcuts are unavailable." }
        if let shortcut, let active, shortcut.keyCode == active.keyCode && shortcut.modifiers == active.modifiers,
           hotKey != nil || isMenuTracking {
            problem = nil
            return nil
        }
        guard let shortcut else {
            suspend()
            problem = nil
            return nil
        }
        guard shortcut.isValid else {
            problem = "Choose a key with Command, Control, or Option."
            return problem
        }
        // Acquire the replacement first: a conflict must leave the current shortcut working.
        var replacement: EventHotKeyRef?
        let nextID = registrationID &+ 1
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers,
                                        EventHotKeyID(signature: Self.signature, id: nextID),
                                        GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &replacement)
        guard status == noErr else {
            problem = registrationProblem(status)
            return problem
        }
        suspend()
        hotKey = replacement
        registrationID = nextID
        active = shortcut
        if isMenuTracking { unregisterHotKey() }
        problem = nil
        return nil
    }

    /// Carbon reserves the chord even while NSMenu suppresses hotkey delivery. Release it while
    /// our status menu is open so the chord reaches the menu as a plain key event.
    func setMenuTracking(_ tracking: Bool) {
        guard tracking != isMenuTracking else { return }
        isMenuTracking = tracking
        keyIsDown = false
        if tracking {
            unregisterHotKey()
        } else if let active {
            _ = apply(active)
        }
    }

    private func unregisterHotKey() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
    }

    private func registrationProblem(_ status: OSStatus) -> String {
        status == eventHotKeyExistsErr
            ? "That shortcut is already in use. Try another combination."
            : "macOS could not register that shortcut (\(status)). Try another combination."
    }

    /// Temporarily release the chord so the recorder can capture that same chord too.
    func suspend() {
        unregisterHotKey()
        active = nil
        keyIsDown = false
    }

    func stop() {
        suspend()
        isMenuTracking = false
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}
