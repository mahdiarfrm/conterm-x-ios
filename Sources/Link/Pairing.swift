import Foundation
import Security

/// A computer that knows this device by its key, and is known by its own.
struct PairedComputer: Codable, Hashable, Sendable {
    var hosts: [String]
    var port: UInt16
    /// The hash of its public key. Whoever else answers is hung up on.
    var key: String
}

/// Connections to paired computers. The Go code of conterm-x does the TLS, on
/// both ends the same.
enum Pairing {
    /// Where this device's key is in the Keychain. It never leaves the device.
    private static let slot = UUID(uuidString: "7C0A1C52-3B0E-4F57-9A55-0D6C1F6E4280")!
    private static let lock = NSLock()
    /// Kept while the app runs, as the Keychain is shut on a locked device.
    private nonisolated(unsafe) static var seed: String?

    private static func known() -> String? {
        lock.withLock {
            if seed == nil { seed = KeyStore.shared.get(for: slot, kind: .privateKey) }
            return seed
        }
    }
    /// Made for the first computer. Only while the user is there: on a locked
    /// device a key that can't be read would look like none.
    private static func made() throws -> String {
        if let s = known() { return s }
        var b = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, b.count, &b) == errSecSuccess else { throw LinkError("This device can't make a key.") }
        let s = Data(b).base64EncodedString()
        #if DEBUG
        // The tests have no Keychain.
        if ProcessInfo.processInfo.environment["CX_TEST_PORT"] != nil { lock.withLock { seed = s }; return s }
        #endif
        try KeyStore.shared.set(s, for: slot, kind: .privateKey)
        lock.withLock { seed = s }
        return s
    }

    private struct Request: Encodable { var seed: String, server: String, hosts: [String], port: UInt16, code: String?, name: String? }
    private struct Answer: Decodable { var ok: Bool, error: String?, digits: String? }

    static func open(_ c: PairedComputer) async throws -> FDLink {
        guard let seed = known() else { throw LinkError("This device's key is missing or locked. If it stays so, pair it again.") }
        return try await reach(.init(seed: seed, server: c.key, hosts: c.hosts, port: c.port, code: nil, name: nil), within: 20) { _ in }
    }

    /// Pairs, and leaves the connection it was let in by.
    static func pair(_ l: PairLink, as name: String, shows digits: @escaping @Sendable (String) -> Void) async throws -> FDLink {
        try await reach(.init(seed: made(), server: l.key, hosts: l.hosts, port: l.port, code: l.code, name: name), within: 330, digits)
    }

    private static func reach(_ r: Request, within seconds: Double, _ digits: @escaping @Sendable (String) -> Void) async throws -> FDLink {
        let fd = cxpair_open(String(decoding: try JSONEncoder().encode(r), as: UTF8.self))
        guard fd >= 0 else { throw LinkError("This device can't open a connection.") }
        let link = FDLink(fd)
        let limit = Task { try await Task.sleep(for: .seconds(seconds)); link.close() }
        defer { limit.cancel() }
        return try await withTaskCancellationHandler {
            while let d = try await link.readLine() {
                let a = try JSONDecoder().decode(Answer.self, from: d)
                guard a.ok else { link.close(); throw LinkError(a.error ?? "The computer refused.") }
                guard let n = a.digits, !n.isEmpty else { return link }
                digits(n)
            }
            try Task.checkCancellation()
            throw LinkError("The connection was lost.")
        } onCancel: { link.close() }
    }
}
