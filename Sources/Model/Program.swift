import Foundation

/// What runs in a pane, for its icon and its name.
enum Program {
    private static let symbols: [String: String] = {
        let all: [(String, String)] = [
            ("sparkle", "gemini copilot aider amp pi"),
            ("pencil.line", "vi vim nvim nano emacs hx helix micro"), ("arrow.triangle.branch", "git lazygit tig jj"),
            ("network", "ssh mosh curl wget ping"), ("chart.bar", "top htop btop"), ("text.alignleft", "tail less more man bat journalctl"),
            ("shippingbox", "podman kubectl k9s npm pnpm yarn bun"), ("hammer", "make cmake ninja cargo go swift xcodebuild gradle"),
            ("cylinder", "psql mysql sqlite3 redis-cli"), ("chevron.right", "python python3 node ruby irb"),
        ]
        return Dictionary(all.flatMap { s, names in names.split(separator: " ").map { (String($0), s) } }, uniquingKeysWith: { $1 })
    }()

    /// The program of a command line, without its folder and what is put
    /// before it.
    static func name(_ command: String) -> String? {
        command.split(whereSeparator: \.isWhitespace).lazy.map(String.init)
            .first { !["sudo", "env", "exec", "time", "nohup", "caffeinate"].contains($0) && !$0.contains("=") && !$0.hasPrefix("-") }
            .map { ($0 as NSString).lastPathComponent }
    }

    /// A program's own mark, one of the images, or else a symbol.
    enum Icon: Equatable { case mark(String), symbol(String) }
    private static let marks = ["claude": "claude", "codex": "codex", "opencode": "opencode", "cursor": "cursor", "cursor-agent": "cursor", "docker": "docker", "gh": "github"]

    static func icon(_ p: Cx.PaneInfo?) -> Icon {
        let agent = p?.agent?.tool
        guard let n = agent ?? (p?.running == true ? p?.command.flatMap(name) : nil) else { return .symbol("terminal") }
        if let m = marks[n] { return .mark("Mark-" + m) }
        return .symbol(symbols[n] ?? (agent == nil ? "terminal" : "sparkle"))
    }

    /// An agent's title is what the chat is about, after a mark that turns
    /// while it works: `✳ Fix the login`. Nil when it has no name yet.
    static func topic(_ title: String?) -> String? {
        guard let title, let mark = title.unicodeScalars.first else { return nil }
        let isMark = (0x2720...0x274B).contains(mark.value) || (0x2800...0x28FF).contains(mark.value) || mark == "·" || mark == "✢"
        let name = (isMark ? String(title.dropFirst()) : title).trimmingCharacters(in: .whitespaces)
        return name.isEmpty || ["claude", "claude code", "codex", "opencode"].contains(name.lowercased()) ? nil : name
    }

    static func title(_ p: Cx.PaneInfo?) -> String? {
        if let l = p?.label { return l }
        if let t = topic(p?.title) { return t }
        if let a = p?.agent?.tool { return a == "claude" ? "Claude Code" : a.prefix(1).uppercased() + a.dropFirst() }
        if p?.running == true, let c = p?.command, let l = c.split(whereSeparator: \.isNewline).first { return String(l) }
        return SessionLayout.folder(p?.cwd)
    }

    /// Where a pane is, unless its title says so already.
    static func place(_ p: Cx.PaneInfo?, under title: String) -> String? {
        SessionLayout.place(p?.cwd).flatMap { title.hasSuffix($0) ? nil : $0 }
    }

    /// The name the user gave a session, or what its agent's chat is about.
    /// `Terminal 2` is a number the Mac app gives, which says nothing.
    static func name(of s: Cx.SessionInfo, _ panes: [Cx.PaneInfo]) -> String {
        if let l = s.label, !l.isEmpty { return l }
        let agents = panes.filter { $0.agent != nil }.sorted { rank($0) < rank($1) }
        if let t = agents.lazy.compactMap({ $0.label ?? topic($0.title) }).first { return t }
        // One started with a command is called by it, which for an agent is
        // only how it was started.
        if let a = agents.first, a.command == s.title { return title(a) ?? s.title }
        guard s.title.isEmpty || s.title.wholeMatch(of: /Terminal \d+/) != nil else { return s.title }
        return agents.first.flatMap(title) ?? SessionLayout.folder(panes.first?.cwd ?? s.cwd) ?? (s.title.isEmpty ? String(localized: "Session") : s.title)
    }
    private static func rank(_ p: Cx.PaneInfo) -> Int { switch p.agent?.phase { case .attention: 0; case .working: 1; default: 2 } }
}
