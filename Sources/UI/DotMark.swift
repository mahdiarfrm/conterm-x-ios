import SwiftUI

/// Something is on its way: the X, in dots that waves run through.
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
        if form == .sphere || form == .lost { return 1 / 30 }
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
    /// The ball in a few sizes: scaled down a lot, one large picture turns grainy.
    private static let sides = [8, 12, 18, 28, 44, 72]
    private static let onDark = balls(0.95), onLight = balls(0.2)
    private static func balls(_ ink: Double) -> [Image] {
        sides.compactMap { side in DotBall.image(.init(repeating: ink), side: side).map { Image(decorative: $0, scale: 1) } }
    }

    func draw(_ c: inout GraphicsContext, at o: CGPoint, dark: Bool, landing: [CGPoint] = []) {
        let balls = (dark ? Self.onDark : Self.onLight).map { c.resolve($0) }, scale = c.environment.displayScale
        for d in dots(around: o, landing: landing) {
            // Grey on white is fainter than the same grey on black.
            let light = min(1, dark ? d.brightness : pow(d.brightness, 0.68))
            if d.relief < 1 {
                c.opacity = light * (1 - d.relief)
                c.fill(Path(ellipseIn: CGRect(x: d.x - d.radius, y: d.y - d.radius, width: 2 * d.radius, height: 2 * d.radius)), with: .color(white: dark ? 0.95 : 0.12))
            }
            guard d.relief > 0 else { continue }
            let r = d.radius * DotBall.swell
            guard let ball = zip(Self.sides, balls).first(where: { CGFloat($0.0) >= 2 * r * scale })?.1 ?? balls.last else { continue }
            c.opacity = light * d.relief
            c.draw(ball, in: CGRect(x: d.x - r, y: d.y - r, width: 2 * r, height: 2 * r))
        }
        c.opacity = 1
    }
}
