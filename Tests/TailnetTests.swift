import Foundation

// The built-in Tailscale, against a node that is made up (FakeTailnet) and a
// cxd that is real.

func scratch() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }

func tailnetNames() {
    check(["studio-cx", "studio-cx-1", "studio", "-cx", "my-cxd"].map(Tailnet.plain) == ["studio", "studio", "studio", "-cx", "my-cxd"], "leaves -cx out of names")
    typealias M = Tailnet.Machine
    let me = M(name: "phone-cx", user: 7)
    func s(_ p: M...) -> Tailnet.Status { .init(state: .running, me: me, peers: p) }
    let app = M(name: "studio", dnsName: "studio.t.ts.net", addresses: ["100.64.0.2"], os: "macOS", online: true, user: 7)
    let own = M(name: "studio-cx", dnsName: "studio-cx.t.ts.net", addresses: ["100.64.0.3"], os: "macOS", online: true, user: 7)
    let theirs = M(name: "studio", dnsName: "studio.u.ts.net", addresses: ["100.64.0.4"], os: "linux", online: true, user: 8)
    var asleep = own; asleep.online = false
    check(Tailnet.candidates("Studio", in: s(app, own, theirs)) == [own, app], "one machine that is there twice; not someone else's")
    check(Tailnet.candidates("studio-cx", in: s(app, asleep)) == [app, asleep], "the one that is on goes first")
    check(Tailnet.candidates("studio.u.ts.net", in: s(app, own, theirs)) == [theirs], "a full name is that machine's")
    check(Tailnet.candidates("100.64.0.2", in: s(app, own, theirs)) == [app, own] && Tailnet.candidates("mini", in: s(app)).isEmpty, "an address too; a stranger's name is nobody")
    let phone = M(name: "pad", os: "iOS", online: true, user: 7), tagged = M(name: "ci", os: "linux", online: true, user: 7, tags: ["tag:ci"])
    check(Tailnet.own(s(app, own, theirs, phone, tagged)).map(\.shown) == ["studio"], "lists the user's computers, each once")
    check(Tailnet.page("https://login.test/a", control: nil) != nil && Tailnet.page("http://hs:80/a", control: "http://hs:80") != nil
          && ["http://login.test/a", "file:///etc", "javascript:1", "https://", ""].allSatisfy { Tailnet.page($0, control: nil) == nil }, "opens no page but an https one")
}

/// The app is deleted and comes back: the same device, and no page.
@MainActor func tailnetAfterReinstall() async throws {
    final class Kept: @unchecked Sendable { var data: Data? }
    let kept = Kept(), vault = NodeVault(load: { kept.data }, save: { kept.data = $0 }), key = Data("the node's key".utf8)
    let f = FakeTailnet(), dir = scratch()
    var pages = 0
    let t = Tailnet(core: f.core, dir: dir, control: nil, vault: vault)
    t.showPage = { _, _ in pages += 1 }
    t.signIn()
    await until("reinstall: the first time has a page") { pages == 1 }
    try key.write(to: dir.appendingPathComponent("tailscaled.state"))
    check(kept.data == nil, "reinstall: nothing is kept before the login")
    f.set("running")
    await until("reinstall: the identity is kept") { t.phase == .running && kept.data == key }
    f.stop()

    let g = FakeTailnet(), again = scratch(), u = Tailnet(core: g.core, dir: again, control: nil, vault: vault)
    u.showPage = { _, _ in pages += 1 }
    u.resume()
    check(u.phase == .off, "reinstall: nobody is signed in unasked")
    u.signIn()
    check((try? Data(contentsOf: again.appendingPathComponent("tailscaled.state"))) == key, "reinstall: the node begins with its identity")
    g.set("running")
    await until("reinstall: signed in as before") { u.phase == .running && !u.signingIn }
    check(pages == 1 && !g.asked.contains("login"), "reinstall: without a page")
    await u.signOut()
    check(u.phase == .off && kept.data == nil, "reinstall: signing out forgets it")

    let e = Tailnet(core: FakeTailnet().core, dir: scratch(), control: "http://hs:80", vault: NodeVault(load: { key }, save: { _ in check(false, "reinstall: not for another network") }))
    e.signIn()
    await e.cancel()
}

