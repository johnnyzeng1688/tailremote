import SwiftUI

/// Special keys and modifier toggles shown above the iOS keyboard.
struct KeyBarView: View {
    @ObservedObject var input: RemoteInput
    let platform: String
    let onHideKeyboard: () -> Void

    private var shortcutModifier: ModifierKey {
        platform == "windows" || platform == "linux" ? .control : .command
    }

    private struct BarKey: Identifiable {
        let code: String
        /// Symbol or key name as printed on the key, or a `key.*` string to translate.
        let label: String
        let spoken: String
        var id: String { code }
    }

    private static let keys: [BarKey] = [
        BarKey(code: "Escape", label: "esc", spoken: "key.escape.a11y"),
        BarKey(code: "Tab", label: "tab", spoken: "key.tab.a11y"),
        BarKey(code: "ArrowLeft", label: "←", spoken: "key.left.a11y"),
        BarKey(code: "ArrowUp", label: "↑", spoken: "key.up.a11y"),
        BarKey(code: "ArrowDown", label: "↓", spoken: "key.down.a11y"),
        BarKey(code: "ArrowRight", label: "→", spoken: "key.right.a11y"),
        BarKey(code: "Backspace", label: "⌫", spoken: "key.backspace.a11y"),
        BarKey(code: "Delete", label: "key.delete", spoken: "key.delete.a11y"),
        BarKey(code: "Enter", label: "⏎", spoken: "key.enter.a11y"),
        BarKey(code: "Home", label: "key.home", spoken: "key.home.a11y"),
        BarKey(code: "End", label: "key.end", spoken: "key.end.a11y"),
        BarKey(code: "PageUp", label: "key.pageUp", spoken: "key.pageUp.a11y"),
        BarKey(code: "PageDown", label: "key.pageDown", spoken: "key.pageDown.a11y"),
    ] + (1...12).map { BarKey(code: "F\($0)", label: "F\($0)", spoken: "F\($0)") }

    var body: some View {
        VStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Self.keys) { key in
                        KeyButton(label: L(key.label), spoken: L(key.spoken)) { input.tap(key.code) }
                    }
                }
                .padding(.horizontal, 8)
            }
            HStack(spacing: 6) {
                ForEach(ModifierKey.allCases) { key in
                    ModifierButton(label: key.label(platform: platform), spoken: key.spokenName(platform: platform),
                                   state: input.latch(key)) {
                        input.toggle(key)
                    }
                }
                let prefix = shortcutModifier.label(platform: platform)
                let joiner = shortcutModifier == .command ? "" : "+"
                KeyButton(label: prefix + joiner + "C", spoken: L("key.copy.a11y")) { input.combo(shortcutModifier, "KeyC") }
                KeyButton(label: prefix + joiner + "V", spoken: L("key.paste.a11y")) { input.combo(shortcutModifier, "KeyV") }
                Spacer(minLength: 0)
                Button(action: onHideKeyboard) {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .frame(width: 40, height: 34)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .accessibilityLabel(L("viewer.hideKeyboard"))
            }
            .padding(.horizontal, 8)
        }
        .padding(.vertical, 6)
        .background(.ultraThinMaterial)
        .environment(\.colorScheme, .dark)
    }
}

private struct KeyButton: View {
    let label: String
    let spoken: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .lineLimit(1)
                .frame(minWidth: 38, minHeight: 34)
                .padding(.horizontal, 4)
                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .accessibilityLabel(spoken)
    }
}

private struct ModifierButton: View {
    let label: String
    let spoken: String
    let state: RemoteInput.Latch
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .frame(minWidth: 40, minHeight: 34)
                .padding(.horizontal, 2)
                .background(background, in: RoundedRectangle(cornerRadius: 7))
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(Color.white.opacity(state == .locked ? 0.9 : 0), lineWidth: 2)
                )
        }
        .buttonStyle(.plain)
        .foregroundStyle(state == .off ? Color.white : Color.black)
        .accessibilityLabel(spoken)
        .accessibilityValue(L(state == .off ? "modifier.off" : (state == .once ? "modifier.once" : "modifier.locked")))
    }

    private var background: Color {
        switch state {
        case .off: return Color.white.opacity(0.14)
        case .once: return Color.accentColor.opacity(0.85)
        case .locked: return Color.accentColor
        }
    }
}
