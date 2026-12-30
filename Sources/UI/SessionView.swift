import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct SessionView: View {
    let ref: SessionRef
    let machine: MachineModel
    let fleet: Fleet
    @Binding var selected: SessionRef?
    /// To the list, or on a wide screen, to the list beside.
    let back: () -> Void
    let showsBack: Bool
    @State private var isOpen = false
    @State private var waited = false
    @State private var renaming = false
    @State private var name = ""
    @State private var model: SessionModel
    @State private var problems = Problems()
    @State private var photos: [PhotosPickerItem] = []
    @State private var pickingPhotos = false
    @State private var pickingFiles = false
    @State private var browsing = false
    @State private var sent: Transfers.Batch?
    @State private var closing: String?
    /// All terminals are under this one, and whether it is in its card there.
    @State private var overview = false
    @State private var isSmall = false
    @State private var frames = CardFrames()
    @State private var card: CGRect?
    @State private var place = CGRect.zero
    @Environment(RowFrames.self) private var rows: RowFrames?
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var still

    init(ref: SessionRef, machine: MachineModel, app: Ghostty.App, fleet: Fleet, selected: Binding<SessionRef?>, showsBack: Bool = true, back: @escaping () -> Void) {
        self.ref = ref; self.machine = machine; self.fleet = fleet
        _selected = selected
        self.back = back; self.showsBack = showsBack
        _model = State(initialValue: SessionModel(ref, on: machine, app: app))
    }

    /// A phone shows one pane; a wide screen the whole tab.
    private var shown: Set<String> {
        guard let pane = model.pane else { return [] }
        return width == .regular ? Set(model.tab?.tree.panes ?? [pane]) : [pane]
    }

    var body: some View {
        content
            .background(Color(uiColor: .terminal).ignoresSafeArea())
            .navigationTitle(model.name)
            .toolbarVisibility(.hidden, for: .navigationBar)
            .alert("Rename Session", isPresented: $renaming) {
                TextField("Name", text: $name)
                Button("Rename") { let new = name; problems.run { try await machine.rename(ref.session, to: new) } }
                Button("Cancel", role: .cancel) {}
            }
            .task(id: machine.revision) { await model.load() }
            .onChange(of: shown, initial: true) { _, s in attach(s) }
            .onChange(of: shown.filter { machine.runner(of: $0) != nil }) { attach(shown) }
            .onChange(of: machine.wanted[ref.session]) { model.goToWanted() }
            .onChange(of: fleet.reconnects) { model.restart(shown) }
            .onChange(of: phase) { _, p in if p == .background { model.leave() } }
            .onAppear {
                CommandPalette.shared.sessions[ref] = .init(model: model, actions: actions, step: { by in withAnimation(Motion.unless(still)) { model.step(by) } }) { p in
                    if overview { pick(ref, p) } else { withAnimation(Motion.unless(still)) { model.pane = p } }
                }
            }
            .onChange(of: model.pane, initial: true) { _, p in if let p { CommandPalette.shared.visit(p) } }
            .onDisappear { model.leave(); CommandPalette.shared.sessions[ref] = nil }
            .task { try? await Task.sleep(for: .seconds(3)); waited = true }
            #if DEBUG
            .task {
                for await step in Staging.steps() {
                    if step == "overview" { showAll(!isSmall) }
                    if step == "compose", let p = model.pane { model.model(p).composing.toggle(); model.model(p).draft = "Use the date picker from the design system, and add a test for it" }
                    if step == "older", let p = model.pane { model.model(p).view.scroll(by: 5000); model.model(p).view.scroll(by: 5000) }
                    if step == "next" { model.step(1) }
                    if step == "closing" { actions.close() }
                    if step == "browse" { browsing = true }
                    if step.hasPrefix("block@") { actions.open(String(step.dropFirst(6))) }
                    if step == "pick", overview, let p = model.order.last { pick(ref, p) }
                    if step == "other", overview, let i = fleet.items().last(where: { $0.ref != ref }), let p = i.session.panes.first { pick(i.ref, p) }
                }
            }
            .task { if ProcessInfo.processInfo.environment["CX_STAGE_PANEL"] != nil { try? await Task.sleep(for: .seconds(2)); withAnimation(.spring) { isOpen = true } } }
            .task { for await step in Staging.steps() where step == "panel" { withAnimation(.spring(duration: 0.45, bounce: 0.2)) { isOpen.toggle() } } }
            #endif
            .photosPicker(isPresented: $pickingPhotos, selection: $photos, matching: .any(of: [.images, .videos]))
            .onChange(of: photos) { _, p in if !p.isEmpty { photos = []; send(p) } }
            .sheet(isPresented: $browsing) {
                FileBrowser(machine: there, start: model.pane.flatMap(machine.folder(of:)), type: isBlock ? nil : { path in
                    guard let p = model.pane else { return }
                    type([path], in: model.model(p))
                })
            }
            .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in
                if case .success(let urls) = r { send(urls) }
            }
            .shows(problems)
            .focusedSceneValue(\.session, .init(
                tab: { problems.run { try await model.newTab() } },
                right: { problems.run { try await model.split(.horizontal) } },
                down: { problems.run { try await model.split(.vertical) } },
                close: { closing = model.pane },
                step: { by in withAnimation(Motion.unless(still)) { model.step(by) } },
                compose: { if let p = model.pane { model.model(p).composing.toggle() } },
                overview: { showAll(!isSmall) }))
            .sensoryFeedback(.error, trigger: lost) { _, now in now }
            .sensoryFeedback(.selection, trigger: model.pane) { $0 != nil && $1 != nil }
    }
    private var lost: Bool { if let p = model.pane, case .lost = model.model(p).state { true } else { false } }

    private var content: some View {
        ZStack {
            if overview {
                Overview(fleet: fleet, session: model, pick: pick, close: { showAll(false) }, frames: frames)
                    .scaleEffect(isSmall || still ? 1 : 0.94)
            }
            screen
                .background(Color(uiColor: .terminal).ignoresSafeArea())
                .modifier(Zooming(card: card, open: isSmall ? 0 : 1, top: 52, still: still))
                .allowsHitTesting(!isSmall).accessibilityHidden(overview)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place = $0 }
    }

    private var screen: some View {
        terminal
            // The terminal keeps clear of both pills, so nothing typed is ever
            // under one. Open, the upper one lies over it.
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 52) }
            .overlay { if isOpen { Color.black.opacity(0.08).onTapGesture { shut() }.ignoresSafeArea().transition(.opacity).accessibilityHidden(true) } }
            .overlay(alignment: .top) {
                SessionPill(model: model, machine: machine, uploading: sent?.fraction, showsBack: showsBack, backSymbol: width == .regular ? "sidebar.left" : "chevron.backward",
                            back: back, actions: actions, isOpen: $isOpen)
                    .background(alignment: .top) {
                        // It points at what it is declared on: the name, closed,
                        // whose own frame is still that of the open panel.
                        Color.clear.frame(width: 200, height: 44)
                        .confirmationDialog(closing.map(model.isBlock) == true ? "Close this pane?" : "Close this terminal?", isPresented: Binding(get: { closing != nil }, set: { if !$0 { closing = nil } }),
                                            titleVisibility: .visible, presenting: closing) { p in
                            Button(model.isBlock(p) ? "Close" : "Close Terminal", role: .destructive) { problems.run { try await machine.close(pane: p) } }
                        } message: { _ in Text("What runs in it will stop.") }
                    }
                    .padding(.top, 2)
            }
    }

    private var zoom: Animation { Motion.unless(still, Motion.grow) }
    private func showAll(_ on: Bool) {
        guard on != isSmall else { return }
        if on {
            model.pane.map(model.model)?.view.dismissKeyboard()
            shut()
            overview = true
            Task {
                // The cards have to be in their places first.
                try? await Task.sleep(for: .milliseconds(50))
                card = model.pane.flatMap { frames[$0] }
                withAnimation(zoom) { isSmall = true }
            }
        } else {
            card = model.pane.flatMap { frames[$0] }
            withAnimation(zoom, completionCriteria: .logicallyComplete) { isSmall = false } completion: { if !isSmall { overview = false } }
        }
    }
    private func pick(_ r: SessionRef, _ pane: String) {
        guard r == ref else {
            fleet[r.machine]?.go(to: pane, in: r.session)
            rows?.card = frames[pane]?.offsetBy(dx: place.minX, dy: place.minY)
            selected = r
            return
        }
        model.pane = pane
        // The terminal is in place first, then it grows.
        Task { showAll(false) }
    }
    private func shut() { withAnimation(still ? .easeInOut(duration: 0.2) : Motion.move) { isOpen = false } }

    private var terminal: some View {
        shell.overlay {
            if isOpening, !isBlock, model.unknownHost == nil {
                let pane = model.pane.map(model.model)
                // Comes and goes with its terminal.
                ZStack {
                    Opening(model: pane, machine: there) {
                        for m in [machine, there] where m.state != .ready { m.retry() }
                        if pane == nil { Task { await model.load() } } else { model.restart(shown) }
                    }
                    .id(model.pane == model.first ? nil : model.pane).transition(Paging(still: still) { model.goesOn ? 1 : -1 })
                }
                .animation(overview || width == .regular ? nil : Motion.unless(still), value: model.pane)
                .ignoresSafeArea()
            }
        }
    }
    private var isBlock: Bool { model.pane.map(model.isBlock) ?? false }
    /// The machine that the pane in use runs on.
    private var there: MachineModel { model.pane.flatMap(machine.runner(of:)) ?? machine }
    private var isOpening: Bool { model.pane != nil && model.tab != nil || model.problem == nil && !isEmpty }
    /// An empty session that stays empty says so in the end.
    private var isEmpty: Bool { model.pane == nil && model.loaded && (model.hadTerminals || waited) }

    @ViewBuilder private var shell: some View {
        if let pane = model.pane, model.tab != nil, isBlock, width != .regular {
            BlockScreen(machine: there, id: pane, onSwipe: { swiped($0, from: pane) }, onFocus: {}).id(pane)
        } else if let h = model.unknownHost, width != .regular {
            Unknown(host: h, fleet: fleet)
        } else if let pane = model.pane, let tab = model.tab {
            Raised(pane: model.model(pane), tree: width == .regular ? tab.tree : .pane(pane)) {
                if width == .regular {
                    PaneTreeView(tree: tab.tree, model: model, fleet: fleet)
                } else {
                    ZStack { PaneView(model: model.model(pane)).id(pane).transition(Paging(still: still) { model.goesOn ? 1 : -1 }) }
                        // Under all terminals it is put in place, and grows from there.
                        .animation(overview ? nil : Motion.unless(still), value: pane)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !isBlock, model.unknownHost == nil { KeyRow(pane: model.model(pane), session: model, overview: { showAll(true) }, tab: actions.tab) }
            }
        } else if let p = model.problem {
            Stand(symbol: "exclamationmark.triangle", title: "Can’t Open the Session", detail: p) { Button("Try Again") { Task { await model.load() } } }
        } else if isEmpty {
            Stand(symbol: "terminal", title: "No Terminals", detail: String(localized: "All of its shells have ended.")) { Button("New Terminal") { problems.run { try await model.newTab() } } }
        } else { Color.clear }
    }

    private var actions: SessionPill.Actions {
        .init(overview: { showAll(true) }, message: { if let p = model.pane { model.model(p).composing = true } }, tab: { problems.run { try await model.newTab() } },
              right: { problems.run { try await model.split(.horizontal) } },
              down: { problems.run { try await model.split(.vertical) } },
              photos: { pickingPhotos = true }, files: { pickingFiles = true }, browse: { browsing = true },
              link: { if let p = model.pane { copy(machine.link(to: model.ref.session, pane: p)) } },
              close: { closing = model.pane }, rename: { name = model.name; renaming = true },
              open: { type in problems.run { try await model.open(type) } },
              transfers: { Transfers.shared.open() })
    }

    private func swiped(_ by: Int, from id: String) {
        if by < 0, model.order.first == id, width == .compact { selected = nil } else { withAnimation(Motion.unless(still)) { model.step(by) } }
    }

    private func attach(_ s: Set<String>) {
        for id in s where !model.isBlock(id) {
            let m = model.model(id)
            m.view.onSwipe = { swiped($0, from: id) }
            m.view.onCommand = command
            m.view.onFocus = { if model.pane != id { model.pane = id } }
        }
        model.show(s)
    }

    /// ⌘ and a letter from the key row, as in the Mac app.
    private func command(_ c: Character) -> Bool {
        switch c {
        case "k": CommandPalette.shared.toggle()
        case "t": actions.tab()
        case "d": actions.right()
        case "D": actions.down()
        case "w": actions.close()
        case "e": if let p = model.pane { model.model(p).composing = true }
        case "]": withAnimation(Motion.unless(still)) { model.step(1) }
        case "[": withAnimation(Motion.unless(still)) { model.step(-1) }
        default: return false
        }
        return true
    }

    // MARK: Files

    private func send(_ items: [PhotosPickerItem]) {
        problems.run {
            var files: [(String, URL)] = []
            for (i, item) in items.enumerated() {
                guard let d = try await item.loadTransferable(type: Data.self) else { continue }
                let kind = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try d.write(to: url)
                files.append(("photo-\(i + 1).\(kind)", url))
            }
            defer { files.forEach { try? FileManager.default.removeItem(at: $0.1) } }
            try await send(files)
        }
    }
    private func send(_ urls: [URL]) {
        problems.run {
            let opened = urls.filter { $0.startAccessingSecurityScopedResource() }
            defer { opened.forEach { $0.stopAccessingSecurityScopedResource() } }
            try await send(urls.map { ($0.lastPathComponent, $0) })
        }
    }
    /// The paths are typed for the shell, or the agent, that is there.
    private func send(_ files: [(String, URL)]) async throws {
        guard let pane = model.pane, !files.isEmpty else { return }
        let m = model.model(pane)
        sent = try await Transfers.shared.send(files.map { (name: $0.0, url: $0.1) }, to: machine.asked(for: pane).machine) { type($0, in: m) }
    }
    private func type(_ paths: [String], in m: PaneModel) {
        for p in paths.map({ MachineModel.quoted($0) + " " }) {
            if !m.composing { m.paste(p); continue }
            if let l = m.draft.last, !l.isWhitespace { m.draft += " " }
            m.draft += p
        }
    }
}

