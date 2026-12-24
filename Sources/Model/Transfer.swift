import Foundation
import Observation
import UIKit

/// A file on its way between a machine and this device, or that was.
@MainActor @Observable
final class Transfer: Identifiable {
    enum Way: String, Codable { case down, up }
    enum State: Codable, Equatable {
        /// By a program there; nothing is fetched until the user says so.
        case offered
        case waiting, running, paused, done, stopped, failed(String)
    }
    /// What is kept of it between launches.
    struct Record: Codable {
        var id = UUID()
        var way: Way
        var machine: UUID
        var machineName: String
        /// Where the file is on the machine; empty until one has arrived there.
        var path: String
        var name: String
        var bytes: Int64?
        /// The file's time of change there, if it was known before.
        var changed: Date?
        /// Which file the copied part is of.
        var stamp: String?
        var state: State
        var date = Date.now
    }

    nonisolated let id: UUID
    fileprivate(set) var record: Record
    fileprivate(set) var moved: Int64 = 0
    /// Bytes in a second, evened out.
    fileprivate(set) var speed: Double?
    @ObservationIgnored fileprivate var work: Task<Void, Never>?
    /// Cancelled, and perhaps not out of the file yet.
    @ObservationIgnored fileprivate var ending: Task<Void, Never>?
    @ObservationIgnored fileprivate var measured: (at: ContinuousClock.Instant, moved: Int64)?
    /// Ended by the connection and not by the user or the machine.
    @ObservationIgnored fileprivate var wasCut = false
    @ObservationIgnored fileprivate let folder: URL

    fileprivate init(_ r: Record, in root: URL) {
        record = r; id = r.id
        folder = root.appendingPathComponent(r.id.uuidString)
    }

    var state: State { record.state }
    var name: String { record.name }
    var isDownload: Bool { record.way == .down }
    var isActive: Bool { state == .running || state == .waiting }
    /// Over and in the history, or still to be dealt with.
    var isOver: Bool { state == .done || state == .stopped }
    var fraction: Double? {
        if state == .done { return 1 }
        guard let b = record.bytes else { return nil }
        return b == 0 ? 0 : min(1, Double(moved) / Double(b))
    }
    var secondsLeft: Double? {
        guard state == .running, let speed, speed > 1, let b = record.bytes, b > moved else { return nil }
        return Double(b - moved) / speed
    }

    /// The downloaded file, or the copy that an upload is read from.
    fileprivate var kept: URL { folder.appendingPathComponent(record.name) }
    fileprivate var part: URL { folder.appendingPathComponent(".part") }
    /// The download, as long as it is on this device. Also while it is fetched
    /// again: the copy that is here goes only when the new one has arrived.
    var file: URL? { isDownload && FileManager.default.fileExists(atPath: kept.path) ? kept : nil }

    fileprivate func measure(_ n: Int64) {
        moved = n
        let now = ContinuousClock.now
        guard let m = measured else { measured = (now, n); return }
        let took = Double(m.at.duration(to: now).components.attoseconds) / 1e18 + Double(m.at.duration(to: now).components.seconds)
        guard took >= 0.5 else { return }
        let new = Double(n - m.moved) / took
        speed = speed.map { $0 * 0.7 + new * 0.3 } ?? new
        measured = (now, n)
    }
}

/// All transfers, the newest first, kept with their files between launches.
@MainActor @Observable
final class Transfers {
    static let shared = Transfers()

    private(set) var all: [Transfer] = []
    /// Those over the screen, the front one last.
    private(set) var shown: [UUID] = []
    /// Whether their own screen is open.
    var isOpen = false
    func open() { isOpen = true }

    @ObservationIgnored private let root: URL
    @ObservationIgnored private let index: URL
    @ObservationIgnored private var batches: [Batch] = []
    @ObservationIgnored private var background = UIBackgroundTaskIdentifier.invalid
    @ObservationIgnored var machine: (UUID) -> Machine? = { Fleet.shared[$0]?.machine }

    init(in root: URL = .applicationSupportDirectory.appendingPathComponent("Transfers")) {
        self.root = root
        index = root.appendingPathComponent("history.json")
        let fm = FileManager.default
        guard let d = try? Data(contentsOf: index), let records = try? JSONDecoder().decode([Transfer.Record].self, from: d) else { return }
        all = records.map { r in
            var r = r
            // The app ended under it.
            if r.state == .running || r.state == .waiting { r.state = .paused }
            let t = Transfer(r, in: root)
            if r.way == .down, r.state != .done { t.moved = (try? fm.attributesOfItem(atPath: t.part.path)[.size] as? Int64) ?? 0 }
            return t
        }
        let known = Set(all.map(\.id.uuidString)).union([index.lastPathComponent])
        for f in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where !known.contains(f) { try? fm.removeItem(at: root.appendingPathComponent(f)) }
    }

