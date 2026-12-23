import SwiftUI

/// What is going on, in dots: a sphere for work, the X for a connection.
/// One turns into the other, dot by dot.
struct DotMark: View {
    typealias Form = Swarm.Form
    var size: CGFloat = 28
    let form: Form

    var body: some View {
        // Room for dots that are pushed or thrown out of the letter.
        let room = size * 0.35
        Color.clear.frame(width: size, height: size)
            .overlay { DotFieldView(form: form, side: size).padding(-room) }
            .accessibilityHidden(true)
    }
}

/// The dots, drawn anywhere in the space it is given.
struct DotFieldView: View {
    let form: DotMark.Form
    let side: CGFloat
    /// The middle of the mark; nil is the middle of the space.
    var middle: CGPoint?
    /// Once connected, the dots fly to these places and are gone.
    var landing: [CGPoint] = []
    @State private var swarm = Swarm()
    @State private var seen = true
    @State private var power = Power.shared
    @State private var finger: CGPoint?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var calm

    /// Slow forms and small marks need fewer frames; nil is every one.
    private var step: Double? {
        if calm { return 1 / 20 }
        if form == .sphere || form == .lost { return 1 / 24 }
        if power.isLow { return 1 / 30 }
        return side < 110 || (form == .connected && landing.isEmpty) ? 1 / 60 : nil
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: step, paused: !seen || phase == .background)) { now in
            Canvas { c, s in
                let o = middle ?? .init(x: s.width / 2, y: s.height / 2)
                swarm.advance(to: now.date.timeIntervalSinceReferenceDate, form: form, side: side, finger: finger.map { .init(x: ($0.x - o.x) / side * 2, y: ($0.y - o.y) / side * 2) }, calm: calm)
                swarm.draw(&c, at: o, dark: scheme == .dark, landing: landing)
            }
        }
        .contentShape(.rect)
        .onContinuousHover { if case .active(let p) = $0 { finger = p } else { finger = nil } }
        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { finger = $0.location }.onEnded { _ in finger = nil })
        .allowsHitTesting(side >= 90)
        .onScrollVisibilityChange(threshold: 0.01) { seen = $0 }
        .onAppear { seen = true }.onDisappear { seen = false }
    }
}

extension Swarm {
    func draw(_ c: inout GraphicsContext, at o: CGPoint, dark: Bool, landing: [CGPoint] = []) {
        // Alike dots share a fill; one of its own for each would be slow.
        var silver = [Path](repeating: Path(), count: 17), violet = silver
        for d in dots(around: o, landing: landing) {
            let at = CGRect(x: d.x - d.radius, y: d.y - d.radius, width: 2 * d.radius, height: 2 * d.radius)
            // Grey on white is fainter than the same grey on black.
            let light = dark ? d.brightness : pow(d.brightness, 0.68)
            let s = Int((light * (1 - d.violet) * 16).rounded()), v = Int((min(1, light * 1.25) * d.violet * 16).rounded())
            if s > 0 { silver[s].addEllipse(in: at) }
            if v > 0 { violet[v].addEllipse(in: at) }
        }
        let ink = dark ? Color(white: 0.95) : Color(white: 0.12), lit = Color(red: 0.518, green: 0.278, blue: 1)
        for i in 1...16 {
            if !silver[i].isEmpty { c.fill(silver[i], with: .color(ink.opacity(Double(i) / 16))) }
            if !violet[i].isEmpty { c.fill(violet[i], with: .color(lit.opacity(Double(i) / 16))) }
        }
    }
}
