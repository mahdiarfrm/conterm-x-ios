import QuickLook
import SwiftUI

/// A view of several parts, one below the other. A page, a file or the changes
/// of one fill the screen where they are all there is.
struct BlockParts: View {
    let machine: MachineModel
    let parts: [BlockView.Part], state: JSON
    var links = true
    let call: (BlockView.Call) -> Void
    let result: (BlockView.Call) async throws -> JSON
    /// The list of the block draws its rows, with all that can be done there.
    let row: (BlockView.Row) -> AnyView
    /// What is said about changes, by the row that they are of.
    let remarks: Remarks
    var of = ""

    var body: some View {
        if parts.count == 1, parts[0].kind == BlockView.Kind.page.rawValue, parts[0].height == nil {
            page(parts[0], margin: 16)
        } else if parts.count == 1, parts[0].kind == BlockView.Kind.file.rawValue, parts[0].height == nil {
            FilePart(machine: machine, part: parts[0])
        } else if parts.count == 1, parts[0].kind == BlockView.Kind.changes.rawValue {
            changes(parts[0], scrolls: true)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) { ForEach(Array(parts.enumerated()), id: \.offset) { _, p in part(p) } }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }
    private func changes(_ p: BlockView.Part, scrolls: Bool) -> some View {
        ChangesPart(part: p, row: of, remarks: remarks, press: { call($0.call) }, send: { c in (try? await result(c)) != nil }, scrolls: scrolls)
    }
    private func page(_ p: BlockView.Part, margin: Int) -> some View { PagePart(machine: machine, part: p, state: state, margin: margin, result: result) }

    @ViewBuilder private func part(_ p: BlockView.Part) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if p.title != nil || p.detail != nil, p.kind != BlockView.Kind.field.rawValue {
                HStack(spacing: 8) {
                    if let t = p.title { Text(t).font(.headline).foregroundStyle(Color.text).accessibilityAddTraits(.isHeader) }
                    Spacer(minLength: 0)
                    if let d = p.detail { Text(d).font(.subheadline).foregroundStyle(Color.detail).monospacedDigit() }
                }
                .lineLimit(1)
            }
            switch BlockView.Kind(rawValue: p.kind) {
            case .text: Text(p.text ?? "").font(.footnote.monospaced()).foregroundStyle(Color.text).textSelection(.enabled)
            case .prose: ProsePart(text: p.text ?? "", links: links)
            case .image: ImagePart(machine: machine, part: p)
            case .page: page(p, margin: 0).frame(height: p.height ?? 280).clipShape(.rect(cornerRadius: 16, style: .continuous))
            case .rows: VStack(spacing: 0) { ForEach(p.rows ?? []) { row($0).frame(minHeight: 44) } }
            case .meter: ProgressView(value: p.value ?? 0).tint(Color.text).accessibilityLabel(p.title ?? "")
            case .field: FieldPart(part: p, call: call)
            case .file: FilePart(machine: machine, part: p).frame(height: p.height ?? 480).clipShape(.rect(cornerRadius: 16, style: .continuous))
            case .changes: changes(p, scrolls: false)
            case nil: EmptyView()
            }
        }
    }
}

private struct ProsePart: View {
    let text: String, links: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(BlockProse.read(text).enumerated()), id: \.offset) { _, b in
                switch b {
                case .heading(let n, let s): Text(BlockProse.inline(s, links: links)).font(n == 1 ? .title2.bold() : n == 2 ? .title3.weight(.semibold) : .headline).accessibilityAddTraits(.isHeader)
                case .item(let s, let mark, let depth):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(mark).foregroundStyle(Color.detail).monospacedDigit()
                        Text(BlockProse.inline(s, links: links))
                    }
                    .padding(.leading, CGFloat(depth) * 16)
                case .code(let s):
                    Text(s).font(.footnote.monospaced()).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background { RowFill().clipShape(.rect(cornerRadius: 12, style: .continuous)) }
                case .paragraph(let s): Text(BlockProse.inline(s, links: links))
                }
            }
        }
        .foregroundStyle(Color.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
}

private struct FieldPart: View {
    let part: BlockView.Part
    let call: (BlockView.Call) -> Void
    @State private var typed: String?
    var body: some View {
        TextField(part.title ?? "", text: .init(get: { typed ?? part.typed ?? "" }, set: { typed = $0 }), prompt: part.title.map { Text($0) })
            .submitLabel(.done).padding(.horizontal, 16).frame(minHeight: 44)
            .background { RowFill().clipShape(.rect(cornerRadius: 14, style: .continuous)) }
            .onSubmit {
                guard let c = part.call, let into = part.into else { return }
                call(.init(c.method, c.filled(into, typed ?? part.typed ?? "")))
                typed = nil
            }
    }
}

