import SwiftUI
import GameController

/// Search or run: every terminal, command, agent and machine by its name. The
/// state of it, which any screen may open.
@MainActor @Observable
final class CommandPalette {
    static let shared = CommandPalette()

    /// What can be looked through alone. The files are the phone's own: the Mac
    /// app has the Finder for them.
    enum List: CaseIterable, Identifiable {
        case commands, terminals, agents, machines, files
        var id: Self { self }
        var title: String {
            switch self {
            case .commands: String(localized: "Commands"); case .terminals: String(localized: "Terminals")
            case .agents: String(localized: "Agents"); case .machines: String(localized: "Machines")
            case .files: String(localized: "Files")
            }
        }
        var symbol: String { switch self { case .commands: "command"; case .terminals: "square.stack"; case .agents: "sparkles"; case .machines: "network"; case .files: "folder" } }
        /// Short, as the name of the list stands beside it.
        var prompt: LocalizedStringKey { switch self { case .machines: "Start on…"; case .files: "Browse…"; default: "Search" } }
    }

    /// The session on the screen, and what it can do.
    struct Session {
        let model: SessionModel
        let actions: SessionPill.Actions
        let step: (Int) -> Void
        let show: (String) -> Void
    }

    private(set) var isOpen = false
    var list: List? { didSet { if list != oldValue { query = ""; picked = 0 } } }
    var query = "" { didSet { if query != oldValue { picked = 0 } } }
    /// The row that Return runs.
    var picked = 0
    /// Opened from a keyboard, it takes it over.
    private(set) var typing = false
    @ObservationIgnored var sessions: [SessionRef: Session] = [:]
    /// The terminal that had the keyboard, to have it back.
    @ObservationIgnored private weak var typedIn: UIView?

    /// Panes in the order they were last looked at.
    @ObservationIgnored private(set) var visited = UserDefaults.standard.stringArray(forKey: "visited") ?? []
    func visit(_ pane: String) {
        guard visited.first != pane else { return }
        visited = [pane] + visited.filter { $0 != pane }.prefix(29)
        UserDefaults.standard.set(visited, forKey: "visited")
    }

    func open(typing: Bool = false) {
        // What lies over the whole app would hide it.
        guard !isOpen, UIApplication.shared.front?.rootViewController?.presentedViewController == nil else { return }
        let responder = UIApplication.shared.front?.firstTerminal
        typedIn = responder
        list = nil; query = ""; picked = 0; self.typing = typing
        if !typing { _ = responder?.resignFirstResponder() }
        withAnimation(Motion.unless(UIAccessibility.isReduceMotionEnabled)) { isOpen = true }
    }
    func toggle() { if isOpen { close() } else { open(typing: true) } }
    func close(keepsKeyboard: Bool = true) {
        guard isOpen else { return }
        withAnimation(Motion.unless(UIAccessibility.isReduceMotionEnabled)) { isOpen = false }
        if keepsKeyboard, let v = typedIn, v.window != nil { v.becomeFirstResponder() }
        else { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        typedIn = nil
    }
}

private extension UIApplication {
    var front: UIWindow? { connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first }
}
private extension UIView {
    var firstTerminal: UIView? {
        if self is TerminalSurfaceView, isFirstResponder { return self }
        return subviews.lazy.compactMap(\.firstTerminal).first
    }
}

/// One thing that can be found.
struct PaletteItem: Identifiable {
    enum Mark { case symbol(String), pane(Cx.PaneInfo?) }
    let id: String
    let mark: Mark
    let title: String
    var detail: String?
    /// At the far end: a shortcut, or how many there are.
    var note: String?
    var state = Fleet.Group.idle
    var opens = false
    var isDestructive = false
    /// Other words for it.
    var also: [String] = []
    /// Whether the terminal has the keyboard back after it.
    var keepsKeyboard = false
    /// Nil where it leads to a list, and the palette stays.
    var list: CommandPalette.List?
    var run: () -> Void = {}
}

/// Over everything else, where the palette is while it is open. What it opens
/// that belongs to no session is shown from here.
struct PaletteLayer: View {
    let fleet: Fleet
    @Binding var selected: SessionRef?
    let rows: RowFrames
    @State private var palette = CommandPalette.shared
    @State private var sheet: Sheet?
    @State private var problems = Problems()
    @AppStorage(Look.key) private var look = Look.dark
    @Environment(\.accessibilityReduceMotion) private var still

