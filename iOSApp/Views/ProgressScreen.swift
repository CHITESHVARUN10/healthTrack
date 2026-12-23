import Charts
import SwiftData
import SwiftUI
import WatchTrackKit

struct ProgressScreen: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(PhoneAppModel.self) private var model
    @Query(filter: #Predicate<WorkoutSession> { $0.endedAt != nil },
           sort: \WorkoutSession.startedAt) private var sessions: [WorkoutSession]
    @Query(filter: #Predicate<TrainingSplit> { $0.isActive }) private var splits: [TrainingSplit]
    @Query private var custom: [CustomExercise]
    @State private var section = 0
    @State private var wall = false
    @State private var bests = false
    @State private var muscle: MuscleGroup?
    @State private var dayID: UUID?
    @State private var detail: ExerciseDefinition?

    var body: some View {
        NavigationStack {
            LogPage {
                if theme.id == .imprint {
                    ImprintTitle("Progress")
                    ImprintTabs(names: ["Lifting", "Cardio", "Steps"], selection: $section)
                } else {
                    Picker("Training", selection: $section) {
                        Text("Lifting").tag(0)
                        Text("Cardio").tag(1)
                        Text("Steps").tag(2)
                    }.pickerStyle(.segmented)
                }
                switch section {
                case 1: CardioProgress()
                case 2: StepsView()
                default: exercises
                }
            }
            .printNavigation(theme, title: "Progress", context: section == 2 ? "Apple Health" : section == 1 ? "Cardio history" : "Last 30 days")
            .toolbar {
                if theme.id == .imprint {
                    Button("Records", systemImage: "medal") { wall = true }
                } else {
                    Button("Records", systemImage: "trophy") { wall = true }.labelStyle(.titleAndIcon)
                }
            }
            .navigationDestination(isPresented: $wall) { RecordsWall() }
            .navigationDestination(isPresented: $bests) { SubjectRecords(id: "barbell-curl", name: "Barbell curl") }
            .navigationDestination(item: $detail) { ExerciseDetail(exercise: $0) }
            .onAppear {
                #if DEBUG
                if !opened {
                    opened = true
                    if Review.isOneOf("exercise") { detail = ExerciseCatalog.definition(for: "barbell-curl") }
                    if Review.isOneOf("cardio") { section = 1 }
                    if Review.isOneOf("steps", "steps30") { section = 2 }
                    if Review.isOneOf("records", "manual", "picker", "cardioRecords") { wall = true }
                    if Review.isOneOf("bests", "record", "attach") { bests = true }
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
        if theme.id == .imprint {
            Menu {
                Section("Muscle group") {
                    Button("All muscles") { muscle = nil }
                    ForEach(MuscleGroup.allCases) { group in
                        Button(group.displayName) { muscle = group }
                    }
                }
                if let split = splits.first {
                    Section("Training day") {
                        Button("All days") { dayID = nil }
                        ForEach(split.orderedDays.filter { !$0.isRest }) { item in
                            Button(item.title) { dayID = item.id }
                        }
                    }
                }
            } label: {
                ImprintEntry(title: muscle?.displayName ?? "All muscles", value: "Filter", note: day?.title ?? "", menu: true)
            }.buttonStyle(.plain)
        } else {
            AdaptiveRow {
                Menu {
                    Button("All muscles") { muscle = nil }
                    ForEach(MuscleGroup.allCases) { group in
                        Button(group.displayName) { muscle = group }
                    }
                } label: { Label(muscle?.displayName ?? "All muscles", systemImage: "chevron.down").frame(minHeight: 44) }
                Spacer()
                if let split = splits.first {
                    Menu {
                        Button("All days") { dayID = nil }
                        ForEach(split.orderedDays.filter { !$0.isRest }) { item in
                            Button(item.title) { dayID = item.id }
                        }
                    } label: { Label(day?.title ?? "All days", systemImage: "chevron.down").frame(minHeight: 44) }
                }
            }.font(.headline).frame(minHeight: 44)
        }
        if matches.isEmpty {
            ContentUnavailableView("No lifts here yet", systemImage: "dumbbell",
                                   description: Text(logged.isEmpty ? "Finish a workout in Today to see the first weight for each exercise." : "Try a different muscle or split day."))
        } else {
            if theme.id == .switchback {
                VStack(alignment: .leading, spacing: 4) {
                    PageHeading("Top weight and effort")
                    Text("Last 30 days vs. the previous 30")
                        .font(.subheadline).foregroundStyle(.logSecondary)
                }
            }
            LazyVStack(spacing: theme.id == .imprint ? 0 : 21) {
                ForEach(matches) { exercise in
                    if theme.id == .imprint { ImprintRule() }
                    Button { detail = exercise } label: {
                        ExerciseLine(exercise: exercise, records: records, unit: model.profile.unit)
                    }.buttonStyle(.plain)
                }
                if theme.id == .imprint {
                    ImprintRule()
                    Button { wall = true } label: { ImprintEntry(title: "Personal records") }.buttonStyle(.plain)
                }
            }
        }
    }
}

private struct ExerciseLine: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    let exercise: ExerciseDefinition
    let records: [SessionRecord]
    let unit: WeightUnit

    var body: some View {
        let end = Date.now
        let start = end.addingTimeInterval(-30 * 86400)
        let points = ProgressAnalytics.points(for: exercise.id, in: records, unit: unit)
            .filter { $0.date >= start.addingTimeInterval(-30 * 86400) && $0.date < end }
        let previous = points.filter { $0.date < start }.map(\.topWeight).max()
        let current = points.filter { $0.date >= start }.map(\.topWeight).max()
        let verdict = ProgressAnalytics.verdict(for: exercise.id, in: records, unit: unit, end: end)
        if theme.id == .imprint {
            let latest = records.reversed().lazy.flatMap(\.entries).first { $0.exerciseID == exercise.id && !$0.sets.isEmpty }
            let set = latest?.sets.max { $0.order < $1.order }
            let load = current.map { $0 > 0 ? "\(WorkoutFormat.number($0)) \(unit.rawValue)" : "Body weight" }
            ImprintEntry(title: exercise.name, value: load ?? "–",
                         note: change(previous, current, verdict.grindChangeAtMatchedWeight),
                         petals: set?.reps ?? 0, times: set?.metrics?.repDurations ?? [])
        } else {
            VStack(alignment: .leading, spacing: 4) {
                AdaptiveRow {
                    Text(exercise.name).font(.headline).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if let current {
                        Text(current > 0 ? "\(WorkoutFormat.number(current)) \(unit.rawValue)" : "Body weight")
                            .font(theme.figure(29)).foregroundStyle(theme.accent(mode)).fixedSize()
                            .accessibilityLabel(current > 0 ? "Top weight \(WorkoutFormat.number(current)) \(unit.rawValue)" : "Body weight")
                    }
                }
                HStack(alignment: .bottom, spacing: 12) {
                    Text(change(previous, current, verdict.grindChangeAtMatchedWeight))
                        .font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
                        .foregroundStyle(theme.ink(mode).opacity(0.82))
                    Spacer(minLength: 0)
                    if points.count > 1 {
                        let recent = Array(points.suffix(10))
                        let weights = recent.map(\.topWeight)
                        let low = (weights.min() ?? 0) * 0.85
                        let range = max(0.01, (weights.max() ?? 1) - low)
                        TrainingMarks(values: weights.map { ($0 - low) / range },
                                      selected: recent.count - 1)
                            .frame(width: 92, height: 30)
                    }
                }
            }
            .frame(minHeight: 50).contentShape(Rectangle()).accessibilityElement(children: .combine)
        }
    }

    private func change(_ old: Double?, _ new: Double?, _ grind: Double?) -> String {
        guard let new else { return "No recent sets" }
        guard let old else { return "No earlier month to compare" }
        let delta = ((new - old) * 100).rounded() / 100
        let weight = delta == 0 ? "Same load" : "\(delta > 0 ? "+" : "")\(WorkoutFormat.number(delta)) \(unit.rawValue)"
        if theme.id == .imprint {
            guard let grind else { return weight }
            let effort = abs(grind) < 3 ? "similar effort" : "Grind \(grind < 0 ? "−" : "+")\(Int(abs(grind).rounded())) pts"
            return weight + " · " + effort
        }
        guard let grind else { return weight + ", no comparable grind scores" }
        guard abs(grind) >= 3 else { return weight + ", similar effort" }
        return "\(weight), \(Int(abs(grind).rounded())) points \(grind < 0 ? "less" : "more") grind"
    }
}

struct ExerciseDetail: View {
    @Environment(\.trainingTheme) private var theme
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
            if theme.id == .imprint { ImprintTitle(exercise.name) }
            if points.isEmpty {
                ContentUnavailableView("No sets in 60 days", systemImage: "dumbbell",
                                       description: Text("Log \(exercise.name.lowercased()) in Today to start a comparison."))
            } else {
                if theme.id == .imprint {
                    Text(verdict.strengthChange == nil ? "Log this lift in both 30-day periods to compare strength." :
                            (verdict.sentences.first ?? "") + " Last 30 days vs. previous 30.").printHint()
                    TrendPlot(title: "Top weight", suffix: unit.rawValue, data: points.map { Sample($0.date, $0.topWeight) })
                    VStack(spacing: 0) {
                        if let pair = TimedSetPair(exercise: exercise.id, records: records, unit: unit) {
                            NavigationLink { ImprintComparison(name: exercise.name, pair: pair).id(pair.current.id) } label: {
                                ImprintEntry(title: "Compare sets", value: pair.caption)
                            }.buttonStyle(.plain)
                            ImprintRule()
                        }
                        DisclosureGroup {
                            matched(records, unit: unit, now: now)
                        } label: {
                            ImprintEntry(title: "Effort at matched weights",
                                         value: verdict.grindChangeAtMatchedWeight.map {
                                            abs($0) < 0.05 ? "No change" : "\(WorkoutFormat.number(abs($0), digits: 1)) pts \($0 < 0 ? "less" : "more")"
                                         } ?? "Grind", arrow: false)
                        }
                        ImprintRule()
                        DisclosureGroup {
                            TrendPlot(title: "Heart rate recovery", suffix: "bpm",
                                      data: points.compactMap { p in p.averageRecovery60.map { Sample(p.date, $0) } },
                                      note: "How far your pulse fell in the first minute after a set. A bigger drop means faster recovery.")
                        } label: {
                            ImprintEntry(title: "Recovery in 60 s", value: verdict.recoveryChange.map {
                                "\($0 > 0 ? "+" : "")\(WorkoutFormat.number($0, digits: 1)) bpm"
                            } ?? "View", arrow: false)
                        }
                        ImprintRule()
                        DisclosureGroup {
                            TrendPlot(title: "Estimated max", suffix: unit.rawValue, data: points.map { Sample($0.date, $0.bestE1RM) },
                                      note: "Estimated from your strongest set, using up to 12 reps.")
                        } label: {
                            ImprintEntry(title: "Estimated max", value: points.last.map {
                                "\(WorkoutFormat.number($0.bestE1RM)) \(unit.rawValue)"
                            } ?? "", arrow: false)
                        }
                        ImprintRule()
                        NavigationLink { SubjectRecords(id: exercise.id, name: exercise.name) } label: {
                            ImprintEntry(title: "All bests")
                        }.buttonStyle(.plain)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Last 30 days vs. the previous 30")
                            .font(.subheadline).foregroundStyle(.logSecondary)
                        if verdict.sentences.isEmpty {
                            Text("Log this lift in both 30-day periods to compare strength and effort.")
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
            }
        }.printNavigation(theme, title: exercise.name, context: "Strength trend")
            .toolbar {
                NavigationLink { SubjectRecords(id: exercise.id, name: exercise.name) } label: {
                    Label("Records", systemImage: "trophy")
                }
            }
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
                        Button("\(WorkoutFormat.number(Double(k) * stride)) \(unit.rawValue)") { selectedBucket = k }
                    }
                } label: {
                    Label("Around \(WorkoutFormat.number(Double(key) * stride)) \(unit.rawValue)", systemImage: "chevron.down").frame(minHeight: 44)
                }
                TrendPlot(title: "Matched grind", suffix: "pts", data: series[key] ?? [],
                          note: "Grind adjusted to 10 reps at similar weights. Lower means less struggle. The monthly comparison includes every matched weight.")
            } else {
                PageHeading("Matched grind")
                Text("Repeat a weight with your watch in both 30-day periods to compare effort.")
                    .foregroundStyle(.logSecondary)
            }
        }
    }
}

