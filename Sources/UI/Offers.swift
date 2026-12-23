import QuickLook
import SwiftUI

/// What the machines want the user to see, over whatever is on the screen.
struct Offers: View {
    let fleet: Fleet
    @State private var shown: URL?
    @Environment(\.accessibilityReduceMotion) private var still

    private var all: [Offer] { fleet.machines.flatMap(\.offers) }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 8) {
                ForEach(all) { o in
                    OfferCard(offer: o, machine: fleet.machines.count > 1 ? o.machine.machine.name : nil, show: { shown = $0 }) { o.machine.decline(o) }
                        .transition(still ? .opacity : .move(edge: .top).combined(with: .opacity))
                }
            }
        }
        .frame(maxWidth: 420)
        .padding(.horizontal, 12)
        .animation(still ? .easeInOut(duration: 0.2) : .spring(duration: 0.4, bounce: 0.15), value: all.map(\.id))
        .sensoryFeedback(.impact(weight: .medium), trigger: all.count) { $1 > $0 }
        .onChange(of: all.map(\.id)) { was, now in
            guard now.count > was.count, let o = all.last else { return }
            AccessibilityNotification.Announcement(String(localized: "\(o.title) can be opened")).post()
        }
        // Its share button saves to Photos and Files.
        .quickLookPreview($shown)
    }
}

private struct OfferCard: View {
    let offer: Offer
    let machine: String?
    let show: (URL) -> Void
    let close: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: Grid.gap) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).frame(width: Grid.icon, height: Grid.icon)
            VStack(alignment: .leading, spacing: 1) {
                Text(offer.title).font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(2).monospacedDigit()
            }
            Spacer(minLength: 0)
            action.buttonStyle(Small())
            Button(action: close) { Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).frame(width: 36, height: 44).contentShape(.rect) }
                .buttonStyle(Pressed()).accessibilityLabel("Dismiss")
        }
        .padding(.leading, Grid.pad).padding(.trailing, 6).padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
        // Fetched by a touch, it is shown by the same touch.
        .onChange(of: offer.state) { _, now in if case .here(let u) = now { show(u) } }
    }

    @ViewBuilder private var action: some View {
        switch (offer.what, offer.state) {
        case (.page(let u), _): Button("Open") { openURL(u); close() }
        case (.local(let u), _): Button("Copy") { UIPasteboard.general.url = u; close() }
        case (.file, .offered): Button("Download") { offer.fetch() }
        case (.file, .loading): Button("Stop") { offer.stop() }
        case (.file, .here(let u)): Button("Show") { show(u) }
        case (.file, .failed): Button("Try Again") { offer.fetch() }
        }
    }

    private var detail: String {
        let size = offer.bytes.map { $0.formatted(.byteCount(style: .file)) }
        switch offer.what {
        case .page(let u): return u.absoluteString
        case .local: return String(localized: "Opens only on the computer")
        case .file:
            switch offer.state {
            case .loading(let p) where offer.bytes != nil: return p.formatted(.percent.precision(.fractionLength(0))) + " · " + (size ?? "")
            case .loading: return String(localized: "Downloading")
            case .failed(let why): return why
            case .offered, .here: return [size, machine].compactMap { $0 }.joined(separator: " · ")
            }
        }
    }

    private var symbol: String {
        guard case .file(let p) = offer.what else { return "safari" }
        return FileSymbol.of(p)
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
