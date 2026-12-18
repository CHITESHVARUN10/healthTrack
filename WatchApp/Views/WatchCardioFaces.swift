import SwiftUI
import WatchTrackKit

struct CardioFace: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.isLuminanceReduced) private var dim
    let mode: CardioMode
    let distance: Double
    let pace: Double?
    let elapsed: TimeInterval
    let pulse: PulseLine
    let paused: Bool
    let sprinting: Bool
    let completed: Int
    /// Outdoor session with no GPS fix yet.
    var waitingForGPS = false

    private var state: String {
        if paused { return "Paused" }
        if waitingForGPS { return "Waiting for GPS" }
        if sprinting { return "Sprint \(completed + 1)" }
        if mode == .sprintIntervals { return completed == 0 ? "Warm-up" : "Recovery" }
        return mode.isIndoor ? "Treadmill" : "Outdoor"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: W.gap) {
            IndexLine(state)
            Label(mode.isWalking ? "Walk" : mode == .sprintIntervals ? "Sprints" : "Run", systemImage: mode.symbol)
                .glance(W.title).foregroundStyle(sprinting && !dim ? theme.plate : W.detail)
            if !dim {
                ZStack(alignment: theme.id == .switchback ? .top : .center) {
                    if theme.id == .switchback {
                        TrailScene(progress: distance.truncatingRemainder(dividingBy: 1000) / 1000, camp: paused, showSky: true)
                            .clipShape(PixelKey())
                    } else {
                        PaceWaves(pace: pace)
                    }
                    Text("\(WorkoutFormat.number(distance / 1000)) km").fitLine(theme.figure(theme.id == .switchback ? 29 : 41))
                        .foregroundStyle(theme.id == .switchback && !paused ? TrainingTheme.midnight : .white)
                        .shadow(color: theme.id == .imprint ? .black : .clear, radius: 2, y: 2)
                        .padding(.horizontal, W.space)
                }.frame(maxHeight: .infinity)
            } else {
                Reading(WorkoutFormat.number(distance / 1000), "km", size: W.dial).frame(maxHeight: .infinity)
                    .accessibilityLabel("Distance \(WorkoutFormat.number(distance / 1000)) kilometres")
            }
            if !dim {
                MetricLine(name: "Pace", value: pace.map { "\(WorkoutFormat.time($0)) /km" } ?? "–")
            }
            MetricLine(name: "Elapsed", value: WorkoutFormat.time(elapsed))
            pulse.padding(.top, W.gap)
        }
    }
}

struct CardioControls: View {
    let paused: Bool
    let toggle: () -> Void
    let end: () async -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: W.section) {
            IndexLine("Controls")
            Spacer(minLength: W.flush)
            Button(action: toggle) {
                ActionLine(title: paused ? "Resume" : "Pause", symbol: paused ? "play.fill" : "pause.fill")
            }.buttonStyle(.plain).handGestureShortcut(.primaryAction)
            EndWorkout(end: end)
            Spacer(minLength: W.flush)
        }
    }
}

struct IntervalList: View {
    @Environment(\.trainingTheme) private var theme
    let intervals: [CardioInterval]
    var body: some View {
        ForEach(intervals.indices.reversed(), id: \.self) { i in
            let sprint = intervals[i]
            VStack(alignment: .leading, spacing: W.gap) {
                HStack {
                    Text("Sprint \(i + 1)").foregroundStyle(theme.plate)
                    Spacer()
                    Text(WorkoutFormat.time(sprint.duration)).accessibilityLabel("Duration \(WorkoutFormat.time(sprint.duration))")
                }.glance(W.title)
                MetricLine(name: "Distance", value: "\(Int(sprint.distanceMeters)) m")
                MetricLine(name: "Peak", value: "\(WorkoutFormat.number(sprint.peakSpeed * 3.6, digits: 1)) km/h")
            }.accessibilityElement(children: .combine)
        }
    }
}
