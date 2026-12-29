import SwiftUI

/// Files of a block's machine that were touched: fetched once, and shown.
@MainActor @Observable final class BlockFiles {
    private(set) var fetched: [String: Transfer] = [:]
    /// What the system shows, as far as it is here.
    var shown: URL?

    /// Fetches it, pauses that or goes on with it, and shows what is here.
    func touch(_ path: String, on machine: MachineModel) async throws {
        let all = Transfers.shared
        if let t = fetched[path] {
            switch t.state {
            case .offered, .paused, .stopped, .failed: all.start(t)
            case .waiting, .running: all.pause(t)
            case .done: if let u = t.file { shown = u } else { all.again(t) }
            }
            return
        }
        // Its size and date tell whether the copy here is still the same.
        let there = try await machine.folder((path as NSString).deletingLastPathComponent).entries.first { $0.path == path }
        guard let there, there.kind == .file else { throw LinkError(String(localized: "The file is not there any more.")) }
        let t = all.fetch(path, bytes: there.bytes, changed: there.changed, on: machine.machine)
        fetched[path] = t
        if let u = t.file { shown = u }
    }
}

/// How far a file has come, which a touch pauses.
struct FetchRing: View {
    let transfer: Transfer
    var body: some View {
        ProgressRing(fraction: transfer.fraction ?? 0, width: 2.5) { Image(systemName: transfer.isActive ? "pause.fill" : "play.fill").font(.system(size: 8, weight: .bold)) }
            .frame(width: 22, height: 22)
    }
}
