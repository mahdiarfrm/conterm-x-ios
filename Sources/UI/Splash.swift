import SwiftUI

/// While the app opens: the name, whose X then becomes a window onto the app
/// that one goes through. It hides nothing that isn't loading anyway, and a
/// touch ends it.
struct Splash: View {
    let done: () -> Void
    @State private var isOpen = false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Layers(isOpen: isOpen, still: still, dark: scheme == .dark, done: done)
            .ignoresSafeArea()
            .contentShape(.rect).onTapGesture { isOpen = true }
            .accessibilityElement().accessibilityLabel("Conterm X")
            .task {
                do { try await Task.sleep(for: .seconds(still ? 0.6 : 0.95)) } catch { return }
                isOpen = true
            }
    }

    private struct Layers: UIViewRepresentable {
        let isOpen, still, dark: Bool
        let done: () -> Void
        func makeUIView(context: Context) -> SplashView { SplashView(dark: dark, still: still) }
        func updateUIView(_ v: SplashView, context: Context) {
            v.dark = dark
            if isOpen { v.open(done) }
        }
    }
}

/// Made of layers whose animations are handed over whole. The app starts and
/// connects meanwhile, and what is worked out frame by frame would wait for it.
final class SplashView: UIView {
    /// The app's own choice of light or dark comes a moment after the system's.
    var dark: Bool { didSet { if dark != oldValue { setNeedsLayout() } } }
    private let still: Bool
    private let ground = CALayer(), name = CALayer(), letters = CALayer(), x = CALayer()
    private let hole = CALayer(), shutter = CALayer()
    private var isLaid = false, isOpening = false
    private var waiting: (() -> Void)?

    /// Where the strokes of the X cross, in parts of the artwork: the point the
    /// eye goes to, and the only one that stays inside the letter all the way.
    private static let cross = CGPoint(x: 1010.0 / 1190, y: 0.5)
    /// Around the screen, for when it draws back.
    private static let spare = 1.2

