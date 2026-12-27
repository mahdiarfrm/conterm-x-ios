import Foundation

// A session is kept on one machine, and its panes may run on others. The server
// that keeps it knows only their places; this device goes to each machine
// itself, if the user has it here.

extension MachineModel {
    /// The name of the machine a pane of a session here runs on, as the Mac
    /// calls it, when that is another one.
    func host(of pane: String) -> String? { hosts[pane] }
    /// The machine a pane runs on; nil when it isn't one of those here.
    func runner(of pane: String) -> MachineModel? {
        guard let host = hosts[pane] else { return self }
        return fleet?.machine(at: host, besides: self)
    }
    func info(_ pane: String) -> Cx.PaneInfo? { runner(of: pane)?.panes[pane] }
    func block(_ pane: String) -> BlockInfo? { runner(of: pane)?.blocks[pane] }

    /// The machine to ask about a pane, or why there is none.
    func asked(for pane: String) throws -> MachineModel {
        if let m = runner(of: pane) { return m }
        throw LinkError(String(localized: "It runs on \(SessionLink(machine: hosts[pane] ?? "", session: "").machine), which isn’t among your machines."))
    }

    /// Opened over there, it gets its place here, or is ended again: nothing
    /// would lead to it.
    func place(_ pane: String, from far: MachineModel, beside: String, _ axis: Cx.Axis, type: String? = nil) async throws {
        var r = Cx.Request(op: .place)
        r.placement = .init(pane: pane, beside: beside, axis: axis, cwd: far.folder(of: beside), type: type, host: hosts[beside])
        do { try await ask(r) } catch {
            _ = try? await far.ask(.init(op: .kill, id: pane))
            throw error
        }
    }

    /// Ends a pane where it runs, and then its place here.
    func closeFar(_ pane: String) async throws {
        do { try await asked(for: pane).ask(.init(op: .kill, id: pane)) } catch {
            // One that has ended already still has its place.
            guard error.localizedDescription.hasPrefix("no such pane") else { throw error }
        }
        await leavePlace(of: pane)
    }
    /// An app that shows the session may have been quicker.
    func leavePlace(of pane: String) async { _ = try? await ask(.init(op: .kill, id: pane)) }

    /// Of a session that ended here: what still runs on other machines.
    func endFar(_ far: [String: String]) async throws {
        var left: Set<String> = []
        for (pane, host) in far {
            do {
                guard let m = fleet?.machine(at: host, besides: self) else { throw LinkError("") }
                try await m.ask(.init(op: .kill, id: pane))
            } catch where error.localizedDescription.hasPrefix("no such pane") {} catch { left.insert(SessionLink(machine: host, session: "").machine) }
        }
        guard left.isEmpty else { throw LinkError(String(localized: "The session has ended, but some of it still runs on \(left.sorted().formatted()).")) }
    }
}

extension Fleet {
    /// The machine that `host` means, as `cx -S` takes it. Reached in the same
    /// way it is surely the one; reached in another it is, unless `host` names
    /// a user, who has a server of their own.
    func machine(at host: String, besides keeper: MachineModel) -> MachineModel? {
        let link = SessionLink(machine: host, session: ""), all = machines.filter { $0 !== keeper && $0.machine.has(link) }
        if host.hasPrefix(Tailscale.scheme) {
            return all.first { if case .tailscale = $0.machine.way { true } else { false } } ?? all.first
        }
        let user = host.lastIndex(of: "@").map { String(host[..<$0]) }
        return all.first { if case .ssh(let l) = $0.machine.way { user == nil || l.username == user } else { false } } ?? (user == nil ? all.first : nil)
    }
}
