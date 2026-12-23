import SwiftUI

struct WelcomeView: View {
    @State private var model: Welcome
    let done: () -> Void
    @State private var byHand = false
    @State private var shown = false
    @State private var leaving = false
    @State private var turned = 0
    @Namespace private var glass
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.horizontalSizeClass) private var width
    @AccessibilityFocusState private var titled: Bool

    init(_ model: Welcome, done: @escaping () -> Void) { _model = State(initialValue: model); self.done = done }
    private var tailnet: Tailnet { model.tailnet }
    private var busy: Bool { tailnet.phase == .starting || (tailnet.phase == .waiting && !tailnet.pageClosed) }

    var body: some View {
        ZStack {
            WelcomeScene(page: model.page, joined: tailnet.phase == .running && (model.page != .machines || !model.open.isEmpty || model.hasMachines), busy: busy, machines: model.open.count, leaving: leaving).ignoresSafeArea()
            GeometryReader { g in
                ScrollView {
                    words.opacity(leaving ? 0 : 1)
                        .frame(maxWidth: 420).padding(.horizontal, 24)
                        .padding(.top, under(g)).padding(.bottom, 24)
                        .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollEdgeEffectStyle(.soft, for: .bottom)
            }
        }
        .safeAreaInset(edge: .bottom) { buttons.opacity(leaving ? 0 : 1).offset(y: leaving && !still ? 60 : 0) }
        .overlay(alignment: .top) { top.opacity(leaving ? 0 : 1) }
        .onAppear { shown = true }
        .onChange(of: model.isOver) {
            withAnimation(still ? .easeInOut(duration: 0.3) : .smooth(duration: 0.7)) { leaving = true }
            Task { try? await Task.sleep(for: .seconds(still ? 0.2 : 0.35)); done() }
        }
        .onChange(of: tailnet.phase) { was, now in
            guard now == .running, was != .running else { return }
            // The links are seen to close before the page turns.
            Task { try? await Task.sleep(for: .seconds(still ? 0.3 : 1.3)); move { model.signedIn() } }
        }
        .onChange(of: model.page) { titled = true }
        .task(id: "\(model.page) \(model.fleet.asked)") { await look() }
        .sheet(isPresented: $byHand) { MachineEditor(machine: nil, fleet: model.fleet, ssh: true) { move { model.added() } } }
        .sensoryFeedback(.selection, trigger: turned)
        .sensoryFeedback(.success, trigger: tailnet.phase == .running) { _, now in now }
        .accessibilityAction(.escape) { model.skip() }
    }

    /// The words begin where the picture ends; that of the name is lower.
    private func under(_ g: GeometryProxy) -> Double {
        let whole = CGSize(width: g.size.width, height: g.size.height + g.safeAreaInsets.top + g.safeAreaInsets.bottom), p = WelcomeScene.picture(whole, model.page)
        return p.middle + (model.page == .hello ? min(whole.width - 32, 560) * 0.16 + 26 : p.side * 0.54) - g.safeAreaInsets.top
    }
    private func move(_ f: () -> Void) { turned += 1; withAnimation(spring, f) }
    private var spring: Animation { still ? .easeInOut(duration: 0.25) : .spring(duration: 0.55, bounce: 0.15) }

    /// Turned on at the Mac, a machine shows up here by itself.
    private func look() async {
        guard model.page == .machines else { return }
        while !Task.isCancelled {
            await model.fleet.look()
            guard model.open.isEmpty else { return }
            try? await Task.sleep(for: .seconds(4))
        }
    }

    // MARK: Words

    private var words: some View {
        VStack(spacing: 0) {
            switch model.page {
            case .hello:
                page(nil, "Your computers’ terminals, on this device. They keep running when you leave.")
            case .connect: connect
            case .machines: machines
            case .ready:
                page("Ready", model.hasMachines ? "Your sessions are in one list." : "Add a computer when you want to.")
                rows {
                    Label("Sessions that wait for you come first.", systemImage: "exclamationmark.bubble")
                    Label(width == .compact ? "Swipe sideways for the next terminal." : "Splits are shown side by side.", systemImage: width == .compact ? "hand.draw" : "rectangle.split.2x1")
                    Label("Touch the name above a terminal for all it can do.", systemImage: "hand.tap")
                }
            }
        }
    }

    @ViewBuilder private var connect: some View {
        switch tailnet.phase {
        case .running: page("You’re Signed In", "As \(tailnet.status.me?.login ?? "")")
        case .approval: page("Waiting for Approval", "Someone who manages your tailnet has to let this device in. It connects by itself then.")
        case .waiting where tailnet.pageClosed: page("Not Signed In Yet", "The page was closed before it was done.")
        case .starting, .waiting: page("Sign In on the Page", "It closes by itself when you are done.")
        case .off, .expired:
            page("Connect Your Computers", "Tailscale links your devices privately, wherever they are. Sign in, and your computers show up here.")
            if tailnet.offline { note("This device is offline.") } else if let p = tailnet.problem { note(p) }
        }
    }

    @ViewBuilder private var machines: some View {
        if !model.open.isEmpty {
            page("Your Computers", "These are open to this device.")
            rows {
                ForEach(model.open, id: \.name) { m in
                    let on = model.wanted.contains(m)
                    Button { withAnimation(spring) { model.toggle(m) } } label: {
                        HStack {
                            Text(m.name)
                            Spacer()
                            Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? .primary : .secondary).contentTransition(.symbolEffect(.replace))
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        } else if model.fleet.found.contains(where: \.open) {
            page("Your Computers", "All that are open to this device are added.")
        } else {
            page("Open Your Computer", "None is open to this device yet. Turn it on there, and it shows up here.")
            rows {
                VStack(alignment: .leading, spacing: 2) {
                    Text("On a Mac")
                    Text("In Conterm X, Settings › Machines › Open to my devices").font(.subheadline).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("On Linux")
                    Text("cx tailscale on").font(.subheadline.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        }
    }

    private func note(_ s: String) -> some View { Text(s).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 16) }

    /// Without a title it is the name's page.
    private func page(_ title: LocalizedStringKey?, _ text: LocalizedStringKey) -> some View {
        VStack(spacing: 12) {
            Group { if let title { Text(title).font(.largeTitle.bold()) } else { Color.clear.frame(width: 200, height: 1).accessibilityElement().accessibilityLabel("Conterm X") } }
                .accessibilityAddTraits(.isHeader).accessibilityFocused($titled)
                .modifier(Entrance(order: title == nil ? 6 : 0, shown: shown))
            Text(text).foregroundStyle(.primary.opacity(0.78)).modifier(Entrance(order: title == nil ? 8 : 1, shown: shown))
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .transition(turning)
    }
    private var turning: AnyTransition { still ? .opacity : .asymmetric(insertion: .init(.blurReplace(.downUp)), removal: .init(.blurReplace(.upUp))) }

    private func rows(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            Group(subviews: content()) { all in
                ForEach(all) { row in
                    row.frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 11)
                    if row.id != all.last?.id { Divider().padding(.leading, 18) }
                }
            }
        }
        .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
        .padding(.top, 24)
        .transition(turning)
    }

    // MARK: Glass

    private var top: some View {
        GlassEffectContainer {
            HStack {
                if model.page != .hello {
                    Button("Back", systemImage: "chevron.backward") { move { model.back() } }.labelStyle(.iconOnly)
                        .buttonStyle(.glass).buttonBorderShape(.circle).glassEffectID("back", in: glass)
                }
                Spacer()
                if model.page != .ready { Button("Skip") { model.skip() }.buttonStyle(.glass).glassEffectID("skip", in: glass) }
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 16).padding(.top, 4)
    }

    /// One button all the way, that changes what it says.
    private struct Main { var title: LocalizedStringKey, marked = false, enabled = true, act: () -> Void }
    private var main: Main {
        switch model.page {
        case .hello: .init(title: "Continue") { move { model.next() } }
        case .connect:
            switch tailnet.phase {
            case .running, .approval: .init(title: "Continue") { move { model.next() } }
            case .waiting: .init(title: "Open the Page Again") { tailnet.showAgain() }
            case .starting: .init(title: "Sign in with Tailscale", marked: true, enabled: false) {}
            case .off, .expired: .init(title: "Sign in with Tailscale", marked: true, enabled: !tailnet.offline) { withAnimation(spring) { tailnet.signIn() } }
            }
        case .machines:
            .init(title: model.wanted.isEmpty ? "Continue" : model.wanted.count == 1 ? "Add 1 Computer" : "Add \(model.wanted.count) Computers") { move { model.next() } }
        case .ready: .init(title: "Start") { model.next() }
        }
    }
    private var second: (LocalizedStringKey, () -> Void)? {
        guard model.page == .connect else { return nil }
        return switch tailnet.phase {
        case .off, .expired: ("Use SSH Instead", { byHand = true })
        case .starting, .waiting: ("Cancel", { Task { await tailnet.cancel() } })
        case .running, .approval: nil
        }
    }

    private var buttons: some View {
        let main = main
        return VStack(spacing: 14) {
            GlassEffectContainer(spacing: 6) {
                VStack(spacing: 10) {
                    Button(action: main.act) {
                        HStack(spacing: 8) {
                            if main.marked { TailscaleMark().transition(.scale.combined(with: .opacity)) }
                            Text(main.title).contentTransition(.interpolate)
                        }
                    }
                    .buttonStyle(Inked()).keyboardShortcut(.defaultAction).disabled(!main.enabled)
                    if let second {
                        Button(action: second.1) { Text(second.0).font(.body.weight(.medium)).contentTransition(.interpolate).frame(maxWidth: .infinity).frame(height: 52).contentShape(.capsule) }
                            .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .capsule).glassEffectID("second", in: glass)
                            .transition(still ? .opacity : .move(edge: .top).combined(with: .opacity))
                    }
                }
            }
            HStack(spacing: 7) {
                ForEach(Welcome.Page.allCases, id: \.self) { p in
                    Capsule().fill(.primary.opacity(p == model.page ? 1 : 0.25)).frame(width: p == model.page ? 20 : 7, height: 7)
                }
            }
            .accessibilityElement().accessibilityLabel("Page \(model.page.rawValue + 1) of \(Welcome.Page.allCases.count)")
        }
        .frame(maxWidth: 420).padding(.horizontal, 24).padding(.bottom, 12)
        .modifier(Entrance(order: 11, shown: shown))
        .animation(spring, value: tailnet.phase)
    }
}

/// One after the other, on the first page.
private struct Entrance: ViewModifier {
    let order: Int
    let shown: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0).blur(radius: shown || still ? 0 : 8).offset(y: shown || still ? 0 : 18)
            .animation(still ? .easeIn(duration: 0.3) : .spring(duration: 0.7, bounce: 0.15).delay(0.1 * Double(order)), value: shown)
    }
}

/// On the button that signs in: the mark, then the words.
struct SignInLabel: View {
    var body: some View {
        HStack(spacing: 8) { TailscaleMark(); Text("Sign in with Tailscale") }
    }
}

/// Tailscale's mark in one colour, that of the text around it.
struct TailscaleMark: View {
    @ScaledMetric private var side: CGFloat
    init(size: CGFloat = 16) { _side = ScaledMetric(wrappedValue: size) }
    var body: some View {
        ZStack {
            Dots(strong: false).opacity(0.3)
            Dots(strong: true)
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
    struct Dots: Shape {
        let strong: Bool
        static func isStrong(_ row: Int, _ column: Int) -> Bool { row == 1 || (row == 2 && column == 1) }
        func path(in r: CGRect) -> Path {
            var p = Path()
            // A dot is as wide as three of the parts, a gap as one and a half.
            let u = min(r.width, r.height) / 12
            for row in 0..<3 { for column in 0..<3 where Self.isStrong(row, column) == strong {
                p.addEllipse(in: .init(x: r.minX + Double(column) * 4.5 * u, y: r.minY + Double(row) * 4.5 * u, width: 3 * u, height: 3 * u))
            } }
            return p
        }
    }
}
struct TailscaleTitle: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey = "Tailscale") { self.text = text }
    var body: some View { HStack(spacing: 6) { TailscaleMark(size: 14); Text(text) } }
}