struct Sample: Identifiable {
    let date: Date
    let value: Double
    var id: Date { date }
    init(_ date: Date, _ value: Double) { self.date = date; self.value = value }
}

struct TrendPlot: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    let title: String
    let suffix: String
    let data: [Sample]
    var note = ""
    var pace = false
    var corrected: [Date] = []
    var activity: Binding<CardioMode>?
    @State private var selected: Date?

    private var point: Sample? {
        guard let selected else { return data.last }
        return data.min { abs($0.date.timeIntervalSince(selected)) < abs($1.date.timeIntervalSince(selected)) }
    }

    var body: some View {
        if theme.id == .imprint {
            VStack(alignment: .leading, spacing: 2) {
                if let point {
                    let date = point.date.formatted(.dateTime.day().month(.abbreviated))
                    if let activity {
                        Menu {
                            Picker("Activity", selection: activity) {
                                ForEach(CardioMode.allCases) { Text($0.displayName).tag($0) }
                            }
                        } label: {
                            ImprintEntry(title: activity.wrappedValue.displayName, value: date, menu: true)
                        }.buttonStyle(.plain)
                    } else if title == "Weight" {
                        Text(date).printHint()
                    } else {
                        ImprintEntry(title: title, value: date, arrow: false)
                    }
                    ImprintNumber(value: pace ? WorkoutFormat.time(point.value) : WorkoutFormat.number(point.value), unit: suffix)
                    ImprintTrace(series: SeriesDescription(title: title, unit: suffix, data: data, pace: pace, corrected: corrected),
                                 selected: $selected)
                    if corrected.contains(point.date) { Text("Console distance").printHint() }
                } else {
                    Text("No \(title.lowercased()) readings yet.").printHint()
                }
                if !note.isEmpty { Text(note).printHint() }
            }
        } else {
            VStack(alignment: .leading, spacing: 9) {
                AdaptiveRow {
                    PageHeading(title)
                    Spacer()
                    if let point {
                        Text("\(pace ? WorkoutFormat.time(point.value) : WorkoutFormat.number(point.value)) \(suffix)")
                            .font(theme.figure(31)).foregroundStyle(theme.accent(mode))
                    }
                }
                if let point {
                    Text(point.date.formatted(date: .abbreviated, time: .omitted) + (corrected.contains(point.date) ? "  Console distance" : ""))
                        .font(.subheadline).foregroundStyle(.logSecondary)
                    Chart(data) { sample in
                        marks(sample, chosen: point.date == sample.date)
                    }
                    .chartYScale(domain: domain)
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
                                    Text(pace ? WorkoutFormat.time(n) : WorkoutFormat.number(n, digits: 1))
                                }
                            }
                        }
                    }
                    .chartXSelection(value: $selected)
                    .accessibilityChartDescriptor(SeriesDescription(title: title, unit: suffix, data: data, pace: pace, corrected: corrected))
                    .foregroundStyle(theme.accent(mode)).frame(height: 142)
                } else {
                    Text("No readings yet. Record another workout with your watch.").foregroundStyle(.logSecondary)
                }
                if !note.isEmpty { Text(note).font(.subheadline).foregroundStyle(.logSecondary) }
            }.padding(.vertical, 4)
        }
    }

    private var low: Double { data.map(\.value).min() ?? 0 }
    private var high: Double { data.map(\.value).max() ?? 1 }
    private var span: Double { max(high - low, max(1, abs(high) * 0.05)) }
    /// Bars and areas need a floor. It sits below the lowest reading so small changes stay visible.
    private var floor: Double { low - span * 0.45 }
    private var domain: ClosedRange<Double> {
        floor...(high + span * 0.1)
    }

    /// Switchback draws stepped areas. Imprint uses ImprintTrace.
    @ChartContentBuilder
    private func marks(_ sample: Sample, chosen: Bool) -> some ChartContent {
        let x = PlottableValue.value("Date", sample.date)
        let y = PlottableValue.value(title, sample.value)
        AreaMark(x: x, yStart: .value("Floor", floor), yEnd: y)
            .interpolationMethod(.stepCenter).foregroundStyle(TrainingTheme.mint.opacity(0.15))
        LineMark(x: x, y: y).interpolationMethod(.stepCenter)
            .lineStyle(StrokeStyle(lineWidth: 3)).foregroundStyle(TrainingTheme.mint)
        PointMark(x: x, y: y).symbol(.square).symbolSize(chosen ? 130 : 44).foregroundStyle(TrainingTheme.gold)
        if corrected.contains(sample.date) {
            // Runs whose distance was corrected from the treadmill console keep their square marker in every theme.
            PointMark(x: x, y: y).symbol(.square).symbolSize(70).foregroundStyle(theme.ink(mode))
        }
    }
}

