import Foundation

/// Through ssh: a channel that runs `cx proxy` there, which joins it to the
/// server's socket. One connection to a machine carries all its channels.
final class SSHLink: ByteLink, @unchecked Sendable {
    /// As in conterm-x, CxRemote.command: `sh` looks for the tool, whatever
    /// shell the user has.
    nonisolated(unsafe) static var command = """
    exec sh -c 'for c in "$HOME/.local/share/conterm-x/Helpers/cx" /Applications/ContermX.app/Contents/Helpers/cx \
    "$HOME/Applications/ContermX.app/Contents/Helpers/cx" cx; do \
    p=$(command -v "$c") && exec "$p" proxy; done; exit 127'
    """

    let bytes: AsyncThrowingStream<Data, any Error>
    private let out: AsyncThrowingStream<Data, any Error>.Continuation
    private let outbound: AsyncStream<Data>.Continuation
    private let pump: Task<Void, Never>
    private let connection: SSHConnection
    private let channel: SSHChannelID

    static func open(_ login: SSHLogin) async throws -> SSHLink {
        let c = try await SSHLines.shared.connection(login)
        let (bytes, out) = AsyncThrowingStream<Data, any Error>.makeStream()
        let id: SSHChannelID
        do {
            id = try await c.execStream(command, onData: { out.yield($0) }, onClosed: { _ in out.finish() })
        } catch {
            // It may have been lost while nobody used it.
            await SSHLines.shared.drop(login.id)
            throw error
        }
        return SSHLink(c, id, bytes, out)
    }

    private init(_ c: SSHConnection, _ id: SSHChannelID, _ bytes: AsyncThrowingStream<Data, any Error>,
                 _ out: AsyncThrowingStream<Data, any Error>.Continuation) {
        connection = c; channel = id; self.bytes = bytes; self.out = out
        let (queue, outbound) = AsyncStream<Data>.makeStream()
        self.outbound = outbound
        // One task sends, so keys arrive in the order they were typed.
        pump = Task { for await d in queue { await c.write(d, to: id) } }
    }

    func send(_ d: Data) { outbound.yield(d) }
    func deliver(_ d: Data) async throws {
        await connection.write(d, to: channel)
        while await connection.pending(on: channel) > 1 << 20 {
            try await Task.sleep(for: .milliseconds(20))
        }
    }
    func close() {
        outbound.finish()
        out.finish()
        let c = connection, id = channel, pump = pump
        Task { await pump.value; await c.closeChannel(id) }
    }
}

/// The open ssh connections, one for each machine. On the main actor, so that
/// one dropped is gone before anyone can ask for the next.
@MainActor
final class SSHLines {
    static let shared = SSHLines()
    private var open: [UUID: SSHConnection] = [:]
    private var opening: [UUID: Task<SSHConnection, any Error>] = [:]
    /// Where the keys are; tests have their own.
    var credentials: (SSHLogin) -> SSHCredentials? = { KeyStore.shared.credentials(for: $0) }

    func connection(_ login: SSHLogin) async throws -> SSHConnection {
        if let c = open[login.id] { return c }
        if let t = opening[login.id] { return try await t.value }
        guard let credentials = credentials(login) else {
            throw LinkError("There is no password or key for it. Edit the machine to add one.")
        }
        let c = SSHConnection(address: login.address)
        let t = Task {
            await c.setOnClosed { _ in Task { await self.lost(login.id, c) } }
            try await c.connect(credentials, trust: .ask)
            return c
        }
        opening[login.id] = t
        do {
            _ = try await t.value
        } catch {
            if opening[login.id] == t { opening[login.id] = nil }
            throw error
        }
        // Dropped while it was being made: it belongs to nobody.
        guard opening[login.id] == t else { await c.shutdown(); throw CancellationError() }
        opening[login.id] = nil
        open[login.id] = c
        return c
    }

    private func lost(_ id: UUID, _ c: SSHConnection) { if open[id] === c { open[id] = nil } }

    /// In the background, or on another network, a socket dies without a word.
    func drop(_ id: UUID) {
        opening[id] = nil
        if let c = open.removeValue(forKey: id) { Task { await c.shutdown() } }
    }
}
