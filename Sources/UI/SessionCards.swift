import SwiftUI

/// What a session has to say, for its card.
@MainActor
struct Said {
    let item: Fleet.Item
    let model: MachineModel?
    let showsMachine: Bool

    private var panes: [Cx.PaneInfo] {
        let order = model?.tabs[item.session.id].map { $0.flatMap(\.tree.panes) } ?? item.session.panes
        return order.compactMap { model?.panes[$0] }
    }
    var name: String { Program.name(of: item.session, panes) }
    /// The one that speaks for the session: who waits, then who works.
    var first: Cx.PaneInfo? { panes.first { $0.agent == item.session.agent && $0.agent != nil } ?? panes.first { $0.running == true } ?? panes.first }
    /// Each of its terminals, when there are several.
    var others: [Cx.PaneInfo] { panes.count > 1 ? panes : [] }
    var isWorking: Bool { Fleet.Group(item.session.agent) == .working }
    var changed: Double? { panes.compactMap(\.changed).max() }
    private var failed: Bool { panes.contains { $0.running != true && ($0.exitCode ?? 0) != 0 } }
    /// A failed command first, then what was printed last. An older server
    /// doesn't say, and the command stands in for it. An agent's last line is
    /// its own status bar, which says nothing.
    var last: Text? {
        if item.session.agent != nil, !failed { return nil }
        let speaks = panes.first { $0.agent?.phase == .attention } ?? panes.max { ($0.changed ?? 0) < ($1.changed ?? 0) }
        if !failed, let l = speaks?.line, !l.isEmpty { return Text(l) }
        guard let p = panes.first(where: { $0.running == true }) ?? panes.first, let c = p.command, !c.isEmpty else { return nil }
        guard p.running != true, let code = p.exitCode, code != 0 else { return Text(c) }
        return Text("\(Text(Image(systemName: "xmark.circle.fill")).foregroundStyle(.red).accessibilityLabel("Failed")) \(c)")
    }
    /// Where the terminal is that it goes by, unless its name says so already.
    var place: String? {
        var parts: [String] = []
        if let p = SessionLayout.folder(first?.cwd ?? item.session.cwd), p.localizedCaseInsensitiveCompare(name) != .orderedSame { parts.append(p) }
        if showsMachine, let model { parts.append(model.machine.name) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    static func age(_ s: Double) -> String {
        Duration.seconds(s).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 1))
    }
}

private struct Age: View {
    let since: Double?
    var body: some View {
        if let since {
            TimelineView(.everyMinute) { now in
                let age = now.date.timeIntervalSince1970 - since
                // The first minute goes without saying.
                Text(age < 60 ? "" : Said.age(age)).contentTransition(.numericText())
            }
            .font(.footnote.monospacedDigit()).foregroundStyle(Color.detail)
        }
    }
}

struct SessionRow: View {
    let said: Said

    var body: some View {
        HStack(spacing: Grid.gap) {
            PaneMark(info: said.first).foregroundStyle(Color.text)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(said.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.text).contentTransition(.opacity)
                    Spacer(minLength: 0)
                    if said.isWorking { Working().font(.system(size: 15, weight: .bold)).foregroundStyle(Color.detail) } else { Age(since: said.changed) }
                }
                if let p = said.place { Text(p).font(.footnote).foregroundStyle(Color.detail) }
                if let l = said.last { l.font(.caption.monospaced()).foregroundStyle(Color.detail).contentTransition(.opacity) }
            }
            .lineLimit(1)
        }
        .padding(.horizontal, Grid.pad).padding(.vertical, 10)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// The terminals of a session, to go to one of them at once.
struct TerminalChips: View {
    let panes: [Cx.PaneInfo]
    let open: (String) -> Void
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(panes, id: \.id) { p in
                    Button { open(p.id) } label: {
                        HStack(spacing: 5) {
                            PaneMark(info: p, isSmall: true)
                            Text(Program.title(p) ?? String(localized: "Terminal")).font(.caption.weight(.medium)).lineLimit(1).frame(maxWidth: 130).fixedSize()
                        }
                        .foregroundStyle(Color.text)
                        .padding(.leading, 7).padding(.trailing, 11).frame(height: 30)
                        .background(Color.text.opacity(0.09), in: .capsule)
                        // Easier to hit than it looks.
                        .padding(.vertical, 5).contentShape(.rect)
                    }
                    .buttonStyle(Pressed())
                }
            }
            .padding(.leading, Grid.pad + Grid.icon + Grid.gap).padding(.trailing, Grid.pad)
        }
        .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
        .padding(.top, -6).padding(.bottom, 5)
    }
}