@MainActor func tailnet() async throws {
    let port = UInt16(env["CX_TEST_PORT"]!)!, stranger = UInt16(env["CX_TEST_STRANGER"]!)!
    let f = FakeTailnet(), dir = scratch(), before = Tailnet.shared
    let t = Tailnet(core: f.core, dir: dir, control: nil)
    var shown: [String] = [], hidden = 0, closed: () -> Void = {}
    func watch(_ t: Tailnet) { t.showPage = { shown.append($0.absoluteString); closed = $1 }; t.hidePage = { hidden += 1 } }
    watch(t)
    Tailnet.shared = t
    defer { Tailnet.shared = before }

    // Nobody asked for a node.
    t.resume(); t.wake()
    let none = try await t.dial("studio", port)
    check(t.phase == .off && f.asked.isEmpty && none == nil && !FileManager.default.fileExists(atPath: dir.path), "tailnet: does nothing until it is asked")

    t.signIn()
    await until("tailnet: the login page opens") { t.phase == .waiting && shown == ["https://login.test/a/1"] }
    closed()
    check(t.pageClosed && t.phase == .waiting, "tailnet: a closed page is noticed")
    t.showAgain()
    check(shown.count == 2 && !t.pageClosed, "tailnet: and opens again")
    await t.cancel()
    check(t.phase == .off && hidden == 1, "tailnet: cancelled")
    closed()
    check(!t.pageClosed && t.phase == .off, "tailnet: the page of a cancelled login says nothing more")

    f.loginPage = "http://login.test/a"
    t.signIn()
    await until("tailnet: an unsafe page isn't opened") { t.problem != nil }
    check(shown.count == 2, "tailnet: not even once")
    await t.cancel()
    f.loginPage = "https://login.test/a/2"

    // There twice, one of them silent; one shut; one of another person.
    f.peers = [FakeTailnet.peer("studio", "100.64.0.2", os: "macOS"), FakeTailnet.peer("studio-cx", "100.64.0.3", os: "macOS"),
               FakeTailnet.peer("shut", "100.64.0.4"), FakeTailnet.peer("mini", "100.64.0.5"), FakeTailnet.peer("away", "100.64.0.6", online: false),
               FakeTailnet.peer("other", "100.64.0.7", user: 8), FakeTailnet.peer("wary", "100.64.0.8"), FakeTailnet.peer("tablet", "100.64.0.9", os: "iOS")]
    f.ports = ["100.64.0.2": port, "100.64.0.3": 0, "100.64.0.5": port, "100.64.0.7": port, "100.64.0.8": stranger]
    let fleet = Fleet(file: scratch(), tailnet: t)
    fleet.setActive(true)
    t.signIn()
    await until("tailnet: signs in again") { t.phase == .waiting }
    f.set("needsApproval")
    await until("tailnet: waits for approval, without the page") { t.phase == .approval && hidden == 3 }
    f.set("running")
    await until("tailnet: approved") { t.phase == .running }
    check(t.status.me?.shown == Tailnet.plain(Tailnet.hostname) && f.hostname.hasSuffix("-cx"), "tailnet: has a name of its own", f.hostname)

    await fleet.look()
    check(fleet.offered.map(\.name) == ["mini", "studio"], "tailnet: offers the user's open machines, each once", "\(fleet.found)")
    guard let studio = fleet.offered.first(where: { $0.name == "studio" }) else { return }
    fleet.add(studio)
    let m = fleet.machines[0]
    await until("tailnet: one tap adds and connects it") { m.state == .ready }
    check(m.kind != .other, "tailnet: its server says what it is", "\(m.kind)")
    try await addsFound(t)
    fleet.setActive(false)

    func why(_ name: String) async -> String { do { try await Machine(name: "", way: Machine.tailscale(name)!).open().close(); return "connected" } catch { return error.localizedDescription } }
    let shut = await why("shut"), away = await why("away"), nobody = await why("nobody"), wary = await why("wary")
    check(shut.contains("Not open to your devices") && away.contains("offline") && nobody.contains("No machine") && wary.contains("doesn't let"), "tailnet: says why not", "\(shut) \(away) \(nobody) \(wary)")

    // All that is asked of a machine, over it.
    f.peers = [FakeTailnet.peer("studio-cx", "100.64.0.2", os: "macOS")]
    await until("tailnet: follows the peers") { t.status.peers.count == 1 }
    try await server(.init(.init(name: "studio", way: Machine.tailscale("studio")!)), "tailnet")
    try await bulk(t, f)
    try await dropped(t, f)

    // The app starts again.
    let again = Tailnet(core: f.core, dir: dir, control: nil); watch(again)
    f.stop()
    Tailnet.shared = again
    again.resume()
    check(again.phase == .starting, "tailnet: starts with the app once signed in")
    let c = try await Machine(name: "", way: Machine.tailscale("studio")!).open(); c.close()
    check(again.phase == .running && shown.count == 3, "tailnet: what is opened meanwhile waits for it", "\(shown.count)")

    f.set("needsLogin")
    await until("tailnet: a sign-in that ended") { again.phase == .expired }
    check(shown.count == 3, "tailnet: opens no page by itself")
    let ended = await why("127.0.0.1:1")
    check(ended.contains("Sign in again"), "tailnet: says so on a machine", ended)
    again.signIn()
    await until("tailnet: signs in anew") { shown.count == 4 }
    await again.cancel()
    check(again.phase == .expired, "tailnet: cancelled, it stays ended")
    f.set("running")
    await until("tailnet: back") { again.phase == .running }
    await again.signOut()
    check(again.phase == .off && f.asked.last == "logout" && !FileManager.default.fileExists(atPath: dir.path + "/signed-in"), "tailnet: signs out")
    // Then it goes by the installed Tailscale, as before.
    let count = f.dialled.count
    let direct = await why("127.0.0.1:\(port)")
    check(direct == "connected" && f.dialled.count == count, "tailnet: signed out, the Tailscale app's way works", direct)
}