    private enum Sheet: Identifiable, Hashable { case machines, settings, add, files(UUID); var id: Self { self } }
    private struct Block: Identifiable { var heading: String? = nil, items: [PaletteItem]; var id: String { heading ?? "" } }

    var body: some View {
        ZStack {
            Color.clear.allowsHitTesting(false)
                .sheet(item: $sheet) { s in
                    switch s {
                    case .machines: MachinesView(fleet: fleet)
                    case .settings: SettingsView()
                    case .add: MachineEditor(machine: nil, fleet: fleet)
                    case .files(let id): if let m = fleet[id] { FileBrowser(machine: m, start: nil) }
                    }
                }
                .shows(problems)
                .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: palette.isOpen) { $1 }
            if palette.isOpen {
                Color.black.opacity(0.32).ignoresSafeArea().contentShape(.rect).onTapGesture { palette.close() }
                    .accessibilityHidden(true).transition(.opacity)
                panel.transition(still ? .opacity : .offset(y: -14).combined(with: .scale(scale: 0.95, anchor: .top)).combined(with: .opacity))
            }
        }
        #if DEBUG
        .task {
            for await step in Staging.steps() {
                let p = step.split(separator: "@").map(String.init)
                switch p[0] {
                case "palette": if palette.isOpen { palette.close() } else { palette.open() }
                case "commandk": palette.toggle()
                case "find": palette.query = p.count > 1 ? p[1] : ""
                case "pick": if let i = blocks.flatMap(\.items).first(where: { $0.id.hasPrefix(p.last ?? "") }) { run(i) }
                case "list": withAnimation(Motion.unless(still)) { palette.list = CommandPalette.List.allCases.first { "\($0)" == p.last } }
                default: break
                }
            }
        }
        #endif
    }

    private var panel: some View {
        let blocks = blocks
        return PalettePanel(palette: palette, headings: blocks.map(\.heading), blocks: blocks.map(\.items), run: run)
    }

    private func run(_ i: PaletteItem) {
        if let l = i.list { withAnimation(Motion.unless(still)) { palette.list = l }; return }
        palette.close(keepsKeyboard: i.keepsKeyboard)
        i.run()
    }

    // MARK: What there is

    private var session: CommandPalette.Session? { selected.flatMap { palette.sessions[$0] } }

    private var blocks: [Block] {
        let q = palette.query.trimmingCharacters(in: .whitespaces)
        func found(_ all: [PaletteItem]) -> [Block] {
            let r = q.isEmpty ? all : Array(Finder.best(all, for: q, title: \.title, also: { $0.also + [$0.detail ?? ""] }).prefix(40))
            return r.isEmpty ? [] : [.init(items: r)]
        }
        switch palette.list {
        case .commands: return found(commands + (q.isEmpty ? [] : settings))
        case .terminals: return found(terminals)
        case .agents: return found(agents)
        case .machines: return found(machines)
        case .files: return found(places)
        case nil:
            guard q.isEmpty else { return found(terminals + commands + machines + settings) }
            let recent = recent
            return [.init(items: lists)] + (recent.isEmpty ? [] : [.init(heading: String(localized: "Recent"), items: recent)])
        }
    }

