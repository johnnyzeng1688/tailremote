import Foundation

/// Modifier bits used on the TailRemote wire (see web/input.js `modifierBits`).
struct WireModifiers: OptionSet, Hashable {
    let rawValue: UInt8
    static let shift = WireModifiers(rawValue: 1)
    static let control = WireModifiers(rawValue: 2)
    static let option = WireModifiers(rawValue: 4)
    static let command = WireModifiers(rawValue: 8)
    static let capsLock = WireModifiers(rawValue: 16)
}

/// The four latchable modifiers on the key bar.
enum ModifierKey: String, CaseIterable, Identifiable {
    case control, option, command, shift

    var id: String { rawValue }

    /// DOM `KeyboardEvent.code` the host expects for this modifier.
    var code: String {
        switch self {
        case .control: return "ControlLeft"
        case .option: return "AltLeft"
        case .command: return "MetaLeft"
        case .shift: return "ShiftLeft"
        }
    }

    var bit: WireModifiers {
        switch self {
        case .control: return .control
        case .option: return .option
        case .command: return .command
        case .shift: return .shift
        }
    }

    /// Full key name for VoiceOver; these are proper names, the same in both languages.
    func spokenName(platform: String) -> String {
        let pc = platform == "windows" || platform == "linux"
        switch self {
        case .control: return "Control"
        case .option: return pc ? "Alt" : "Option"
        case .command: return platform == "windows" ? "Windows" : (platform == "linux" ? "Super" : "Command")
        case .shift: return "Shift"
        }
    }

    /// Label for the key bar, adapted to the host platform reported by /api/status.
    func label(platform: String) -> String {
        let pc = platform == "windows" || platform == "linux"
        switch self {
        case .control: return pc ? "Ctrl" : "⌃"
        case .option: return pc ? "Alt" : "⌥"
        case .command: return platform == "windows" ? "Win" : (platform == "linux" ? "Super" : "⌘")
        case .shift: return pc ? "Shift" : "⇧"
        }
    }
}

enum KeyCodes {
    /// Maps a single character to the US-layout DOM code plus whether Shift is needed.
    /// Used when a latched modifier turns typed text into a shortcut (e.g. ⌘ + "c").
    static func code(for character: Character) -> (code: String, shift: Bool)? {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else { return nil }
        let value = scalar.value
        switch value {
        case 0x61...0x7A: // a-z
            return ("Key" + String(character).uppercased(), false)
        case 0x41...0x5A: // A-Z
            return ("Key" + String(character), true)
        case 0x30...0x39: // 0-9
            return ("Digit" + String(character), false)
        default:
            break
        }
        if let plain = unshifted[character] { return (plain, false) }
        if let shifted = shifted[character] { return (shifted, true) }
        return nil
    }

    private static let unshifted: [Character: String] = [
        " ": "Space", "-": "Minus", "=": "Equal", "[": "BracketLeft", "]": "BracketRight",
        "\\": "Backslash", ";": "Semicolon", "'": "Quote", "`": "Backquote", ",": "Comma",
        ".": "Period", "/": "Slash", "\t": "Tab", "\n": "Enter",
    ]

    private static let shifted: [Character: String] = [
        "!": "Digit1", "@": "Digit2", "#": "Digit3", "$": "Digit4", "%": "Digit5",
        "^": "Digit6", "&": "Digit7", "*": "Digit8", "(": "Digit9", ")": "Digit0",
        "_": "Minus", "+": "Equal", "{": "BracketLeft", "}": "BracketRight", "|": "Backslash",
        ":": "Semicolon", "\"": "Quote", "~": "Backquote", "<": "Comma", ">": "Period", "?": "Slash",
    ]

    /// USB HID keyboard usage (UIKey.keyCode.rawValue) to DOM `KeyboardEvent.code`.
    /// Raw numbers are used so the table does not depend on UIKeyboardHIDUsage case names.
    static func code(forHIDUsage usage: Int) -> String? {
        switch usage {
        case 0x04...0x1D:
            let letter = Character(UnicodeScalar(UInt8(0x41 + usage - 0x04)))
            return "Key" + String(letter)
        case 0x1E...0x26:
            return "Digit" + String(usage - 0x1E + 1)
        case 0x27:
            return "Digit0"
        case 0x3A...0x45:
            return "F" + String(usage - 0x3A + 1)
        case 0x68...0x73:
            return "F" + String(usage - 0x68 + 13)
        case 0x59...0x61:
            return "Numpad" + String(usage - 0x59 + 1)
        default:
            return hidTable[usage]
        }
    }

    private static let hidTable: [Int: String] = [
        0x28: "Enter", 0x29: "Escape", 0x2A: "Backspace", 0x2B: "Tab", 0x2C: "Space",
        0x2D: "Minus", 0x2E: "Equal", 0x2F: "BracketLeft", 0x30: "BracketRight",
        0x31: "Backslash", 0x32: "IntlHash", 0x33: "Semicolon", 0x34: "Quote",
        0x35: "Backquote", 0x36: "Comma", 0x37: "Period", 0x38: "Slash", 0x39: "CapsLock",
        0x46: "PrintScreen", 0x47: "ScrollLock", 0x48: "Pause", 0x49: "Insert",
        0x4A: "Home", 0x4B: "PageUp", 0x4C: "Delete", 0x4D: "End", 0x4E: "PageDown",
        0x4F: "ArrowRight", 0x50: "ArrowLeft", 0x51: "ArrowDown", 0x52: "ArrowUp",
        0x53: "NumLock", 0x54: "NumpadDivide", 0x55: "NumpadMultiply", 0x56: "NumpadSubtract",
        0x57: "NumpadAdd", 0x58: "NumpadEnter", 0x62: "Numpad0", 0x63: "NumpadDecimal",
        0x64: "IntlBackslash", 0x65: "ContextMenu", 0x67: "NumpadEqual", 0x85: "NumpadComma",
        0x87: "IntlRo", 0x89: "IntlYen", 0x90: "Lang1", 0x91: "Lang2",
        0x7F: "AudioVolumeMute", 0x80: "AudioVolumeUp", 0x81: "AudioVolumeDown",
        0xE0: "ControlLeft", 0xE1: "ShiftLeft", 0xE2: "AltLeft", 0xE3: "MetaLeft",
        0xE4: "ControlRight", 0xE5: "ShiftRight", 0xE6: "AltRight", 0xE7: "MetaRight",
    ]
}
