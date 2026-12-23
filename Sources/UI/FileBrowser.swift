import QuickLook
import SwiftUI

/// The files of a machine, from the folder a terminal is in. A touch copies one
/// here and shows it; from there it is saved or shared.
struct FileBrowser: View {
    let machine: MachineModel
    /// Where to begin; nil is the home folder.
    let start: String?
    /// Types a path in the terminal this was opened from.
    var type: ((String) -> Void)?
    @State private var trail: [String]
    @State private var home: String?
    @State private var shown: URL?
    @State private var problems = Problems()
    @State private var fetched: [Folder.Entry: Offer] = [:]
    @AppStorage("filesHidden") private var hidden = false
    @AppStorage("filesOrder") private var order = Folder.Order.name
    @Environment(\.dismiss) private var dismiss

    init(machine: MachineModel, start: String?, type: ((String) -> Void)? = nil) {
        self.machine = machine; self.start = start; self.type = type
        _trail = State(initialValue: start.map(Folder.trail) ?? [])
    }

    var body: some View {
        NavigationStack(path: $trail) {
            Group {
                // Until it is known where home is, the top isn't shown for it.
                if start == nil, home == nil { DotMark(size: 64, form: .connecting).frame(maxWidth: .infinity, maxHeight: .infinity).background { Ground() } }
                else { page("/") }
            }
            .modifier(bar)
            .navigationDestination(for: String.self) { page($0).modifier(bar) }
        }
        .task {
            do {
                let h = try await machine.folder(nil).path
                if start == nil { trail = Folder.trail(h) }
                home = h
            } catch {
                if start == nil, !Task.isCancelled { home = "/" ; problems.text = error.localizedDescription }
            }
        }
        // Its share button saves to Photos and Files.
        .quickLookPreview($shown)
        .shows(problems)
    }

    private func page(_ path: String) -> some View {
        FolderPage(machine: machine, path: path, hidden: hidden, order: order, fetched: $fetched, show: { shown = $0 }, type: type.map { f in { f($0); dismiss() } })
            .navigationTitle(path == "/" ? machine.machine.name : (path as NSString).lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
    }

    private var bar: Bar { .init(home: home, start: start, hidden: $hidden, order: $order, go: { trail = Folder.trail($0) }, close: { dismiss() }) }

    private struct Bar: ViewModifier {
        let home: String?, start: String?
        @Binding var hidden: Bool
        @Binding var order: Folder.Order
        let go: (String) -> Void
        let close: () -> Void
        func body(content: Content) -> some View {
            content.toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu("Options", systemImage: "ellipsis") {
                        if let home { Button("Home", systemImage: "house") { go(home) } }
                        if let start { Button("Folder of the Terminal", systemImage: "terminal") { go(start) } }
                        Divider()
                        Picker("Sort By", selection: $order) {
                            Text("Name").tag(Folder.Order.name); Text("Newest").tag(Folder.Order.newest); Text("Largest").tag(Folder.Order.largest)
                        }
                        Toggle("Show Hidden Files", isOn: $hidden)
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark", action: close) }
            }
        }
    }
}

private struct FolderPage: View {
    let machine: MachineModel
    let path: String
    let hidden: Bool
    let order: Folder.Order
    @Binding var fetched: [Folder.Entry: Offer]
    let show: (URL) -> Void
    let type: ((String) -> Void)?
    @State private var folder: Folder?
    @State private var problem: String?
    @State private var search = ""

    private var entries: [Folder.Entry] { folder?.sorted(by: order, hidden: hidden, search: search) ?? [] }

