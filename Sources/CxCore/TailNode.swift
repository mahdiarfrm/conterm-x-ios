/// What `Protocol.swift` needs of the server's Tailscale node.
public enum TailNode {
    public enum State: String, Codable, Sendable { case off, starting, needsLogin, needsApproval, running }
}
