import ActivityKit
import SwiftUI
import WidgetKit

@main
struct ContermXLive: WidgetBundle {
    var body: some Widget { AgentsActivity() }
}

struct AgentsActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LiveAttributes.self) { c in
            LiveCard(state: c.state, isStale: c.isStale)
                .activityBackgroundTint(.black.opacity(0.72)).activitySystemActionForegroundColor(.white)
                .widgetURL(c.state.rows.first?.url)
        } dynamicIsland: { c in
            let first = c.state.rows.first, isLive = !c.isStale && c.state.asOf == nil
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    if let first { LiveMark(icon: first.icon, size: 26).frame(width: 28).frame(maxHeight: .infinity) }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let first { LiveTime(row: first, isLive: isLive).font(.title3.weight(.medium)).modifier(TimeWidth(row: first, isLive: isLive, width: 72)).frame(maxHeight: .infinity) }
                }
                DynamicIslandExpandedRegion(.center) {
                    if let first { LiveTitle(row: first, asOf: c.state.asOf) }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if c.state.rows.count > 1 { LiveOthers(state: c.state, isLive: isLive).padding(.top, 8) }
                }
            } compactLeading: {
                if let first { LiveMark(icon: first.icon, size: 18).padding(.leading, 2) }
            } compactTrailing: {
                LiveTrailing(state: c.state, isLive: isLive)
            } minimal: {
                LiveMinimal(state: c.state)
            }
            .keylineTint(first?.phase == .waiting ? .orange : nil)
            .widgetURL(first?.url)
        }
    }
}