struct PaneView: View {
    let model: PaneModel
    var body: some View {
        Surface(view: model.view)
            .accessibilityLabel(model.title ?? "Terminal")
    }
    private struct Surface: UIViewRepresentable {
        let view: TerminalSurfaceView
        func makeUIView(context: Context) -> TerminalSurfaceView { view }
        func updateUIView(_ view: TerminalSurfaceView, context: Context) {}
    }
}

/// A tab as it is laid out on the Mac.
struct PaneTreeView: View {
    let tree: PaneTree
    let model: SessionModel
    let fleet: Fleet
    var body: some View {
        switch tree {
        case .pane(let id):
            Group {
                if model.isBlock(id) {
                    BlockScreen(machine: model.machine.runner(of: id) ?? model.machine, id: id, onSwipe: { _ in }, onFocus: { if model.pane != id { model.pane = id } })
                } else if model.machine.runner(of: id) == nil {
                    Unknown(host: model.machine.host(of: id) ?? "", fleet: fleet)
                } else { PaneView(model: model.model(id)) }
            }
            .id(id)
                // The one in use is told by the others being dimmed.
                .opacity(model.pane == id || model.tab?.tree.panes.count == 1 ? 1 : 0.6)
                .animation(Motion.quick, value: model.pane)
                .modifier(Unfolding(isNew: !model.isBlock(id) && !model.model(id).drawn))
        case .split(let axis, let f, let a, let b):
            GeometryReader { g in
                let across = axis == .horizontal
                let first = ((across ? g.size.width : g.size.height) - 1) * f
                let layout = across ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    PaneTreeView(tree: a, model: model, fleet: fleet).frame(width: across ? first : nil, height: across ? nil : first)
                    Rectangle().fill(.separator).frame(width: across ? 1 : nil, height: across ? nil : 1)
                    PaneTreeView(tree: b, model: model, fleet: fleet)
                }
            }
        }
    }
}

