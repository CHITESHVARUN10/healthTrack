import SwiftUI
import WatchTrackKit

struct WristCardio: View {
    @Environment(\.trainingTheme) private var theme
    let mode: CardioMode
    let distance: Double
    let pace: Double?
    let elapsed: TimeInterval
    let pulse: WristPulse
    let paused: Bool
    let sprinting: Bool
    let completed: Int
    let toggle: () -> Void
    @Environment(\.isLuminanceReduced) private var dim
    @Environment(\.dynamicTypeSize) private var type

    private var state: String {
        if paused { return "Paused" }
        if sprinting { return "Sprint \(completed + 1)" }
        if mode == .sprintIntervals { return completed > 0 ? "Recovery" : "Between sprints" }
        return mode.displayName
    }

    var body: some View {
        VStack(spacing: WatchTheme.tight) {
            HStack(spacing: WatchTheme.gap) {
                Image(systemName: paused ? "pause.fill" : sprinting ? "bolt.fill" : mode.symbol)
                Text(state)
            }.wristLine(WatchTheme.title)
                .foregroundStyle(dim ? WatchTheme.lowPower : sprinting && !paused ? theme.plate : theme.action)
            Text("\(Forge.number(distance / 1000)) km").wristFigure(theme.figure(WatchTheme.clockSize)).displayInk()
                .frame(maxHeight: .infinity)
                .accessibilityLabel("\(Forge.number(distance / 1000)) kilometres")
            HStack(spacing: WatchTheme.gap) {
                Text("\(pace.map(Forge.time) ?? "–:––") /km")
                    .accessibilityLabel(pace.map { "Pace, \(Forge.time($0)) per kilometre" } ?? "Waiting for pace")
                Spacer(minLength: WatchTheme.flush)
                Text(Forge.time(elapsed)).accessibilityLabel("Elapsed, \(Forge.time(elapsed))")
            }.wristLine(type.isAccessibilitySize ? WatchTheme.note : WatchTheme.reading)
            pulse.padding(.vertical, WatchTheme.gap)
            if !dim {
                Button(paused ? "Resume" : "Pause", action: toggle)
                    .buttonStyle(WristButton()).wristPrimary()
            }
        }.foregroundStyle(dim ? WatchTheme.lowPower : WatchTheme.ink)
    }
}

struct WristIntervals: View {
    let intervals: [CardioInterval]
    var body: some View {
        ForEach(intervals.indices.reversed(), id: \.self) { index in
            let interval = intervals[index]
            VStack(alignment: .leading, spacing: WatchTheme.tight) {
                WristRow(name: "Sprint \(index + 1)", value: Forge.time(interval.duration))
                Text("\(Int(interval.distanceMeters)) m at up to \(Forge.number(interval.peakSpeed * 3.6, digits: 1)) km/h")
                    .font(WatchTheme.note).foregroundStyle(WatchTheme.detail)
            }.accessibilityElement(children: .combine)
        }
    }
}
