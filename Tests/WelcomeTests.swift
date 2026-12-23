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

    // A code first, and the sign-in that it takes after it.
    store.removePersistentDomain(forName: name)
    w = Welcome(fleet: fleet, tailnet: t, store: store)
    w.next(); w.isScanning = true
    w.back(); check(!w.isScanning && w.page == .connect, "welcome: back from the camera is the same page")
    let code = MachineLink(name: "Desk", host: "desk", port: 4279)
    w.isScanning = true; w.read(code)
    check(!w.isScanning && w.page == .connect && w.scannedMachine?.machine.name == "Desk", "welcome: a code adds its computer, and asks for the sign-in")
    w.read(code)
    check(fleet.machines.count == 1, "welcome: once, however often it is read")
    w.reached(); check(w.page == .ready, "welcome: reached without one, that is all")
    fleet.machines.forEach(fleet.remove)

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
    let corners = stride(from: 0.0, through: 1, by: 0.01).map { Filament.around($0, half: 100, corner: 20) }
    check(corners.allSatisfy { max(abs($0.x), abs($0.y)) <= 100.001 && max(abs($0.x), abs($0.y)) > 92 } && abs(corners[0].x - corners[100].x) + abs(corners[0].y - corners[100].y) < 0.01
        && zip(corners, corners.dropFirst()).allSatisfy { let d = $1 - $0; return (d * d).sum() < 100 }, "the thread closes around the camera")
    let place = Filament.Place(left: 0, right: 400, middle: .init(x: 200, y: 240), side: 200, name: 350), thread = Filament()
    // Turned faster than it can follow, with a finger in it, and long breaks.
    let forms: [Filament.Form] = [.name, .apart, .reaching, .joined, .fan([true, false]), .searching, .frame, .prompt]
    var t = 0.0
    for i in 0..<400 { t += i % 50 == 0 ? 3 : 1.0 / 60; thread.finger = i % 3 == 0 ? .init(x: 200, y: 100) : nil; thread.advance(to: t, form: forms[i / 7 % forms.count], in: place, isBack: i % 2 == 0) }
    thread.finger = nil
    for _ in 0..<240 { t += 1.0 / 60; thread.advance(to: t, form: .prompt, in: place, isBack: false) }
    check(thread.isNear(.init(x: 200, y: 240)) && !thread.isNear(.init(x: 20, y: 240)) && !thread.isNear(.init(x: 390, y: 350)), "it comes to rest where it belongs")
    let sizes = [DotLetter.large, .medium, .small, .tiny].map(\.dots.count)
    check((220...320).contains(sizes[0]) && (45...70).contains(sizes[2]) && sizes[3] < sizes[2], "the X has enough dots at every size", "\(sizes)")
    check([DotLetter.large, .medium, .small].allSatisfy { l in Set(l.dots.filter(\.leads).map(\.piece)).count == 26 }, "each piece of the sphere has a dot of the X")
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
