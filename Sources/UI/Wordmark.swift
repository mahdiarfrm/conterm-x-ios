import SwiftUI

/// The name as artwork, in one colour.
struct Wordmark: View {
    /// The size of the artwork.
    static let art = CGSize(width: 1190, height: 380)
    var height: CGFloat = 56
    var body: some View {
        ZStack {
            Image("WordmarkX").resizable()
            Image("Wordmark").resizable().foregroundStyle(.primary)
        }
        .frame(width: height * Self.art.width / Self.art.height, height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Conterm X").accessibilityAddTraits(.isImage)
    }
}
