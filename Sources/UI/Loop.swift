import SwiftUI

/// Draws again for as long as it can be seen: not in the background, nor
/// scrolled away; slower when the battery is low; one still picture, that
/// fades, for who asked for less motion.
struct Loop<Content: View>: View {
    /// Frames a second; nil is as many as the screen shows.
    var rate: Double?
    /// The picture that says it all by itself.
    var still = 0.0
    @ViewBuilder let content: (Double) -> Content
    @State private var seen = true
    @State private var power = Power.shared
    @State private var faded = false
    @State private var began = Date()
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if calm {
                content(still).opacity(faded ? 0.45 : 1)
                    .onAppear { withAnimation(.easeInOut(duration: 1.4).repeatForever()) { faded = true } }
            } else {
                TimelineView(.animation(minimumInterval: power.isLow ? 1 / 15 : rate.map { 1 / $0 }, paused: !seen || phase == .background)) {
                    content($0.date.timeIntervalSince(began) * (power.isLow ? 0.6 : 1))
                }
            }
        }
        .onScrollVisibilityChange(threshold: 0.01) { seen = $0 }
        .onAppear { seen = true }.onDisappear { seen = false }
    }
}

@MainActor @Observable
final class Power {
    static let shared = Power()
    private(set) var isLow = ProcessInfo.processInfo.isLowPowerModeEnabled
    private init() {
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Power.shared.isLow = ProcessInfo.processInfo.isLowPowerModeEnabled }
        }
    }
}

