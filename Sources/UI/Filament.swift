import SwiftUI

/// The thread that runs through the welcome: a few fibres between this device
/// and the user's computers. Each page only gives it another place to be. It
/// gets there by its own weight, so a page can turn while the last is still
/// arriving, and a finger can pull at it at any time.
@MainActor
final class Filament {
    enum Form: Equatable {
        /// Under the name, from edge to edge.
        case name
        /// Two loose ends, that reach for each other during the sign-in.
        case apart, reaching
        case joined
        /// Ends that look for a computer.
        case searching
        /// A strand for each computer; true for those that are wanted.
        case fan([Bool])
        /// Around the camera.
        case frame
        /// What a terminal shows when it is ready.
        case prompt
    }

    /// Where it has room.
    struct Place: Equatable {
        var left, right: Double
        var middle: CGPoint
        var side: Double
        /// The height of its line under the name.
        var name: Double
        /// Of the frame around the camera.
        var frame: Double { side * 1.02 }
        static let corner = 0.17
    }

    typealias Point = SIMD2<Double>
    private struct Strand {
        var at: [Point], speed: [Point], aim: [Point]
        var light = 0.0, width = 1.2
    }
    private struct Target { var points: [Point], light: Double, width = 1.2 }

    static let strands = 5
    private static let count = 72
    /// How long it takes to come in.
    var entrance = 1.2
    private var all: [Strand] = []
    private var form: Form?
    private var place: Place?
    private var turned = -10.0, began: Double?
    private var isBack = false
    /// When the ends were told to meet, and whether the wave has gone out.
    private var met: Double?, struck = false
    private var last: Double?
    /// Where a finger pulls.
    var finger: CGPoint?

    // MARK: Motion

    func advance(to t: Double, form new: Form, in place: Place, isBack: Bool) {
        if all.isEmpty || last == nil {
            settle(new, in: place, at: t)
            began = t
        }
        // Turned or resized, it is simply there: that is no page of its own.
        if place != self.place { self.place = place; if form == new { settle(new, in: place, at: t) } }
        if form != new {
            let was = form
            form = new; turned = t; self.isBack = isBack
            if new == .joined { met = t } else if was == .frame { strike(tied: false) }
        }
        // The ends are there a moment after the page says so.
        if let met, !struck, t - met > 0.2 { struck = true; strike(tied: true) }
        if new != .joined { met = nil; struck = false }
        let targets = Self.targets(new, in: place, at: t)
        // Away for a moment, it goes on from where it was.
        var left = min(t - (last ?? t), 1 / 20)
        last = t
        while left > 0 {
            let dt = min(left, 1 / 240)
            step(dt, at: t, to: targets)
            left -= dt
        }
    }

    /// There at once, for those who want no motion.
    func settle(_ form: Form, in place: Place, at t: Double = 0) {
        self.form = form; self.place = place
        all = Self.targets(form, in: place, at: t).map {
            .init(at: $0.points, speed: .init(repeating: .zero, count: Self.count), aim: $0.points, light: $0.light, width: $0.width)
        }
        last = t
    }

    /// Two ends that meet send a wave out to both sides; so does letting go.
    private func strike(tied: Bool) {
        for s in all.indices {
            for i in 0..<Self.count {
                let u = Double(i) / Double(Self.count - 1), d = (u - (tied ? s % 2 == 0 ? 0.9 : 0.1 : 0.5)) / 0.07
                all[s].speed[i].y += (tied || s % 2 == 0 ? -1 : 1) * (520 - 60 * Double(s)) * exp(-d * d)
            }
        }
    }

