import Foundation

/// Follows the output to tell whether a full-screen program is shown: those
/// draw themselves anew when the size changes, and anything else doesn't.
/// libghostty has no question for it.
struct ScreenMode {
    private(set) var isFullScreen = false
    /// The start of a sequence that the next piece may end.
    private var rest: [UInt8] = []

    mutating func read(_ data: Data) {
        // Most output has no escape in it at all.
        guard !rest.isEmpty || data.contains(0x1B) else { return }
        let b = rest + data
        rest = []
        var i = 0
        while let e = b[i...].firstIndex(of: 0x1B) {
            guard e + 1 < b.count else { rest = [0x1B]; return }
            if b[e + 1] == UInt8(ascii: "c") { isFullScreen = false; i = e + 2; continue }
            guard b[e + 1] == UInt8(ascii: "[") else { i = e + 1; continue }
            guard let end = b[(e + 2)...].firstIndex(where: { !(0x20...0x3F).contains($0) }) else {
                // Longer than any real one, it isn't worth keeping.
                if b.count - e < 64 { rest = Array(b[e...]) }
                return
            }
            if b[end] == UInt8(ascii: "h") || b[end] == UInt8(ascii: "l"), b[e + 2] == UInt8(ascii: "?") {
                let modes = b[(e + 3)..<end].split(separator: UInt8(ascii: ";")).map { String(decoding: $0, as: UTF8.self) }
                if modes.contains(where: { ["47", "1047", "1049"].contains($0) }) { isFullScreen = b[end] == UInt8(ascii: "h") }
            }
            i = end
        }
    }
}
