import SwiftUI

/// The changes of a file, line below line, with what was said about them. A
/// line that is touched can be spoken of right below it.
struct ChangesPart: View {
    let part: BlockView.Part
    /// The row that they are of, by which what is typed is kept.
    let row: String
    let remarks: Remarks
    let press: (BlockView.Action) -> Void
    let send: (BlockView.Call) async -> Bool
    /// By itself it goes through them; among other parts they do that.
    var scrolls = true
    @State private var changes = Changes("")
    @State private var said = 0
    @Environment(\.accessibilityReduceMotion) private var still

    private var draft: Remarks.Draft? { remarks[row] }
    private static let writing = "writing"

    var body: some View {
        Group {
            if scrolls {
                ScrollViewReader { to in
                    ScrollView { lines.padding(.horizontal, 8).padding(.vertical, 12) }
                        .scrollDismissesKeyboard(.interactively)
                        .task(id: draft?.about) {
                            guard draft != nil else { return }
                            // The keyboard takes its place first.
                            try? await Task.sleep(for: .milliseconds(350))
                            guard !Task.isCancelled else { return }
                            withAnimation(Motion.unless(still)) { to.scrollTo(Self.writing) }
                        }
                }
            } else { lines }
        }
        .onChange(of: part, initial: true) { old, now in
            if old.text != now.text || changes.lines.isEmpty { changes = Changes(now.text ?? "") }
            remarks.follow(now, changes, of: row)
        }
        .sensoryFeedback(.selection, trigger: draft?.about) { _, now in now != nil }
        .sensoryFeedback(.success, trigger: said)
    }

    private var lines: some View {
        let all = changes.lines, notes = changes.places(of: part.notes ?? [])
        let last = all.reduce(0) { max($0, $1.new ?? 0, $1.old ?? 0) }, digits = max(2, String(last).count)
        let at: Int? = if case .line(let l) = draft?.about { l.id } else { nil }
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(notes[-1] ?? []) { card($0) }
            ForEach(all) { l in
                VStack(alignment: .leading, spacing: 0) {
                    if l.kind == .gap { Gap(line: l) }
                    else {
                        LineRow(line: l, digits: digits, isFirst: !isChange(l.id - 1), isLast: !isChange(l.id + 1), isAt: at == l.id, canSay: part.call != nil) {
                            withAnimation(Motion.unless(still)) { remarks.begin(at: l, of: row) }
                        }
                        .equatable()
                    }
                    ForEach(notes[l.id] ?? []) { n in card(n, isElsewhere: !changes.isAtItsLine(n, below: l.id)) }
                    if at == l.id { writer }
                }
            }
        }
    }
    private func isChange(_ i: Int) -> Bool { changes.lines.indices.contains(i) && [.added, .removed].contains(changes.lines[i].kind) }

    private var writer: some View {
        Writer(text: .init(get: { draft?.text ?? "" }, set: { remarks.type($0, of: row) }), canSend: draft?.isEmpty == false && draft?.isSending == false,
               cancel: { withAnimation(Motion.unless(still)) { remarks.cancel(row) } }) {
            Task {
                await remarks.finish(row, in: part, send: send)
                if draft == nil { said += 1 }
            }
        }
        .id(Self.writing)
    }
    @ViewBuilder private func card(_ n: BlockView.Note, isElsewhere: Bool = false) -> some View {
        if draft?.about == .note(n.id) { writer }
        else { NoteCard(note: n, isElsewhere: isElsewhere) { a in if a.into != nil { withAnimation(Motion.unless(still)) { remarks.begin(a, in: n, of: row) } } else { press(a) } } }
    }
}