/// A server that sends all it can, and one who reads slowly.
@MainActor func bulk(_ t: Tailnet, _ f: FakeTailnet) async throws {
    let total = 40_000_000
    let l = socket(AF_INET, SOCK_STREAM, 0)
    var a = sockaddr_in(), n = socklen_t(MemoryLayout<sockaddr_in>.size)
    a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = inet_addr("127.0.0.1")
    _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(l, $0, n) } }
    listen(l, 1)
    _ = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(l, $0, &n) } }
    nonisolated(unsafe) var sent = 0, got = 0, wrong = 0
    let done = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        let c = accept(l, nil, nil)
        var on: Int32 = 1; setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
        var b = [UInt8](repeating: 0, count: 1 << 16)
        // First what comes in, then the same amount out.
        while got < total { let r = read(c, &b, b.count); guard r > 0 else { break }; for i in 0..<r where b[i] != UInt8(truncatingIfNeeded: (got + i) &* 31 >> 3) { wrong += 1 }; got += r }
        while sent < total {
            let k = min(b.count, total - sent)
            for i in 0..<k { b[i] = UInt8(truncatingIfNeeded: (sent + i) &* 31 >> 3) }
            let w = write(c, b, k); guard w > 0 else { break }; sent += w
        }
        close(c); close(l); done.signal()
    }
    f.ports["100.64.0.2:77"] = UInt16(bigEndian: a.sin_port)
    guard let link = try await t.dial("studio", 77) else { return check(false, "tailnet: dials another port") }
    let data = Data((0..<total).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) })
    for at in stride(from: 0, to: total, by: 1 << 16) { try await link.deliver(data[at..<min(at + 1 << 16, total)]) }
    // Nobody reads: the sender has to stop, not fill the memory.
    try await Task.sleep(for: .milliseconds(1500))
    let held = sent
    check(got == total && wrong == 0, "tailnet: 40 MB out, all right", "\(got) \(wrong)")
    check(held < 8_000_000, "tailnet: who doesn't read holds the sender back", "\(held)")
    var back = 0, bad = 0
    for try await d in link.bytes { if d != data[back..<min(back + d.count, total)] { bad += 1 }; back += d.count }
    check(back == total && bad == 0, "tailnet: 40 MB in, all right, then the end", "\(back) \(bad)")
    link.close()
}

