import Foundation

/// What `Protocol.swift` needs of the server's Tailscale node.
public enum TailNode {
    public enum State: String, Codable, Sendable { case off, starting, needsLogin, needsApproval, running }
}

/// How the Mac app and `cx` write a machine on the tailnet.
public enum Tailscale {
    public static let scheme = "ts://"
    /// "studio" for `studio-cx`, and for the `studio-cx-1` that Tailscale makes
    /// when the name is taken, as after signing in anew.
    public static func plain(_ name: String) -> String {
        guard let r = name.range(of: #"-cx(-\d+)?$"#, options: [.regularExpression, .caseInsensitive]), r.lowerBound > name.startIndex else { return name }
        return String(name[..<r.lowerBound])
    }
}