private struct LineRow: View, Equatable {
    let line: Changes.Line
    let digits: Int
    /// Of the lines that changed together.
    let isFirst: Bool, isLast: Bool
    let isAt: Bool, canSay: Bool
    let say: () -> Void
    @ScaledMetric(relativeTo: .caption2) private var digit: CGFloat = 6.8

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.line == b.line && a.digits == b.digits && a.isFirst == b.isFirst && a.isLast == b.isLast && a.isAt == b.isAt && a.canSay == b.canSay
    }
    private var ink: Color? { line.kind == .added ? .green : line.kind == .removed ? .red : nil }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(String(line.new ?? line.old ?? 0)).font(.caption2.monospaced()).foregroundStyle(Color.detail).lineLimit(1)
                .frame(width: CGFloat(digits) * digit + 4, alignment: .trailing)
            // Not by the colour alone.
            Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : " ").foregroundStyle(ink ?? Color.detail).frame(width: 18)
            Text(text).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.caption.monospaced()).foregroundStyle(Color.text)
        .padding(.vertical, 3).padding(.trailing, 8)
        .background { shape.fill(ink?.opacity(0.16) ?? .clear) }
        .overlay { if isAt { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.text.opacity(0.5)).allowsHitTesting(false) } }
        .contentShape(.rect)
        .onTapGesture { if canSay { say() } }
        .contextMenu {
            if canSay { Button("Comment", systemImage: "plus.bubble", action: say) }
            Button("Copy Line", systemImage: "document.on.document") { copy(line.text) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(isAt ? .isSelected : [])
        .accessibilityAction(named: "Comment") { if canSay { say() } }
    }
    private var spoken: Text {
        let n = line.new ?? line.old ?? 0
        return switch line.kind {
        case .added: Text("Added, line \(n): \(line.text)")
        case .removed: Text("Removed, line \(n): \(line.text)")
        default: Text("Line \(n): \(line.text)")
        }
    }
    private var shape: UnevenRoundedRectangle {
        .init(topLeadingRadius: isFirst ? 8 : 0, bottomLeadingRadius: isLast ? 8 : 0, bottomTrailingRadius: isLast ? 8 : 0, topTrailingRadius: isFirst ? 8 : 0, style: .continuous)
    }
    /// What changed in the line stands out in it.
    private var text: AttributedString {
        // Longer than this it is no text that anybody wrote, and laying it out
        // would take seconds.
        let all = Array(line.text.prefix(2_000))
        func piece(_ r: Range<Int>) -> AttributedString { AttributedString(String(all[r]).replacingOccurrences(of: "\t", with: "    ")) }
        guard let c = line.changed?.clamped(to: 0..<all.count), !c.isEmpty, let ink else { return piece(0..<all.count) }
        var middle = piece(c)
        middle.backgroundColor = ink.opacity(0.3)
        return piece(0..<c.lowerBound) + middle + piece(c.upperBound..<all.count)
    }
}

/// Lines that are the same, and aren't shown.
private struct Gap: View {
    let line: Changes.Line
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "ellipsis")
            Text("\(line.skipped) lines").monospacedDigit().fixedSize()
            if !line.text.isEmpty { Text(line.text).font(.caption2.monospaced()).lineLimit(1) }
        }
        .font(.caption2).foregroundStyle(Color.detail)
        .padding(.horizontal, 8).padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

private struct NoteCard: View {
    let note: BlockView.Note
    /// Its line isn't among those that are shown.
    let isElsewhere: Bool
    let press: (BlockView.Action) -> Void
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: BlockView.symbol(note.icon) ?? "bubble").font(.footnote).foregroundStyle(Color.detail)
            VStack(alignment: .leading, spacing: 2) {
                Text(note.text).font(.subheadline).foregroundStyle(Color.text).textSelection(.enabled)
                let about = [isElsewhere ? note.line.map { String(localized: "Line \($0)") } : nil, note.detail].compactMap(\.self)
                if !about.isEmpty { Text(about.joined(separator: " · ")).font(.caption).foregroundStyle(Color.detail) }
            }
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            if let all = note.actions, !all.isEmpty {
                Menu { ForEach(Array(all.enumerated()), id: \.offset) { _, a in BlockButton(action: a) { press(a) } } } label: {
                    Image(systemName: "ellipsis").font(.footnote.weight(.semibold)).foregroundStyle(Color.detail).frame(width: 44, height: 44).contentShape(.rect)
                }
                .accessibilityLabel("Actions").padding(.vertical, -13).padding(.trailing, -12)
            }
        }
        .modifier(SaidCard())
        .accessibilityElement(children: .contain).accessibilityLabel("Comment")
    }
}

/// Where something is written about a line: below it, so that both are in sight.
private struct Writer: View {
    @Binding var text: String
    let canSend: Bool
    let cancel: () -> Void, send: () -> Void
    @FocusState private var isIn: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Comment", text: $text, axis: .vertical).lineLimit(1...8).font(.subheadline).foregroundStyle(Color.text).focused($isIn)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Cancel", action: cancel).buttonStyle(WordStyle())
                Button("Comment", action: send).buttonStyle(WordStyle(isMain: true)).disabled(!canSend).keyboardShortcut(.return, modifiers: .command)
            }
        }
        .modifier(SaidCard())
        .onAppear { isIn = true }
    }
}

/// A word to touch, in the text.
struct WordStyle: ButtonStyle {
    var isMain = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(minHeight: 36)
            .foregroundStyle(isMain ? scheme == .dark ? Color.black : .white : Color.text)
            .background(isMain ? Color.text : Color.text.opacity(0.1), in: .capsule)
            .opacity(isEnabled ? c.isPressed ? 0.7 : 1 : 0.35)
            // As high as a finger needs, without looking so.
            .padding(.vertical, 4).contentShape(.rect)
    }
}

private struct SaidCard: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.horizontal, 14).padding(.vertical, 12)
            .background { RowFill().clipShape(.rect(cornerRadius: 14, style: .continuous)) }
            .padding(.vertical, 6).padding(.leading, 16)
    }
}
