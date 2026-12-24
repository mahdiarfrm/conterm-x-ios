import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// A circle that fills, with something in the middle.
struct ProgressRing<Middle: View>: View {
    let fraction: Double
    var width: CGFloat = 3
    var tint = Color.text
    @ViewBuilder let middle: Middle
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        ZStack {
            Circle().stroke(Color.text.opacity(0.14), lineWidth: width)
            Circle().trim(from: 0, to: fraction).stroke(tint, style: .init(lineWidth: width, lineCap: .round)).rotationEffect(.degrees(-90))
            middle.foregroundStyle(tint)
        }
        .padding(width / 2)
        .animation(still ? nil : .smooth(duration: 0.35), value: fraction)
    }
}

/// What a file is and how far it has come.
struct TransferRing: View {
    let transfer: Transfer
    @Environment(\.accessibilityReduceMotion) private var still
    private var isLost: Bool { if case .failed = transfer.state { true } else { false } }
    private var symbol: String { transfer.state == .done ? "checkmark" : isLost ? "exclamationmark" : FileSymbol.of(transfer.name) }
    private var tint: Color { transfer.state == .done ? .green : isLost ? .orange : .text }
    var body: some View {
        ProgressRing(fraction: transfer.fraction ?? 0, tint: tint) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, options: still ? .speed(100) : .default, value: transfer.state == .done)
        }
        .opacity(transfer.state == .paused || transfer.state == .stopped ? 0.6 : 1)
        .frame(width: 40, height: 40)
        .animation(still ? .easeInOut(duration: 0.2) : Motion.pop, value: transfer.state)
        .accessibilityHidden(true)
    }
}

/// One line: how far, how fast and how long still, or what became of it.
struct TransferDetail: View {
    let transfer: Transfer
    /// With the machine and when, as in the history.
    var isLong = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Text(text).foregroundStyle(Color.detail).monospacedDigit().lineLimit(isFailed ? 2 : 1).truncationMode(.tail)
            // Between states only: a figure that changes all the time would
            // never be sharp.
            .contentTransition(still ? .identity : .opacity).animation(still ? nil : Motion.quick, value: transfer.state)
    }
    private var isFailed: Bool { if case .failed = transfer.state { true } else { false } }
    private var size: String? { transfer.record.bytes.map(Self.bytes) }
    static func bytes(_ n: Int64) -> String { n.formatted(.byteCount(style: .file)) }

    private var text: String {
        let machine = transfer.record.machineName
        func joined(_ p: String?...) -> String { p.compactMap { $0 }.joined(separator: " · ") }
        let percent = transfer.fraction.map { $0.formatted(.percent.precision(.fractionLength(0))) }
        switch transfer.state {
        case .offered: return joined(size, String(localized: "from \(machine)"))
        case .waiting: return joined(String(localized: "Waiting"), size)
        case .running:
            let left = transfer.secondsLeft.map { Duration.seconds(max(1, $0.rounded())).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 1)) }
            return joined(percent, transfer.speed.map { Self.bytes(Int64(max(0, $0))) + "/s" } ?? size, left.map { String(localized: "\($0) left") })
        case .paused: return joined(String(localized: "Paused"), percent, size)
        case .stopped: return String(localized: "Stopped")
        case .failed(let why): return why
        case .done:
            if transfer.isDownload, transfer.file == nil { return String(localized: "Not on this device any more") }
            let place = transfer.isDownload ? String(localized: "from \(machine)") : String(localized: "to \(machine)")
            return isLong ? joined(size, place, transfer.record.date.formatted(.relative(presentation: .named))) : joined(size, place)
        }
    }
}

/// The one thing to do next with a transfer.
struct TransferAction: View {
    let transfer: Transfer
    /// In words where there is a choice to make; else as a symbol.
    var isLabelled = false
    let show: (URL) -> Void
    private var all: Transfers { .shared }

