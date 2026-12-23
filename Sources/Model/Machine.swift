import Foundation

/// How a machine is reached over ssh. Its secret is in the Keychain.
struct SSHLogin: Codable, Hashable, Sendable, Identifiable {
    enum Auth: String, Codable, Sendable { case password, privateKey }
    var id = UUID()
    var hostname = ""
    var port = 22
    var username = ""
    var auth = Auth.password
    var keyID: UUID?
    var address: HostAddress { .init(hostname: hostname, port: port, username: username, credentialID: id) }
}

struct HostAddress: Hashable, Sendable {
    var hostname: String
    var port: Int = 22
    var username: String
    /// Identifies the stored key or password.
    var credentialID: UUID?
    var target: String { "\(username)@\(hostname)" }
}

/// A machine whose sessions are shown here.
struct Machine: Codable, Hashable, Sendable, Identifiable {
    enum Way: Codable, Hashable, Sendable {
        case tailscale(name: String, port: UInt16)
        case ssh(SSHLogin)
        case paired(PairedComputer)
    }
    var id = UUID()
    var name: String
    var way: Way

    private var host: String {
        switch way {
        case .tailscale(let name, _): name
        case .ssh(let l): l.hostname
        // The name outlasts an address.
        case .paired(let p): p.hosts.first { $0.contains(where: \.isLetter) && !$0.contains(":") } ?? name
        }
    }
    var linkName: String { host }
    /// Whether a link is to this one, by its address or the name it was given.
    func has(_ link: SessionLink) -> Bool { link.isOn(host) || link.machine.caseInsensitiveCompare(name) == .orderedSame }

    func open() async throws -> CxChannel {
        switch way {
        case .tailscale(let name, let port):
            if let own = try await Tailnet.shared.dial(name, port) { return try await CxChannel.open(own) }
            else {
                do { return try await CxChannel.open(TCPLink.open(host: name, port: port)) } catch {
                    guard await Tailnet.shared.phase == .expired else { throw error }
                    throw LinkError("Your sign-in to Tailscale has ended. Sign in again in Settings.")
                }
            }
        case .paired(let p): return try await CxChannel.open(Pairing.open(p))
        case .ssh(let login): return try await CxChannel.open(SSHLink.open(login))
        }
    }

    var detail: String {
        switch way {
        case .tailscale(let name, _): "Tailscale, \(name)"
        case .ssh(let l): "SSH, \(l.address.target)"
        case .paired(let p): "Paired, \(p.hosts.first ?? "")"
        }
    }

    /// `name`, `name:port`, or `ts://name` as the Mac shows it.
    static func tailscale(_ typed: String) -> Way? {
        var s = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("ts://") { s = String(s.dropFirst(5)) }
        var port = TCPLink.port
        let parts = s.split(separator: ":", omittingEmptySubsequences: false)
        // More colons are an IPv6 address.
        if parts.count == 2 {
            guard let p = UInt16(parts[1]), p > 0 else { return nil }
            s = String(parts[0]); port = p
        }
        guard !s.isEmpty, !s.contains(where: { $0.isWhitespace || $0 == "/" || $0 == "@" }) else { return nil }
        return .tailscale(name: s, port: port)
    }
}
