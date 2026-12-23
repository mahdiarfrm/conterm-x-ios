import SwiftUI

/// Under a terminal, in groups: on a phone the session's other terminals, and
/// below them the keys that a keyboard on the screen lacks.
struct KeyRow: View {
    let pane: PaneModel
    let session: SessionModel
    let overview, tab: () -> Void
    @State private var typing = false
    @State private var sticky = GHOSTTY_MODS_NONE
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var still
    static let height: CGFloat = 46
    /// A wide screen has room for the arrows, and shows a tab's splits itself.
    private var small: Bool { width == .compact }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 8) {
                if small, !pane.composing, session.order.count > 1 {
                    HStack(spacing: 8) {
                        PaneStrip(session: session).modifier(Grouped())
                        HStack(spacing: 0) {
                            action("square.grid.2x2", "All Terminals", overview)
                            action("plus", "New Tab", tab)
                        }
                        .modifier(Grouped())
                    }
                    .buttonStyle(KeyStyle())
                    .transition(.opacity)
                }
                if pane.composing { Composer(pane: pane).transition(.opacity) } else { keys.transition(.opacity) }
            }
        }
        .animation(still ? nil : .smooth(duration: 0.2), value: typing)
        .animation(still ? nil : .smooth(duration: 0.2), value: pane.composing)
        .animation(still ? nil : .smooth(duration: 0.2), value: session.order.count > 1)
        .padding(.horizontal, 12).padding(.top, 6).modifier(OverHome(gap: 6))
        .onAppear { typing = pane.view.isFirstResponder }
        .onChange(of: pane.id, initial: true) { pane.view.onSticky = { sticky = $0 }; sticky = pane.view.stickyModifiers }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
    }

    private var keys: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                StickyKey(pane: pane, sticky: sticky, symbol: "command", label: "command", modifier: GHOSTTY_MODS_SUPER).frame(width: 44)
                Button { pane.composing = true } label: { KeyFace(symbol: "square.and.pencil") }.accessibilityLabel("Write a Message").frame(width: 44)
            }
            .modifier(Grouped())
            Keys(pane: pane, sticky: sticky, hasArrows: !small).id(pane.id).modifier(Grouped())
            HStack(spacing: 0) {
                if small { ArrowKey(press: pane.press).frame(width: 44) }
                Button { typing ? pane.view.dismissKeyboard() : pane.view.focusKeyboard() } label: {
                    KeyFace(symbol: typing ? "keyboard.chevron.compact.down" : "keyboard").contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(typing ? "Hide Keyboard" : "Show Keyboard").frame(width: 44)
            }
            .modifier(Grouped())
        }
        .buttonStyle(KeyStyle())
        .disabled(pane.state != .live)
    }

    private func action(_ symbol: String, _ label: LocalizedStringKey, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Image(systemName: symbol).font(.subheadline.weight(.medium)).frame(width: 40, height: PaneStrip.height).contentShape(.rect) }
            .accessibilityLabel(label)
    }

    /// Keys that belong together share a pill.
    private struct Grouped: ViewModifier {
        @Environment(\.colorScheme) private var scheme
        func body(content: Content) -> some View {
            let dark = scheme == .dark
            // A black terminal gives glass nothing to show, so it is lifted off it.
            content.padding(.horizontal, 4).clipShape(.capsule)
                .glassEffect(.regular.interactive(), in: .capsule)
                .background(dark ? Color(white: 0.16) : .clear, in: .capsule)
                .overlay { Capsule().strokeBorder(dark ? Color.white.opacity(0.2) : .black.opacity(0.1), lineWidth: 0.5).allowsHitTesting(false) }
        }
    }
}

/// The keys a phone's keyboard lacks. They scroll, and fade where there are more.
private struct Keys: View {
    let pane: PaneModel
    let sticky: ghostty_input_mods_e
    let hasArrows: Bool
    @State private var before = false
    @State private var after = false