    var front: Transfer? { shown.last.flatMap { id in all.first { $0.id == id } } }
    var active: [Transfer] { all.filter(\.isActive) }
    /// How far all that is under way is, together.
    var fraction: Double? { Self.fraction(active) }
    static func fraction(_ some: [Transfer]) -> Double? {
        let total = some.reduce(0) { $0 + ($1.record.bytes ?? 0) }
        return some.isEmpty ? nil : total == 0 ? 0 : min(1, Double(some.reduce(0) { $0 + $1.moved }) / Double(total))
    }

    // MARK: New ones

    func offer(_ path: String, bytes: Int64?, on m: Machine) {
        guard let name = Offer.fileName(path) else { return }
        // Asked again, it may have changed since; a copy that is there already
        // is the user's and stays.
        all.filter { $0.state == .offered && $0.record.machine == m.id && $0.record.path == path }.forEach(remove)
        if let t = unfinished(path, on: m) { return show(t) }
        let t = add(.init(way: .down, machine: m.id, machineName: m.name, path: path, name: name, bytes: bytes, state: .offered))
        show(t)
        // A program that keeps asking fills neither the screen nor the list.
        while shown.count > 3 { shown.removeFirst() }
        all.filter { $0.state == .offered }.dropFirst(20).forEach(remove)
    }

    /// One that the user asked for: fetched at once, unless it is here.
    func fetch(_ path: String, bytes: Int64, changed: Date, on m: Machine) -> Transfer {
        if let t = all.first(where: { $0.record.machine == m.id && $0.record.path == path && $0.record.changed == changed && $0.record.bytes == bytes && $0.file != nil }) { return t }
        if let t = unfinished(path, on: m) { start(t); return t }
        let t = add(.init(way: .down, machine: m.id, machineName: m.name, path: path, name: Offer.fileName(path) ?? "file", bytes: bytes, changed: changed, state: .waiting))
        pump()
        return t
    }

    private func unfinished(_ path: String, on m: Machine) -> Transfer? {
        all.first { $0.isDownload && $0.record.machine == m.id && $0.record.path == path && ![.done, .offered, .stopped].contains($0.state) }
    }

    /// Files that go to a machine together. `arrived` gets their paths there
    /// once none of them is on its way; one that goes on later comes by itself.
    @MainActor final class Batch {
        fileprivate(set) var members: [Transfer] = []
        fileprivate var told: Set<UUID> = []
        fileprivate let arrived: ([String]) -> Void
        fileprivate init(_ f: @escaping ([String]) -> Void) { arrived = f }
        /// Nil when nothing of it is on its way.
        var fraction: Double? { members.contains(where: \.isActive) ? Transfers.fraction(members.filter { $0.isActive || $0.state == .done }) : nil }
    }