/// The user's computers, one touch apart, at the top of the list.
struct MachineStrip: View {
    let fleet: Fleet
    @Binding var only: UUID?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if fleet.machines.count > 1 { chip("All", isOn: only == nil) { only = nil } mark: { EmptyView() } }
                ForEach(fleet.machines) { m in
                    chip(LocalizedStringKey(m.machine.name), isOn: only == m.id || fleet.machines.count == 1) { only = m.id } mark: {
                        switch m.state {
                        case .ready: Image(systemName: "desktopcomputer")
                        case .connecting: DotMark(size: 16, form: .connecting)
                        case .lost: Image(systemName: "exclamationmark.triangle")
                        }
                    }
                }
            }
            .padding(.leading, Grid.margin).padding(.trailing, 8)
        }
        .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
        .frame(height: 44)
        .sensoryFeedback(.selection, trigger: only)
    }

    private func chip(_ name: LocalizedStringKey, isOn: Bool, _ f: @escaping () -> Void, @ViewBuilder mark: () -> some View) -> some View {
        let mark = mark()
        return Button { withAnimation(still ? nil : .snappy, f) } label: {
            HStack(spacing: 6) { mark.font(.footnote); Text(name).font(.subheadline.weight(.medium)).lineLimit(1) }
                .foregroundStyle(isOn ? Color(uiColor: .terminal) : Color.text)
                .padding(.horizontal, 14).frame(height: 36)
                .background(Color.text.opacity(isOn ? 0.95 : 0.09), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(Pressed()).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Something about the whole list, in the shape of its rows.
struct Notice<Mark: View, Action: View>: View {
    let title: String
    var detail: String?
    let mark: Mark
    let action: Action
    init(_ title: String, detail: String? = nil, @ViewBuilder mark: () -> Mark, @ViewBuilder action: () -> Action = { EmptyView() }) {
        self.title = title; self.detail = detail; self.mark = mark(); self.action = action()
    }
    var body: some View {
        HStack(spacing: Grid.gap) {
            mark.font(.system(size: 17, weight: .medium)).foregroundStyle(Color.detail).frame(width: Grid.icon, height: Grid.icon)
            VStack(alignment: .leading, spacing: Grid.line) {
                Text(title).font(.headline).foregroundStyle(Color.text)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(Color.detail).contentTransition(.opacity) }
            }
            Spacer(minLength: 0)
            action.buttonStyle(Small())
        }
        .padding(.horizontal, Grid.pad).padding(.vertical, 14)
        .modifier(Card())
    }
}

/// A button inside a card.
struct Small: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize().foregroundStyle(Color.text)
            .padding(.horizontal, 14).frame(height: 34).background(Color.text.opacity(0.12), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.93 : 1).animation(.spring(duration: 0.3, bounce: 0.4), value: configuration.isPressed)
    }
}

struct TailnetNotice: View {
    let tailnet: Tailnet
    var body: some View {
        if tailnet.phase == .approval {
            Notice("Waiting for Approval", detail: "Someone has to let this device into your tailnet.") { DotMark(form: .connecting) }
        } else {
            Notice("Signed Out of Tailscale", detail: "Your machines are back when you sign in.") { TailscaleMark() } action: { Button("Sign In") { tailnet.signIn() } }
        }
    }
}

/// A machine that can't be asked, or hasn't answered yet.
struct MachineNotice: View {
    let model: MachineModel
    @State private var explains = false
    private var why: String? { if case .lost(let w) = model.state { w } else { nil } }
    var body: some View {
        let shut = why == TCPLink.shut.errorDescription
        Notice(model.machine.name, detail: shut ? String(localized: "Access is off") : why ?? String(localized: "Connecting")) {
            if why == nil { DotMark(form: .connecting) } else { Image(systemName: "exclamationmark.triangle") }
        } action: {
            if shut { Button("Turn On…") { explains = true } }
            else if why != nil { Button("Retry") { model.retry() } }
        }
        .alert("Open \(model.machine.name) to This Device", isPresented: $explains) {
            Button("Try Again") { model.retry() }
            Button("Close", role: .cancel) {}
        } message: { Text(OfferedMachines.how) }
    }
}
