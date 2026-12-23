import Foundation
import Network

struct LinkError: LocalizedError, Equatable {
    var errorDescription: String?
    init(_ s: String) { errorDescription = s }
}

/// A pipe of bytes to a machine's server, whichever way it goes there.
protocol ByteLink: AnyObject, Sendable {
    /// What arrives. Ends when the other side closes, throws when it is lost.
    var bytes: AsyncThrowingStream<Data, any Error> { get }
    /// In the order of the calls.
    func send(_ d: Data)
    /// Returns when it is on its way, so a large file isn't all in memory.
    func deliver(_ d: Data) async throws
    func close()
}

/// Straight to the server, over the tailnet of the Tailscale app.
final class TCPLink: ByteLink, @unchecked Sendable {
    static let port: UInt16 = 4279

    let bytes: AsyncThrowingStream<Data, any Error>
    private let out: AsyncThrowingStream<Data, any Error>.Continuation
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "cx.tcp")

    private init(host: String, port: UInt16) {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 20; tcp.keepaliveInterval = 5; tcp.keepaliveCount = 3
        connection = NWConnection(host: .init(host), port: .init(rawValue: port)!, using: .init(tls: nil, tcp: tcp))
        (bytes, out) = AsyncThrowingStream.makeStream()
    }

    static func open(host: String, port: UInt16, timeout: Double = 8) async throws -> TCPLink {
        let link = TCPLink(host: host, port: port)
        do { try await link.start(timeout) } catch { link.close(); throw error }
        link.receive()
        return link
    }

    private func start(_ timeout: Double) async throws {
        // Touched on `queue` only.
        nonisolated(unsafe) var waiting: CheckedContinuation<Void, any Error>?
        nonisolated(unsafe) var why: NWError?
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
                queue.async { [self] in
                    waiting = c
                    nonisolated(unsafe) let end: (Result<Void, any Error>) -> Void = { waiting?.resume(with: $0); waiting = nil }
                    connection.stateUpdateHandler = { [weak self] s in
                        switch s {
                        case .ready: end(.success(()))
                        case .waiting(let e):
                            why = e
                            // Nobody listens there: waiting won't change it.
                            if case .posix(.ECONNREFUSED) = e { end(.failure(Self.explain(e))) }
                        case .failed(let e):
                            end(.failure(Self.explain(e)))
                            self?.out.finish(throwing: Self.explain(e))
                        case .cancelled:
                            end(.failure(CancellationError()))
                            self?.out.finish()
                        default: break
                        }
                    }
                    connection.start(queue: queue)
                    queue.asyncAfter(deadline: .now() + timeout) { end(.failure(Self.explain(why))) }
                }
            }
        } onCancel: { connection.cancel() }
    }

    static let shut = LinkError("It is there, but not open to your devices. On it, turn on Settings › Machines › Open to my devices.")
    static func explain(_ e: NWError?) -> LinkError {
        switch e {
        case .posix(.ECONNREFUSED): shut
        case .dns: .init("No machine has that name. Is Tailscale on, here and there?")
        default: .init("No answer. Is Tailscale on, here and there?")
        }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 17) { [weak self] d, _, done, e in
            guard let self else { return }
            if let d, !d.isEmpty { out.yield(d) }
            if let e { out.finish(throwing: Self.explain(e)) } else if done { out.finish() } else { receive() }
        }
    }

    func send(_ d: Data) { connection.send(content: d, completion: .idempotent) }
    func deliver(_ d: Data) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
            connection.send(content: d, completion: .contentProcessed { e in
                if let e { c.resume(throwing: e) } else { c.resume() }
            })
        }
    }
    func close() { connection.cancel(); out.finish() }
}