    private var lists: [PaletteItem] {
        let calls = agents.filter { $0.state == .waiting }.count
        let places = places
        return CommandPalette.List.allCases.compactMap { l -> PaletteItem? in
            if l == .files, places.count < 2 {
                // With one place to look in, there is nothing to choose.
                return places.first.map { p in .init(id: "list \(l)", mark: .symbol(l.symbol), title: l.title, run: p.run) }
            }
            return .init(id: "list \(l)", mark: .symbol(l.symbol), title: l.title, note: l == .agents && calls > 0 ? String(localized: "\(calls) waiting") : nil,
                  state: l == .agents && calls > 0 ? .waiting : .idle, opens: true, list: l)
        } + [transfers]
    }

    private var transfers: PaletteItem {
        let n = Transfers.shared.active.count
        return .init(id: "transfers", mark: .symbol("arrow.up.arrow.down"), title: String(localized: "Transfers"), note: n > 0 ? "\(n)" : nil,
                     also: ["downloads uploads history"]) { Transfers.shared.open() }
    }

    /// Where files can be looked through: the folder of the terminal on the
    /// screen, and the home folder of every other machine.
    private var places: [PaletteItem] {
        var all: [PaletteItem] = []
        let here = session.flatMap { s in s.model.pane == nil ? nil : s }
        if let here, let m = selected.flatMap({ fleet[$0.machine] }) {
            all.append(.init(id: "files here", mark: .symbol("folder"), title: m.machine.name, detail: String(localized: "Folder of the terminal"), run: here.actions.browse))
        }
        return all + fleet.machines.filter { $0.state == .ready && (here == nil || $0.id != selected?.machine) }.map { m in
            .init(id: "files \(m.id)", mark: .symbol("folder"), title: m.machine.name, detail: String(localized: "Home folder")) { sheet = .files(m.id) }
        }
    }

    /// Those that call come first, then the ones looked at last.
    private var recent: [PaletteItem] {
        let here = session?.model.pane.map { "pane \($0)" }, all = terminals.filter { $0.id != here }
        let places = Dictionary(palette.visited.enumerated().map { ("pane \($1)", $0) }, uniquingKeysWith: { a, _ in a })
        func place(_ i: PaletteItem) -> Int { i.state == .waiting ? -2 : i.state == .done ? -1 : places[i.id] ?? .max }
        return Array(all.enumerated().sorted { (place($0.element), $0.offset) < (place($1.element), $1.offset) }.map(\.element).prefix(4))
    }

    private var terminals: [PaletteItem] {
        Fleet.grouped(fleet.items()).flatMap(\.1).flatMap { i -> [PaletteItem] in
            guard let m = fleet[i.machine] else { return [] }
            let name = m.name(of: i.session), isHere = i.ref == selected
            return (m.tabs[i.session.id] ?? []).flatMap { t in
                t.tree.panes.map { p in
                    let info = m.info(p), title = m.title(of: p, in: t)
                    let known = [name == title ? nil : name, Program.place(info, under: title), fleet.machines.count > 1 ? m.machine.name : nil].compactMap(\.self)
                    return .init(id: "pane \(p)", mark: .pane(info), title: title, detail: known.isEmpty ? nil : known.joined(separator: " · "),
                                 state: .init(info?.agent), also: [name, m.machine.name, info?.cwd ?? "", info?.agent?.tool ?? "", t.group?.name ?? "", i.session.number.map { "#\($0)" } ?? ""], keepsKeyboard: isHere) {
                        if isHere, let session { return session.show(p) }
                        m.go(to: p, in: i.session.id)
                        selected = i.ref
                    }
                }
            }
        }
    }

    private var agents: [PaletteItem] {
        let all = terminals.filter { if case .pane(let p) = $0.mark { p?.agent != nil } else { false } }
        return Fleet.Group.allCases.flatMap { g in all.filter { $0.state == g } }.map { i in
            var i = i
            i.note = i.state == .idle ? nil : i.state.name
            return i
        }
    }

