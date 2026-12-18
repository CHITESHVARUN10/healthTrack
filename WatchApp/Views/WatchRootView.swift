import SwiftUI
import WatchTrackKit

/// Placeholder. Replaced by the designed UI.
struct WatchRootView: View {
    @Environment(WatchAppModel.self) private var model
    @Environment(StrengthWorkoutController.self) private var strength

    var body: some View {
        VStack {
            Text(strength.isActive ? strength.phase.rawValue : "WatchTrack")
            Button("Start") { Task { await model.startSuggestedWorkout() } }
        }
    }
}
