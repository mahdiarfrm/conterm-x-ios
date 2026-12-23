import SwiftUI

/// An agent at work: a sphere of dots whose layers turn like a Rubik's cube,
/// that falls into a line for a moment and gathers again. As on the Mac;
/// large, it stays the sphere.
struct DotSphere: View {
    var size: CGFloat = 22
    var body: some View {
        Loop(rate: size > 40 ? nil : 30) { t in Self.frame(t, size: size) }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    static func frame(_ t: Double, size: CGFloat) -> some View {
        Canvas { c, s in
            // Large, the dots stay dots.
            let whole = min(s.width, s.height), widest = whole * (size > 40 ? 0.085 : 0.13), reach = (whole - widest) / 2
            for dot in DotCube.dots(at: t, round: size > 40).sorted(by: { $0.near < $1.near }) {
                let d = widest * (0.5 + 0.5 * dot.near)
                let r = CGRect(x: whole / 2 + dot.x * reach - d / 2, y: whole / 2 - dot.y * reach - d / 2, width: d, height: d)
                c.fill(Path(ellipseIn: r), with: .style(.primary.opacity(0.18 + 0.77 * dot.near)))
            }
        }
        .frame(width: size, height: size)
    }
}

/// Draws again for as long as it can be seen: not in the background, nor
/// scrolled away; slower when the battery is low; one still picture, that
/// fades, for who asked for less motion.
struct Loop<Content: View>: View {
    /// Frames a second; nil is as many as the screen shows.
    var rate: Double?
    /// The picture that says it all by itself.
    var still = 0.0
    @ViewBuilder let content: (Double) -> Content
    @State private var seen = true
    @State private var power = Power.shared
    @State private var faded = false
    @State private var began = Date()
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if calm {
                content(still).opacity(faded ? 0.45 : 1)
                    .onAppear { withAnimation(.easeInOut(duration: 1.4).repeatForever()) { faded = true } }
            } else {
                TimelineView(.animation(minimumInterval: power.isLow ? 1 / 15 : rate.map { 1 / $0 }, paused: !seen || phase == .background)) {
                    content($0.date.timeIntervalSince(began) * (power.isLow ? 0.6 : 1))
                }
            }
        }
        .onScrollVisibilityChange(threshold: 0.01) { seen = $0 }
        .onAppear { seen = true }.onDisappear { seen = false }
    }
}

@MainActor @Observable
final class Power {
    static let shared = Power()
    private(set) var isLow = ProcessInfo.processInfo.isLowPowerModeEnabled
    private init() {
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Power.shared.isLow = ProcessInfo.processInfo.isLowPowerModeEnabled }
        }
    }
}

/// Where the sphere's dots are at a moment: the 26 outer pieces of a cube,
/// pushed out onto a sphere.
enum DotCube {
    struct Dot {
        /// -1…1 across the mark, and 0…1 from the far side to the near.
        var x, y, near: Double
    }

    /// One layer of the cube, turned a quarter.
    private struct Turn { let axis: Int, layer: Int, way: Double }
    private static let turns = [Turn(axis: 1, layer: 1, way: 1), Turn(axis: 0, layer: 1, way: -1),
                                Turn(axis: 2, layer: 1, way: 1), Turn(axis: 1, layer: -1, way: -1),
                                Turn(axis: 0, layer: -1, way: 1)]
    private static let turn = 0.5, rest = 0.14, gather = 0.6, hold = 0.9
    static var turning: Double { Double(turns.count) * (turn + rest) }
    static var period: Double { turning + 2 * gather + hold }
    /// The dots of the line; the sphere's fall together into them.
    static let line = 5

    private static let pieces: [SIMD3<Double>] = {
        let r = [-1.0, 0, 1]
        return r.flatMap { x in r.flatMap { y in r.map { SIMD3(x, y, $0) } } }.filter { $0 != .zero }
    }()

    static func dots(at t: Double, round: Bool = false) -> [Dot] {
        let period = round ? turning : period, time = t.truncatingRemainder(dividingBy: period)
        // Which places the pieces have reached, and the turn under way.
        var cube = pieces, live: (Turn, Double)?
        for (i, t) in turns.enumerated() {
            let begun = time - Double(i) * (turn + rest)
            if begun >= turn { cube = cube.map { on($0, t) ? spun($0, t.axis, t.way * .pi / 2).rounded(.toNearestOrAwayFromZero) : $0 } }
            else if begun > 0 { live = (t, ease(begun / turn)) }
        }
        // The whole of it turns once a period, seen from a little above.
        let view = 2 * Double.pi * time / period
        let sphere = cube.map { piece -> Dot in
            var p = piece / (piece * piece).sum().squareRoot()
            if let (t, done) = live, on(piece, t) { p = spun(p, t.axis, t.way * done * .pi / 2) }
            p = spun(spun(p, 1, view), 0, 0.5)
            return Dot(x: p.x, y: p.y, near: (p.z + 1) / 2)
        }
        let since = time - turning
        guard since > 0 else { return sphere }
        let lined = since < gather ? ease(since / gather) : ease(min(1, (period - time) / gather))
        // Left to right as they stand, so none cross.
        let order = sphere.indices.sorted { sphere[$0].x < sphere[$1].x }
        var dots = sphere
        for (place, i) in order.enumerated() {
            let slot = Double(place * line / order.count), x = slot / Double(line - 1) * 2 - 1
            // One ripple runs along the line while it holds.
            let along = (since - gather) / hold * 1.6 - 0.3 - slot / Double(line - 1)
            let y = abs(along) < 0.3 ? 0.42 * pow(cos(along / 0.3 * .pi / 2), 2) : 0
            let from = sphere[i]
            dots[i] = Dot(x: from.x + (x - from.x) * lined, y: from.y + (y - from.y) * lined,
                          near: from.near + (0.95 - from.near) * lined)
        }
        return dots
    }

    private static func on(_ p: SIMD3<Double>, _ t: Turn) -> Bool { Int(p[t.axis].rounded()) == t.layer }

    private static func spun(_ p: SIMD3<Double>, _ axis: Int, _ angle: Double) -> SIMD3<Double> {
        let a = (axis + 1) % 3, b = (axis + 2) % 3, s = sin(angle), c = cos(angle)
        var q = p
        q[a] = p[a] * c - p[b] * s
        q[b] = p[a] * s + p[b] * c
        return q
    }

    private static func ease(_ t: Double) -> Double { t < 0.5 ? 4 * t * t * t : 1 - pow(2 - 2 * t, 3) / 2 }
}
