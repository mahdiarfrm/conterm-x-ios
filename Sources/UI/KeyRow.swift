import SwiftUI

/// The keys a phone's keyboard lacks, on one piece of glass above it.
struct KeyRow: View {
    let pane: PaneModel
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
        .init(label: "alt"), .init(label: "paste", symbol: "doc.on.clipboard"), .init(label: "return", symbol: "return", usage: .keyboardReturnOrEnter),
        .init(label: "/"), .init(label: "-"), .init(label: "|"), .init(label: "~"),
    ]

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(Self.keys) { k in
                            key(k).containerRelativeFrame(.horizontal) { w, _ in Self.cell(in: w) }
                        }
                    }
                    .scrollTargetLayout()
                }
                // Rests on whole keys only.
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
                .contentMargins(.horizontal, 4, for: .scrollContent)
                .clipShape(.capsule)
                .glassEffect()
                Button {
                    typing ? pane.view.dismissKeyboard() : pane.view.focusKeyboard()
                } label: { face("keyboard", typing ? "keyboard.chevron.compact.down" : "keyboard").frame(width: 46) }
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityLabel(typing ? "Hide keyboard" : "Show keyboard")
                    .glassEffect(.regular.interactive(), in: .circle)
            }
        }
        .buttonStyle(KeyStyle())
        .padding(.horizontal, 12).padding(.top, 6).modifier(OverHome(gap: 6))
        .disabled(pane.state != .live)
        .onAppear { pane.view.onSticky = { sticky = $0 }; sticky = pane.view.stickyModifiers; typing = pane.view.isFirstResponder }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
    }

    /// As many whole keys as fit, all alike.
    private static func cell(in width: CGFloat) -> CGFloat {
        let fit = min(CGFloat(keys.count), max(1, (width / 41).rounded(.down)))
        return width / fit
    }

    @ViewBuilder private func key(_ k: Key) -> some View {
        switch k.label {
        case "ctrl": modifier("ctrl", GHOSTTY_MODS_CTRL)
        case "alt": modifier("alt", GHOSTTY_MODS_ALT)
        case "paste": Button { pane.view.pasteFromPasteboard() } label: { face(k.label, k.symbol) }.accessibilityLabel("Paste")
        default:
            Button { if let u = k.usage { pane.press(u) } else { pane.type(k.label) } } label: { face(k.label, k.symbol) }
                .accessibilityLabel(k.label)
                .buttonRepeatBehavior(k.symbol?.hasPrefix("arrow") == true ? .enabled : .disabled)
        }
    }

    private func modifier(_ label: String, _ m: ghostty_input_mods_e) -> some View {
        let on = sticky.rawValue & m.rawValue != 0
        return Button { pane.view.stickyModifiers = ghostty_input_mods_e(rawValue: sticky.rawValue ^ m.rawValue) } label: {
            face(label, nil)
                .background { if on { Capsule().fill(.primary.opacity(0.9)).padding(.horizontal, 1).padding(.vertical, 6) } }
                .foregroundStyle(on ? Color(uiColor: .systemBackground) : .primary)
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func face(_ label: String, _ symbol: String?) -> some View {
        Group { if let symbol { Image(systemName: symbol) } else { Text(label) } }
            .font(.callout.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 46)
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
