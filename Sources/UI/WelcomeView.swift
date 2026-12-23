import AVFoundation
import SwiftUI

struct WelcomeView: View {
    @State private var model: Welcome
    let done: () -> Void
    @State private var byHand = false
    @State private var leaving = false
    @State private var turned = 0
    @State private var isBack = false
    /// The camera may be used; nil until that is known.
    @State private var camera: Bool?
    /// It read a code, but not one of ours.
    @State private var other = false
    @Namespace private var glass
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.openURL) private var openURL
    @AccessibilityFocusState private var titled: Bool

    init(_ model: Welcome, done: @escaping () -> Void) { _model = State(initialValue: model); self.done = done }
    private var tailnet: Tailnet { model.tailnet }
    private var fleet: Fleet { model.fleet }
    private var busy: Bool { tailnet.phase == .starting || (tailnet.phase == .waiting && !tailnet.pageClosed) }

    private var stage: some View {
        GeometryReader { g in
            let safe = g.safeAreaInsets
            let plan = WelcomePlan(.init(width: g.size.width + safe.leading + safe.trailing, height: g.size.height + safe.top + safe.bottom), safe: safe)
            ZStack(alignment: .topTrailing) {
                WelcomeScene(page: model.page, form: form, isBack: isBack, plan: plan, leaving: leaving, read: reader).ignoresSafeArea()
                VStack(spacing: 0) {
                    ScrollView {
                        ZStack(alignment: .top) { words }.frame(maxWidth: .infinity).padding(.bottom, Grid.pad)
                    }
                    .scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden)
                    .scrollEdgeEffectStyle(.soft, for: .bottom)
                    buttons(plan).offset(y: leaving && !still ? 60 : 0)
                }
                .opacity(leaving ? 0 : 1)
                .frame(width: plan.column)
                .padding(.top, plan.words)
                .padding(.trailing, plan.isWide ? Grid.margin : (g.size.width - plan.column) / 2)
                top.opacity(leaving ? 0 : 1)
            }
        }
    }

    var body: some View {
        following
            .task(id: "\(model.page) \(model.fleet.asked)") { await look() }
            .sheet(isPresented: $byHand) { MachineEditor(machine: nil, fleet: model.fleet, ssh: true) { move { model.added() } } }
            .sensoryFeedback(.selection, trigger: turned)
            .sensoryFeedback(.success, trigger: tailnet.phase == .running) { _, now in now }
            .sensoryFeedback(.success, trigger: model.scanned != nil) { _, now in now }
            .accessibilityAction(.escape) { model.skip() }
    }

    private var following: some View {
        stage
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
        .sheet(item: $pairing) { PairView(link: $0, fleet: fleet, asks: false) { id in move { model.paired(id) } } }
        .onChange(of: model.scannedMachine?.state == .ready) { _, now in if now, model.page == .connect { move { model.reached() } } }
        #if DEBUG
        .task {
            for await step in Staging.steps() {
                switch step {
                case "next": move { model.next() }
                case "previous": move(back: true) { model.back() }
                case "scan": scan()
                case "read": read(MachineLink(name: "Studio", host: "studio.example", port: TCPLink.port).text)
                default: break
                }
            }
        }
        #endif
        .task(id: model.isScanning) {
            guard model.isScanning else { return }
            other = false
            #if DEBUG
            if Staging.isStaged { camera = true; return }
            #endif
            camera = AVCaptureDevice.default(for: .video) == nil ? false : await AVCaptureDevice.requestAccess(for: .video)
        }
    }

    @State private var pairing: PairLink?

    /// What the thread does on this page.
    private var form: Filament.Form {
        if model.isScanning { return .frame }
        switch model.page {
        case .hello: return .name
        case .connect: return tailnet.phase == .running ? .joined : busy || tailnet.phase == .approval ? .reaching : .apart
        case .machines:
            if !model.open.isEmpty { return .fan(model.open.prefix(Filament.strands).map(model.wanted.contains)) }
            let here = fleet.machines.count
            return here > 0 ? .fan(.init(repeating: true, count: min(here, Filament.strands))) : .searching
        case .ready: return .prompt
        }
    }
    private func move(back: Bool = false, _ f: () -> Void) { turned += 1; isBack = back; withAnimation(spring, f) }
    private func scan() { move { model.isScanning = true } }
    private var reader: ((String) -> Void)? {
        guard camera == true else { return nil }
        return { read($0) }
    }
    private func read(_ text: String) {
        if let l = PairLink(text) { move { model.isScanning = false }; pairing = l; return }
        guard let l = MachineLink(text) else { withAnimation(spring) { other = true }; return }
        move { model.read(l) }
    }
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

    @ViewBuilder private var words: some View {
        if model.isScanning { scanner } else {
            switch model.page {
            case .hello: page(nil, "Your computers’ terminals, on this device. They keep running when you leave.")
            case .connect: connect
            case .machines: machines
            case .ready:
                page("Ready", model.hasMachines ? "Your sessions are in one list." : "Add a computer when you want to.") {
                    VStack(spacing: 14) {
                        tip("\(strong("Swipe")) sideways for the next terminal", 2)
                        tip("\(strong("Tap")) a line to put the cursor there", 3)
                        tip("\(strong("Touch")) a terminal’s name for all it can do", 4)
                    }
                    .padding(.top, 36)
                }
            }
        }
    }
    private func strong(_ s: LocalizedStringKey) -> Text { Text(s).fontWeight(.semibold).foregroundStyle(Color.text) }
    private func tip(_ text: LocalizedStringKey, _ order: Int) -> some View {
        Text(text).font(.subheadline).foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true).modifier(Entrance(order: order, isBack: isBack))
    }

    @ViewBuilder private var scanner: some View {
        if camera == false {
            page("The Camera Is Off", "Allow it in Settings, or go back and sign in: your computers show up by themselves.")
        } else {
            page("Scan the Code", other ? "That isn’t a code from Conterm X." : "On a Mac it is in Conterm X, under Settings › Machines › Add to iPhone. On Linux, run “cx tailscale qr”.")
        }
    }

    @ViewBuilder private var connect: some View {
        switch tailnet.phase {
        case .running: page("You’re Signed In", "As \(tailnet.status.me?.login ?? "")")
        case .approval: page("Waiting for Approval", "Someone who manages your tailnet has to let this device in. It connects by itself then.")
        case .waiting where tailnet.pageClosed: page("Not Signed In Yet", "The page was closed before it was done.")
        case .starting, .waiting: page("Sign In on the Page", "It closes by itself when you are done.")
        case .off where model.scannedMachine != nil, .expired where model.scannedMachine != nil:
            page("One More Step", "Sign in to Tailscale, and this device can reach \(model.scannedMachine?.machine.name ?? "").")
        case .off, .expired:
            page("Connect Your Computers", "Tailscale links your devices privately, wherever they are. Sign in, and your computers show up here.")
            if tailnet.offline { note("This device is offline.") } else if let p = tailnet.problem { note(p) }
        }
    }

    @ViewBuilder private var machines: some View {
        if !model.open.isEmpty {
            page("Your Computers", "These are open to this device.") {
                rows {
                    ForEach(model.open, id: \.name) { m in
                        let on = model.wanted.contains(m)
                        Button { turned += 1; withAnimation(spring) { model.toggle(m) } } label: {
                            HStack {
                                Text(m.name).foregroundStyle(on ? Color.text : Color.detail)
                                Spacer()
                                Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Color.text : Color.detail).contentTransition(.symbolEffect(.replace))
                            }
                            .frame(minHeight: 32).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        } else if fleet.found.contains(where: \.open) {
            page("Your Computers", "All that are open to this device are added.")
        } else {
            page("Open Your Computer", "None is open to this device yet. Turn it on there, and it shows up here.") {
                rows {
                    how("On a Mac", Text("In Conterm X, Settings › Machines › Open to my devices"))
                    how("On Linux", Text("cx tailscale on").font(.subheadline.monospaced()))
                }
            }
        }
    }
    private func how(_ place: LocalizedStringKey, _ what: Text) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(place).font(.subheadline.weight(.semibold))
            what.font(.subheadline).foregroundStyle(Color.detail).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func note(_ s: String) -> some View { Text(s).font(.subheadline).foregroundStyle(Color.detail).multilineTextAlignment(.center).padding(.top, 104) }

    /// Without a title it is the name's page, which the scene shows.
    private func page(_ title: LocalizedStringKey?, _ text: LocalizedStringKey, @ViewBuilder more: () -> some View = { EmptyView() }) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                Group { if let title { Text(title).font(.title.bold()) } else { Color.clear.frame(height: 1).accessibilityElement().accessibilityLabel("Conterm X") } }
                    .accessibilityAddTraits(.isHeader).accessibilityFocused($titled)
                    .modifier(Entrance(order: 0, isBack: isBack))
                Text(text).foregroundStyle(.primary.opacity(0.78)).contentTransition(.opacity).modifier(Entrance(order: title == nil ? 8 : 1, isBack: isBack))
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            more()
        }
        .frame(maxWidth: .infinity)
        // What comes in does so line by line; what goes makes room at once.
        .transition(.asymmetric(insertion: .identity, removal: still ? .opacity : .modifier(active: Leaving(by: isBack ? 28 : -28), identity: Leaving(by: 0)).animation(.easeIn(duration: 0.16))))
    }

    private func rows(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            Group(subviews: content()) { all in
                ForEach(Array(all.enumerated()), id: \.element.id) { i, row in
                    VStack(spacing: 0) {
                        if i > 0 { Rectangle().fill(.primary.opacity(0.12)).frame(height: 0.5) }
                        row.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 13)
                    }
                    .modifier(Entrance(order: 2 + i, isBack: isBack))
                }
            }
        }
        .padding(.top, 20)
    }

    // MARK: Glass

    private var top: some View {
        GlassEffectContainer {
            HStack {
                if model.page != .hello || model.isScanning {
                    Button("Back", systemImage: "chevron.backward") { move(back: true) { model.back() } }.labelStyle(.iconOnly)
                        .buttonStyle(.glass).buttonBorderShape(.circle).glassEffectID("back", in: glass)
                }
                Spacer()
                if model.page != .ready, !model.isScanning { Button("Skip") { model.skip() }.buttonStyle(.glass).glassEffectID("skip", in: glass) }
            }
            .controlSize(.large)
        }
        .padding(.horizontal, Grid.margin).padding(.top, 4)
    }

    /// One button all the way, that changes what it says.
    private struct Main { var title: LocalizedStringKey, marked = false, enabled = true, act: () -> Void }
    private var main: Main? {
        if model.isScanning {
            return camera == false ? .init(title: "Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } } : nil
        }
        return switch model.page {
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
    /// What else there is to do, side by side.
    private struct Other: Identifiable { let id: String, title: LocalizedStringKey, act: () -> Void }
    private var others: [Other] {
        if model.isScanning { return [.init(id: "cancel", title: "Cancel") { move(back: true) { model.isScanning = false } }] }
        let scanning = Other(id: "scan", title: "Scan a Code", act: scan)
        switch model.page {
        case .connect:
            return switch tailnet.phase {
            case .off, .expired: model.scannedMachine == nil ? [scanning, .init(id: "ssh", title: "Use SSH") { byHand = true }] : []
            case .starting, .waiting: [.init(id: "cancel", title: "Cancel") { Task { await tailnet.cancel() } }]
            case .running, .approval: []
            }
        case .machines: return model.open.isEmpty ? [scanning] : []
        case .hello, .ready: return []
        }
    }

    private func buttons(_ plan: WelcomePlan) -> some View {
        let main = main, others = others
        return VStack(spacing: 14) {
            GlassEffectContainer(spacing: 6) {
                VStack(spacing: 10) {
                    if let main {
                        Button(action: main.act) {
                            HStack(spacing: 8) {
                                if main.marked { TailscaleMark().transition(.scale.combined(with: .opacity)) }
                                Text(main.title).contentTransition(.interpolate)
                            }
                        }
                        .buttonStyle(Inked()).keyboardShortcut(.defaultAction).disabled(!main.enabled)
                        .transition(still ? .opacity : .modifier(active: Away(isAway: true), identity: Away(isAway: false)))
                    } else {
                        Color.clear.frame(height: 52)
                    }
                    if !others.isEmpty {
                        HStack(spacing: 10) {
                            ForEach(others) { o in
                                Button(action: o.act) { Text(o.title).font(.body.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity).frame(height: 52).contentShape(.capsule) }
                                    .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .capsule).glassEffectID(o.id, in: glass)
                            }
                        }
                        .transition(still ? .opacity : .move(edge: .top).combined(with: .opacity))
                    } else if !plan.isWide {
                        // Keeps the main button where it is on every page.
                        Color.clear.frame(height: 52)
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
        .modifier(OverHome(gap: 12))
        .modifier(Entrance(order: 11, isBack: nil))
        .animation(spring, value: tailnet.phase)
    }
}

/// One after the other, from the side the page comes from; nil is from below.
private struct Entrance: ViewModifier {
    let order: Int
    let isBack: Bool?
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        let there = shown || still
        content
            .opacity(shown ? 1 : 0).blur(radius: there ? 0 : 6)
            .offset(x: there ? 0 : isBack.map { $0 ? -26 : 26 } ?? 0, y: there || isBack != nil ? 0 : 18)
            .onAppear {
                withAnimation(still ? .easeIn(duration: 0.3) : .spring(duration: 0.65, bounce: 0.12).delay(0.08 + 0.07 * Double(order))) { shown = true }
            }
    }
}
private struct Leaving: ViewModifier {
    let by: Double
    func body(content: Content) -> some View { content.opacity(by == 0 ? 1 : 0).blur(radius: by == 0 ? 0 : 6).offset(x: by) }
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
    var body: some View { HStack(spacing: 6) { TailscaleMark(size: 14); Text(text) }.modifier(Headed()) }
}
