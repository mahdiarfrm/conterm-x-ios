import SwiftUI

/// Under a terminal, in one line: on a phone the session's terminals, which
/// open as a menu, and the keys that a keyboard on the screen lacks.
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
            if pane.composing { Composer(pane: pane).transition(.opacity) } else { keys.transition(.opacity) }
        }
        .animation(still ? nil : .smooth(duration: 0.2), value: typing)
        .animation(still ? nil : .smooth(duration: 0.2), value: pane.composing)
        .padding(.horizontal, 12).padding(.top, 6).modifier(OverHome(gap: 6))
        .onAppear { typing = pane.view.isFirstResponder }
        .onChange(of: pane.id, initial: true) { pane.view.onSticky = { sticky = $0 }; sticky = pane.view.stickyModifiers }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
    }

    private var keys: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                // Leads away from a terminal that can't be reached, too.
                if small { TerminalsKey(session: session, overview: overview, tab: tab).frame(width: 44) }
                Button { pane.composing = true } label: { KeyFace(symbol: "square.and.pencil") }.accessibilityLabel("Write a Message").frame(width: 44)
                    .disabled(pane.state != .live)
            }
            .modifier(Grouped())
            Keys(pane: pane, sticky: sticky, hasArrows: !small).id(pane.id).disabled(pane.state != .live).modifier(Grouped())
            HStack(spacing: 0) {
                if small { ArrowKey(press: pane.press).frame(width: 44) }
                Button { typing ? pane.view.dismissKeyboard() : pane.view.focusKeyboard() } label: {
                    KeyFace(symbol: typing ? "keyboard.chevron.compact.down" : "keyboard").contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(typing ? "Hide Keyboard" : "Show Keyboard").frame(width: 44)
            }
            .disabled(pane.state != .live)
            .modifier(Grouped())
        }
        .buttonStyle(KeyStyle())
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

/// The session's terminals in a menu, by group as on the Mac, with a dot while
/// one of the others wants the user.
private struct TerminalsKey: View {
    let session: SessionModel
    let overview, tab: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still

    private func state(_ p: String) -> Fleet.Group { .init(session.machine.panes[p]?.agent) }
    private var calls: Fleet.Group? { session.order.filter { $0 != session.pane }.map(state).filter { $0 == .waiting || $0 == .done }.min { $0.rawValue < $1.rawValue } }

    var body: some View {
        Menu {
            ForEach(SessionLayout.sections(session.tabs)) { section in
                Section(section.name ?? "") {
                    ForEach(section.tabs) { t in ForEach(t.tree.panes, id: \.self) { item($0, in: t) } }
                }
            }
            Section {
                Button("All Terminals", systemImage: "square.grid.2x2", action: overview)
                Button("New Tab", systemImage: "plus", action: tab)
            }
        } label: {
            KeyFace(symbol: "square.stack")
                .overlay { if let calls { Circle().fill(calls.tint).frame(width: 8, height: 8).offset(x: 12, y: -11) } }
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Terminals").accessibilityValue(calls.map { Text($0.title) } ?? Text(verbatim: ""))
    }

    private func item(_ p: String, in t: SessionTab) -> some View {
        let title = session.title(of: p, in: t), info = session.machine.panes[p]
        return Toggle(isOn: Binding(get: { p == session.pane }, set: { _ in withAnimation(still ? nil : .snappy) { session.pane = p } })) {
            Text(title)
            if let place = Program.place(info, under: title) { Text(place) }
            Image(systemName: state(p).symbol)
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
         .init(label: "command", symbol: "command", modifier: GHOSTTY_MODS_SUPER), .init(label: "option", symbol: "option", modifier: GHOSTTY_MODS_ALT)] + (hasArrows ? arrows : []) + [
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
