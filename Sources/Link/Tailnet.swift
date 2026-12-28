import Foundation
import Observation
import UIKit

/// The three functions of the node. Tests put their own in their place.
struct TailnetCore: Sendable {
    var start: @Sendable (_ dir: String, _ hostname: String, _ control: String?) -> Int32
    var connect: @Sendable () -> Int32
    var stop: @Sendable () -> Void
    static let builtIn = TailnetCore(start: { cxnet_start($0, $1, $2) }, connect: { cxnet_connect() }, stop: { cxnet_stop() })
}

/// This app's own machine on the user's tailnet. It needs neither the
/// Tailscale app nor the VPN. It starts when the user signs in, and with the
/// app from then on.
@MainActor @Observable
final class Tailnet {
    static var shared = Tailnet(vault: .keychain)

    struct Machine: Decodable, Equatable, Sendable {
        var name = "", dnsName = "", addresses: [String] = [], os = "", online = false, user = 0, login = "", tags: [String] = []
        /// As the user knows it: the part that says it is Conterm X's own is
        /// left out.
        var shown: String { Tailnet.plain(name) }
        var canServe: Bool { ["macos", "linux"].contains(os.lowercased()) }
    }
    struct Status: Decodable, Equatable, Sendable {
        enum State: String, Decodable, Sendable { case off, starting, needsLogin, needsApproval, running }
        var state = State.off, loginURL = "", error = "", me: Machine?, peers: [Machine] = []
    }
    enum Phase: Equatable { case off, starting, waiting, approval, expired, running }

    private(set) var status = Status()
    private(set) var signingIn = false
    /// The login page was closed and nobody is signed in.
    private(set) var pageClosed = false
    private(set) var problem: String?
    var offline = false
    /// Machines may be reachable now, or no longer.
    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored var showPage: (URL, _ closed: @escaping @MainActor () -> Void) -> Void = { LoginPage.shared.open($0, closed: $1) }
    @ObservationIgnored var hidePage: () -> Void = { LoginPage.shared.close() }

    @ObservationIgnored private let core: TailnetCore
    @ObservationIgnored private let dir: URL
    @ObservationIgnored private let control: String?
    @ObservationIgnored private let vault: NodeVault
    @ObservationIgnored private let life = DispatchQueue(label: "cx.tailnet")
    private var started = false
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var waking: Task<Void, Never>?
    @ObservationIgnored private var shownURL = ""
    /// One that was cancelled must not end the next.
    @ObservationIgnored private var attempt = 0

    init(core: TailnetCore = .builtIn, dir: URL = .applicationSupportDirectory.appendingPathComponent("tailnet"),
         control: String? = ProcessInfo.processInfo.environment["CX_TAILNET_CONTROL"], vault: NodeVault = .none) {
        self.core = core; self.dir = dir; self.control = control
        // The identity is for the network that gave it.
        self.vault = control == nil ? vault : .none
    }

    var phase: Phase {
        guard started else { return .off }
        return switch status.state {
        case .running: .running
        case .needsApproval: .approval
        case .needsLogin where signingIn: status.loginURL.isEmpty ? .starting : .waiting
        case .needsLogin: isSignedIn ? .expired : .off
        case .starting: .starting
        case .off: signingIn ? .starting : .off
        }
    }
    /// The core leaves this file once a login has finished.
    private var isSignedIn: Bool { FileManager.default.fileExists(atPath: dir.appendingPathComponent("signed-in").path) }

