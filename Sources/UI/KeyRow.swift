import SwiftUI

/// Under a terminal. With the keyboard up, the keys it lacks; without, on a
/// phone, the session's other terminals. Beside them only what is needed at
/// that moment; a longer message is started from the keys or the title.
struct KeyRow: View {
    let pane: PaneModel
    let session: SessionModel
    let overview: () -> Void
    @State private var typing = false
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var still
    /// A wide screen has room for all keys, and shows a tab's splits itself.
    private var small: Bool { width == .compact }
    private var switches: Bool { small && !typing && session.order.count > 1 }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            if pane.composing { Composer(pane: pane).transition(.opacity) } else {
                HStack(spacing: 8) {
                    ZStack {
                        if switches { PaneStrip(session: session, overview: overview).transition(.opacity) }
                        else { Keys(pane: pane, hasArrows: !small).id(pane.id).disabled(pane.state != .live).transition(.opacity) }
                    }
                    .frame(maxWidth: .infinity)
                    .clipShape(.capsule)
                    .glassEffect()
                    Group {
                        if small, !switches { ArrowKey(press: pane.press).glassEffect(.regular.interactive(), in: .circle) }
                        round(typing ? "keyboard.chevron.compact.down" : "keyboard", typing ? "Hide Keyboard" : "Show Keyboard") {
                            typing ? pane.view.dismissKeyboard() : pane.view.focusKeyboard()
                        }
                    }
                    .disabled(pane.state != .live)
                }
                .transition(.opacity)
            }
        }
        .animation(still ? nil : .smooth(duration: 0.2), value: typing)
        .animation(still ? nil : .smooth(duration: 0.2), value: pane.composing)
        .padding(.horizontal, 12).padding(.top, 6).modifier(OverHome(gap: 6))
        .onAppear { typing = pane.view.isFirstResponder }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
    }

    private func round(_ symbol: String, _ label: LocalizedStringKey, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Image(systemName: symbol).font(.callout.weight(.medium)).contentTransition(.symbolEffect(.replace)).frame(width: 46, height: 46).contentShape(.circle) }
            .buttonStyle(KeyStyle()).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel(label)
    }
}

/// The keys a phone's keyboard lacks.
private struct Keys: View {
    let pane: PaneModel
    let hasArrows: Bool
    @State private var sticky = GHOSTTY_MODS_NONE

    private struct Key: Identifiable {
        var label: String
        var symbol: String?
        var usage: UIKeyboardHIDUsage?
        var id: String { label }
    }
    private static let arrows: [Key] = [
        .init(label: "left", symbol: "arrow.left", usage: .keyboardLeftArrow), .init(label: "down", symbol: "arrow.down", usage: .keyboardDownArrow),
        .init(label: "up", symbol: "arrow.up", usage: .keyboardUpArrow), .init(label: "right", symbol: "arrow.right", usage: .keyboardRightArrow),
    ]
    private static func keys(_ hasArrows: Bool) -> [Key] {
        [.init(label: "esc", usage: .keyboardEscape), .init(label: "tab", usage: .keyboardTab), .init(label: "shift", symbol: "shift"),
         .init(label: "control", symbol: "control"), .init(label: "option", symbol: "option"), .init(label: "command", symbol: "command")] + (hasArrows ? arrows : []) + [
            .init(label: "compose", symbol: "square.and.pencil"), .init(label: "paste", symbol: "doc.on.clipboard"), .init(label: "return", symbol: "return", usage: .keyboardReturnOrEnter),
            .init(label: "/"), .init(label: "-"), .init(label: "|"), .init(label: "~"),
        ]
    }

    var body: some View {
        let keys = Self.keys(hasArrows)
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(keys) { k in
                    key(k).containerRelativeFrame(.horizontal) { w, _ in Self.cell(in: w, of: keys.count) }
                }
            }
            .scrollTargetLayout()
        }
        // Rests on whole keys only.
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, 4, for: .scrollContent)
        .buttonStyle(KeyStyle())
        .onAppear { pane.view.onSticky = { sticky = $0 }; sticky = pane.view.stickyModifiers }
    }

    /// As many whole keys as fit, all alike.
    private static func cell(in width: CGFloat, of count: Int) -> CGFloat {
        let fit = min(CGFloat(count), max(1, (width / 42).rounded(.down)))
        return width / fit
    }

    @ViewBuilder private func key(_ k: Key) -> some View {
        switch k.label {
        case "control": modifier(k, GHOSTTY_MODS_CTRL)
        case "shift": modifier(k, GHOSTTY_MODS_SHIFT)
        case "option": modifier(k, GHOSTTY_MODS_ALT)
        case "command": modifier(k, GHOSTTY_MODS_SUPER)
        case "compose": Button { pane.composing = true } label: { face(k.label, k.symbol) }.accessibilityLabel("Write a Message")
        case "paste": Button { pane.view.pasteFromPasteboard() } label: { face(k.label, k.symbol) }.accessibilityLabel("Paste")
        default:
            Button { if let u = k.usage { pane.press(u) } else { pane.type(k.label) } } label: { face(k.label, k.symbol) }
                .accessibilityLabel(k.label)
                .buttonRepeatBehavior(k.symbol?.hasPrefix("arrow") == true ? .enabled : .disabled)
        }
    }

    private func modifier(_ k: Key, _ m: ghostty_input_mods_e) -> some View {
        let on = sticky.rawValue & m.rawValue != 0
        return Button { pane.view.stickyModifiers = ghostty_input_mods_e(rawValue: sticky.rawValue ^ m.rawValue) } label: {
            face(k.label, k.symbol)
                .background { if on { Capsule().fill(.primary.opacity(0.9)).padding(.horizontal, 1).padding(.vertical, 6) } }
                .foregroundStyle(on ? Color(uiColor: .systemBackground) : .primary)
        }
        .accessibilityLabel(k.label).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func face(_ label: String, _ symbol: String?) -> some View {
        Group { if let symbol { Image(systemName: symbol) } else { Text(label) } }
            .font(.callout.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 46)
            .contentShape(.rect)
    }
}

struct KeyStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(!enabled ? 0.35 : configuration.isPressed ? 0.4 : 1)
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, down in down }
    }
}