    private func step(_ dt: Double, at t: Double, to targets: [Target]) {
        let n = Self.count, since = t - turned
        for s in all.indices {
            let to = targets[s]
            for i in 0..<n {
                // The new place runs along the thread, in the direction in
                // which the page turned.
                let along = Double(isBack ? i : n - 1 - i) / Double(n - 1)
                // Gently: neighbours that leave at once would crease it.
                let pull = 13 * Self.ease((since - along * 0.16) / 0.3)
                all[s].aim[i] += (to.points[i] - all[s].aim[i]) * (1 - exp(-dt * pull))
            }
            all[s].light += (to.light - all[s].light) * (1 - exp(-dt * 6))
            all[s].width += (to.width - all[s].width) * (1 - exp(-dt * 7))
            // A wave equation on the distance from where it belongs: corners
            // stay corners at rest, and a pull still travels.
            let at = all[s].at, aim = all[s].aim, speed = all[s].speed
            for i in 0..<n {
                let u = at[i] - aim[i], a = at[max(0, i - 1)] - aim[max(0, i - 1)], b = at[min(n - 1, i + 1)] - aim[min(n - 1, i + 1)]
                var force = -70 * u + 9000 * (a + b - 2 * u) - 7.5 * speed[i]
                // It is stiff: fine ripples die out long before a wave does.
                force += 45 * (speed[max(0, i - 1)] + speed[min(n - 1, i + 1)] - 2 * speed[i])
                if let f = finger {
                    let d = Point(f.x, f.y) - at[i], r = (d * d).sum()
                    force += 520 * d * exp(-r / 3200)
                }
                all[s].speed[i] += force * dt
            }
            for i in 0..<n { all[s].at[i] += all[s].speed[i] * dt }
        }
    }

    /// Whether a finger there would take hold of it.
    func isNear(_ p: CGPoint) -> Bool {
        all.contains { s in s.light > 0.1 && s.at.contains { let d = $0 - Point(p.x, p.y); return (d * d).sum() < 44 * 44 } }
    }

    // MARK: Places

    private static func ease(_ x: Double) -> Double { let c = min(max(x, 0), 1); return c * c * (3 - 2 * c) }

    private static func targets(_ form: Form, in p: Place, at t: Double) -> [Target] {
        let lights = [0.95, 0.55, 0.42, 0.32, 0.24], m = Point(p.middle.x, p.middle.y), wide = p.right - p.left
        func strand(_ light: Double, width: Double = 1.2, _ f: (Double) -> Point) -> Target {
            .init(points: (0..<count).map { f(Double($0) / Double(count - 1)) }, light: light, width: width)
        }
        /// Fibres that wind around each other.
        func woven(_ s: Int, _ u: Double, _ high: Double) -> Double {
            let k = Double(s)
            return high * (0.35 + 0.22 * k) * sin(u * (6.2 + 0.7 * k) + k * 1.9 + t * (0.55 + 0.11 * k)) * (0.35 + 0.65 * sin(u * .pi))
        }
        return (0..<strands).map { s in
            let k = Double(s)
            switch form {
            case .name:
                return strand(lights[s]) { u in .init(p.left + wide * u, p.name + woven(s, u, 10)) }
            case .joined:
                // Still two halves, tied in the middle.
                let isLeft = s % 2 == 0
                return strand(isLeft ? lights[s] : lights[s - 1]) { u in
                    let e = isLeft ? u : 1 - u
                    return .init(isLeft ? p.left + (m.x - p.left) * e : p.right - (p.right - m.x) * e, m.y + woven(s, e, 5) * (1 - e * e * e * e))
                }
            case .apart, .reaching:
                let near = form == .reaching, isLeft = s % 2 == 0
                let gap = near ? 9 : p.side * 0.2, fall = near ? 5 : p.side * 0.3
                return strand(isLeft ? lights[s] : lights[s - 1] * 0.95) { u in
                    // 1 at the loose end.
                    let e = isLeft ? u : 1 - u, bend = e * e * e
                    let half = isLeft ? m.x - gap - p.left : p.right - m.x - gap
                    let sway = sin(t * (near ? 2.1 : 0.9) + k * 1.3 + (isLeft ? 0 : 2)) * (near ? 2.5 : 9)
                    let x = isLeft ? p.left + half * e : p.right - half * e
                    return .init(x + bend * sway * 0.6, m.y + woven(s, e * 0.7, 3) + bend * (fall * (1 - 0.12 * k) + sway))
                }
            case .searching:
                let reach = 0.62 + 0.07 * sin(k * 2.4)
                return strand(0.55 - 0.06 * k) { u in
                    let open = ease((u - 0.12) / 0.8), sway = sin(t * (0.7 + 0.09 * k) + k * 2.1 - u * 2.4)
                    return .init(p.left + wide * reach * u, m.y + (k - 2) * p.side * 0.18 * open + sway * 13 * u * u)
                }
            case .fan(let wanted):
                let n = max(1, min(wanted.count, strands)), j = s % n, isWanted = wanted.isEmpty || wanted[j]
                // More fibres than computers go with the first ones.
                let light = (isWanted ? 0.9 : 0.2) * (s < n ? 1 : 0.35)
                let height = min(p.side * 0.78, 46 * Double(n - 1))
                return strand(light) { u in
                    let y = n == 1 ? 0 : (Double(j) / Double(n - 1) - 0.5) * height
                    let slack = isWanted ? 0 : 15 * sin(ease((u - 0.2) / 0.8) * .pi)
                    return .init(p.left + wide * u, m.y + y * ease((u - 0.06) / 0.78) + slack + woven(s, u, isWanted ? 2.5 : 4))
                }
            case .frame:
                let out = p.frame / 2 + 5 + 3.5 * k
                return strand(lights[s], width: s == 0 ? 1.8 : 1) { u in
                    m + around(u, half: out, corner: p.frame * Place.corner + 5 + 3.5 * k) + Point(0, sin(t * 1.1 + u * 12 + k) * 0.3 * k)
                }
            case .prompt:
                let h = p.side * 0.2, w = h * 0.62, line = max(5, p.side * 0.036)
                if s % 2 == 0 {
                    return strand(s == 0 ? 1 : 0, width: line) { u in
                        let v = 1 - abs(2 * u - 1)
                        return .init(m.x - w * 1.55 + w * v, m.y - h + 2 * h * u)
                    }
                }
                let on = 0.5 + 0.5 * tanh(9 * cos(t * 2 * .pi / 1.1))
                return strand(s == 1 ? on : 0, width: line) { u in .init(m.x + w * 0.2 + w * 1.5 * u, m.y + h) }
            }
        }
    }

