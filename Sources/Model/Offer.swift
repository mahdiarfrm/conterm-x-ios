import Foundation
import Observation

/// A page or a file that a program on a machine wants the user to see, by
/// `cx open`. Any program can, so nothing is fetched until the user says so.
@MainActor @Observable
final class Offer: Identifiable {
    enum What: Equatable {
        case file(String), page(URL)
        /// A page that only the machine itself can open.
        case local(URL)
    }
    enum State: Equatable { case offered, loading(Double), here(URL), failed(String) }

    nonisolated let id = UUID()
    let what: What
    let bytes: Int64?
    private(set) var state = State.offered
    unowned let machine: MachineModel
    @ObservationIgnored private var work: Task<Void, Never>?

    init(_ what: What, bytes: Int64?, on machine: MachineModel) { self.what = what; self.bytes = bytes; self.machine = machine }

    nonisolated static func read(_ s: String?) -> What? {
        guard let s else { return nil }
        if s.hasPrefix("/") { return fileName(s) == nil ? nil : .file(s) }
        guard let u = URL(string: s), ["http", "https"].contains(u.scheme?.lowercased()), let h = u.host()?.lowercased(), !h.isEmpty else { return nil }
        return ["localhost", "127.0.0.1", "0.0.0.0", "::1", "[::1]"].contains(h) || h.hasSuffix(".localhost") ? .local(u) : .page(u)
    }
    /// The last part of a path, as a name that is safe to save under here.
    nonisolated static func fileName(_ path: String) -> String? {
        let n = String((path.split(separator: "/").last ?? "").unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        return n.isEmpty || n == "." || n == ".." ? nil : n
    }

    var title: String {
        switch what { case .file(let p): Self.fileName(p) ?? p; case .page(let u), .local(let u): u.host() ?? u.absoluteString }
    }

    /// Those from the last time; what the user wanted to keep is saved.
    nonisolated static let folder = URL.temporaryDirectory.appendingPathComponent("Offers")
    nonisolated static func clear() { try? FileManager.default.removeItem(at: folder) }

    func fetch() {
        guard case .file(let path) = what, let name = Self.fileName(path), work == nil else { return }
        state = .loading(0)
        let to = Self.folder.appendingPathComponent(id.uuidString).appendingPathComponent(name)
        work = Task {
            defer { work = nil }
            do {
                try await machine.download(path, to: to) { [weak self] n in
                    guard let self, let bytes, bytes > 0 else { return }
                    let part = min(1, Double(n) / Double(bytes))
                    // A step that can be seen, and not every piece.
                    if case .loading(let was) = state, part - was >= 0.01 { state = .loading(part) }
                }
                state = .here(to)
            } catch {
                state = Task.isCancelled ? .offered : .failed(error.localizedDescription)
            }
        }
    }
    func stop() { work?.cancel() }
    func discard() {
        stop()
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(id.uuidString))
    }
}
