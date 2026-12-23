import Foundation

/// The phone's end and a real server's, with TLS between them.
@MainActor func pairing(over ssh: Machine) async throws {
    let env = ProcessInfo.processInfo.environment
    guard env["CX_TEST_PAIR"] != nil else { return print("--    pairing: no cx-tailnet to test with") }
    let local = try await ssh.open()
    defer { local.close() }
    func ask(_ what: String?, hosts: [String]? = nil) async throws -> Cx.Reply {
        var r = Cx.Request(op: .pair); r.text = what; r.allow = hosts
        return try await local.ask(r)
    }
    func begin() async throws -> PairLink? { try await ask("start", hosts: ["127.0.0.1"]).pairing?.link.flatMap(PairLink.init) }
    guard let link = try await begin() else { return check(false, "pairing: a code") }

    final class Shown: @unchecked Sendable { var digits: String? }
    let shown = Shown()
    let going = Task { try await Pairing.pair(link, as: "Test Phone") { shown.digits = $0 } }
    var asking: Cx.PairInfo?
    for _ in 0..<100 where asking?.state != .asking { asking = try await ask(nil).pairing; try await Task.sleep(for: .milliseconds(50)) }
    check(asking?.name == "Test Phone" && asking?.digits != nil && asking?.digits == shown.digits, "pairing: both show the same number", "\(asking?.digits ?? "-") \(shown.digits ?? "-")")
    _ = try await ask("yes")
    let c = try await CxChannel.open(going.value)
    check(try await c.ask(.init(op: .ping)).ok, "pairing: let in at once")
    c.close()

    try await server(.init(.init(name: "paired", way: .paired(link.computer))), "paired")
    do { _ = try await Pairing.pair(link, as: "x") { _ in }; check(false, "pairing: a code works once") } catch { check("\(error.localizedDescription)".contains("used"), "pairing: a code works once", error.localizedDescription) }

    var wrong = link.computer; wrong.key = String(repeating: "A", count: 43)
    do { _ = try await Pairing.open(wrong); check(false, "pairing: another computer") } catch { check(error.localizedDescription.contains("Another computer"), "pairing: another computer is hung up on", error.localizedDescription) }

    let open = try await CxChannel.open(Pairing.open(link.computer))
    var r = Cx.Request(op: .devices)
    let all = try await local.ask(r).devices ?? []
    check(all.map(\.name) == ["Test Phone"] && all[0].seen != nil, "pairing: the device is listed")
    r.text = "remove"; r.id = "Test Phone"
    check(try await local.ask(r).devices == [], "pairing: and removed")
    do { _ = try await open.ask(.init(op: .ping)); check(false, "pairing: a removed device is cut off") } catch { check(true, "pairing: a removed device is cut off") }
    do { _ = try await Pairing.open(link.computer); check(false, "pairing: and can't come back") } catch { check(true, "pairing: and can't come back") }

    // Paired and refused.
    guard let second = try await begin() else { return check(false, "pairing: a second code") }
    let refused = Task { try await Pairing.pair(second, as: "x") { _ in } }
    for _ in 0..<100 { if try await ask(nil).pairing?.state == .asking { break }; try await Task.sleep(for: .milliseconds(50)) }
    _ = try await ask("no")
    do { _ = try await refused.value; check(false, "pairing: a no is a no") } catch { check(error.localizedDescription.contains("didn't let"), "pairing: a no is a no", error.localizedDescription) }
}