    /// Once around a square with round corners, from the middle of its left
    /// side over the top.
    static func around(_ u: Double, half: Double, corner r: Double) -> Point {
        let flat = 2 * (half - r), arc = r * .pi / 2, whole = 4 * (flat + arc)
        var d = (u * whole + flat / 2).truncatingRemainder(dividingBy: whole), turn = 0
        while d > flat + arc { d -= flat + arc; turn += 1 }
        // The left side, upwards, and the corner after it.
        var q: Point
        if d <= flat { q = .init(-half, half - r - d) } else {
            let a = (d - flat) / r
            q = .init(-half + r - r * cos(a), -half + r - r * sin(a))
        }
        for _ in 0..<turn { q = .init(-q.y, q.x) }
        return q
    }

    // MARK: Drawing

    func draw(_ c: inout GraphicsContext, at t: Double, ink: Color, calm: Bool = false) {
        guard let place, let form else { return }
        if !calm, let began, t - began < entrance + 0.4 {
            // It comes in from the side, as if it were being laid.
            let x = place.left + (place.right - place.left) * UnitCurve.easeInOut.value(at: (t - began - 0.15) / entrance)
            c.clip(to: Path(CGRect(x: place.left - 20, y: -4000, width: max(0, x - place.left + 20), height: 8000)))
        }
        for s in all.reversed() where s.light > 0.01 {
            let path = Self.path(s.at[...])
            for (more, part) in [(9.0, 0.045), (3.5, 0.11), (0, 1)] {
                c.stroke(path, with: .color(ink.opacity(s.light * part * (more == 0 ? 0.82 : 1))), style: .init(lineWidth: s.width + more, lineCap: .round, lineJoin: .round))
            }
        }
        guard !calm else { return }
        if let met, t - met > 0.2, t - met < 1.3 {
            // A spark where they touch.
            let q = (t - met - 0.2) / 1.1, r = 24 + 90 * UnitCurve.easeOut.value(at: q), light = 0.55 * (1 - q) * (1 - q)
            c.fill(Path(ellipseIn: .init(x: place.middle.x - r, y: place.middle.y - r, width: 2 * r, height: 2 * r)),
                   with: .radialGradient(.init(colors: [ink.opacity(light), ink.opacity(light * 0.25), ink.opacity(0)]), center: place.middle, startRadius: 0, endRadius: r))
        }
        for (i, s) in all.enumerated() where s.light > 0.15 {
            if let q = Self.glint(form, i, t) { glint(&c, s, at: q, ink) }
        }
    }

