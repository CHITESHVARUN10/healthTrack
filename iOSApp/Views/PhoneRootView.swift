import SwiftUI
import WatchTrackKit

/// Placeholder. Replaced by the designed UI.
struct PhoneRootView: View {
    @Environment(LiveWorkoutMirror.self) private var live

    var body: some View {
        Text(live.snapshot?.dayTitle ?? "WatchTrack")
    }
}
