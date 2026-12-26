import SwiftUI

struct RootView: View {
    let app: Ghostty.App
    @State private var fleet = Fleet.shared
    @State private var selected: SessionRef?
    @State private var welcome: Welcome?
    #if DEBUG
    @State private var splashing = !Staging.isStaged || ProcessInfo.processInfo.environment["CX_STAGE_SPLASH"] != nil
    #else
    @State private var splashing = true
    #endif
    /// From a code that the camera read.
    @State private var link: MachineLink?
    @State private var lost = Problems()
    @State private var pairing: PairLink?
    @State private var columns = NavigationSplitViewVisibility.automatic
    /// The one on the screen of a phone, which stays while it closes.
    @State private var opened: Opened?
    /// Under it, the one whose overview it was chosen in, while it grows.
    @State private var under: Opened?
    @State private var full = false
    @State private var pulled = 0.0
    @State private var bottom: CGFloat = 0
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
            HomeView(fleet: fleet, selected: $selected)
                .scaleEffect(still ? 1 : 1 - 0.06 * shown)
                .accessibilityHidden(full)
            ForEach([under, opened].compactMap(\.self), id: \.ref) { o in
                let isTop = o.ref == opened?.ref
                if let m = fleet[o.ref.machine] {
                    SessionView(ref: o.ref, machine: m, app: app, fleet: fleet, selected: $selected) { selected = nil }
                        .modifier(Growing(row: o.row, open: isTop ? shown : 1, pulled: isTop ? pulled : 0, still: still))
                        .overlay(alignment: .leading) { if isTop { edge } }
                        .allowsHitTesting(isTop).accessibilityHidden(!isTop)
                }
            }
        }
        .environment(rows)
        .onChange(of: selected, initial: true) { _, now in now.map(open) ?? close() }
    }
    /// How much of the terminal is out of its row; a finger takes it back.
    private var shown: Double { full ? 1 - min(0.9, max(0, pulled) / 420) : 0 }
    /// From the left edge, where nothing of the terminal begins.
    private var edge: some View {
        Color.clear.frame(width: 18).contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .onChanged { d in withAnimation(.interactiveSpring) { pulled = d.translation.width } }
                .onEnded { d in
                    if d.translation.width > 110 || d.predictedEndTranslation.width > 240 { selected = nil }
                    else { withAnimation(spring) { pulled = 0 } }
                })
            // Felt where letting go closes it.
            .sensoryFeedback(.selection, trigger: pulled > 110) { _, _ in full }
            .accessibilityHidden(true)
    }
    private var spring: Animation { Motion.unless(still, Motion.grow) }
    private func open(_ ref: SessionRef) {
        guard opened?.ref != ref else { return withAnimation(spring) { full = true } }
        let card = rows.card
        rows.card = nil
        under = card == nil ? nil : opened
        // A new session has no row yet and comes out of its button.
        opened = .init(ref: ref, row: card ?? rows[ref] ?? (rows.isNew == ref ? rows.button : nil))
        full = false
        // Placed in its row first, then it grows.
        Task { withAnimation(spring, completionCriteria: .logicallyComplete) { full = true } completion: { if opened?.ref == ref { under = nil } } }
    }
    private func close() {
        guard let o = opened else { return }
        opened?.row = rows[o.ref]
        under = nil
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        withAnimation(spring, completionCriteria: .logicallyComplete) { full = false; pulled = 0 } completion: { if !full, selected == nil { opened = nil } }
    }

    // MARK: A wide screen

    private var wide: some View {
        NavigationSplitView(columnVisibility: $columns) {
            HomeView(fleet: fleet, selected: $selected) { withAnimation(still ? nil : .smooth) { columns = .detailOnly } }
                .navigationSplitViewColumnWidth(min: 320, ideal: 360)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            if let selected, let m = fleet[selected.machine] {
                SessionView(ref: selected, machine: m, app: app, fleet: fleet, selected: $selected, showsBack: columns == .detailOnly) {
                    withAnimation(still ? nil : .smooth) { columns = columns == .detailOnly ? .all : .detailOnly }
                }
                .id(selected)
            } else {
                ZStack {
                    Ground()
                    VStack(spacing: 24) {
                        Emblem(symbol: "terminal")
                        VStack(spacing: 8) {
                            Text("No Session Open").font(.title3.weight(.semibold)).foregroundStyle(Color.text)
                            Text("Choose one from the list.").font(.subheadline).foregroundStyle(Color.detail)
                        }
                    }
                    if columns == .detailOnly {
                        Button { withAnimation(still ? nil : .smooth) { columns = .all } } label: { RoundFace(symbol: "sidebar.left") }
                            .buttonStyle(Pressed(depth: 0.9)).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel("Show Sidebar")
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(12)
                    }
                }
                .toolbarVisibility(.hidden, for: .navigationBar)
            }
        }
    }

    var body: some View {
        Group {
            if width == .compact { narrow } else { wide }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottom = $0 }
        .environment(\.bottomInset, bottom)
        .overlay(alignment: width == .compact ? .top : .topTrailing) {
            // Under the title of a terminal, or the switcher of the list.
            Offers(fleet: fleet).padding(.top, 60)
        }
        .overlay { PaletteLayer(fleet: fleet, selected: $selected, rows: rows) }
        .hostKeyQuestion()
        .onOpenURL { u in
            if let (m, s) = LiveLink.read(u) { Watcher.shared.asked = .init(machine: m, session: s) }
            else if let l = SessionLink(u.absoluteString) { follow(l) }
            else if let l = PairLink(u.absoluteString) { pairing = l } else { link = MachineLink(u.absoluteString) }
        }
        .onChange(of: Watcher.shared.asked, initial: true) { _, r in
            guard let r else { return }
            Watcher.shared.asked = nil
            if fleet[r.machine] != nil { selected = r }
        }
        .onChange(of: selected, initial: true) { _, r in Watcher.shared.shown = r }
        .shows(lost)
        .sheet(item: $pairing) { PairView(link: $0, fleet: fleet) }
        .sheet(item: $link) { MachineEditor(machine: nil, fleet: fleet, link: $0) }
        .scaleEffect(welcome == nil || still ? 1 : 0.92)
        .accessibilityHidden(welcome != nil)
        .overlay {
            if let w = welcome {
                WelcomeView(w) { withAnimation(still ? .easeInOut(duration: 0.3) : .spring(duration: 0.6, bounce: 0.1)) { welcome = nil } }
                    // Its glass comes towards one, and the list is behind it.
                    .transition(still ? .opacity : .scale(scale: 1.15).combined(with: .opacity))
            }
        }
        .overlay { if splashing { Splash { splashing = false } } }
        .task {
            #if DEBUG
            if let w = Staging.welcome { welcome = await w(fleet); return }
            #endif
            // The welcome begins with the name itself.
            if Welcome.isDue(fleet) { welcome = .init(fleet: fleet, tailnet: .shared); splashing = false }
        }
        .onChange(of: phase, initial: true) { _, p in
            // A glance at another app is not leaving; the background is.
            if p == .active { Watcher.shared.cameBack(); Transfers.shared.cameBack() } else if p == .background { Watcher.shared.left(); Transfers.shared.left() }
        }
        .onChange(of: fleet.reconnects) { Transfers.shared.cameBack() }
        .onChange(of: scheme, initial: true) { app.setScheme(dark: scheme == .dark) }
        #if DEBUG
        .task { await Staging.apply(fleet) { selected = $0 } }
        .task {
            for await step in Staging.steps() {
                switch step {
                case "open": selected = fleet.items().first { $0.session.name == "Fix the login page" }?.ref
                case "back": selected = nil
                case "pull": withAnimation(.interactiveSpring) { pulled += 12 }
                case "let": if pulled > 110 { selected = nil } else { withAnimation(spring) { pulled = 0 } }
                default: break
                }
            }
        }
        #endif
    }
}