    private var machines: [PaletteItem] {
        fleet.machines.map { m in
            let ready = m.state == .ready
            return .init(id: "machine \(m.id)", mark: .symbol("desktopcomputer"), title: m.machine.name,
                         detail: ready ? String(localized: "New session") : m.state == .connecting ? String(localized: "Connecting") : String(localized: "Not connected. Tap to try again"),
                         note: ready && !m.sessions.isEmpty ? "\(m.sessions.count)" : nil, also: [String(localized: "New session")]) {
                if ready { start(on: m) } else { m.retry() }
            }
        } + [.init(id: "add", mark: .symbol("plus"), title: String(localized: "Add Machine")) { sheet = .add }]
    }

    private func start(on m: MachineModel) {
        problems.run {
            let ref = SessionRef(machine: m.id, session: try await m.newSession(named: nil))
            rows.isNew = ref
            selected = ref
        }
    }

    private func command(_ title: String, _ symbol: String, key: String? = nil, also: String = "", keyboard: Bool = false, destructive: Bool = false, _ run: @escaping () -> Void) -> PaletteItem {
        .init(id: "command \(title)", mark: .symbol(symbol), title: title, note: GCKeyboard.coalesced == nil ? nil : key, isDestructive: destructive, also: [also], keepsKeyboard: keyboard, run: run)
    }

    private var commands: [PaletteItem] {
        var all: [PaletteItem] = []
        if let s = session, let pane = s.model.pane {
            let a = s.actions
            all += [
                command(String(localized: "New Tab"), "plus", key: "⌘T", also: "terminal open", keyboard: true, a.tab),
                command(String(localized: "Split Right"), "rectangle.split.2x1", key: "⌘D", also: "pane", keyboard: true, a.right),
                command(String(localized: "Split Down"), "rectangle.split.1x2", key: "⇧⌘D", also: "pane", keyboard: true, a.down),
                command(String(localized: "All Terminals"), "square.grid.2x2", key: "⇧⌘\\", also: "overview", a.overview),
                command(String(localized: "Show Files Beside"), "folder", also: "folder block browse") { problems.run { try await s.model.open("files") } },
                command(String(localized: "Review Changes"), "arrow.triangle.branch", also: "git diff comment agent") { problems.run { try await s.model.open("review") } },
                command(String(localized: "To Do"), "checkmark.rectangle.stack", also: "list tasks agent next") { problems.run { try await s.model.open("todo") } },
                command(String(localized: "Checks"), "checkmark.seal", also: "tests build run fails agent") { problems.run { try await s.model.open("checks") } },
                command(String(localized: "Copy Tab Link"), "link", also: "share", keyboard: true, a.link),
                command(String(localized: "Rename Session"), "pencil", a.rename),
            ]
            // For who types, and only a terminal is typed in.
            if !s.model.isBlock(pane) {
                all += [
                command(String(localized: "Write a Message"), "square.and.pencil", key: "⌘E", also: "compose dictate", a.message),
                command(String(localized: "Send Photo"), "photo", also: "upload image video", a.photos),
                command(String(localized: "Send File"), "doc", also: "upload", a.files),
                command(String(localized: "Clear Screen"), "eraser", keyboard: true) { s.model.model(pane).view.clearScreen() },
                ]
            }
            if s.model.order.count > 1 {
                all += [command(String(localized: "Next Terminal"), "arrow.right", key: "⌘]", keyboard: true) { s.step(1) },
                        command(String(localized: "Previous Terminal"), "arrow.left", key: "⌘[", keyboard: true) { s.step(-1) }]
            }
        }
        let ready = fleet.machines.filter { $0.state == .ready }
        all += ready.map { m in
            var c = command(String(localized: "New Session"), "macwindow.badge.plus", key: "⌘N", also: "start " + m.machine.name) { start(on: m) }
            if ready.count > 1 { c = .init(id: "new \(m.id)", mark: c.mark, title: c.title, detail: m.machine.name, also: c.also, run: c.run) }
            return c
        }
        let places = places
        all += places.map { p in
            .init(id: "browse \(p.id)", mark: p.mark, title: String(localized: "Browse Files"), detail: places.count > 1 ? p.title : nil, also: ["download folder finder manager"], run: p.run)
        }
        all += [transfers,
                command(String(localized: "Machines"), "desktopcomputer", key: "⇧⌘M", also: "hosts") { sheet = .machines },
                command(String(localized: "Settings"), "gearshape", key: "⌘,", also: "preferences") { sheet = .settings }]
        if let s = session, s.model.pane != nil {
            all.append(command(String(localized: "Close Terminal"), "xmark", key: "⌘W", also: "end", destructive: true, s.actions.close))
        }
        return all
    }

