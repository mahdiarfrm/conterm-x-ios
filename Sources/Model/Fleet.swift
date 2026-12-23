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
    @ObservationIgnored private let path = NWPathMonitor()
    @ObservationIgnored private var lastPath: [String]?
    /// Goes up when connections were dropped and may be made again.
    private(set) var reconnects = 0

    init(file: URL = .applicationSupportDirectory.appendingPathComponent("machines.json")) {
        self.file = file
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
    }

    private func pathChanged(_ now: [String]) {
        defer { lastPath = now }
        guard active, let lastPath, lastPath != now, now.first == "up" else { return }
        reconnect()
    }

    func reconnect() {
        machines.forEach { $0.retry() }
        reconnects += 1
    }

    /// The app is in front, or isn't. In the background iOS stops it and its
    /// sockets die, and a phone in a pocket must not hold a pane small.
    func setActive(_ on: Bool) {
        guard on != active else { return }
        active = on
        if on { machines.forEach { $0.start() }; reconnects += 1 }
        else { machines.forEach { $0.stop() } }
    }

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
