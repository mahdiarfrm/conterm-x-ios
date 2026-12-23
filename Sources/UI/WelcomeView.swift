import SwiftUI

struct WelcomeView: View {
    @State private var model: Welcome
    @State private var byHand = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.horizontalSizeClass) private var width
    @AccessibilityFocusState private var titled: Bool

    init(_ model: Welcome) { _model = State(initialValue: model) }
    private var tailnet: Tailnet { model.tailnet }

    var body: some View {
        NavigationStack {
            ScrollView { content.frame(maxWidth: 460).padding(.horizontal, 24).padding(.top, 40).frame(maxWidth: .infinity) }
                .scrollBounceBehavior(.basedOnSize)
                .safeAreaInset(edge: .bottom) { buttons }
                .toolbar {
                    if model.page != .hello {
                        ToolbarItem(placement: .topBarLeading) { Button("Back", systemImage: "chevron.backward") { move { model.back() } } }
                    }
                    if model.page != .ready {
                        ToolbarItem(placement: .topBarTrailing) { Button("Skip") { model.skip() } }
                    }
                }
        }
        .onChange(of: model.isOver) { dismiss() }
        .onChange(of: tailnet.phase) { was, now in if now == .running, was != .running { move { model.signedIn() } } }
        .onChange(of: model.page) { titled = true }
        .task(id: "\(model.page) \(model.fleet.asked)") { await look() }
        .sheet(isPresented: $byHand) { MachineEditor(machine: nil, fleet: model.fleet, ssh: true) { move { model.added() } } }
        .interactiveDismissDisabled()
    }

    private func move(_ f: () -> Void) { withAnimation(still ? nil : .smooth(duration: 0.3), f) }

    /// Turned on at the Mac, a machine shows up here by itself.
    private func look() async {
        guard model.page == .machines else { return }
        while !Task.isCancelled {
            await model.fleet.look()
            guard model.open.isEmpty else { return }
            try? await Task.sleep(for: .seconds(4))
        }
    }

    // MARK: Pages

    @ViewBuilder private var content: some View {
        Group {
            switch model.page {
            case .hello:
                page("Conterm X", "The terminals of your computers, here. They keep running there, even when this device is off.") {
                    Image("Mark").resizable().frame(width: 128, height: 128).clipShape(.rect(cornerRadius: 29, style: .continuous))
                }
            case .connect: connect
            case .machines: machines
            case .ready:
                page("Ready", model.hasMachines ? "Your sessions are in one list." : "Add a computer with the plus button when you want to.") { symbol("checkmark.circle") }
                rows {
                    Label("Sessions that wait for you come first.", systemImage: "exclamationmark.bubble")
                    Label(width == .compact ? "Swipe sideways for the next terminal." : "Splits are shown side by side.", systemImage: width == .compact ? "hand.draw" : "rectangle.split.2x1")
                    Label("Ctrl, esc, tab and arrows are above the keyboard.", systemImage: "keyboard")
                }
            }
        }
        .transition(.opacity)
    }

    private var connect: some View {
        Group {
            switch tailnet.phase {
            case .running:
                page("You’re Signed In", "As \(tailnet.status.me?.login ?? "")") { mark }
            case .approval:
                page("Waiting for Approval", "Someone who manages your tailnet has to let this device in. It connects by itself then.") { mark }
            case .waiting where tailnet.pageClosed:
                page("Not Signed In Yet", "The page was closed before it was done.") { mark }
            case .starting, .waiting:
                page("Sign In on the Page", "It closes by itself when you are done.") { mark }
                ProgressView().padding(.top, 24)
            case .off, .expired:
                page("Connect Your Computers", "Tailscale links your devices privately, wherever they are. Sign in, and your computers show up here.") { mark }
                if tailnet.offline { note("This device is offline.") } else if let p = tailnet.problem { note(p) }
            }
        }
    }

    @ViewBuilder private var machines: some View {
        if !model.open.isEmpty {
            page("Your Computers", "These are open to this device.") { symbol("desktopcomputer") }
            rows {
                ForEach(model.open, id: \.name) { m in
                    let on = model.wanted.contains(m)
                    Button { model.toggle(m) } label: {
                        HStack {
                            Text(m.name)
                            Spacer()
                            Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? .primary : .secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        } else if model.fleet.found.contains(where: \.open) {
            page("Your Computers", "All that are open to this device are added.") { symbol("desktopcomputer") }
        } else {
            page("Open Your Computer", "None is open to this device yet. Turn it on there, and it shows up here.") { symbol("desktopcomputer") }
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
            HStack(spacing: 8) { ProgressView(); Text("Looking").foregroundStyle(.secondary) }.font(.subheadline).padding(.top, 20)
        }
    }

    // MARK: Parts

    private var mark: some View { TailscaleMark(size: 52).accessibilityHidden(true) }
    private func symbol(_ name: String) -> some View { Image(systemName: name).font(.system(size: 52, weight: .light)).accessibilityHidden(true) }
    private func note(_ s: String) -> some View { Text(s).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 16) }

    private func page(_ title: LocalizedStringKey, _ text: LocalizedStringKey, @ViewBuilder picture: () -> some View) -> some View {
        VStack(spacing: 12) {
            picture().frame(height: 128).padding(.bottom, 12)
            Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader).accessibilityFocused($titled)
            Text(text).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }
    /// Like a list in a form, as tall as its rows.
    private func rows(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            Group(subviews: content()) { all in
                ForEach(all) { row in
                    row.frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 10)
                    if row.id != all.last?.id { Divider().padding(.leading, 16) }
                }
            }
        }
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 24, style: .continuous))
        .padding(.top, 28)
    }

    private var buttons: some View {
        VStack(spacing: 14) {
            main.buttonStyle(.glassProminent).controlSize(.extraLarge).keyboardShortcut(.defaultAction)
            // Room is kept for it, so the main button stays where it is.
            ZStack { Color.clear.frame(height: 30); second }
            HStack(spacing: 8) {
                ForEach(Welcome.Page.allCases, id: \.self) { p in
                    Circle().fill(p == model.page ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary)).frame(width: 7, height: 7)
                }
            }
            .accessibilityElement().accessibilityLabel("Page \(model.page.rawValue + 1) of \(Welcome.Page.allCases.count)")
        }
        .frame(maxWidth: 460).padding(.horizontal, 24).padding(.bottom, 12)
    }

    private func go(_ title: LocalizedStringKey, _ f: @escaping () -> Void) -> some View {
        Button { move(f) } label: { Text(title).foregroundStyle(Color(.systemBackground)).frame(maxWidth: .infinity) }
    }
    @ViewBuilder private var main: some View {
        switch model.page {
        case .hello: go("Continue") { model.next() }
        case .connect:
            switch tailnet.phase {
            case .running, .approval: go("Continue") { model.next() }
            case .waiting: go("Open the Page Again") { tailnet.showAgain() }
            case .starting: go("Sign in with Tailscale") {}.disabled(true)
            case .off, .expired:
                Button { tailnet.signIn() } label: { SignInLabel() }.disabled(tailnet.offline)
            }
        case .machines: go(model.wanted.isEmpty ? "Continue" : model.wanted.count == 1 ? "Add 1 Computer" : "Add \(model.wanted.count) Computers") { model.next() }
        case .ready: go("Start") { model.next() }
        }
    }
    @ViewBuilder private var second: some View {
        if model.page == .connect {
            switch tailnet.phase {
            case .off, .expired: Button("Use SSH Instead") { byHand = true }
            case .starting, .waiting: Button("Cancel") { Task { await tailnet.cancel() } }
            case .running, .approval: EmptyView()
            }
        }
    }
}

/// On the button that signs in: the mark, then the words.
struct SignInLabel: View {
    var body: some View {
        HStack(spacing: 8) { TailscaleMark(); Text("Sign in with Tailscale") }
            .foregroundStyle(Color(.systemBackground)).frame(maxWidth: .infinity)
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
