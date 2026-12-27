import Foundation
import Network

/// A port of a machine, made available on this device to a page that is shown
/// here. It is there only as long as this is kept, since any app could use it.
final class NearPort: Sendable {
    let port: UInt16
    private let listener: NWListener

    init(_ there: Int, on machine: Machine) async throws {
        guard let far = UInt16(exactly: there), far > 0 else { throw LinkError(String(localized: "That is no port.")) }
        let how = NWParameters.tcp
        how.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let l = try NWListener(using: how)
        l.newConnectionHandler = { c in Task { await Self.carry(c, far, machine) } }
        let states = AsyncStream<NWListener.State> { s in
            l.stateUpdateHandler = { s.yield($0) }
            s.onTermination = { _ in l.stateUpdateHandler = nil }
        }
        l.start(queue: .global(qos: .userInitiated))
        for await s in states {
            switch s {
            case .ready:
                guard let p = l.port?.rawValue else { continue }
                listener = l; port = p
                return
            case .failed(let e): throw e
            case .cancelled: throw CancellationError()
            default: continue
            }
        }
        l.cancel()
        throw CancellationError()
    }
    deinit { listener.cancel() }

    /// One connection, each way until its end.
    private static func carry(_ near: NWConnection, _ port: UInt16, _ machine: Machine) async {
        near.start(queue: .global(qos: .userInitiated))
        defer { near.cancel() }
        guard let far = try? await machine.open() else { return }
        defer { far.close() }
        var r = Cx.Request(op: .dial)
        r.text = "localhost"; r.port = port
        guard (try? await far.ask(r)) != nil else { return }
        let up = Task {
            while !Task.isCancelled, let d = await read(near) { far.send(.input, d) }
            // An empty frame is the end of this way.
            far.send(.input, Data())
        }
        defer { up.cancel() }
        while let (kind, d) = try? await far.next() {
            guard kind == .output else { continue }
            if d.isEmpty { break }
            guard await write(near, d) else { return }
        }
        _ = await write(near, nil)
    }
    private static func read(_ c: NWConnection) async -> Data? {
        await withCheckedContinuation { done in
            c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { d, _, _, _ in done.resume(returning: d?.isEmpty == false ? d : nil) }
        }
    }
    /// Nil says that there is no more.
    private static func write(_ c: NWConnection, _ d: Data?) async -> Bool {
        await withCheckedContinuation { done in
            c.send(content: d, contentContext: d == nil ? .finalMessage : .defaultMessage, isComplete: d == nil,
                   completion: .contentProcessed { done.resume(returning: $0 == nil) })
        }
    }
}
