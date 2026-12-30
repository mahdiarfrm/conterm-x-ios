import Foundation

setvbuf(stdout, nil, _IOLBF, 0)

// Runs against a real cxd: scripts/test.sh starts one, and an sshd, that are
// nobody's. Every check prints; the exit status is the number that failed.

nonisolated(unsafe) var failed = 0
func check(_ ok: Bool, _ what: String, _ more: @autoclosure () -> String = "") {
    print(ok ? "ok    \(what)" : "FAIL  \(what)  \(more())")
    if !ok { failed += 1 }
}

do {
    let id = UUID().uuidString, pane = UUID().uuidString
    let studio = Machine(name: "Studio", way: .tailscale(name: "studio-cx.t.ts.net", port: 4279))
    let box = Machine(name: "Work", way: .ssh(SSHLogin(hostname: "10.0.0.7")))
    let l = SessionLink(machine: "ts://studio", session: id, pane: pane)
    check(SessionLink(l.text) == l && studio.has(l) && !box.has(l), "a link finds its machine")
    check(box.has(.init(machine: "10.0.0.7", session: id)) && box.has(.init(machine: "work", session: id)), "a link finds it by address and by name")
    check(LiveLink.read(URL(string: l.text)!) == nil && SessionLink(LiveLink.url(machine: studio.id, session: id).absoluteString) == nil, "links of the two kinds aren't mixed up")
}
@MainActor func until(_ what: String, _ body: () -> Bool) async {
    for _ in 0..<200 { if body() { return check(true, what) }; try? await Task.sleep(for: .milliseconds(50)) }
    check(false, what, "never")
}
let env = ProcessInfo.processInfo.environment

/// A block beside a terminal, seen and used through what it says of itself.
@MainActor func blocks(_ m: MachineModel, _ pane: String, in session: String, _ way: String) async throws {
    guard let b = try await m.open("files", beside: pane) else { return check(false, "\(way): a block opens") }
    m.refresh()
    await until("\(way): a block is known") { m.blocks[b] != nil && m.sessions.first { $0.id == session }?.panes.contains(b) == true }
    let tab = m.tabs[session]?.first
    check(tab?.tree.panes == [pane, b] && m.title(of: b, in: tab!) != m.title(of: pane, in: tab!), "\(way): it is beside the terminal", "\(m.tabs[session] ?? [])")
    let was = m.blockChanges[b] ?? 0
    try await m.call(.init("go", .object(["path": .text("/")])), of: b)
    let v = try await m.view(of: b)
    check(v.title == "/" && v.rows?.contains { $0.title == "tmp" } == true, "\(way): it shows a folder", v.title)
    await until("\(way): its change is told") { (m.blockChanges[b] ?? 0) > was && m.blocks[b]?.name == "/" }
    check(v.place?.trail.map(\.title) == ["/"] && v.place?.typed == "/", "\(way): it says where it is")
    // A folder and a file in it, made and named as from the list.
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cxi-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try Data("hello\n".utf8).write(to: folder.appendingPathComponent("a.txt"))
    try await m.call(.init(v.place!.call!.method, v.place!.call!.filled(v.place!.into!, folder.path)), of: b)
    var there = try await m.view(of: b)
    let make = there.actions!.first { $0.into != nil }!
    try await m.call(.init(make.call.method, make.call.filled(make.into!, "new")), of: b)
    there = try await m.view(of: b)
    check(there.rows?.map(\.id) == ["new", "a.txt"], "\(way): a folder is made with a name", "\(there.rows?.map(\.id) ?? [])")
    let closer = try await m.look(at: b, row: "a.txt").view
    check(closer.known.first?.text?.hasPrefix("hello") == true, "\(way): a closer look at a file", "\(closer)")
    let its = there.choose!
    try await m.call(.init(its.call.method, its.call.filled(its.into, .list([.text("new"), .text("a.txt")]))), of: b)
    check(try await m.look(at: b).state[its.at]?.items.compactMap(\.text).sorted() == ["a.txt", "new"], "\(way): what is selected is told")
    let both = BlockView.Action.common(to: there.rows ?? [])
    check(both.map(\.many) == ["paths"] && both.first?.call.args?["paths"]?.items.count == 2, "\(way): one call for several rows")
    try await m.call(.init("go", .object(["path": .text("/")])), of: b)
    let text = try await m.screen(b, last: 3)
    check(text.hasPrefix("/\n") && text.split(separator: "\n").count == 3, "\(way): it is seen as text", text)
    do { try await m.call(.init("go", .object(["path": .text("/nowhere")])), of: b); check(false, "\(way): a refusal is told") }
    catch { check(error.localizedDescription.contains("No such file"), "\(way): a refusal is told", error.localizedDescription) }
    try await m.close(pane: b)
    await until("\(way): closed, it is gone") { m.blocks[b] == nil && m.sessions.first { $0.id == session }?.panes == [pane] }
}