    var body: some View {
        ZStack {
            switch transfer.state {
            case .offered: word("Download", "arrow.down") { all.start(transfer) }
            case .waiting, .running: round("pause.fill", "Pause") { all.pause(transfer) }
            case .paused: round("play.fill", "Resume") { all.start(transfer) }
            case .failed: word("Try Again", "arrow.clockwise") { all.start(transfer) }
            case .stopped: round("arrow.clockwise", transfer.isDownload ? "Download Again" : "Send Again") { all.start(transfer) }
            case .done:
                if let u = transfer.file { word("Open", "eye") { show(u) } }
                else if transfer.isDownload { round("arrow.down", "Download Again") { all.again(transfer) } }
            }
        }
    }

    @ViewBuilder private func word(_ title: LocalizedStringKey, _ symbol: String, _ f: @escaping () -> Void) -> some View {
        if isLabelled { Button(title, action: f).buttonStyle(Small()).transition(.swap) } else { round(symbol, title, f) }
    }
    private func round(_ symbol: String, _ title: LocalizedStringKey, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            Image(systemName: symbol).font(.system(size: 14, weight: .bold)).foregroundStyle(Color.text).contentTransition(.symbolEffect(.replace))
                .frame(width: 34, height: 34).background(Color.text.opacity(0.12), in: .circle).frame(height: 44).contentShape(.rect)
        }
        .buttonStyle(Pressed(depth: 0.86)).accessibilityLabel(title).transition(.swap)
    }
}

/// All downloads and uploads: those on their way, and the history.
struct TransferList: View {
    let transfers: Transfers
    @State private var way: Transfer.Way?
    @State private var shown: URL?
    @State private var saving: Kept?
    @State private var clearing = false
    @State private var problems = Problems()
    @Environment(\.accessibilityReduceMotion) private var still

    private var some: [Transfer] { transfers.all.filter { way == nil || $0.record.way == way } }

