import SwiftUI

struct RootView: View {
    let app: Ghostty.App
    @State private var fleet = Fleet.shared
    @State private var selected: SessionRef?
    @State private var welcome: Welcome?
    @State private var columns = NavigationSplitViewVisibility.automatic
    /// The one on the screen of a phone, which stays while it closes.
    @State private var opened: Opened?
    @State private var full = false
    @State private var rows = RowFrames()
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var still

    private struct Opened: Equatable { var ref: SessionRef, row: CGRect? }

    // MARK: A phone

    /// The row grows into the terminal and shrinks back into its place. Not
    /// the system's zoom: that one closes on a pull down, which here scrolls.
    private var narrow: some View {
        ZStack {
            NavigationStack { HomeView(fleet: fleet, selected: $selected) }
                .scaleEffect(full && !still ? 0.94 : 1)
                .accessibilityHidden(full)
            if let opened, let m = fleet[opened.ref.machine] {
                SessionView(ref: opened.ref, machine: m, app: app, fleet: fleet, selected: $selected) { selected = nil }
                    .modifier(Growing(row: opened.row, open: full ? 1 : 0, still: still))
                    .id(opened.ref)
            }
        }
        .environment(rows)
        .onChange(of: selected, initial: true) { _, now in now.map(open) ?? close() }
    }
    private var spring: Animation { still ? .easeInOut(duration: 0.25) : .spring(duration: 0.46, bounce: 0.12) }
    private func open(_ ref: SessionRef) {
        guard opened?.ref != ref else { return withAnimation(spring) { full = true } }
        opened = .init(ref: ref, row: rows[ref])
        full = false
        // Placed in its row first, then it grows.
        Task { withAnimation(spring) { full = true } }
    }
    private func close() {
        guard let o = opened else { return }
        opened?.row = rows[o.ref]
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        withAnimation(spring, completionCriteria: .logicallyComplete) { full = false } completion: { if !full, selected == nil { opened = nil } }
    }

    // MARK: A wide screen

    private var wide: some View {
        NavigationSplitView(columnVisibility: $columns) {
            HomeView(fleet: fleet, selected: $selected)
                .navigationSplitViewColumnWidth(min: 300, ideal: 340)
        } detail: {
            if let selected, let m = fleet[selected.machine] {
                SessionView(ref: selected, machine: m, app: app, fleet: fleet, selected: $selected, showsBack: columns == .detailOnly) {
                    withAnimation(still ? nil : .smooth) { columns = columns == .detailOnly ? .all : .detailOnly }
                }
                .id(selected)
            } else {
                ContentUnavailableView { Label { Text("No Session Open") } icon: { DotSphere(size: 120).padding(.bottom, 8) } } description: { Text("Choose one from the list.") }
                    .background(Color(uiColor: .terminal).ignoresSafeArea())
            }
        }
    }

    var body: some View {
        Group {
            if width == .compact { narrow } else { wide }
        }
        .hostKeyQuestion()
        .scaleEffect(welcome == nil || still ? 1 : 0.92)
        .accessibilityHidden(welcome != nil)
        .overlay {
            if let w = welcome {
                WelcomeView(w) { withAnimation(still ? .easeInOut(duration: 0.3) : .spring(duration: 0.6, bounce: 0.1)) { welcome = nil } }
                    // Its glass comes towards one, and the list is behind it.
                    .transition(still ? .opacity : .scale(scale: 1.15).combined(with: .opacity))
            }
        }
        .task {
            #if DEBUG
            if let w = Staging.welcome { welcome = await w(fleet); return }
            #endif
            if Welcome.isDue(fleet) { welcome = .init(fleet: fleet, tailnet: .shared) }
        }
        .onChange(of: phase, initial: true) { _, p in
            // A glance at another app is not leaving; the background is.
            if p == .active { fleet.setActive(true) } else if p == .background { fleet.setActive(false) }
        }
        .onChange(of: scheme, initial: true) { app.setScheme(dark: scheme == .dark) }
        #if DEBUG
        .task { await Staging.apply(fleet) { selected = $0 } }
        #endif
    }
}