    private struct Key: Identifiable {
        var label: String
        var symbol: String?
        var usage: UIKeyboardHIDUsage?
        var modifier: ghostty_input_mods_e?
        var id: String { label }
    }
    private static let arrows: [Key] = [
        .init(label: "left", symbol: "arrow.left", usage: .keyboardLeftArrow), .init(label: "down", symbol: "arrow.down", usage: .keyboardDownArrow),
        .init(label: "up", symbol: "arrow.up", usage: .keyboardUpArrow), .init(label: "right", symbol: "arrow.right", usage: .keyboardRightArrow),
    ]
    private static func keys(_ hasArrows: Bool) -> [Key] {
        [.init(label: "escape", symbol: "escape", usage: .keyboardEscape), .init(label: "control", symbol: "control", modifier: GHOSTTY_MODS_CTRL),
         .init(label: "tab", symbol: "arrow.right.to.line", usage: .keyboardTab), .init(label: "shift", symbol: "shift", modifier: GHOSTTY_MODS_SHIFT),
         .init(label: "option", symbol: "option", modifier: GHOSTTY_MODS_ALT)] + (hasArrows ? arrows : []) + [
            .init(label: "return", symbol: "return", usage: .keyboardReturnOrEnter), .init(label: "paste", symbol: "doc.on.clipboard"),
            .init(label: "/"), .init(label: "-"), .init(label: "|"), .init(label: "~"),
        ]
    }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) { ForEach(Self.keys(hasArrows)) { key($0).frame(minWidth: 42, maxWidth: .infinity) } }
                .scrollTargetLayout()
                .containerRelativeFrame(.horizontal, alignment: .leading) { w, _ in max(w, CGFloat(Self.keys(hasArrows).count) * 42) }
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
        .onScrollGeometryChange(for: [Bool].self) { g in
            [g.contentOffset.x > 2, g.contentOffset.x < g.contentSize.width - g.containerSize.width - 2]
        } action: { _, now in withAnimation(.easeOut(duration: 0.15)) { before = now[0]; after = now[1] } }
        .mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(before ? 0 : 1), .black], startPoint: .leading, endPoint: .trailing).frame(width: 26)
                Color.black
                LinearGradient(colors: [.black, .black.opacity(after ? 0 : 1)], startPoint: .leading, endPoint: .trailing).frame(width: 26)
            }
        }
    }

    @ViewBuilder private func key(_ k: Key) -> some View {
        if let m = k.modifier { StickyKey(pane: pane, sticky: sticky, symbol: k.symbol ?? "", label: k.label, modifier: m) } else {
            Button { if let u = k.usage { pane.press(u) } else if k.label == "paste" { pane.view.pasteFromPasteboard() } else { pane.type(k.label) } } label: {
                KeyFace(text: k.label, symbol: k.symbol)
            }
            .accessibilityLabel(k.label)
            .buttonRepeatBehavior(k.symbol?.hasPrefix("arrow.") == true && k.label != "tab" ? .enabled : .disabled)
        }
    }
}

/// A modifier that stays down for the next key.
private struct StickyKey: View {
    let pane: PaneModel
    let sticky: ghostty_input_mods_e
    let symbol, label: String
    let modifier: ghostty_input_mods_e

    var body: some View {
        let on = sticky.rawValue & modifier.rawValue != 0
        Button { pane.view.stickyModifiers = ghostty_input_mods_e(rawValue: sticky.rawValue ^ modifier.rawValue) } label: {
            KeyFace(symbol: symbol)
                .background { if on { Capsule().fill(.primary.opacity(0.9)).padding(.vertical, 5) } }
                .foregroundStyle(on ? Color(uiColor: .systemBackground) : .primary)
        }
        .accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct KeyFace: View {
    var text = ""
    var symbol: String?
    var body: some View {
        ZStack { if let symbol { Image(systemName: symbol) } else { Text(text) } }
            .font(.body.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: KeyRow.height)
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
