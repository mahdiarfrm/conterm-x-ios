import SwiftUI

/// What a session has to say, for its card.
@MainActor
struct Said {
    let item: Fleet.Item
    let model: MachineModel?
    let showsMachine: Bool

    private var panes: [Cx.PaneInfo] { item.session.panes.compactMap { model?.panes[$0] } }
    var name: String { item.session.name.isEmpty ? String(localized: "Session") : item.session.name }
    var changed: Double? { panes.compactMap(\.changed).max() }
    private var failed: Bool { panes.contains { $0.running != true && ($0.exitCode ?? 0) != 0 } }
    /// A failed command first, then what was printed last. An older server
    /// doesn't say, and the command stands in for it.
    var last: Text? {
        let speaks = panes.first { $0.agent?.phase == .attention } ?? panes.max { ($0.changed ?? 0) < ($1.changed ?? 0) }
        if !failed, let l = speaks?.line, !l.isEmpty { return Text(l) }
        guard let p = panes.first(where: { $0.running == true }) ?? panes.first, let c = p.command, !c.isEmpty else { return nil }
        guard p.running != true, let code = p.exitCode, code != 0 else { return Text(c) }
        return Text("\(Text(Image(systemName: "xmark.circle.fill")).foregroundStyle(.red).accessibilityLabel("Failed")) \(c)")
    }
    /// Where it is, unless its name says so already.
    var place: String? {
        var parts: [String] = []
        if let p = SessionLayout.folder(panes.first?.cwd ?? item.session.cwd), p.localizedCaseInsensitiveCompare(name) != .orderedSame { parts.append(p) }
        if showsMachine, let model { parts.append(model.machine.name) }
        if item.session.panes.count > 1 { parts.append(String(localized: "\(item.session.panes.count) terminals")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    static func age(_ s: Double) -> String {
        Duration.seconds(s).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 1))
    }
}

private struct Age: View {
    let since: Double?
    /// Follows something on its line.
    var leads = false
    var body: some View {
        if let since {
            TimelineView(.everyMinute) { now in
                let age = now.date.timeIntervalSince1970 - since
                // The first minute goes without saying.
                Text(age < 60 ? "" : (leads ? "· " : "") + Said.age(age)).contentTransition(.numericText())
            }
            .font(.footnote.monospacedDigit()).foregroundStyle(Color.detail)
        }
    }
}

struct SessionRow: View {
    let said: Said

    var body: some View {
        HStack(alignment: .top, spacing: Grid.gap) {
            // As high as the title, which it belongs to.
            StateMark(group: .init(said.item.session.agent)).frame(height: 22)
            VStack(alignment: .leading, spacing: Grid.line) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(said.name).font(.headline).foregroundStyle(Color.text)
                    Spacer(minLength: 0)
                    Age(since: said.changed)
                }
                if let p = said.place { Text(p).font(.subheadline).foregroundStyle(Color.detail) }
                if let l = said.last { l.font(.footnote.monospaced()).foregroundStyle(Color.detail).contentTransition(.opacity) }
            }
            .lineLimit(1)
        }
        .padding(.horizontal, Grid.pad).padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }
}

/// The agent at work, beside the sphere it turns.
struct HeroCard: View {
    let said: Said

    var body: some View {
        HStack(spacing: Grid.pad) {
            VStack(alignment: .leading, spacing: Grid.line) {
                HStack(spacing: 5) {
                    if let tool = said.item.session.agent?.tool { Text(tool).font(.footnote.weight(.semibold)).foregroundStyle(Color.detail) }
                    Age(since: said.changed, leads: true)
                }
                Text(said.name).font(.title2.weight(.semibold)).foregroundStyle(Color.text)
                if let p = said.place { Text(p).font(.subheadline).foregroundStyle(Color.detail) }
                Spacer(minLength: 8)
                if let l = said.last { l.font(.footnote.monospaced()).foregroundStyle(Color.detail).contentTransition(.opacity) }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            DotMark(size: 96, form: .sphere).frame(maxHeight: .infinity)
        }
        .frame(minHeight: 104).fixedSize(horizontal: false, vertical: true)
        .padding(Grid.pad)
        .accessibilityElement(children: .combine)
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
            DotMark(form: why == nil ? .connecting : .lost)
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
