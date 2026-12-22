import SwiftUI
import WatchTrackKit

/// Pair different workouts, never two sets from the same session. Only
/// complete sensor timings can identify the same rep on both prints.
struct TimedSetPair {
    let previous: SetRecord
    let current: SetRecord
    let unit: WeightUnit

    private struct Key: Hashable {
        let reps: Int
        let grams: Int
    }

    init?(exercise: String, records: [SessionRecord], unit: WeightUnit) {
        var recent: [Key: SetRecord] = [:]
        var best: (SetRecord, SetRecord)?
        for session in records.reversed() {
            let sets = session.entries.filter { $0.exerciseID == exercise }.flatMap(\.sets)
            var candidates: [Key: SetRecord] = [:]
            for set in sets.sorted(by: { $0.order < $1.order }) {
                guard (1...ImprintBloom.capacity).contains(set.reps),
                      let times = set.metrics?.repDurations, times.count == set.reps,
                      times.allSatisfy({ $0.isFinite && $0 > 0 }) else { continue }
                let grams = set.unit.convert(set.weight, to: .kg) * 1000
                guard let load = Int(exactly: grams.rounded()) else { continue }
                let key = Key(reps: set.reps, grams: load)
                if let newer = recent[key], newer.startedAt > (best?.1.startedAt ?? .distantPast) {
                    best = (set, newer)
                }
                candidates[key] = set
            }
            recent.merge(candidates) { newer, _ in newer }
        }
        guard let best else { return nil }
        self.previous = best.0
        self.current = best.1
        self.unit = unit
    }

    var caption: String {
        "\(current.reps) reps at \(WorkoutFormat.number(current.unit.convert(current.weight, to: unit))) \(unit.rawValue)"
    }
}

struct ImprintComparison: View {
    @Environment(\.trainingTheme) private var theme
    let name: String
    let pair: TimedSetPair
    @State private var selected: Int?
    @Environment(\.colorScheme) private var mode
    private var latestInk: Color { mode == .dark ? TrainingTheme.cyan : TrainingTheme.iris }

    var body: some View {
        let before = pair.previous.metrics?.repDurations ?? []
        let after = pair.current.metrics?.repDurations ?? []
        let maximum = max((before + after).max() ?? 1, 0.01)
        LogPage {
            VStack(spacing: 6) {
                ImprintTitle(name)
                Text(pair.caption).printHint()
            }.frame(maxWidth: .infinity).multilineTextAlignment(.center)
            HStack(spacing: 0) {
                printView(before, date: pair.previous.startedAt)
                printView(after, date: pair.current.startedAt)
            }.padding(.horizontal, -14).padding(.vertical, 20)
            let old = selected.map { before[$0] } ?? before.reduce(0, +)
            let new = selected.map { after[$0] } ?? after.reduce(0, +)
            let delta = abs(new - old)
            let prefix = selected.map { "Rep \($0 + 1) · " } ?? ""
            PageHeading(prefix + (delta < 0.005 ? "Same time" : "\(WorkoutFormat.number(delta)) s \(new < old ? "faster" : "slower")"))
            Text("\(WorkoutFormat.number(new)) s this time, \(WorkoutFormat.number(old)) s previously. Tap a pair of bars to compare that rep.").printHint()
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(before.indices, id: \.self) { i in
                        Button { selected = selected == i ? nil : i } label: {
                            VStack(spacing: 7) {
                                HStack(alignment: .bottom, spacing: 2) {
                                    Capsule().fill(TrainingTheme.lilac).frame(width: 7, height: 65 * before[i] / maximum)
                                    Capsule().fill(latestInk).frame(width: 7, height: 65 * after[i] / maximum)
                                }.frame(height: 66, alignment: .bottom)
                                Text("\(i + 1)").font(.imprint(13))
                            }.frame(width: 44, height: 110).contentShape(Rectangle()).background(selected == i ? Color.printTile : .clear, in: Capsule())
                        }.buttonStyle(.plain)
                            .accessibilityLabel("Compare rep \(i + 1)")
                            .accessibilityValue("\(WorkoutFormat.number(before[i])) seconds then, \(WorkoutFormat.number(after[i])) seconds now")
                            .accessibilityAddTraits(selected == i ? .isSelected : [])
                    }
                }
            }.scrollIndicators(.hidden)
            HStack(spacing: 8) {
                Circle().fill(TrainingTheme.lilac).frame(width: 10, height: 10)
                Text("Previous")
                Circle().fill(latestInk).frame(width: 10, height: 10).padding(.leading, 8)
                Text("Latest")
            }.font(.imprint(14)).foregroundStyle(Color.printMuted).frame(maxWidth: .infinity)
            if selected != nil {
                Button("Show full sets") { selected = nil }.buttonStyle(LiftButton(secondary: true))
            }
        }.printNavigation(theme, title: name, context: "Compare sets")
            .toolbar(.hidden, for: .tabBar)
    }

    private func printView(_ times: [Double], date: Date) -> some View {
        let total = times.reduce(0, +)
        return VStack(spacing: 5) {
            ImprintBloom(count: times.count, durations: times, selected: selected)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    Text("\(WorkoutFormat.number(total, digits: 1))s").font(.imprint(19, .heavy))
                        .lineLimit(1).minimumScaleFactor(0.45).frame(maxWidth: 57)
                }
            Text(date.formatted(.dateTime.month(.abbreviated).day())).printHint()
            Text("\(WorkoutFormat.number(total / Double(max(1, times.count)), digits: 1)) s/rep").font(.imprint(16, .bold))
        }
    }
}