extension RootView {
    /// Shows what a link names, on a machine that was added before.
    private func follow(_ l: SessionLink) {
        guard let m = fleet.machines.first(where: { $0.machine.has(l) }) else {
            lost.text = "The session is on \(l.machine). Add that machine first."
            return
        }
        if let p = l.pane { m.go(to: p, in: l.session) }
        Watcher.shared.asked = .init(machine: m.id, session: l.session)
    }
}

/// Where the rows are on the screen.
@MainActor @Observable
final class RowFrames {
    @ObservationIgnored private var all: [SessionRef: CGRect] = [:]
    /// The New Session button, and the session it made last.
    @ObservationIgnored var button: CGRect?
    @ObservationIgnored var isNew: SessionRef?
    /// The picture that a session was just chosen by, in the overview of another.
    @ObservationIgnored var card: CGRect?
    subscript(_ r: SessionRef) -> CGRect? { get { all[r] } set { all[r] = newValue } }
}

/// From a row of the list to the whole screen, and back under a finger.
private struct Growing: ViewModifier, @preconcurrency Animatable {
    let row: CGRect?
    var open: Double
    var pulled: Double
    let still: Bool
    var animatableData: AnimatablePair<Double, Double> { get { .init(open, pulled) } set { open = newValue.first; pulled = newValue.second } }

