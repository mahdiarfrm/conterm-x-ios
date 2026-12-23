import SwiftUI

/// The X of the icon, drawn stroke by stroke for as long as something is on
/// its way. Connected, it finishes; failed, it stops and dims.
struct GlassX: View {
    enum Phase: Equatable { case loop, done, failed }
    var size: CGFloat
    var phase = Phase.loop
    @State private var from: (Form, Date)?
    @State private var began = Date()
    @State private var power = Power.shared
    @State private var settled = false
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        Group {
            if phase == .loop { Loop(rate: size > 40 ? nil : 30, still: Form.whole) { t in GlassXCanvas(form: .at(t), size: size) } }
            else if calm || settled { GlassXCanvas(form: .full, size: size) }
            else {
                TimelineView(.animation) { now in
                    let (f, start) = from ?? (.full, .distantPast)
                    let t = min(1, now.date.timeIntervalSince(start) / 0.45)
                    GlassXCanvas(form: f.mixed(.full, 1 - pow(1 - t, 3)), size: size)
                }
            }
        }
        .opacity(phase == .failed ? 0.35 : 1)
        .animation(.smooth, value: phase)
        .onChange(of: phase) { was, now in
            guard now != .loop else { began = .now; settled = false; return }
            if was == .loop { from = (.at(Date.now.timeIntervalSince(began)), .now) }
        }
        .task(id: phase) {
            guard phase != .loop else { return }
            try? await Task.sleep(for: .seconds(0.5))
            settled = !Task.isCancelled
        }
        .accessibilityHidden(true)
    }

    /// How much of it there is.
    struct Form: Equatable {
        /// Where each stroke begins and ends, along itself.
        var a: ClosedRange<Double>, b: ClosedRange<Double>
        /// The violet behind its foot.
        var dot: Double
        /// Where the light is, from one side to the other.
        var light: Double

        static let period = 2.6
        static let full = Form(a: 0...1, b: 0...1, dot: 1, light: 0)
        /// A moment at which all of it is there.
        static let whole = 1.05

        static func at(_ time: Double) -> Form {
            let t = time.truncatingRemainder(dividingBy: period)
            func ease(_ from: Double, _ to: Double) -> Double {
                let x = min(1, max(0, (t - from) / (to - from)))
                return x < 0.5 ? 2 * x * x : 1 - pow(2 - 2 * x, 2) / 2
            }
            // The thin stroke of the round before leaves while the heavy one
            // comes again, so there is always something to see.
            let a = ease(0, 0.6), offA = ease(1.9, 2.45), late = t < 0.33
            let b = late ? 1 : ease(0.35, 0.95), x = min(1, max(0, ((late ? t + period : t) - 2.3) / 0.63)), offB = pow(x, 1.6)
            return .init(a: min(offA, a)...a, b: min(offB, b)...b, dot: 1, light: max(0, min(1, (t - 0.9) / 1.0)))
        }
        func mixed(_ o: Form, _ t: Double) -> Form {
            func m(_ x: Double, _ y: Double) -> Double { x + (y - x) * t }
            func r(_ x: ClosedRange<Double>, _ y: ClosedRange<Double>) -> ClosedRange<Double> {
                let lo = m(x.lowerBound, y.lowerBound); return lo...max(lo, m(x.upperBound, y.upperBound))
            }
            return .init(a: r(a, o.a), b: r(b, o.b), dot: m(dot, o.dot), light: light > 0 && light < 1 ? m(light, 1) : 0)
        }
    }
}

struct GlassXCanvas: View {
    let form: GlassX.Form
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme

