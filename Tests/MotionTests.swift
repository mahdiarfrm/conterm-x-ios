import SwiftUI

@MainActor func keysAndPanes() {
    let all = ["a", "b", "c"], goes = { SessionModel.goesOn(from: $0, to: $1, in: $2) }
    check(goes("a", "b", all) && !goes("c", "a", all), "a pane comes from the side it is on")
    check(goes("x", "b", all) && !goes("x", "c", all), "after a closed one the next follows, or at the end the one before")

    // The darkest and the lightest there is in the middle of a key: the symbol
    // and what is behind it.
    func range(_ v: some View, _ scheme: ColorScheme) -> (dark: Double, light: Double, edge: Double) {
        let ground = Color(white: scheme == .dark ? 0.16 : 0.92)
        let r = ImageRenderer(content: v.frame(width: 44, height: KeyRow.height).background(ground).environment(\.colorScheme, scheme))
        r.scale = 2
        guard let i = r.cgImage else { return (0, 0, 0) }
        let w = i.width, h = i.height
        var px = [UInt8](repeating: 0, count: w * h)
        px.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?
                .draw(i, in: .init(x: 0, y: 0, width: w, height: h))
        }
        let middle = (h / 4..<h * 3 / 4).flatMap { y in (w / 4..<w * 3 / 4).map { Double(px[y * w + $0]) / 255 } }
        return (middle.min() ?? 0, middle.max() ?? 0, Double(px[h / 2 * w + 8]) / 255)
    }
    for scheme in [ColorScheme.dark, .light] {
        for s in ["control", "shift", "command", "option"] {
            let on = range(KeyFace(symbol: s).modifier(Latched(isOn: true)), scheme), off = range(KeyFace(symbol: s).modifier(Latched(isOn: false)), scheme)
            check(on.light - on.dark > 0.7 && (on.edge > 0.8) == (scheme == .dark) && off.light - off.dark > 0.6, "\(s), latched and not, can be read in \(scheme)", "\(on) \(off)")
        }
    }
    if env["CX_TEST_OLD_LATCH"] != nil {
        for scheme in [ColorScheme.dark, .light] {
            print("old latch \(scheme)", range(KeyFace(symbol: "shift").background { Capsule().fill(.primary.opacity(0.9)).padding(.vertical, 5) }.foregroundStyle(Color(uiColor: .systemBackground)), scheme))
        }
    }
}

func finding() {
    let all = ["New Tab", "Next Terminal", "api tests", "Fix the login page", "Machines", "Résumé"]
    let f = { Finder.best(all, for: $0, title: { $0 }) }
    check(f("fix").first == "Fix the login page" && f("LOGIN").first == "Fix the login page", "the palette finds by any word, in any case")
    check(f("nt") == ["New Tab", "Next Terminal"] && f("t").contains("New Tab"), "and by first letters, the shorter first", "\(f("nt"))")
    check(f("resume") == ["Résumé"] && f("page fix") == ["Fix the login page"], "without accents and in any order")
    check(f("fix zebra").isEmpty && f("  ") == all, "every word has to fit, and none is everything")
    check(Finder.best([("a", "shop"), ("shop", "")], for: "shop", title: \.0, also: { [$0.1] }).map(\.0) == ["shop", "a"], "a title counts for more than a folder")
}
