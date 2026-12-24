import SwiftUI

/// Under a terminal, in one line: on a phone the session's terminals, which
/// open as a menu, and the keys that a keyboard on the screen lacks.
struct KeyRow: View {
    let pane: PaneModel
    let session: SessionModel
    let overview, tab: () -> Void
    @State private var typing = false
    /// The keys run together into the message, and apart again.
    @Namespace private var glass
    @State private var sticky = GHOSTTY_MODS_NONE
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var still
    static let height: CGFloat = 46
    /// A wide screen has room for the arrows, and shows a tab's splits itself.
    private var small: Bool { width == .compact }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            if pane.composing { Composer(pane: pane, glass: glass).transition(.opacity) } else { keys.transition(.opacity) }
        }
        // The system carries the glass that a menu came from along until the menu
        // has closed, over whatever was chosen in it. So this one is on no glass.
        .overlay(alignment: .leading) {
            if small, !pane.composing { TerminalsKey(session: session, overview: overview, tab: tab).frame(width: 44, height: Self.height).padding(.leading, 4) }
        }
        .animation(still ? nil : Motion.quick, value: typing)
        .animation(Motion.unless(still), value: pane.composing)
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
                if small { TerminalsFace(session: session).frame(width: 44) }
                Button { pane.composing = true } label: { KeyFace(symbol: "square.and.pencil") }.accessibilityLabel("Write a Message").frame(width: 44)
                    .disabled(pane.state != .live)
            }
            .modifier(Grouped()).glassEffectID("start", in: glass)
            Keys(pane: pane, sticky: sticky, hasArrows: !small).id(pane.id).disabled(pane.state != .live).modifier(Grouped()).glassEffectID("middle", in: glass)
            HStack(spacing: 0) {
                if small { ArrowKey(press: pane.press).frame(width: 44) }
                Button { typing ? pane.view.dismissKeyboard() : pane.view.focusKeyboard() } label: {
                    KeyFace(symbol: typing ? "keyboard.chevron.compact.down" : "keyboard").contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(typing ? "Hide Keyboard" : "Show Keyboard").frame(width: 44)
            }
            .disabled(pane.state != .live)
            .modifier(Grouped()).glassEffectID("end", in: glass)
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

/// Where to press for the session's terminals, with a dot while one of the
/// others calls. The menu itself is `TerminalsKey`, which lies over it.
private struct TerminalsFace: View {
    let session: SessionModel
    var body: some View {
        let calls = session.calls
        KeyFace(symbol: "square.stack")
            .overlay { ZStack { if let calls { Circle().fill(calls.tint).frame(width: 8, height: 8).transition(.swap) } }.offset(x: 12, y: -11) }
            .moves(Motion.pop, with: calls)
            .accessibilityHidden(true)
    }
}

/// The session's terminals in a menu, by group as on the Mac, with a dot while
/// one of the others wants the user.
private struct TerminalsKey: View {
    let session: SessionModel
    let overview, tab: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still

    private func state(_ p: String) -> Fleet.Group { .init(session.machine.panes[p]?.agent) }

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
            Color.clear.contentShape(.rect)
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Terminals").accessibilityValue(session.calls.map { Text($0.title) } ?? Text(verbatim: ""))
    }

    private func item(_ p: String, in t: SessionTab) -> some View {
        let title = session.title(of: p, in: t), info = session.machine.panes[p]
        return Toggle(isOn: Binding(get: { p == session.pane }, set: { _ in withAnimation(Motion.unless(still)) { session.pane = p } })) {
            Text(title)
            if let place = Program.place(info, under: title) { Text(place) }
            Image(systemName: state(p).symbol)
        }
    }
}

private extension SessionModel {
    /// What the terminals that aren't shown want, the most pressing first.
    var calls: Fleet.Group? {
        order.filter { $0 != pane }.map { Fleet.Group(machine.panes[$0]?.agent) }.filter { $0 == .waiting || $0 == .done }.min { $0.rawValue < $1.rawValue }
    }
}

/// The keys a phone's keyboard lacks. They scroll, and fade where there are more.
private struct Keys: View {
    let pane: PaneModel
    let sticky: ghostty_input_mods_e
    let hasArrows: Bool
    @State private var before = false
    @State private var after = false
    @Environment(\.accessibilityReduceMotion) private var still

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
        ScrollViewReader { scroll in
            row.onChange(of: sticky.rawValue) { was, now in
                // One that is down has to be seen, and at the edges it fades.
                guard let k = Self.keys(hasArrows).first(where: { ($0.modifier?.rawValue ?? 0) & now & ~was != 0 }) else { return }
                withAnimation(still ? nil : Motion.move) { scroll.scrollTo(k.id, anchor: .center) }
            }
        }
    }

    private var row: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) { ForEach(Self.keys(hasArrows)) { key($0).frame(minWidth: 42, maxWidth: .infinity) } }
                .scrollTargetLayout()
                .containerRelativeFrame(.horizontal, alignment: .leading) { w, _ in max(w, CGFloat(Self.keys(hasArrows).count) * 42) }
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
        .onScrollGeometryChange(for: [Bool].self) { g in
            [g.contentOffset.x > 2, g.contentOffset.x < g.contentSize.width - g.containerSize.width - 2]
        } action: { _, now in withAnimation(Motion.fade) { before = now[0]; after = now[1] } }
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
            KeyFace(symbol: symbol).modifier(Latched(isOn: on))
        }
        .accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Dark on a light capsule, and the other way round on a light ground. Both
/// colours are plain ones: `.primary` in the capsule would be the first level of
/// the style around it, which is the symbol's own colour.
struct Latched: ViewModifier {
    let isOn: Bool
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let light = Color(white: 0.96), ink = Color(white: 0.06), dark = scheme == .dark
        content
            .foregroundStyle(isOn == dark ? ink : light)
            .background { ZStack { if isOn { Capsule().fill(dark ? light : ink).padding(.vertical, 5).transition(.swap) } } }
            .moves(Motion.pop, with: isOn)
    }
}

struct KeyFace: View {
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
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed
        configuration.label
            .scaleEffect(down && !still ? 0.84 : 1)
            // Down at once: a key is let go of sooner than a spring is there.
            .animation(down ? nil : Motion.unless(still, Motion.pop), value: down)
            .opacity(!enabled ? 0.35 : down ? 0.6 : 1)
            .animation(down ? nil : Motion.quick, value: down)
            .animation(Motion.fade, value: enabled)
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, down in down }
    }
}
