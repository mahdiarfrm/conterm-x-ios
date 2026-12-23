import SwiftUI

/// The one space all pages of the welcome are in: soft light that drifts and
/// finds a new order on every page, and the X that goes along.
struct WelcomeScene: View {
    let page: Welcome.Page
    let joined: Bool
    let busy: Bool
    let machines: Int
    /// The light runs off the screen, and the app is behind it.
    let leaving: Bool
    @State private var here = false
    @State private var drawn = 0.0
    @Environment(\.accessibilityReduceMotion) private var still

    /// The height of a page's picture, and where its middle is.
    static func picture(_ s: CGSize, _ page: Welcome.Page) -> (side: Double, middle: Double) {
        let side = min(s.width * 0.74, 330, s.height * 0.36)
        return (side, page == .hello ? s.height * 0.42 : max(side * 0.5 + 64, s.height * 0.29))
    }

    var body: some View {
        GeometryReader { g in
            let (side, y) = Self.picture(g.size, page), middle = CGPoint(x: g.size.width / 2, y: y)
            ZStack {
                Aurora(page: page, spread: leaving ? 2.4 : here ? 1 : 0.35, strength: here && !leaving ? 1 : 0)
                ZStack {
                    if page == .connect || page == .machines {
                        Links(joined: joined ? 1 : busy ? 0.36 : 0, count: page == .machines && machines > 0 ? min(machines, 6) : 5)
                            .animation(still ? .easeInOut(duration: 0.3) : .spring(duration: 1.2, bounce: 0.1), value: joined ? 2 : busy ? 1 : 0)
                            .frame(width: side * 1.2, height: side).position(middle).transition(change)
                    }
                    if page == .ready { DotMark(size: side * 0.62, form: .sphere).position(middle).transition(change) }
                    letter(side, name(g.size)).position(xSpot(name(g.size), middle))
                    if page == .hello {
                        Image("Wordmark").resizable().foregroundStyle(.primary).frame(width: name(g.size), height: name(g.size) * 380 / 1190)
                            .blur(radius: here || still ? 0 : 14).opacity(here ? 1 : 0).offset(x: here || still ? 0 : -26)
                            .animation(still ? .easeIn : .spring(duration: 0.9, bounce: 0.1).delay(0.5), value: here)
                            .position(middle).transition(change)
                    }
                }
                .opacity(leaving ? 0 : 1).scaleEffect(leaving && !still ? 1.25 : 1)
            }
        }
        .background(Color(uiColor: .terminal).opacity(leaving ? 0 : 1))
        .task {
            here = true
            try? await Task.sleep(for: .seconds(still ? 0 : 0.25))
            withAnimation(still ? nil : .easeInOut(duration: 0.9)) { drawn = 1 }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
    private var change: AnyTransition { still ? .opacity : .scale(scale: 0.75).combined(with: .opacity) }

    // MARK: The X

    private func name(_ s: CGSize) -> Double { min(s.width - 32, 560) }
    /// In the name on the first page, in the middle of the computers after.
    private func xSpot(_ name: Double, _ middle: CGPoint) -> CGPoint {
        let p = LetterX.place, art = LetterX.art
        return page == .hello ? .init(x: middle.x + name * (p.midX / art.width - 0.5), y: middle.y + name * (p.midY - art.height / 2) / art.width) : middle
    }
    private func letter(_ side: Double, _ name: Double) -> some View {
        let p = LetterX.place, w = page == .hello ? name * p.width / LetterX.art.width : side * 0.42
        return ZStack {
            if busy, page == .connect { DotMark(size: side * 0.44, form: .connecting).transition(change) }
            else { LetterX(drawn: drawn, isLit: page == .hello ? drawn == 1 : joined).transition(.opacity) }
        }
        .frame(width: w, height: w * p.height / p.width)
        .scaleEffect(page == .ready ? 0.3 : 1).opacity(page == .ready ? 0 : 1)
    }
}

/// The light of Conterm's welcome, in white and silver on black, and graphite
/// on white. The one place here where anything fades into something else.
struct Aurora: View {
    let page: Welcome.Page
    /// Still where it is only a ground for something else.
    var moves = true
    var spread = 1.0, strength = 1.0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still

    private struct Field { var x, y, size, light: Double }
    /// Always five, so that each has somewhere to go on the next page.
    private static func fields(_ p: Welcome.Page) -> [Field] {
        func f(_ a: [(Double, Double, Double, Double)]) -> [Field] { a.map { .init(x: $0.0, y: $0.1, size: $0.2, light: $0.3) } }
        return switch p {
        case .hello: f([(0.12, 0.16, 0.85, 0.50), (0.80, 0.24, 0.95, 0.62), (1.02, 0.66, 0.70, 0.30), (0.40, 0.98, 0.80, 0.34), (-0.05, 0.62, 0.65, 0.26)])
        case .connect: f([(0.50, 0.27, 0.90, 0.58), (1.05, 0.10, 0.80, 0.40), (0.92, 0.88, 0.75, 0.36), (0.05, 0.94, 0.70, 0.30), (-0.05, 0.30, 0.60, 0.28)])
        case .machines: f([(0.08, 0.08, 0.90, 0.52), (0.72, 0.32, 0.80, 0.46), (1.05, 0.72, 0.85, 0.38), (0.22, 1.02, 0.75, 0.36), (-0.08, 0.55, 0.60, 0.24)])
        case .ready: f([(0.50, 0.22, 1.05, 0.66), (0.98, 0.45, 0.65, 0.30), (0.75, 1.02, 0.85, 0.40), (0.15, 0.96, 0.75, 0.38), (0.02, 0.38, 0.65, 0.30)])
        }
    }

    var body: some View {
        GeometryReader { g in
            let side = max(g.size.width, g.size.height), dark = scheme == .dark, fields = Self.fields(page)
            Loop(rate: moves ? 60 : 0.01) { time in
                let t = moves ? time : 0
                ZStack {
                    ForEach(fields.indices, id: \.self) { i in
                        let f = fields[i], n = Double(i)
                        let x = 0.5 + (f.x - 0.5) * spread + sin(t * 0.19 + n * 1.7) * 0.07, y = 0.5 + (f.y - 0.5) * spread + cos(t * 0.16 + n * 2.3) * 0.05
                        Circle().fill(Self.soft(dark ? .white : .black, f.light * (dark ? 0.62 : 0.30), side * f.size / 2))
                            .frame(width: side * f.size, height: side * f.size)
                            .position(x: g.size.width * x, y: g.size.height * y)
                            .animation(still ? .easeInOut(duration: 0.4) : .spring(duration: 1.3 + 0.12 * n, bounce: 0.08), value: page)
                    }
                }
            }
            .opacity(strength)
            .animation(still ? .easeInOut(duration: 0.4) : .smooth(duration: 1.1), value: spread)
            .animation(.smooth(duration: 0.9), value: strength)
        }
    }
    /// As a blurred disc would look, without the cost of blurring the screen.
    private static func soft(_ c: Color, _ light: Double, _ radius: Double) -> RadialGradient {
        let stops = (0...10).map { i in let r = Double(i) / 10; return Gradient.Stop(color: c.opacity(light * (exp(-4.2 * r * r) - exp(-4.2)) / (1 - exp(-4.2))), location: r) }
        return RadialGradient(stops: stops, center: .center, startRadius: 0, endRadius: radius)
    }
}

/// The user's computers around the X: lights far off, then lit and linked.
struct Links: View, @preconcurrency Animatable {
    var joined: Double
    let count: Int
    var animatableData: Double { get { joined } set { joined = newValue } }

    var body: some View {
        Loop(rate: 60, still: 2) { t in
            Canvas { c, s in
                let o = CGPoint(x: s.width / 2, y: s.height / 2), clear = s.height * 0.27
                let computer = c.resolve(Image(systemName: "desktopcomputer"))
                for i in 0..<count {
                    let n = Double(i), turn = n / Double(count) * 2 * .pi - .pi * 0.72 + sin(t * 0.21 + n) * 0.07
                    let far = 0.43 + sin(t * 0.5 + n * 1.7) * 0.012
                    let p = CGPoint(x: o.x + cos(turn) * s.width * far, y: o.y + sin(turn) * s.height * far)
                    // One after the other.
                    let mine = min(1, max(0, joined * 1.8 - n / Double(count) * 0.8))
                    let there = min(1, max(0, (mine - 0.75) * 4)), r = 6.5 + 14.5 * there, long = hypot(p.x - o.x, p.y - o.y)
                    if mine > 0 {
                        let from = clear / long, to = 1 - (r + 5) / long
                        let at = { (u: Double) in CGPoint(x: o.x + (p.x - o.x) * u, y: o.y + (p.y - o.y) * u) }
                        var line = Path(); line.move(to: at(from)); line.addLine(to: at(from + (to - from) * mine))
                        c.stroke(line, with: .style(.primary.opacity(0.75)), style: .init(lineWidth: 2, lineCap: .round))
                        if mine == 1 {
                            let q = at(from + (to - from) * (t * 0.5 + n * 0.37).truncatingRemainder(dividingBy: 1))
                            c.fill(Path(ellipseIn: .init(x: q.x - 3, y: q.y - 3, width: 6, height: 6)), with: .style(.primary))
                        }
                    }
                    c.fill(Path(ellipseIn: .init(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .style(.primary.opacity(0.85 + 0.15 * there)))
                    if there > 0 {
                        var k = c; k.opacity = there
                        var m = computer; m.shading = .color(Color(uiColor: .terminal))
                        let w = r * 1.1, h = w * m.size.height / m.size.width
                        k.draw(m, in: .init(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h))
                    }
                }
            }
        }
    }
}

/// The one thing to do: white on black, black on white.
struct Inked: ButtonStyle {
    var wide = true
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.weight(.semibold)).foregroundStyle(Color(uiColor: .terminal))
            .padding(.horizontal, 24).frame(maxWidth: wide ? .infinity : nil).frame(height: 52)
            .background(.primary, in: .capsule).contentShape(.capsule)
            .opacity(enabled ? 1 : 0.35)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.3), value: configuration.isPressed)
    }
}