/// A pane whose connection breaks while it prints.
@MainActor func dropped(_ t: Tailnet, _ f: FakeTailnet) async throws {
    let m = MachineModel(.init(name: "studio", way: Machine.tailscale("studio")!))
    m.start()
    await until("tailnet: connected before the drop") { m.state == .ready }
    let id = try await m.newSession(named: "counts")
    await until("tailnet: has a pane") { m.sessions.contains { $0.id == id && !$0.panes.isEmpty } }
    guard let pane = m.sessions.first(where: { $0.id == id })?.panes.first else { return }
    func attach() async throws -> CxChannel {
        let c = try await m.machine.open()
        var r = Cx.Request(op: .attach, id: pane); r.size = .init(cols: 80, rows: 24)
        _ = try await c.ask(r)
        return c
    }
    let a = try await attach()
    a.send(.input, Data("for i in $(seq 1 400); do echo n$i.; sleep 0.005; done; echo all-$((1+1))\r".utf8))
    var said = Data()
    while !said.contains(Data("n60.".utf8)), let (k, d) = try? await a.next() { if k == .output { said += d } }
    f.drop()
    var ended = false
    do { while try await a.next() != nil {}; ended = true } catch { ended = true }
    check(ended, "tailnet: a drop is noticed")
    a.close()
    await until("tailnet: the machine is lost and found") { m.state == .ready }
    t.wake()
    // As PaneModel does: the screen starts empty and the server sends it all.
    let b = try await attach()
    said = Data()
    let limit = Task { try await Task.sleep(for: .seconds(10)); b.close() }
    while !said.contains(Data("all-2".utf8)), let (k, d) = try? await b.next() { if k == .output { said += d } }
    limit.cancel(); b.close()
    let text = String(decoding: said, as: UTF8.self)
    let numbers = text.matches(of: /n(\d+)\./).compactMap { Int($0.1) }
    check(numbers == Array(1...400), "tailnet: after it, every line once and in order", "\(numbers.count) \(numbers.prefix(3)) \(numbers.suffix(3))")
    check(f.asked.contains("wake"), "tailnet: the node was woken")
    try await m.end(id)
    m.stop()
    try await Task.sleep(for: .milliseconds(500))
    check(f.opened == 0, "tailnet: leaves no connection open", "\(f.opened)")
}

func footprint() -> Double {
    var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
    _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
    return Double(i.phys_footprint) / 1_048_576
}

