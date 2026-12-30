import Foundation
import Observation

/// An open session: its tabs, and the pane in use in it.
@MainActor @Observable
final class SessionModel {
    let ref: SessionRef
    let machine: MachineModel
    private(set) var tabs: [SessionTab] = []
    /// Follows what its agent's chat is about.
    var name: String { info.map(machine.name(of:)) ?? "" }
    /// Over a terminal. One of several goes by its own name, unless the user
    /// gave the session one.
    var heading: String {
        guard (info?.label ?? "").isEmpty, order.count > 1, let pane, let tab else { return name }
        return title(of: pane, in: tab)
    }
    private var info: Cx.SessionInfo?
    private(set) var loaded = false
    /// A new session is there a moment before its first shell.
    private(set) var hadTerminals = false
    private(set) var problem: String?
    /// The pane being used. Its tab is the one shown.
    var pane: String? {
        didSet {
            guard pane != oldValue else { return }
            goesOn = Self.goesOn(from: oldValue, to: pane, in: order)
            if first == nil { first = pane }
            onPane?()
        }
    }
    /// The one it opened with, which takes over the wait for the session.
    @ObservationIgnored private(set) var first: String?
    /// Whether the pane in use is further on than the one before it.
    @ObservationIgnored private(set) var goesOn = true
    nonisolated static func goesOn(from: String?, to: String?, in all: [String]) -> Bool {
        let to = to.flatMap(all.firstIndex) ?? 0
        // After one that was closed comes the next, or at the end the one before.
        return from.flatMap(all.firstIndex).map { $0 < to } ?? (to < all.count - 1)
    }
    @ObservationIgnored var onPane: (() -> Void)?

    @ObservationIgnored private var models: [String: PaneModel] = [:]
    @ObservationIgnored private let app: Ghostty.App
    /// Just made here, to go to once it is in the layout.
    @ObservationIgnored private var coming: String?

    init(_ ref: SessionRef, on machine: MachineModel, app: Ghostty.App) {
        self.ref = ref; self.machine = machine; self.app = app
        info = machine.sessions.first { $0.id == ref.session }
    }

    func model(_ pane: String) -> PaneModel {
        let on = machine.runner(of: pane)
        // The machine it runs on may be added while this is open.
        if let m = models[pane], on == nil || m.machine === on { return m }
        models[pane]?.stop()
        let m = PaneModel(pane, on: on ?? machine, app: app)
        m.isFar = on !== machine
        m.onEnd = { [weak self] in if let self, machine.host(of: pane) != nil { Task { await self.machine.leavePlace(of: pane) } } }
        models[pane] = m
        return m
    }

    /// Whether it is something else than a terminal.
    func isBlock(_ pane: String) -> Bool { machine.block(pane) != nil }
    /// Where the pane in use runs, when that machine isn't among those here.
    var unknownHost: String? {
        guard let pane, let h = machine.host(of: pane), machine.runner(of: pane) == nil else { return nil }
        return h
    }
    var tab: SessionTab? { tabs.first { $0.tree.panes.contains(pane ?? "") } }
    /// Every pane in order, for swiping through them.
    var order: [String] { tabs.flatMap(\.tree.panes) }

    func load() async {
        do {
            guard let s = try await machine.session(ref.session) else {
                if loaded { tabs = []; pane = nil } else { problem = "This session has ended." }
                loaded = true
                return
            }
            apply(s, live: Set(machine.panes.keys).union(machine.saved).union(machine.blocks.keys))
        } catch is CancellationError {} catch { if !loaded { problem = error.localizedDescription } }
    }

    func apply(_ s: Cx.SessionInfo, live: Set<String>) {
        let before = order
        info = s
        let new = SessionLayout.tabs(s, live: live)
        if new != tabs { tabs = new }
        loaded = true
        if !order.isEmpty { hadTerminals = true }
        problem = nil
        let now = order
        if let c = coming, now.contains(c) { coming = nil; pane = c }
        else if let w = machine.takeWanted(in: ref.session), now.contains(w) { pane = w }
        else if pane == nil || !now.contains(pane!) {
            // The one next to it, as when a tab closes on the Mac.
            let at = pane.flatMap { before.firstIndex(of: $0) } ?? 0
            pane = now.isEmpty ? nil : now[min(at, now.count - 1)]
        }
        for (id, m) in models where !now.contains(id) { m.stop(); models[id] = nil }
    }

    /// Attaches the panes on the screen and lets go of the others.
    func show(_ shown: Set<String>) {
        for (id, m) in models where !shown.contains(id) { m.stop() }
        for id in shown where !isBlock(id) && machine.runner(of: id) != nil { model(id).start() }
    }
    func leave() { models.values.forEach { $0.stop() } }
    func restart(_ shown: Set<String>) { leave(); show(shown) }

    /// Asked for from the list while this is open.
    func goToWanted() {
        guard loaded, let w = machine.wanted[ref.session], order.contains(w) else { return }
        _ = machine.takeWanted(in: ref.session)
        pane = w
    }

    func step(_ by: Int) {
        let all = order
        guard let pane, let i = all.firstIndex(of: pane), all.indices.contains(i + by) else { return }
        self.pane = all[i + by]
    }

    func title(of pane: String, in tab: SessionTab) -> String { machine.title(of: pane, in: tab) }

    func newTab() async throws { coming = try await machine.newTab(in: ref.session, like: pane); await load() }
    /// Goes to the block of a type that is here, or opens one beside the pane.
    func open(_ type: String) async throws {
        guard let pane else { return }
        if let there = order.first(where: { machine.block($0)?.type == type }) { self.pane = there; return }
        coming = try await machine.open(type, beside: pane)
        machine.refresh()
        await load()
    }
    func split(_ axis: Cx.Axis) async throws {
        guard let pane else { return }
        coming = try await machine.split(pane, axis)
        await load()
    }
}