/// Where the rows are on the screen.
@MainActor @Observable
final class RowFrames {
    @ObservationIgnored private var all: [SessionRef: CGRect] = [:]
    subscript(_ r: SessionRef) -> CGRect? { get { all[r] } set { all[r] = newValue } }
}

/// From a row of the list to the whole screen.
private struct Growing: ViewModifier, @preconcurrency Animatable {
    let row: CGRect?
    var open: Double
    let still: Bool
    var animatableData: Double { get { open } set { open = newValue } }

    func body(content: Content) -> some View {
        GeometryReader { g in
            let safe = g.safeAreaInsets
            let whole = CGRect(x: 0, y: 0, width: g.size.width, height: g.size.height + safe.top + safe.bottom)
            // A row that has scrolled away closes into the middle.
            let from = row.flatMap { $0.intersects(whole) ? $0 : nil } ?? whole.insetBy(dx: whole.width * 0.2, dy: whole.height * 0.4)
            let p = still ? 1 : open
            let r = CGRect(x: from.minX * (1 - p), y: from.minY * (1 - p), width: from.width + (whole.width - from.width) * p, height: from.height + (whole.height - from.height) * p)
            content
                .mask { RoundedRectangle(cornerRadius: max(0, 26 * (1 - p) + (p > 0.98 ? 0 : 30 * p)), style: .continuous).frame(width: r.width, height: max(1, r.height)).position(x: r.midX, y: r.midY).ignoresSafeArea() }
                // The last of it is the row itself again.
                .opacity(min(1, max(0, (still ? open : open * 5))))
        }
    }
}

struct HomeView: View {
    let fleet: Fleet
    @Binding var selected: SessionRef?
    @Environment(\.colorScheme) private var scheme
    @State private var search = ""
    @State private var only: UUID?
    @State private var sheet: Sheet?
    @State private var renaming: Fleet.Item?
    @Environment(\.horizontalSizeClass) private var width
    @Environment(RowFrames.self) private var rows: RowFrames?
    @State private var name = ""
    @State private var ending: Fleet.Item?
    @State private var replying: Reply?
    @State private var problems = Problems()
    @State private var tailnet = Tailnet.shared

    enum Sheet: Identifiable {
        case add, machines, settings
        var id: Self { self }
    }

    private var items: [Fleet.Item] {
        let all = fleet.items(on: only)
        guard !search.isEmpty else { return all }
        return all.filter { i in
            [i.session.name, i.session.cwd ?? "", fleet[i.machine]?.machine.name ?? ""].contains { $0.localizedCaseInsensitiveContains(search) }
        }
    }

