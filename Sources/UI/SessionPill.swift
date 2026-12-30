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
    @State private var page = SessionPanel.Page.terminals
    @State private var fits = true
    @State private var room: CGFloat = 0
    @State private var returnsKeyboard = true
    /// How far a finger has moved the open panel, up being less than nothing.
    @GestureState(resetTransaction: Transaction(animation: Motion.move)) private var drag: CGFloat = 0
    @Namespace private var glass
    @Environment(\.accessibilityReduceMotion) private var still

    struct Actions {
        let overview, message, tab, right, down, photos, files, browse, link, close, rename: () -> Void
        /// The block of a type, here or beside the terminal.
        let open: (String) -> Void
        /// What was sent and received. Without it there is no button for it.
        var transfers: (() -> Void)?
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
                ZStack(alignment: .top) {
                    // Two of them only where one fades into the other.
                    pill.id(still && isOpen).transition(.opacity)
                }
                if !isOpen {
                    Spacer(minLength: 0)
                    side("plus", "New Tab", actions.tab).glassEffectID("tab", in: glass)
                }
            }
        }
        .padding(.horizontal, 12).padding(.bottom, isOpen ? 8 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
        .modifier(KeyboardAside(isOpen: isOpen, room: room, returns: returnsKeyboard, pane: pane))
        .onChange(of: isOpen) { if isOpen { page = .terminals; returnsKeyboard = true } }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.7), trigger: drag < -Self.letsGo) { _, now in now }
        .accessibilityAction(.escape) { if isOpen { toggle() } else { back() } }
        #if DEBUG
        .task { for await step in Staging.steps() where step == "more" { withAnimation(Motion.move) { page = page == .more ? .terminals : .more } } }
        #endif
    }

    private var pill: some View {
        VStack(spacing: 0) {
            head.highPriorityGesture(pull, including: isOpen ? .all : .subviews)
            if isOpen {
                Folding(cut: cut) {
                    SessionPanel(model: model, machine: machine, isSending: uploading != nil, actions: actions, page: $page, run: run, fits: $fits)
                        .highPriorityGesture(pull, including: fits ? .all : .subviews)
                }
                .clipped()
                .opacity(1 - min(0.6, Double(cut) / 400))
                .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18)), removal: .opacity.animation(.easeOut(duration: 0.12))))
            }
        }
        .frame(maxWidth: isOpen ? 420 : 300)
        .clipShape(shape)
        // Frosted a little, which softens the terminal's text behind the panel.
        // Lighter than the terminal, as its own black would hide the glass.
        .glassEffect(isOpen ? .regular.tint(.frost) : .regular.interactive(), in: shape)
        .glassEffectID("pill", in: glass)
        .glassEffectTransition(still ? .identity : .matchedGeometry)
        // Down it goes only a little, and against a growing resistance.
        .offset(y: stretch)
        .accessibilityElement(children: .contain).accessibilityAddTraits(isOpen ? .isModal : [])
    }

    private var cut: CGFloat { max(0, -drag) }
    private var stretch: CGFloat { drag > 0 ? 24 * drag / (drag + 80) : 0 }
    private static let letsGo: CGFloat = 70
    private var pull: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($drag) { v, d, _ in d = still ? 0 : v.translation.height }
            .onEnded { v in
                if isOpen, v.translation.height < -Self.letsGo || v.predictedEndTranslation.height < -220 { toggle() }
            }
    }

    private func side(_ symbol: String, _ label: LocalizedStringKey, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { RoundFace(symbol: symbol) }.buttonStyle(Pressed(depth: 0.9))
            .glassEffect(.regular.interactive(), in: .circle).accessibilityLabel(label)
    }

    private var shape: RoundedRectangle { .init(cornerRadius: isOpen ? 30 : 22, style: .continuous) }
    private func toggle() { withAnimation(still ? .easeInOut(duration: 0.2) : Motion.move) { isOpen.toggle() } }
    private func run(_ keyboard: Bool, _ f: () -> Void) { returnsKeyboard = keyboard; toggle(); f() }

    private var pane: PaneModel? { model.pane.map(model.model) }
    private var group: Fleet.Group { .init(model.pane.flatMap { machine.info($0)?.agent }) }

    // MARK: The title

    /// Open, it is the title of the page: the terminal's own is in the list.
    private var title: String {
        guard isOpen else { return model.heading.isEmpty ? String(localized: "Session") : model.heading }
        return page == .more ? String(localized: "More") : String(localized: "Terminals")
    }

    private var head: some View {
        Button(action: toggle) {
            HStack(spacing: 9) {
                if !isOpen || isLoading { state }
                // One goes before the other comes: the two would not be read
                // through each other.
                ZStack(alignment: .leading) {
                    words.id(isOpen)
                        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.09)), removal: .opacity.animation(.easeOut(duration: 0.09))))
                }
                if isOpen { Spacer(minLength: 48) }
                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Color.detail).rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .padding(.leading, isOpen ? 20 : 16).padding(.trailing, isOpen ? 20 : 16)
            .frame(minHeight: isOpen ? 56 : 44)
            .contentShape(.rect)
        }
        .buttonStyle(Pressed())
        .accessibilityLabel([title, place, note].compactMap(\.self).joined(separator: ", "))
        .accessibilityValue(group == .idle || isOpen ? Text(verbatim: "") : Text(group.title))
        .accessibilityHint(isOpen ? "Closes the terminals and actions" : "Shows the terminals and actions")
        .overlay(alignment: .trailing) {
            if isOpen {
                Button { run(false, actions.overview) } label: { Image(systemName: "square.grid.2x2").font(.body.weight(.medium)).frame(width: 44, height: 44).contentShape(.rect) }
                    .buttonStyle(Pressed(depth: 0.9)).accessibilityLabel("All Terminals")
                    .padding(.trailing, 40).transition(.opacity)
            }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(isOpen ? .headline : .subheadline.weight(.semibold)).contentTransition(.opacity)
            HStack(spacing: 0) {
                // Too long, it loses its beginning: the folder is at the end.
                if let place { Text(place).truncationMode(.head) }
                if place != nil, note != nil { Text(verbatim: " · ").fixedSize() }
                if let note { Text(note).monospacedDigit().contentTransition(.numericText()).layoutPriority(1) }
            }
            .font(.caption).foregroundStyle(Color.detail)
        }
        .lineLimit(1)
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
        guard !isOpen, uploading == nil, !isLoading, !hasEnded, let p = model.pane else { return nil }
        return Program.place(machine.info(p), under: model.heading)
    }

    private var note: String? {
        if let uploading { return "Sending \(Int(uploading * 100))%" }
        switch pane?.state {
        case .lost where pane?.drawn == true, .connecting where pane?.drawn == true: return "Reconnecting"
        case .ended(let code): return code == 0 ? "This shell has ended" : "This shell has ended with \(code)"
        default: break
        }
        // What is on the other page is about the session, or the terminal shown.
        if isOpen { return page == .more ? model.heading : String(localized: "\(model.order.count) open") }
        if group == .waiting { return "Waiting for you" }
        guard model.order.count > 1, let p = model.pane, let i = model.order.firstIndex(of: p) else { return nil }
        return "\(i + 1) of \(model.order.count)"
    }
}