    func body(content: Content) -> some View {
        GeometryReader { g in
            let safe = g.safeAreaInsets
            let whole = CGRect(x: 0, y: 0, width: g.size.width + safe.leading + safe.trailing, height: g.size.height + safe.top + safe.bottom)
            // A row that has scrolled away closes into the middle.
            let from = row.flatMap { $0.intersects(whole) ? $0 : nil } ?? whole.insetBy(dx: whole.width * 0.2, dy: whole.height * 0.4)
            let p = still ? 1 : open, away = still ? 0 : pulled * 0.35 * open
            let r = CGRect(x: from.minX * (1 - p) + away, y: from.minY * (1 - p), width: from.width + (whole.width - from.width) * p, height: from.height + (whole.height - from.height) * p)
            let small = r.width / whole.width
            content
                // The terminal is as wide as the pane it grows in.
                .scaleEffect(small, anchor: .top)
                .offset(x: r.midX - whole.midX - (safe.leading - safe.trailing) / 2 * (1 - small), y: r.minY - safe.top * (1 - small))
                .mask {
                    RoundedRectangle(cornerRadius: p > 0.995 ? 0 : Grid.corner + 26 * p, style: .continuous)
                        .frame(width: r.width, height: max(1, r.height)).position(x: r.midX, y: r.midY).ignoresSafeArea()
                }
                // Black grows over black: its edge tells it apart until it is there.
                .overlay {
                    RoundedRectangle(cornerRadius: Grid.corner + 26 * p, style: .continuous).strokeBorder(Color.text.opacity(0.22 * min(1, max(0, 1 - p) * 8)), lineWidth: 1)
                        .frame(width: r.width, height: max(1, r.height)).position(x: r.midX, y: r.midY).ignoresSafeArea().allowsHitTesting(false)
                }
                // The last of it is the row itself again.
                .opacity(min(1, max(0, still ? open : open * 5)))
        }
    }
}

struct HomeView: View {
    let fleet: Fleet
    @Binding var selected: SessionRef?
    /// Puts away the sidebar this is in.
    var hide: (() -> Void)?
    /// Its size class can't tell: a sidebar is compact.
    private var isAside: Bool { hide != nil }
    @State private var pull = 0.0
    @State private var room = 0.0
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var only: UUID?
    @State private var sheet: Sheet?
    @State private var renaming: Fleet.Item?
    @Environment(RowFrames.self) private var rows: RowFrames?
    @State private var name = ""
    @State private var ending: Fleet.Item?
    @State private var replying: Reply?
    @State private var browsing: Fleet.Item?
    @State private var problems = Problems()
    @State private var editor = GroupEditor()
    /// A new session is on its way.
    @State private var making = false
    @State private var tailnet = Tailnet.shared

