import Foundation
import Observation

/// A machine as its server last described it, kept current by its events.
@MainActor @Observable
final class MachineModel: Identifiable {
    enum State: Equatable { case connecting, ready, lost(String) }

    private(set) var machine: Machine
    private(set) var state = State.connecting
    /// As the server lists them. It knows nothing of agents on other machines.
    private var listed: [Cx.SessionInfo] = []
    var sessions: [Cx.SessionInfo] {
        hosts.isEmpty ? listed : listed.map { s in
            var s = s
            s.agent = ([s.agent] + (s.hosts ?? [:]).keys.map { info($0)?.agent }).compactMap(\.self).min { Fleet.Group($0).rawValue < Fleet.Group($1).rawValue }
            return s
        }
    }
    /// What it is, as its server says, or else as its name tells.
    private(set) var kind = MachineKind.other
    /// The machines of the panes that run on another than this.
    private(set) var hosts: [String: String] = [:]
    @ObservationIgnored weak var fleet: Fleet?
    private(set) var panes: [String: Cx.PaneInfo] = [:]
    /// Those that are no terminals, and how often each has changed.
    private(set) var blocks: [String: BlockInfo] = [:]
    private(set) var blockChanges: [String: Int] = [:]
    /// The tabs of each session as the Mac arranges them.
    private(set) var tabs: [String: [SessionTab]] = [:]
    /// The list comes without layouts, so they are kept until a session changes.
    @ObservationIgnored private var layouts: [String: (updated: Date, layout: Data?)] = [:]
    /// Panes whose shells ended with the machine; opened, they come back.
    private(set) var saved: Set<String> = []
    /// Changes with every answer, for who keeps something made of it.
    private(set) var revision = 0
    nonisolated let id: UUID

    func name(of s: Cx.SessionInfo) -> String { Program.name(of: s, s.panes.compactMap(info)) }
    /// What runs in a pane, or the name the user gave its tab.
    func title(of pane: String, in tab: SessionTab) -> String {
        if tab.named, tab.tree.panes.count == 1 { return tab.title }
        return block(pane)?.name ?? Program.title(info(pane)) ?? tab.title
    }
    /// The terminal to show when a session is opened next.
    private(set) var wanted: [String: String] = [:]
    func go(to pane: String, in session: String) { wanted[session] = pane }
    /// Leaves what is on the screen for a pane of this machine.
    func show(pane: String) async throws {
        var home = sessions.first { $0.panes.contains(pane) }
        // It may be newer than the list.
        if home == nil {
            try await load()
            home = sessions.first { $0.panes.contains(pane) }
        }
        guard let home else { throw LinkError(String(localized: "That pane is not there any more.")) }
        go(to: pane, in: home.id)
        Watcher.shared.asked = .init(machine: id, session: home.id)
    }
    func link(to session: String, pane: String? = nil) -> String {
        SessionLink(machine: machine.linkName, session: session, pane: pane).text
    }
    func takeWanted(in session: String) -> String? { wanted.removeValue(forKey: session) }
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    @ObservationIgnored private var again = false
    @ObservationIgnored private var wake: CheckedContinuation<Void, Never>?

    init(_ machine: Machine) { self.machine = machine; id = machine.id }

    func update(_ m: Machine) { machine = m; stop(); start() }

