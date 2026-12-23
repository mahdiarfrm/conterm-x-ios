import Foundation
import Observation

/// The first launch, page by page.
@MainActor @Observable
final class Welcome: Identifiable {
    enum Page: Int, CaseIterable { case hello, connect, machines, ready }

    private(set) var page = Page.hello
    private(set) var isOver = false
    /// Machines on the third page that are not wanted. All are, to begin with.
    private(set) var left: Set<String> = []
    @ObservationIgnored let fleet: Fleet
    @ObservationIgnored let tailnet: Tailnet
    @ObservationIgnored private let store: UserDefaults
    private static let key = "welcomed"

    init(fleet: Fleet, tailnet: Tailnet, store: UserDefaults = .standard) { self.fleet = fleet; self.tailnet = tailnet; self.store = store }

    /// Not for who uses the app already, from before there was a welcome.
    static func isDue(_ fleet: Fleet, store: UserDefaults = .standard) -> Bool { !store.bool(forKey: key) && fleet.machines.isEmpty }

    var hasMachines: Bool { !fleet.machines.isEmpty }
    var open: [Cx.MachineInfo] { fleet.offered }
    var wanted: [Cx.MachineInfo] { open.filter { !left.contains($0.name) } }
    func toggle(_ m: Cx.MachineInfo) { if left.remove(m.name) == nil { left.insert(m.name) } }

    func next() {
        switch page {
        case .hello: page = .connect
        // Without a sign-in there are no machines to choose from.
        case .connect: page = tailnet.phase == .running ? .machines : .ready
        case .machines: wanted.forEach(fleet.add); page = .ready
        case .ready: finish()
        }
    }
    func back() {
        switch page {
        case .hello: break
        case .connect: page = .hello
        case .machines: page = .connect
        case .ready: page = tailnet.phase == .running ? .machines : .connect
        }
    }
    /// Signing in was all that page is for.
    func signedIn() { if page == .connect { page = .machines } }
    func added() { page = .ready }

    func skip() {
        if tailnet.signingIn { Task { await tailnet.cancel() } }
        finish()
    }
    private func finish() { store.set(true, forKey: Self.key); isOver = true }
    #if DEBUG
    func go(_ p: Page) { page = p }
    #endif
}
