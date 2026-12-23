import SwiftUI

/// The name as artwork, in one colour.
struct Wordmark: View {
    var height: CGFloat = 56
    var body: some View {
        ZStack {
            Image("WordmarkX").resizable()
            Image("Wordmark").resizable().foregroundStyle(.primary)
        }
        .frame(width: height * LetterX.art.width / LetterX.art.height, height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Conterm X").accessibilityAddTraits(.isImage)
    }
}

/// The X of the wordmark, cut out alone.
struct LetterX: View {
    /// The size of the artwork, and where the X is in it.
    static let art = CGSize(width: 1190, height: 380), place = CGRect(x: 836, y: 8, width: 344, height: 364)
    var height: CGFloat
    var body: some View {
        let k = height / Self.place.height
        Image("WordmarkX").resizable()
            .frame(width: Self.art.width * k, height: Self.art.height * k)
            .offset(x: -Self.place.minX * k, y: -Self.place.minY * k)
            .frame(width: Self.place.width * k, height: height, alignment: .topLeading).clipped()
            .accessibilityHidden(true)
    }
}
