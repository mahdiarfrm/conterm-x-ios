import SwiftUI

@main
struct ContermXApp: App {
    @State private var terminal = Self.makeTerminal()

    private static func makeTerminal() -> Ghostty.App? {
        guard let c = Ghostty.Config(settings: Ghostty.Config.colors(dark: true)) else { return nil }
        return Ghostty.App(config: c)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let terminal { RootView(app: terminal) }
                else { ContentUnavailableView("The Terminal Can't Start", systemImage: "terminal", description: Text("This device doesn't support it.")) }
            }
            .tint(.primary)
            #if DEBUG
            .modifier(Staged())
            #endif
        }
    }
}
