import Foundation

/// A session on one machine with panes on another, both among those here.
@MainActor func elsewhere() async throws {
    guard let near = env["CX_TEST_PORT"], let away = env["CX_TEST_FAR"] else { return }
    let f = Fleet(file: scratch())
    f.setActive(true)
    defer { f.setActive(false) }
    f.save(.init(name: "near", way: Machine.tailscale("127.0.0.1:" + near)!))
    let m = f.machines[0]
    await until("elsewhere: connects") { m.state == .ready }
    let id = try await m.newSession(named: "both")
    await until("elsewhere: a session") { m.sessions.first { $0.id == id }?.panes.count == 1 }
    let first = m.sessions.first { $0.id == id }!.panes[0]

    // As `cx split --on studio` leaves it, before the phone knows that machine.
    let studio = Machine(name: "studio", way: Machine.tailscale("127.0.0.1:" + away)!)
    let c = try await studio.open()
    var r = Cx.Request(op: .new)
    r.elsewhere = true; r.cwd = "/usr"
    let far = try await c.ask(r).pane ?? ""
    r = .init(op: .place)
    r.placement = .init(pane: far, beside: first, axis: .vertical, cwd: "/usr", host: "ts://studio")
    try await m.ask(r)
    await until("elsewhere: a pane of an unknown machine has its place") { m.tabs[id]?.first?.tree.panes == [first, far] }
    check(m.host(of: far) == "ts://studio" && m.runner(of: far) == nil && m.info(far) == nil, "elsewhere: and is told as such")
    do { _ = try await m.split(far, .horizontal); check(false, "elsewhere: it can't be split") }
    catch { check(error.localizedDescription.contains("studio"), "elsewhere: the reason names the machine", error.localizedDescription) }
    do { try await m.close(pane: far); check(false, "elsewhere: it can't be closed") } catch { check(m.host(of: far) != nil, "elsewhere: nor closed, which would leave it running unseen") }

    f.save(studio)
    let s = f.machines[1]
    await until("elsewhere: added, its machine is asked") { m.runner(of: far) === s && m.info(far)?.cwd == "/usr" }
    check(s.sessions.isEmpty, "elsewhere: there it is in no session")
    r = .init(op: .report, id: far); r.agent = .init(tool: "claude", phase: .attention)
    _ = try await c.ask(r); c.close()
    await until("elsewhere: its agent is the session's") { m.sessions.first { $0.id == id }?.agent?.phase == .attention }
    check(m.waiting(in: m.sessions.first { $0.id == id }!) == far, "elsewhere: and the one to answer")
    try await m.answer("echo a''b", in: far)
    var text = ""
    for _ in 0..<100 where !text.contains("\nab") { text = try await m.screen(far, last: 10); try await Task.sleep(for: .milliseconds(50)) }
    check(text.contains("\nab"), "elsewhere: it is answered and read over there", text)

    let new = try await m.split(far, .horizontal) ?? ""
    await until("elsewhere: beside it, the next runs there too") { m.host(of: new) == "ts://studio" && s.panes[new]?.cwd == "/usr" && m.tabs[id]?.first?.tree.panes == [first, far, new] }
    let b = try await m.open("files", beside: far) ?? ""
    await until("elsewhere: a block too") { m.block(b)?.name == "usr" && m.blocks[b] == nil }
    let tab = try await m.newTab(in: id, like: far) ?? ""
    await until("elsewhere: a new tab is on the session's machine") { m.panes[tab] != nil && m.panes[tab]?.cwd != "/usr" && m.host(of: tab) == nil }

    try await m.close(pane: new)
    await until("elsewhere: closed, it has ended and left its place") { s.panes[new] == nil && m.host(of: new) == nil }
    _ = try await s.ask(.init(op: .kill, id: far))
    await until("elsewhere: one has ended by itself") { s.panes[far] == nil }
    try await m.close(pane: far)
    await until("elsewhere: its place can still be cleared") { m.host(of: far) == nil }
    try await m.end(id)
    await until("elsewhere: a session ends on both") { m.sessions.isEmpty && s.blocks.isEmpty && s.panes.isEmpty }
}

@MainActor func hosts() {
    let f = Fleet(file: scratch())
    let add = { (name: String, way: Machine.Way) in f.save(.init(name: name, way: way)); return f.machines.last! }
    let keeper = add("mini", Machine.tailscale("mini")!)
    let ssh = add("Studio over ssh", .ssh(.init(hostname: "studio.local", username: "me"))), tail = add("Studio", Machine.tailscale("studio.t.ts.net")!)
    let work = add("work", .ssh(.init(hostname: "10.0.0.7", username: "me")))
    let at = { f.machine(at: $0, besides: keeper) }
    check(at("ts://studio") === tail && at("studio") === ssh && at("me@studio") === ssh, "a host is the machine reached in the same way")
    check(at("you@studio") == nil && at("ts://mini") == nil && at("ts://other") == nil, "another user's, itself and a stranger are none")
    check(at("work") === work && at("ts://work") === work, "it is found by the name it was given")
}