@MainActor func layout() {
    let json = #"{"frame":"","selectedIndex":0,"tabs":[{"title":"one","customTitle":true,"indexLabel":"1","tree":{"kind":"split","axis":"horizontal","fraction":0.3,"first":{"kind":"leaf","paneID":"A"},"second":{"kind":"split","axis":"vertical","fraction":0.5,"first":{"kind":"leaf","paneID":"B"},"second":{"kind":"leaf","paneID":"C"}}}},{"title":"two","customTitle":false,"indexLabel":"2","tree":{"kind":"leaf","paneID":"D"}}]}"#
    var s = Cx.SessionInfo(id: "S", label: nil, title: "t", cwd: nil, tabs: 2, panes: ["A", "B", "C", "D", "E", "F"], open: true, layout: Data(json.utf8))
    s.number = 2
    let whole = Fleet.Part(item: .init(machine: UUID(), session: s), group: nil, tabs: [], isWhole: true, state: .idle)
    var few = whole
    few.isWhole = false
    check(Said(item: whole.item, model: nil, showsMachine: false).number == 2 && Said(item: whole.item, model: nil, showsMachine: false, part: whole).number == 2
        && Said(item: whole.item, model: nil, showsMachine: false, part: few).number == nil, "a session has its number, a part of it none")
    var t = SessionLayout.tabs(s, live: ["A", "B", "C", "D"])
    check(t.map(\.tree.panes) == [["A", "B", "C"], ["D"]] && t[0].named && !t[1].named, "reads the Mac's layout")
    t = SessionLayout.tabs(s, live: ["A", "C"])
    check(t.count == 1 && t[0].tree == .split(axis: .horizontal, fraction: 0.3, .pane("A"), .pane("C")), "leaves out panes that are gone")
    s.added = [.init(pane: "E", beside: "D", axis: .vertical), .init(pane: "F", cwd: "/x/web")]
    t = SessionLayout.tabs(s, live: Set(s.panes))
    check(t.map(\.tree.panes) == [["A", "B", "C"], ["D", "E"], ["F"]] && t[2].title == "web", "adds what was made since")
    let two = #"{"tabs":[{"title":"a","groupID":"P","tree":{"kind":"leaf","paneID":"A"}},{"title":"b","groupID":"W","tree":{"kind":"leaf","paneID":"B"}},{"title":"c","tree":{"kind":"leaf","paneID":"C"}},{"title":"d","groupID":"P","tree":{"kind":"leaf","paneID":"D"}}]"#
    s.added = nil; s.layout = Data((two + #","groups":[{"id":"W","name":"Work"},{"id":"P","name":"Personal"}]}"#).utf8)
    let g = SessionLayout.sections(SessionLayout.tabs(s, live: ["A", "B", "C", "D"]))
    check(g.map(\.name) == [nil, "Work", "Personal"] && g.map { $0.tabs.map(\.id) } == [["C"], ["B"], ["A", "D"]], "groups tabs as the Mac does", "\(g)")
    func change(_ panes: [String]?, _ group: String?, _ name: String?) -> Cx.Regroup { .init(panes: panes, group: group, name: name) }
    s.regroups = [change(["C"], "N", "New"), change(["A"], nil, nil), change(["B"], "P", "Personal"), change(nil, "P", "Home")]
    let r = SessionLayout.sections(SessionLayout.tabs(s, live: ["A", "B", "C", "D"]))
    check(r.map(\.name) == [nil, "Home", "New"] && r.map { $0.tabs.map(\.id) } == [["A"], ["B", "D"], ["C"]], "shows changes to groups the Mac has yet to save", "\(r)")
    s.regroups = nil
    s.layout = Data((two + "}").utf8)
    t = SessionLayout.tabs(s, live: ["A", "B", "C", "D"])
    check(t.map(\.id) == ["A", "B", "C", "D"] && SessionLayout.sections(t).count == 1, "keeps the order when groups have no names")
    check(["/Users/me/src/shop/web", "/home/me/shop", "/Users/me", "/root/x", "/etc/nginx", "/", "/srv/a/b"].map(SessionLayout.place) == ["shop/web", "~/shop", "~", "~/x", "/etc/nginx", "/", "a/b"], "says where a terminal is")
    s.layout = Data("nonsense".utf8)
    check(SessionLayout.tabs(s, live: ["A"]).map(\.tree.panes) == [["A"]], "shows panes without a layout")
}
func names() {
    check(Machine.tailscale("ts://studio") == .tailscale(name: "studio", port: 4279), "takes ts:// names")
    check(Machine.tailscale(" box.ts.net:99 ") == .tailscale(name: "box.ts.net", port: 99), "takes a port")
    check(Machine.tailscale("fd7a::1") == .tailscale(name: "fd7a::1", port: 4279), "takes an IPv6 address")
    check(["", "a b", "a:x", "me@box", "http://x"].allSatisfy { Machine.tailscale($0) == nil }, "refuses what is no name")
    check(MachineModel.quoted("a'b $c") == #"'a'\''b $c'"#, "quotes for a shell")
}

@MainActor func server(_ m: MachineModel, _ way: String) async throws {
    m.start()
    await until("\(way): connects") { m.state == .ready }
    let id = try await m.newSession(named: "made here")
    await until("\(way): a new session is listed, without asking") { m.sessions.contains { $0.id == id && $0.name == "made here" } }
    guard let pane = m.sessions.first(where: { $0.id == id })?.panes.first else { return check(false, "\(way): has a pane") }

    // From outside, as an agent's hook would.
    var r = Cx.Request(op: .report, id: pane)
    r.agent = .init(tool: "claude", phase: .attention)
    let c = try await m.machine.open(); _ = try await c.ask(r); c.close()
    await until("\(way): an agent's state arrives by itself") { m.sessions.first { $0.id == id }?.agent?.phase == .attention }
    check(Fleet.grouped(m.sessions.map { .init(machine: m.id, session: $0) }).first?.0 == .waiting, "\(way): who waits is first")

    check(try await m.screen(pane, last: 5).split(separator: "\n", omittingEmptySubsequences: false).count <= 5, "\(way): reads the end of a screen")
    try await browsing(m, way)
    // A program there offers a file, by its name quotes and all.
    let there = FileManager.default.temporaryDirectory.appendingPathComponent("it's \(way) $HOME.bin"), content = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    try content.write(to: there)
    defer { try? FileManager.default.removeItem(at: there) }
    var b = Cx.Request(op: .browse, id: pane); b.text = there.path
    let o = try await m.machine.open(); let shownOn = try await o.ask(b).text; o.close()
    let all = Transfers.shared
    all.machine = { $0 == m.id ? m.machine : nil }
    await until("\(way): a file is offered") { all.front?.record.path == there.path }
    if let f = all.front {
        check(shownOn == "phone" && f.record.bytes == 3_000_000 && f.state == .offered && f.moved == 0, "\(way): and not fetched unasked")
        all.start(f)
        await until("\(way): it is fetched") { f.state == .done }
        check(f.file.flatMap { try? Data(contentsOf: $0) } == content && f.file?.lastPathComponent == there.lastPathComponent, "\(way): whole, under its name")
        all.dismiss(f)
        check(all.front == nil && f.file != nil, "\(way): dismissed, it is kept")
        let u = f.file
        all.remove(f)
        check(u.map { !FileManager.default.fileExists(atPath: $0.path) } == true && all.all.isEmpty, "\(way): removed, it is gone")
    }
    try await transfers(m, way)
    try await blocks(m, pane, in: id, way)

    _ = try await m.split(pane, .vertical)
    let tab = try await m.newTab(in: id, like: pane)
    await until("\(way): split and new tab") { m.sessions.first { $0.id == id }?.panes.count == 3 }
    if let s = try await m.session(id) {
        let t = SessionLayout.tabs(s, live: Set(m.panes.keys))
        check(t.count == 2 && t[0].tree.panes.count == 2 && t[1].tree.panes == [tab ?? ""], "\(way): in their places", "\(t)")
    }
    let work = SessionTab.Group(id: UUID().uuidString, name: "Work")
    try await m.move([tab ?? ""], in: id, to: work)
    await until("\(way): tab in a new group") { m.tabs[id]?.map(\.group) == [nil, work] && m.groups == [work] }
    if let s = m.sessions.first(where: { $0.id == id }) {
        let p = Fleet.split(.init(machine: m.id, session: s), m.tabs[id] ?? [], { _ in nil })
        check(p.map(\.group) == [nil, work] && p.map(\.panes.count) == [2, 1] && !p[0].isWhole && Set(p.map(\.id)).count == 2, "\(way): the list has its tabs by group", "\(p)")
        let one = Fleet.split(.init(machine: m.id, session: s), (m.tabs[id] ?? []).filter { $0.group != nil }, { _ in nil })
        check(one.count == 1 && one[0].isWhole && one[0].group == work, "\(way): and whole when all are in one group")
    }
    if let s = m.sessions.first(where: { $0.id == id }) {
        let part = { (g: Fleet.Group, at: Double) in
            var s = s
            s.updated = .init(timeIntervalSince1970: at)
            return Fleet.Part(item: .init(machine: m.id, session: s), group: work, tabs: [], isWhole: true, state: g)
        }
        let order = Fleet.sorted([part(.idle, 9), part(.working, 5), part(.waiting, 1), part(.working, 7)])
        check(order.map(\.state) == [.waiting, .working, .working, .idle] && order[1].item.session.updated > order[2].item.session.updated, "\(way): who waits is first in its group")
    }
    try await m.rename(work, to: "Office")
    await until("\(way): group renamed") { m.groups.map(\.name) == ["Office"] }
    try await m.move([tab ?? ""], in: id, to: nil)
    await until("\(way): out of the group") { m.tabs[id]?.count == 2 && m.groups.isEmpty }
    try await m.rename(id, to: "renamed")
    await until("\(way): renamed") { m.sessions.first { $0.id == id }?.name == "renamed" }

    // A shell, both ways.
    let a = try await m.machine.open()
    r = .init(op: .attach, id: pane); r.size = .init(cols: 61, rows: 20)
    _ = try await a.ask(r)
    a.send(.input, Data("echo $((40+2))-$COLUMNS\r".utf8))
    var said = Data()
    let limit = Task { try await Task.sleep(for: .seconds(8)); a.close() }
    while !said.contains(Data("42-61".utf8)), let (k, d) = try? await a.next() { if k == .output { said += d } }
    limit.cancel(); a.close()
    check(said.contains(Data("42-61".utf8)), "\(way): types into a shell and reads it")

    // Nothing gave this server an environment, and the phone sends none.
    let e = try await m.machine.open()
    r = .init(op: .attach, id: pane); r.size = .init(cols: 200, rows: 20)
    _ = try await e.ask(r)
    e.send(.input, Data("echo \"<$TERM|$HOME|${PATH:+path}>\"\r".utf8))
    let want = Data("<xterm-256color|\(env["HOME"]!)|path>".utf8)
    said = Data()
    let late = Task { try await Task.sleep(for: .seconds(8)); e.close() }
    while !said.contains(want), let (k, d) = try? await e.next() { if k == .output { said += d } }
    late.cancel(); e.close()
    check(said.contains(want), "\(way): a new shell has an environment", String(decoding: said.suffix(300), as: UTF8.self))

    // Larger than any buffer on the way.
    let big = Data((0..<5_000_000).map { UInt8(truncatingIfNeeded: $0 &* 7 >> 2) })
    let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try big.write(to: f)
    let empty = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data().write(to: empty)
    var paths: [String] = []
    let batch = try await all.send([("it's a photo.png", f), ("empty", empty)], to: m.machine) { paths += $0 }
    await until("\(way): files are sent") { batch.members.allSatisfy { $0.state == .done } }
    check(paths.count == 2 && FileManager.default.contents(atPath: paths[0]) == big && batch.fraction == nil, "\(way): whole, and in their order", "\(paths)")
    check(paths.last.flatMap { FileManager.default.contents(atPath: $0) } == Data(), "\(way): sends an empty file")
    all.clear()

    // Back from the background, or on another network: at the first try.
    for n in 1...3 {
        m.retry()
        var lost = false
        for _ in 0..<200 where m.state != .ready { if case .lost = m.state { lost = true }; try await Task.sleep(for: .milliseconds(10)) }
        check(m.state == .ready && !lost, "\(way): connects again, \(n)", "\(m.state)")
    }
    m.stop(); m.start(); m.retry()
    await until("\(way): stopped while connecting, connects") { m.state == .ready }

    try await m.end(id)
    await until("\(way): ended") { !m.sessions.contains { $0.id == id } }
    m.stop()
}

@MainActor func browsing(_ m: MachineModel, _ way: String) async throws {
    let fm = FileManager.default, at = fm.temporaryDirectory.appendingPathComponent("it's a \(way) $HOME folder").resolvingSymlinksInPath()
    try? fm.removeItem(at: at)
    try fm.createDirectory(at: at.appendingPathComponent("-n folder"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: at) }
    let names = ["two\nlines", "-e", "caf\u{e9} \u{1F600}.txt", ".hidden", "a 'quote'  and \"two\"", "file 10", "file 9"]
    for (i, n) in names.enumerated() { try Data(count: i + 1).write(to: at.appendingPathComponent(n)) }
    try fm.createSymbolicLink(at: at.appendingPathComponent("link"), withDestinationURL: at.appendingPathComponent("-n folder"))
    let f = try await m.folder(at.path)
    let files = Dictionary(f.entries.filter { $0.kind == .file }.map { ($0.name.precomposedStringWithCanonicalMapping, $0.bytes) }, uniquingKeysWith: { $1 })
    check(files == Dictionary(uniqueKeysWithValues: names.enumerated().map { ($1, Int64($0 + 1)) }), "\(way): lists files by any name, with their size", "\(files)")
    check(Set(f.entries.filter { $0.kind == .folder }.map(\.name)) == ["-n folder", "link"] && f.entries.count == 9, "\(way): follows a link to a folder", "\(f.entries.map(\.name))")
    check(f.entries.allSatisfy { fm.fileExists(atPath: $0.path) && abs($0.changed.timeIntervalSinceNow) < 60 }, "\(way): their paths and times are right")
    let shown = f.sorted(by: .name, hidden: false).map(\.name)
    check(shown.prefix(2) == ["-n folder", "link"] && !shown.contains(".hidden") && shown.firstIndex(of: "file 9")! < shown.firstIndex(of: "file 10")!, "\(way): folders first, numbers in order", "\(shown)")
    check(f.sorted(by: .largest, hidden: true, search: "FILE").map(\.name) == ["file 9", "file 10"], "\(way): searches and sorts by size")
    check(try await m.folder(at.path + "/-n folder").entries.isEmpty, "\(way): an empty folder is empty")
    let top = try await m.folder("/"), home = try await m.folder(nil)
    check(top.path == "/" && top.entries.contains { $0.path == "/usr" && $0.kind == .folder } && home.path.count > 1, "\(way): the top and the home folder", home.path)
    do { _ = try await m.folder("/no/such"); check(false, "\(way): a missing folder") } catch { check(error.localizedDescription.contains("not there"), "\(way): says when a folder is missing", "\(error)") }
    check(Folder.trail("/a/b c") == ["/a", "/a/b c"] && Folder.trail("/").isEmpty, "the folders above one")
}

@MainActor func offers() async throws {
    let info = { Cx.MachineInfo(name: $0, os: "linux", online: true, open: $1) }
    let have = [Machine(name: "x", way: Machine.tailscale("Studio.t.ts.net")!)]
    check(Fleet.offered([info("studio", true), info("mini", true), info("shut", false), info("mini", true)], besides: have).map(\.name) == ["mini"],
          "offers what is open and not here, once")

    func fleet(_ port: String) async -> Fleet {
        let f = Fleet(file: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        f.setActive(true)
        f.save(.init(name: "here", way: Machine.tailscale("127.0.0.1:" + port)!))
        await until("offers: connects") { !f.asked.isEmpty }
        await f.look()
        return f
    }
    let f = await fleet(env["CX_TEST_PORT"]!)
    check(f.found.count == 3 && f.offered.map(\.name) == ["box", "mini"], "a server names the other machines", "\(f.found)")
    if let m = f.offered.first { f.add(m) }
    check(f.offered.map(\.name) == ["mini"] && f.machines.last?.machine.way == .tailscale(name: "box", port: 4279), "one added is offered no more")
    f.setActive(false)

    if let old = env["CX_TEST_OLD"] {
        let f = await fleet(old)
        check(f.found.isEmpty && f.machines[0].state == .ready, "an older server is asked in vain, quietly")
        f.setActive(false)
    }
}

@MainActor func refusals() async {
    func why(_ port: String) async -> String {
        do { _ = try await Machine(name: "", way: Machine.tailscale("127.0.0.1:" + port)!).open(); return "connected" } catch { return error.localizedDescription }
    }
    let closed = await why("1"), stranger = await why(env["CX_TEST_STRANGER"] ?? "1")
    check(closed.contains("Not open to your devices"), "says when the machine isn't open", closed)
    check(stranger.contains("doesn't let"), "says when the server won't have us", stranger)
}

@MainActor func ssh() async throws {
    guard let port = env["CX_TEST_SSH_PORT"].flatMap(Int.init), let key = env["CX_TEST_SSH_KEY"], let command = env["CX_TEST_PROXY"] else { return }
    let login = SSHLogin(hostname: "127.0.0.1", port: port, username: NSUserName(), auth: .privateKey)
    // The Keychain is the user's; the test hands the key over itself.
    let answering = Task { while !Task.isCancelled { if let r = HostKeyTrust.shared.pending { HostKeyTrust.shared.resolve(r, trust: true) }; try? await Task.sleep(for: .milliseconds(20)) } }
    defer { answering.cancel() }
    let secret = SSHCredentials(address: login.address, method: .privateKey(private: try String(contentsOfFile: key, encoding: .utf8), public: nil, passphrase: nil))
    SSHLines.shared.credentials = { _ in secret }
    SSHLink.command = command
    try await server(.init(.init(name: "ssh", way: .ssh(login))), "ssh")
    try await pairing(over: .init(name: "ssh", way: .ssh(login)))

    // The same sshd, as a machine that only the node can find.
    let f = FakeTailnet(), before = Tailnet.shared
    f.peers = [FakeTailnet.peer("box", "100.64.0.9")]; f.ports = ["100.64.0.9": UInt16(port)]
    let t = Tailnet(core: f.core, dir: scratch(), control: nil)
    t.showPage = { _, _ in }; t.hidePage = {}
    Tailnet.shared = t
    defer { Tailnet.shared = before }
    t.signIn(); await until("ssh over the tailnet: signs in") { t.phase == .waiting }
    f.set("running"); await until("ssh over the tailnet: is in") { t.phase == .running }
    var there = login; there.id = UUID(); there.hostname = "box"; there.port = 22
    let m = MachineModel(.init(name: "box", way: .ssh(there)))
    m.start()
    await until("ssh over the tailnet: connects") { m.state == .ready }
    check(f.dialled == ["100.64.0.9"], "ssh over the tailnet: went through the node", "\(f.dialled)")
    m.stop()
    await t.signOut()
}

if let folder = env["CX_TEST_REAL"] {
    do { try await real(folder) } catch { check(false, "real", "\(error)") }
    print(failed == 0 ? "all passed" : "\(failed) failed")
    exit(Int32(min(failed, 100)))
}
layout()
names()
hosts()
tailnetNames()
colours()
motion()
watching()
terminals()
keysAndPanes()
finding()
programs()
filesAndPages()
history()
await welcome()
await refusals()
do { try await server(.init(.init(name: "tcp", way: Machine.tailscale("127.0.0.1:" + env["CX_TEST_PORT"]!)!)), "tailscale") } catch { check(false, "tailscale", "\(error)") }
do { try await elsewhere() } catch { check(false, "elsewhere", "\(error)") }
do { try await parts() } catch { check(false, "parts", "\(error)") }
do { try await review() } catch { check(false, "review", "\(error)") }
do { try await output() } catch { check(false, "output", "\(error)") }
do { try await offers() } catch { check(false, "offers", "\(error)") }
do { try await tailnetAfterReinstall() } catch { check(false, "tailnet after a reinstall", "\(error)") }
do { try await tailnet() } catch { check(false, "tailnet", "\(error)") }
do { try await ssh() } catch { check(false, "ssh", "\(error)") }
print(failed == 0 ? "all passed" : "\(failed) failed")
exit(Int32(min(failed, 100)))