    enum Sheet: Identifiable {
        case add, machines, settings
        var id: Self { self }
    }

    var body: some View {
        list
            .toolbarVisibility(.hidden, for: .navigationBar)
            .onChange(of: fleet.machines.map(\.id)) { _, all in if let o = only, !all.contains(o) { only = nil } }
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
            #if DEBUG
            .task { for await step in Staging.steps() where step == "ending" { ending = fleet.items().last } }
            #endif
            .sheet(item: $browsing) { i in if let m = fleet[i.machine] { FileBrowser(machine: m, start: i.session.panes.lazy.compactMap { m.panes[$0]?.cwd }.first ?? i.session.cwd) } }
            .sheet(item: $replying) { ReplyView(name: $0.name, model: $0.model, pane: $0.id) }
            .shows(problems)
            .names(editor)
            .sensoryFeedback(.warning, trigger: fleet.items().count { Fleet.Group($0.session.agent) == .waiting }) { $1 > $0 }
            .focusedSceneValue(\.list, .init(new: fleet.machines.first { $0.state == .ready }.map { m in { new(m) } },
                                             machines: { sheet = .machines }, settings: { sheet = .settings }))
            #if DEBUG
            .onAppear { sheet = Staging.sheet }
            .task { for await step in Staging.steps() where step == "new" { if let m = fleet.machines.first(where: { $0.state == .ready }) { new(m) } } }
            .task {
                guard ProcessInfo.processInfo.environment["CX_STAGE_SHEET"] == "reply" else { return }
                try? await Task.sleep(for: .seconds(2))
                fleet.items().first { fleet[$0.machine]?.waiting(in: $0.session) != nil }.map(reply)
            }
            #endif
    }

    // MARK: The list

    /// One after the other, headers and notices too: a list moves them to
    /// their new places by itself.
    private enum Line: Identifiable {
        case offline, tailnet, notice(MachineModel), header(Fleet.Heading, waiting: Int, isOnly: Bool), row(Fleet.Part, isFirst: Bool, isLast: Bool), nothing
        var id: AnyHashable {
            switch self {
            case .offline: "offline"; case .tailnet: "tailnet"; case .nothing: "nothing"
            case .notice(let m): m.id; case .row(let p, _, _): p.id
            // Its name can change while it stays the same one.
            case .header(.tabs(let m, let id, _), _, _): "\(m) \(id)"; case .header(let h, _, _): h
            }
        }
    }
    private var lines: [Line] {
        var all: [Line] = []
        if tailnet.phase == .expired || tailnet.phase == .approval { all.append(.tailnet) }
        let away = fleet.machines.filter { (only == nil || $0.id == only) && $0.state != .ready }
        if tailnet.offline { all.append(.offline) } else { all += away.map(Line.notice) }
        let groups = fleet.parts(on: only)
        for (h, parts) in groups {
            all.append(.header(h, waiting: parts.count { $0.state == .waiting }, isOnly: groups.count == 1))
            for (n, p) in parts.enumerated() { all.append(.row(p, isFirst: n == 0, isLast: n == parts.count - 1)) }
        }
        if groups.isEmpty, away.isEmpty, !tailnet.offline { all.append(.nothing) }
        return all
    }

    private var list: some View {
        ZStack {
            Ground()
            Group { if fleet.machines.isEmpty { first.transition(.opacity) } else { sessions.transition(.opacity) } }
                .moves(with: fleet.machines.isEmpty)
            #if DEBUG
            if ProcessInfo.processInfo.environment["CX_STAGE_GRID"] != nil { Staging.GridLines() }
            #endif
        }
    }