    var body: some View {
        list
            .navigationTitle("Sessions")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if fleet.machines.count > 1 {
                            Picker("Show", selection: $only) {
                                Text("All Machines").tag(UUID?.none)
                                ForEach(fleet.machines) { Text($0.machine.name).tag(UUID?.some($0.id)) }
                            }
                        }
                        Button("Machines", systemImage: "desktopcomputer") { sheet = .machines }
                        Button("Settings", systemImage: "gearshape") { sheet = .settings }
                    } label: { Label("More", systemImage: "ellipsis") }
                }
            }
            .sheet(item: $sheet) { s in
                switch s {
                case .add: MachineEditor(machine: nil, fleet: fleet)
                case .machines: MachinesView(fleet: fleet)
                case .settings: SettingsView()
                }
            }
            .alert("Rename Session", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { i in
                TextField("Name", text: $name)
                Button("Rename") { let new = name; problems.run { try await fleet[i.machine]?.rename(i.session.id, to: new) } }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("End this session?", isPresented: Binding(get: { ending != nil }, set: { if !$0 { ending = nil } }),
                                titleVisibility: .visible, presenting: ending) { i in
                Button("End Session", role: .destructive) {
                    if selected == i.ref { selected = nil }
                    problems.run { try await fleet[i.machine]?.end(i.session.id) }
                }
            } message: { i in
                let n = i.session.panes.count
                Text("“\(i.session.name)” and what runs in its \(n == 1 ? "shell" : "\(n) shells") will stop.")
            }
            .sheet(item: $replying) { ReplyView(name: $0.name, model: $0.model, pane: $0.id) }
            .shows(problems)
            .sensoryFeedback(.warning, trigger: fleet.items().count { Fleet.Group($0.session.agent) == .waiting }) { $1 > $0 }
            .focusedSceneValue(\.list, .init(new: fleet.machines.first { $0.state == .ready }.map { m in { new(m) } },
                                             machines: { sheet = .machines }, settings: { sheet = .settings }))
            #if DEBUG
            .onAppear { sheet = Staging.sheet }
            .task {
                guard ProcessInfo.processInfo.environment["CX_STAGE_SHEET"] == "reply" else { return }
                try? await Task.sleep(for: .seconds(2))
                fleet.items().first { fleet[$0.machine]?.waiting(in: $0.session) != nil }.map(reply)
            }
            #endif
    }

    /// Few enough at work, and each is given room.
    private var showsWork: Bool { items.count { Fleet.Group($0.session.agent) == .working } < 3 }

    @ViewBuilder private var list: some View {
        if fleet.machines.isEmpty {
            ContentUnavailableView {
                VStack(spacing: 22) { DotSphere(size: 148); Wordmark(height: 48) }
            } description: {
                Text("Add a Mac or Linux machine that runs Conterm X to see and use its terminals.")
            } actions: {
                Button { sheet = .add; if [.off, .expired].contains(tailnet.phase) { tailnet.signIn() } } label: { SignInLabel() }
                    .buttonStyle(Inked(wide: false))
                Button("Add Another Way") { sheet = .add }.controlSize(.large)
            }
        } else {
            List(selection: $selected) {
                if tailnet.phase == .expired || tailnet.phase == .approval { TailscaleSignIn(tailnet: tailnet) }
                if tailnet.offline { if !items.isEmpty { Section { Label("You’re offline", systemImage: "wifi.slash").foregroundStyle(.secondary) } } }
                else { ForEach(fleet.machines.filter { (only == nil || $0.id == only) && $0.state != .ready }) { MachineNotice(model: $0) } }
                ForEach(Fleet.grouped(items), id: \.0) { group, items in
                    Section(group.title) {
                        ForEach(items) { item in
                            Group {
                                if width == .compact {
                                    Button { selected = item.ref } label: { row(item).contentShape(.rect) }
                                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rows?[item.ref] = $0.insetBy(dx: -16, dy: -10) }
                                } else { NavigationLink(value: item.ref) { row(item) } }
                            }
                                .swipeActions(edge: .trailing) {
                                    Button("End", systemImage: "xmark") { ending = item }.tint(.red)
                                    Button("Rename", systemImage: "pencil") { rename(item) }.tint(.gray)
                                }
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    if group == .waiting { Button("Reply", systemImage: "arrowshape.turn.up.left") { reply(item) }.tint(.orange) }
                                }
                                .contextMenu {
                                    if group == .waiting { Button("Reply", systemImage: "arrowshape.turn.up.left") { reply(item) } }
                                    Button("Rename", systemImage: "pencil") { rename(item) }
                                    Button("End Session", systemImage: "xmark", role: .destructive) { ending = item }
                                } preview: {
                                    if let m = fleet[item.machine], let p = m.waiting(in: item.session) ?? item.session.panes.first {
                                        ScreenView(model: m, pane: p).frame(width: 340, height: 230)
                                    }
                                }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            // Beside a terminal the sidebar keeps its own glass.
            .background(width != .compact ? .clear : scheme == .dark ? Color(uiColor: .terminal) : Color(.systemGroupedBackground))
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HomePill(fleet: fleet, search: $search, new: new, machines: { sheet = .machines }, add: { sheet = .add })
            }
            .refreshable { fleet.reconnect(); try? await Task.sleep(for: .seconds(1)) }
            .overlay {
                if items.isEmpty, tailnet.offline, !fleet.machines.contains(where: { $0.state == .ready }) {
                    ContentUnavailableView("You’re Offline", systemImage: "wifi.slash", description: Text("Your sessions keep running. They are back here when the network is."))
                } else if items.isEmpty, fleet.machines.contains(where: { $0.state == .ready }) {
                    if search.isEmpty {
                        ContentUnavailableView { Label { Text("No Sessions") } icon: { DotSphere(size: 120).padding(.bottom, 8) } } description: { Text("Nothing is running. Start something.") }
                    } else { ContentUnavailableView.search(text: search) }
                }
            }
        }
    }

    private func row(_ i: Fleet.Item) -> some View {
        SessionRow(item: i, model: fleet[i.machine], showsMachine: fleet.machines.count > 1 && only == nil, showsWork: showsWork)
    }
    private struct Reply: Identifiable { var id: String, name: String, model: MachineModel }
    private func reply(_ i: Fleet.Item) {
        guard let m = fleet[i.machine], let p = m.waiting(in: i.session) else { return }
        replying = .init(id: p, name: i.session.name, model: m)
    }
    private func rename(_ i: Fleet.Item) { name = i.session.label ?? ""; renaming = i }

    private func new(_ m: MachineModel) {
        problems.run {
            let id = try await m.newSession(named: nil)
            selected = .init(machine: m.id, session: id)
        }
    }
}

private struct SessionRow: View {
    let item: Fleet.Item
    let model: MachineModel?
    let showsMachine: Bool
    let showsWork: Bool
    private var isLarge: Bool { showsWork && Fleet.Group(item.session.agent) == .working }

    var body: some View {
        HStack(spacing: 12) {
            StateMark(group: .init(item.session.agent), size: isLarge ? 64 : 24).padding(.vertical, isLarge ? 4 : 0)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.session.name.isEmpty ? "Session" : item.session.name).lineLimit(1)
                if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                if let last { last.font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                if let t = panes.compactMap(\.changed).max() {
                    TimelineView(.everyMinute) { now in Text(Self.age(now.date.timeIntervalSince1970 - t)) }.font(.subheadline).foregroundStyle(.secondary)
                }
                if item.session.panes.count > 1 {
                    Label("\(item.session.panes.count)", systemImage: "rectangle.split.2x1").labelStyle(.titleAndIcon).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityLabel("\(item.session.panes.count) terminals")
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var panes: [Cx.PaneInfo] { item.session.panes.compactMap { model?.panes[$0] } }
    static func age(_ s: Double) -> String {
        s < 60 ? String(localized: "now") : Duration.seconds(s).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 1))
    }
    /// A failed command first, then what was printed last. An older server
    /// doesn't say, and the command stands in for it.
    private var last: Text? {
        if let l = (panes.first { $0.agent?.phase == .attention } ?? panes.max { ($0.changed ?? 0) < ($1.changed ?? 0) })?.line, !l.isEmpty, !panes.contains(where: { $0.running != true && ($0.exitCode ?? 0) != 0 }) { return Text(l) }
        return command
    }
    private var command: Text? {
        guard let p = panes.first(where: { $0.running == true }) ?? panes.first, let c = p.command, !c.isEmpty else { return nil }
        guard p.running != true, let code = p.exitCode, code != 0 else { return Text(c) }
        return Text("\(Text(Image(systemName: "xmark.circle.fill")).foregroundStyle(.red).accessibilityLabel("Failed")) \(c)")
    }
    /// Where it is.
    private var detail: String {
        var parts: [String] = []
        if showsMachine, let model { parts.append(model.machine.name) }
        if let p = SessionLayout.folder(panes.first?.cwd ?? item.session.cwd) { parts.append(p) }
        return parts.joined(separator: "  ·  ")
    }
}

/// A machine that can't be asked, or hasn't answered yet.
private struct MachineNotice: View {
    let model: MachineModel
    @State private var explains = false
    var body: some View {
        Section {
            HStack(spacing: 12) {
                switch model.state {
                case .lost(let why):
                    let shut = why == TCPLink.shut.errorDescription
                    Image(systemName: "desktopcomputer").foregroundStyle(.secondary).frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.machine.name)
                        Text(why).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Group {
                        if shut { Button("Turn On…") { explains = true } } else { Button("Retry") { model.retry() } }
                    }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.primary)
                default:
                    GlassX(size: 26).frame(width: 28)
                    Text("Connecting to \(model.machine.name)").foregroundStyle(.secondary)
                }
            }
        }
        .alert("Open \(model.machine.name) to This Device", isPresented: $explains) {
            Button("Try Again") { model.retry() }
            Button("Close", role: .cancel) {}
        } message: { Text(OfferedMachines.how) }
    }
}
