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
    @Query(filter: #Predicate<WorkoutSession> { $0.endedAt != nil }) private var sessions: [WorkoutSession]
    @Query(filter: #Predicate<CardioSession> { $0.endedAt != nil }) private var cardio: [CardioSession]
    @State private var selected: WorkoutSession?
    #if DEBUG
    @State private var opened = false
    #endif

    var body: some View {
        let visits = (sessions.map(Visit.lift) + cardio.map(Visit.cardio)).sorted { $0.date > $1.date }
        NavigationStack {
            LogPage {
                if visits.isEmpty {
                    ContentUnavailableView("No workouts yet", systemImage: "book.closed",
                                           description: Text("Finish a workout in Today to see your sets and intervals."))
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
                                row(visit.date, record.mode.displayName,
                                    "\(Forge.number(record.effectiveDistanceMeters / 1000)) km", record.mode.symbol)
                            }
                        }
                    }
                }.buttonStyle(.plain)
            }
            .navigationTitle("History")
            .navigationDestination(item: $selected) { SessionDetail(session: $0) }
            .onAppear {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-history"), !opened {
                    opened = true
                    selected = sessions.filter { $0.dayTitle == "Arms" }.max { $0.startedAt < $1.startedAt }
                }
                #endif
            }
        }
    }

    private func row(_ date: Date, _ title: String, _ detail: String, _ icon: String) -> some View {
        HStack(spacing: 15) {
            Image(systemName: icon).font(.title3).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(date.formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            Text(detail).font(Forge.figure(25))
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
        }.contentShape(Rectangle())
    }
}

struct SessionDetail: View {
    let session: WorkoutSession

    var body: some View {
        LogPage {
            VStack(alignment: .leading, spacing: 8) {
                Text(session.startedAt.formatted(date: .long, time: .shortened)).foregroundStyle(.secondary)
                HStack {
                    Text("\(session.entries.flatMap(\.sets).count) sets")
                    Spacer()
                    Text(Forge.time((session.endedAt ?? .now).timeIntervalSince(session.startedAt)))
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
                .tint(Forge.accent(mode))
            } else { line }
            if let effort = set.feltEffort { Text("Felt like \(effort)/10").font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("Set \(set.order + 1)").font(.subheadline).foregroundStyle(.secondary)
            Text("\(Forge.number(set.weight)) \(set.unit.rawValue) × \(set.reps)").font(Forge.figure(27))
            Spacer(minLength: 0)
            if let grind = set.metrics?.grind { Text("Grind \(Int(grind))").font(.subheadline.bold()) }
        }.frame(minHeight: 44).contentShape(Rectangle())
    }

    private func signals(_ metrics: SetMetrics) -> some View {
        let parts = Effort.breakdown(metrics: metrics, profile: model.profile)
        let times = metrics.repDurations
        return VStack(alignment: .leading, spacing: 12) {
            if let first = times.first, let last = times.last {
                VStack(spacing: 6) {
                    Sleeve(count: times.count, selected: times.firstIndex(of: times.max() ?? 0), durations: times)
                        .frame(height: 64)
                    HStack {
                        Text("First \(Forge.number(first)) s")
                        Spacer()
                        Text("Last \(Forge.number(last)) s")
                    }.font(.caption.bold())
                    Text("Each plate is a rep. Taller plates took longer.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Rep times in seconds, " + times.map { Forge.number($0) }.joined(separator: ", "))
            }
            if let grind = metrics.grind {
                Text("Grind \(Int(grind)) out of 100").font(.headline)
                Text("Higher scores mean more strain. Each bar shows how strong one signal was.")
                    .font(.footnote).foregroundStyle(.secondary)
                signal("How close your pulse got to max", parts.heartLoad)
                signal("How sharply your pulse rose", parts.heartRise)
                signal("Slower final reps", parts.slowdown)
                signal("Shorter wrist travel", parts.rangeLoss)
                signal("More shaking at the end", parts.shake)
            }
            if let recovery = metrics.heartRateRecovery60 {
                Text("Your pulse fell \(Int(recovery)) bpm in the next minute.").font(.footnote)
            }
        }.padding(.vertical, 12)
    }

    @ViewBuilder private func signal(_ label: String, _ value: Double?) -> some View {
        if let value {
            HStack {
                Text(label).font(.subheadline)
                Spacer()
                ProgressView(value: value).frame(width: 74)
            }.accessibilityElement(children: .combine)
        }
    }
}

struct CardioDetail: View {
    let record: CardioSession
    var body: some View {
        LogPage {
            Text(record.startedAt.formatted(date: .long, time: .shortened)).foregroundStyle(.secondary)
            Text("\(Forge.number(record.effectiveDistanceMeters / 1000)) km").font(Forge.figure(56))
            LabeledContent("Time", value: Forge.time(record.duration))
            if let pace = record.averagePace { LabeledContent("Average pace", value: "\(Forge.time(pace)) /km") }
            if let bpm = record.averageHeartRate { LabeledContent("Average heart rate", value: "\(Int(bpm)) bpm") }
            if let bpm = record.maxHeartRate { LabeledContent("Peak heart rate", value: "\(Int(bpm)) bpm") }
            if let energy = record.activeEnergyKcal { LabeledContent("Active energy", value: "\(Int(energy)) kcal") }
            if !record.intervals.isEmpty {
                PageHeading("Sprint intervals")
                SprintRows(intervals: record.intervals)
            }
        }.navigationTitle(record.mode.displayName)
    }
}
