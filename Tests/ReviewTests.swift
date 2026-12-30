import Foundation

/// What is said about changes, and what blocks have to tell and to show, on a real server.
@MainActor func review() async throws {
    remarks()
    guard let near = env["CX_TEST_PORT"] else { return }
    let f = Fleet(file: scratch())
    f.setActive(true)
    defer { f.setActive(false) }
    f.save(.init(name: "near", way: Machine.tailscale("127.0.0.1:" + near)!))
    let m = f.machines[0]
    await until("review: connects") { m.state == .ready }
    let shop = FileManager.default.temporaryDirectory.appendingPathComponent("shop-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: shop, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: shop) }
    let session = try await m.newSession(named: "review")
    await until("review: a session") { m.sessions.first { $0.id == session }?.panes.count == 1 }
    let pane = m.sessions.first { $0.id == session }!.panes[0]
    let git = "git -c user.name=Demo -c user.email=demo@example.com"
    try await m.answer("cd '\(shop.path)' && printf 'one\\ntwo\\nthree\\n' > a.txt && git init -q && git add . && \(git) commit -qm first && printf 'one\\n2\\nthree\\n' > a.txt && echo new > b.txt && printf '\\033]7;file://\(shop.path)\\a' && touch ready", in: pane)
    await until("review: a repository") { FileManager.default.fileExists(atPath: shop.path + "/ready") }
    try? FileManager.default.removeItem(at: shop.appendingPathComponent("ready"))
    // As the integration of a shell tells it, which this one has none of.
    await until("review: the shell is in it") { m.refresh(); return m.folder(of: pane)?.hasSuffix(shop.lastPathComponent) == true }

    let r = try await m.open("review", beside: pane) ?? ""
    var v = try await m.view(of: r)
    for _ in 0..<60 where v.rows?.count != 2 { try await Task.sleep(for: .milliseconds(100)); v = try await m.view(of: r) }
    check(v.rows?.map(\.id) == ["a.txt", "b.txt"] && v.rows?.allSatisfy { $0.view == true } == true, "review: the files that changed", "\(v)")
    guard let part = try await m.look(at: r, row: "a.txt").view.changes else { return check(false, "review: the changes of a file") }
    let changes = Changes(part.text ?? "")
    check(changes.lines.map(\.kind) == [.same, .removed, .added, .same], "review: its lines", part.text ?? "")

    let said = Remarks()
    said.begin(at: changes.lines[1], of: "a.txt")
    said.type("  Why?\n", of: "a.txt")
    await said.finish("a.txt", in: part) { _ in false }
    check(said["a.txt"]?.text == "  Why?\n" && said["a.txt"]?.isSending == false, "review: a comment that is refused stays")
    await said.finish("a.txt", in: part) { c in (try? await m.call(c, of: r)) != nil }
    check(said["a.txt"] == nil, "review: one that is taken is gone from the field")
    guard let new = try await m.look(at: r, row: "a.txt").view.changes, let n = new.notes?.first else { return check(false, "review: a comment is kept") }
    check(n.text == "Why?" && n.line == 2 && n.was == true && changes.places(of: [n])[1]?.count == 1, "review: it is below the line it is about", "\(n)")
    let edit = n.actions?.first { $0.into != nil }
    said.begin(edit!, in: n, of: "a.txt")
    check(said["a.txt"]?.text == "Why?", "review: it is changed from what it says")
    said.type("Why not three?", of: "a.txt")
    await said.finish("a.txt", in: new) { c in (try? await m.call(c, of: r)) != nil }
    // Nobody is there to send it to.
    let main = try await m.view(of: r).actions?.first
    let copied = try await m.call(main!.call, of: r)["copy"]?.text ?? ""
    check(main?.icon == nil && copied.contains("a.txt, line 2 as it was before") && copied.contains("Why not three?"), "review: the comments to copy", copied)
    try await m.close(pane: r)

    // MARK: To do
    let t = try await m.open("todo", beside: pane) ?? ""
    v = try await m.view(of: t)
    guard let field = v.field else { return check(false, "to do: a field") }
    try await m.call(.init(field.call.method, field.call.filled(field.into, "Water the beds")), of: t)
    v = try await m.view(of: t)
    let row = v.rows?.first
    check(row?.title == "Water the beds" && row?.group == "Next" && row?.marking?.title == "Done" && row?.first?.title == "Edit", "to do: what was written", "\(v)")

    // What it tells is heard by who shows all of a machine, as the app does.
    let c = try await m.machine.open()
    defer { c.close() }
    var w = Cx.Request(op: .watch); w.on = true; w.others = true
    _ = try await c.ask(w)
    try await m.call(.init("ask", .object(["id": .text("1"), "question": .text("With what?"), "pane": .text(pane)])), of: t)
    var notice: Cx.Event?
    while notice == nil, let (kind, data) = try await c.next() {
        if kind == .event, let e = try? JSONDecoder().decode(Cx.Event.self, from: data), e.name == "notice" { notice = e }
    }
    check(notice?.data?["text"]?.text == "With what?" && notice?.data?["asks"]?.flag == true && notice?.session == session, "to do: a question is told", "\(String(describing: notice))")
    v = try await m.view(of: t)
    check(v.rows?.first?.group == "Needs You" && v.rows?.first?.text == "With what?" && v.rows?.first?.first?.title == "Answer", "to do: and shown", "\(v)")
    let mark = BlockView.Action.common(to: v.rows ?? []).first { $0.title == "Done" }
    try await m.call(mark!.call, of: t)
    check(try await m.view(of: t).rows?.first?.group == "Done", "to do: ticked off")
    try await m.close(pane: t)

    // MARK: Checks
    let k = try await m.open("checks", beside: pane) ?? ""
    v = try await m.view(of: k)
    guard let line = v.field else { return check(false, "checks: a field") }
    try await m.call(.init(line.call.method, line.call.filled(line.into, "sleep 1; echo 'a.txt:2:1: error: it is not two'; exit 1")), of: k)
    for _ in 0..<40 where v.rows?.first?.icon != "testing" { try await Task.sleep(for: .milliseconds(50)); v = try await m.view(of: k) }
    check(v.rows?.first?.icon == "testing" && v.rows?.first?.first?.title == "Stop" && v.actions?.first?.title == "Stop", "checks: one runs", "\(v)")
    for _ in 0..<80 where v.rows?.first?.group != "Failing" { try await Task.sleep(for: .milliseconds(100)); v = try await m.view(of: k) }
    check(v.rows?.first?.title == "it is not two" && v.rows?.first?.detail == "a.txt:2" && v.rows?.last?.group == "Commands", "checks: what fails", "\(v)")
    let why = try await m.look(at: k, row: v.rows?.first?.id ?? "").view.changes
    let place = Changes(why?.text ?? "")
    check(why?.notes?.first?.icon == "warning" && why?.call == nil && why.map { place.places(of: $0.notes ?? []) }?.first.map { place.lines[$0.key].text } == "2", "checks: below its line", "\(String(describing: why))")
    try await m.close(pane: k)
}

@MainActor private func remarks() {
    let old = Changes("@@ -1,2 +1,3 @@\n a\n+b\n c\n"), r = Remarks()
    let part = BlockView.Part(.changes)
    r.begin(at: old.lines[1], of: "x"); r.type("about b", of: "x")
    r.begin(at: old.lines[2], of: "x")
    check(r["x"]?.text == "about b" && r["x"]?.about == .line(old.lines[2]), "remarks: what was typed goes to the line that is meant")
    r.begin(at: old.lines[1], of: "x")
    let now = Changes("@@ -1,2 +1,4 @@\n+new\n a\n+b\n c\n")
    r.follow(part, now, of: "x")
    check(r["x"]?.about == .line(now.lines[2]) && r["y"] == nil, "remarks: it follows its line")
    r.type(" \n", of: "x")
    check(r["x"]?.isEmpty == true, "remarks: only spaces are nothing")
    r.follow(part, Changes(""), of: "x")
    check(r["x"] == nil, "remarks: with nothing left there is nothing to say")
    let gap = Changes("@@ -9 +9 @@\n-a\n+b\n")
    r.begin(at: gap.lines[0], of: "x")
    check(gap.lines[0].kind == .gap && r["x"] == nil, "remarks: nothing is said about what isn't shown")
}
