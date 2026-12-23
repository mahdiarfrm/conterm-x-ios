import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct SessionView: View {
    let ref: SessionRef
    let machine: MachineModel
    let fleet: Fleet
    @Binding var selected: SessionRef?
    /// To the list, or on a wide screen, to the list beside.
    let back: () -> Void
    let showsBack: Bool
    @State private var isOpen = false
    @State private var waited = false
    @State private var renaming = false
    @State private var name = ""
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

    init(ref: SessionRef, machine: MachineModel, app: Ghostty.App, fleet: Fleet, selected: Binding<SessionRef?>, showsBack: Bool = true, back: @escaping () -> Void) {
        self.ref = ref; self.machine = machine; self.fleet = fleet
        _selected = selected
        self.back = back; self.showsBack = showsBack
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
            .toolbarVisibility(.hidden, for: .navigationBar)
            .alert("Rename Session", isPresented: $renaming) {
                TextField("Name", text: $name)
                Button("Rename") { let new = name; problems.run { try await machine.rename(ref.session, to: new) } }
                Button("Cancel", role: .cancel) {}
            }
            .task(id: machine.revision) { await model.load() }
            .onChange(of: shown, initial: true) { _, s in attach(s) }
            .onChange(of: fleet.reconnects) { model.restart(shown) }
            .onChange(of: phase) { _, p in if p == .background { model.leave() } }
            .onDisappear { model.leave() }
            .task { try? await Task.sleep(for: .seconds(3)); waited = true }
            #if DEBUG
            .task { if ProcessInfo.processInfo.environment["CX_STAGE_PANEL"] != nil { try? await Task.sleep(for: .seconds(2)); withAnimation(.spring) { isOpen = true } } }
            .task { for await step in Staging.steps() where step == "panel" { withAnimation(.spring(duration: 0.45, bounce: 0.2)) { isOpen.toggle() } } }
            #endif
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

    private var content: some View {
        terminal
            // The terminal keeps clear of both pills, so nothing typed is ever
            // under one. Open, the upper one lies over it.
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 52) }
            .overlay { if isOpen { Color.black.opacity(0.001).onTapGesture { shut() }.ignoresSafeArea().accessibilityHidden(true) } }
            .overlay(alignment: .top) {
                SessionPill(model: model, machine: machine, uploading: uploading, showsBack: showsBack, backSymbol: width == .regular ? "sidebar.left" : "chevron.backward",
                            back: back, actions: actions, isOpen: $isOpen)
                    .padding(.top, 2)
            }
    }
    private func shut() { withAnimation(still ? .easeInOut(duration: 0.2) : .spring(duration: 0.42, bounce: 0.18)) { isOpen = false } }

    @ViewBuilder private var terminal: some View {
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
            .overlay { Opening(model: model.model(pane), machine: machine.machine.name) { model.restart(shown) }.id(pane).ignoresSafeArea() }
        } else if let p = model.problem {
            Stand(form: .lost, title: "Can’t Open the Session", detail: p) { Button("Try Again") { Task { await model.load() } } }
        } else if model.loaded, model.hadTerminals || waited {
            Stand(form: .connected, title: "No Terminals", detail: String(localized: "All of its shells have ended.")) { Button("New Terminal") { problems.run { try await model.newTab() } } }
        } else {
            // An empty session that stays empty says so in the end.
            Stand(form: .connecting, title: nil, detail: String(localized: "Connecting to \(machine.machine.name)")) { EmptyView() }
        }
    }

    private var actions: SessionPill.Actions {
        .init(tab: { problems.run { try await model.newTab() } },
              right: { problems.run { try await model.split(.horizontal) } },
              down: { problems.run { try await model.split(.vertical) } },
              photos: { pickingPhotos = true }, files: { pickingFiles = true },
              close: { closing = model.pane }, rename: { name = model.name; renaming = true })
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

/// In place of a terminal, where the X of one that opens is.
private struct Stand<Action: View>: View {
    let form: DotMark.Form
    let title: LocalizedStringKey?
    let detail: String
    @ViewBuilder let action: Action
    var body: some View {
        GeometryReader { g in
            let y = g.size.height * 0.42
            DotMark(size: 132, form: form).position(x: g.size.width / 2, y: y)
            VStack(spacing: 8) {
                if let title { Text(title).font(.title3.weight(.semibold)).foregroundStyle(Color.text) }
                Text(detail).font(.subheadline).foregroundStyle(Color.detail)
                action.buttonStyle(Inked(wide: false)).padding(.top, 12)
            }
            .multilineTextAlignment(.center).frame(maxWidth: 320).frame(height: 150, alignment: .top).position(x: g.size.width / 2, y: y + 152)
        }
        .ignoresSafeArea()
    }
}
