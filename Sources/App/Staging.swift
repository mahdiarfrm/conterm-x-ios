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
    /// CX_STAGE_LIVE=folder writes the Live Activity in its states there, in
    /// frames of about the size that iOS gives them.
    @MainActor static func live() {
        guard let to = ProcessInfo.processInfo.environment["CX_STAGE_LIVE"] else { return }
        func row(_ n: String, _ i: String, _ p: LiveState.Phase, _ ago: Double?) -> LiveState.Row { .init(id: n, machine: UUID(), name: n, place: "Studio", icon: i, phase: p, since: ago.map { .now.addingTimeInterval(-$0) }) }
        let work = row("Fix the checkout date", "Mark-claude", .working, 252), ask = row("Release notes", "Mark-codex", .waiting, nil), done = row("Update the dependencies", "Mark-opencode", .done, nil)
        let states: [LiveState] = [.init(rows: [work]), .init(rows: [ask, work, done], more: 2), .init(rows: [done]), .init(rows: [work], asOf: .now), .init(rows: [row("A session with a name that is much too long for it", "sparkle", .working, 4210)])]
        let sheet = VStack(spacing: 28) {
            ForEach(Array(states.enumerated()), id: \.offset) { _, s in
                let isLive = s.asOf == nil, first = s.rows[0]
                HStack(alignment: .top, spacing: 28) {
                    LiveCard(state: s).background(.black.opacity(0.72), in: .rect(cornerRadius: 26, style: .continuous)).frame(width: 370)
                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            LiveMark(icon: first.icon, size: 26).frame(width: 28)
                            LiveTitle(row: first, asOf: s.asOf)
                            LiveTime(row: first, isLive: isLive).font(.title3.weight(.medium)).modifier(TimeWidth(row: first, isLive: isLive, width: 72))
                        }
                        if s.rows.count > 1 { LiveOthers(state: s, isLive: isLive).padding(.top, 8) }
                    }
                    .padding(.horizontal, 22).padding(.top, 34).padding(.bottom, 20).background(.black, in: .rect(cornerRadius: 42, style: .continuous)).frame(width: 370)
                    HStack(spacing: 0) {
                        LiveMark(icon: first.icon, size: 18).padding(.leading, 2).frame(width: 52, alignment: .leading)
                        Color.clear.frame(width: 126)
                        LiveTrailing(state: s, isLive: isLive).frame(width: 52, alignment: .trailing)
                    }
                    .padding(.horizontal, 8).frame(height: 37).background(.black, in: .capsule)
                    LiveMinimal(state: s).frame(width: 37, height: 37).background(.black, in: .circle)
                }
            }
        }
        .padding(28).background(Color(white: 0.45)).environment(\.colorScheme, .dark)
        let r = ImageRenderer(content: sheet); r.scale = 2
        try? r.uiImage?.pngData()?.write(to: URL(fileURLWithPath: to + "/live.png"))
    }
    static let isStaged = ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("CX_STAGE_") }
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
                        case "add": MachineEditor(machine: nil, fleet: .shared)
                        case "settings": SettingsView()
                        default: EmptyView()
                        }
                    }
                    .tint(.primary)
                    // Those of an iPhone 16 Pro, or of an iPad.
                    .safeAreaPadding(ProcessInfo.processInfo.environment["CX_STAGE_WIDE"] != nil ? .init(top: 0, leading: 62, bottom: 20, trailing: 62)
                        : g.size.width < g.size.height ? .init(top: 62, leading: 0, bottom: 34, trailing: 0) : .init(top: 32, leading: 0, bottom: 20, trailing: 0))
                    .frame(width: g.size.width / Self.zoom, height: g.size.height / Self.zoom).scaleEffect(Self.zoom, anchor: .topLeading)
                }
                .ignoresSafeArea()
            }
        }
    }
    /// The grid of the lists: margins, and where icons and texts begin.
    struct GridLines: View {
        var body: some View {
            GeometryReader { g in
                let xs: [CGFloat] = [Grid.margin, Grid.margin + Grid.pad, Grid.margin + Grid.pad + Grid.icon + Grid.gap, g.size.width - Grid.margin - Grid.pad, g.size.width - Grid.margin]
                Canvas { c, s in
                    for y in stride(from: 0, to: s.height, by: 8) { c.fill(Path(CGRect(x: 0, y: y, width: s.width, height: 0.5)), with: .color(.cyan.opacity(0.16))) }
                    for x in xs { c.fill(Path(CGRect(x: x - 0.25, y: 0, width: 0.75, height: s.height)), with: .color(.red.opacity(0.8))) }
                }
            }
            .ignoresSafeArea().allowsHitTesting(false)
        }
    }

    /// Films the dots frame by frame: every one of a second and more at 60 a
    /// second, and a strip of sixteen.
    static func strips() {
        guard let to = ProcessInfo.processInfo.environment["CX_STAGE_STRIPS"] else { return }
        typealias Film = (name: String, side: CGFloat, scale: CGFloat, seconds: Double, form: (Double) -> DotMark.Form)
        let films: [Film] = [("x", 160, 3, 5, { _ in .connecting }), ("x28", 28, 6, 4, { _ in .connecting }),
                             ("morph", 160, 3, 8, { $0 < 1.4 ? .sphere : $0 < 4 ? .connecting : $0 < 5 ? .connected : $0 < 6.6 ? .lost : .sphere })]
        for f in films {
            for dark in [true, false] {
                let swarm = Swarm(), name = "\(f.name)-\(dark ? "dark" : "light")", dir = to + "/film-" + name
                try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                let full = f.side * 1.4, count = Int(f.seconds * 60)
                var strip: [UIImage] = []
                let format = UIGraphicsImageRendererFormat(); format.scale = 1
                for i in 0..<count {
                    let t = Double(i) / 60
                    let r = ImageRenderer(content: Canvas { c, s in
                        swarm.advance(to: t, form: f.form(t), side: f.side, finger: nil, calm: false)
                        swarm.draw(&c, at: .init(x: s.width / 2, y: s.height / 2), dark: dark, landing: [])
                    }.frame(width: full, height: full).background(dark ? Color.black : .white))
                    r.scale = f.scale
                    guard let image = r.uiImage else { continue }
                    try? image.pngData()?.write(to: URL(fileURLWithPath: dir + String(format: "/%04d.png", i)))
                    if i % (count / 16) == 0, strip.count < 16 { strip.append(image) }
                }
                let cell = 236.0
                let sheet = UIGraphicsImageRenderer(size: .init(width: cell * 8, height: cell * 2), format: format).image { _ in
                    for (i, s) in strip.enumerated() { s.draw(in: .init(x: Double(i % 8) * cell, y: Double(i / 8) * cell, width: cell, height: cell)) }
                }
                try? sheet.pngData()?.write(to: URL(fileURLWithPath: to + "/strip-\(name).png"))
            }
        }
        for (name, l) in [("large", DotLetter.large), ("medium", .medium), ("small", .small), ("tiny", .tiny)] { print("dots", name, l.dots.count) }
        try? "done".write(toFile: to + "/films.txt", atomically: true, encoding: .utf8)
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
    /// CX_STAGE_FLOW=2:open,4:pull*12,5:let does steps by themselves, for
    /// films: seconds since the start, a step, and how often, once a frame.
    static func steps() -> AsyncStream<String> {
        let plan: [(at: Double, step: String)] = (ProcessInfo.processInfo.environment["CX_STAGE_FLOW"] ?? "").split(separator: ",").flatMap { part -> [(at: Double, step: String)] in
            let p = part.split(separator: ":"), what = p[1].split(separator: "*"), times = what.count > 1 ? Int(what[1])! : 1
            return (0..<times).map { (Double(p[0])! + Double($0) / 60, String(what[0])) }
        }
        return AsyncStream { c in
            let t = Task {
                for s in plan {
                    let left = s.at - Date.now.timeIntervalSince(started)
                    if left > 0 { try? await Task.sleep(for: .seconds(left)) } else if left < -0.5 { continue }
                    c.yield(s.step)
                }
            }
            c.onTermination = { _ in t.cancel() }
        }
    }
    /// Steps for the whole window: "shot" writes a picture of it into the
    /// folder CX_STAGE_SHOTS; "keyboard" and "hide" take the space of a
    /// phone's keyboard and give it back, which a Mac has none of. In the
    /// terminal, "tap@x@y" touches a point, "scroll@x@y@points" drags from one
    /// and "delete@n" is its key held.
    /// "latch" presses Shift in the key row. "palette" and "commandk" open the
    /// palette without and with the keyboard; "find@text" and "list@agents" use it.
    /// "thread@reaching" and the like puts the welcome's thread in a place that
    /// takes a sign-in to get to.
    static var thread: Filament.Form?
    private static func film() async {
        var n = 0
        for await step in steps() {
            guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.windows.first }).first, let root = window.rootViewController else { continue }
            let up = step == "keyboard"
            let parts = step.split(separator: "@"), n0 = parts.dropFirst().compactMap { Double($0) }
            if n0.count == parts.count - 1, !n0.isEmpty, let v = terminal(in: window) {
                switch parts[0] {
                case "tap": v.placeCursor(at: .init(x: n0[0], y: n0[1]))
                case "scroll":
                    v.controller?.movePointer(to: .init(x: n0[0], y: n0[1]))
                    for _ in 0..<10 { v.scroll(by: n0[2] / 10) }
                case "delete": for _ in 0..<Int(n0[0]) { v.deleteBackward() }
                default: break
                }
                continue
            }
            if parts.first == "thread", parts.count > 1 {
                thread = switch parts[1] {
                case "reaching": .reaching
                case "joined": .joined
                case "searching": .searching
                case "fan": .fan([true, true, false, true])
                case "two": .fan([true, true])
                default: nil
                }
            }
            switch step {
            case "latch":
                let v = terminal(in: window)
                v?.stickyModifiers = v?.stickyModifiers == GHOSTTY_MODS_SHIFT ? GHOSTTY_MODS_NONE : GHOSTTY_MODS_SHIFT
            case "shot":
                guard let to = ProcessInfo.processInfo.environment["CX_STAGE_SHOTS"] else { continue }
                n += 1
                // A Mac may show a sheet in a window of its own.
                var top = root
                while let p = top.presentedViewController, p.view.window != nil { top = p }
                let window = top.view.window ?? window
                let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
                try? image.pngData()?.write(to: URL(fileURLWithPath: to + "/\(n).png"))
            case "keyboard", "hide":
                let info: [AnyHashable: Any] = [UIResponder.keyboardFrameEndUserInfoKey: CGRect(x: 0, y: window.bounds.height - 336, width: window.bounds.width, height: 336)]
                NotificationCenter.default.post(name: up ? UIResponder.keyboardWillShowNotification : UIResponder.keyboardWillHideNotification, object: nil, userInfo: info)
                root.additionalSafeAreaInsets.bottom = up ? 336 : 0
                try? await Task.sleep(for: .milliseconds(250))
                NotificationCenter.default.post(name: up ? UIResponder.keyboardDidShowNotification : UIResponder.keyboardDidHideNotification, object: nil, userInfo: info)
            default: break
            }
        }
    }
    private static func terminal(in v: UIView) -> TerminalSurfaceView? {
        (v as? TerminalSurfaceView) ?? v.subviews.lazy.compactMap { terminal(in: $0) }.first
    }
    private static let started = Date.now
    static func apply(_ fleet: Fleet, open: (SessionRef) -> Void) async {
        let env = ProcessInfo.processInfo.environment
        strips()
        Task { await film() }
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            let phone = env["CX_STAGE_PHONE"] == "1"
            let size = phone ? env["CX_STAGE_WIDE"] != nil ? CGSize(width: 874, height: 402) : CGSize(width: 402, height: 874) : CGSize(width: 1180, height: 820)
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
            if let i = fleet.items().first(where: { fleet[$0.machine]?.name(of: $0.session) == want }) { return open(i.ref) }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }
}
#endif