    /// Only for who asks for them: they would bury what is used every day.
    private var settings: [PaletteItem] {
        Look.allCases.map { l in
            let name = switch l { case .dark: String(localized: "Dark"); case .light: String(localized: "Light"); case .system: String(localized: "Automatic") }
            return .init(id: "look \(name)", mark: .symbol(look == l ? "checkmark" : "circle.lefthalf.filled"), title: String(localized: "Appearance: \(name)"),
                         also: ["theme color scheme mode"], keepsKeyboard: true) { look = l }
        }
    }
}

/// The shape the Mac app's has: the field is a capsule of its own, and what it
/// finds hangs under it in a second panel that hugs its rows.
private struct PalettePanel: View {
    @Bindable var palette: CommandPalette
    let headings: [String?]
    let blocks: [[PaletteItem]]
    let run: (PaletteItem) -> Void
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    private struct Size {
        let isWide: Bool
        var field: CGFloat { isWide ? 76 : 62 }
        var corner: CGFloat { isWide ? 36 : 31 }
        var pad: CGFloat { isWide ? 12 : 9 }
        var inset: CGFloat { isWide ? 18 : 15 }
        var gap: CGFloat { isWide ? 11 : 9 }
        /// Concentric with the panel.
        var row: CGFloat { corner - pad }
    }
    private var all: [PaletteItem] { blocks.flatMap(\.self) }

