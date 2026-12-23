import Foundation
import Observation

/// A machine as its server last described it, kept current by its events.
@MainActor @Observable
final class MachineModel: Identifiable {
    enum State: Equatable { case connecting, ready, lost(String) }

    private(set) var machine: Machine
    private(set) var state = State.connecting
    private(set) var sessions: [Cx.SessionInfo] = []
    private(set) var panes: [String: Cx.PaneInfo] = [:]
    /// The tabs of each session as the Mac arranges them.
    private(set) var tabs: [String: [SessionTab]] = [:]
    /// The list comes without layouts, so they are kept until a session changes.
    @ObservationIgnored private var layouts: [String: (updated: Date, layout: Data?)] = [:]
    /// Panes whose shells ended with the machine; opened, they come back.
    private(set) var saved: Set<String> = []
    /// Changes with every answer, for who keeps something made of it.
    private(set) var revision = 0
    nonisolated let id: UUID

    func name(of s: Cx.SessionInfo) -> String { Program.name(of: s, s.panes.compactMap { panes[$0] }) }
    /// What runs in a pane, or the name the user gave its tab.
    func title(of pane: String, in tab: SessionTab) -> String {
        if tab.named, tab.tree.panes.count == 1 { return tab.title }
        return Program.title(panes[pane]) ?? tab.title
    }
    /// The terminal to show when a session is opened next.
    private(set) var wanted: [String: String] = [:]
    func go(to pane: String, in session: String) { wanted[session] = pane }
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
            var w = Cx.Request(op: .watch); w.on = true; w.device = Self.device
            _ = try await c.ask(w)
            try await load()
            state = .ready
            while let (kind, data) = try await c.next() {
                guard kind == .event else { continue }
                // Output comes often and changes one row only.
                switch try? JSONDecoder().decode(Cx.Event.self, from: data) {
                case let e? where e.event == .output: printed(e)
                case let e? where e.event == .browse: offered(e)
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

    /// What a program there wants the user to see, the newest last.
    private(set) var offers: [Offer] = []
    private func offered(_ e: Cx.Event) {
        guard let what = Offer.read(e.text) else { return }
        // Asked again, it may have changed since.
        offers.filter { $0.what == what }.forEach(decline)
        offers.append(.init(what, bytes: e.bytes, on: self))
        // A program that keeps asking doesn't cover the screen.
        while offers.count > 3 { decline(offers[0]) }
    }
    func decline(_ o: Offer) { o.discard(); offers.removeAll { $0 === o } }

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
        let list = try await c.ask(.init(op: .list))
        var kept: [String: (updated: Date, layout: Data?)] = [:]
        // A single terminal needs no arranging.
        for s in sessions where s.panes.count > 1 {
            if let l = layouts[s.id], l.updated == s.updated { kept[s.id] = l }
            else if let new = try? await c.ask(.init(op: .session, id: s.id)).sessions?.first { kept[s.id] = (new.updated, new.layout) }
        }
        try Task.checkCancellation()
        layouts = kept
        let live = Set((list.panes ?? []).map(\.id))
        tabs = Dictionary(sessions.map { s in
            var s = s
            s.layout = kept[s.id]?.layout
            return (s.id, SessionLayout.tabs(s, live: live))
        }, uniquingKeysWith: { $1 })
        self.sessions = sessions
        panes = Dictionary((list.panes ?? []).map { ($0.id, $0) }, uniquingKeysWith: { $1 })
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
    func newTab(in session: String, like pane: String?) async throws -> String? {
        var r = Cx.Request(op: .tab)
        r.sessionID = session; r.cwd = pane.flatMap { panes[$0]?.cwd }
        return try await ask(r).pane
    }
    func split(_ pane: String, _ axis: Cx.Axis) async throws -> String? {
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
    /// The end of what is on a terminal. An older server sends its whole
    /// history with it.
    func screen(_ pane: String, last: Int) async throws -> String {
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
        var r = Cx.Request(op: .send, id: pane); r.device = Self.device
        if !text.isEmpty { r.text = text; try await ask(r); try await Task.sleep(for: .milliseconds(80)) }
        r.text = "\r"
        try await ask(r)
    }
    /// The terminal in it whose agent wants an answer.
    func waiting(in s: Cx.SessionInfo) -> String? { s.panes.first { panes[$0]?.agent?.phase == .attention } }
    func end(_ session: String) async throws { try await ask(.init(op: .end, id: session)) }
    func close(pane: String) async throws { try await ask(.init(op: .kill, id: pane)) }

    /// Puts files on the machine and gives their paths there.
    func upload(_ files: [(name: String, url: URL)], progress: @escaping @MainActor (Double) -> Void) async throws -> [String] {
        let total = max(files.reduce(0) { $0 + ((try? FileManager.default.attributesOfItem(atPath: $1.url.path)[.size] as? Int) ?? 0) }, 1)
        var sent = 0, paths: [String] = []
        // A folder for each time: two photos of one name both stay.
        let folder = ".cache/conterm-x/uploads/" + UUID().uuidString.prefix(8).lowercased()
        for f in files {
            let c = try await machine.open()
            defer { c.close() }
            var r = Cx.Request(op: .pipe)
            r.text = Self.receive(folder, f.name)
            _ = try await c.ask(r)
            let file = try FileHandle(forReadingFrom: f.url)
            defer { try? file.close() }
            while let d = try file.read(upToCount: 1 << 16), !d.isEmpty {
                try await c.deliver(.input, d)
                sent += d.count
                progress(Double(sent) / Double(total))
            }
            c.send(.input, Data())
            var said = Data()
            while let (kind, d) = try await c.next() {
                if kind == .output { said += d }
                if kind == .json {
                    let r = try JSONDecoder().decode(Cx.Reply.self, from: d)
                    guard r.ok, r.exitCode ?? 0 == 0 else { throw LinkError(r.text.flatMap { $0.isEmpty ? nil : $0 } ?? r.error ?? "The file could not be written there.") }
                    break
                }
            }
            let path = String(decoding: said, as: UTF8.self).trimmingCharacters(in: .newlines)
            guard path.hasPrefix("/") else { throw LinkError("The connection was lost.") }
            paths.append(path)
        }
        return paths
    }

    /// Copies a file of the machine to this device. One that didn't arrive whole
    /// is not kept.
    func download(_ path: String, to: URL, progress: @escaping @MainActor (Int64) -> Void) async throws {
        let c = try await machine.open()
        defer { c.close() }
        try await withTaskCancellationHandler {
            try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            let part = to.appendingPathExtension("part")
            guard FileManager.default.createFile(atPath: part.path, contents: nil) else { throw LinkError("The file can't be saved here.") }
            defer { try? FileManager.default.removeItem(at: part) }
            let file = try FileHandle(forWritingTo: part)
            defer { try? file.close() }
            var r = Cx.Request(op: .pipe)
            // Nothing but a file: a pipe or a device might never end.
            r.text = "[ -f \(Self.quoted(path)) ] || { echo 'The file is not there any more.' >&2; exit 1; }; exec cat \(Self.quoted(path))"
            _ = try await c.ask(r)
            c.send(.input, Data())
            var got: Int64 = 0
            while let (kind, d) = try await c.next() {
                try Task.checkCancellation()
                if kind == .output { try file.write(contentsOf: d); got += Int64(d.count); progress(got) }
                if kind == .json {
                    let r = try JSONDecoder().decode(Cx.Reply.self, from: d)
                    guard r.ok, r.exitCode == 0 else { throw LinkError(r.text.flatMap { $0.isEmpty ? nil : $0 } ?? r.error ?? "The file could not be read there.") }
                    try? FileManager.default.removeItem(at: to)
                    try FileManager.default.moveItem(at: part, to: to)
                    return
                }
            }
            try Task.checkCancellation()
            throw LinkError("The connection was lost.")
        } onCancel: { c.close() }
    }

    nonisolated static func receive(_ folder: String, _ name: String) -> String {
        let n = quoted(name.replacingOccurrences(of: "/", with: "-"))
        return "d=\"$HOME\"/\(quoted(folder)); mkdir -p \"$d\" && cat > \"$d\"/\(n).part && mv \"$d\"/\(n).part \"$d\"/\(n) && printf '%s\\n' \"$d\"/\(n)"
    }
    /// As one word of a shell.
    nonisolated static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
