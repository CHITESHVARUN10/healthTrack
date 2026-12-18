import SwiftData
import SwiftUI
import WatchTrackKit

private enum Visit: Identifiable {
    case lift(WorkoutSession)
    case cardio(CardioSession)

    var id: UUID {
        switch self { case .lift(let s): s.id; case .cardio(let s): s.id }
    }
    var date: Date {
        switch self { case .lift(let s): s.startedAt; case .cardio(let s): s.startedAt }
    }
}

struct HistoryScreen: View {
    @Environment(\.trainingTheme) private var theme
    @Query(filter: #Predicate<WorkoutSession> { $0.endedAt != nil }) private var sessions: [WorkoutSession]
    @Query(filter: #Predicate<CardioSession> { $0.endedAt != nil }) private var cardio: [CardioSession]
    @State private var selected: WorkoutSession?
    @State private var indoor: CardioSession?
    @State private var filter = ""
    #if DEBUG
    @State private var opened = false
    #endif

    var body: some View {
        let visits = (sessions.map(Visit.lift) + cardio.map(Visit.cardio)).sorted { $0.date > $1.date }.filter { visit in
            guard !filter.isEmpty else { return true }
            switch visit {
            case .lift(let session):
                return session.dayTitle.localizedCaseInsensitiveContains(filter) || session.entries.contains { $0.exerciseName.localizedCaseInsensitiveContains(filter) }
            case .cardio(let record): return record.mode.displayName.localizedCaseInsensitiveContains(filter)
            }
        }
        NavigationStack {
            LogPage {
                if visits.isEmpty {
                    if filter.isEmpty {
                        ContentUnavailableView("No workouts yet", systemImage: "book.closed",
                                               description: Text("Finish a workout in Today to see your sets and intervals."))
                    } else { ContentUnavailableView.search(text: filter) }
                }
                LazyVStack(spacing: 24) {
                    ForEach(visits) { visit in
                        switch visit {
                        case .lift(let session):
                            let count = session.entries.flatMap(\.sets).count
                            NavigationLink {
                                SessionDetail(session: session)
                            } label: {
                                row(visit.date, session.dayTitle, "\(count) sets", "dumbbell")
                            }
                        case .cardio(let record):
                            NavigationLink {
                                CardioDetail(record: record)
                            } label: {
                                row(visit.date, record.mode.displayName + (record.reportedDistanceMeters != nil ? " (corrected)" : ""),
                                    "\(WorkoutFormat.number(record.effectiveDistanceMeters / 1000)) km", record.mode.symbol)
                            }
                        }
                    }
                }.buttonStyle(.plain)
            }
            .navigationTitle("History")
            .searchable(text: $filter, prompt: "Workout, exercise or activity")
            .navigationDestination(item: $indoor) { CardioDetail(record: $0) }
            .navigationDestination(item: $selected) { SessionDetail(session: $0) }
            .onAppear {
                #if DEBUG
                if Review.isOneOf("route", "routeReplay", "routeSplits"), !opened {
                    opened = true
                    indoor = cardio.filter { $0.hasRoute && $0.mode == .run }.max { $0.startedAt < $1.startedAt }
                }
                if Review.isOneOf("treadmill"), !opened {
                    opened = true
                    indoor = cardio.first { $0.reportedDistanceMeters != nil }
                }
                if ProcessInfo.processInfo.arguments.contains("-history"), !opened {
                    opened = true
                    selected = sessions.filter { $0.dayTitle == "Arms" }.max { $0.startedAt < $1.startedAt }
                }
                #endif
            }
        }
    }

    private func row(_ date: Date, _ title: String, _ detail: String, _ icon: String) -> some View {
        AdaptiveRow {
            Image(systemName: icon).font(.title3).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(date.formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundStyle(.logSecondary)
            }
            Spacer()
            Text(detail).font(theme.figure(25))
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.logSecondary)
        }.contentShape(Rectangle())
    }
}

struct SessionDetail: View {
    let session: WorkoutSession

    var body: some View {
        LogPage {
            VStack(alignment: .leading, spacing: 8) {
                Text(session.startedAt.formatted(date: .long, time: .shortened)).foregroundStyle(.logSecondary)
                AdaptiveRow {
                    Text("\(session.entries.flatMap(\.sets).count) sets")
                    Spacer()
                    Text(WorkoutFormat.time((session.endedAt ?? .now).timeIntervalSince(session.startedAt)))
                    if let bpm = session.averageHeartRate { Spacer(); HeartReading(bpm: bpm) }
                }.font(.title3.bold().monospacedDigit())
            }
            ForEach(session.orderedEntries) { entry in
                if !entry.sets.isEmpty {
                    VStack(alignment: .leading, spacing: 16) {
                        PageHeading(entry.exerciseName)
                        ForEach(entry.orderedSets) { set in
                            SetDetail(set: set, initiallyExpanded: entry.order == 0 && set.order == 0)
                        }
                    }
                }
            }
        }
        .navigationTitle(session.dayTitle)
    }
}

private struct SetDetail: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(PhoneAppModel.self) private var model
    @Environment(\.colorScheme) private var mode
    let set: SetLog
    @State private var expanded: Bool

