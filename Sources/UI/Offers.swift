import QuickLook
import SwiftUI

/// What the machines want the user to see, and what is on its way, over
/// whatever is on the screen. One card at a time, the others behind it.
struct Offers: View {
    let fleet: Fleet
    @State private var transfers = Transfers.shared
    @State private var shown: URL?
    @Environment(\.accessibilityReduceMotion) private var still

    private enum Front: Identifiable {
        case page(Offer, MachineModel), file(Transfer)
        var id: UUID { switch self { case .page(let o, _): o.id; case .file(let t): t.id } }
    }
    private var pages: [(Offer, MachineModel)] { fleet.machines.flatMap { m in m.offers.map { ($0, m) } } }
    private var front: Front? { pages.last.map { .page($0.0, $0.1) } ?? transfers.front.map { .file($0) } }
    private var behind: Int { max(0, pages.count + transfers.shown.count - 1) }

    var body: some View {
        ZStack(alignment: .top) {
            if let front {
                Group {
                    switch front {
                    case .page(let o, let m): PageCard(offer: o, close: { m.decline(o) })
                    case .file(let t): TransferCard(transfer: t, show: { shown = $0 }, close: { transfers.dismiss(t) })
                    }
                }
                .modifier(Stacked(behind: min(2, behind)))
                .id(front.id)
                .transition(still ? .opacity : .asymmetric(insertion: .offset(y: -90).combined(with: .scale(scale: 0.86, anchor: .top)).combined(with: .opacity),
                                                           removal: .offset(y: -110).combined(with: .scale(scale: 0.92, anchor: .top)).combined(with: .opacity)))
            }
        }
        .frame(maxWidth: 420)
        .padding(.horizontal, 12)
        .animation(still ? .easeInOut(duration: 0.2) : Motion.move, value: front?.id)
        .animation(still ? nil : Motion.move, value: behind)
        .sensoryFeedback(.impact(weight: .medium), trigger: front?.id) { $1 != nil && $1 != $0 }
        .onChange(of: front?.id) { _, now in
            guard now != nil, let front else { return }
            let name = switch front { case .page(let o, _): PageCard.title(o); case .file(let t): t.name }
            AccessibilityNotification.Announcement(name).post()
        }
        // Its share button saves to Photos and Files.
        .quickLookPreview($shown)
        .sheet(isPresented: $transfers.isOpen) {
            NavigationStack {
                TransferList(transfers: transfers)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { transfers.isOpen = false } } }
            }
        }
        #if DEBUG
        .task {
            for await step in Staging.steps() {
                switch step {
                case "transfers": transfers.isOpen.toggle()
                case "pause": transfers.front.map(transfers.pause)
                case "fetch": transfers.front.map(transfers.start)
                case "dismiss": transfers.front.map(transfers.dismiss)
                default: break
                }
            }
        }
        #endif
    }
}

/// The edges of the cards under the front one.
private struct Stacked: ViewModifier {
    let behind: Int
    func body(content: Content) -> some View {
        content.background {
            ForEach(0..<behind, id: \.self) { n in
                let d = CGFloat(n + 1)
                RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color(uiColor: .terminal).opacity(0.9))
                    .overlay { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.text.opacity(0.12), lineWidth: 0.5) }
                    .padding(.horizontal, 12 * d).offset(y: 7 * d).zIndex(-d)
                    .transition(.opacity)
            }
        }
    }
}

/// The pane of a card, dark or light enough to be read over any terminal. It
/// follows the finger, and goes when thrown up.
private struct Banner: ViewModifier {
    let close: () -> Void
    @State private var pull: CGFloat = 0
    @GestureState private var held = false
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        content
            .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 10)
            .contentShape(.rect(cornerRadius: 26, style: .continuous))
            .glassEffect(.regular.tint(Color(uiColor: .terminal).opacity(0.82)), in: .rect(cornerRadius: 26, style: .continuous))
            .modifier(Edged(shape: .rect(cornerRadius: 26, style: .continuous)))
            .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
            // Down it only gives a little.
            .offset(y: pull < 0 ? pull : pull * 0.18)
            .scaleEffect(still || pull >= 0 ? 1 : max(0.94, 1 + pull / 1200), anchor: .top)
            .opacity(pull < 0 ? max(0.3, 1 + pull / 140) : 1)
            .gesture(DragGesture(minimumDistance: 6)
                .updating($held) { _, h, _ in h = true }
                .onChanged { d in withAnimation(still ? nil : .interactiveSpring) { pull = d.translation.height } }
                .onEnded { d in if d.translation.height < -40 || d.predictedEndTranslation.height < -90 { close() } else { back() } })
            // A gesture that the system takes away ends without a word.
            .onChange(of: held) { _, h in if !h, pull > 0 { back() } }
            .accessibilityElement(children: .contain)
            .accessibilityAction(.escape, close)
    }
    private func back() { withAnimation(still ? .easeOut(duration: 0.15) : Motion.pop) { pull = 0 } }
}

