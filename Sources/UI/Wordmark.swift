import SwiftUI

/// The name as artwork. Now and then violet is drawn through the thin stroke
/// of its X and leaves again.
struct Wordmark: View {
    var height: CGFloat = 56
    /// Nil lets the violet come and go by itself.
    var isLit: Bool?
    var body: some View {
        ZStack {
            LetterX(from: .name, isLit: isLit)
            Image("Wordmark").resizable().foregroundStyle(.primary)
        }
        .frame(width: height * LetterX.art.width / LetterX.art.height, height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Conterm X").accessibilityAddTraits(.isImage)
    }
}

/// The X of the wordmark, in the place it has in the name or cut out alone.
struct LetterX: View {
    enum Crop { case name, alone }
    /// The size of the artwork, and where the X is in it.
    static let art = CGSize(width: 1190, height: 380), place = CGRect(x: 836, y: 8, width: 344, height: 364)

    var from = Crop.alone
    /// 0…1, from nothing to the whole letter.
    var drawn = 1.0
    /// Nil lets the violet come and go by itself.
    var isLit: Bool?
    /// 0 is unlit, 1 lit, 2 unlit again: it leaves the way it came.
    @State private var flow = 0.0
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { g in
            let r = from == .name ? CGRect(origin: .zero, size: Self.art) : Self.place
            let k = g.size.width / r.width
            ZStack {
                Image("WordmarkX").resizable().mask { Front(at: drawn, fromTop: true).blur(radius: drawn < 1 ? 6 : 0) }
                Image("WordmarkLit").resizable().mask { Front(at: flow, fromTop: false).blur(radius: flow == 1 ? 0 : 3) }
            }
            .frame(width: Self.art.width * k, height: Self.art.height * k)
            .offset(x: -r.minX * k, y: -r.minY * k)
        }
        .task(id: "\(still) \(isLit.map(String.init) ?? "")") {
            if let isLit { withAnimation(still ? .easeInOut(duration: 0.3) : .easeInOut(duration: 0.9)) { flow = isLit ? 1 : 0 }; return }
            guard !still else { return }
            var wait = 0.6
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(wait))
                    withAnimation(.easeInOut(duration: 1.0)) { flow = 1 }
                    try await Task.sleep(for: .seconds(2.6))
                    withAnimation(.easeInOut(duration: 1.6)) { flow = 2 }
                    try await Task.sleep(for: .seconds(1.7))
                } catch { return }
                flow = 0
                wait = .random(in: 8...16)
            }
        }
    }

    /// What lies behind a slanting front: up to 1 it moves in, up to 2 out.
    private struct Front: Shape {
        var at: Double
        let fromTop: Bool
        var animatableData: Double { get { at } set { at = newValue } }
        func path(in r: CGRect) -> Path {
            let lean = r.height * 0.3, long = r.height + 2 * lean
            let head = min(1, at) * long - lean, tail = max(0, at - 1) * long - lean
            guard head > tail else { return Path() }
            let y = { (v: Double) in fromTop ? v : r.height - v }
            var p = Path()
            // The slant spans the X, so its ends lie well outside the art.
            let a = r.width * 0.70, b = r.width, s = fromTop ? 1.0 : -1.0
            p.addLines([.init(x: a, y: y(head) + s * lean), .init(x: b, y: y(head) - s * lean), .init(x: b, y: y(tail) - s * lean), .init(x: a, y: y(tail) + s * lean)])
            p.closeSubpath()
            return p
        }
    }
}
