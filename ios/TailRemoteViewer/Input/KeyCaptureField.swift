import SwiftUI
import UIKit

/// An invisible UITextField that owns the iOS software keyboard. Everything typed is
/// forwarded to the host and the field is emptied again, so autocorrect never sees a
/// word. IME composition (Chinese, Japanese, Korean...) is left alone until the user
/// commits it, then the committed text is sent.
final class KeyCaptureTextField: UITextField {
    var onText: ((String) -> Void)?
    var onKeyTap: ((String) -> Void)?
    var onHardwareKey: ((String, Bool, WireModifiers) -> Void)?

    /// While true the field refuses to give up first responder, so tapping the remote
    /// screen (which focuses the web view) does not drop the keyboard.
    var holdsKeyboard = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        autocorrectionType = .no
        autocapitalizationType = .none
        spellCheckingType = .no
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        inlinePredictionType = .no
        keyboardAppearance = .dark
        returnKeyType = .default
        tintColor = .clear
        textColor = .clear
        backgroundColor = .clear
        addTarget(self, action: #selector(textChanged), for: .editingChanged)
        delegate = self
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var canResignFirstResponder: Bool { !holdsKeyboard }

    // Hide the caret and the edit menu; this field is never visible.
    override func caretRect(for position: UITextPosition) -> CGRect { .zero }
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        action == #selector(paste(_:))
    }

    override func paste(_ sender: Any?) {
        if let string = UIPasteboard.general.string, !string.isEmpty { onText?(string) }
    }

    @objc private func textChanged() {
        guard markedTextRange == nil else { return }
        flush()
    }

    private func flush() {
        let value = text ?? ""
        if !value.isEmpty {
            text = ""
            onText?(value)
        }
    }

    override func deleteBackward() {
        if markedTextRange != nil || !(text ?? "").isEmpty {
            super.deleteBackward()
            return
        }
        onKeyTap?("Backspace")
    }

    // MARK: Hardware keyboard

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = handle(presses, down: true)
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = handle(presses, down: false)
        if !unhandled.isEmpty { super.pressesEnded(unhandled, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = handle(presses, down: false)
        if !unhandled.isEmpty { super.pressesCancelled(unhandled, with: event) }
    }

    /// Sends mapped keys as raw key down/up (so shortcuts, arrows, function keys and
    /// held modifiers work), returns the presses it did not handle.
    private func handle(_ presses: Set<UIPress>, down: Bool) -> Set<UIPress> {
        guard markedTextRange == nil, let onHardwareKey else { return presses }
        var unhandled = Set<UIPress>()
        for press in presses {
            guard let key = press.key,
                  let code = KeyCodes.code(forHIDUsage: key.keyCode.rawValue) else {
                unhandled.insert(press)
                continue
            }
            onHardwareKey(code, down, Self.wireModifiers(key.modifierFlags))
        }
        return unhandled
    }

    static func wireModifiers(_ flags: UIKeyModifierFlags) -> WireModifiers {
        var mask: WireModifiers = []
        if flags.contains(.shift) { mask.insert(.shift) }
        if flags.contains(.control) { mask.insert(.control) }
        if flags.contains(.alternate) { mask.insert(.option) }
        if flags.contains(.command) { mask.insert(.command) }
        if flags.contains(.alphaShift) { mask.insert(.capsLock) }
        return mask
    }
}

extension KeyCaptureTextField: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        flush()
        onKeyTap?("Enter")
        return false
    }
}

/// SwiftUI wrapper. `isActive` raises or dismisses the keyboard.
struct KeyCaptureView: UIViewRepresentable {
    @Binding var isActive: Bool
    let input: RemoteInput

    func makeUIView(context: Context) -> KeyCaptureTextField {
        let field = KeyCaptureTextField(frame: .zero)
        field.onText = { [weak input] text in input?.type(text) }
        field.onKeyTap = { [weak input] code in input?.tap(code) }
        field.onHardwareKey = { [weak input] code, down, mods in
            input?.hardwareKey(code: code, down: down, modifiers: mods)
        }
        field.setContentHuggingPriority(.required, for: .horizontal)
        field.setContentHuggingPriority(.required, for: .vertical)
        return field
    }

    static func dismantleUIView(_ field: KeyCaptureTextField, coordinator: ()) {
        field.holdsKeyboard = false
        field.resignFirstResponder()
    }

    func updateUIView(_ field: KeyCaptureTextField, context: Context) {
        if isActive {
            field.holdsKeyboard = true
            if !field.isFirstResponder {
                // Defer: becomeFirstResponder needs the view to be in a window.
                DispatchQueue.main.async { field.becomeFirstResponder() }
            }
        } else {
            field.holdsKeyboard = false
            if field.isFirstResponder { field.resignFirstResponder() }
        }
    }
}