    var body: some View {
        GeometryReader { g in
            let size = Size(isWide: g.size.width >= 600)
            VStack(spacing: size.gap) {
                field(size)
                    .glassEffect(.regular.tint(.frost).interactive(), in: .capsule).modifier(Edged(shape: .capsule))
                    .zIndex(1)
                results(size)
                    .clipShape(.rect(cornerRadius: size.corner, style: .continuous))
                    .glassEffect(.regular.tint(.frost), in: .rect(cornerRadius: size.corner, style: .continuous))
                    .modifier(Edged(shape: RoundedRectangle(cornerRadius: size.corner, style: .continuous)))
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 12).padding(.bottom, 12)
            .padding(.top, size.isWide ? max(12, min(140, (g.size.height - 540) * 0.5)) : 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .animation(Motion.unless(still), value: all.map(\.id))
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, back)
        .onAppear { if palette.typing { focused = true } }
    }

    /// One step up: the search, the list, and then all of it.
    private func back() {
        if palette.list != nil { withAnimation(Motion.unless(still)) { palette.list = nil } } else { palette.close() }
    }
    private func move(_ by: Int) -> KeyPress.Result {
        let n = all.count
        if n > 0 { palette.picked = (palette.picked + by + n) % n }
        return .handled
    }

    // MARK: The field

    private func field(_ size: Size) -> some View {
        HStack(spacing: 10) {
            if let l = palette.list {
                Button(action: back) {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.caption2.weight(.bold)).foregroundStyle(Color.detail)
                        Label(l.title, systemImage: l.symbol).labelStyle(.titleAndIcon).font(.subheadline.weight(.medium))
                    }
                    .padding(.horizontal, 12).frame(height: size.field - 24).background(Color.primary.opacity(0.1), in: .capsule).contentShape(.capsule).fixedSize()
                }
                .buttonStyle(Pressed(depth: 0.94)).accessibilityLabel("\(l.title), back to everything")
                .transition(.swap)
            }
            TextField("", text: $palette.query, prompt: Text(palette.list?.prompt ?? "Search or Run").foregroundStyle(Color.detail))
                .font(size.isWide ? .title2 : .title3).tint(.primary).focused($focused)
                .submitLabel(.go).autocorrectionDisabled().textInputAutocapitalization(.never)
                .onSubmit { if all.indices.contains(palette.picked) { run(all[palette.picked]) } else { focused = true } }
                .onKeyPress(.downArrow) { move(1) }.onKeyPress(.upArrow) { move(-1) }
                .onKeyPress(.escape) { back(); return .handled }
                .frame(maxHeight: .infinity).accessibilityLabel("Search or Run")
            if focused || !palette.query.isEmpty {
                Button { if palette.query.isEmpty { palette.close() } else { palette.query = "" } } label: {
                    Image(systemName: "xmark").font(.body.weight(.medium)).foregroundStyle(Color.detail).frame(width: 44, height: 44).contentShape(.rect)
                }
                .buttonStyle(Pressed(depth: 0.9)).accessibilityLabel(palette.query.isEmpty ? "Close" : "Clear").transition(.swap)
            } else {
                Image(systemName: "magnifyingglass").font(.title3).foregroundStyle(Color.detail).frame(width: 44, height: 44)
                    .contentShape(.rect).onTapGesture { focused = true }.accessibilityHidden(true).transition(.swap)
            }
        }
        .padding(.leading, palette.list == nil ? size.pad + size.inset : 12).padding(.trailing, 10)
        .frame(height: size.field)
        .animation(Motion.unless(still, Motion.quick), value: focused).animation(Motion.unless(still, Motion.quick), value: palette.query.isEmpty)
    }

    // MARK: What it finds

    private func results(_ size: Size) -> some View {
        let starts = blocks.reduce(into: [0]) { $0.append($0.last! + $1.count) }
        return UpTo(height: size.isWide ? 436 : 640) {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if all.isEmpty {
                            Text(palette.query.isEmpty ? "Nothing Here" : "No Matches").foregroundStyle(Color.detail)
                                .frame(maxWidth: .infinity).frame(height: 56)
                        }
                        ForEach(blocks.indices, id: \.self) { b in
                            if let h = headings[b] {
                                Text(h).font(.footnote.weight(.semibold)).foregroundStyle(Color.detail)
                                    .padding(.horizontal, size.inset).padding(.top, 12).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
                            }
                            ForEach(Array(blocks[b].enumerated()), id: \.element.id) { n, i in
                                row(i, isPicked: focused && starts[b] + n == palette.picked, size).id(i.id).transition(.opacity)
                            }
                        }
                    }
                    .padding(size.pad)
                }
                .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
                .onChange(of: palette.picked) { _, n in if all.indices.contains(n) { reader.scrollTo(all[n].id) } }
            }
        }
    }

    private func row(_ i: PaletteItem, isPicked: Bool, _ size: Size) -> some View {
        Button { run(i) } label: {
            HStack(spacing: 14) {
                Group {
                    switch i.mark {
                    case .symbol(let s): Image(systemName: s).font(.system(size: 18)).frame(width: Grid.icon, height: Grid.icon)
                    case .pane(let p): PaneMark(info: p)
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(i.title).truncationMode(.middle)
                    if let d = i.detail { Text(d).font(.footnote).foregroundStyle(Color.detail) }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if let n = i.note {
                    HStack(spacing: 6) {
                        if i.state == .waiting || i.state == .done { Circle().fill(i.state.tint).frame(width: 7, height: 7) }
                        Text(n)
                    }
                    .font(.subheadline).foregroundStyle(Color.detail).lineLimit(1).fixedSize()
                }
                if i.opens { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.detail) }
            }
            .foregroundStyle(i.isDestructive ? Color.red : .primary)
            .padding(.horizontal, size.inset).frame(minHeight: i.detail == nil ? 48 : 58)
            .background(Color.primary.opacity(isPicked ? 0.12 : 0), in: .rect(cornerRadius: size.row, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(Pressed()).accessibilityElement(children: .combine).accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}