    init(set: SetLog, initiallyExpanded: Bool) {
        self.set = set
        _expanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let metrics = set.metrics, metrics.grind != nil || !metrics.repDurations.isEmpty {
                DisclosureGroup(isExpanded: $expanded) {
                    signals(metrics)
                } label: { line }
                .tint(theme.accent(mode))
            } else { line }
            if let effort = set.feltEffort { Text("Felt like \(effort)/10").font(.footnote).foregroundStyle(.logSecondary) }
        }
    }

    private var line: some View {
        AdaptiveRow {
            Text("Set \(set.order + 1)").font(.subheadline).foregroundStyle(.logSecondary)
            Text("\(WorkoutFormat.number(set.weight)) \(set.unit.rawValue) × \(set.reps)").font(theme.figure(27))
            Spacer(minLength: 0)
            if let grind = set.metrics?.grind { Text("Grind \(Int(grind))").font(.subheadline.bold()) }
        }.frame(minHeight: 44).contentShape(Rectangle())
    }

    private func signals(_ metrics: SetMetrics) -> some View {
        let parts = Effort.breakdown(metrics: metrics, profile: model.profile, feltEffort: set.feltEffort)
        let times = metrics.repDurations
        return VStack(alignment: .leading, spacing: 12) {
            if let first = times.first, let last = times.last {
                VStack(spacing: 6) {
                    if theme.id == .imprint {
                        RepPrint(count: times.count, durations: times).frame(maxWidth: 260)
                    } else if theme.id == .switchback {
                        let longest = max(0.01, times.max() ?? 1)
                        TrainingMarks(values: times.map { $0 / longest },
                                      selected: times.firstIndex(of: times.max() ?? 0)).frame(height: 84)
                    }
                    HStack {
                        Text("First \(WorkoutFormat.number(first)) s")
                        Spacer()
                        Text("Last \(WorkoutFormat.number(last)) s")
                    }.font(.caption.bold())
                    if let slowest = times.indices.max(by: { times[$0] < times[$1] }) {
                        Text("Rep \(slowest + 1) took the longest, \(WorkoutFormat.number(times[slowest])) s.")
                            .font(.subheadline.weight(.medium))
                    }
                    Text(theme.id == .imprint ? "Longer petals show slower reps." : "Taller stacks show slower reps.").font(.footnote).foregroundStyle(.logSecondary)
                }
                .accessibilityElement(children: theme.id == .imprint ? .contain : .ignore)
                .accessibilityLabel(theme.id == .imprint ? "Rep times" :
                    "Rep times in seconds, " + times.map { WorkoutFormat.number($0) }.joined(separator: ", "))
            }
            if metrics.grind != nil {
                let signals: [(String, Double?)] = [
                    ("How close your pulse got to max", parts.heartLoad),
                    ("How sharply your pulse rose", parts.heartRise),
                    ("Slower final reps", parts.slowdown),
                    ("Shorter wrist travel", parts.rangeLoss),
                    ("More shaking at the end", parts.shake),
                    ("How hard it felt", parts.felt)
                ]
                let ordered = signals.sorted { ($0.1 ?? -1) > ($1.1 ?? -1) }
                Text("Effort signals").font(.headline)
                Text(parts.felt == nil ? "Grind runs from 0 to 100. Higher scores mean more strain."
                     : "Grind runs from 0 to 100. Half comes from the sensors, half from how hard it felt.")
                    .font(.footnote).foregroundStyle(.logSecondary)
                ForEach(ordered.indices, id: \.self) { i in signal(ordered[i].0, ordered[i].1, strongest: i == 0) }
            }
            if let recovery = metrics.heartRateRecovery60 {
                Text("Your pulse fell \(Int(recovery)) bpm in the next minute.").font(.footnote)
            }
        }.padding(.vertical, 12)
    }

    @ViewBuilder private func signal(_ label: String, _ value: Double?, strongest: Bool) -> some View {
        if let value {
            AdaptiveRow {
                Text(label).font(.subheadline.weight(strongest ? .bold : .regular))
                Spacer()
                ProgressView(value: value).frame(width: 74).accessibilityValue(value.formatted(.percent.precision(.fractionLength(0))))
            }.accessibilityElement(children: .combine)
        }
    }
}

struct CardioDetail: View {
    @Environment(\.trainingTheme) private var theme
    let record: CardioSession
    var body: some View {
        LogPage {
            FreshRecords(subjectID: "cardio-\(record.mode.rawValue)")
            Text(record.startedAt.formatted(date: .long, time: .shortened)).foregroundStyle(.logSecondary)
            Text("\(WorkoutFormat.number(record.effectiveDistanceMeters / 1000)) km").font(theme.figure(56))
            if record.hasRoute { RouteMapSection(record: record) }
            if record.reportedDistanceMeters != nil {
                Label("Corrected from the treadmill console", systemImage: "figure.run.treadmill")
                    .font(.headline)
                LabeledContent("Watch estimate", value: "\(WorkoutFormat.number(record.distanceMeters / 1000)) km")
            }
            if let steps = record.steps { LabeledContent("Steps", value: Int(steps).formatted()) }
            LabeledContent("Time", value: WorkoutFormat.time(record.duration))
            if let pace = record.averagePace { LabeledContent("Average pace", value: "\(WorkoutFormat.time(pace)) /km") }
            if let bpm = record.averageHeartRate { LabeledContent("Average heart rate", value: "\(Int(bpm)) bpm") }
            if let bpm = record.maxHeartRate { LabeledContent("Peak heart rate", value: "\(Int(bpm)) bpm") }
            if let energy = record.activeEnergyKcal { LabeledContent("Active energy", value: "\(Int(energy)) kcal") }
            if !record.intervals.isEmpty {
                PageHeading("Sprint intervals")
                SprintRows(intervals: record.intervals)
            }
            NavigationLink("View records") {
                SubjectRecords(id: "cardio-\(record.mode.rawValue)", name: record.mode.displayName)
            }.buttonStyle(LiftButton(secondary: true))
        }.navigationTitle(record.mode.displayName)
    }
}
