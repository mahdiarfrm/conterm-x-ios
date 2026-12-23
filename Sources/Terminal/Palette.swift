import UIKit

/// The colours of a terminal, the same as on the Mac.
struct Palette {
    var background, foreground, cursor, cursorText, selection, selectionText: String
    var colors: [String]

    /// Tomorrow Night, which most terminals start with, on black.
    static let dark = Palette(
        background: "000000", foreground: "ffffff", cursor: "ffffff", cursorText: "000000", selection: "3f3f46", selectionText: "ffffff",
        colors: ["1d1f21", "cc6666", "b5bd68", "f0c674", "81a2be", "b294bb", "8abeb7", "c5c8c6",
                 "7c7c7c", "d54e53", "b9ca4a", "e7c547", "7aa6da", "c397d8", "70c0b1", "eaeaea"])
    static let light = Palette(
        background: "ffffff", foreground: "1c1c1e", cursor: "1c1c1e", cursorText: "ffffff", selection: "d4d4da", selectionText: "1c1c1e",
        colors: ["1c1c1e", "c4302b", "23803c", "8a6100", "1f5fbf", "8a3ab0", "0f7a85", "6a6a72",
                 "6e6e78", "a82520", "1a6b30", "735000", "174e9e", "732d94", "0b656e", "3a3a3e"])

    var settings: [String] {
        ["background = \(background)", "foreground = \(foreground)", "cursor-color = \(cursor)", "cursor-text = \(cursorText)",
         "selection-background = \(selection)", "selection-foreground = \(selectionText)"]
            + colors.enumerated().map { "palette = \($0)=#\($1)" }
    }

    private static func parts(_ hex: String) -> [Double] {
        let n = Int(hex, radix: 16) ?? 0
        return [n >> 16 & 255, n >> 8 & 255, n & 255].map { Double($0) / 255 }
    }
    static func color(_ hex: String) -> UIColor { let p = parts(hex); return UIColor(red: p[0], green: p[1], blue: p[2], alpha: 1) }
    /// As WCAG counts it, 1 to 21.
    static func contrast(_ a: String, _ b: String) -> Double {
        func light(_ h: String) -> Double {
            let p = parts(h).map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * p[0] + 0.7152 * p[1] + 0.0722 * p[2]
        }
        let l = [light(a), light(b)].sorted()
        return (l[1] + 0.05) / (l[0] + 0.05)
    }
}
