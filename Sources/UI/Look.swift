import SwiftUI

/// Dark unless the user says otherwise: a terminal is.
enum Look: String, CaseIterable, Identifiable {
    case dark, light, system
    static let key = "look"
    var id: Self { self }
    var title: LocalizedStringKey { switch self { case .dark: "Dark"; case .light: "Light"; case .system: "Automatic" } }
    var scheme: ColorScheme? { switch self { case .dark: .dark; case .light: .light; case .system: nil } }
}

struct Looked: ViewModifier {
    @AppStorage(Look.key) private var look = Look.dark
    func body(content: Content) -> some View { content.preferredColorScheme(look.scheme) }
}

/// A few lines as a terminal would show them.
struct TerminalSample: View {
    let step: Int
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = scheme == .dark ? Palette.dark : .light
        let c = { (i: Int) in Color(uiColor: Palette.color(p.colors[i])) }
        VStack(alignment: .leading, spacing: 2) {
            Text("\(Text("~/project").foregroundStyle(c(4))) \(Text("main").foregroundStyle(c(5))) $ make test")
            Text("\(Text("✓").foregroundStyle(c(2))) 128 passed  \(Text("✗").foregroundStyle(c(1))) 1 failed")
            Text("\(Text("warning:").foregroundStyle(c(3))) unused variable")
        }
        .foregroundStyle(Color(uiColor: Palette.color(p.foreground)))
        .font(.system(size: 12 * pow(1.087, Double(step)), design: .monospaced))
        .contentTransition(.interpolate).moves(Motion.quick, with: step)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
        .listRowBackground(Color(uiColor: Palette.color(p.background)))
        .accessibilityElement().accessibilityLabel("Sample of the terminal")
    }
}

/// What is on a terminal's screen, its end. Asked for once, when it is shown.
struct ScreenView: View {
    let model: MachineModel
    let pane: String
    var lines = 14
    @State private var text: String?
    @State private var problem: String?

    var body: some View {
        Group {
            if let text {
                Text(text.isEmpty ? " " : text).font(.system(size: 11, design: .monospaced)).fixedSize()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).clipped()
                    .accessibilityLabel(text)
            } else if let problem { Text(problem).foregroundStyle(.secondary) } else { ProgressView() }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .terminal))
        .task(id: pane) {
            do { let t = try await model.screen(pane, last: lines); withAnimation(Motion.fade) { text = t } } catch { problem = error.localizedDescription }
        }
    }
}

/// Answers an agent without opening its session.
struct ReplyView: View {
    let name: String
    let model: MachineModel
    let pane: String
    @State private var text = ""
    @State private var sending = false
    @State private var sent = 0
    @State private var problems = Problems()
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScreenView(model: model, pane: pane, lines: 40)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    HStack(spacing: 10) {
                        TextField("Reply", text: $text, axis: .vertical).lineLimit(1...4).focused($focused)
                            .padding(.horizontal, 16).padding(.vertical, 11).glassEffect(.regular, in: .rect(cornerRadius: 22))
                        // An empty answer takes the choice that is marked.
                        Button(text.isEmpty ? "Press Return" : "Send", systemImage: text.isEmpty ? "return" : "arrow.up") { send() }
                            .labelStyle(.iconOnly).font(.body.weight(.semibold)).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
                            .disabled(sending)
                            .contentTransition(.symbolEffect(.replace)).moves(Motion.quick, with: text.isEmpty)
                    }
                    .padding(12)
                }
                .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .sensoryFeedback(.success, trigger: sent)
        .shows(problems)
    }
    private func send() {
        sending = true
        problems.run {
            defer { sending = false }
            try await model.answer(text, in: pane)
            sent += 1
            dismiss()
        }
    }
}

/// The licences of what is inside, as they come with the app.
struct NoticesView: View {
    @State private var text = ""
    var body: some View {
        LongText(text: text).ignoresSafeArea(edges: .bottom)
            .navigationTitle("Licences").navigationBarTitleDisplayMode(.inline)
            .task { if let u = Bundle.main.url(forResource: "NOTICE", withExtension: "md") { text = (try? String(contentsOf: u, encoding: .utf8)) ?? "" } }
    }
    private struct LongText: UIViewRepresentable {
        let text: String
        func makeUIView(context: Context) -> UITextView {
            let v = UITextView()
            v.isEditable = false
            v.font = .preferredFont(forTextStyle: .footnote); v.adjustsFontForContentSizeCategory = true
            v.textContainerInset = .init(top: 16, left: 12, bottom: 32, right: 12)
            return v
        }
        func updateUIView(_ v: UITextView, context: Context) { if v.text != text { v.text = text } }
    }
}

// MARK: Keyboard

/// What the menus and their shortcuts do; the screen in front says.
struct ListActions {
    let new: (() -> Void)?
    let machines: () -> Void
    let settings: () -> Void
}
struct SessionActions {
    let tab, right, down, close: () -> Void
    let step: (Int) -> Void
    let compose, overview: () -> Void
}
extension FocusedValues {
    @Entry var list: ListActions?
    @Entry var session: SessionActions?
}
struct AppCommands: Commands {
    @FocusedValue(\.list) private var list: ListActions?
    @FocusedValue(\.session) private var session: SessionActions?
    init() {}
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Session") { list?.new?() }.keyboardShortcut("n").disabled(list?.new == nil)
            Button("New Tab") { session?.tab() }.keyboardShortcut("t").disabled(session == nil)
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { list?.settings() }.keyboardShortcut(",").disabled(list == nil)
        }
        CommandMenu("Terminal") {
            Button("Search or Run") { CommandPalette.shared.toggle() }.keyboardShortcut("k")
            Divider()
            Button("Split Right") { session?.right() }.keyboardShortcut("d").disabled(session == nil)
            Button("Split Down") { session?.down() }.keyboardShortcut("d", modifiers: [.command, .shift]).disabled(session == nil)
            Divider()
            Button("Next Terminal") { session?.step(1) }.keyboardShortcut("]").disabled(session == nil)
            Button("Previous Terminal") { session?.step(-1) }.keyboardShortcut("[").disabled(session == nil)
            Button("All Terminals") { session?.overview() }.keyboardShortcut("\\", modifiers: [.command, .shift]).disabled(session == nil)
            Button("Write a Message") { session?.compose() }.keyboardShortcut("e").disabled(session == nil)
            Divider()
            Button("Close Terminal") { session?.close() }.keyboardShortcut("w").disabled(session == nil)
            Button("Machines") { list?.machines() }.keyboardShortcut("m", modifiers: [.command, .shift]).disabled(list == nil)
        }
    }
}
