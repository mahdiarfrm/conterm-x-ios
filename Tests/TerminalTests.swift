import Foundation
import SwiftUI

@MainActor func terminals() {
    var m = ScreenMode()
    m.read(Data("$ ls\r\n\u{1b}[?25h\u{1b}[1;31mred".utf8))
    check(!m.isFullScreen, "a prompt is no full-screen program")
    m.read(Data("\u{1b}[?10".utf8)); m.read(Data("49h~".utf8))
    check(m.isFullScreen, "one is noticed, also in two pieces")
    m.read(Data("\u{1b}[2J\u{1b}[?25l\u{1b}[49h\u{1b}]0;title\u{07}".utf8))
    check(m.isFullScreen, "and not lost over other sequences")
    m.read(Data("\u{1b}[?1;1049l".utf8))
    check(!m.isFullScreen, "nor missed when it ends")
    m.read(Data("\u{1b}[?1049h\u{1b}c".utf8))
    check(!m.isFullScreen, "a reset ends it too")
    m.read(Data("\u{1b}[?1049h\u{1b}".utf8)); m.read(Data("[?1049l".utf8))
    check(!m.isFullScreen, "an escape at the very end is kept")

    let slide = { (c: CGFloat) in Raised<EmptyView>.slide(cursor: c, line: 10, height: 700, room: 400) }
    check(slide(100) == 0 && slide(370) == 0 && slide(500) == 130 && slide(700) == 300, "the cursor stays above the keyboard", "\([100, 370, 500, 700].map(slide))")
    let tree = PaneTree.split(axis: .horizontal, fraction: 0.5, .pane("A"), .split(axis: .vertical, fraction: 0.25, .pane("B"), .pane("C")))
    check(tree.top(of: "A", in: 401) == 0 && tree.top(of: "B", in: 401) == 0 && tree.top(of: "C", in: 401) == 101, "knows where a split begins")

    let rule = String(repeating: "─", count: 30)
    let box = ["step 1", rule, "❯ hello brave new world", "  second line", "  日本 x", rule, "  auto mode on"]
    func move(_ x: Int, _ y: Int, _ tx: Int, _ ty: Int, in rows: [String]) -> Int? {
        CursorMove.steps(from: .init(x: x, y: y), to: .init(x: tx, y: ty)) { rows.indices.contains($0) ? rows[$0] : nil }
    }
    check(move(12, 3, 8, 2, in: box) == -26 && move(8, 2, 12, 3, in: box) == 26, "a tap moves the cursor between an input's rows")
    check(move(8, 2, 28, 2, in: box) == 15 && move(8, 2, 0, 2, in: box) == -6, "and never past an end")
    check(move(2, 4, 6, 4, in: box) == 2 && move(24, 2, 22, 2, in: box) == -2, "wide characters are one, a space at the end counts")
    check(move(8, 2, 3, 0, in: box) == nil && move(8, 2, 3, 6, in: box) == nil, "outside of the input nothing moves")
    check(move(5, 1, 3, 1, in: ["out", "❯ make"]) == -2 && move(5, 1, 1, 0, in: ["out", "❯ make"]) == nil && move(3, 0, 1, 0, in: ["output"]) == nil, "without a frame only the prompt's row is one")

    var held = StandInText()
    let end = held.text(held.length - 6..<held.length)
    check(end.count == 6 && !end.contains(" ") && end.contains("-"), "the keyboard sees words before the cursor", end)
    for _ in 0..<5000 { held.deleted(1) }
    check(!held.text(held.length - 1..<held.length).isEmpty, "and still does after a long delete")

    typealias Side = ArrowKey.Side
    check(ArrowKey.side(.init(width: 3, height: -4), was: nil) == nil, "the middle of the arrow key is no arrow")
    check(ArrowKey.side(.init(width: 3, height: -14), was: nil) == .up && ArrowKey.side(.init(width: -20, height: 2), was: .up) == .left, "its sides are")
    check(ArrowKey.side(.init(width: 20, height: 22), was: .right) == .right && ArrowKey.side(.init(width: 20, height: 40), was: .right) == .down, "a diagonal doesn't waver")
}

func filesAndPages() {
    check(Offer.read("/a/b c.png") == .file("/a/b c.png") && Offer.read("https://x.dev/a") == .page(URL(string: "https://x.dev/a")!)
        && Offer.read("http://localhost:3000") == .local(URL(string: "http://localhost:3000")!), "tells files from pages")
    check(["", "file:///etc/passwd", "tel:1", "/", "/a/..", "x.png", "https://"].allSatisfy { Offer.read($0) == nil } && Offer.read(nil) == nil, "offers nothing else")
    check(Offer.fileName("/a/b\n.png") == "b.png", "a name has no control characters")
}

func programs() {
    func pane(_ title: String?, agent: Cx.Agent? = nil, command: String? = nil, cwd: String? = "/x/web") -> Cx.PaneInfo {
        var p = Cx.PaneInfo(id: "P", pid: 1, size: .init(cols: 80, rows: 24), attached: false, cwd: cwd, title: title, created: .now)
        p.agent = agent; p.command = command; p.running = command != nil
        return p
    }
    let claude = Cx.Agent(tool: "claude", phase: .working)
    check(Program.icon(pane(nil, agent: claude)) == .mark("Mark-claude") && Program.icon(pane(nil, command: "sudo FOO=1 /usr/bin/vim -n a")) == .symbol("pencil.line")
        && Program.icon(pane(nil)) == .symbol("terminal") && Program.icon(nil) == .symbol("terminal"), "a program has its icon")
    check(Program.topic("✳ Fix the login") == "Fix the login" && Program.topic("⠂ Fix the login") == "Fix the login" && Program.topic("✳ Claude Code") == nil && Program.topic("") == nil,
          "reads what a chat is about")
    var s = Cx.SessionInfo(id: "S", label: nil, title: "Terminal 2", cwd: "/x/web", tabs: 1, panes: ["P"], open: true)
    check(Program.name(of: s, [pane("~"), pane("✳ Fix the login", agent: claude)]) == "Fix the login", "a session is named after its chat")
    check(Program.name(of: s, [pane("✳ Claude Code", agent: claude)]) == "Claude Code", "or its agent")
    check(Program.name(of: s, [pane(nil)]) == "web", "or its folder, but not by a number")
    s.title = "claude --continue"
    check(Program.name(of: s, [pane(nil, agent: claude, command: "claude --continue")]) == "Claude Code", "and not by how the agent was started")
    s.title = "Deploys"
    check(Program.name(of: s, [pane(nil)]) == "Deploys", "a tab's own name stays")
    s.label = "Mine"
    check(Program.name(of: s, [pane("✳ Fix the login", agent: claude)]) == "Mine", "the user's own name wins")
    check(MachineLink("conterm-x://machine?name=Studio&host=studio&port=4279")?.way == Machine.tailscale("studio"), "a code is a machine")
}
