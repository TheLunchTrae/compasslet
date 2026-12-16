import ActivityKit
import CompassCore
import SwiftUI
import WidgetKit

@main
struct CompassLiveActivityBundle: WidgetBundle {
  var body: some Widget {
    CompassActivityWidget()
  }
}

struct CompassActivityWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: CompassActivityAttributes.self) { context in
      ActivityCard(context: context)
    } dynamicIsland: { context in
      DynamicIsland {
        // The island's regions have fixed bounds, so its reading is smaller than the Lock
        // Screen's, and the text size doesn't change it.
        DynamicIslandExpandedRegion(.center) {
          CompassActivityView(state: context.state, isStale: context.isStale)
        }
      } compactLeading: {
        // The trailing readout speaks the whole state; the icon is decorative.
        Image(systemName: "location.north").accessibilityHidden(true)
      } compactTrailing: {
        ActivityCompactReadout(context: context)
      } minimal: {
        Image(systemName: "location.north")
          .accessibilityLabel(
            CompassActivityView.accessibilitySummary(state: context.state, isStale: context.isStale)
          )
      }
    }
    .supplementalActivityFamilies([.small])
  }
}

private struct ActivityCard: View {
  let context: ActivityViewContext<CompassActivityAttributes>
  @Environment(\.activityFamily) private var family

  var body: some View {
    let isSmall = family == .small
    CompassActivityCard(state: context.state, isStale: context.isStale, isSmall: isSmall)
      // The Lock Screen card draws its own see-through backdrop, so the system tint is clear
      // there. The small card in CarPlay and the Apple Watch Smart Stack keeps the system's.
      .lockScreenBackdrop(isActive: !isSmall)
      .activityBackgroundTint(isSmall ? nil : Color.clear)
      .activitySystemActionForegroundColor(isSmall ? nil : Color.primary)
  }
}

private struct ActivityCompactReadout: View {
  let context: ActivityViewContext<CompassActivityAttributes>

  var body: some View {
    let presentation = CompassActivityReading(state: context.state, isStale: context.isStale)
    Text(presentation.compactBearing)
      .font(.caption).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
      // Always the largest standard size, like the Live Activity's other readings: the compact
      // island has fixed bounds, and an accessibility size wouldn't fit them.
      .dynamicTypeSize(.xxxLarge)
      .accessibilityLabel(
        CompassActivityView.accessibilitySummary(state: context.state, isStale: context.isStale))
  }
}
