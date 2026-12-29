import SwiftUI

/// While a terminal is on its way: the X, whose dots become its first lines.
/// One view from the first word with the machine until then, so that nothing
/// begins anew in between.
struct Opening: View {
    /// Nil until the session says which terminals it has.
    let model: PaneModel?
    let machine: MachineModel
    let retry: () -> Void
    @State private var gone: Bool
    @State private var flown: Bool
    /// Something that is there at once is not announced.
    @State private var isShown = false
    @State private var isSlow = false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme

    init(model: PaneModel?, machine: MachineModel, retry: @escaping () -> Void) {
        self.model = model; self.machine = machine; self.retry = retry
        // One that was open before is there at once, and stays while it
        // reconnects; the pill tells of that.
        _gone = State(initialValue: model?.drawn == true); _flown = State(initialValue: model?.drawn == true)
    }

    private var form: DotMark.Form {
        switch model?.state { case .live, .ended: .connected; case .lost: .lost; case .connecting, nil: .connecting }
    }
    private func feel(_ was: DotMark.Form, _ now: DotMark.Form) -> SensoryFeedback? {
        // Only a wait has an end worth feeling.
        switch now { case .connected: isShown ? .success : nil; case .lost: .error; default: nil }
    }

    var body: some View {
        GeometryReader { g in
            let whole = CGSize(width: g.size.width, height: g.size.height), middle = CGPoint(x: whole.width / 2, y: whole.height * 0.42)
            ZStack {
                Color(uiColor: .terminal).opacity(gone ? 0 : 1)
                if !flown {
                    Group {
                        // Red while the machine doesn't answer, a soft light the
                        // way the news glow is, where its first lines would come.
                        halo(form == .lost ? .alarm : (scheme == .dark ? .white : .black), base: form == .lost ? 0.17 : (scheme == .dark ? 0.13 : 0.07))
                            .position(middle).opacity(form == .connecting || form == .lost ? 1 : 0).animation(.smooth(duration: 0.6), value: form)
                        DotFieldView(form: form, side: 132, middle: middle, landing: Self.lines(in: whole))
                        words.frame(maxWidth: 320).position(x: middle.x, y: middle.y + 172).opacity(form == .connected ? 0 : 1)
                    }
                    .opacity(isShown ? 1 : 0)
                }
            }
        }
        .animation(.smooth(duration: 0.25), value: form)
        // What comes through the dots can be touched at once.
        .allowsHitTesting(form != .connected && !gone)
        .accessibilityHidden(form == .connected)
        .task {
            guard !flown else { return }
            try? await Task.sleep(for: .seconds(0.2))
            guard !Task.isCancelled, form != .connected else { return }
            withAnimation(.smooth(duration: 0.4)) { isShown = true }
        }
        .task(id: form) {
            isSlow = false
            guard form == .connecting, !flown else { return }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { isSlow = true }
        }
        .task(id: form) {
            guard form == .connected, !flown else { return }
            // The dots take their time only if they were there to be seen.
            if isShown, !still { try? await Task.sleep(for: .seconds(0.38)) }
            withAnimation(.smooth(duration: isShown ? 0.35 : 0.18)) { gone = true }
            try? await Task.sleep(for: .seconds(0.5))
            flown = true
        }
        .sensoryFeedback(trigger: form, feel)
    }

    /// The dots give a little light.
    private func halo(_ c: Color, base: Double) -> some View {
        Circle().fill(RadialGradient(stops: (0...10).map { i in
            let r = Double(i) / 10
            return .init(color: c.opacity(base * Aurora.fall(r)), location: r)
        }, center: .center, startRadius: 0, endRadius: 210))
        .frame(width: 420, height: 420).allowsHitTesting(false).accessibilityHidden(true)
    }

    private var words: some View {
        VStack(spacing: 6) {
            if case .lost(let why) = model?.state {
                title(Text("Can’t Connect"))
                Text(why).font(.subheadline).foregroundStyle(Color.detail)
                Button("Try Again", action: retry).buttonStyle(Inked(wide: false)).padding(.top, 14)
            } else {
                title(Text(verbatim: machine.machine.name))
                Text(step).font(.subheadline).foregroundStyle(Color.detail).contentTransition(still ? .identity : .opacity)
                if isSlow {
                    Button("Try Again") { isSlow = false; retry() }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.text).padding(.horizontal, 18).frame(minHeight: 44)
                        .buttonStyle(Pressed()).glassEffect(.regular.interactive(), in: .capsule).padding(.top, 14)
                        .transition(still ? .opacity : .opacity.combined(with: .offset(y: 8)))
                }
            }
        }
        .multilineTextAlignment(.center).frame(height: 190, alignment: .top)
        .animation(Motion.unless(still), value: step).animation(Motion.unless(still), value: isSlow)
        .accessibilityElement(children: .contain)
    }
    private func title(_ s: Text) -> some View { s.font(.title3.weight(.semibold)).foregroundStyle(Color.text).lineLimit(2) }

    private var step: String {
        if isSlow { return String(localized: "This takes longer than usual") }
        if machine.state != .ready { return String(localized: "Connecting") }
        return model == nil ? String(localized: "Opening the session") : String(localized: "Opening the terminal")
    }

    /// Places along lines of uneven length, as output has them.
    private static func lines(in s: CGSize) -> [CGPoint] {
        let lengths = [0.5, 0.0, 0.72, 0.86, 0.0, 0.42, 0.3, 0.64, 0.76, 0.2]
        return (0..<320).map { i in
            let row = (i * 7) % lengths.count, long = max(0.1, lengths[row]), u = (Double(i) * 0.618034).truncatingRemainder(dividingBy: 1)
            return .init(x: 14 + u * long * min(s.width - 28, 520), y: 64 + Double(row) * 16)
        }
    }
}