private struct PagePart: View {
    let machine: MachineModel
    let part: BlockView.Part, state: JSON, margin: Int
    let result: (BlockView.Call) async throws -> JSON
    /// To a server on the block's machine, for as long as its page is shown.
    @State private var near: NearPort?
    @State private var problem: String?
    @State private var tries = 0
    @Environment(\.openURL) private var openURL

    private var source: BlockPage.Source? {
        if let h = part.html { return .html(h) }
        guard part.ownPort != nil else { return part.address.map { .address($0) } }
        guard let near, let there = part.address, var c = URLComponents(url: there, resolvingAgainstBaseURL: false) else { return nil }
        c.host = "localhost"; c.port = Int(near.port)
        return c.url.map { .address($0) }
    }
    private struct Way: Equatable { var url: String?, tries: Int }
    var body: some View {
        ZStack {
            if let source {
                BlockPage(source: source, about: part.about ?? "", state: state, version: part.version, margin: margin,
                          call: { try await result(.init($0, $1)) }, open: { openURL($0) })
            } else if let problem {
                VStack(spacing: 12) {
                    Text(problem).font(.subheadline).foregroundStyle(Color.detail).multilineTextAlignment(.center)
                    Button("Try Again") { tries += 1 }
                }
                .padding(16)
            } else { DotMark(size: 40, form: .connecting) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: Way(url: part.url, tries: tries)) {
            near = nil; problem = nil
            guard let port = part.ownPort else { return }
            do { near = try await NearPort(port, on: machine.machine) } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }
}

private struct ImagePart: View {
    let machine: MachineModel
    let part: BlockView.Part
    @State private var image: UIImage?
    @State private var problem: String?
    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: image.size.width, maxHeight: min(image.size.height, part.height ?? 420), alignment: .leading)
                    .clipShape(.rect(cornerRadius: 16, style: .continuous))
            } else if let problem { Label(problem, systemImage: "photo").font(.subheadline).foregroundStyle(Color.detail) }
            else { Color.clear.frame(height: 80) }
        }
        .accessibilityLabel(part.about ?? "")
        .task(id: (part.data ?? part.file ?? "") + " " + (part.version ?? "")) {
            do {
                let d = try await machine.picture(part)
                try Task.checkCancellation()
                image = UIImage(data: d)
                problem = image == nil ? String(localized: "This is no image.") : nil
            } catch is CancellationError {} catch { image = nil; problem = error.localizedDescription }
        }
    }
}

/// A file as the system shows one of its kind.
private struct FilePart: View {
    let machine: MachineModel
    let part: BlockView.Part
    @State private var file: URL?
    @State private var problem: String?
    var body: some View {
        ZStack {
            if let file { Paper(file: file).id(file) }
            else if let problem { Text(problem).font(.subheadline).foregroundStyle(Color.detail).multilineTextAlignment(.center).padding(16) }
            else { DotMark(size: 40, form: .connecting) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel(part.about ?? "")
        .task(id: (part.file ?? "") + " " + (part.version ?? "")) {
            do {
                let new = try await machine.copy(of: part.file ?? "")
                guard !Task.isCancelled else { return drop(new) }
                drop(file)
                file = new; problem = nil
            } catch is CancellationError {} catch { drop(file); file = nil; problem = error.localizedDescription }
        }
        .onDisappear { drop(file); file = nil }
    }
    private func drop(_ f: URL?) { if let f { try? FileManager.default.removeItem(at: f.deletingLastPathComponent()) } }

    private struct Paper: UIViewControllerRepresentable {
        let file: URL
        final class Source: NSObject, QLPreviewControllerDataSource {
            let file: URL
            init(_ file: URL) { self.file = file }
            func numberOfPreviewItems(in _: QLPreviewController) -> Int { 1 }
            func previewController(_: QLPreviewController, previewItemAt _: Int) -> any QLPreviewItem { file as NSURL }
        }
        func makeCoordinator() -> Source { Source(file) }
        func makeUIViewController(context: Context) -> QLPreviewController {
            let c = QLPreviewController()
            c.dataSource = context.coordinator
            return c
        }
        func updateUIViewController(_: QLPreviewController, context _: Context) {}
    }
}
