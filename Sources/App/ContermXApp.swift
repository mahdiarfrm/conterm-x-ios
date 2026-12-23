import SwiftUI

@main
struct ContermXApp: App {
    @State private var terminal = Self.makeTerminal()

    init() {
        Offer.clear()
        #if DEBUG
        Staging.look()
        #endif
    }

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
            .modifier(Looked())
            #if DEBUG
            .modifier(Staging.Zoomed())
            #endif
        }
        .commands { AppCommands() }
    }
}
