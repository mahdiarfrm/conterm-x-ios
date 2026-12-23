import SwiftUI

/// The keys a phone's keyboard lacks, on one piece of glass above it.
struct KeyRow: View {
    let pane: PaneModel
    @State private var more = [false, true]
    @State private var sticky = GHOSTTY_MODS_NONE
    @State private var typing = false
    @Environment(\.horizontalSizeClass) private var width
    private var small: Bool { width == .compact }

    private struct Key: Identifiable {
        var label: String
        var symbol: String?
        var usage: UIKeyboardHIDUsage?
        var id: String { label }
    }
    private static let keys: [Key] = [
        .init(label: "ctrl"), .init(label: "esc", usage: .keyboardEscape), .init(label: "tab", usage: .keyboardTab),
        .init(label: "left", symbol: "arrow.left", usage: .keyboardLeftArrow), .init(label: "down", symbol: "arrow.down", usage: .keyboardDownArrow),
        .init(label: "up", symbol: "arrow.up", usage: .keyboardUpArrow), .init(label: "right", symbol: "arrow.right", usage: .keyboardRightArrow),
        .init(label: "alt"), .init(label: "return", symbol: "return", usage: .keyboardReturnOrEnter),
        .init(label: "/"), .init(label: "-"), .init(label: "|"), .init(label: "~"),
    ]

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(Self.keys) { k in
                            if k.label == "ctrl" { modifier("ctrl", GHOSTTY_MODS_CTRL) }
                            else if k.label == "alt" { modifier("alt", GHOSTTY_MODS_ALT) }
                            else { Button { if let u = k.usage { pane.press(u) } else { pane.type(k.label) } } label: { face(k.label, k.symbol) }
                                .accessibilityLabel(k.label)
                                .buttonRepeatBehavior(k.symbol?.hasPrefix("arrow") == true ? .enabled : .disabled) }
                        }
                    }
                    .padding(.leading, 6).padding(.trailing, 20)
                }
                .scrollIndicators(.hidden)
                // Keys fade out at an edge with more behind it.
                .onScrollGeometryChange(for: [Bool].self) { [$0.contentOffset.x > 2, $0.contentOffset.x + $0.containerSize.width < $0.contentSize.width - 2] } action: { more = $1 }
                .mask {
                    HStack(spacing: 0) {
                        LinearGradient(colors: [.black.opacity(more[0] ? 0 : 1), .black], startPoint: .leading, endPoint: .trailing).frame(width: 34)
                        Color.black
                        LinearGradient(colors: [.black, .black.opacity(more[1] ? 0 : 1)], startPoint: .leading, endPoint: .trailing).frame(width: 34)
                    }
                }
                .clipShape(.capsule)
                .glassEffect()
                HStack(spacing: 0) {
                    Button { pane.view.pasteFromPasteboard() } label: { face("paste", "doc.on.clipboard") }.accessibilityLabel("Paste")
                    Button {
                        typing ? pane.view.dismissKeyboard() : pane.view.focusKeyboard()
                    } label: { face("keyboard", typing ? "keyboard.chevron.compact.down" : "keyboard") }
                    .accessibilityLabel(typing ? "Hide keyboard" : "Show keyboard")
                }
                .padding(.horizontal, 4)
                .glassEffect()
            }
        }
        .buttonStyle(KeyStyle())
        .padding(.horizontal, 12).padding(.vertical, 6)
        .disabled(pane.state != .live)
        .onAppear { pane.view.onSticky = { sticky = $0 }; sticky = pane.view.stickyModifiers; typing = pane.view.isFirstResponder }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
    }

    private func modifier(_ label: String, _ m: ghostty_input_mods_e) -> some View {
        let on = sticky.rawValue & m.rawValue != 0
        return Button { pane.view.stickyModifiers = ghostty_input_mods_e(rawValue: sticky.rawValue ^ m.rawValue) } label: {
            face(label, nil)
                .background { if on { Capsule().fill(.primary.opacity(0.9)).padding(.vertical, 6) } }
                .foregroundStyle(on ? Color(uiColor: .systemBackground) : .primary)
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func face(_ label: String, _ symbol: String?) -> some View {
        Group { if let symbol { Image(systemName: symbol) } else { Text(label) } }
            .font(.callout.weight(.medium))
            // Narrow enough for all four arrows on the smallest phone.
            .frame(minWidth: small ? 38 : 44, minHeight: 44)
            .contentShape(.rect)
    }
}

private struct KeyStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(!enabled ? 0.35 : configuration.isPressed ? 0.4 : 1)
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, down in down }
    }
}
