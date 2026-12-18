import Charts
import SwiftData
import SwiftUI
import WatchTrackKit

struct ProgressScreen: View {
    @Environment(PhoneAppModel.self) private var model
    @Query(filter: #Predicate<WorkoutSession> { $0.endedAt != nil },
           sort: \WorkoutSession.startedAt) private var sessions: [WorkoutSession]
    @Query(filter: #Predicate<TrainingSplit> { $0.isActive }) private var splits: [TrainingSplit]
    @Query private var custom: [CustomExercise]
    @State private var cardio = false
    @State private var muscle: MuscleGroup?
    @State private var dayID: UUID?
    @State private var detail: ExerciseDefinition?

    var body: some View {
        NavigationStack {
            LogPage {
                Picker("Training", selection: $cardio) {
                    Text("Lifting").tag(false)
                    Text("Cardio").tag(true)
                }.pickerStyle(.segmented)
                if cardio { CardioProgress() } else { exercises }
            }
            .navigationTitle("Progress")
            .navigationDestination(item: $detail) { ExerciseDetail(exercise: $0) }
            .onAppear {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-exercise"), detail == nil, !opened {
                    opened = true
                    detail = ExerciseCatalog.definition(for: "barbell-curl")
                }
                #endif
            }
        }
    }

    #if DEBUG
    @State private var opened = false
    #endif

