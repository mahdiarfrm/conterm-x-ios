import Foundation

/// How far a program's cursor is from a place that was touched, in presses of
/// the left or right arrow. For programs that have neither asked for the mouse
/// nor mark their prompt: agents that draw their input in place.
enum CursorMove {
    /// Below zero is to the left; nil where there is nothing to move in. The
    /// rows are those shown, and cells count from zero.
    static func steps(from cursor: SurfaceController.Cell, to tap: SurfaceController.Cell, line: (Int) -> String?) -> Int? {
        guard let own = line(cursor.y) else { return nil }
        var top = cursor.y, bottom = cursor.y
        // An agent's input is between two lines across the screen.
        if let above = (1...40).first(where: { isRule(line(cursor.y - $0)) }), let below = (1...40).first(where: { isRule(line(cursor.y + $0)) }) {
            top = cursor.y - above + 1; bottom = cursor.y + below - 1
        } else {
            // Without them only the row of the prompt is sure to be the input.
            guard tap.y == cursor.y, let c = own.first, "❯›>".contains(c), own.dropFirst().first == " " else { return nil }
        }
        guard tap.y >= top, tap.y <= bottom else { return nil }
        // Two cells for the prompt, and as many before every further row.
        func length(_ y: Int) -> Int { count(line(y) ?? "", to: .max) }
        func place(_ c: SurfaceController.Cell) -> Int {
            // A space at the end isn't in the text, but the cursor is after it.
            c == cursor ? max(count(own, to: c.x), min(c.x - 2, length(c.y) + 1)) : count(line(c.y) ?? "", to: c.x)
        }
        let here = max(0, place(cursor)), there = place(tap)
        if tap.y == cursor.y { return there - here }
        // Between two rows is a return, or the space that a wrap took.
        let (upper, lower) = tap.y > cursor.y ? (cursor.y, tap.y) : (tap.y, cursor.y)
        let between = (upper..<lower).reduce(0) { $0 + length($1) + 1 }
        return tap.y > cursor.y ? between - here + there : -(between - there + here)
    }

    private static func isRule(_ s: String?) -> Bool {
        guard let s else { return false }
        return s.count >= 10 && s.prefix(10).allSatisfy { "─━╌═".contains($0) }
    }
    /// Characters after the prompt and before a cell. Some are two cells wide.
    private static func count(_ s: String, to x: Int) -> Int {
        var cell = 0, n = 0
        let end = s.lastIndex { !$0.isWhitespace }.map(s.index(after:)) ?? s.startIndex
        for c in s[..<end] {
            let next = cell + width(c)
            if next > x { break }
            if cell >= 2 { n += 1 }
            cell = next
        }
        return n
    }
    private static func width(_ c: Character) -> Int {
        guard let u = c.unicodeScalars.first else { return 1 }
        if c.unicodeScalars.contains(where: { $0.value == 0xFE0F }) || u.properties.isEmojiPresentation { return 2 }
        return switch u.value { case 0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE6F, 0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x20000...0x3FFFD: 2; default: 1 }
    }
}
