import Foundation

func colours() {
    for (name, p) in [("dark", Palette.dark), ("light", Palette.light)] {
        // Black on black is for backgrounds.
        let faint = (p.colors.enumerated().filter { name == "light" || $0.offset != 0 }.map(\.element) + [p.foreground])
            .filter { Palette.contrast($0, p.background) < 4.5 }
        check(p.colors.count == 16 && faint.isEmpty, "\(name) colours can be read", "\(faint)")
        check(Palette.contrast(p.selectionText, p.selection) >= 4.5, "\(name): so can what is selected")
    }
    check(Palette.dark.background == "000000" && Palette.dark.cursor == "ffffff" && Palette.dark.settings.contains("palette = 1=#cc6666"), "black is black, and the cursor white")
    check(TailscaleMark.Dots.isStrong(1, 0) && TailscaleMark.Dots.isStrong(2, 1) && !TailscaleMark.Dots.isStrong(0, 1) && !TailscaleMark.Dots.isStrong(2, 0), "Tailscale's mark is Tailscale's")
}

@MainActor func welcome() async {
    let name = "test." + UUID().uuidString, store = UserDefaults(suiteName: name)!
    defer { store.removePersistentDomain(forName: name) }
    let port = UInt16(env["CX_TEST_PORT"]!)!
    let f = FakeTailnet(), t = Tailnet(core: f.core, dir: scratch(), control: nil), before = Tailnet.shared
    t.showPage = { _, _ in }; t.hidePage = {}
    Tailnet.shared = t
    defer { Tailnet.shared = before }
    let fleet = Fleet(file: scratch(), tailnet: t)
    check(Welcome.isDue(fleet, store: store), "welcome: at the first launch")

    // Without Tailscale: to the end by the main button alone.
    var w = Welcome(fleet: fleet, tailnet: t, store: store)
    w.back(); check(w.page == .hello, "welcome: nothing before the first page")
    w.next(); w.next()
    check(w.page == .ready && f.asked.isEmpty, "welcome: no node without a sign-in")
    w.back(); check(w.page == .connect, "welcome: back to where one came from")
    w.added(); w.next()
    check(w.isOver && !Welcome.isDue(fleet, store: store), "welcome: once")

    // Skipped in the middle of signing in.
    store.removePersistentDomain(forName: name)
    w = Welcome(fleet: fleet, tailnet: t, store: store)
    w.next(); t.signIn()
    await until("welcome: signs in") { t.phase == .waiting }
    w.skip()
    await until("welcome: skipping cancels the sign-in") { t.phase == .off && !t.signingIn }
    check(w.isOver && !Welcome.isDue(fleet, store: store), "welcome: skipped, it stays away")

    // With it.
    f.peers = [FakeTailnet.peer("studio-cx", "100.64.0.2", os: "macOS"), FakeTailnet.peer("mini-cx", "100.64.0.3")]
    w = Welcome(fleet: fleet, tailnet: t, store: store)
    w.next(); t.signIn()
    await until("welcome: signs in again") { t.phase == .waiting }
    f.set("running")
    await until("welcome: signed in") { t.phase == .running }
    w.signedIn()
    check(w.page == .machines, "welcome: then the machines")
    await fleet.look()
    check(w.open.isEmpty && !fleet.found.contains(where: \.open), "welcome: none is open")
    f.ports = ["100.64.0.2": port, "100.64.0.3": port]
    await fleet.look()
    check(w.wanted.map(\.name) == ["mini", "studio"], "welcome: opened there, they are here, and chosen", "\(w.wanted)")
    w.toggle(w.open[0]); w.next()
    check(w.page == .ready && fleet.machines.map(\.machine.name) == ["studio"], "welcome: adds the chosen ones", "\(fleet.machines.map(\.machine.name))")
    w.signedIn(); check(w.page == .ready, "welcome: a late sign-in doesn't turn the page")
    let used = UserDefaults(suiteName: name + ".used")!
    check(!Welcome.isDue(fleet, store: used), "welcome: not for who has machines")
    await t.signOut()
}

@MainActor func motion() {
    let p = GlassX.Form.period, times = stride(from: 0, to: p, by: 0.05)
    let length = { (f: GlassX.Form) in f.a.upperBound - f.a.lowerBound + f.b.upperBound - f.b.lowerBound }
    check(times.allSatisfy { length(.at($0)) > 0.15 }, "the X never leaves the loop empty", "\(times.map { length(.at($0)) }.min()!)")
    let a = GlassX.Form.at(p - 0.001), b = GlassX.Form.at(0)
    check(abs(a.b.lowerBound - b.b.lowerBound) < 0.02 && length(a) - length(b) < 0.02, "the loop has no seam")
    let turned = DotCube.dots(at: DotCube.turning - 0.0001, round: true), start = DotCube.dots(at: 0, round: true)
    check(turned.allSatisfy { d in start.contains { abs($0.x - d.x) < 0.01 && abs($0.y - d.y) < 0.01 } }, "neither has the sphere")
}

@MainActor func output() async throws {
    let m = MachineModel(.init(name: "out", way: Machine.tailscale("127.0.0.1:" + env["CX_TEST_PORT"]!)!))
    m.start(); defer { m.stop() }
    await until("output: connects") { m.state == .ready }
    let id = try await m.newSession(named: "printing")
    await until("output: the session is listed") { m.sessions.contains { $0.id == id } }
    guard let pane = m.sessions.first(where: { $0.id == id })?.panes.first else { return check(false, "output: has a pane", "none") }
    try await m.answer("echo one-$((40+2)); sleep 5", in: pane)
    await until("output: the row is told its last line") { m.panes[pane]?.line == "one-42" && m.panes[pane]?.changed != nil }
    try await m.end(id)
}
