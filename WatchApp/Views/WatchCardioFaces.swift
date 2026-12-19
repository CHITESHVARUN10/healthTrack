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
    var toggle: () -> Void = {}
    var end: () async -> Void = {}
    @State private var confirmEnd = false
    @State private var ending = false

    private var state: String {
        if paused { return "Paused" }
        if waitingForGPS { return "Waiting for GPS" }
        if sprinting { return "Sprint \(completed + 1)" }
        if mode == .sprintIntervals { return completed == 0 ? "Warm-up" : "Recovery" }
        return mode.isIndoor ? "Treadmill" : "Outdoor"
    }

    var body: some View {
        if !dim && theme.id == .imprint {
            VStack(spacing: 0) {
                WristPulse(pulse: pulse)
                Text(paused || waitingForGPS || mode == .sprintIntervals ? state : mode.displayName)
                    .fitLine(.system(size: 18, weight: .semibold))
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(WorkoutFormat.number(distance / 1000)).fitLine(.imprint(43, .heavy)).tracking(-1.8)
                    Text("km").font(W.title).foregroundStyle(W.detail)
                }
                Text((pace.map { "\(WorkoutFormat.time($0)) /km" } ?? "– /km") + " · " + WorkoutFormat.time(elapsed))
                    .fitLine(W.note).foregroundStyle(W.detail)
                PaceWaves(pace: pace).padding(.horizontal, -W.section).padding(.bottom, 5)
                HStack(spacing: 6) {
                    Button(action: toggle) {
                        Text(paused ? "Resume" : "Pause").fitLine(W.title).foregroundStyle(TrainingTheme.midnight)
                            .frame(maxWidth: .infinity, minHeight: 44).background(TrainingTheme.lilac, in: Capsule())
                    }
                    Button { confirmEnd = true } label: {
                        Text(ending ? "Ending…" : "End").fitLine(W.title).frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color(rgb: 0x272733), in: Capsule())
                    }
                }.buttonStyle(.plain).disabled(ending)
                .confirmationDialog("End workout?", isPresented: $confirmEnd, titleVisibility: .visible) {
                    Button("End workout", role: .destructive) {
                        guard !ending else { return }
                        ending = true
                        Task { await end(); ending = false }
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: W.gap) {
                IndexLine(state)
                Label(mode.isWalking ? "Walk" : mode == .sprintIntervals ? "Sprints" : "Run", systemImage: mode.symbol)
                    .glance(W.title).foregroundStyle(sprinting && !dim ? theme.plate : W.detail)
                if !dim {
                    ZStack(alignment: .top) {
                        TrailScene(progress: distance.truncatingRemainder(dividingBy: 1000) / 1000, camp: paused, showSky: true)
                            .clipShape(PixelKey())
                        Text("\(WorkoutFormat.number(distance / 1000)) km").fitLine(theme.figure(29))
                            .foregroundStyle(!paused ? TrainingTheme.midnight : .white)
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