    @ViewBuilder private var exercises: some View {
        let day = splits.first?.days.first { $0.id == dayID }
        let records = sessions.map(\.record)
        let logged = Set(records.flatMap(\.entries).filter { !$0.sets.isEmpty }.map(\.exerciseID))
        let matches = (ExerciseCatalog.all + custom.map(\.definition)).filter {
            logged.contains($0.id) && (day?.exerciseIDs.contains($0.id) ?? true) && (muscle == nil || muscle == $0.muscle)
        }
        HStack {
            Menu {
                Button("All muscles") { muscle = nil }
                ForEach(MuscleGroup.allCases) { group in
                    Button(group.displayName) { muscle = group }
                }
            } label: { Label(muscle?.displayName ?? "All muscles", systemImage: "chevron.down") }
            Spacer()
            if let split = splits.first {
                Menu {
                    Button("All days") { dayID = nil }
                    ForEach(split.orderedDays.filter { !$0.isRest }) { item in
                        Button(item.title) { dayID = item.id }
                    }
                } label: { Label(day?.title ?? "All days", systemImage: "chevron.down") }
            }
        }.font(.headline)
        if matches.isEmpty {
            ContentUnavailableView("No lifts here yet", systemImage: "dumbbell",
                                   description: Text(logged.isEmpty ? "Finish a workout in Today to see the first weight for each exercise." : "Try a different muscle or split day."))
        } else {
            VStack(alignment: .leading, spacing: 4) {
                PageHeading("Top weight")
                Text("Last 30 days compared with the previous 30")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            LazyVStack(spacing: 24) {
                ForEach(matches) { exercise in
                    Button { detail = exercise } label: {
                        ExerciseLine(exercise: exercise, records: records, unit: model.profile.unit)
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

private struct ExerciseLine: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var mode
    let exercise: ExerciseDefinition
    let records: [SessionRecord]
    let unit: WeightUnit

    var body: some View {
        let end = Date.now
        let start = end.addingTimeInterval(-30 * 86400)
        let points = ProgressAnalytics.points(for: exercise.id, in: records, unit: unit)
            .filter { $0.date >= start.addingTimeInterval(-30 * 86400) }
        let previous = points.filter { $0.date < start }.map(\.topWeight).max()
        let current = points.filter { $0.date >= start }.map(\.topWeight).max()
        let verdict = ProgressAnalytics.verdict(for: exercise.id, in: records, unit: unit, end: end)
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(exercise.name).font(.headline).multilineTextAlignment(.leading)
                Text(change(previous, current, verdict.grindChangeAtMatchedWeight))
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            if points.count > 1 && typeSize <= .xLarge {
                Chart(points) { point in
                    LineMark(x: .value("Date", point.date), y: .value("Weight", point.topWeight))
                        .interpolationMethod(.stepEnd).lineStyle(StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXAxis(.hidden).chartYAxis(.hidden)
                .frame(width: 65, height: 27).foregroundStyle(Forge.accent(mode)).accessibilityHidden(true)
            }
            Text(current.map { "\(Forge.number($0)) \(unit.rawValue)" } ?? "–")
                .font(Forge.figure(27)).fixedSize().frame(minWidth: 62, alignment: .trailing)
            Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.secondary)
        }
        .frame(minHeight: 46).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }

    private func change(_ old: Double?, _ new: Double?, _ grind: Double?) -> String {
        guard let new else { return "No recent sets" }
        guard let old else { return "First month" }
        let delta = new - old
        let weight = delta == 0 ? "Held steady" : "\(delta > 0 ? "+" : "")\(Forge.number(delta)) \(unit.rawValue)"
        guard let grind, abs(grind) >= 3 else { return weight }
        return "\(weight), \(grind < 0 ? "less" : "more") grind"
    }
}

struct ExerciseDetail: View {
    @Environment(PhoneAppModel.self) private var model
    @Query(filter: #Predicate<WorkoutSession> { $0.endedAt != nil },
           sort: \WorkoutSession.startedAt) private var sessions: [WorkoutSession]
    let exercise: ExerciseDefinition
    @State private var selectedBucket: Int?

    var body: some View {
        let unit = model.profile.unit
        let now = Date.now
        let records = sessions.filter { $0.startedAt >= now.addingTimeInterval(-60 * 86400) }.map(\.record)
        let verdict = ProgressAnalytics.verdict(for: exercise.id, in: records, unit: unit, end: now)
        let points = ProgressAnalytics.points(for: exercise.id, in: records, unit: unit)
        LogPage {
            if points.isEmpty {
                ContentUnavailableView("No sets in 60 days", systemImage: "dumbbell",
                                       description: Text("Log \(exercise.name.lowercased()) in Today to start a comparison."))
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Last 30 days compared with the previous 30")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if verdict.sentences.isEmpty {
                        Text("Log this lift in both months to compare strength and effort.")
                    } else {
                        ForEach(verdict.sentences, id: \.self) { sentence in
                            Text(sentence).font(.headline).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                TrendPlot(title: "Top weight", suffix: unit.rawValue,
                          data: points.map { Sample($0.date, $0.topWeight) })
                matched(records, unit: unit, now: now)
                TrendPlot(title: "Estimated max", suffix: unit.rawValue,
                          data: points.map { Sample($0.date, $0.bestE1RM) },
                          note: "Estimated from your strongest set, using up to 12 reps.")
                TrendPlot(title: "Heart rate recovery", suffix: "bpm",
                          data: points.compactMap { p in p.averageRecovery60.map { Sample(p.date, $0) } },
                          note: "How far your pulse fell in the first minute after a set. A bigger drop means faster recovery.")
            }
        }.navigationTitle(exercise.name)
    }

    /// Use the same double-step buckets and ten-rep normalization as ProgressAnalytics.
    private func matched(_ records: [SessionRecord], unit: WeightUnit, now: Date) -> some View {
        let stride = 2 * unit.step
        var series: [Int: [Sample]] = [:]
        for record in records {
            let sets = record.entries.filter { $0.exerciseID == exercise.id }.flatMap(\.sets)
            let buckets = Dictionary(grouping: sets) { Int(($0.unit.convert($0.weight, to: unit) / stride).rounded()) }
            for (bucket, group) in buckets {
                let values = group.compactMap { s in s.metrics?.grind.map { $0 * 10 / Double(max(1, s.reps)) } }
                if !values.isEmpty {
                    series[bucket, default: []].append(Sample(record.startedAt, values.reduce(0,+) / Double(values.count)))
                }
            }
        }
        let cutoff = now.addingTimeInterval(-30 * 86400)
        let keys = series.keys.filter { key in
            guard let entries = series[key], let first = entries.first, let last = entries.last else { return false }
            return first.date < cutoff && last.date >= cutoff
        }.sorted { (series[$0]?.count ?? 0, $0) > (series[$1]?.count ?? 0, $1) }
        let key = selectedBucket.flatMap { keys.contains($0) ? $0 : nil } ?? keys.first
        return VStack(alignment: .leading, spacing: 8) {
            if let key {
                Menu {
                    ForEach(keys, id: \.self) { k in
                        Button("\(Forge.number(Double(k) * stride)) \(unit.rawValue)") { selectedBucket = k }
                    }
                } label: {
                    Label("Around \(Forge.number(Double(key) * stride)) \(unit.rawValue)", systemImage: "chevron.down")
                }
                TrendPlot(title: "Matched grind", suffix: "pts", data: series[key] ?? [],
                          note: "Grind adjusted to 10 reps at similar weights. Lower means less struggle. The monthly comparison includes every matched weight.")
            } else {
                PageHeading("Matched grind")
                Text("Repeat a weight in both months with your watch to compare effort.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct Sample: Identifiable {
    let date: Date
    let value: Double
    var id: Date { date }
    init(_ date: Date, _ value: Double) { self.date = date; self.value = value }
}

private struct TrendPlot: View {
    @Environment(\.colorScheme) private var mode
    let title: String
    let suffix: String
    let data: [Sample]
    var note = ""
    var pace = false
    @State private var selected: Date?

    private var point: Sample? {
        guard let selected else { return data.last }
        return data.min { abs($0.date.timeIntervalSince(selected)) < abs($1.date.timeIntervalSince(selected)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                PageHeading(title)
                Spacer()
                if let point {
                    Text("\(pace ? Forge.time(point.value) : Forge.number(point.value, digits: 1)) \(suffix)")
                        .font(Forge.figure(31)).foregroundStyle(Forge.accent(mode))
                }
            }
            if let point {
                Text(point.date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                Chart(data) { sample in
                    LineMark(x: .value("Date", sample.date), y: .value(title, sample.value))
                        .lineStyle(StrokeStyle(lineWidth: 3, lineJoin: .round))
                    PointMark(x: .value("Date", sample.date), y: .value(title, sample.value))
                        .symbolSize(32)
                    if point.date == sample.date {
                        PointMark(x: .value("Date", sample.date), y: .value(title, sample.value))
                            .symbolSize(90).foregroundStyle(Forge.saffron)
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXScale(range: .plotDimension(padding: 22))
                .chartYScale(range: .plotDimension(padding: 7))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) {
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day(),
                                       collisionResolution: .greedy, horizontalSpacing: 6)
                    }
                }
                .chartYAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { axis in
                        AxisGridLine()
                        AxisValueLabel {
                            if let n = axis.as(Double.self) {
                                Text(pace ? Forge.time(n) : Forge.number(n, digits: 1))
                            }
                        }
                    }
                }
                .chartXSelection(value: $selected)
                .foregroundStyle(Forge.accent(mode)).frame(height: 142)
            } else {
                Text("No readings yet. Record another workout with your watch.").foregroundStyle(.secondary)
            }
            if !note.isEmpty { Text(note).font(.subheadline).foregroundStyle(.secondary) }
        }.padding(.vertical, 4)
    }
}

private struct CardioProgress: View {
    @Query(sort: \CardioSession.startedAt) private var sessions: [CardioSession]
    @State private var mode = CardioMode.run

    var body: some View {
        let rows = sessions.filter { $0.mode == mode && $0.endedAt != nil }
        Picker("Activity", selection: $mode) {
            ForEach(CardioMode.allCases) { Text($0.displayName).tag($0) }
        }.pickerStyle(.segmented)
        if rows.isEmpty {
            ContentUnavailableView("No \(mode.displayName.lowercased()) logged", systemImage: mode.symbol,
                                   description: Text("Start cardio in Today to trace distance and speed."))
        } else {
            TrendPlot(title: "Distance", suffix: "km", data: rows.map { Sample($0.startedAt, $0.effectiveDistanceMeters / 1000) })
            TrendPlot(title: "Average pace", suffix: "/km",
                      data: rows.compactMap { row in row.averagePace.map { Sample(row.startedAt, $0) } }, pace: true)
            if mode.detectsSprints {
                TrendPlot(title: "Sprint peak", suffix: "km/h",
                          data: rows.compactMap { row in row.intervals.filter(\.isSprint).map(\.peakSpeed).max().map { Sample(row.startedAt, $0 * 3.6) } })
            }
        }
    }
}
