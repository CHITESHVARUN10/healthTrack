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
    /// Location isn't allowed, so there will be no map.
    var locationOff = false
    var toggle: () -> Void = {}
    var end: () async -> Void = {}
    @State private var confirmEnd = false
    @State private var ending = false

    private var state: String {
        if paused { return "Paused" }
        if locationOff { return "Location is off" }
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
                    .fitLine(Wrist.heading).foregroundStyle(paused || waitingForGPS ? TrainingTheme.gold : TrainingTheme.lilac)
                    .padding(.horizontal, 4)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(WorkoutFormat.number(distance / 1000))
                        .fitLine(.imprint(Wrist.compact ? 33 : 43, .heavy)).tracking(-1.4).monospacedDigit()
                    Text("km").font(W.title).foregroundStyle(Wrist.secondary)
                }.accessibilityElement(children: .combine)
                    .accessibilityLabel("Distance \(WorkoutFormat.number(distance / 1000)) kilometres")
                HStack(spacing: 6) {
                    Text(pace.map { "\(WorkoutFormat.time($0)) /km" } ?? "– /km")
                        .accessibilityLabel(pace.map { "Pace \(WorkoutFormat.time($0)) per kilometre" } ?? "Pace unavailable")
                    Circle().fill(Wrist.secondary).frame(width: 3, height: 3)
                    Text(WorkoutFormat.time(elapsed)).accessibilityLabel("Elapsed \(WorkoutFormat.time(elapsed))")
                }.glance(W.note).monospacedDigit().foregroundStyle(W.ink)
                PaceWaves(pace: pace).padding(.horizontal, -Wrist.inset).padding(.bottom, 4)
                HStack(spacing: 6) {
                    Button(action: toggle) { WristKey(title: paused ? "Resume" : "Pause", primary: true) }
                    Button { confirmEnd = true } label: {
                        WristKey(title: ending ? "Ending…" : "End")
                    }.accessibilityLabel("End workout")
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
                .padding(.vertical, theme.id == .imprint ? 5 : 0)
        }
    }
}
