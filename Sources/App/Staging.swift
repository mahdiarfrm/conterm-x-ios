#if DEBUG
import SwiftUI

/// Opens the app at a given place for tests and pictures, from the
/// environment: CX_STAGE_MACHINE=name:port adds a machine (nothing is saved
/// over a real one: only an empty list takes it), CX_STAGE_SESSION=name opens
/// a session on it, CX_STAGE_LOOK=dark or light. Run as a Mac app, which has
/// no phone: CX_STAGE_PHONE=1 makes the window one. CX_STAGE_TYPE is typed
/// into the pane, with "\\n" for return, and CX_STAGE_SHEET=add, machines or
/// settings opens that sheet. CX_STAGE_SIGNIN=1 signs in to the built-in
/// Tailscale without opening its page; "closed" closes the page as well.
@MainActor
enum Staging {
    static var sheet: HomeView.Sheet? {
        switch ProcessInfo.processInfo.environment["CX_STAGE_SHEET"] { case "add": .add; case "machines": .machines; case "settings": .settings; default: nil }
    }
    /// CX_STAGE_WELCOME=1 to 4 opens the welcome at that page. In any other
    /// staged run it stays away.
    static var welcome: ((Fleet) async -> Welcome?)? {
        let env = ProcessInfo.processInfo.environment
        guard env.keys.contains(where: { $0.hasPrefix("CX_STAGE_") }) else { return nil }
        return { fleet in
            guard let p = env["CX_STAGE_WELCOME"].flatMap(Int.init).flatMap({ Welcome.Page(rawValue: $0 - 1) }) else { return nil }
            let w = Welcome(fleet: fleet, tailnet: .shared)
            w.go(p)
            return w
        }
    }
    static func look() {
        if let l = ProcessInfo.processInfo.environment["CX_STAGE_LOOK"] { UserDefaults.standard.register(defaults: [Look.key: l]) }
    }
    private static var typed = false
    static func live(_ pane: PaneModel) {
        guard !typed, let text = ProcessInfo.processInfo.environment["CX_STAGE_TYPE"] else { return }
        typed = true
        for part in text.components(separatedBy: "\\n").enumerated() {
            if part.offset > 0 { pane.press(.keyboardReturnOrEnter) }
            pane.type(part.element)
        }
    }
    static func apply(_ fleet: Fleet, open: (SessionRef) -> Void) async {
        let env = ProcessInfo.processInfo.environment
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            let phone = env["CX_STAGE_PHONE"] == "1"
            let size = phone ? CGSize(width: 402, height: 874) : CGSize(width: 1180, height: 820)
            scene.sizeRestrictions?.minimumSize = size
            scene.sizeRestrictions?.maximumSize = size
            if phone { scene.windows.first?.traitOverrides.horizontalSizeClass = .compact }
        }
        if let how = env["CX_STAGE_SIGNIN"] {
            Tailnet.shared.showPage = { _, closed in if how == "closed" { closed() } }
            Tailnet.shared.signIn()
        }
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
