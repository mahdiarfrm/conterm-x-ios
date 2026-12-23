import Foundation

/// What agents were last seen doing, and what is new when they are looked at
/// again. Kept between launches, without names.
struct Watch: Codable, Equatable {
    struct Known: Codable, Equatable {
        var phase: LiveState.Phase
        /// When it started to work, if that was seen.
        var since: Date?
        var finished: Date?
    }
    struct News: Equatable { var ref: SessionRef, phase: LiveState.Phase }
    private(set) var known: [SessionRef: Known] = [:]

    /// Whether there is anything to wait for.
    var isBusy: Bool { known.values.contains { $0.phase != .done } }

    /// All sessions of a machine as they are now. After a gap, nobody saw when
    /// anything began.
    mutating func take(_ now: [String: Fleet.Group], on machine: UUID, at date: Date, afterGap: Bool) -> [News] {
        for r in known.keys where r.machine == machine && now[r.session] == nil { known[r] = nil }
        var news: [News] = []
        for (id, group) in now {
            let ref = SessionRef(machine: machine, session: id), old = known[ref]
            switch group {
            case .idle: known[ref] = nil
            case .working:
                if old?.phase == .working { continue }
                known[ref] = .init(phase: .working, since: old?.phase == .waiting ? old?.since : afterGap ? nil : date)
            case .waiting:
                if old?.phase == .waiting { continue }
                known[ref] = .init(phase: .waiting, since: old?.phase == .working ? old?.since : nil)
                news.append(.init(ref: ref, phase: .waiting))
            case .done:
                // One that was never seen at work has nothing to tell.
                guard let old, old.phase != .done else { continue }
                known[ref] = .init(phase: .done, since: old.since, finished: date)
                if old.phase == .working { news.append(.init(ref: ref, phase: .done)) }
            }
        }
        return news
    }

    /// The user has looked at it.
    mutating func saw(_ r: SessionRef) { if known[r]?.phase == .done { known[r] = nil } }
    mutating func forget(besides machines: Set<UUID>) { known = known.filter { machines.contains($0.key.machine) } }

    /// The order to show them in; what finished is news for a quarter of an hour.
    func order(at date: Date) -> [(SessionRef, Known)] {
        func rank(_ p: LiveState.Phase) -> Int { switch p { case .waiting: 0; case .working: 1; case .done: 2 } }
        return known.filter { $0.value.phase != .done || date.timeIntervalSince($0.value.finished ?? .distantPast) < 900 }
            .sorted { a, b in
                (rank(a.value.phase), a.value.since ?? .distantPast, a.key.session) < (rank(b.value.phase), b.value.since ?? .distantPast, b.key.session)
            }
            .map { ($0.key, $0.value) }
    }
}