    var body: some View {
        List {
            ForEach(entries) { e in
                row(e).listRowBackground(RowFill())
                    .contextMenu {
                        if let type { Button("Type Path in Terminal", systemImage: "terminal") { type(e.path) } }
                        Button("Copy Path", systemImage: "document.on.document") { UIPasteboard.general.string = e.path }
                    }
            }
        }
        .modifier(Grouped())
        .overlay { if entries.isEmpty { stand } }
        .searchable(text: $search, prompt: "In This Folder")
        .autocorrectionDisabled().textInputAutocapitalization(.never)
        .refreshable { await read() }
        .task { if folder == nil { await read() } }
        #if DEBUG
        .task { for await step in Staging.steps() where step == "take" { entries.first { $0.kind == .file }.map(touched) } }
        #endif
    }

    @ViewBuilder private func row(_ e: Folder.Entry) -> some View {
        switch e.kind {
        case .folder:
            NavigationLink(value: e.path) { Entry(title: Text(e.name), icon: { Image(systemName: "folder.fill") }, tail: {}) }
        case .file:
            Button { touched(e) } label: { FileRow(entry: e, offer: fetched[e], show: show) }
        case .other:
            Entry(title: Text(e.name), detail: Text("Not a file"), icon: { Image(systemName: "gearshape") }, tail: {}).opacity(0.5)
        }
    }

    private func touched(_ e: Folder.Entry) {
        let o = fetched[e] ?? Offer(.file(e.path), bytes: e.bytes, on: machine)
        fetched[e] = o
        switch o.state {
        case .offered, .failed: o.fetch()
        case .loading: o.stop()
        case .here(let u): show(u)
        }
    }

    @ViewBuilder private var stand: some View {
        if let problem {
            VStack(spacing: 20) {
                Emblem(symbol: "folder.badge.questionmark")
                Text(problem).font(.subheadline).foregroundStyle(Color.detail).multilineTextAlignment(.center).frame(maxWidth: 300)
                Button("Try Again") { Task { await read() } }.buttonStyle(Small())
            }
        } else if let folder {
            VStack(spacing: 16) {
                Emblem(symbol: search.isEmpty ? "folder" : "magnifyingglass")
                Text(!search.isEmpty ? "Nothing by That Name" : folder.entries.isEmpty ? "Empty Folder" : "Only Hidden Files").font(.subheadline).foregroundStyle(Color.detail)
            }
        } else { DotMark(size: 64, form: .connecting) }
    }

    private func read() async {
        problem = nil
        do { folder = try await machine.folder(path) } catch {
            if !Task.isCancelled { folder = nil; problem = error.localizedDescription }
        }
    }
}

private struct FileRow: View {
    let entry: Folder.Entry
    let offer: Offer?
    let show: (URL) -> Void
    var body: some View {
        Entry(title: Text(entry.name), detail: detail, icon: { Image(systemName: FileSymbol.of(entry.path)) }) {
            switch offer?.state {
            case .loading(let p):
                ZStack {
                    Circle().stroke(Color.text.opacity(0.15), lineWidth: 2.5)
                    Circle().trim(from: 0, to: max(0.03, p)).stroke(Color.text, style: .init(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
                    RoundedRectangle(cornerRadius: 1.5).fill(Color.text).frame(width: 7, height: 7)
                }
                .frame(width: 22, height: 22).animation(.linear(duration: 0.2), value: p)
            case .here: Image(systemName: "eye")
            case .failed: Image(systemName: "arrow.clockwise")
            case .offered, nil: Image(systemName: "arrow.down.circle").font(.title3)
            }
        }
        .lineLimit(1).truncationMode(.middle)
        // Fetched by a touch, it is shown by the same touch.
        .onChange(of: offer?.state) { _, now in if case .here(let u) = now { show(u) } }
        .accessibilityHint(hint)
    }
    private var detail: Text {
        if case .failed(let why) = offer?.state { return Text(why) }
        return Text(verbatim: entry.bytes.formatted(.byteCount(style: .file)) + " · " + entry.changed.formatted(.relative(presentation: .named)))
    }
    private var hint: LocalizedStringKey {
        switch offer?.state { case .loading: "Stops the download"; case .here: "Shows the file"; default: "Downloads and shows the file" }
    }
}
