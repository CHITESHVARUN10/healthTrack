import Foundation
import SwiftData

/// The one place that writes workouts, used by both the watch (sensor-driven) and the phone (typed in).
/// Every mutating call bumps `updatedAt` and returns the sync item to send to the other device.
@MainActor
public struct SessionWriter {
    public let context: ModelContext

    public init(context: ModelContext) { self.context = context }

    public func startSession(dayTitle: String, splitID: UUID?, dayIndex: Int?, dayID: UUID? = nil, oneOff: Bool = false,
                             source: DeviceSource, at date: Date = .now) -> WorkoutSession {
        let session = WorkoutSession(startedAt: date, splitID: splitID, splitDayIndex: dayIndex, splitDayID: dayID, oneOff: oneOff,
                                     dayTitle: dayTitle, source: source, updatedAt: date)
        context.insert(session)
        try? context.save()
        return session
    }

    /// The entry for this exercise in this session, created at the end of the list if it does not exist yet.
    public func entry(for exercise: ExerciseDefinition, in session: WorkoutSession) -> ExerciseEntry {
        if let existing = session.entries.first(where: { $0.exerciseID == exercise.id }) { return existing }
        let entry = ExerciseEntry(order: (session.entries.map(\.order).max() ?? -1) + 1, exercise: exercise)
        session.entries.append(entry)
        return entry
    }

    @discardableResult
    public func addSet(to entry: ExerciseEntry, id: UUID = UUID(), startedAt: Date, endedAt: Date, reps: Int, detectedReps: Int?,
                       weight: Double, unit: WeightUnit, feltEffort: Int? = nil, endReason: SetEndReason,
                       metrics: SetMetrics? = nil) -> SetLog {
        let set = SetLog(id: id, order: (entry.sets.map(\.order).max() ?? -1) + 1, startedAt: startedAt, endedAt: endedAt,
                         reps: reps, detectedReps: detectedReps, weight: weight, unit: unit, feltEffort: feltEffort,
                         endReason: endReason, metrics: metrics)
        entry.sets.append(set)
        return set
    }

    public func deleteSet(_ set: SetLog) {
        context.delete(set)
    }

    public func finish(_ session: WorkoutSession, at date: Date = .now, averageHeartRate: Double? = nil,
                       maxHeartRate: Double? = nil, activeEnergyKcal: Double? = nil) {
        session.endedAt = date
        session.averageHeartRate = averageHeartRate ?? session.averageHeartRate
        session.maxHeartRate = maxHeartRate ?? session.maxHeartRate
        session.activeEnergyKcal = activeEnergyKcal ?? session.activeEnergyKcal
    }

    /// Marks the session changed, saves, and returns what to sync.
    public func commit(_ session: WorkoutSession) -> SyncItem {
        session.updatedAt = .now
        try? context.save()
        return .session(session.record)
    }

    public func delete(_ session: WorkoutSession) -> SyncItem {
        let tomb = Tombstone(kind: .session, id: session.id.uuidString)
        context.delete(session)
        try? context.save()
        return .delete(tomb)
    }

    // MARK: Splits

