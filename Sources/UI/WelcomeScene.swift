import SwiftUI

/// Where the parts of a welcome page are. They keep their places from page to
/// page; only what is in them changes.
struct WelcomePlan {
    /// The middle and the size of what the thread draws.
    let mark: CGPoint, side: Double
    /// Where the words begin, below the top of the safe area.
    let words: Double
    /// The column of words and buttons.
    let column: Double
    /// How high the name is: as wide as there is room for.
    let name: Double
    /// The middle of the name, a little lower than that of a picture.
    let title: CGPoint
    /// Where the thread can go.
    let thread: Filament.Place
    /// On a phone on its side the thread is on the left, the words on the right.
    let isWide: Bool

    /// `isAlone`: the name in the middle of the screen, with no words.
    init(_ size: CGSize, safe: EdgeInsets, isAlone: Bool = false) {
        let height = size.height - safe.top - safe.bottom
        isWide = !isAlone && height < 480 && size.width > height
        if isWide {
            side = min(height * 0.6, 220)
            mark = .init(x: safe.leading + (size.width - safe.leading - safe.trailing) * 0.25, y: safe.top + height * 0.5)
            // Below the button in that corner.
            words = 60
            column = min(420, (size.width - safe.leading - safe.trailing) * 0.5 - Grid.margin)
        } else {
            side = min(size.width * 0.52, height * 0.25, 250)
            mark = .init(x: size.width / 2, y: isAlone ? size.height * 0.45 : safe.top + 56 + (height * 0.42 - 56) / 2)
            words = (height * 0.42 / 8).rounded() * 8
            column = min(420, size.width - 2 * Grid.margin)
        }
        title = .init(x: mark.x, y: mark.y + (isWide ? -10 : side * 0.12))
        let name = min(isWide ? column * 0.8 : column, 340) * Wordmark.art.height / Wordmark.art.width
        self.name = name
        thread = .init(left: 0, right: isWide ? size.width * 0.52 : size.width, middle: mark, side: side, name: title.y + name / 2 + (isWide ? 26 : 34))
    }
}

/// The one space all pages of the welcome are in: soft light that finds a new
/// order on every page, and the thread between this device and the computers.
struct WelcomeScene: View {
    let page: Welcome.Page
    let form: Filament.Form
    let isBack: Bool
    let plan: WelcomePlan
    /// The light runs off the screen, and the app is behind it.
    let leaving: Bool
    var entrance = 1.2
    /// What the camera reads. Nil where it isn't allowed.
    var read: ((String) -> Void)?
    @State private var here = false
    @State private var isFramed = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            Aurora(page: page, spread: leaving ? 2.4 : here ? 1 : 0.35, strength: here && !leaving ? 1 : 0)
            Group {
                FilamentView(form: form, place: plan.thread, isBack: isBack, entrance: entrance)
                    // On its side the words are where it would go on.
                    .mask { LinearGradient(stops: [.init(color: .black, location: plan.isWide ? 0.40 : 1), .init(color: .clear, location: plan.isWide ? 0.52 : 1)], startPoint: .leading, endPoint: .trailing) }
                if page == .hello {
                    Wordmark(height: plan.name)
                        .mask { Laid(done: here || still ? 1 : 0) }
                        .animation(.easeInOut(duration: entrance).delay(0.15), value: here)
                        .position(plan.title)
                        .transition(still ? .opacity : .modifier(active: Away(isAway: true), identity: Away(isAway: false)))
                }
                if isFramed, let read {
                    camera(read).frame(width: plan.thread.frame, height: plan.thread.frame)
                        .clipShape(.rect(cornerRadius: plan.thread.frame * Filament.Place.corner, style: .continuous))
                        .transition(still ? .opacity : .modifier(active: Away(isAway: true), identity: Away(isAway: false)))
                        .position(plan.mark)
                }
            }
            .opacity(leaving ? 0 : 1).scaleEffect(leaving && !still ? 1.25 : 1)
        }
        .background(Color(uiColor: .terminal).opacity(leaving ? 0 : 1))
        .onAppear { here = true }
        .task(id: form == .frame && read != nil) {
            // The thread is around it first.
            let on = form == .frame && read != nil
            if on, !still { try? await Task.sleep(for: .seconds(0.45)) }
            if !Task.isCancelled { withAnimation(.smooth(duration: on ? 0.5 : 0.25)) { isFramed = on } }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private func camera(_ read: @escaping (String) -> Void) -> some View {
        #if DEBUG
        if Staging.isStaged { Color.black } else { Camera(found: read) }
        #else
        Camera(found: read)
        #endif
    }
}

/// While the app opens: the name is laid down with its thread, and the app is
/// behind it. It hides nothing that isn't loading anyway, and a touch ends it.
struct Splash: View {
    let done: () -> Void
    @State private var leaving = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        GeometryReader { g in
            let safe = g.safeAreaInsets
            WelcomeScene(page: .hello, form: .name, isBack: false,
                         plan: .init(.init(width: g.size.width + safe.leading + safe.trailing, height: g.size.height + safe.top + safe.bottom), safe: safe, isAlone: true),
                         leaving: leaving, entrance: 0.7)
                .ignoresSafeArea()
        }
        .contentShape(.rect).onTapGesture(perform: leave)
        .task {
            do { try await Task.sleep(for: .seconds(still ? 0.6 : 1.25)) } catch { return }
            leave()
        }
    }
    private func leave() {
        guard !leaving else { return }
        withAnimation(.smooth(duration: still ? 0.25 : 0.45)) { leaving = true } completion: { done() }
    }
}

/// Smaller, out of focus and gone.
struct Away: ViewModifier {
    let isAway: Bool
    func body(content: Content) -> some View { content.opacity(isAway ? 0 : 1).blur(radius: isAway ? 10 : 0).scaleEffect(isAway ? 0.94 : 1) }
}

/// Uncovers the name from its first letter on, with the thread under it.
private struct Laid: View, @preconcurrency Animatable {
    var done: Double
    var animatableData: Double { get { done } set { done = newValue } }
    var body: some View {
        let edge = done * 1.3
        LinearGradient(stops: [.init(color: .black, location: min(1, max(0, edge - 0.3))), .init(color: .black.opacity(done >= 1 ? 1 : 0), location: min(1, edge))], startPoint: .leading, endPoint: .trailing)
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
