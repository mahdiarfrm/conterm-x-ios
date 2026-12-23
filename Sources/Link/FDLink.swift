import Foundation

/// A pipe of bytes over a socket's descriptor. It reads only when asked for
/// more, so one who can't keep up slows the sender down and not the app.
final class FDLink: ByteLink, @unchecked Sendable {
    private let fd: Int32
    private let queue = DispatchQueue(label: "cx.fd")
    private let readable: any DispatchSourceRead
    private let writable: any DispatchSourceWrite
    // The rest is touched on `queue` only.
    private var reading = false, writing = false
    private var asked: (line: Bool, CheckedContinuation<Data?, any Error>)?
    private var line = Data()
    private var out: [(data: Data, done: (@Sendable (LinkError?) -> Void)?)] = []
    private var closed = false, over = false
    private static let lost = LinkError("The connection was lost.")

    /// Takes the descriptor over.
    init(_ fd: Int32) {
        self.fd = fd
        var on: Int32 = 1, size: Int32 = 1 << 18
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
        setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &size, 4)
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, 4)
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        readable = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        writable = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
        readable.setEventHandler { [weak self] in self?.pull() }
        writable.setEventHandler { [weak self] in self?.push() }
    }
    deinit { if !over { end(closing: true) } }

    var bytes: AsyncThrowingStream<Data, any Error> { AsyncThrowingStream { try await self.read() } }

    func read() async throws -> Data? { try await ask(line: false) }
    /// Up to the end of a line and not a byte further: what follows may be for
    /// someone else.
    func readLine() async throws -> Data? { try await ask(line: true) }

    private func ask(line: Bool) async throws -> Data? {
        try await withCheckedThrowingContinuation { c in
            queue.async { [self] in
                guard asked == nil else { return c.resume(throwing: LinkError("Two readers on one connection.")) }
                asked = (line, c)
                pull()
            }
        }
    }

    private func pull() {
        guard let (wantsLine, c) = asked else { return listen(false) }
        func answer(_ r: Result<Data?, any Error>) { asked = nil; listen(false); c.resume(with: r) }
        guard !closed else { return answer(.success(nil)) }
        while true {
            var got = Data()
            let n = withUnsafeTemporaryAllocation(byteCount: 1 << 17, alignment: 16) { b -> Int in
                guard wantsLine else {
                    let n = recv(fd, b.baseAddress, b.count, 0)
                    if n > 0 { got = Data(b[..<n]) }
                    return n
                }
                var n = recv(fd, b.baseAddress, b.count, MSG_PEEK)
                if n > 0 {
                    if let end = b[..<n].firstIndex(of: 0x0A) { n = end + 1 }
                    n = recv(fd, b.baseAddress, n, 0)
                    if n > 0 { got = Data(b[..<n]) }
                }
                return n
            }
            if n > 0 {
                guard wantsLine else { return answer(.success(got)) }
                line += got
                if line.last == 0x0A { let l = line; line = Data(); return answer(.success(l)) }
                if line.count > 1 << 24 { return answer(.failure(Self.lost)) }
            } else if n == 0 { return answer(.success(nil)) }
            else if errno == EAGAIN { return listen(true) }
            else if errno != EINTR { return answer(.failure(Self.lost)) }
        }
    }
    private func listen(_ on: Bool) {
        guard on != reading, !over else { return }
        reading = on
        if on { readable.resume() } else { readable.suspend() }
    }

    func send(_ d: Data) { queue.async { [self] in put(d, nil) } }
    func deliver(_ d: Data) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
            queue.async { [self] in put(d) { if let e = $0 { c.resume(throwing: e) } else { c.resume() } } }
        }
    }
    private func put(_ d: Data, _ done: (@Sendable (LinkError?) -> Void)?) {
        guard !closed else { done?(Self.lost); return }
        out.append((d, done))
        if !writing { push() }
    }
    private func push() {
        while let first = out.first {
            let n = first.data.isEmpty ? 0 : first.data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if n < 0 {
                if errno == EINTR { continue }
                if errno == EAGAIN { return wait(true) }
                // The reader learns of it by itself.
                let all = out
                out = []
                all.forEach { $0.done?(Self.lost) }
                break
            }
            if n == first.data.count { out.removeFirst(); first.done?(nil) }
            else { out[0].data = Data(first.data.dropFirst(n)) }
        }
        wait(false)
        if closed { end(closing: true) }
    }
    private func wait(_ on: Bool) {
        guard on != writing, !over else { return }
        writing = on
        if on { writable.resume() } else { writable.suspend() }
    }

    /// What was sent before still goes out, if it can within two seconds.
    func close() {
        queue.async { [self] in
            guard !closed else { return }
            closed = true
            pull()
            if out.isEmpty { end(closing: true) }
            else { queue.asyncAfter(deadline: .now() + 2) { [self] in end(closing: true) } }
        }
    }

    /// Gives the descriptor away, to one that reads and writes by itself.
    func detach() async -> Int32? {
        await withCheckedContinuation { c in
            queue.async { [self] in
                guard !closed, out.isEmpty else { return c.resume(returning: nil) }
                closed = true
                pull()
                end(closing: false) { c.resume(returning: $0) }
            }
        }
    }

    private func end(closing: Bool, then: (@Sendable (Int32) -> Void)? = nil) {
        guard !over else { return }
        let left = out
        out = []
        left.forEach { $0.done?(Self.lost) }
        // A suspended source can't be cancelled, and the descriptor must
        // outlive both.
        if !reading { readable.resume() }
        if !writing { writable.resume() }
        over = true
        let fd = fd, both = DispatchGroup()
        both.enter(); both.enter()
        readable.setCancelHandler { both.leave() }
        writable.setCancelHandler { both.leave() }
        readable.cancel(); writable.cancel()
        both.notify(queue: .global()) {
            if closing { Darwin.close(fd) }
            then?(fd)
        }
    }
}
