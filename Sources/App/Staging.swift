#if DEBUG
import SwiftUI

/// Opens the app at a given place for tests and pictures, from the
/// environment: CX_STAGE_MACHINE=name:port adds a machine (nothing is saved
/// over a real one: only an empty list takes it), CX_STAGE_SESSION=name opens
/// a session on it.
@MainActor
enum Staging {
    static func apply(_ fleet: Fleet, open: (SessionRef) -> Void) async {
        let env = ProcessInfo.processInfo.environment
        guard let m = env["CX_STAGE_MACHINE"] else { return }
        if fleet.machines.isEmpty {
            for part in m.split(separator: ",") {
                let p = part.split(separator: "=")
                guard let way = Machine.tailscale(String(p.last!)) else { continue }
                fleet.save(.init(name: String(p[0]), way: way))
            }
        }
        guard let want = env["CX_STAGE_SESSION"] else { return }
        for _ in 0..<200 {
            if let i = fleet.items().first(where: { $0.session.name == want }) { return open(i.ref) }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }
}
#endif
