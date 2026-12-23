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
        let tab, right, down, photos, files, close, rename: () -> Void
    }

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            HStack(alignment: .top, spacing: 8) {
                if !isOpen, showsBack {
                    Button(action: back) { Image(systemName: backSymbol).font(.body.weight(.semibold)).frame(width: 44, height: 44).contentShape(.circle) }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .glassEffectID("back", in: glass)
                        .accessibilityLabel(backSymbol == "sidebar.left" ? "Sidebar" : "Back")
                }
                VStack(spacing: 0) {
                    head
                    if isOpen { panel.transition(.opacity) }
                }
                .frame(maxWidth: isOpen ? 420 : 300)
                .clipShape(shape)
                .glassEffect(.regular.interactive(!isOpen), in: shape)
                .glassEffectID("pill", in: glass)
                // The room of the way back, so the name is in the middle.
                if !isOpen, showsBack { Color.clear.frame(width: 44, height: 44) }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .accessibilityAction(.escape) { if isOpen { toggle() } else { back() } }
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
                    Text(model.name.isEmpty ? "Session" : model.name).font(.subheadline.weight(.semibold))
                    if let note { Text(note).font(.caption).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText()) }
                }
                .lineLimit(1)
                if isOpen { Spacer(minLength: 0) }
                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary).rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: isOpen ? 56 : 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(model.name), \(note ?? "")")
        .accessibilityHint(isOpen ? "Closes the terminals and actions" : "Shows the terminals and actions")
    }

    @ViewBuilder private var state: some View {
        switch pane?.state {
        case .connecting where pane?.drawn == true, .lost where pane?.drawn == true: DotMark(size: 22, form: .connecting)
        case .ended: Image(systemName: "stop.circle").foregroundStyle(.secondary)
        default:
            switch group {
            case .working: DotMark(size: 22, form: .sphere)
            case .waiting, .done: Image(systemName: group.symbol).foregroundStyle(group.tint)
            case .idle: EmptyView()
            }
        }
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
                VStack(spacing: 2) {
                    ForEach(model.tabs) { tab in
                        ForEach(tab.tree.panes, id: \.self) { p in
                            Button { toggle(); model.pane = p } label: { row(p, in: tab) }.buttonStyle(.plain)
                                .accessibilityAddTraits(p == model.pane ? .isSelected : [])
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 280).fixedSize(horizontal: false, vertical: true)
            Divider().padding(.horizontal, 20).padding(.vertical, 10)
            LazyVGrid(columns: Array(repeating: .init(.flexible(), spacing: 0), count: 3), spacing: 4) {
                action("New Tab", "plus", actions.tab)
                action("Split Right", "rectangle.split.2x1", actions.right)
                action("Split Down", "rectangle.split.1x2", actions.down)
                action("Photos", "photo", actions.photos).disabled(uploading != nil)
                action("Files", "doc", actions.files).disabled(uploading != nil)
                action("Rename", "pencil", actions.rename)
            }
            .padding(.horizontal, 8)
            Button(role: .destructive, action: run(actions.close)) { Text("Close Terminal").frame(maxWidth: .infinity, minHeight: 48).contentShape(.rect) }
                .buttonStyle(.plain).foregroundStyle(.red).disabled(model.pane == nil)
                .padding(.bottom, 6)
        }
    }

    private func row(_ p: String, in tab: SessionTab) -> some View {
        let g = Fleet.Group(machine.panes[p]?.agent), here = p == model.pane
        return HStack(spacing: 10) {
            mark(g, split: tab.tree.panes.count > 1).frame(width: 28)
            Text(model.title(of: p, in: tab)).lineLimit(1)
            Spacer(minLength: 0)
            if here { Image(systemName: "checkmark").font(.footnote.weight(.semibold)) }
        }
        .padding(.horizontal, 10).frame(minHeight: 44).contentShape(.rect)
        .background { if here { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.primary.opacity(0.1)) } }
    }

    @ViewBuilder private func mark(_ g: Fleet.Group, split: Bool) -> some View {
        if g == .idle { Image(systemName: split ? "rectangle.split.2x1" : "terminal").foregroundStyle(.secondary) } else { StateMark(group: g) }
    }

    private func action(_ title: LocalizedStringKey, _ symbol: String, _ f: @escaping () -> Void) -> some View {
        Button(action: run(f)) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.title3).frame(height: 26)
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 60).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// While a terminal is on its way: the X, then the terminal out of it.
struct Opening: View {
    let model: PaneModel
    let machine: String
    let retry: () -> Void
    @State private var gone: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    init(model: PaneModel, machine: String, retry: @escaping () -> Void) {
        self.model = model; self.machine = machine; self.retry = retry
        // One that was open before is there at once, and stays while it
        // reconnects; the pill tells of that.
        _gone = State(initialValue: model.drawn)
    }

    private var phase: DotMark.Form {
        switch model.state { case .live, .ended: .connected; case .lost: .lost; case .connecting: .connecting }
    }
    @ViewBuilder private var words: some View {
        if case .lost(let why) = model.state {
            Text("Can’t Connect").font(.headline)
            Text(why).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Try Again", action: retry).buttonStyle(.glass).controlSize(.large).padding(.top, 10)
        } else {
            Text("Connecting to \(machine)").font(.subheadline).foregroundStyle(.secondary).opacity(phase == .connected ? 0 : 1)
        }
    }
    private var picture: some View {
        VStack(spacing: 18) {
            DotMark(size: 116, form: phase).scaleEffect(gone && !still ? 2.6 : 1)
            VStack(spacing: 6) { words }.frame(minHeight: 60, alignment: .top)
        }
        .padding(32).opacity(gone ? 0 : 1)
    }
    private func feel(_ was: DotMark.Form, _ now: DotMark.Form) -> SensoryFeedback? {
        switch now { case .connected: .success; case .lost: .error; default: nil }
    }

    var body: some View {
        ZStack {
            Color(uiColor: .terminal).opacity(gone ? 0 : 1)
            picture
        }
        .allowsHitTesting(!gone)
        .accessibilityHidden(gone)
        .task(id: phase) {
            guard phase == .connected else { return }
            // The strokes finish first; one idea at a time.
            try? await Task.sleep(for: .seconds(still ? 0.1 : 0.4))
            withAnimation(still ? .easeInOut(duration: 0.25) : .smooth(duration: 0.45)) { gone = true }
        }
        .sensoryFeedback(trigger: phase, feel)
    }
}