    init(dark: Bool, still: Bool) {
        self.dark = dark; self.still = still
        super.init(frame: .zero)
        layer.addSublayer(ground); layer.addSublayer(name)
        name.addSublayer(letters); name.addSublayer(x)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private var art: CGSize {
        let width = min(bounds.width * 0.82, 440)
        return .init(width: width, height: width * Wordmark.art.height / Wordmark.art.width)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, !isOpening else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ground.frame = bounds
        ground.backgroundColor = UIColor(white: dark ? 0 : 0.965, alpha: 1).cgColor
        light()
        let size = art
        name.bounds = .init(origin: .zero, size: size)
        name.anchorPoint = Self.cross
        name.position = middle(aside: 0)
        for l in [letters, x] { l.frame = name.bounds }
        x.anchorPoint = Self.cross; x.position = .init(x: size.width * Self.cross.x, y: size.height * Self.cross.y)
        letters.contents = image("Wordmark").map { art in
            let whole = CGRect(origin: .zero, size: art.size)
            return UIGraphicsImageRenderer(size: art.size).image { c in
                (dark ? UIColor.white : .black).setFill(); c.fill(whole)
                art.draw(in: whole, blendMode: .destinationIn, alpha: 1)
            }.cgImage
        } ?? nil
        x.contents = image("WordmarkX")?.cgImage
        cut(size)
        CATransaction.commit()
        guard !isLaid else { return }
        isLaid = true
        if !still { arrive() }
        if let w = waiting { waiting = nil; open(w) }
    }

    private func image(_ n: String) -> UIImage? { UIImage(named: n, in: .main, compatibleWith: .init(userInterfaceStyle: dark ? .dark : .light)) }

    private func middle(aside: Double) -> CGPoint {
        .init(x: bounds.midX + (Self.cross.x - 0.5) * art.width + aside, y: bounds.midY)
    }

    /// The light behind every list, so that the two are one ground.
    private func light() {
        ground.sublayers?.forEach { $0.removeFromSuperlayer() }
        let side = max(bounds.width, bounds.height)
        for f in Aurora.ground {
            let g = CAGradientLayer()
            g.type = .radial
            g.bounds = .init(x: 0, y: 0, width: side * f.size, height: side * f.size)
            g.position = .init(x: bounds.width * f.x, y: bounds.height * f.y)
            g.startPoint = .init(x: 0.5, y: 0.5); g.endPoint = .init(x: 1, y: 1)
            let strength = f.light * (dark ? 0.62 * 0.34 : 0.30 * 0.5)
            g.colors = (0...10).map { UIColor(white: dark ? 1 : 0, alpha: strength * Aurora.fall(Double($0) / 10)).cgColor }
            ground.addSublayer(g)
        }
    }

    /// The window: a sheet that covers the screen, less the letter.
    private func cut(_ size: CGSize) {
        let sheet = CGSize(width: bounds.width * Self.spare, height: bounds.height * Self.spare)
        let format = UIGraphicsImageRendererFormat(); format.scale = sheet.width < 600 ? 3 : 2; format.opaque = false
        let letter = CGRect(x: (sheet.width - size.width) / 2, y: (sheet.height - size.height) / 2, width: size.width, height: size.height)
        let x = image("WordmarkX")
        hole.contents = UIGraphicsImageRenderer(size: sheet, format: format).image { c in
            UIColor.black.setFill(); c.fill(.init(origin: .zero, size: sheet))
            // The artwork lets light through; several of it don't.
            for _ in 0..<5 { x?.draw(in: letter, blendMode: .destinationOut, alpha: 1) }
        }.cgImage
        hole.bounds = .init(origin: .zero, size: sheet)
        hole.anchorPoint = .init(x: (letter.minX + Self.cross.x * size.width) / sheet.width, y: 0.5)
        hole.position = middle(aside: 0)
        shutter.frame = bounds; shutter.backgroundColor = UIColor.black.cgColor
    }

    private func arrive() {
        let now = CACurrentMediaTime()
        let edge = CAGradientLayer()
        edge.frame = letters.bounds
        edge.startPoint = .init(x: 0, y: 0.5); edge.endPoint = .init(x: 1, y: 0.5)
        edge.colors = [UIColor.black.cgColor, UIColor.clear.cgColor]
        edge.locations = [1, 1.3]
        letters.mask = edge
        let sweep = CABasicAnimation(keyPath: "locations")
        sweep.fromValue = [-0.3, 0]; sweep.duration = 0.6; sweep.timingFunction = .init(name: .easeOut)
        edge.add(sweep, forKey: nil)

        let grow = CASpringAnimation(perceptualDuration: 0.5, bounce: 0.2)
        grow.keyPath = "transform.scale"; grow.fromValue = 1.5; grow.toValue = 1
        grow.duration = grow.settlingDuration
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0; fade.duration = 0.25
        for a in [grow, fade] as [CAAnimation] { a.beginTime = now + 0.22; a.fillMode = .backwards; x.add(a, forKey: nil) }
    }

    /// Goes through the X, and says when it has.
    func open(_ done: @escaping () -> Void) {
        guard !isOpening else { return }
        guard isLaid else { waiting = done; return }
        isOpening = true
        isUserInteractionEnabled = false
        CATransaction.begin()
        CATransaction.setCompletionBlock(done)
        defer { CATransaction.commit() }
        guard !still else { return run(layer, "opacity", 0.3) { 1 - $0 } }
        let mask = CALayer(); mask.frame = bounds
        mask.addSublayer(hole); mask.addSublayer(shutter)
        ground.mask = mask
        let time = 0.72, way = UnitCurve.bezier(startControlPoint: .init(x: 0.4, y: 0), endControlPoint: .init(x: 0.7, y: 0.75))
        let shift = -(Self.cross.x - 0.5) * art.width
        for l in [hole, name] {
            // Even to the eye, which sees sizes by their ratio; it draws back a
            // little before it goes.
            run(l, "transform.scale", time) { let t = way.value(at: $0); return exp(4.6 * t) * (1 - 0.07 * sin(.pi * min(1, t / 0.3))) }
            // The crossing is right of the middle, and gets there on the way.
            run(l, "position.x", time) { self.middle(aside: shift * UnitCurve.easeInOut.value(at: min(1, way.value(at: $0) / 0.7))).x }
        }
        run(shutter, "opacity", time) { 1 - min(1, way.value(at: $0) / 0.18) }
        run(letters, "opacity", time) { 1 - min(1, way.value(at: $0) / 0.4) }
        run(x, "opacity", time) { 1 - min(1, way.value(at: $0) / 0.3) }
        // By then the window is as large as the screen, whatever its shape.
        run(ground, "opacity", time) { 1 - max(0, (way.value(at: $0) - 0.85) / 0.15) }
    }

    private func run(_ l: CALayer, _ key: String, _ time: Double, _ value: (Double) -> Double) {
        let a = CAKeyframeAnimation(keyPath: key)
        a.values = (0...60).map { value(Double($0) / 60) }
        a.duration = time; a.fillMode = .forwards; a.isRemovedOnCompletion = false
        l.add(a, forKey: key)
    }
}