    func start() {
        guard watch == nil else { return }
        state = .connecting
        watch = Task { [weak self] in
            var tries = 0
            while !Task.isCancelled {
                guard let self else { return }
                let began = Date()
                do { try await follow(); state = .connecting } catch is CancellationError { return } catch {
                    if Task.isCancelled { return }
                    // One that lasted is tried again at once, and quietly.
                    if began.timeIntervalSinceNow < -20 { tries = 0; state = .connecting }
                    else { state = .lost(error.localizedDescription) }
                }
                let wait = min(pow(2, Double(tries)), 30)
                tries += 1
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    func stop() {
        watch?.cancel(); watch = nil
        refreshing?.cancel(); refreshing = nil
        if case .ssh(let l) = machine.way { SSHLines.shared.drop(l.id) }
    }

    /// Now, and not when the pause between tries is over.
    func retry() { stop(); start() }

    private func follow() async throws {
        let c = try await machine.open()
        try await withTaskCancellationHandler {
            defer { c.close() }
            // Watching first, so nothing falls between it and the lists.
            var w = Cx.Request(op: .watch); w.on = true; w.others = true; w.device = Self.device; w.confirms = true
            _ = try await c.ask(w)
            try await load()
            state = .ready
            while let (kind, data) = try await c.next() {
                guard kind == .event else { continue }
                // Output comes often and changes one row only.
                switch try? JSONDecoder().decode(Cx.Event.self, from: data) {
                case let e? where e.event == .output: printed(e)
                case let e? where e.event == .browse:
                    offered(e)
                    // Heard, so it needn't be kept for when this is back.
                    if let d = try? JSONEncoder().encode(Cx.Request(op: .ping)) { c.send(.json, d) }
                case let e? where e.event == .block:
                    if let id = e.block { blockChanges[id, default: 0] += 1 }
                    if e.name == "notice" { Watcher.shared.noticed(e, on: self) }
                    // Another state may be another name in the list.
                    refresh()
                default: refresh()
                }
            }
            try Task.checkCancellation()
            throw LinkError("The connection was lost.")
        } onCancel: { c.close() }
    }

    /// This device, for a server to know where the user is. It says nothing of
    /// the device or its owner.
    static let device: String = {
        let key = "device"
        if let d = UserDefaults.standard.string(forKey: key) { return d }
        let d = UUID().uuidString
        UserDefaults.standard.set(d, forKey: key)
        return d
    }()

    /// Pages that a program there wants the user to see, the newest last.
    private(set) var offers: [Offer] = []
    private func offered(_ e: Cx.Event) {
        guard let what = Offer.read(e.text) else { return }
        if case .file(let path) = what { return Transfers.shared.offer(path, bytes: e.bytes, on: machine) }
        offers.removeAll { $0.what == what }
        offers.append(.init(what: what, machine: machine.name))
        // A program that keeps asking doesn't cover the screen.
        if offers.count > 3 { offers.removeFirst() }
    }
    func decline(_ o: Offer) { offers.removeAll { $0.id == o.id } }

    private func printed(_ e: Cx.Event) {
        guard let id = e.pane, panes[id] != nil else { return }
        panes[id]?.line = e.line; panes[id]?.changed = e.changed
        if let t = e.title, t != panes[id]?.title { panes[id]?.title = t }
    }

    /// Events come in bursts; one question answers them.
    func refresh() {
        guard refreshing == nil else { again = true; return }
        refreshing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard let self, !Task.isCancelled else { return }
            try? await load()
            guard !Task.isCancelled else { return }
            refreshing = nil
            if again { again = false; refresh() }
        }
    }

    private func load() async throws {
        let c = try await machine.open()
        defer { c.close() }
        let sessions = try await c.ask(.init(op: .sessions)).sessions ?? []
        if kind == .other {
            let said = (try? await c.ask(.init(op: .server)))?.server?.kind ?? .other
            kind = said == .other ? MachineKind(name: machine.name) ?? .other : said
        }
        let list = try await c.ask(.init(op: .list))
        var q = Cx.Request(op: .block)
        q.block = .init(.list)
        // An older server knows no blocks.
        let others = ((try? await c.ask(q))?.blocks ?? []).filter { $0.type != BlockContract.terminal.type && $0.terminal != true }
        var kept: [String: (updated: Date, layout: Data?)] = [:]
        // Also of a single terminal, which may be in a group.
        for s in sessions where !s.panes.isEmpty {
            if let l = layouts[s.id], l.updated == s.updated { kept[s.id] = l }
            else if let new = try? await c.ask(.init(op: .session, id: s.id)).sessions?.first { kept[s.id] = (new.updated, new.layout) }
        }
        try Task.checkCancellation()
        layouts = kept
        let live = Set((list.panes ?? []).map(\.id)).union(others.map(\.id))
        tabs = Dictionary(sessions.map { s in
            var s = s
            s.layout = kept[s.id]?.layout
            return (s.id, SessionLayout.tabs(s, live: live))
        }, uniquingKeysWith: { $1 })
        hosts = sessions.reduce(into: [:]) { all, s in if s.host == nil { all.merge(s.hosts ?? [:]) { a, _ in a } } }
        listed = sessions
        panes = Dictionary((list.panes ?? []).map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        blocks = Dictionary(others.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        saved = Set(list.saved ?? [])
        revision += 1
    }

    @discardableResult func ask(_ r: Cx.Request) async throws -> Cx.Reply {
        let c = try await machine.open()
        defer { c.close() }
        let reply = try await c.ask(r)
        refresh()
        return reply
    }

    /// A session with its layout.
    func session(_ id: String) async throws -> Cx.SessionInfo? {
        let c = try await machine.open()
        defer { c.close() }
        return try await c.ask(.init(op: .session, id: id)).sessions?.first
    }

    /// The user's other machines as this one sees them. An older server
    /// doesn't know the question, which is no problem worth telling.
    func others() async -> [Cx.MachineInfo] {
        guard state == .ready, case .tailscale = machine.way, let c = try? await machine.open() else { return [] }
        defer { c.close() }
        return (try? await c.ask(.init(op: .machines)))?.machines ?? []
    }

    // MARK: Changes


    func newSession(named name: String?, running command: String? = nil) async throws -> String {
        var r = Cx.Request(op: .new)
        r.label = name; r.text = command
        guard let s = try await ask(r).session else { throw LinkError("The server made no session.") }
        return s
    }
    /// Where a pane is: what is opened from it begins there.
    func folder(of pane: String) -> String? { info(pane)?.cwd ?? block(pane)?.state["folder"]?.text }
    func newTab(in session: String, like pane: String?) async throws -> String? {
        var r = Cx.Request(op: .tab)
        r.sessionID = session; r.cwd = pane.flatMap { hosts[$0] == nil ? folder(of: $0) : nil }
        return try await ask(r).pane
    }
    func split(_ pane: String, _ axis: Cx.Axis) async throws -> String? {
        if hosts[pane] != nil {
            let far = try asked(for: pane)
            var r = Cx.Request(op: .new)
            r.elsewhere = true; r.cwd = far.folder(of: pane)
            guard let new = try await far.ask(r).pane else { return nil }
            try await place(new, from: far, beside: pane, axis)
            return new
        }
        var r = Cx.Request(op: .split, id: pane)
        r.axis = axis
        return try await ask(r).pane
    }
    func rename(_ session: String, to name: String) async throws {
        var r = Cx.Request(op: .rename, id: session)
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        r.label = name.isEmpty ? nil : name
        try await ask(r)
    }
    /// The groups with tabs in them, of every session here.
    var groups: [SessionTab.Group] {
        var seen: Set<String> = []
        return sessions.flatMap { tabs[$0.id] ?? [] }.compactMap(\.group).filter { seen.insert($0.id).inserted }
    }
    /// The tabs that `panes` are in; no group takes them out of theirs.
    func move(_ panes: [String], in session: String, to group: SessionTab.Group?) async throws {
        var r = Cx.Request(op: .regroup, id: session)
        r.regroup = .init(panes: panes, group: group?.id, name: group?.name)
        try await ask(r)
    }
    /// In each session that has it, since every one is a record of its own.
    func rename(_ group: SessionTab.Group, to name: String) async throws {
        for (id, all) in tabs where all.contains(where: { $0.group?.id == group.id }) {
            var r = Cx.Request(op: .regroup, id: id)
            r.regroup = .init(group: group.id, name: name)
            try await ask(r)
        }
    }
    /// The end of what is on a terminal. An older server sends its whole
    /// history with it.
    func screen(_ pane: String, last: Int) async throws -> String {
        if hosts[pane] != nil { return try await asked(for: pane).screen(pane, last: last) }
        if blocks[pane] != nil { return try await view(of: pane).text(last: last) }
        let c = try await machine.open()
        defer { c.close() }
        var r = Cx.Request(op: .read, id: pane)
        r.lines = last
        return Self.end(of: try await c.ask(r).text ?? "", last)
    }
    nonisolated static func end(of text: String, _ last: Int) -> String {
        let lines = text.suffix(last * 400).split(separator: "\n", omittingEmptySubsequences: false).map { $0.replacing(/\s+$/, with: "") }
        guard let e = lines.lastIndex(where: { !$0.isEmpty }) else { return "" }
        return lines[...e].suffix(last).joined(separator: "\n")
    }
    /// The text and then return, apart: together an agent takes them for
    /// something pasted.
    func answer(_ text: String, in pane: String) async throws {
        if hosts[pane] != nil { return try await asked(for: pane).answer(text, in: pane) }
        var r = Cx.Request(op: .send, id: pane); r.device = Self.device
        if !text.isEmpty { r.text = text; try await ask(r); try await Task.sleep(for: .milliseconds(80)) }
        r.text = "\r"
        try await ask(r)
    }
    /// The terminal in it whose agent wants an answer.
    func waiting(in s: Cx.SessionInfo) -> String? { s.panes.first { info($0)?.agent?.phase == .attention } }
    func end(_ session: String) async throws {
        let far = listed.first { $0.id == session }?.hosts ?? [:]
        try await ask(.init(op: .end, id: session))
        try await endFar(far)
    }
    func close(pane: String) async throws {
        if hosts[pane] != nil { return try await closeFar(pane) }
        try await ask(.init(op: .kill, id: pane))
    }

    /// As one word of a shell.
    nonisolated static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