    /// A phone gives only "iPhone" as its name.
    static var hostname: String {
        let given = ProcessInfo.processInfo.environment["CX_TAILNET_HOSTNAME"] ?? UIDevice.current.name
        let plain = given.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }
        let words = String(plain).split(separator: "-").joined(separator: "-")
        return (words.isEmpty ? "phone" : String(words.prefix(50))) + "-cx"
    }

    nonisolated static func plain(_ name: String) -> String { Tailscale.plain(name) }

    // MARK: Life

    /// The app is in front. Without a sign-in this does nothing.
    func resume() {
        if started { wake() } else if isSignedIn { start() }
    }

    /// What was open is on a network that may be gone.
    func wake() {
        guard started else { return }
        let before = waking
        waking = Task { await before?.value; _ = try? await ask(.init(op: "wake")) }
        watch()
    }

    private var identity: URL { dir.appendingPathComponent("tailscaled.state") }

    /// Whether it begins with the identity of before the app was deleted.
    @discardableResult private func start() -> Bool {
        guard !started else { return false }
        started = true
        status = .init(state: .starting)
        var url = dir
        let safe: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication, .posixPermissions: 0o700]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: safe)
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? url.setResourceValues(v)
        var isBack = false
        if !isSignedIn, let kept = vault.load() {
            isBack = (try? kept.write(to: identity, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil
        }
        let core = core, path = dir.path, name = Self.hostname, control = control
        life.async { _ = core.start(path, name, control) }
        watch()
        return isBack
    }
    private func stop() async {
        started = false
        watching?.cancel(); watching = nil
        waking = nil
        status = .init(); shownURL = ""
        let core = core
        await withCheckedContinuation { c in life.async { core.stop(); c.resume() } }
    }

    private func watch() {
        guard watching == nil else { return }
        watching = Task { [weak self] in
            while !Task.isCancelled {
                if let link = try? await self?.connection() {
                    await withTaskCancellationHandler {
                        link.send(Self.line(.init(op: "watch")))
                        while let d = try? await link.readLine(), !Task.isCancelled {
                            if let s = try? JSONDecoder().decode(Status.self, from: d) { self?.take(s) }
                        }
                    } onCancel: { link.close() }
                    link.close()
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func take(_ s: Status) {
        guard s != status else { return }
        let was = phase
        status = s
        if signingIn { follow() }
        if s.state == .running, was != .running, let d = try? Data(contentsOf: identity) { vault.save(d) }
        // On a bad network it may go back to starting; that changes nothing.
        if phase != was, phase == .running || isLost { changed() }
    }

    var isLost: Bool { phase == .off || phase == .expired }

    // MARK: Signing in

    func signIn() {
        guard !signingIn else { return showAgain() }
        signingIn = true; pageClosed = false; problem = nil; shownURL = ""
        let isBack = start()
        attempt += 1
        let mine = attempt
        Task {
            do {
                // One that is still good needs no page. Asked for a login, the
                // node would open one all the same.
                for _ in 0..<80 where isBack && [.off, .starting].contains(status.state) && signingIn && attempt == mine { try? await Task.sleep(for: .milliseconds(100)) }
                guard signingIn, attempt == mine else { return }
                try await ask(.init(op: "login"))
                if signingIn, attempt == mine { follow() }
            } catch { if signingIn, attempt == mine { signingIn = false; problem = error.localizedDescription } }
        }
    }

    private func follow() {
        switch status.state {
        case .running, .needsApproval:
            signingIn = false; pageClosed = false
            hidePage()
        case .needsLogin where !status.loginURL.isEmpty && status.loginURL != shownURL:
            shownURL = status.loginURL
            showAgain()
        default: break
        }
    }

    func showAgain() {
        guard let url = Self.page(shownURL, control: control) else {
            if !shownURL.isEmpty { problem = "Tailscale gave a sign-in page that isn't safe to open." }
            return
        }
        pageClosed = false
        showPage(url) { [weak self] in if self?.signingIn == true { self?.pageClosed = true } }
    }

    /// Only https; plain http is for the test server.
    nonisolated static func page(_ s: String, control: String?) -> URL? {
        guard let u = URL(string: s), let host = u.host(), !host.isEmpty else { return nil }
        if u.scheme == "https" { return u }
        guard u.scheme == "http", let c = control.flatMap(URL.init(string:)), c.scheme == "http" else { return nil }
        return u
    }

    func cancel() async {
        signingIn = false; pageClosed = false; problem = nil
        hidePage()
        if !isSignedIn { await stop() }
    }

    func signOut() async {
        signingIn = false; problem = nil
        do { _ = try await ask(.init(op: "logout")) } catch { problem = error.localizedDescription }
        // Whatever it said, it isn't signed in unless the key is still there.
        if !isSignedIn { vault.save(nil); await stop() }
        changed()
    }

    // MARK: Reaching machines

    private struct Request: Encodable { var op: String; var host: String?; var port: Int? }
    private struct Answer: Decodable { var ok: Bool; var error: String? }
    private nonisolated static func line(_ r: Request) -> Data { ((try? JSONEncoder().encode(r)) ?? Data()) + [0x0A] }

    private func connection() async throws -> FDLink {
        let core = core
        let fd = await withCheckedContinuation { c in life.async { c.resume(returning: core.connect()) } }
        guard fd >= 0 else { throw LinkError("Tailscale can't start on this device.") }
        return FDLink(fd)
    }

    /// The connection of an answer that was yes.
    @discardableResult private func ask(_ r: Request, timeout: Double = 20) async throws -> FDLink {
        let link = try await connection()
        let limit = Task { try await Task.sleep(for: .seconds(timeout)); link.close() }
        defer { limit.cancel() }
        return try await withTaskCancellationHandler {
            link.send(Self.line(r))
            guard let d = try await link.readLine() else { try Task.checkCancellation(); throw LinkError("Tailscale doesn't answer.") }
            let a = try JSONDecoder().decode(Answer.self, from: d)
            guard a.ok else { link.close(); throw LinkError(a.error ?? "Tailscale refused.") }
            return link
        } onCancel: { link.close() }
    }

    /// A connection through the built-in Tailscale, or nil when nobody is
    /// signed in to it: then the Tailscale app, if there is one, carries it.
    func dial(_ name: String, _ port: UInt16) async throws -> FDLink? {
        guard started, phase != .off, !signingIn else { return nil }
        await waking?.value
        for _ in 0..<300 where phase == .starting { try await Task.sleep(for: .milliseconds(50)) }
        switch phase {
        case .running: break
        case .starting: throw LinkError(offline ? "This device is offline." : "Still connecting to Tailscale.")
        default: return nil
        }
        let to = Self.candidates(name, in: status)
        guard !to.isEmpty else { throw LinkError("No machine named \(name) is on your tailnet.") }
        guard to.contains(where: \.online) else { throw LinkError("\(to[0].shown) is offline.") }
        return try await first(of: to.filter(\.online), port)
    }

    /// For ssh, which may go to any host: nil when it isn't a machine of the
    /// tailnet.
    func dialSSH(_ host: String, _ port: Int) async throws -> Int32? {
        guard let p = UInt16(exactly: port) else { return nil }
        for _ in 0..<300 where started && !signingIn && phase == .starting { try await Task.sleep(for: .milliseconds(50)) }
        guard phase == .running, !Self.candidates(host, in: status).isEmpty else { return nil }
        guard let link = try await dial(host, p) else { return nil }
        guard let fd = await link.detach() else { throw LinkError("The connection was lost.") }
        return fd
    }

    /// The same machine can be on the tailnet twice, by its own Tailscale and
    /// by Conterm X's. The first that takes the connection is used; the next
    /// has a turn when one fails or is slow.
    private func first(of machines: [Machine], _ port: UInt16) async throws -> FDLink {
        try await withThrowingTaskGroup(of: Result<FDLink, any Error>.self) { group in
            var rest = machines[...], running = 0
            var why: (any Error)?
            func next() {
                guard let m = rest.popFirst() else { return }
                running += 1
                group.addTask { do { return .success(try await self.open(m, port)) } catch { return .failure(error) } }
                if !rest.isEmpty { group.addTask { try await Task.sleep(for: .milliseconds(1500)); return .failure(Slow()) } }
            }
            next()
            while running > 0, let r = try await group.next() {
                switch r {
                case .success(let link):
                    group.cancelAll()
                    // One that connected as well isn't needed.
                    while let r = try? await group.next() { if case .success(let l) = r { l.close() } }
                    return link
                case .failure(is Slow): next()
                case .failure(let e):
                    // Being shut says more than being silent.
                    if why == nil || Self.isShut(e) { why = e }
                    running -= 1
                    next()
                }
            }
            group.cancelAll()
            try Task.checkCancellation()
            throw why ?? LinkError("No answer.")
        }
    }
    private struct Slow: Error {}

    private func open(_ m: Machine, _ port: UInt16) async throws -> FDLink {
        do { return try await ask(.init(op: "dial", host: m.addresses.first ?? m.name, port: Int(port)), timeout: 12) }
        catch let e as LinkError {
            if Self.isShut(e) { throw port == TCPLink.port ? TCPLink.shut : LinkError("\(m.shown) takes no connections on port \(port).") }
            throw LinkError("\(m.shown) doesn't answer.")
        }
    }
    private nonisolated static func isShut(_ e: any Error) -> Bool { e as? LinkError == TCPLink.shut || e.localizedDescription.contains("refused") }

    /// Who `name` may be: exactly that machine by its full name or address;
    /// by its short name, with or without -cx, the user's own before others.
    nonisolated static func candidates(_ name: String, in s: Status) -> [Machine] {
        let n = name.lowercased(), full = n.hasSuffix(".") ? String(n.dropLast()) : n
        let exact = s.peers.filter { $0.dnsName.lowercased() == full || $0.addresses.contains(n) }
        let same: [Machine]
        if let e = exact.first { same = s.peers.filter { $0 == e || $0.user == e.user && $0.tags == e.tags && plain($0.name).lowercased() == plain(e.name).lowercased() } }
        else {
            let named = s.peers.filter { plain($0.name).lowercased() == plain(n) }
            // Two people may each have a "mini"; that is not one machine.
            let mine = named.filter { $0.user == s.me?.user && $0.tags.isEmpty }
            let owner = named.first.map { o in named.filter { $0.user == o.user && $0.tags == o.tags } } ?? []
            same = mine.isEmpty ? owner : mine
        }
        func rank(_ m: Machine) -> Int { (m.online ? 0 : 4) + (exact.contains(m) ? 0 : 2) + (m.name == m.shown ? 1 : 0) }
        return same.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// The user's machines that Conterm X could be on, each once.
    nonisolated static func own(_ s: Status) -> [Machine] {
        var seen = Set<String>()
        return s.peers.filter { $0.online && $0.canServe && $0.user == s.me?.user && $0.tags == s.me?.tags && seen.insert($0.shown.lowercased()).inserted }
    }
    /// Changes when there is someone new to ask.
    var asked: [String] { phase == .running ? Self.own(status).map(\.shown) : [] }

    /// Which of them let this device in.
    func open() async -> [Cx.MachineInfo] {
        let all = Self.own(status)
        guard phase == .running else { return [] }
        return await withTaskGroup(of: Cx.MachineInfo.self) { group in
            var rest = all[...], found: [Cx.MachineInfo] = []
            func next() {
                guard let m = rest.popFirst() else { return }
                group.addTask { .init(name: m.shown, os: m.os, online: true, open: await self.answers(m.shown)) }
            }
            for _ in 0..<6 { next() }
            for await m in group { found.append(m); next() }
            return found
        }
    }
    private func answers(_ name: String) async -> Bool {
        guard let link = try? await dial(name, TCPLink.port), let c = try? await CxChannel.open(link, timeout: 8) else { return false }
        c.close()
        return true
    }
}
