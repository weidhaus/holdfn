import ActivityKit
import SwiftUI
import WidgetKit

// The widget extension: the control and the Live Activity. Their views live
// in Shared/ (LiveActivity.swift) so the app can render them for inspection.

@main
struct HoldFnWidgets: WidgetBundle {
    var body: some Widget {
        RecordingControl()
        RecordingLiveActivity()
    }
}

/// HoldFn Recording (§6.3): one button for Control Center, the Lock Screen and
/// the Action button. A button, not a toggle: a toggle keeps showing "on"
/// after the app is killed.
struct RecordingControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.holdfn.HoldFn.record") {
            ControlWidgetButton(action: RecordOrStopIntent()) {
                Label("HoldFn Recording", systemImage: "mic")
            }
        }
        .displayName("HoldFn Recording")
        .description("Starts a recording, or stops the one that is running.")
    }
}

struct RecordingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecordingActivityAttributes.self) { context in
            LockScreenView(state: context.state)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { IslandMark().frame(width: 36, height: 36) }
                DynamicIslandExpandedRegion(.trailing) { IslandTime(state: context.state) }
            } compactLeading: {
                IslandMark()
            } compactTrailing: {
                IslandTime(state: context.state)
            } minimal: {
                IslandMark()
            }
            .keylineTint(BrandMark.ocean)
        }
    }
}
