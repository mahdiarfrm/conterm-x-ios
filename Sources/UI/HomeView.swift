import SwiftUI

struct RootView: View {
    let app: Ghostty.App
    @State private var fleet = Fleet.shared
    @State private var selected: SessionRef?
    @State private var welcome: Welcome?
    @State private var columns = NavigationSplitViewVisibility.automatic
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            HomeView(fleet: fleet, selected: $selected)
                .navigationSplitViewColumnWidth(min: 300, ideal: 340)
        } detail: {
            if let selected, let m = fleet[selected.machine] {
                SessionView(ref: selected, machine: m, app: app, fleet: fleet, selected: $selected)
                    .id(selected)
            } else {
                ContentUnavailableView("No Session Open", systemImage: "terminal", description: Text("Choose one from the list."))
            }
        }
        .hostKeyQuestion()
        .fullScreenCover(item: $welcome) { WelcomeView($0) }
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

struct HomeView: View {
    let fleet: Fleet
    @Binding var selected: SessionRef?
    @State private var search = ""
    @State private var only: UUID?
    @State private var sheet: Sheet?
    @State private var renaming: Fleet.Item?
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
                ToolbarItem(placement: .topBarLeading) {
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
                ToolbarItem(placement: .topBarTrailing) { newButton }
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
            .focusedSceneValue(\.list, .init(new: fleet.machines.first { $0.state == .ready }.map { m in { new(on: m) } },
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

    @ViewBuilder private var list: some View {
        if fleet.machines.isEmpty {
            ContentUnavailableView {
                Label("Your Sessions, Here", systemImage: "terminal")
            } description: {
                Text("Add a Mac or Linux machine that runs Conterm X to see and use its terminals.")
            } actions: {
                Button { sheet = .add; if [.off, .expired].contains(tailnet.phase) { tailnet.signIn() } } label: { SignInLabel().fixedSize() }
                    .buttonStyle(.glassProminent).controlSize(.large)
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
                            NavigationLink(value: item.ref) { row(item) }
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
            .modifier(Searched(text: $search, on: fleet.items().count > 7 || !search.isEmpty))
            .refreshable { fleet.reconnect(); try? await Task.sleep(for: .seconds(1)) }
            .overlay {
                if items.isEmpty, tailnet.offline, !fleet.machines.contains(where: { $0.state == .ready }) {
                    ContentUnavailableView("You’re Offline", systemImage: "wifi.slash", description: Text("Your sessions keep running. They are back here when the network is."))
                } else if items.isEmpty, fleet.machines.contains(where: { $0.state == .ready }) {
                    if search.isEmpty {
                        ContentUnavailableView("No Sessions", systemImage: "terminal", description: Text("Start one with the plus button."))
                    } else { ContentUnavailableView.search(text: search) }
                }
            }
        }
    }

    private func row(_ i: Fleet.Item) -> some View {
        SessionRow(item: i, model: fleet[i.machine], showsMachine: fleet.machines.count > 1 && only == nil)
    }
    private struct Reply: Identifiable { var id: String, name: String, model: MachineModel }
    private func reply(_ i: Fleet.Item) {
        guard let m = fleet[i.machine], let p = m.waiting(in: i.session) else { return }
        replying = .init(id: p, name: i.session.name, model: m)
    }
    private func rename(_ i: Fleet.Item) { name = i.session.label ?? ""; renaming = i }

    @ViewBuilder private var newButton: some View {
        let ready = fleet.machines.filter { $0.state == .ready }
        if fleet.machines.isEmpty {
            Button("Add a Machine", systemImage: "plus") { sheet = .add }
        } else if ready.count == 1 {
            Button("New Session", systemImage: "plus") { new(on: ready[0]) }
        } else {
            Menu("New Session", systemImage: "plus") {
                ForEach(ready) { m in Button(m.machine.name, systemImage: "desktopcomputer") { new(on: m) } }
            }
            .disabled(ready.isEmpty)
        }
    }
    private func new(on m: MachineModel) {
        problems.run {
            let id = try await m.newSession(named: nil)
            selected = .init(machine: m.id, session: id)
        }
    }
}

private struct Searched: ViewModifier {
    @Binding var text: String
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.searchable(text: $text, prompt: "Sessions") } else { content }
    }
}

private struct SessionRow: View {
    let item: Fleet.Item
    let model: MachineModel?
    let showsMachine: Bool

    var body: some View {
        HStack(spacing: 12) {
            StateMark(group: .init(item.session.agent))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.session.name.isEmpty ? "Session" : item.session.name).lineLimit(1)
                if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                if let command { command.font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
            if item.session.panes.count > 1 {
                Text("\(item.session.panes.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    .accessibilityLabel("\(item.session.panes.count) terminals")
            }
        }
        .padding(.vertical, 2)
    }

    private var panes: [Cx.PaneInfo] { item.session.panes.compactMap { model?.panes[$0] } }
    /// What runs, or ran last. The server doesn't say what was printed.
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
    var body: some View {
        Section {
            HStack(spacing: 12) {
                switch model.state {
                case .lost(let why):
                    Image(systemName: "wifi.exclamationmark").foregroundStyle(.secondary).frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.machine.name)
                        Text(why).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button("Retry") { model.retry() }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                default:
                    ProgressView().frame(width: 28)
                    Text("Connecting to \(model.machine.name)").foregroundStyle(.secondary)
                }
            }
        }
    }
}
