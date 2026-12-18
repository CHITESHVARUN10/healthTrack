import ActivityKit
import SwiftUI
import WidgetKit

@main
struct WatchTrackLiveBundle: WidgetBundle {
    var body: some Widget {
        WorkoutLiveActivity()
    }
}

/// Lock screen and Dynamic Island for a workout running on the watch. Drawn in the theme chosen in Settings.
struct WorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            let look = LiveLook(context.state.theme)
            LiveLockScreen(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(look.background)
                .activitySystemActionForegroundColor(look.ink)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LiveIslandLeading(attributes: context.attributes, state: context.state).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    LiveIslandTrailing(state: context.state).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    LiveIslandCenter(attributes: context.attributes, state: context.state)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    LiveIslandBottom(state: context.state).padding(.horizontal, 4)
                }
            } compactLeading: {
                LiveCompactLeading(state: context.state)
            } compactTrailing: {
                LiveCompactTrailing(state: context.state)
            } minimal: {
                LiveMinimal(state: context.state)
            }
            .keylineTint(LiveLook(context.state.theme, island: true).work)
        }
    }
}

#if DEBUG
#Preview("Rest", as: .content, using: WorkoutActivityAttributes.sample) {
    WorkoutLiveActivity()
} contentStates: {
    LiveState.sample(.resting, theme: .imprint)
    LiveState.sample(.lifting, theme: .switchback)
}
#endif