/// The library itself, on scripts/test-tailnet.sh's tailnet.
@MainActor func real(_ folder: String) async throws {
    let dir = URL(fileURLWithPath: folder + "/tailnet"), t = Tailnet(dir: dir)
    Tailnet.shared = t
    var hidden = false
    t.showPage = { u, _ in try? (u.absoluteString + "\n").write(toFile: folder + "/login", atomically: true, encoding: .utf8) }
    t.hidePage = { hidden = true }
    let before = footprint()
    t.signIn(); await t.cancel()
    check(t.phase == .off, "real: cancelled at once")
    let fleet = Fleet(file: scratch(), tailnet: t)
    fleet.setActive(true)
    t.signIn()
    await until("real: the login page, approved, closes and the node is up") { t.phase == .running && hidden }
    check(t.status.me?.name == "test-phone-cx" && t.status.me?.shown == "test-phone", "real: has its name", "\(String(describing: t.status.me))")
    await until("real: sees both computers") { t.asked.sorted() == ["shut", "studio"] }
    let idle = footprint()
    await fleet.look()
    check(fleet.offered.map(\.name) == ["studio"], "real: offers the open one", "\(fleet.found)")
    if let m = fleet.offered.first { fleet.add(m) }
    await until("real: one tap adds and connects it") { fleet.machines.first?.state == .ready }
    do { try await Machine(name: "", way: Machine.tailscale("shut")!).open().close(); check(false, "real: shut") }
    catch { check(error.localizedDescription.contains("Not open to your devices"), "real: says that one is shut", error.localizedDescription) }
    fleet.setActive(false)
    let m = MachineModel(.init(name: "studio", way: Machine.tailscale("studio")!))
    try await server(m, "real")

    m.start(); await until("real: again") { m.state == .ready }
    let size = 60_000_000, file = scratch()
    try autoreleasepool { try Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 13 >> 4) }).write(to: file) }
    print(String(format: "      memory %.0f MB before the transfers", footprint()))
    var began = Date()
    let there = try await m.machine.deliver(file, as: "big", to: ".cache/conterm-x/uploads/" + UUID().uuidString) { _ in }
    let up = Date().timeIntervalSince(began)
    check(FileManager.default.contentsEqual(atPath: there, andPath: file.path), "real: 60 MB there")
    began = Date()
    let c = try await m.machine.open()
    var r = Cx.Request(op: .pipe); r.text = "cat " + MachineModel.quoted(there)
    _ = try await c.ask(r)
    c.send(.input, Data())
    // Not kept, so that the memory told below is the node's.
    let whole = try FileHandle(forReadingFrom: file)
    var back = 0, bad = 0, most = 0.0
    while let (k, d) = try await c.next() {
        if k == .output { if try whole.read(upToCount: d.count) ?? Data() != d { bad += 1 }; back += d.count; most = max(most, footprint()) } else if k == .json { break }
    }
    c.close()
    check(back == size && bad == 0, "real: 60 MB back", "\(back) \(bad)")
    print(String(format: "      up %.0f MB/s, down %.0f MB/s; memory %.0f MB before, %.0f with the node, %.0f at most while receiving", 60 / up, 60 / Date().timeIntervalSince(began), before, idle, most))

    // As when the app comes back: the node goes on, a new one starts from
    // what is kept.
    t.wake(); m.retry()
    await until("real: woken, connects again") { m.state == .ready }
    m.stop()
    cxnet_stop()
    let again = Tailnet(dir: dir); again.showPage = { _, _ in check(false, "real: no page without asking") }
    Tailnet.shared = again
    again.resume(); m.start()
    await until("real: started again, is still signed in") { again.phase == .running && m.state == .ready }
    let attributes = try dir.resourceValues(forKeys: [.isExcludedFromBackupKey])
    check(attributes.isExcludedFromBackup == true, "real: the key is not backed up")
    m.stop()
    await again.signOut()
    check(again.phase == .off, "real: signs out")
}

/// Only the user's own open machines come by themselves, and one that was
/// removed doesn't.
@MainActor func addsFound(_ t: Tailnet) async throws {
    let name = "addsFound." + UUID().uuidString, defaults = UserDefaults(suiteName: name)!, file = scratch(), changed = t.changed
    defer { t.changed = changed; defaults.removePersistentDomain(forName: name) }
    func names(_ f: Fleet) -> [String] { f.machines.map(\.machine.name).sorted() }

    let first = Fleet(file: file, tailnet: t, defaults: defaults)
    first.setActive(true)
    await first.look()
    check(first.machines.isEmpty, "adding by itself: off until it is asked for")
    first.addsFound = true
    check(names(first) == ["mini", "studio"], "adding by itself: the user's open ones only", "\(names(first))")
    if let mini = first.machines.first(where: { $0.machine.name == "mini" }) { first.remove(mini) }
    await first.look()
    check(names(first) == ["studio"], "adding by itself: a removed one stays away")
    first.setActive(false)

    let next = Fleet(file: file, tailnet: t, defaults: defaults)
    next.setActive(true)
    await until("adding by itself: looks when it comes to the front") { !next.found.isEmpty }
    check(next.addsFound && names(next) == ["studio"], "adding by itself: remembers both", "\(names(next))")
    if let mini = next.offered.first(where: { $0.name == "mini" }) { next.add(mini) }
    check(names(next) == ["mini", "studio"], "adding by itself: a tap brings it back")
    next.setActive(false)
}
