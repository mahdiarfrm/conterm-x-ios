import Foundation

/// Copies that were cut, over a real connection.
@MainActor func transfers(_ m: MachineModel, _ way: String) async throws {
    let fm = FileManager.default, at = scratch()
    try fm.createDirectory(at: at, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: at) }
    let there = at.appendingPathComponent("it's there"), part = at.appendingPathComponent("part")
    let one = Data((0..<2_000_000).map { UInt8(truncatingIfNeeded: $0 &* 13 >> 3) }), two = Data(one.reversed())
    var stamp = "", from: Int64 = -1
    func fetch(_ s: String?) async throws { try await m.machine.fetch(there.path, into: part, stamp: s, began: { stamp = $0; from = $2; _ = $1 }, progress: { _ in }) }

    try one.write(to: there)
    try await fetch(nil)
    check(from == 0 && (try? Data(contentsOf: part)) == one, "\(way): copies a file")
    try one.prefix(700_001).write(to: part)
    try await fetch(stamp)
    check(from == 700_001 && (try? Data(contentsOf: part)) == one, "\(way): goes on where it was", "\(from)")
    try await fetch(stamp)
    check(from == 2_000_000 && (try? Data(contentsOf: part)) == one, "\(way): one that is all there has nothing to go on with")

    // Of the same size, so only its time tells.
    try one.prefix(700_001).write(to: part)
    try two.write(to: there)
    try await fetch(stamp)
    check(from == 0 && (try? Data(contentsOf: part)) == two, "\(way): starts over when the file there has changed", "\(from)")

    do { try await m.machine.fetch("/no/such file", into: at.appendingPathComponent("gone"), stamp: nil, began: { _, _, _ in }, progress: { _ in }); check(false, "\(way): a missing file") }
    catch { check(error is CopyError && error.localizedDescription.contains("not there"), "\(way): says when a file is missing", "\(error)") }

    // An upload finds what came before, whoever left it.
    let folder = ".cache/conterm-x/uploads/test-\(UUID().uuidString)", home = URL(fileURLWithPath: env["HOME"]!).appendingPathComponent(folder)
    try fm.createDirectory(at: home, withIntermediateDirectories: true)
    try one.prefix(900_000).write(to: home.appendingPathComponent(".part.old"))
    let source = at.appendingPathComponent("source"); try one.write(to: source)
    var first: Int64?
    let path = try await m.machine.deliver(source, as: "a 'b'.bin", to: folder) { if first == nil { first = $0 } }
    check(first == 900_000 && fm.contents(atPath: path) == one, "\(way): an upload goes on where it was", "\(first ?? -1) \(path)")
    check(try fm.contentsOfDirectory(atPath: home.path) == ["a 'b'.bin"], "\(way): and leaves nothing else there")

    // Paused by hand, in the middle; then the app ends. Straight over the
    // loopback a smaller file is there before anyone can pause it.
    let large = at.appendingPathComponent("large"), whole = Data((0..<(way == "tailscale" ? 400 : 150)).map { UInt8(truncatingIfNeeded: $0) }.flatMap { [UInt8](repeating: $0, count: 1 << 20) })
    try whole.write(to: large)
    let root = at.appendingPathComponent("store")
    var all = Transfers(in: root)
    all.machine = { _ in m.machine }
    let t = all.fetch(large.path, bytes: Int64(whole.count), changed: .now, on: m.machine)
    for _ in 0..<5000 where t.moved == 0 { try await Task.sleep(for: .milliseconds(1)) }
    all.pause(t)
    let had = t.moved
    check(t.state == .paused && had > 0 && had < whole.count, "\(way): pauses in the middle", "\(had)")
    // At once: the one before is still on its way out of the file.
    all.start(t); all.pause(t); all.start(t); all.pause(t)
    try await Task.sleep(for: .milliseconds(300))
    all = Transfers(in: root)
    all.machine = { _ in m.machine }
    if let again = all.all.first {
        check(again.state == .paused && again.moved >= had, "\(way): paused, it is there after a new start", "\(again.moved)")
        all.start(again)
        await until("\(way): and goes on") { again.state == .done }
        check(again.file.flatMap { try? Data(contentsOf: $0) } == whole, "\(way): to the same file, whole")
        all.stop(again)
        check(again.state == .done, "\(way): what is done isn't stopped")
    } else { check(false, "\(way): kept between launches") }

    let up = try await all.send([("large", large)], to: m.machine) { _ in }
    let u = up.members[0]
    for _ in 0..<5000 where u.moved == 0 { try await Task.sleep(for: .milliseconds(1)) }
    all.pause(u)
    let sent = u.moved
    all.start(u)
    await until("\(way): a paused upload goes on") { u.state == .done }
    check(sent < whole.count && fm.contents(atPath: u.record.path) == whole, "\(way): and arrives whole", "\(sent)")
    all.clear()
    check(all.all.isEmpty && (try? fm.contentsOfDirectory(atPath: root.path)) == ["history.json"], "\(way): cleared, its files are gone")
}

/// What is kept between launches, without a machine.
@MainActor func history() {
    let fm = FileManager.default, root = scratch(), m = Machine(name: "Studio", way: .tailscale(name: "studio", port: 4279))
    defer { try? fm.removeItem(at: root) }
    var all = Transfers(in: root)
    for n in 0..<30 { all.offer("/x/\(n).png", bytes: 5, on: m) }
    all.offer("/x/29.png", bytes: 6, on: m)
    check(all.all.count == 20 && all.shown.count == 3 && all.front?.record.bytes == 6 && all.all.allSatisfy { $0.state == .offered }, "a program that keeps offering fills nothing", "\(all.all.count) \(all.shown.count)")
    all = Transfers(in: root)
    check(all.all.count == 20 && all.all.first?.name == "29.png" && all.shown.isEmpty && all.active.isEmpty, "the history is there after a new start, and nothing begins by itself")
    all.machine = { _ in nil }
    all.start(all.all[0])
    check({ if case .failed = all.all[0].state { true } else { false } }(), "says when its machine was removed")

    // Done, and its file went.
    let id = UUID(), dir = root.appendingPathComponent(id.uuidString)
    let r = Transfer.Record(id: id, way: .down, machine: m.id, machineName: m.name, path: "/x/a.txt", name: "a.txt", bytes: 2, state: .done)
    try? JSONEncoder().encode([r]).write(to: root.appendingPathComponent("history.json"))
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    try? fm.createDirectory(at: root.appendingPathComponent("stray"), withIntermediateDirectories: true)
    try? Data("hi".utf8).write(to: dir.appendingPathComponent("a.txt"))
    all = Transfers(in: root)
    check(all.all.first?.file != nil && !fm.fileExists(atPath: root.appendingPathComponent("stray").path), "a download is there as long as the history has it, and nothing else")
    all.machine = { _ in nil }
    all.again(all.all[0])
    check({ if case .failed = all.all[0].state { true } else { false } }() && all.all[0].file.flatMap { fm.contents(atPath: $0.path) } == Data("hi".utf8), "one that can't be fetched again keeps the copy that is here")
    try? JSONEncoder().encode([r]).write(to: root.appendingPathComponent("history.json"))
    all = Transfers(in: root)
    try? fm.removeItem(at: dir)
    check(all.all.first?.state == .done && all.all.first?.file == nil, "and it is known when its file is gone")
}
