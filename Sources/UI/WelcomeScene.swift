import SwiftUI

/// Where the parts of a welcome page are. They keep their places from page to
/// page; only what is in them changes.
struct WelcomePlan {
    /// The middle and the size of the X.
    let mark: CGPoint, side: Double
    /// Where the words begin, below the top of the safe area.
    let words: Double
    /// The column of words and buttons.
    let column: Double
    /// On a phone on its side the X is on the left, the words on the right.
    let isWide: Bool

    init(_ size: CGSize, safe: EdgeInsets) {
        let height = size.height - safe.top - safe.bottom
        isWide = height < 480 && size.width > height
        if isWide {
            side = min(height * 0.6, 220)
            mark = .init(x: safe.leading + (size.width - safe.leading - safe.trailing) * 0.25, y: safe.top + height * 0.5)
            words = 24
            column = min(420, (size.width - safe.leading - safe.trailing) * 0.5 - Grid.margin)
        } else {
            side = min(size.width * 0.52, height * 0.25, 250)
            mark = .init(x: size.width / 2, y: safe.top + 56 + (height * 0.42 - 56) / 2)
            words = (height * 0.42 / 8).rounded() * 8
            column = min(420, size.width - 2 * Grid.margin)
        }
    }
}

/// The one space all pages of the welcome are in: soft light that finds a new
/// order on every page, and the X, which is in dots while something loads.
struct WelcomeScene: View {
    let page: Welcome.Page
    let isLoading: Bool
    let plan: WelcomePlan
    /// The light runs off the screen, and the app is behind it.
    let leaving: Bool
    @State private var here = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            Aurora(page: page, spread: leaving ? 2.4 : here ? 1 : 0.35, strength: here && !leaving ? 1 : 0)
            ZStack {
                if isLoading { DotFieldView(form: .connecting, side: plan.side, middle: plan.mark).transition(.opacity) }
                else { LetterX(height: plan.side * 0.86).position(plan.mark).transition(.opacity) }
            }
            .animation(.smooth(duration: 0.35), value: isLoading)
                .scaleEffect(leaving && !still ? 1.5 : here || still ? 1 : 0.7, anchor: .center)
                .opacity(here && !leaving ? 1 : 0)
                .animation(still ? .easeInOut(duration: 0.3) : .spring(duration: 0.8, bounce: 0.2), value: here)
        }
        .background(Color(uiColor: .terminal).opacity(leaving ? 0 : 1))
        .onAppear { here = true }
        .accessibilityHidden(true)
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