    /// The files are copied first: what was picked may be gone by the time a
    /// transfer goes on.
    func send(_ files: [(name: String, url: URL)], to m: Machine, arrived: @escaping ([String]) -> Void) async throws -> Batch {
        let b = Batch(arrived)
        for f in files {
            let r = Transfer.Record(way: .up, machine: m.id, machineName: m.name, path: "", name: Offer.fileName(f.name) ?? "file", state: .waiting)
            let t = Transfer(r, in: root), from = f.url, to = t.kept, dir = t.folder
            do {
                t.record.bytes = try await Task.detached {
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: from, to: to)
                    return try FileManager.default.attributesOfItem(atPath: to.path)[.size] as? Int64
                }.value
            } catch {
                try? FileManager.default.removeItem(at: dir)
                b.members.forEach(remove)
                throw error
            }
            b.members.append(t)
        }
        batches.append(b)
        for t in b.members { all.insert(t, at: 0) }
        if let last = b.members.last { show(last) }
        write(); pump()
        return b
    }

    private func add(_ r: Transfer.Record) -> Transfer {
        let t = Transfer(r, in: root)
        all.insert(t, at: 0)
        write()
        return t
    }

    // MARK: What the user does with them

    /// Fetches one that was offered, and goes on with one that was paused,
    /// stopped or failed.
    func start(_ t: Transfer) {
        guard !t.isActive, t.state != .done else { return }
        set(t, .waiting)
        pump()
    }
    func pause(_ t: Transfer) { if t.isActive { halt(t); set(t, .paused) } }
    /// What has come of a download goes; an upload can still be sent again.
    func stop(_ t: Transfer) {
        guard t.isActive || t.state == .paused else { return }
        halt(t)
        if t.isDownload { discard(t) }
        set(t, .stopped)
    }
    /// From the start, whatever is here of it. A finished copy stays until then.
    func again(_ t: Transfer) {
        guard t.isDownload else { return start(t) }
        halt(t); discard(t)
        t.record.date = .now
        set(t, .waiting)
        pump()
    }
    func remove(_ t: Transfer) {
        halt(t)
        try? FileManager.default.removeItem(at: t.folder)
        all.removeAll { $0 === t }; dismiss(t)
        batches.forEach { b in b.members.removeAll { $0 === t } }
        write(); settle(); pump()
    }
    /// The history and its files; what isn't over stays.
    func clear() { all.filter(\.isOver).forEach(remove) }

    func show(_ t: Transfer) { shown.removeAll { $0 == t.id }; shown.append(t.id) }
    /// Off the screen; it goes on, and stays in the list.
    func dismiss(_ t: Transfer) { shown.removeAll { $0 == t.id } }

    // MARK: Coming and going of the app

    /// iOS lets an app finish for some seconds; what isn't through by then is
    /// cut cleanly rather than by a dead socket.
    func left() {
        guard !active.isEmpty, background == .invalid else { return }
        background = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                for t in self.active { self.halt(t); t.wasCut = true; self.set(t, .paused) }
                self.rest()
            }
        }
    }
    /// The app is back, or there is another network.
    func cameBack() {
        rest()
        all.filter(\.wasCut).forEach(start)
    }
    private func rest() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    // MARK: The work

    /// As many at once as a phone's connection has use for.
    private func pump() {
        // The oldest first, so files that were sent together arrive in order.
        for t in all.reversed() where t.state == .waiting {
            guard all.count(where: { $0.state == .running }) < 3 else { break }
            run(t)
        }
        if active.isEmpty { rest() }
    }

    private func run(_ t: Transfer) {
        guard let m = machine(t.record.machine) else { return set(t, .failed("That machine isn’t in the list any more.")) }
        t.measured = nil; t.speed = nil
        set(t, .running)
        let before = t.ending
        t.ending = nil
        t.work = Task { [weak self] in
            // Two at once would write over each other in the same part.
            await before?.value
            do {
                try Task.checkCancellation()
                let path = t.isDownload ? try await self?.fetch(t, from: m) : try await self?.deliver(t, to: m)
                guard let self, let path, !Task.isCancelled else { return }
                t.work = nil; t.record.path = path; t.record.date = .now
                t.moved = t.record.bytes ?? t.moved
                set(t, .done)
            } catch {
                // Whoever cancelled it has said what it is now.
                guard let self, !Task.isCancelled else { return }
                t.work = nil; t.wasCut = !(error is CopyError)
                set(t, .failed(error.localizedDescription), cut: t.wasCut)
            }
            self?.pump()
        }
    }

    private func fetch(_ t: Transfer, from m: Machine) async throws -> String {
        func go() async throws {
            try await m.fetch(t.record.path, into: t.part, stamp: t.record.stamp) { [weak self] stamp, size, from in
                guard !Task.isCancelled else { return }
                t.record.stamp = stamp; t.record.bytes = size; t.moved = from; t.measured = nil
                self?.write()
            } progress: { if t.state == .running { t.measure($0) } }
        }
        do { try await go() } catch CopyError.changed {
            // Two halves of different files; once more, from the start.
            discard(t)
            try await go()
        }
        try Task.checkCancellation()
        var dir = root
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? dir.setResourceValues(v)
        try? FileManager.default.removeItem(at: t.kept)
        do { try FileManager.default.moveItem(at: t.part, to: t.kept) } catch { throw CopyError.there("The file can't be saved here.") }
        return t.record.path
    }

    private func deliver(_ t: Transfer, to m: Machine) async throws -> String {
        guard FileManager.default.fileExists(atPath: t.kept.path) else { throw CopyError.there("The file isn’t on this device any more.") }
        // A folder for each: two photos of one name both stay.
        let path = try await m.deliver(t.kept, as: t.name, to: ".cache/conterm-x/uploads/" + t.id.uuidString.prefix(8).lowercased()) { if t.state == .running { t.measure($0) } }
        try Task.checkCancellation()
        try? FileManager.default.removeItem(at: t.folder)
        return path
    }

    private func halt(_ t: Transfer) {
        if let w = t.work { w.cancel(); t.ending = w; t.work = nil }
        t.wasCut = false; t.speed = nil
    }
    private func discard(_ t: Transfer) {
        try? FileManager.default.removeItem(at: t.part)
        t.record.stamp = nil; t.moved = 0; t.measured = nil
    }

    private func set(_ t: Transfer, _ s: Transfer.State, cut: Bool = false) {
        if s == .waiting || s == .running { t.wasCut = false } else { t.wasCut = t.wasCut || cut }
        t.record.state = s
        if s != .running { t.speed = nil }
        write(); settle()
        if !t.isActive, s != .done, active.count < 3 { Task { self.pump() } }
    }

    private func settle() {
        for b in batches where !b.members.contains(where: \.isActive) {
            let new = b.members.filter { $0.state == .done && !b.told.contains($0.id) }
            b.told.formUnion(new.map(\.id))
            if !new.isEmpty { b.arrived(new.map(\.record.path)) }
        }
        batches.removeAll { b in b.members.allSatisfy { b.told.contains($0.id) } }
    }

    private func write() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? JSONEncoder().encode(all.map(\.record)).write(to: index, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
