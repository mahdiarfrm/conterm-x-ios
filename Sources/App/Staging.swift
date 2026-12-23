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
    /// CX_STAGE_STRIPS=folder writes moments of both loops there.
    /// Shows a device's screen enlarged, for captures sharper than a window
    /// of that size on an ordinary display.
    struct Zoomed: ViewModifier {
        static let zoom = ProcessInfo.processInfo.environment["CX_STAGE_ZOOM"].flatMap(Double.init) ?? 1
        func body(content: Content) -> some View {
            if Self.zoom == 1 { content } else {
                GeometryReader { g in
                    ZStack {
                        content
                        // Sheets are windows of their own, which don't enlarge.
                        switch ProcessInfo.processInfo.environment["CX_STAGE_PAGE"] {
                        case "machines": MachinesView(fleet: .shared)
                        case "settings": SettingsView()
                        default: EmptyView()
                        }
                    }
                    .tint(.primary).safeAreaPadding(.top, 40).frame(width: g.size.width / Self.zoom, height: g.size.height / Self.zoom).scaleEffect(Self.zoom, anchor: .topLeading)
                }
                .ignoresSafeArea()
            }
        }
    }
    static func strips() {
        guard let to = ProcessInfo.processInfo.environment["CX_STAGE_STRIPS"] else { return }
        for dark in [true, false] {
            let xs = VStack(spacing: 24) {
                ForEach(0..<2) { row in HStack(spacing: 24) { ForEach(0..<8) { GlassXCanvas(form: .at(Double(row * 8 + $0) / 16 * GlassX.Form.period), size: 130) } } }
                HStack(spacing: 24) { ForEach([16, 22, 28, 40, 64], id: \.self) { GlassXCanvas(form: .full, size: $0) }; GlassXCanvas(form: .full, size: 130).opacity(0.35) }
            }
            let dots = VStack(spacing: 24) {
                ForEach(0..<2) { row in HStack(spacing: 24) { ForEach(0..<8) { DotSphere.frame(Double(row * 8 + $0) / 16 * DotCube.period, size: 130) } } }
                HStack(spacing: 24) { ForEach([16, 22, 28, 40, 64], id: \.self) { DotSphere.frame(1, size: $0) } }
            }
            for (name, v) in [("x", AnyView(xs)), ("dots", AnyView(dots))] {
                let r = ImageRenderer(content: v.padding(24).background(dark ? Color.black : .white).environment(\.colorScheme, dark ? .dark : .light))
                r.scale = 1.5
                try? r.uiImage?.pngData()?.write(to: URL(fileURLWithPath: to + "/strip-\(name)-\(dark ? "dark" : "light").png"))
            }
        }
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
        strips()
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            let phone = env["CX_STAGE_PHONE"] == "1"
            let size = phone ? CGSize(width: 402, height: 874) : CGSize(width: 1180, height: 820)
            let z = Zoomed.zoom, shown = CGSize(width: size.width * z, height: size.height * z)
            scene.sizeRestrictions?.minimumSize = shown
            scene.sizeRestrictions?.maximumSize = shown
            #if targetEnvironment(macCatalyst)
            if z != 1 { scene.titlebar?.titleVisibility = .hidden }
            #endif
            if z != 1 { scene.windows.first?.traitOverrides.displayScale = 3 }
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
