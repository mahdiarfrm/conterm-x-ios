import Foundation
import Network
import Observation

/// The user's machines, and all their sessions together.
@MainActor @Observable
final class Fleet {
    static let shared = Fleet()

    private(set) var machines: [MachineModel] = []
    @ObservationIgnored private let file: URL
    @ObservationIgnored private var active = false
    var isActive: Bool { active }
    @ObservationIgnored private let path = NWPathMonitor()
    @ObservationIgnored private var lastPath: [String]?
    /// Goes up when connections were dropped and may be made again.
    private(set) var reconnects = 0

    init(file: URL = .applicationSupportDirectory.appendingPathComponent("machines.json"), tailnet: Tailnet = .shared) {
        self.file = file; self.tailnet = tailnet
        if let d = try? Data(contentsOf: file), let all = try? JSONDecoder().decode([Machine].self, from: d) {
            machines = all.map(MachineModel.init)
        }
        // From Wi-Fi to cellular, or the VPN going up: what is open is dead
        // and won't say so for minutes.
        path.pathUpdateHandler = { [weak self] p in
            let now = [p.status == .satisfied ? "up" : "down"] + p.availableInterfaces.map(\.name)
            Task { @MainActor in self?.pathChanged(now) }
        }
        path.start(queue: .main)
        tailnet.changed = { [weak self] in
            guard let self, active else { return }
            // Signed in, who couldn't be reached may be; signed out, all go
            // another way.
            let lost = tailnet.isLost, again = machines.filter { m in
                if case .lost = m.state { return true }
                if case .tailscale = m.machine.way { return lost }
                return false
            }
            again.forEach { $0.retry() }
            if !again.isEmpty { reconnects += 1 }
        }
    }
    @ObservationIgnored private let tailnet: Tailnet

    private func pathChanged(_ now: [String]) {
        defer { lastPath = now }
        tailnet.offline = now.first == "down"
        guard active, let lastPath, lastPath != now, now.first == "up" else { return }
        reconnect()
    }

    func reconnect() {
        tailnet.wake()
        machines.forEach { $0.retry() }
        reconnects += 1
    }

    /// The app is in front, or isn't. In the background iOS stops it and its
    /// sockets die, and a phone in a pocket must not hold a pane small.
    func setActive(_ on: Bool) {
        guard on != active else { return }
        active = on
        // The node first, so that machines wait for it and don't go round it.
        if on { tailnet.resume(); machines.forEach { $0.start() }; reconnects += 1 }
        else { machines.forEach { $0.stop() } }
    }

    /// In front again. If the machines were kept meanwhile, the terminals on the
    /// screen were not.
    func comeBack() { if active { reconnects += 1 } else { setActive(true) } }

    subscript(_ id: UUID) -> MachineModel? { machines.first { $0.id == id } }

    func save(_ m: Machine) {
        if let old = self[m.id] { old.update(m) } else {
            let new = MachineModel(m)
            machines.append(new)
            if active { new.start() }
        }
        write()
    }

    func remove(_ m: MachineModel) {
        m.stop()
        machines.removeAll { $0 === m }
        if case .ssh(let l) = m.machine.way { try? KeyStore.shared.delete(for: l.id) }
        write()
    }

    // MARK: Machines to add

    /// Signed in here, the tailnet is known. With the Tailscale app, a phone
    /// can't ask it; the machines it is connected to can.
    private(set) var found: [Cx.MachineInfo] = []
    private(set) var looking = false
    /// Changes when there is someone new to ask.
    var asked: [String] { tailnet.phase == .running ? ["tailnet"] + tailnet.asked : machines.filter { $0.state == .ready }.map(\.id.uuidString) }
    var offered: [Cx.MachineInfo] { Self.offered(found, besides: machines.map(\.machine)) }

    func look() async {
        looking = true
        defer { looking = false }
        if tailnet.phase == .running {
            let all = await tailnet.open()
            if !Task.isCancelled { found = all }
            return
        }
        let asking = machines.map { m in Task { await m.others() } }
        var all: [Cx.MachineInfo] = []
        for t in asking { all += await t.value }
        if !Task.isCancelled { found = all }
    }

    func add(_ m: Cx.MachineInfo) { save(.init(name: m.name, way: .tailscale(name: m.name, port: TCPLink.port))) }

    /// The open ones, each once, without those that are here by their short
    /// or full name.
    nonisolated static func offered(_ found: [Cx.MachineInfo], besides have: [Machine]) -> [Cx.MachineInfo] {
        func short(_ s: String) -> String { Tailnet.plain(s.lowercased().split(separator: ".").first.map(String.init) ?? s) }
        var seen = Set(have.compactMap { m in if case .tailscale(let n, _) = m.way { short(n) } else { nil } })
        return found.map { var m = $0; m.name = Tailnet.plain(m.name); return m }.filter { $0.open && seen.insert(short($0.name)).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func write() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(machines.map(\.machine)).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // MARK: Sessions

    struct Item: Identifiable, Hashable {
        var machine: UUID
        var session: Cx.SessionInfo
        var ref: SessionRef { .init(machine: machine, session: session.id) }
        var id: SessionRef { ref }
        static func == (a: Item, b: Item) -> Bool { a.machine == b.machine && a.session == b.session }
        func hash(into h: inout Hasher) { h.combine(ref) }
    }

    enum Group: Int, CaseIterable, Identifiable {
        case waiting, working, done, idle
        var id: Int { rawValue }
        init(_ a: Cx.Agent?) {
            self = switch a?.phase { case .attention: .waiting; case .working: .working; case .ready: .done; case nil: .idle }
        }
    }

    static func grouped(_ items: [Item]) -> [(Group, [Item])] {
        let by = Dictionary(grouping: items) { Group($0.session.agent) }
        return Group.allCases.compactMap { g in by[g].map { (g, $0.sorted { $0.session.updated > $1.session.updated }) } }
    }

    func items(on machine: UUID? = nil) -> [Item] {
        machines.filter { machine == nil || $0.id == machine }.flatMap { m in m.sessions.map { Item(machine: m.id, session: $0) } }
    }
}

struct SessionRef: Hashable, Codable, Sendable { var machine: UUID; var session: String }