private struct Dismiss: View {
    let close: () -> Void
    var body: some View {
        Button(action: close) { Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Color.detail).frame(width: 32, height: 44).contentShape(.rect) }
            .buttonStyle(Pressed(depth: 0.86)).accessibilityLabel("Dismiss")
    }
}

private struct PageCard: View {
    let offer: Offer
    let close: () -> Void
    @Environment(\.openURL) private var openURL

    static func title(_ o: Offer) -> String {
        switch o.what { case .page(let u), .local(let u): u.host() ?? u.absoluteString; case .file(let p): p }
    }

    var body: some View {
        HStack(spacing: Grid.gap) {
            Image(systemName: "safari").font(.system(size: 19, weight: .medium)).frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.title(offer)).font(.subheadline.weight(.semibold)).foregroundStyle(Color.text).lineLimit(1).truncationMode(.middle)
                Group { if case .page(let u) = offer.what { Text(u.absoluteString) } else { Text("Opens only on the computer") } }
                    .font(.footnote).foregroundStyle(Color.detail).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
            Group {
                switch offer.what {
                case .page(let u): Button("Open") { openURL(u); close() }
                case .local(let u): Button("Copy") { UIPasteboard.general.url = u; close() }
                case .file: EmptyView()
                }
            }
            .buttonStyle(Small())
            Dismiss(close: close)
        }
        .modifier(Banner(close: close))
    }
}

private struct TransferCard: View {
    let transfer: Transfer
    let show: (URL) -> Void
    let close: () -> Void
    @State private var transfers = Transfers.shared
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        HStack(spacing: Grid.gap) {
            Button { transfers.open() } label: {
                HStack(spacing: Grid.gap) {
                    TransferRing(transfer: transfer)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(transfer.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.text).lineLimit(1).truncationMode(.middle)
                        TransferDetail(transfer: transfer).font(.footnote)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityHint("Shows all transfers")
            TransferAction(transfer: transfer, isLabelled: true, show: show)
            Dismiss(close: close)
        }
        .modifier(Banner(close: close))
        .animation(still ? .easeInOut(duration: 0.2) : Motion.move, value: transfer.state)
        .sensoryFeedback(.success, trigger: transfer.state) { $1 == .done }
        .sensoryFeedback(.error, trigger: transfer.state) { if case .failed = $1 { true } else { false } }
        // It has said that it is there; the list keeps it.
        .task(id: transfer.state) {
            guard transfer.state == .done || transfer.state == .stopped, !UIAccessibility.isVoiceOverRunning else { return }
            try? await Task.sleep(for: .seconds(transfer.state == .done ? 7 : 1.5))
            if !Task.isCancelled { close() }
        }
    }
}

enum FileSymbol {
    static func of(_ path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "gif", "heic", "webp", "svg", "tiff": return "photo"
        case "mp4", "mov", "m4v", "webm", "mkv": return "film"
        case "mp3", "wav", "m4a", "flac", "ogg": return "waveform"
        case "zip", "gz", "tgz", "tar", "xz", "7z": return "archivebox"
        case "pdf", "md", "txt", "doc", "docx", "rtf": return "doc.text"
        case "swift", "js", "ts", "tsx", "jsx", "py", "rb", "go", "rs", "c", "h", "cpp", "java", "kt", "sh", "html", "css", "json", "yml", "yaml", "toml", "xml": return "chevron.left.forwardslash.chevron.right"
        default: return "doc"
        }
    }
}
