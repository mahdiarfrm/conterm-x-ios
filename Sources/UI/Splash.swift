import SwiftUI

/// While the app opens: the name, whose X then becomes a window onto the app
/// that one goes through. It hides nothing that isn't loading anyway, and a
/// touch ends it.
struct Splash: View {
    /// The window opens now, and the app may settle behind it.
    let opens: () -> Void
    let done: () -> Void
    @State private var here = false
    @State private var isOpen = false
    @Environment(\.accessibilityReduceMotion) private var still

    /// The app's part of the way, in the same time.
    static let through = Animation.timingCurve(0.45, 0, 0.35, 1, duration: 0.85)

    var body: some View {
        GeometryReader { g in
            let height = min(g.size.width * 0.82, 440) * Wordmark.art.height / Wordmark.art.width
            Color.clear.modifier(Passage(height: height, here: here, still: still, p: isOpen ? 1 : 0))
        }
        .ignoresSafeArea()
        .contentShape(.rect).onTapGesture(perform: open)
        .accessibilityElement().accessibilityLabel("Conterm X")
        .onAppear { here = true }
        .task {
            do { try await Task.sleep(for: .seconds(still ? 0.7 : 1.15)) } catch { return }
            open()
        }
    }
    private func open() {
        guard !isOpen else { return }
        opens()
        withAnimation(still ? .easeInOut(duration: 0.3) : .timingCurve(0.4, 0, 0.7, 0.75, duration: 0.8)) { isOpen = true } completion: { done() }
    }
}

private struct Passage: ViewModifier, @preconcurrency Animatable {
    let height: CGFloat
    let here: Bool
    let still: Bool
    var p: Double
    var animatableData: Double { get { p } set { p = newValue } }

    /// Where the strokes of the X cross, in parts of the artwork: the point the
    /// eye goes to, and the only one that stays inside the letter all the way.
    private static let cross = UnitPoint(x: 1010.0 / 1190, y: 0.5)

    func body(content: Content) -> some View {
        let width = height * Wordmark.art.width / Wordmark.art.height
        let t = still ? 0 : p
        // Even to the eye, which sees sizes by their ratio; it draws back a
        // little before it goes.
        let scale = exp(4.6 * t) * (1 - 0.07 * sin(.pi * min(1, t / 0.3)))
        // The crossing is right of the middle, and gets there on the way.
        let aside = -(Self.cross.x - 0.5) * width * UnitCurve.easeInOut.value(at: min(1, t / 0.7))
        ZStack {
            ZStack {
                Ground()
                if t > 0 {
                    // The artwork lets light through; several of it don't.
                    ForEach(0..<5, id: \.self) { _ in image("WordmarkX") }
                        .scaleEffect(scale, anchor: Self.cross).offset(x: aside)
                        .blendMode(.destinationOut)
                        .opacity(min(1, t / 0.18))
                }
            }
            .compositingGroup()
            ZStack {
                image("Wordmark").foregroundStyle(.primary)
                    .mask { Laid(done: here || still ? 1 : 0) }
                    .animation(.easeOut(duration: 0.7).delay(0.05), value: here)
                    .opacity(1 - min(1, t / 0.4))
                image("WordmarkX")
                    .scaleEffect(here || still ? 1 : 1.7, anchor: Self.cross).blur(radius: here || still ? 0 : 14).opacity(here || still ? 1 : 0)
                    .animation(.spring(duration: 0.6, bounce: 0.22).delay(0.35), value: here)
                    .opacity(1 - min(1, t / 0.3))
            }
            .scaleEffect(scale, anchor: Self.cross).offset(x: aside)
        }
        // By then the window is as large as the screen, whatever its shape.
        .opacity(still ? 1 - p : 1 - max(0, (t - 0.85) / 0.15))
    }
    private func image(_ n: String) -> some View {
        Image(n).resizable().frame(width: height * Wordmark.art.width / Wordmark.art.height, height: height)
    }
}
