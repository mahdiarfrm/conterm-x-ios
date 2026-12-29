import Foundation

/// A block that runs a program and shows several things, on a real server.
@MainActor func parts() async throws {
    guard let near = env["CX_TEST_PORT"] else { return }
    let f = Fleet(file: scratch())
    f.setActive(true)
    defer { f.setActive(false) }
    f.save(.init(name: "near", way: Machine.tailscale("127.0.0.1:" + near)!))
    let m = f.machines[0]
    await until("parts: connects") { m.state == .ready }
    let id = try await m.newSession(named: "parts")
    await until("parts: a session") { m.sessions.first { $0.id == id }?.panes.count == 1 }
    let first = m.sessions.first { $0.id == id }!.panes[0]

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parts-\(UUID().uuidString)"), port = Int.random(in: 20_000..<30_000)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    // More than fits in one go, to see that it comes whole.
    let page = Data(repeating: 65, count: 700_000)
    try page.write(to: folder.appendingPathComponent("page.txt"))
    let lua = folder.appendingPathComponent("site.lua")
    try """
    return {
      about = "A site.", terminal = "exec /usr/bin/python3 -m http.server \(port) --bind 127.0.0.1 -d '\(folder.path)'",
      state = { { "visits", "integer", "Visits", required = true } },
      open = function(self) self:set { visits = 0 } end,
      methods = { visit = { "Counts one", takes = { { "by", "text", "Who", required = true } }, gives = { { "visits", "integer", "Now", required = true } },
        run = function(self) self:set { visits = self.state.visits + 1 } return { visits = self.state.visits } end } },
      view = function(self) return { title = "Site", parts = {
        { kind = "page", url = "http://localhost:\(port)/page.txt", about = "The site" },
        { kind = "image", file = "\(folder.path)/page.txt", about = "The same" },
        { kind = "field", title = "Who", into = "by", call = { method = "visit" } } } } end,
    }
    """.write(to: lua, atomically: true, encoding: .utf8)
    let b = try await m.open(lua.path, beside: first) ?? ""
    await until("parts: a block with a program is a terminal here") { m.tabs[id]?.first?.tree.panes == [first, b] && m.panes[b] != nil && m.blocks[b] == nil }

    let (v, state) = try await m.look(at: b)
    check(v.known.map(\.kind) == ["page", "image", "field"] && state["visits"]?.integer == 0, "parts: its view has all of them")
    let field = v.known[2]
    let now = try await m.call(.init(field.call!.method, field.call!.filled(field.into!, "me")), of: b)
    check(now["visits"]?.integer == 1, "parts: a method answers")
    let image = try await m.picture(v.known[1])
    check(image == page, "parts: an image's file comes whole")
    var missing = BlockView.Part(.image)
    missing.file = "/nowhere.png"
    do { _ = try await m.picture(missing); check(false, "parts: a missing one is refused") }
    catch { check(!error.localizedDescription.isEmpty, "parts: a missing one is refused") }

    // A row that names a pane leads to it, wherever that is shown.
    try await m.show(pane: b)
    check(m.wanted[id] == b && Watcher.shared.asked == .init(machine: m.id, session: id), "parts: a row leads to a pane")
    Watcher.shared.asked = nil
    _ = m.takeWanted(in: id)
    do { try await m.show(pane: UUID().uuidString); check(false, "parts: one that is gone is refused") }
    catch { check(Watcher.shared.asked == nil, "parts: one that is gone is refused") }
    let agents = try await m.open("agents", beside: first) ?? ""
    let (board, _) = try await m.look(at: agents)
    check(board.title == "Agents" && board.note != nil, "parts: the agents of a machine")
    try await m.close(pane: agents)

    var way: NearPort? = try await NearPort(v.known[0].ownPort!, on: m.machine)
    let url = URL(string: "http://127.0.0.1:\(way!.port)/page.txt")!
    let web = URLSession(configuration: .ephemeral)
    var got: Data?
    for _ in 0..<60 where got == nil { got = try? await web.data(from: url).0; if got == nil { try await Task.sleep(for: .milliseconds(100)) } }
    check(got == page, "parts: a page of its machine opens here", "\(got?.count ?? -1)")
    let asked = (0..<8).map { _ in Task { (try? await web.data(from: url).0) == page } }
    var all = true
    for t in asked { all = await t.value && all }
    check(all, "parts: also many at once")
    way = nil
    try await Task.sleep(for: .milliseconds(200))
    let after = try? await URLSession(configuration: .ephemeral).data(from: url).0
    check(after == nil, "parts: and no longer once it is closed")
    try await m.close(pane: b)
}
