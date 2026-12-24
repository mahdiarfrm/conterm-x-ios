import SwiftUI

/// A message written as text, with autocorrection and dictation, and sent in
/// one piece. It stays with its pane until then.
struct Composer: View {
    @Bindable var pane: PaneModel
    let glass: Namespace.ID
    @State private var height: CGFloat = 46

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            round("xmark", "Close") { pane.composing = false }.glassEffectID("start", in: glass)
            MessageField(text: $pane.draft, height: $height, send: send)
                .frame(height: height)
                .overlay(alignment: .leading) {
                    if pane.draft.isEmpty { Text("Message").foregroundStyle(Color.detail).padding(.leading, 18).allowsHitTesting(false).accessibilityHidden(true) }
                }
                .glassEffect(.regular, in: .rect(cornerRadius: 23)).glassEffectID("middle", in: glass)
            // An empty message takes the choice that is marked.
            round(pane.draft.isEmpty ? "return" : "arrow.up", pane.draft.isEmpty ? "Press Return" : "Send", send)
                .contentTransition(.symbolEffect(.replace)).moves(Motion.quick, with: pane.draft.isEmpty)
                .disabled(pane.state != .live).glassEffectID("end", in: glass)
        }
        // It grows over the terminal: a smaller one would be drawn anew over
        // there with every line.
        .frame(height: 46, alignment: .bottom)
    }

    private func round(_ symbol: String, _ label: LocalizedStringKey, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Image(systemName: symbol).font(.callout.weight(.semibold)).frame(width: 46, height: 46).contentShape(.circle) }
            .buttonStyle(KeyStyle()).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel(label)
    }
    private func send() { pane.sendDraft() }
}

/// SwiftUI's own field can't leave quotes and dashes as they are typed, and a
/// shell needs those.
private struct MessageField: UIViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    let send: () -> Void

    final class Field: UITextView {
        var send: () -> Void = {}
        override var keyCommands: [UIKeyCommand]? {
            [UIKeyCommand(title: String(localized: "Send"), action: #selector(sendNow), input: "\r", modifierFlags: .command)]
        }
        @objc private func sendNow() { send() }
        /// How high the text is depends on the width, which comes with the
        /// first layout.
        var onWidth: () -> Void = {}
        private var width: CGFloat = 0
        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.width != width { width = bounds.width; onWidth() }
        }
        override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { becomeFirstResponder() } }
    }

    func makeUIView(context: Context) -> Field {
        let v = Field()
        v.delegate = context.coordinator
        v.onWidth = { [weak v, weak c = context.coordinator] in if let v { c?.measure(v) } }
        v.backgroundColor = .clear
        v.font = .preferredFont(forTextStyle: .body); v.adjustsFontForContentSizeCategory = true
        v.textContainerInset = .init(top: 12, left: 13, bottom: 12, right: 13)
        v.smartQuotesType = .no; v.smartDashesType = .no; v.smartInsertDeleteType = .no
        v.autocapitalizationType = .none
        v.accessibilityLabel = String(localized: "Message")
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return v
    }
    func updateUIView(_ v: Field, context: Context) {
        context.coordinator.parent = self
        v.send = send
        if v.text != text { v.text = text }
        context.coordinator.measure(v)
    }
    func makeCoordinator() -> Coordinator { .init(parent: self) }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        var parent: MessageField
        init(parent: MessageField) { self.parent = parent }
        func textViewDidChange(_ v: UITextView) { parent.text = v.text; measure(v) }
        func measure(_ v: UITextView) {
            guard v.bounds.width > 0 else { return }
            let h = min(max(46, v.sizeThatFits(.init(width: v.bounds.width, height: .infinity)).height.rounded(.up)), 160)
            guard h != parent.height else { return }
            // Asked during an update of the view, which can't change it.
            Task { parent.height = h }
        }
    }
}
