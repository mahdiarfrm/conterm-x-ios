import Foundation

func watching() {
    let m = UUID(), other = UUID(), t = Date(timeIntervalSince1970: 1_000_000)
    func ref(_ s: String) -> SessionRef { .init(machine: m, session: s) }
    var w = Watch()
    check(w.take(["a": .working, "b": .done, "c": .idle], on: m, at: t, afterGap: true).isEmpty && w.known.count == 1, "only an agent at work is watched")
    check(w.known[ref("a")]?.since == nil, "doesn't guess when it started")
    check(w.take(["a": .done, "b": .working], on: m, at: t, afterGap: false) == [.init(ref: ref("a"), phase: .done)], "says that one is done")
    check(w.known[ref("b")]?.since == t && w.isBusy, "counts from when it saw it start")
    check(w.take(["a": .done, "b": .waiting], on: m, at: t + 60, afterGap: false) == [.init(ref: ref("b"), phase: .waiting)], "says that one waits")
    check(w.take(["a": .done, "b": .waiting], on: m, at: t + 61, afterGap: false).isEmpty, "says it once")
    _ = w.take(["a": .done, "b": .working], on: m, at: t + 90, afterGap: false)
    check(w.known[ref("b")]?.since == t, "an answer doesn't start the time again")
    check(w.order(at: t + 90).map(\.0.session) == ["b", "a"], "who works is before who is done")
    check(w.order(at: t + 1000).map(\.0.session) == ["b"], "what is done is soon no news")
    _ = w.take(["x": .waiting], on: other, at: t + 90, afterGap: false)
    check(w.order(at: t + 90).first?.0.session == "x" && w.known.count == 3, "who waits is first, and machines are kept apart")
    let copy = (try? JSONEncoder().encode(w)).flatMap { try? JSONDecoder().decode(Watch.self, from: $0) }
    check(copy == w, "is the same after a launch")
    w.saw(ref("a")); w.saw(ref("b"))
    check(w.known[ref("a")] == nil && w.known[ref("b")] != nil, "what was looked at is no news")
    w.forget(besides: [m]); _ = w.take([:], on: m, at: t, afterGap: false)
    check(w == Watch() && !w.isBusy, "forgets what is gone")
    let back = LiveLink.read(LiveLink.url(machine: m, session: "a b&c"))
    check(back?.machine == m && back?.session == "a b&c", "a link opens its session")
    check(LiveLink.read(URL(string: "conterm-x://machine?host=a&port=1")!) == nil && MachineLink(LiveLink.url(machine: m, session: "a").absoluteString) == nil, "and isn't taken for a machine's")
    let long = String(repeating: "\u{1F600}", count: 80), row = LiveState.Row(id: UUID().uuidString, machine: m, name: long, place: String(long.prefix(40)), icon: "Mark-opencode", phase: .working, since: t)
    let size = (try? JSONEncoder().encode(LiveState(rows: [row, row, row], more: 9, asOf: t)))?.count ?? .max
    check(size < 4096, "the longest update is small enough for iOS", "\(size)")
}
