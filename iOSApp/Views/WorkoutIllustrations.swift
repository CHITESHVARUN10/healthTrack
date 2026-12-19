import SwiftUI
import WatchTrackKit

/// A tap selects the nearest petal. Older watches and manually entered sets
/// still get a count, but never display an inferred duration.
struct RepPrint: View {
    @Environment(\.trainingTheme) private var theme
    let count: Int
    var durations: [Double] = []
    @State private var selected: Int?

    @State private var page = 0

    var body: some View {
        let capacity = ImprintBloom.capacity
        let end = max(0, count - page * capacity)
        let start = max(0, end - capacity)
        let visible = end - start
        let times = durations.count == count ? Array(durations[start..<end]) : []
        let focus = selected.flatMap { times.indices.contains($0) ? $0 : nil }
        VStack(spacing: 4) {
            GeometryReader { proxy in
                let side = proxy.size.width
                ZStack {
                    ImprintBloom(count: visible, durations: times, selected: focus)
                    VStack(spacing: 0) {
                        if let focus {
                            Text(WorkoutFormat.number(times[focus], digits: 2)).font(theme.figure(side * 0.12))
                            Text("seconds").font(.caption.bold())
                        } else {
                            Text("\(count)").font(theme.figure(side * (count > 9 ? 0.24 : 0.29))).tracking(-side * 0.012)
                            Text(count == 1 ? "rep" : "reps").font(.imprint(side * 0.055, .medium)).foregroundStyle(Color.printMuted)
                        }
                    }
                    .lineLimit(1).minimumScaleFactor(0.4).frame(width: side * 0.32)
                }
                .contentShape(Circle())
                .onTapGesture { point in
                    let x = point.x - side / 2, y = point.y - side / 2
                    let turn = 2 * Double.pi
                    let angle = (atan2(x, -y) + 0.22 + turn).truncatingRemainder(dividingBy: turn)
                    let index = Int((angle / ImprintBloom.pitch(visible)).rounded()) % max(6, visible)
                    selected = index != focus && times.indices.contains(index) && hypot(x, y) > side * 0.15 ? index : nil
                }
            }.aspectRatio(1, contentMode: .fit)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(count) reps")
            .accessibilityValue(times.enumerated().map { "Rep \(start + $0.offset + 1), \(WorkoutFormat.number($0.element)) seconds" }.joined(separator: ", "))
            if !times.isEmpty {
                Text(focus.map { "Rep \(start + $0 + 1) of \(count) · Tap again to reset" } ?? "Tap a petal to see its rep time")
                    .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                if count > capacity {
                    HStack {
                        Button("Earlier reps", systemImage: "chevron.left") { page += 1; selected = nil }
                            .disabled(start == 0).frame(width: 44, height: 44)
                        Text("Reps \(start + 1)–\(end)").font(.footnote.bold())
                        Button("Later reps", systemImage: "chevron.right") { page -= 1; selected = nil }
                            .disabled(page == 0).frame(width: 44, height: 44)
                    }.labelStyle(.iconOnly)
                }
            }
        }
        .onChange(of: count) { selected = nil; page = 0 }
    }
}

struct SetReadings: View {
    @Environment(\.trainingTheme) private var theme
    let snapshot: LiveSnapshot

    var body: some View {
        let times = snapshot.repDurations ?? []
        let tempo = times.isEmpty ? "–" : WorkoutFormat.number(times.reduce(0, +) / Double(times.count), digits: 1)
        AdaptiveRow {
            reading("Heart rate", "heart", snapshot.heartRate.map { WorkoutFormat.number($0, digits: 0) } ?? "–", "bpm")
            reading("Tempo", "metronome", tempo, "s/rep")
            reading("Last load", "dumbbell", snapshot.loggedSets.last.map { WorkoutFormat.number($0.weight) } ?? "–", snapshot.unit.rawValue)
        }.padding(.vertical, 10)
    }

    private func reading(_ label: String, _ symbol: String, _ value: String, _ unit: String) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: symbol).foregroundStyle(Color.printAccent)
                Text(label).foregroundStyle(Color.printMuted)
            }.font(.imprint(14))
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.imprint(26, .heavy)).tracking(-1)
                Text(unit).font(.imprint(13)).foregroundStyle(Color.printMuted)
            }
        }.lineLimit(1).minimumScaleFactor(0.65).frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }
}

struct ClimbReadout: View {
    @Environment(\.trainingTheme) private var theme
    let snapshot: LiveSnapshot

    var body: some View {
        let count = snapshot.liveReps
        let target = max(1, snapshot.loggedSets.last?.reps ?? 10)
        let progress = Double(count) / Double(target)
        VStack(spacing: 9) {
            TrailScene(progress: progress, showSky: true)
                .aspectRatio(1.01, contentMode: .fit)
                .overlay(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Set \(snapshot.setNumber)")
                            Spacer()
                            HeartReading(bpm: snapshot.heartRate)
                        }.font(.subheadline.bold())
                        Text(snapshot.exerciseName ?? "Exercise").font(theme.heading(44))
                            .lineLimit(1).minimumScaleFactor(0.45)
                    }.foregroundStyle(TrainingTheme.midnight).padding(.horizontal, 22).padding(.top, 14)
                }
                .padding(.horizontal, -22).padding(.top, -14)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(count)").font(theme.figure(72))
                Text("/ \(target) reps").font(theme.heading(24))
                Spacer()
                Label(count >= target ? "Summit!" : "\(target - count) left", systemImage: "flag.fill")
                    .font(theme.heading(18)).foregroundStyle(TrainingTheme.gold)
            }.lineLimit(1).minimumScaleFactor(0.5)
            let steps = min(target, 30)
            HStack(spacing: 4) {
                ForEach(0..<steps, id: \.self) { i in
                    let lit = Double(i + 1) <= progress * Double(steps) + 0.0001
                    Rectangle().fill(lit ? TrainingTheme.mint : theme.panel)
                        .overlay(alignment: .bottom) { Color.black.opacity(0.25).frame(height: 4) }
                }
            }.frame(height: 18).accessibilityHidden(true)
        }
    }
}

struct RecoveryScene: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(PhoneAppModel.self) private var model
    let end: Date
    let reps: Int
    var fullPage = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tick in
            let left = max(0, end.timeIntervalSince(tick.date))
            let bloom = theme.id == .imprint
            ZStack(alignment: bloom ? .center : .top) {
                if bloom {
                    RestRipple(fraction: left / Double(max(1, model.profile.defaultRestSeconds)), reps: reps)
                        .padding(fullPage ? 0 : 8).background(fullPage ? .clear : TrainingTheme.iris, in: RoundedRectangle(cornerRadius: 36))
                } else {
                    TrailScene(progress: 0, camp: true).clipShape(PixelKey())
                }
                VStack(spacing: 0) {
                    if !fullPage { Text("REST").font(.caption.bold()).tracking(2) }
                    Text(WorkoutFormat.time(ceil(left))).font(theme.figure(fullPage ? 60 : bloom ? 46 : 58)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5)
                    if fullPage { Text("rest left").font(.imprint(17, .medium)) }
                }.foregroundStyle(bloom ? .white : TrainingTheme.cream)
                    .frame(maxWidth: bloom ? 140 : .infinity).padding(.top, bloom ? 0 : 14)
            }
            .aspectRatio(1, contentMode: .fit).frame(maxWidth: 340).frame(maxWidth: .infinity)
        }
    }
}
