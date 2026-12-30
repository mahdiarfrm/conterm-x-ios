import SwiftUI

/// Where something is typed for a block, at the thumb: what its view has a
/// field for, or for a moment what one of its actions asks for.
struct BlockEntry: View {
    /// What is asked for, and about what. Without it the field is the block's own.
    let asked: (title: String, about: String)?
    let title: String
    @Binding var text: String
    let send: () -> Void, cancel: () -> Void
    @FocusState private var isIn: Bool

    private var isEmpty: Bool { text.allSatisfy(\.isWhitespace) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let asked {
                HStack(spacing: 6) {
                    Text(asked.title).font(.caption.weight(.semibold)).foregroundStyle(Color.text)
                    Text(asked.about).font(.caption).foregroundStyle(Color.detail).lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Cancel", systemImage: "xmark", action: cancel).labelStyle(.iconOnly).font(.caption.weight(.bold)).foregroundStyle(Color.detail)
                        .frame(width: 44, height: 32).contentShape(.rect)
                }
                .padding(.leading, 16).padding(.top, 4)
            }
            HStack(alignment: .bottom, spacing: 4) {
                TextField(title, text: $text, axis: .vertical).lineLimit(1...6).focused($isIn).submitLabel(.send)
                    .padding(.leading, 16).padding(.vertical, 11)
                    // Return in a field of several lines is a line of its own;
                    // here one thing after the other is written down.
                    .onChange(of: text) { old, now in
                        guard isIn, now.count == old.count + 1, now.indices.contains(where: { i in
                            now[i].isNewline && String(now[..<i] + now[now.index(after: i)...]) == old
                        }) else { return }
                        text = old
                        submit()
                    }
                Button("Send", systemImage: "arrow.up", action: submit).labelStyle(.iconOnly).font(.subheadline.weight(.bold))
                    .foregroundStyle(isEmpty ? Color.detail : Color.text).frame(width: 44, height: 44).contentShape(.circle).disabled(isEmpty)
            }
        }
        .buttonStyle(Pressed(depth: 0.9))
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22, style: .continuous))
        .onChange(of: asked?.about) { _, now in if now != nil { isIn = true } }
    }
    private func submit() { if !isEmpty { send() } }
}
