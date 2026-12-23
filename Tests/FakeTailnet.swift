import Foundation

/// A node that joins nothing and speaks the protocol of conterm-x/Tailnet, for
/// tests and pictures. Its machines are ports of this computer.
final class FakeTailnet: @unchecked Sendable {
    typealias Object = [String: Any]
    private let lock = NSRecursiveLock()
    private var dir = "", running = false
    private var watchers: [Int32] = []
    private var open: [Int32] = []
    private var state = "off", url = ""
    /// Every op it was asked, and each name that was dialled.
    private(set) var ops: [String] = [], dialled: [String] = []
    var peers: [Object] = [] { didSet { tell() } }
    /// By address: where a dial goes. None there: refused. 0: silence.
    var ports: [String: UInt16] = [:]
    var loginPage = "https://login.test/a/1"
    var hostname = ""

    static func peer(_ name: String, _ address: String, user: Int = 7, os: String = "linux", online: Bool = true, tags: [String] = []) -> Object {
        ["name": name, "dnsName": "\(name).test.lan", "addresses": [address], "os": os, "online": online, "user": user, "login": "you@example.com", "tags": tags]
    }
    var core: TailnetCore { .init(start: { self.start($0, $1, $2) }, connect: { self.connect() }, stop: { self.stop() }) }
    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
    private var marker: String { dir + "/signed-in" }

    func start(_ dir: String, _ name: String, _ control: String? = nil) -> Int32 {
        locked {
            if running { return 0 }
            self.dir = dir; hostname = name; running = true
            if FileManager.default.fileExists(atPath: marker) { state = "starting"; soon { self.set("running") } }
            return 0
        }
    }
    func stop() { locked { running = false; state = "off"; url = ""; drop(); watchers.forEach { shutdown($0, SHUT_RDWR) } } }
    /// What the network does: the login finishes, a key expires, and so on.
    func set(_ s: String) {
        locked {
            state = s
            url = s == "needsLogin" ? loginPage : ""
            if s == "running" { FileManager.default.createFile(atPath: marker, contents: nil) }
            tell()
        }
    }
    /// All that goes through it breaks.
    func drop() { locked { open.forEach { shutdown($0, SHUT_RDWR) } } }
    var asked: [String] { locked { ops } }
    var opened: Int { locked { open.count } }

    private func soon(_ f: @escaping @Sendable () -> Void) { DispatchQueue.global().asyncAfter(deadline: .now() + 0.1, execute: f) }
    private var status: Object {
        var s: Object = ["ok": true, "state": state, "loginURL": url, "error": "", "peers": [Object]()]
        if state == "running" || state == "needsApproval" { s["me"] = Self.peer(hostname, "100.64.0.1", os: "iOS"); s["peers"] = peers }
        return s
    }
    private func tell() { locked { for w in watchers { say(w, status) } } }
    private func say(_ fd: Int32, _ o: Object) {
        let d = try! JSONSerialization.data(withJSONObject: o) + [0x0A]
        _ = d.withUnsafeBytes { write(fd, $0.baseAddress, d.count) }
    }

    func connect() -> Int32 {
        guard locked({ running }) else { return -1 }
        var p: [Int32] = [0, 0], on: Int32 = 1
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &p) == 0 else { return -1 }
        for f in p { setsockopt(f, SOL_SOCKET, SO_NOSIGPIPE, &on, 4) }
        let mine = p[0]
        Thread.detachNewThread { self.serve(mine) }
        return p[1]
    }
    private func serve(_ fd: Int32) {
        defer { close(fd) }
        var q = Data(), b: UInt8 = 0
        while read(fd, &b, 1) == 1, b != 0x0A { q.append(b) }
        guard let o = try? JSONSerialization.jsonObject(with: q) as? Object, let op = o["op"] as? String else { return }
        locked { ops.append(op) }
        switch op {
        case "watch":
            locked { watchers.append(fd); say(fd, status) }
            while read(fd, &b, 1) > 0 {}
            locked { watchers.removeAll { $0 == fd } }
        case "login":
            say(fd, ["ok": true])
            soon { if self.locked({ self.state != "running" }) { self.set("needsLogin") } }
        case "logout":
            try? FileManager.default.removeItem(atPath: locked { marker })
            say(fd, ["ok": true])
            locked { state = "off"; drop(); tell() }
        case "dial":
            let host = o["host"] as? String ?? "", port = o["port"] as? Int ?? 0
            let to = locked { dialled.append(host); return ports["\(host):\(port)"] ?? ports[host] }
            guard let to else { return say(fd, ["ok": false, "error": "does not answer: connect: connection was refused"]) }
            if to == 0 { while read(fd, &b, 1) > 0 {}; return }
            let far = socket(AF_INET, SOCK_STREAM, 0)
            defer { close(far) }
            var on: Int32 = 1
            setsockopt(far, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
            var a = sockaddr_in()
            a.sin_family = sa_family_t(AF_INET); a.sin_port = to.bigEndian; a.sin_addr.s_addr = inet_addr("127.0.0.1")
            let r = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(far, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            guard r == 0 else { return say(fd, ["ok": false, "error": "does not answer: connect: connection was refused"]) }
            // In one write with the first bytes, as a fast network would.
            say(fd, ["ok": true])
            locked { open.append(fd) }
            let back = DispatchSemaphore(value: 0)
            Thread.detachNewThread { Self.copy(far, fd); shutdown(fd, SHUT_WR); back.signal() }
            Self.copy(fd, far); shutdown(far, SHUT_WR)
            back.wait()
            locked { open.removeAll { $0 == fd } }
        default: say(fd, ["ok": true])
        }
    }
    private static func copy(_ from: Int32, _ to: Int32) {
        var b = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let n = read(from, &b, b.count)
            guard n > 0 else { return }
            var at = 0
            while at < n {
                let w = b.withUnsafeBytes { write(to, $0.baseAddress! + at, n - at) }
                guard w > 0 else { shutdown(from, SHUT_RDWR); return }
                at += w
            }
        }
    }
}

#if FAKE_TAILNET
/// The three functions themselves, for a build without the library:
/// CX_FAKE_TAILNET is the state it goes to when asked to sign in, and its
/// machines are "name=port,…".
let fake: FakeTailnet = {
    let f = FakeTailnet(), env = ProcessInfo.processInfo.environment
    for (i, p) in (env["CX_FAKE_MACHINES"] ?? "").split(separator: ",").enumerated() {
        let at = "100.64.0.\(i + 10)", s = p.split(separator: "=")
        f.peers.append(FakeTailnet.peer(String(s[0]), at, os: i == 0 ? "macOS" : "linux"))
        if s.count > 1 { f.ports[at] = UInt16(s[1]) }
    }
    return f
}()
@_cdecl("cxnet_start") func fakeStart(_ dir: UnsafePointer<CChar>, _ name: UnsafePointer<CChar>, _ control: UnsafePointer<CChar>?) -> Int32 {
    let r = fake.start(String(cString: dir), String(cString: name))
    if let s = ProcessInfo.processInfo.environment["CX_FAKE_TAILNET"] { DispatchQueue.global().asyncAfter(deadline: .now() + 0.8) { fake.set(s) } }
    return r
}
@_cdecl("cxnet_connect") func fakeConnect() -> Int32 { fake.connect() }
@_cdecl("cxnet_stop") func fakeStop() { fake.stop() }
@_cdecl("cxpair_open") func fakePair(_ request: UnsafePointer<CChar>) -> Int32 { -1 }
#endif
