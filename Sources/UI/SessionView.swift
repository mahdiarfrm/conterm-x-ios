import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct SessionView: View {
    let ref: SessionRef
    let machine: MachineModel
    let fleet: Fleet
    @Binding var selected: SessionRef?
    @State private var model: SessionModel
    @State private var problems = Problems()
    @State private var photos: [PhotosPickerItem] = []
    @State private var pickingPhotos = false
    @State private var pickingFiles = false
    @State private var uploading: Double?
    @State private var closing: String?
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var still

    init(ref: SessionRef, machine: MachineModel, app: Ghostty.App, fleet: Fleet, selected: Binding<SessionRef?>) {
        self.ref = ref; self.machine = machine; self.fleet = fleet
        _selected = selected
        _model = State(initialValue: SessionModel(ref, on: machine, app: app))
    }

    /// A phone shows one pane; a wide screen the whole tab.
    private var shown: Set<String> {
        guard let pane = model.pane else { return [] }
        return width == .regular ? Set(model.tab?.tree.panes ?? [pane]) : [pane]
    }

    var body: some View {
        content
            .background(Color(uiColor: .terminal).ignoresSafeArea())
            .navigationTitle(model.name)
            .navigationSubtitle(title == model.name ? "" : title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarTitleMenu { tabMenu }
            .toolbar { toolbar }
            .task(id: machine.revision) { await model.load() }
            .onChange(of: shown, initial: true) { _, s in attach(s) }
            .onChange(of: fleet.reconnects) { model.restart(shown) }
            .onChange(of: phase) { _, p in if p == .background { model.leave() } }
            .onDisappear { model.leave() }
            .photosPicker(isPresented: $pickingPhotos, selection: $photos, matching: .any(of: [.images, .videos]))
            .onChange(of: photos) { _, p in if !p.isEmpty { photos = []; send(p) } }
            .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in
                if case .success(let urls) = r { send(urls) }
            }
            .confirmationDialog("Close this terminal?", isPresented: Binding(get: { closing != nil }, set: { if !$0 { closing = nil } }),
                                titleVisibility: .visible, presenting: closing) { p in
                Button("Close Terminal", role: .destructive) { problems.run { try await machine.close(pane: p) } }
            } message: { _ in Text("What runs in it will stop.") }
            .shows(problems)
            .focusedSceneValue(\.session, .init(
                tab: { problems.run { try await model.newTab() } },
                right: { problems.run { try await model.split(.horizontal) } },
                down: { problems.run { try await model.split(.vertical) } },
                close: { closing = model.pane },
                step: { by in withAnimation(still ? nil : .snappy) { model.step(by) } }))
            .sensoryFeedback(.error, trigger: lost) { _, now in now }
    }
    private var lost: Bool { if let p = model.pane, case .lost = model.model(p).state { true } else { false } }

    @ViewBuilder private var content: some View {
        if let pane = model.pane, let tab = model.tab {
            Group {
                if width == .regular {
                    PaneTreeView(tree: tab.tree, model: model)
                } else {
                    PaneView(model: model.model(pane)).id(pane)
                        .transition(.opacity)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                KeyRow(pane: model.model(pane)).id(pane)
            }
            .overlay(alignment: .top) { notice(model.model(pane)) }
        } else if let p = model.problem {
            ContentUnavailableView("Can't Open the Session", systemImage: "terminal", description: Text(p))
        } else if model.loaded {
            ContentUnavailableView {
                Label("No Terminals", systemImage: "terminal")
            } description: { Text("All of its shells have ended.") } actions: {
                Button("New Terminal") { problems.run { try await model.newTab() } }.buttonStyle(.glassProminent)
            }
        } else { ProgressView() }
    }

    @ViewBuilder private func notice(_ p: PaneModel) -> some View {
        let text: String? = switch p.state {
        case .lost: "Reconnecting"
        case .ended(let code): code == 0 ? "This shell has ended" : "This shell has ended with \(code)"
        default: uploading.map { "Sending \(Int($0 * 100))%" }
        }
        if let text {
            Text(text).font(.subheadline.weight(.medium)).monospacedDigit()
                .padding(.horizontal, 16).padding(.vertical, 9)
                .glassEffect()
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private var title: String {
        guard let pane = model.pane, let tab = model.tab else { return "" }
        return model.title(of: pane, in: tab)
    }

    @ViewBuilder private var tabMenu: some View {
        Section(model.name) {
            Picker("Terminal", selection: Binding(get: { model.pane ?? "" }, set: { model.pane = $0 })) {
                ForEach(model.tabs) { tab in
                    ForEach(tab.tree.panes, id: \.self) { p in
                        Label(model.title(of: p, in: tab), systemImage: symbol(p, in: tab)).tag(p)
                    }
                }
            }
            .pickerStyle(.inline)
        }
    }
    private func symbol(_ p: String, in tab: SessionTab) -> String {
        if let a = machine.panes[p]?.agent { return Fleet.Group(a).symbol }
        return tab.tree.panes.count > 1 ? "rectangle.split.2x1" : "terminal"
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if model.order.count > 1, width == .compact {
            ToolbarItem(placement: .topBarTrailing) {
                Menu { tabMenu } label: {
                    Text("\((model.order.firstIndex(of: model.pane ?? "") ?? 0) + 1) of \(model.order.count)").monospacedDigit()
                }
                .accessibilityLabel("Switch terminal")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu("Session", systemImage: "ellipsis") {
                Section {
                    Button("New Tab", systemImage: "plus") { problems.run { try await model.newTab() } }
                    Button("Split Right", systemImage: "rectangle.split.2x1") { problems.run { try await model.split(.horizontal) } }
                    Button("Split Down", systemImage: "rectangle.split.1x2") { problems.run { try await model.split(.vertical) } }
                }
                Section {
                    Button("Send Photos", systemImage: "photo") { pickingPhotos = true }
                    Button("Send Files", systemImage: "doc") { pickingFiles = true }
                }
                .disabled(uploading != nil)
                if let pane = model.pane {
                    Button("Close Terminal", systemImage: "xmark", role: .destructive) { closing = pane }
                }
            }
        }
    }

    private func attach(_ s: Set<String>) {
        for id in s {
            let m = model.model(id)
            m.view.onSwipe = { by in
                if by < 0, model.order.first == id, width == .compact { selected = nil } else { withAnimation(still ? nil : .snappy) { model.step(by) } }
            }
            m.view.onFocus = { if model.pane != id { model.pane = id } }
        }
        model.show(s)
    }

    // MARK: Files

    private func send(_ items: [PhotosPickerItem]) {
        problems.run {
            var files: [(String, URL)] = []
            for (i, item) in items.enumerated() {
                guard let d = try await item.loadTransferable(type: Data.self) else { continue }
                let kind = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try d.write(to: url)
                files.append(("photo-\(i + 1).\(kind)", url))
            }
            defer { files.forEach { try? FileManager.default.removeItem(at: $0.1) } }
            try await send(files)
        }
    }
    private func send(_ urls: [URL]) {
        problems.run {
            let opened = urls.filter { $0.startAccessingSecurityScopedResource() }
            defer { opened.forEach { $0.stopAccessingSecurityScopedResource() } }
            try await send(urls.map { ($0.lastPathComponent, $0) })
        }
    }
    /// The paths are typed for the shell, or the agent, that is there.
    private func send(_ files: [(String, URL)]) async throws {
        guard let pane = model.pane, !files.isEmpty else { return }
        withAnimation { uploading = 0 }
        defer { withAnimation { uploading = nil } }
        let paths = try await machine.upload(files.map { (name: $0.0, url: $0.1) }) { uploading = $0 }
        for p in paths { model.model(pane).paste(MachineModel.quoted(p) + " ") }
    }
}

struct PaneView: View {
    let model: PaneModel
    var body: some View {
        Surface(view: model.view)
            .overlay { if model.state == .connecting, model.title == nil { ProgressView() } }
            .accessibilityLabel(model.title ?? "Terminal")
    }
    private struct Surface: UIViewRepresentable {
        let view: TerminalSurfaceView
        func makeUIView(context: Context) -> TerminalSurfaceView { view }
        func updateUIView(_ view: TerminalSurfaceView, context: Context) {}
    }
}

/// A tab as it is laid out on the Mac.
struct PaneTreeView: View {
    let tree: PaneTree
    let model: SessionModel
    var body: some View {
        switch tree {
        case .pane(let id):
            PaneView(model: model.model(id)).id(id)
                // The one in use is told by the others being dimmed.
                .opacity(model.pane == id || model.tab?.tree.panes.count == 1 ? 1 : 0.6)
        case .split(let axis, let f, let a, let b):
            GeometryReader { g in
                let across = axis == .horizontal
                let first = ((across ? g.size.width : g.size.height) - 1) * f
                let layout = across ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    PaneTreeView(tree: a, model: model).frame(width: across ? first : nil, height: across ? nil : first)
                    Rectangle().fill(.separator).frame(width: across ? 1 : nil, height: across ? nil : 1)
                    PaneTreeView(tree: b, model: model)
                }
            }
        }
    }
}
