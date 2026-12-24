#if DEBUG
import ActivityKit
import SwiftUI
import WatchTrackKit

/// `-liveReview`: draws the Live Activity views in-app (lock screen card, expanded island, compact pill)
/// for the theme given by `-reviewTheme`, so they can be checked without locking the simulator.
/// `-liveActivity`: also starts a real sample activity, to see it in the Dynamic Island.
struct LiveReview: View {
    let theme: AppTheme
    private let attributes = WorkoutActivityAttributes.sample

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                caption("Lock screen, resting")
                lock(.resting)
                caption("Lock screen, lifting")
                lock(.lifting)
                caption("Lock screen, finished")
                lock(.finished)
                caption("Dynamic Island, expanded")
                island(.resting)
                island(.lifting)
                caption("Compact and minimal")
                HStack(spacing: 14) {
                    compact(.resting)
                    compact(.lifting)
                    LiveMinimal(state: .sample(.resting, theme: theme))
                        .frame(width: 36, height: 36).background(.black, in: Circle())
                }.frame(maxWidth: .infinity)
            }
            .padding(14)
        }
        .background(Color(white: 0.16))
        .task {
            if ProcessInfo.processInfo.arguments.contains("-liveActivity") {
                _ = try? Activity.request(attributes: attributes, content: .init(state: .sample(.resting, theme: theme), staleDate: nil))
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
    }

    private func lock(_ phase: LiveState.Phase) -> some View {
        let state = LiveState.sample(phase, theme: theme)
        return LiveLockScreen(attributes: attributes, state: state)
            .background(LiveLook(theme).background)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func island(_ phase: LiveState.Phase) -> some View {
        let state = LiveState.sample(phase, theme: theme)
        return VStack(spacing: 8) {
            HStack(alignment: .top) {
                LiveIslandLeading(attributes: attributes, state: state)
                Spacer()
                LiveIslandCenter(attributes: attributes, state: state).padding(.top, 4)
                Spacer()
                LiveIslandTrailing(state: state)
            }
            LiveIslandBottom(state: state)
        }
        .padding(.horizontal, 22).padding(.vertical, 16)
        .background(.black, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
    }

    private func compact(_ phase: LiveState.Phase) -> some View {
        let state = LiveState.sample(phase, theme: theme)
        return HStack {
            LiveCompactLeading(state: state)
            Spacer(minLength: 70)
            LiveCompactTrailing(state: state)
        }
        .padding(.horizontal, 14).frame(height: 36)
        .background(.black, in: Capsule())
    }
}
#endif