    /// Saves a new active split from drafts, deactivating any other.
    public func saveSplit(name: String, kind: SplitKind, cycles: Bool, days: [SplitDayDraft]) -> (TrainingSplit, SyncItem) {
        for other in (try? context.fetch(FetchDescriptor<TrainingSplit>(predicate: #Predicate { $0.isActive }))) ?? [] {
            other.isActive = false
            other.updatedAt = .now
        }
        let split = TrainingSplit(name: name, kind: kind, cycles: cycles)
        context.insert(split)
        split.days = days.enumerated().map { i, d in
            SplitDay(id: d.id, index: i, title: d.title, muscles: d.muscles, exerciseIDs: d.exerciseIDs, isRest: d.isRest)
        }
        try? context.save()
        return (split, .split(split.record))
    }

    /// Makes `day` the plan for the calendar day of `date`. `justOnce` keeps the rotation where it was.
    public func swap(_ split: TrainingSplit, to day: SplitDay, on date: Date = .now, justOnce: Bool) -> SyncItem {
        var plan = split.plan
        plan.swap = .init(date: Calendar.current.startOfDay(for: date), dayID: day.id, justOnce: justOnce)
        split.plan = plan
        return commit(split)
    }

    public func clearSwap(_ split: TrainingSplit) -> SyncItem {
        var plan = split.plan
        plan.swap = nil
        split.plan = plan
        return commit(split)
    }

    /// From the start of `date`'s day, run the days in `order`, starting with its first day.
    public func restart(_ split: TrainingSplit, order: [SplitDay], from date: Date) -> SyncItem {
        var plan = split.plan
        plan.restart = .init(from: Calendar.current.startOfDay(for: date), order: order.map(\.id))
        split.plan = plan
        return commit(split)
    }

    public func clearRestart(_ split: TrainingSplit) -> SyncItem {
        var plan = split.plan
        plan.restart = nil
        split.plan = plan
        return commit(split)
    }

    public func commit(_ split: TrainingSplit) -> SyncItem {
        split.updatedAt = .now
        try? context.save()
        return .split(split.record)
    }

    public func saveCustomExercise(_ definition: ExerciseDefinition) -> SyncItem {
        let now = Date.now
        let id = definition.id
        if let existing = try? context.fetch(FetchDescriptor<CustomExercise>(predicate: #Predicate { $0.id == id })).first {
            context.delete(existing)
        }
        context.insert(CustomExercise(definition: definition, updatedAt: now))
        try? context.save()
        return .customExercise(definition, updatedAt: now)
    }
}

/// Read-side helpers shared by both apps.
@MainActor
public struct TrainingQueries {
    public let context: ModelContext

    public init(context: ModelContext) { self.context = context }

    public func activeSplit() -> TrainingSplit? {
        try? context.fetch(FetchDescriptor<TrainingSplit>(predicate: #Predicate { $0.isActive })).first
    }

    public func split(id: UUID) -> TrainingSplit? {
        try? context.fetch(FetchDescriptor<TrainingSplit>(predicate: #Predicate { $0.id == id })).first
    }

    /// Built-ins plus custom exercises.
    public func allExercises() -> [ExerciseDefinition] {
        let custom = (try? context.fetch(FetchDescriptor<CustomExercise>()))?.map(\.definition) ?? []
        return ExerciseCatalog.all + custom
    }

    public func exercise(id: String) -> ExerciseDefinition? {
        if let builtIn = ExerciseCatalog.definition(for: id) { return builtIn }
        return try? context.fetch(FetchDescriptor<CustomExercise>(predicate: #Predicate { $0.id == id })).first?.definition
    }

    /// The day that should come next for the active split, after any swap or restart. See `SplitScheduler.nextDay`.
    public func suggestedDay(for split: TrainingSplit) -> SplitDay? { suggestedDay(for: split, now: .now) }

    public func suggestedDay(for split: TrainingSplit, now: Date) -> SplitDay? {
        guard let next = SplitScheduler.nextDay(days: split.days.map(\.rotationDay), plan: split.plan, cycles: split.cycles,
                                                history: rotationHistory(of: split, now: now), now: now) else { return nil }
        return split.days.first { $0.id == next.id }
    }

    /// The finished sessions `SplitScheduler.nextDay` looks at: any from today, and the newest that moves the
    /// rotation. Reading only these keeps the answer quick after years of training. A workout ended without a single
    /// exercise (started by accident) counts for nothing, unless it marks a rest day.
    private func rotationHistory(of split: TrainingSplit, now: Date) -> [RotationHistoryItem] {
        let splitID: UUID? = split.id
        let today = Calendar.current.startOfDay(for: now)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86_400)
        func counts(_ session: WorkoutSession) -> Bool { !session.entries.isEmpty || split.day(for: session)?.isRest == true }
        let done = FetchDescriptor<WorkoutSession>(predicate: #Predicate {
            $0.splitID == splitID && $0.endedAt != nil && $0.startedAt >= today && $0.startedAt < tomorrow
        })
        var newest = FetchDescriptor<WorkoutSession>(predicate: #Predicate {
            $0.splitID == splitID && $0.endedAt != nil && ($0.oneOff == nil || $0.oneOff == false)
        }, sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        newest.fetchLimit = 3
        var last: WorkoutSession?
        while last == nil, let page = try? context.fetch(newest), !page.isEmpty {
            last = page.first(where: counts)
            newest.fetchOffset = (newest.fetchOffset ?? 0) + page.count
        }
        return (((try? context.fetch(done)) ?? []).filter(counts) + [last].compactMap { $0 }).map(\.rotationItem)
    }

    /// The workout finished today, once there is nothing left to do today: shown instead of the next day's plan.
    /// Nil while a swap made for today is still waiting (a second workout).
    public func finishedToday(split: TrainingSplit?, now: Date = .now) -> WorkoutSession? {
        let today = Calendar.current.startOfDay(for: now)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86_400)
        let descriptor = FetchDescriptor<WorkoutSession>(predicate: #Predicate {
            $0.endedAt != nil && $0.startedAt >= today && $0.startedAt < tomorrow
        }, sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        let done = ((try? context.fetch(descriptor)) ?? []).filter { session in
            session.entries.contains { !$0.sets.isEmpty } || split?.day(for: session)?.isRest == true
        }
        if let split, let swap = split.plan.swap(on: now), split.days.contains(where: { $0.id == swap.dayID }),
           !done.contains(where: { split.day(for: $0)?.id == swap.dayID }) { return nil }
        return done.first
    }

    /// The day the rotation would suggest if today's swap weren't there. Shown as "instead of Arms".
    public func rotationDay(for split: TrainingSplit, now: Date = .now) -> SplitDay? {
        var plain = split.plan
        plain.swap = nil
        guard let next = SplitScheduler.nextDay(days: split.days.map(\.rotationDay), plan: plain, cycles: split.cycles,
                                                history: rotationHistory(of: split, now: now), now: now) else { return nil }
        return split.days.first { $0.id == next.id }
    }

    /// Whether a session of `day` started now should be a one-off: true when today's swap says "just once" for it.
    public func isOneOff(_ day: SplitDay, in split: TrainingSplit, now: Date = .now) -> Bool {
        guard let swap = split.plan.swap(on: now), swap.dayID == day.id else { return false }
        return swap.justOnce
    }

    /// Fills in `splitDayID` on sessions saved before days had ids in sessions, using the saved index.
    /// Run once at launch, before any reorder can change what an index means.
    /// Doesn't bump `updatedAt`: both devices backfill the same value, so there is nothing to sync.
    public func backfillDayIDs() {
        let sessions = (try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.splitDayID == nil && $0.splitID != nil }))) ?? []
        guard !sessions.isEmpty else { return }
        let splits = (try? context.fetch(FetchDescriptor<TrainingSplit>())) ?? []
        for session in sessions {
            guard let split = splits.first(where: { $0.id == session.splitID }), let day = split.day(for: session) else { continue }
            session.splitDayID = day.id
        }
        try? context.save()
    }

    /// The most recent sets of this exercise from earlier sessions (excluding `excluding`), newest session first.
    public func previousSets(exerciseID: String, excluding sessionID: UUID? = nil, finishedOnly: Bool = false) -> [SetLog] {
        var found: [SetLog] = []
        visitEntries(of: exerciseID) { entry, session in
            guard session.id != sessionID, !finishedOnly || session.isFinished else { return true }
            found = entry.orderedSets
            return found.isEmpty
        }
        return found
    }

    /// Goes through this exercise's entries from the newest session back, a few at a time, until `visit` returns
    /// false. The answer is nearly always in the first few, so the rest of the history is never loaded.
    ///
    /// Asks for sessions, sorted by their own date. Asking for entries sorted by `\.session?.startedAt` looks simpler,
    /// but SwiftData stops the app on that key path in optimised builds.
    func visitEntries(of exerciseID: String, _ visit: (ExerciseEntry, WorkoutSession) -> Bool) {
        var page = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.entries.contains { $0.exerciseID == exerciseID } },
                                                   sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        page.fetchLimit = 4
        var offset = 0
        while true {
            page.fetchOffset = offset
            guard let sessions = try? context.fetch(page), !sessions.isEmpty else { return }
            for session in sessions {
                for entry in session.entries where entry.exerciseID == exerciseID && !visit(entry, session) { return }
            }
            offset += sessions.count
        }
    }

    /// Finished sessions since `cutoff` as plain values, oldest first, with only the exercises that have sets (or only
    /// `exerciseID`). Reads the sets in one go: walking from each session to its exercises to their sets asks the
    /// database hundreds of times.
    public func records(since cutoff: Date, exerciseID: String? = nil) -> [SessionRecord] {
        let from = cutoff.addingTimeInterval(-86_400) // a set starts after its session, give or take a clock change
        var sets: FetchDescriptor<SetLog>
        if let exerciseID {
            let id: String? = exerciseID
            sets = FetchDescriptor(predicate: #Predicate { $0.startedAt >= from && $0.entry?.exerciseID == id })
        } else {
            sets = FetchDescriptor(predicate: #Predicate { $0.startedAt >= from })
        }
        sets.relationshipKeyPathsForPrefetching = [\.entry]
        var bySession: [PersistentIdentifier: (session: WorkoutSession, entries: [PersistentIdentifier: (entry: ExerciseEntry, sets: [SetLog])])] = [:]
        for set in (try? context.fetch(sets)) ?? [] {
            guard let entry = set.entry, let session = entry.session, session.isFinished, session.startedAt >= cutoff else { continue }
            let entryID = entry.persistentModelID
            bySession[session.persistentModelID, default: (session, [:])].entries[entryID, default: (entry, [])].sets.append(set)
        }
        return bySession.values.map { session, entries in
            session.record(entries: entries.values.map { $0.record(sets: $1) }.sorted { $0.order < $1.order })
        }.sorted { $0.startedAt < $1.startedAt }
    }

    /// The session currently running on this device, if any (started, not ended, within the last 6 hours).
    public func openSession() -> WorkoutSession? {
        let cutoff = Date.now.addingTimeInterval(-6 * 3600)
        var d = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.endedAt == nil && $0.startedAt > cutoff },
                                                sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 1
        return (try? context.fetch(d))?.first
    }
}

/// Suggests the weight for the next set.
public enum LoadAdvisor {
    /// - Parameters:
    ///   - currentSets: sets already done for this exercise in this session (weight, reps, grind).
    ///   - previousSets: the sets from the last session with this exercise.
    ///   - step: the smallest real change for this exercise (see `WeightSteps`); the answer is always a multiple.
    public static func suggestedWeight(currentSets: [(weight: Double, reps: Int, grind: Double?)],
                                       previousSets: [(weight: Double, reps: Int, grind: Double?)],
                                       unit: WeightUnit, step: Double? = nil) -> Double? {
        let step = step ?? unit.step * 2
        // Inside a session, repeat the last weight unless that set was a real grind, then drop one step.
        if let last = currentSets.last {
            if let g = last.grind, g >= 85 { return WeightSteps.snap(last.weight - step, step: step) }
            return WeightSteps.snap(last.weight, step: step)
        }
        // First set: start from last session's top working weight. If every set there was comfortable, add one step.
        guard let top = previousSets.max(by: { $0.weight < $1.weight }) else { return nil }
        let grinds = previousSets.filter { $0.weight == top.weight }.compactMap(\.grind)
        if !grinds.isEmpty, grinds.allSatisfy({ $0 < 45 }), top.reps >= 8 {
            return WeightSteps.snap(top.weight + step, step: step)
        }
        return WeightSteps.snap(top.weight, step: step)
    }
}
