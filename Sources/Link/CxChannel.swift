import Foundation

/// A connection to a server that speaks the protocol of conterm-x.
/// One reader at a time.
final class CxChannel: @unchecked Sendable {
    static let greeting = Data("cx-proxy 1\n".utf8)
    static let refusal = Data("cx-refused ".utf8)

    private let link: any ByteLink
    private var bytes: AsyncThrowingStream<Data, any Error>.Iterator
    private var parser = Cx.Parser()

    private init(_ link: any ByteLink) { self.link = link; bytes = link.bytes.makeAsyncIterator() }

    static func open(_ link: any ByteLink, timeout: Double = 15) async throws -> CxChannel {
        let c = CxChannel(link)
        let limit = Task { try await Task.sleep(for: .seconds(timeout)); link.close() }
        defer { limit.cancel() }
        do { try await c.greet() } catch { link.close(); throw error }
        return c
    }

    /// What a login script prints comes first, and is skipped.
    private func greet() async throws {
        var seen = Data()
        while let d = try await next(raw: ()) {
            seen.append(d)
            if let r = seen.range(of: Self.greeting) {
                parser.push(Data(seen[r.upperBound...]))
                return
            }
            if let r = seen.range(of: Self.refusal), let end = seen[r.upperBound...].firstIndex(of: 0x0A) {
                throw LinkError(String(decoding: seen[r.upperBound..<end], as: UTF8.self))
            }
            guard seen.count < 1 << 16 else { break }
        }
        throw LinkError("Conterm X isn't on that machine, or its server doesn't answer.")
    }

    private func next(raw: Void) async throws -> Data? {
        var i = bytes
        defer { bytes = i }
        return try await i.next()
    }

    /// The next frame, or nil when the server has closed.
    func next() async throws -> (Cx.Kind, Data)? {
        while true {
            if let f = try parser.next() { return f }
            guard let d = try await next(raw: ()) else { return nil }
            parser.push(d)
        }
    }

    func send(_ kind: Cx.Kind, _ d: Data) { link.send(Cx.frame(kind, d)) }
    func deliver(_ kind: Cx.Kind, _ d: Data) async throws { try await link.deliver(Cx.frame(kind, d)) }

    /// Sends a request and gives its answer; a refusal is thrown.
    func ask(_ r: Cx.Request) async throws -> Cx.Reply {
        link.send(Cx.frame(.json, try JSONEncoder().encode(r)))
        return try await reply()
    }
    func reply() async throws -> Cx.Reply {
        while let (kind, d) = try await next() {
            guard kind == .json else { continue }
            let r = try JSONDecoder().decode(Cx.Reply.self, from: d)
            guard r.ok else {
                throw LinkError(r.error == "unreadable request" ? "Conterm X on that machine is older than this app. Update it there." : r.error ?? "The server refused.")
            }
            return r
        }
        throw LinkError("The connection was lost.")
    }

    func close() { link.close() }
}
