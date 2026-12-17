import Foundation

/// Sends keyboard input to the TailRemote host through the page's WebRTC `input`
/// data channel (via `window.__trNative` from bridge.js), and owns the state of the
/// latched modifier keys on the key bar.
@MainActor
final class RemoteInput: ObservableObject {
    enum Latch: Equatable {
        case off
        /// Applies to the next key or character, then turns off.
        case once
        /// Held down on the host until tapped again.
        case locked
    }

    @Published private(set) var latches: [ModifierKey: Latch] = [:]
    @Published private(set) var channelOpen = false

    /// Runs a JS function body in the page with named arguments. Set by ViewerModel to
    /// `WKWebView.callAsyncJavaScript`, which delivers calls in order.
    var transport: ((String, [String: Any]) -> Void)?

    /// Hardware keys currently held down (DOM code -> modifiers sent on keydown).
    private var hardwareDown: [String: UInt8] = [:]

    // MARK: Modifier latches

    func latch(_ key: ModifierKey) -> Latch { latches[key] ?? .off }

    /// Tap cycles off -> once -> locked -> off.
    func toggle(_ key: ModifierKey) {
        switch latch(key) {
        case .off:
            latches[key] = .once
        case .once:
            latches[key] = .locked
            sendKey(key.code, down: true, modifiers: lockedMask.rawValue)
        case .locked:
            latches[key] = .off
            sendKey(key.code, down: false, modifiers: lockedMask.rawValue)
        }
    }

    private var lockedMask: WireModifiers {
        var mask: WireModifiers = []
        for (key, state) in latches where state == .locked { mask.insert(key.bit) }
        return mask
    }

    private var activeMask: WireModifiers {
        var mask: WireModifiers = []
        for (key, state) in latches where state != .off { mask.insert(key.bit) }
        return mask
    }

    private var onceKeys: [ModifierKey] {
        ModifierKey.allCases.filter { latch($0) == .once }
    }

    var hasActiveModifiers: Bool { latches.values.contains { $0 != .off } }

    /// Releases every locked modifier on the host (e.g. when leaving the viewer).
    func releaseAll() {
        for key in ModifierKey.allCases where latch(key) == .locked {
            sendKey(key.code, down: false, modifiers: 0)
        }
        for (code, _) in hardwareDown {
            sendKey(code, down: false, modifiers: 0)
        }
        hardwareDown.removeAll()
        latches.removeAll()
    }

    // MARK: Taps and text from the software keyboard / key bar

    /// Press and release one key, with the latched modifiers held around it.
    func tap(_ code: String, extra: WireModifiers = []) {
        let once = onceKeys
        let mask = activeMask.union(extra).rawValue
        var pressedMods: [String] = []
        var running = lockedMask.rawValue
        for key in once {
            running |= key.bit.rawValue
            sendKey(key.code, down: true, modifiers: running)
            pressedMods.append(key.code)
        }
        if extra.contains(.shift) && !activeMask.contains(.shift) {
            running |= WireModifiers.shift.rawValue
            sendKey("ShiftLeft", down: true, modifiers: running)
            pressedMods.append("ShiftLeft")
        }
        sendKey(code, down: true, modifiers: mask)
        sendKey(code, down: false, modifiers: mask)
        for modCode in pressedMods.reversed() {
            sendKey(modCode, down: false, modifiers: lockedMask.rawValue)
        }
        for key in once { latches[key] = .off }
    }

    /// One-tap shortcut such as ⌘C, independent of the latches.
    func combo(_ modifier: ModifierKey, _ code: String) {
        let base = lockedMask.rawValue
        let held = base | modifier.bit.rawValue
        let alreadyHeld = latch(modifier) == .locked
        if !alreadyHeld { sendKey(modifier.code, down: true, modifiers: held) }
        sendKey(code, down: true, modifiers: held)
        sendKey(code, down: false, modifiers: held)
        if !alreadyHeld { sendKey(modifier.code, down: false, modifiers: base) }
    }

    /// Text typed on the iOS keyboard. Without modifiers it goes as Unicode text
    /// (works for any language/emoji). With a latched modifier, each character that
    /// has a US-layout key becomes a shortcut press (⌘ + c -> Cmd+C).
    func type(_ text: String) {
        guard !text.isEmpty else { return }
        if !hasActiveModifiers {
            if text == "\n" { tap("Enter"); return }
            if text == "\t" { tap("Tab"); return }
            sendText(text)
            return
        }
        for character in text {
            if let mapped = KeyCodes.code(for: character) {
                tap(mapped.code, extra: mapped.shift ? .shift : [])
            } else {
                sendText(String(character))
                for key in onceKeys { latches[key] = .off }
            }
        }
    }

    // MARK: Hardware keyboard

    func hardwareKey(code: String, down: Bool, modifiers: WireModifiers) {
        var mask = modifiers.union(lockedMask)
        if down {
            let repeatPress = hardwareDown[code] != nil
            mask = mask.union(activeMask)
            hardwareDown[code] = mask.rawValue
            sendKey(code, down: true, modifiers: mask.rawValue, repeat: repeatPress)
        } else {
            hardwareDown[code] = nil
            sendKey(code, down: false, modifiers: mask.rawValue)
            if !isModifierCode(code) {
                for key in onceKeys { latches[key] = .off }
            }
        }
    }

    private func isModifierCode(_ code: String) -> Bool {
        code.hasPrefix("Shift") || code.hasPrefix("Control") || code.hasPrefix("Alt") || code.hasPrefix("Meta") || code == "CapsLock"
    }

    // MARK: Bridge

    func channelChanged(open: Bool) {
        let wasOpen = channelOpen
        channelOpen = open
        if !open {
            hardwareDown.removeAll()
        } else if !wasOpen {
            // The host releases held keys when a session ends; press locked modifiers
            // again on the new channel so the on-screen state stays truthful.
            var running: UInt8 = 0
            for key in ModifierKey.allCases where latch(key) == .locked {
                running |= key.bit.rawValue
                sendKey(key.code, down: true, modifiers: running)
            }
        }
    }

    private func sendKey(_ code: String, down: Bool, modifiers: UInt8, repeat isRepeat: Bool = false) {
        call("window.__trNative && window.__trNative.key(code, down, mods, rep)",
             ["code": code, "down": down, "mods": Int(modifiers), "rep": isRepeat])
    }

    private func sendText(_ text: String) {
        call("window.__trNative && window.__trNative.text(text)", ["text": text])
    }

    private func call(_ body: String, _ arguments: [String: Any]) {
        transport?("return " + body, arguments)
    }
}
