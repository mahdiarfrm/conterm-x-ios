import SwiftUI

/// Over a terminal: the way back, and what is open here. Touched, the pill
/// opens into its terminals and what can be done with them.
struct SessionPill: View {
    let model: SessionModel
    let machine: MachineModel
    let uploading: Double?
    let showsBack: Bool
    let backSymbol: String
    let back: () -> Void
    let actions: Actions
    @Binding var isOpen: Bool
    @Namespace private var glass
    @Environment(\.accessibilityReduceMotion) private var still

    struct Actions {
        let overview, message, tab, right, down, photos, files, browse, link, close, rename: () -> Void
    }

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            HStack(alignment: .top, spacing: 8) {
                // One on each side, so that the name is in the middle.
                if !isOpen {
                    if showsBack { side(backSymbol, backSymbol == "sidebar.left" ? "Show Sidebar" : "Back", back).glassEffectID("back", in: glass) }
                    else { Color.clear.frame(width: 44, height: 44) }
                    Spacer(minLength: 0)
                }
                VStack(spacing: 0) {
                    head
                    if isOpen { panel.transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: -10)).animation(.spring(duration: 0.35).delay(0.09)), removal: .opacity.animation(.easeOut(duration: 0.12)))) }
                }
                .frame(maxWidth: isOpen ? 420 : 300)
                .clipShape(shape)
                .glassEffect(.regular.interactive(!isOpen), in: shape)
                .glassEffectID("pill", in: glass)
                if !isOpen {
                    Spacer(minLength: 0)
                    side("plus", "New Tab", actions.tab).glassEffectID("tab", in: glass)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .accessibilityAction(.escape) { if isOpen { toggle() } else { back() } }
    }

    private func side(_ symbol: String, _ label: LocalizedStringKey, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { RoundFace(symbol: symbol) }.buttonStyle(Pressed(depth: 0.9))
            .glassEffect(.regular.interactive(), in: .circle).accessibilityLabel(label)
    }

    private var shape: RoundedRectangle { .init(cornerRadius: isOpen ? 30 : 22, style: .continuous) }
    private func toggle() { withAnimation(still ? .easeInOut(duration: 0.2) : .spring(duration: 0.42, bounce: 0.18)) { isOpen.toggle() } }
    private func run(_ f: @escaping () -> Void) -> () -> Void { { toggle(); f() } }

    private var pane: PaneModel? { model.pane.map(model.model) }
    private var group: Fleet.Group { .init(model.pane.flatMap { machine.panes[$0]?.agent }) }

    // MARK: Closed

    private var head: some View {
        Button(action: toggle) {
            HStack(spacing: 9) {
                state
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.heading.isEmpty ? "Session" : model.heading).font(.subheadline.weight(.semibold))
                    HStack(spacing: 0) {
                        // Too long, it loses its beginning: the folder is at the end.
                        if let place { Text(place).truncationMode(.head) }
                        if place != nil, note != nil { Text(verbatim: " · ").fixedSize() }
                        if let note { Text(note).monospacedDigit().contentTransition(.numericText()).layoutPriority(1) }
                    }
                    .font(.caption).foregroundStyle(Color.detail)
                }
                .lineLimit(1)
                if isOpen { Spacer(minLength: 0) }
                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Color.detail).rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: isOpen ? 56 : 44)
            .contentShape(.rect)
        }
        .buttonStyle(Pressed())
        .accessibilityLabel([model.heading, place, note].compactMap(\.self).joined(separator: ", "))
        .accessibilityValue(group == .idle ? Text(verbatim: "") : Text(group.title))
        .accessibilityHint(isOpen ? "Closes the terminals and actions" : "Shows the terminals and actions")
    }

    private var isLoading: Bool { switch pane?.state { case .connecting where pane?.drawn == true, .lost where pane?.drawn == true: true; default: false } }
    private var hasEnded: Bool { if case .ended = pane?.state { true } else { false } }
    @ViewBuilder private var state: some View {
        if isLoading || (group == .working && !hasEnded) {
            // One mark for both: the sphere of an agent at work becomes the X
            // when the connection is lost, and is a sphere again after it.
            DotMark(size: 26, form: isLoading ? .connecting : .sphere).transition(.opacity)
        } else if case .ended = pane?.state { Image(systemName: "stop.circle").foregroundStyle(Color.detail) }
        else if group != .idle { StateMark(group: group).transition(.opacity) }
    }

    /// Where the terminal is, unless something more urgent needs the line.
    private var place: String? {
        guard uploading == nil, !isLoading, !hasEnded, let p = model.pane else { return nil }
        return Program.place(machine.panes[p], under: model.heading)
    }

    private var note: String? {
        if let uploading { return "Sending \(Int(uploading * 100))%" }
        switch pane?.state {
        case .lost where pane?.drawn == true, .connecting where pane?.drawn == true: return "Reconnecting"
        case .ended(let code): return code == 0 ? "This shell has ended" : "This shell has ended with \(code)"
        default: break
        }
        if group == .waiting { return "Waiting for you" }
        guard model.order.count > 1, let p = model.pane, let i = model.order.firstIndex(of: p) else { return nil }
        return "\(i + 1) of \(model.order.count)"
    }

    // MARK: Open

    private var panel: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(SessionLayout.sections(model.tabs)) { section in
                        if let n = section.name {
                            Label(n, systemImage: "square.stack").font(.footnote.weight(.semibold)).foregroundStyle(Color.text).lineLimit(1)
                                .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
                        }
                        ForEach(section.tabs) { tab in
                            if isSplit, tab.id != section.tabs.first?.id { Divider().padding(.horizontal, 12).padding(.vertical, 4) }
                            if tab.tree.panes.count > 1, model.tabs.count > 1 {
                                Text("\(tab.title), \(tab.tree.panes.count) splits").font(.caption.weight(.semibold)).foregroundStyle(Color.detail).lineLimit(1)
                                    .padding(.horizontal, 12).padding(.top, 6).accessibilityAddTraits(.isHeader)
                            }
                            ForEach(tab.tree.panes, id: \.self) { p in
                                Button { toggle(); model.pane = p } label: { row(p, in: tab) }.buttonStyle(Pressed())
                                    .accessibilityAddTraits(p == model.pane ? .isSelected : [])
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 280).fixedSize(horizontal: false, vertical: true)
            wide("All Terminals", "square.grid.2x2", actions.overview)
            wide("Write a Message", "square.and.pencil", actions.message).disabled(model.pane == nil)
            wide("Browse Files", "folder", actions.browse)
            wide("Copy Tab Link", "link", actions.link).disabled(model.pane == nil)
            Divider().padding(.horizontal, 20).padding(.bottom, 10)
            LazyVGrid(columns: Array(repeating: .init(.flexible(), spacing: 0), count: 3), spacing: 4) {
                action("New Tab", "plus", actions.tab)
                action("Split Right", "rectangle.split.2x1", actions.right)
                action("Split Down", "rectangle.split.1x2", actions.down)
                action("Send Photo", "photo", actions.photos).disabled(uploading != nil)
                action("Send File", "doc", actions.files).disabled(uploading != nil)
                action("Rename", "pencil", actions.rename)
            }
            .padding(.horizontal, 8)
            Button(role: .destructive, action: run(actions.close)) { Text("Close Terminal").frame(maxWidth: .infinity, minHeight: 48).contentShape(.rect) }
                .buttonStyle(Pressed()).foregroundStyle(.red).disabled(model.pane == nil)
                .padding(.bottom, 6)
        }
    }

    /// Tabs are told apart only where one of them holds several terminals.
    private var isSplit: Bool { model.tabs.contains { $0.tree.panes.count > 1 } }
    private func row(_ p: String, in tab: SessionTab) -> some View {
        let here = p == model.pane, title = model.title(of: p, in: tab)
        return HStack(spacing: 10) {
            PaneMark(info: machine.panes[p])
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let place = Program.place(machine.panes[p], under: title) { Text(place).font(.caption).foregroundStyle(Color.detail).truncationMode(.head) }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if here { Image(systemName: "checkmark").font(.footnote.weight(.semibold)) }
        }
        .padding(.horizontal, 8).frame(minHeight: 48).contentShape(.rect)
        .background { if here { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.primary.opacity(0.1)) } }
    }

    private func wide(_ title: LocalizedStringKey, _ symbol: String, _ f: @escaping () -> Void) -> some View {
        Button(action: run(f)) {
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: Grid.icon)
                Text(title)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(Pressed())
    }

    private func action(_ title: LocalizedStringKey, _ symbol: String, _ f: @escaping () -> Void) -> some View {
        Button(action: run(f)) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.title3).frame(height: 26)
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 60).contentShape(.rect)
        }
        .buttonStyle(Pressed())
    }
}