/// A terminal that was just made comes up in its place. Its frame is the final
/// one from the start: each size on the way there would be sent to the shell.
private struct Unfolding: ViewModifier {
    @State var isNew: Bool
    @State private var here = false
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        content
            .scaleEffect(here || !isNew || still ? 1 : 0.94).opacity(here || !isNew ? 1 : 0)
            .onAppear { withAnimation(Motion.unless(still)) { here = true } }
    }
}

/// In place of a terminal on a machine that isn't among those here. The user
/// adds it: a server's word is not enough to connect to another machine.
private struct Unknown: View {
    let host: String
    let fleet: Fleet
    @State private var adding = false
    var body: some View {
        let name = SessionLink(machine: host, session: "").machine
        Stand(symbol: "desktopcomputer.trianglebadge.exclamationmark", title: "On Another Machine", detail: String(localized: "This runs on \(name). Add it to your machines to use it here.")) {
            Button("Add \(name)") { adding = true }
        }
        .sheet(isPresented: $adding) { MachineEditor(machine: nil, fleet: fleet, host: host) }
    }
}

/// In place of a terminal that isn't there.
private struct Stand<Action: View>: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: String
    @ViewBuilder let action: Action
    var body: some View {
        GeometryReader { g in
            let y = g.size.height * 0.42
            Emblem(symbol: symbol).position(x: g.size.width / 2, y: y)
            VStack(spacing: 8) {
                Text(title).font(.title3.weight(.semibold)).foregroundStyle(Color.text)
                Text(detail).font(.subheadline).foregroundStyle(Color.detail)
                action.buttonStyle(Inked(wide: false)).padding(.top, 12)
            }
            .multilineTextAlignment(.center).frame(maxWidth: 320).frame(height: 150, alignment: .top).position(x: g.size.width / 2, y: y + 124)
        }
        .ignoresSafeArea()
    }
}