    private var sessions: some View {
        let lines = lines
        return Group {
            if !isAside {
                List {
                    ForEach(Array(lines.enumerated()), id: \.element.id) { n, line in
                        show(line).modifier(Arriving(order: n))
                            .listRowInsets(.init(top: 0, leading: Grid.margin, bottom: 0, trailing: Grid.margin))
                            .listRowSeparator(.hidden).listRowBackground(Color.clear)
                    }
                }
                .listStyle(.plain)
                .environment(\.defaultMinListRowHeight, 0)
            } else {
                // A sidebar gives a list margins of its own, off the grid.
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.element.id) { n, line in show(line).modifier(Arriving(order: n)) }
                    }
                    .frame(width: max(0, room - 2 * Grid.margin)).frame(maxWidth: .infinity)
                }
            }
        }
        .onGeometryChange(for: Double.self) { $0.size.width } action: { room = $0 }
        .scrollContentBackground(.hidden).scrollIndicators(.hidden)
        .scrollEdgeEffectStyle(.soft, for: .all)
        .animation(Motion.unless(still), value: lines.map(\.id))
        .refreshable {
            fleet.machines.forEach { $0.state == .ready ? $0.refresh() : $0.retry() }
            try? await Task.sleep(for: .seconds(0.8))
        }
        .onScrollGeometryChange(for: Double.self) { max(0, -($0.contentOffset.y + $0.contentInsets.top)) } action: { pull = $1 }
        .overlay(alignment: .top) {
            if pull > 4 { DotMark(form: .connecting).scaleEffect(min(1, pull / 60)).opacity(min(1, pull / 60)).padding(.top, max(0, pull / 2 - 14)) }
        }
        .safeAreaInset(edge: .top, spacing: 0) { bar }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HomePill(fleet: fleet, only: only, isMaking: making, new: new, settings: { sheet = .settings })
        }
        // The X takes the place of the system's spinner.
        .onAppear { UIRefreshControl.appearance().tintColor = .clear }
    }

    @ViewBuilder private func show(_ line: Line) -> some View {
        switch line {
        case .header(let h, let waiting, let isOnly):
            HStack(spacing: 8) {
                switch h {
                case .ungrouped: Text(isOnly ? "Sessions" : "Other").contentTransition(.opacity)
                case .tabs(let m, let id, let name):
                    if let m = fleet[m] { GroupHeading(group: .init(id: id, name: name), machine: m, editor: editor).frame(height: 18) }
                }
                if waiting > 0 { NeedsYou(count: waiting).transition(.swap) }
            }
            .moves(Motion.pop, with: waiting)
            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.detail)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 20).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
        case .row(let p, let isFirst, let isLast): row(p, isFirst, isLast)
        case .notice(let m): MachineNotice(model: m).padding(.top, 12)
        case .offline: Notice("You’re Offline", detail: "Sessions come back with the network.") { Image(systemName: "wifi.slash") }.padding(.top, 12)
        case .tailnet: TailnetNotice(tailnet: tailnet).padding(.top, 12)
        case .nothing: nothing
        }
    }

    private var nothing: some View {
        VStack(spacing: 24) {
            Emblem(symbol: "terminal")
            VStack(spacing: 8) {
                Text("Nothing Running").font(.title3.weight(.semibold)).foregroundStyle(Color.text)
                Text("Start a session, and it stays when you leave.").font(.subheadline).foregroundStyle(Color.detail)
            }
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 96)
    }

    /// Stays while the list scrolls.
    private var bar: some View {
        HStack(spacing: 8) {
            MachineStrip(fleet: fleet, only: $only) { sheet = .machines }
            TransfersButton()
            if let hide {
                Button(action: hide) { RoundFace(symbol: "sidebar.left") }
                    .buttonStyle(Pressed(depth: 0.9)).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel("Hide Sidebar")
            }
        }
        .padding(.trailing, Grid.margin).padding(.vertical, 6)
    }

    private var first: some View {
        VStack(spacing: 32) {
            VStack(spacing: 12) {
                Wordmark(height: 52)
                Text("Add a Mac or Linux machine that runs Conterm X to see and use its terminals.").foregroundStyle(Color.detail).multilineTextAlignment(.center)
            }
            VStack(spacing: 10) {
                Button { sheet = .add; if [.off, .expired].contains(tailnet.phase) { tailnet.signIn() } } label: { SignInLabel() }.buttonStyle(Inked())
                Button { sheet = .add } label: { Text("Add Another Way").font(.body.weight(.medium)).frame(maxWidth: .infinity).frame(height: Grid.bar).contentShape(.capsule) }
                    .buttonStyle(Pressed()).glassEffect(.regular.interactive(), in: .capsule)
            }
        }
        .frame(maxWidth: 420).padding(.horizontal, Grid.margin)
    }

    private func said(_ p: Fleet.Part) -> Said {
        .init(item: p.item, model: fleet[p.item.machine], showsMachine: fleet.machines.count > 1 && only == nil, part: p)
    }

    private func row(_ part: Fleet.Part, _ isFirst: Bool, _ isLast: Bool) -> some View {
        let item = part.item, waits = part.state == .waiting, said = said(part)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                // Part of a session opens at its own terminal.
                if !part.isWhole, let p = said.first?.id { fleet[item.machine]?.go(to: p, in: item.session.id) }
                selected = item.ref
            } label: { SessionRow(said: said) }.buttonStyle(Pressed())
                .accessibilityAddTraits(selected == item.ref ? .isSelected : [])
            if !said.others.isEmpty {
                TerminalChips(panes: said.others) { p in
                    // One that is open already goes there itself.
                    fleet[item.machine]?.go(to: p, in: item.session.id)
                    selected = item.ref
                }
            }
        }
            .modifier(CardRow(isFirst: isFirst, isLast: isLast, isSelected: isAside && selected == item.ref))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rows?[item.ref] = $0 }
            // On the row, which it points at.
            .confirmationDialog("End this session?", isPresented: Binding(get: { ending?.ref == item.ref }, set: { if !$0 { ending = nil } }),
                                titleVisibility: .visible, presenting: ending) { i in
                Button("End Session", role: .destructive) {
                    if selected == i.ref { selected = nil }
                    problems.run { try await fleet[i.machine]?.end(i.session.id) }
                }
            } message: { i in
                let n = i.session.panes.count
                Text("“\(fleet[i.machine]?.name(of: i.session) ?? i.session.name)” and what runs in its \(n == 1 ? "shell" : "\(n) shells") will stop.")
            }
            .swipeActions(edge: .trailing) {
                Button("End", systemImage: "xmark") { ending = item }.tint(.red)
                Button("Rename", systemImage: "pencil") { rename(item) }.tint(.gray)
            }
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                if waits { Button("Reply", systemImage: "arrowshape.turn.up.left") { reply(item) }.tint(.orange) }
            }
            .contextMenu {
                if waits { Button("Reply", systemImage: "arrowshape.turn.up.left") { reply(item) } }
                Button("Browse Files", systemImage: "folder") { browsing = item }
                Button("Rename", systemImage: "pencil") { rename(item) }
                if let m = fleet[item.machine] {
                    if part.tabs.count == 1, let t = part.tabs.first { GroupMenu(pane: t.id, group: t.group, session: item.session.id, machine: m, editor: editor) }
                    Button("Copy Session Link", systemImage: "link") { copy(m.link(to: item.session.id)) }
                }
                Button("End Session", systemImage: "xmark", role: .destructive) { ending = item }
            } preview: {
                if let m = fleet[item.machine], let p = m.waiting(in: item.session) ?? item.session.panes.first {
                    ScreenView(model: m, pane: p).frame(width: 340, height: 230)
                }
            }
    }

    private struct Reply: Identifiable { var id: String, name: String, model: MachineModel }
    private func reply(_ i: Fleet.Item) {
        guard let m = fleet[i.machine], let p = m.waiting(in: i.session) else { return }
        replying = .init(id: p, name: m.name(of: i.session), model: m)
    }
    private func rename(_ i: Fleet.Item) { name = i.session.label ?? ""; renaming = i }

    private func new(_ m: MachineModel) {
        guard !making else { return }
        making = true
        problems.run {
            defer { making = false }
            let id = try await m.newSession(named: nil)
            let ref = SessionRef(machine: m.id, session: id)
            rows?.isNew = ref
            selected = ref
        }
    }
}