    /// Light that runs along: what goes between the two. nil while there is none.
    private static func glint(_ form: Form, _ s: Int, _ t: Double) -> Double? {
        func run(_ every: Double, _ takes: Double, _ late: Double) -> Double? {
            let q = (t - late).truncatingRemainder(dividingBy: every) / takes
            return (0...1).contains(q) ? q * 1.3 - 0.15 : nil
        }
        let k = Double(s)
        switch form {
        case .name: return s < 2 ? run(5.2, 2.4, 1.6 + k * 0.5) : nil
        case .apart, .prompt: return nil
        // To the ends that are to meet.
        case .reaching: return run(1.3, 1.0, k * 0.09).map { s % 2 == 0 ? $0 : 1 - $0 }
        case .joined: return run(1.9, 1.1, k * 0.2).map { s % 2 == 0 ? $0 : 1 - $0 }
        case .searching: return run(2.6, 1.7, k * 0.43)
        case .fan(let w): return s < w.count && w[s] ? run(3.4, 1.6, k * 0.6) : nil
        case .frame: return s == 0 ? run(2.8, 2.8, 0) : nil
        }
    }

    private func glint(_ c: inout GraphicsContext, _ s: Strand, at q: Double, _ ink: Color) {
        let n = Self.count, head = q * Double(n - 1)
        // Brightest in its middle.
        for (length, light) in [(11.0, 0.16), (7, 0.24), (3.5, 0.5)] {
            let from = max(0, Int(head - length)), to = min(n - 1, Int(head + length))
            guard to - from > 1 else { continue }
            c.stroke(Self.path(s.at[from...to]), with: .color(ink.opacity(light * s.light)), style: .init(lineWidth: s.width + 1.6, lineCap: .round))
        }
    }

    private static func path(_ p: ArraySlice<Point>) -> Path {
        func g(_ a: Point) -> CGPoint { .init(x: a.x, y: a.y) }
        return Path { path in
            guard let first = p.first, let last = p.last else { return }
            path.move(to: g(first))
            for i in p.indices.dropFirst().dropLast() { path.addQuadCurve(to: g((p[i] + p[i + 1]) / 2), control: g(p[i])) }
            path.addLine(to: g(last))
        }
    }
}

struct FilamentView: View {
    let form: Filament.Form
    let place: Filament.Place
    let isBack: Bool
    var entrance = 1.2
    @State private var thread = Filament()
    @State private var held = false
    @State private var plucks = 0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    private var ink: Color { scheme == .dark ? .white : .black }

    var body: some View {
        if still {
            let calm = Filament()
            Canvas { c, _ in calm.settle(form, in: place); calm.draw(&c, at: 0, ink: ink, calm: true) }
                .id("\(form)").transition(.opacity)
        } else {
            Loop { t in
                Canvas { c, _ in
                    #if DEBUG
                    let form = Staging.thread ?? form
                    #endif
                    thread.entrance = entrance
                    thread.advance(to: t, form: form, in: place, isBack: isBack)
                    thread.draw(&c, at: t, ink: ink)
                }
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if !held, thread.isNear(g.location) { held = true; plucks += 1 }
                    thread.finger = held ? g.location : nil
                }
                .onEnded { _ in
                    if held { plucks += 1 }
                    held = false; thread.finger = nil
                })
            .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: plucks)
        }
    }
}