private struct CardioProgress: View {
    @Environment(\.trainingTheme) private var theme
    @Query(sort: \CardioSession.startedAt) private var sessions: [CardioSession]
    @State private var mode = CardioMode.run
    @State private var selectedDefault = false

    /// Opens on whatever was done last, so someone who only walks doesn't land on an empty run page.
    private func showLatestActivity() {
        guard !selectedDefault else { return }
        selectedDefault = true
        if let last = sessions.last(where: { $0.endedAt != nil }) { mode = last.mode }
    }

    var body: some View {
        let rows = sessions.filter { $0.mode == mode && $0.endedAt != nil }
        if theme.id == .imprint {
            if rows.isEmpty {
                Menu {
                    Picker("Activity", selection: $mode) {
                        ForEach(CardioMode.allCases) { Text($0.displayName).tag($0) }
                    }
                } label: { ImprintEntry(title: mode.displayName, value: "Activity", menu: true) }.buttonStyle(.plain)
                    .onAppear(perform: showLatestActivity)
            }
        } else {
            AdaptiveRow {
                Menu {
                    Picker("Activity", selection: $mode) {
                        ForEach(CardioMode.allCases) { Text($0.displayName).tag($0) }
                    }
                } label: {
                    Label(mode.displayName, systemImage: "chevron.down").font(.headline).frame(minHeight: 44)
                }
                Spacer()
                NavigationLink { SubjectRecords(id: "cardio-\(mode.rawValue)", name: mode.displayName) } label: {
                    Text("View records").foregroundStyle(.tint).frame(minHeight: 44)
                }
            }
            .onAppear {
                showLatestActivity()
                #if DEBUG
                if Review.isOneOf("cardio"), !Review.isOneOf("walk") { mode = .treadmillRun }
                #endif
            }
        }
        if rows.isEmpty {
            ContentUnavailableView("No \(mode.displayName.lowercased()) logged", systemImage: mode.symbol,
                                   description: Text("Start cardio in Today to trace distance and speed."))
        } else {
            let corrected = rows.filter { $0.reportedDistanceMeters != nil }.map(\.startedAt)
            TrendPlot(title: "Distance", suffix: "km", data: rows.map { Sample($0.startedAt, $0.effectiveDistanceMeters / 1000) },
                      note: corrected.isEmpty ? "" : "Squares mark distances entered from the treadmill.", corrected: corrected, activity: $mode)
                .id(mode)
                .onAppear(perform: showLatestActivity)
            if let mapped = rows.last(where: \.hasRoute) { RoutePreview(record: mapped).id(mapped.id) }
            if theme.id == .imprint {
                let paces = rows.compactMap { row in row.averagePace.map { Sample(row.startedAt, $0) } }
                VStack(spacing: 0) {
                    DisclosureGroup {
                        TrendPlot(title: "Average pace", suffix: "/km", data: paces, pace: true)
                    } label: {
                        ImprintEntry(title: "Best pace", value: paces.map(\.value).min().map { "\(WorkoutFormat.time($0)) /km" } ?? "–", arrow: false)
                    }
                    ImprintRule()
                    NavigationLink { SubjectRecords(id: "cardio-\(mode.rawValue)", name: mode.displayName) } label: {
                        ImprintEntry(title: "Cardio records")
                    }.buttonStyle(.plain)
                }
            } else {
                TrendPlot(title: "Average pace", suffix: "/km",
                      data: rows.compactMap { row in row.averagePace.map { Sample(row.startedAt, $0) } }, pace: true)
            }
            if mode.detectsSprints {
                let peaks = rows.compactMap { row in
                    row.intervals.filter(\.isSprint).map(\.peakSpeed).max().map { Sample(row.startedAt, $0 * 3.6) }
                }
                if theme.id == .switchback || !peaks.isEmpty {
                    TrendPlot(title: "Sprint peak", suffix: "km/h", data: peaks)
                }
            }
        }
    }
}
