import SwiftUI
import UIKit

/// Something runs, shown by a figure of dots that never stops.
///
/// Every frame is drawn once and shared, and the layer plays them, so what goes
/// on for hours costs the app nothing per frame.
struct DotMotion: View {
    let figure: DotFigure
    var size: CGFloat = 18
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    init(_ figure: DotFigure, size: CGFloat = 18) { self.figure = figure; self.size = size }
    var body: some View {
        Player(look: .init(figure: figure, size: size, scale: scale, dark: scheme == .dark), plays: !still && !lowPower)
            .frame(width: size, height: size)
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
            .accessibilityHidden(true)
    }
    struct Look: Hashable {
        let figure: DotFigure
        let size, scale: CGFloat
        let dark: Bool
    }
    private struct Player: UIViewRepresentable {
        let look: Look
        let plays: Bool
        func makeUIView(context: Context) -> PlayerView { PlayerView() }
        func updateUIView(_ view: PlayerView, context: Context) { view.show(look, plays: plays) }
    }
    private final class PlayerView: UIView {
        private var shown: (Look, Bool)?
        // Touches reach what is behind, so a figure over a button never eats them.
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
        func show(_ look: Look, plays: Bool) {
            guard shown.map({ $0 != (look, plays) }) ?? true else { return }
            shown = (look, plays)
            let frames = DotMotion.frames(look)
            layer.contentsScale = look.scale
            layer.contents = frames.first
            layer.removeAnimation(forKey: "play")
            guard plays, frames.count > 1 else { return }
            let play = CAKeyframeAnimation(keyPath: "contents")
            play.values = frames
            play.calculationMode = .discrete
            play.duration = look.figure.period
            play.repeatCount = .infinity
            play.isRemovedOnCompletion = false
            layer.add(play, forKey: "play")
        }
    }
    // MARK: - Frames
    /// Slow enough for the compositor to rest between, and smooth at this size.
    private static let rate = 30.0
    @MainActor private static var drawn: [Look: [CGImage]] = [:]
    @MainActor private static func frames(_ look: Look) -> [CGImage] {
        if let frames = drawn[look] { return frames }
        let count = Int(look.figure.period * rate), side = Int((look.size * look.scale).rounded())
        let spots = (0..<count).map { look.figure.spots(at: Double($0) / Double(count)) }
        // Of all of them, or the figure would swell and shrink with its dots.
        let widest = spots.joined().map(\.size).max() ?? 0
        let frames = spots.compactMap { draw($0, side, widest, look.dark) }
        drawn[look] = frames
        return frames
    }
    private static func draw(_ spots: [DotFigure.Spot], _ side: Int, _ widest: CGFloat, _ dark: Bool) -> CGImage? {
        guard side > 0, let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let whole = CGFloat(side), reach = whole * (1 - widest) / 2
        for spot in spots {
            let d = whole * spot.size
            c.setFillColor(gray: dark ? 1 : 0, alpha: spot.light)
            let place = CGRect(x: whole / 2 + spot.x * reach - d / 2, y: whole / 2 + spot.y * reach - d / 2, width: d, height: d)
            if spot.isSquare { c.addPath(CGPath(roundedRect: place, cornerWidth: d * 0.28, cornerHeight: d * 0.28, transform: nil)); c.fillPath() }
            else { c.fillEllipse(in: place) }
        }
        return c.makeImage()
    }
}
