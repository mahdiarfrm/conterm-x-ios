import SwiftUI

/// In Settings: what is told while the app isn't in front.
struct AlertSettings: View {
    @AppStorage(Watcher.alertsKey) private var alerts = true
    @AppStorage(Watcher.liveKey) private var live = true
    @State private var watcher = Watcher.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var open

    private var isDenied: Bool { watcher.permission == .denied }
    var body: some View {
        Section {
            Toggle("Notifications", isOn: $alerts).onChange(of: alerts) { watcher.changed() }
            if alerts, isDenied { allow(UIApplication.openNotificationSettingsURLString) }
            Toggle("Live Activity", isOn: $live).onChange(of: live) { watcher.changed() }
            if live, !watcher.liveAllowed { allow(UIApplication.openSettingsURLString) }
        } header: { Text("Agents").modifier(Headed()) } footer: {
            Text("When an agent is done or waits for you, and how long it has worked, on the Lock Screen and in the Dynamic Island. iOS stops the app soon after you leave it; from then on it looks only now and then, and the Live Activity says when it last did.")
        }
        .task(id: phase) { await watcher.readPermission() }
    }
    private func allow(_ url: String) -> some View {
        Button { URL(string: url).map { open($0) } } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Allow in iOS Settings")
                Text("They are turned off there for Conterm X.").font(.footnote).foregroundStyle(Color.detail)
            }
        }
    }
}
