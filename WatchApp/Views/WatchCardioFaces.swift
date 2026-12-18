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

    private var state: String {
        if paused { return "Paused" }
        if sprinting { return "Sprint \(completed + 1)" }
        if mode == .sprintIntervals { return completed == 0 ? "Warm-up" : "Recovery" }
        return mode.isIndoor ? "Treadmill" : "Outdoor"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: W.gap) {
            IndexLine(state)
            Label(mode.isWalking ? "Walk" : mode == .sprintIntervals ? "Sprints" : "Run", systemImage: mode.symbol)
                .glance(W.title).foregroundStyle(sprinting && !dim ? theme.plate : W.detail)
            Reading(Forge.number(distance / 1000), "km", size: W.dial).frame(maxHeight: .infinity)
                .accessibilityLabel("Distance \(Forge.number(distance / 1000)) kilometres")
            if !dim {
                MetricLine(name: "Pace", value: pace.map { "\(Forge.time($0)) /km" } ?? "–")
            }
            MetricLine(name: "Elapsed", value: Forge.time(elapsed))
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
                    Text(Forge.time(sprint.duration)).accessibilityLabel("Duration \(Forge.time(sprint.duration))")
                }.glance(W.title)
                MetricLine(name: "Distance", value: "\(Int(sprint.distanceMeters)) m")
                MetricLine(name: "Peak", value: "\(Forge.number(sprint.peakSpeed * 3.6, digits: 1)) km/h")
            }.accessibilityElement(children: .combine)
        }
    }
}
