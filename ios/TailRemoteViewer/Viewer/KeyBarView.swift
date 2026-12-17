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
        let label: String
        var id: String { code }
    }

    private static let keys: [BarKey] = [
        BarKey(code: "Escape", label: "esc"), BarKey(code: "Tab", label: "tab"),
        BarKey(code: "ArrowLeft", label: "←"), BarKey(code: "ArrowUp", label: "↑"),
        BarKey(code: "ArrowDown", label: "↓"), BarKey(code: "ArrowRight", label: "→"),
        BarKey(code: "Backspace", label: "⌫"), BarKey(code: "Delete", label: "del"),
        BarKey(code: "Enter", label: "⏎"), BarKey(code: "Home", label: "home"),
        BarKey(code: "End", label: "end"), BarKey(code: "PageUp", label: "pg↑"),
        BarKey(code: "PageDown", label: "pg↓"),
    ] + (1...12).map { BarKey(code: "F\($0)", label: "F\($0)") }

    var body: some View {
        VStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Self.keys) { key in
                        KeyButton(label: key.label) { input.tap(key.code) }
                    }
                }
                .padding(.horizontal, 8)
            }
            HStack(spacing: 6) {
                ForEach(ModifierKey.allCases) { key in
                    ModifierButton(label: key.label(platform: platform), state: input.latch(key)) {
                        input.toggle(key)
                    }
                }
                let prefix = shortcutModifier.label(platform: platform)
                let joiner = shortcutModifier == .command ? "" : "+"
                KeyButton(label: prefix + joiner + "C") { input.combo(shortcutModifier, "KeyC") }
                KeyButton(label: prefix + joiner + "V") { input.combo(shortcutModifier, "KeyV") }
                Spacer(minLength: 0)
                Button(action: onHideKeyboard) {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .frame(width: 40, height: 34)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .accessibilityLabel("Hide keyboard")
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
    }
}

private struct ModifierButton: View {
    let label: String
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
        .accessibilityValue(state == .off ? "off" : (state == .once ? "next key" : "locked"))
    }

    private var background: Color {
        switch state {
        case .off: return Color.white.opacity(0.14)
        case .once: return Color.accentColor.opacity(0.85)
        case .locked: return Color.accentColor
        }
    }
}