/// While a terminal is on its way: the X, whose dots become its first lines.
struct Opening: View {
    let model: PaneModel
    let machine: String
    let retry: () -> Void
    @State private var gone: Bool
    @State private var flown: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    init(model: PaneModel, machine: String, retry: @escaping () -> Void) {
        self.model = model; self.machine = machine; self.retry = retry
        // One that was open before is there at once, and stays while it
        // reconnects; the pill tells of that.
        _gone = State(initialValue: model.drawn); _flown = State(initialValue: model.drawn)
    }

    private var form: DotMark.Form {
        switch model.state { case .live, .ended: .connected; case .lost: .lost; case .connecting: .connecting }
    }
    private func feel(_ was: DotMark.Form, _ now: DotMark.Form) -> SensoryFeedback? {
        switch now { case .connected: .success; case .lost: .error; default: nil }
    }

    var body: some View {
        GeometryReader { g in
            let whole = CGSize(width: g.size.width, height: g.size.height), middle = CGPoint(x: whole.width / 2, y: whole.height * 0.42)
            ZStack {
                Color(uiColor: .terminal).opacity(gone ? 0 : 1)
                if !flown {
                    DotFieldView(form: form, side: 132, middle: middle, landing: Self.lines(in: whole))
                    words.frame(maxWidth: 320).position(x: middle.x, y: middle.y + 152).opacity(form == .connected ? 0 : 1)
                }
            }
        }
        .animation(.smooth(duration: 0.25), value: form)
        // What comes through the dots can be touched at once.
        .allowsHitTesting(form != .connected && !gone)
        .accessibilityHidden(form == .connected)
        .task(id: form) {
            guard form == .connected, !flown else { return }
            try? await Task.sleep(for: .seconds(still ? 0.05 : 0.38))
            withAnimation(.smooth(duration: 0.35)) { gone = true }
            try? await Task.sleep(for: .seconds(0.5))
            flown = true
        }
        .sensoryFeedback(trigger: form, feel)
    }

    private var words: some View {
        VStack(spacing: 8) {
            if case .lost(let why) = model.state {
                Text("Can’t Connect").font(.title3.weight(.semibold)).foregroundStyle(Color.text)
                Text(why).font(.subheadline).foregroundStyle(Color.detail)
                Button("Try Again", action: retry).buttonStyle(Inked(wide: false)).padding(.top, 12)
            } else {
                Text("Connecting to \(machine)").font(.subheadline).foregroundStyle(Color.detail)
            }
        }
        .multilineTextAlignment(.center).frame(height: 150, alignment: .top)
    }

    /// Places along lines of uneven length, as output has them.
    private static func lines(in s: CGSize) -> [CGPoint] {
        let lengths = [0.5, 0.0, 0.72, 0.86, 0.0, 0.42, 0.3, 0.64, 0.76, 0.2]
        return (0..<320).map { i in
            let row = (i * 7) % lengths.count, long = max(0.1, lengths[row]), u = (Double(i) * 0.618034).truncatingRemainder(dividingBy: 1)
            return .init(x: 14 + u * long * min(s.width - 28, 520), y: 64 + Double(row) * 16)
        }
    }
}