    var body: some View {
        let new = some.filter { $0.state == .offered }, now = some.filter { !$0.isOver && $0.state != .offered }, over = some.filter(\.isOver)
        List {
            if !transfers.all.isEmpty {
                Picker("Show", selection: $way) { Text("All").tag(Transfer.Way?.none); Text("Downloads").tag(Transfer.Way?.some(.down)); Text("Uploads").tag(Transfer.Way?.some(.up)) }
                    .pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(.init())
            }
            if !new.isEmpty { Section { ForEach(new, content: row) } header: { Text("Offered to You").modifier(Headed()) } }
            if !now.isEmpty { Section { ForEach(now, content: row) } header: { Text("In Progress").modifier(Headed()) } }
            if !over.isEmpty {
                Section { ForEach(over, content: row) } header: { Text("History").modifier(Headed()) } footer: { Text("Downloads stay in this app until you remove them here.") }
            }
        }
        .modifier(Grouped())
        .animation(still ? .easeInOut(duration: 0.2) : Motion.move, value: new.map(\.id) + now.map(\.id) + over.map(\.id))
        .overlay {
            if some.isEmpty {
                VStack(spacing: 24) {
                    Emblem(symbol: "arrow.up.arrow.down")
                    VStack(spacing: 8) {
                        Text("No Transfers").font(.title3.weight(.semibold)).foregroundStyle(Color.text)
                        Text("Files that you download from your machines or send to them are listed here.").font(.subheadline).foregroundStyle(Color.detail)
                    }
                }
                .multilineTextAlignment(.center).frame(maxWidth: 300).transition(.opacity)
            }
        }
        .navigationTitle("Transfers").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Clear History", systemImage: "trash") { clearing = true }.disabled(!transfers.all.contains(where: \.isOver))
                    .confirmationDialog("Clear the history?", isPresented: $clearing, titleVisibility: .visible) {
                        Button("Clear History", role: .destructive) { transfers.clear() }
                    } message: { Text("The files you downloaded are deleted from this app. Copies you saved elsewhere stay.") }
            }
        }
        // Its share button saves to Photos and Files.
        .quickLookPreview($shown)
        .fileExporter(isPresented: Binding(get: { saving != nil }, set: { if !$0 { saving = nil } }), document: saving, contentType: .data, defaultFilename: saving?.url.lastPathComponent) { r in
            if case .failure(let e) = r { problems.text = e.localizedDescription }
        }
        .shows(problems)
    }

    private func row(_ t: Transfer) -> some View {
        HStack(spacing: Grid.gap) {
            Button { if let u = t.file { shown = u } } label: {
                HStack(spacing: Grid.gap) {
                    TransferRing(transfer: t)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: t.isDownload ? "arrow.down.circle.fill" : "arrow.up.circle.fill").font(.system(size: 15)).symbolRenderingMode(.palette)
                                .foregroundStyle(Color(uiColor: .terminal), Color.text).offset(x: 3, y: 3).accessibilityHidden(true)
                        }
                    VStack(alignment: .leading, spacing: Grid.line) {
                        Text(t.name).font(.headline).foregroundStyle(Color.text).lineLimit(1).truncationMode(.middle)
                        TransferDetail(transfer: t, isLong: true).font(.subheadline)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(t.isDownload ? "Download, \(t.name)" : "Upload, \(t.name)")
            TransferAction(transfer: t, show: { shown = $0 })
        }
        .padding(.vertical, 4)
        .animation(still ? .easeInOut(duration: 0.2) : Motion.move, value: t.state)
        .listRowBackground(RowFill())
        .contextMenu { choices(t) }
        .swipeActions(edge: .trailing) {
            Button("Remove", systemImage: "trash", role: .destructive) { transfers.remove(t) }
            if t.isActive || t.state == .paused { Button("Stop", systemImage: "stop.fill") { transfers.stop(t) }.tint(.gray) }
        }
    }

    @ViewBuilder private func choices(_ t: Transfer) -> some View {
        if let u = t.file {
            Button("Open", systemImage: "eye") { shown = u }
            ShareLink(item: u)
            Button("Save to Files", systemImage: "folder") { saving = Kept(u) }
        }
        if t.isActive { Button("Pause", systemImage: "pause") { transfers.pause(t) } }
        if t.state == .paused { Button("Resume", systemImage: "play") { transfers.start(t) } }
        if t.isActive || t.state == .paused { Button("Stop", systemImage: "stop") { transfers.stop(t) } }
        if t.isDownload, t.state == .done { Button("Download Again", systemImage: "arrow.clockwise") { transfers.again(t) } }
        if !t.record.path.isEmpty { Button("Copy Path", systemImage: "document.on.document") { UIPasteboard.general.string = t.record.path } }
        Divider()
        Button("Remove", systemImage: "trash", role: .destructive) { transfers.remove(t) }
    }
}

/// A download, for the system to save elsewhere.
private struct Kept: FileDocument {
    static let readableContentTypes = [UTType.data]
    static var writableContentTypes: [UTType] { [.data] }
    let url: URL
    init(_ u: URL) { url = u }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.featureUnsupported) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { try FileWrapper(url: url) }
}

/// Opens the transfers from the list of sessions, once there are any, and
/// shows how far those under way are.
struct TransfersButton: View {
    @State private var transfers = Transfers.shared
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        ZStack {
            if !transfers.all.isEmpty {
                Button { transfers.open() } label: {
                    RoundFace(symbol: "arrow.up.arrow.down", font: .body.weight(.medium))
                        .overlay { if let f = transfers.fraction { ProgressRing(fraction: f, width: 2.5) {}.padding(4).transition(.opacity) } }
                }
                .buttonStyle(Pressed(depth: 0.9)).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel("Transfers")
                .transition(still ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .animation(still ? .easeInOut(duration: 0.2) : Motion.pop, value: transfers.all.isEmpty)
        .animation(.easeInOut(duration: 0.2), value: transfers.active.isEmpty)
    }
}
