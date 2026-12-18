import Foundation
import SwiftData

/// The one place that writes workouts, used by both the watch (sensor-driven) and the phone (typed in).
/// Every mutating call bumps `updatedAt` and returns the sync item to send to the other device.
@MainActor
public struct SessionWriter {
    public let context: ModelContext

    public init(context: ModelContext) { self.context = context }

    public func startSession(dayTitle: String, splitID: UUID?, dayIndex: Int?, source: DeviceSource, at date: Date = .now) -> WorkoutSession {
        let session = WorkoutSession(startedAt: date, splitID: splitID, splitDayIndex: dayIndex, dayTitle: dayTitle, source: source, updatedAt: date)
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

    /// Built-ins plus custom exercises.
    public func allExercises() -> [ExerciseDefinition] {
        let custom = (try? context.fetch(FetchDescriptor<CustomExercise>()))?.map(\.definition) ?? []
        return ExerciseCatalog.all + custom
    }

    public func exercise(id: String) -> ExerciseDefinition? {
        if let builtIn = ExerciseCatalog.definition(for: id) { return builtIn }
        return try? context.fetch(FetchDescriptor<CustomExercise>(predicate: #Predicate { $0.id == id })).first?.definition
    }

    /// The day that should come next for the active split.
    public func suggestedDay(for split: TrainingSplit) -> SplitDay? {
        let splitID: UUID? = split.id
        var descriptor = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.splitID == splitID && $0.endedAt != nil },
                                                         sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        descriptor.fetchLimit = 1
        let last = (try? context.fetch(descriptor))?.first?.splitDayIndex
        let days = split.orderedDays
        guard let index = SplitScheduler.nextDayIndex(dayCount: days.count, cycles: split.cycles, lastCompletedIndex: last) else { return nil }
        return days[index]
    }

    /// The most recent sets of this exercise from earlier sessions (excluding `excluding`), newest session first.
    public func previousSets(exerciseID: String, excluding sessionID: UUID? = nil) -> [SetLog] {
        let descriptor = FetchDescriptor<ExerciseEntry>(predicate: #Predicate { $0.exerciseID == exerciseID })
        let entries = ((try? context.fetch(descriptor)) ?? [])
            .filter { $0.session != nil && $0.session?.id != sessionID && !$0.sets.isEmpty }
            .sorted { ($0.session?.startedAt ?? .distantPast) > ($1.session?.startedAt ?? .distantPast) }
        return entries.first?.orderedSets ?? []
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
    public static func suggestedWeight(currentSets: [(weight: Double, reps: Int, grind: Double?)],
                                       previousSets: [(weight: Double, reps: Int, grind: Double?)],
                                       unit: WeightUnit) -> Double? {
        // Inside a session, repeat the last weight unless that set was a real grind, then drop one step.
        if let last = currentSets.last {
            if let g = last.grind, g >= 85 { return max(last.weight - unit.step * 2, 0) }
            return last.weight
        }
        // First set: start from last session's top working weight. If every set there was comfortable, add one step.
        guard let top = previousSets.max(by: { $0.weight < $1.weight }) else { return nil }
        let grinds = previousSets.filter { $0.weight == top.weight }.compactMap(\.grind)
        if !grinds.isEmpty, grinds.allSatisfy({ $0 < 45 }), top.reps >= 8 {
            return top.weight + unit.step * 2
        }
        return top.weight
    }
}