    // As in the icon, whose side is 1024.
    nonisolated(unsafe) private static let heavy: CGPath = {
        let p = CGMutablePath()
        p.move(to: .init(x: 122, y: 122)); p.addLine(to: .init(x: 472, y: 122)); p.addLine(to: .init(x: 472, y: 158))
        p.addCurve(to: .init(x: 418, y: 215), control1: .init(x: 428, y: 163), control2: .init(x: 402, y: 180))
        p.addLine(to: .init(x: 748, y: 795))
        p.addCurve(to: .init(x: 902, y: 864), control1: .init(x: 780, y: 846), control2: .init(x: 822, y: 862))
        p.addLine(to: .init(x: 902, y: 902)); p.addLine(to: .init(x: 552, y: 902)); p.addLine(to: .init(x: 552, y: 866))
        p.addCurve(to: .init(x: 600, y: 800), control1: .init(x: 604, y: 860), control2: .init(x: 622, y: 840))
        p.addLine(to: .init(x: 275, y: 225))
        p.addCurve(to: .init(x: 122, y: 160), control1: .init(x: 243, y: 178), control2: .init(x: 200, y: 163))
        p.closeSubpath()
        return p
    }()
    nonisolated(unsafe) private static let light: CGPath = {
        let p = CGMutablePath()
        p.move(to: .init(x: 608, y: 122)); p.addLine(to: .init(x: 878, y: 122)); p.addLine(to: .init(x: 878, y: 160))
        p.addCurve(to: .init(x: 745, y: 218), control1: .init(x: 812, y: 164), control2: .init(x: 775, y: 176))
        p.addLine(to: .init(x: 352, y: 800))
        p.addCurve(to: .init(x: 410, y: 866), control1: .init(x: 322, y: 844), control2: .init(x: 350, y: 860))
        p.addLine(to: .init(x: 410, y: 902)); p.addLine(to: .init(x: 138, y: 902)); p.addLine(to: .init(x: 138, y: 866))
        p.addCurve(to: .init(x: 270, y: 792), control1: .init(x: 200, y: 862), control2: .init(x: 236, y: 840))
        p.addLine(to: .init(x: 658, y: 222))
        p.addCurve(to: .init(x: 608, y: 160), control1: .init(x: 684, y: 182), control2: .init(x: 662, y: 164))
        p.closeSubpath()
        return p
    }()

    /// The part of a stroke that is there, cut across.
    nonisolated private static func part(_ whole: CGPath, _ from: CGPoint, _ to: CGPoint, _ r: ClosedRange<Double>) -> CGPath? {
        guard r.upperBound - r.lowerBound > 0.004 else { return nil }
        if r == 0...1 { return whole }
        let at = { (t: Double) in CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t) }
        let line = CGMutablePath()
        line.move(to: at(r.lowerBound)); line.addLine(to: at(r.upperBound))
        return whole.intersection(line.copy(strokingWithWidth: 620, lineCap: .butt, lineJoin: .miter, miterLimit: 1))
    }
    nonisolated static func shape(_ f: GlassX.Form) -> CGPath? {
        let a = part(heavy, .init(x: 60, y: 20), .init(x: 960, y: 1004), f.a), b = part(light, .init(x: 960, y: 20), .init(x: 60, y: 1004), f.b)
        if let a, let b { return a.union(b) }
        return a ?? b
    }

    var body: some View {
        let dark = scheme == .dark
        Canvas { c, s in
            c.scaleBy(x: s.width / 1024, y: s.height / 1024)
            // Fine lines vanish when it is small.
            let line = max(1, 90 / size)
            let small = size < 48, violet = Color(red: 0.518, green: 0.278, blue: 1)
            let heavy = Self.shape(.init(a: form.a, b: 0...0, dot: 0, light: 0)).map { Path($0) }
            // The thin stroke is behind, as in the name.
            if let thin = Self.shape(.init(a: 0...0, b: form.b, dot: 0, light: 0)).map({ Path($0) }) {
                c.fill(thin, with: .color(dark ? Color(white: 0.45) : Color(white: 0.55)))
                c.drawLayer { v in v.opacity = form.dot; v.fill(thin, with: .color(violet)) }
                if !small { c.stroke(thin, with: .color(.white.opacity(0.35)), lineWidth: 8 * line) }
            }
            guard let heavy else { return }
            c.fill(heavy, with: .color(dark ? Color(white: small ? 0.82 : 0.46) : Color(white: small ? 0.3 : 0.62)))
            c.clip(to: heavy)
            if form.light > 0, form.light < 1 {
                // A pane of light, softer to its sides, along the slant.
                let x = -300 + 1650 * form.light
                for w in stride(from: 400.0, to: 30, by: -30) {
                    var p = Path()
                    p.addLines([.init(x: x + 170 - w / 2, y: 0), .init(x: x + 170 + w / 2, y: 0), .init(x: x - 170 + w / 2, y: 1024), .init(x: x - 170 - w / 2, y: 1024)])
                    c.fill(p, with: .color(.white.opacity(0.07)))
                }
            }
            guard !small else { return }
            // Its edge, and the light that catches it from the upper left.
            c.stroke(heavy, with: .color(dark ? .white.opacity(0.5) : .black.opacity(0.3)), style: .init(lineWidth: 16 * line, lineJoin: .round))
            c.stroke(heavy.offsetBy(dx: 7 * line, dy: 7 * line), with: .color(.white.opacity(0.5)), style: .init(lineWidth: 9 * line, lineJoin: .round))
        }
        .frame(width: size, height: size)
    }
}
