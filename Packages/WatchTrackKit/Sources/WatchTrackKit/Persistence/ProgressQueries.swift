import Foundation
import SwiftData

/// One line of the Progress list: an exercise's last 30 days against the 30 before.
public struct LiftSummary: Identifiable, Hashable, Sendable {
    public var exercise: ExerciseDefinition
    /// Heaviest weight in the last 30 days, and in the 30 before. Nil when it wasn't done then.
    public var top: Double?
    public var previousTop: Double?
    /// See `ExerciseVerdict.grindChangeAtMatchedWeight`.
    public var grindChange: Double?
    /// The heaviest weight of each workout in those 60 days, oldest first, at most the newest ten.
    public var recentTops: [Double]
    /// The last set done, however long ago.
    public var lastReps: Int
    public var lastRepDurations: [Double]

    public var id: String { exercise.id }
}

public extension TrainingQueries {
    /// A summary of each of `exercises` that has ever been done, in the same order. Only the last 60 days are read,
    /// plus the last sets of anything not done since, so it stays quick after years of training.
    func liftSummaries(of exercises: [ExerciseDefinition], unit: WeightUnit, now: Date = .now) -> [LiftSummary] {
        let month: TimeInterval = 30 * 86_400
        let start = now.addingTimeInterval(-month), earliest = start.addingTimeInterval(-month)
        var sessions: [String: [SessionRecord]] = [:]
        for record in records(since: earliest) {
            for (id, entries) in Dictionary(grouping: record.entries, by: \.exerciseID) {
                var part = record
                part.entries = entries
                sessions[id, default: []].append(part)
            }
        }
        let recent = Array(sessions.keys)
        let older = FetchDescriptor<ExerciseEntry>(predicate: #Predicate { !recent.contains($0.exerciseID) })
        let olderIDs = Set(((try? context.fetch(older)) ?? []).map(\.exerciseID))

        return exercises.compactMap { exercise in
            guard let done = sessions[exercise.id] else {
                guard olderIDs.contains(exercise.id),
                      let last = previousSets(exerciseID: exercise.id, finishedOnly: true).last else { return nil }
                return LiftSummary(exercise: exercise, recentTops: [], lastReps: last.reps,
                                   lastRepDurations: last.metrics?.repDurations ?? [])
            }
            let points = ProgressAnalytics.points(for: exercise.id, in: done, unit: unit).filter { $0.date < now }
            let last = done.last?.entries.first?.sets.last
            return LiftSummary(exercise: exercise,
                               top: points.filter { $0.date >= start }.map(\.topWeight).max(),
                               previousTop: points.filter { $0.date < start }.map(\.topWeight).max(),
                               grindChange: ProgressAnalytics.verdict(for: exercise.id, in: done, unit: unit, end: now).grindChangeAtMatchedWeight,
                               recentTops: points.suffix(10).map(\.topWeight),
                               lastReps: last?.reps ?? 0, lastRepDurations: last?.metrics?.repDurations ?? [])
        }
    }
}

/// One line of History.
public enum Visit: Identifiable {
    case lift(WorkoutSession)
    case cardio(CardioSession)

    public var id: UUID {
        switch self { case .lift(let s): s.id; case .cardio(let s): s.id }
    }
    public var date: Date {
        switch self { case .lift(let s): s.startedAt; case .cardio(let s): s.startedAt }
    }
}

public extension TrainingQueries {
    /// Finished workouts, walks and runs, newest first. `search` looks at day titles, exercise names and activities.
    /// Loads about `limit` of each kind at a time; `more` says whether there are older ones.
    func visits(matching search: String = "", limit: Int) -> (visits: [Visit], more: Bool) {
        var lifts = FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        var cardio = FetchDescriptor<CardioSession>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        if search.isEmpty {
            lifts.predicate = #Predicate { $0.endedAt != nil }
            cardio.predicate = #Predicate { $0.endedAt != nil }
        } else {
            lifts.predicate = #Predicate { session in
                session.endedAt != nil && (session.dayTitle.localizedStandardContains(search)
                    || session.entries.contains { $0.exerciseName.localizedStandardContains(search) })
            }
            let modes = CardioMode.allCases.filter { $0.displayName.localizedStandardContains(search) }.map(\.rawValue)
            cardio.predicate = #Predicate { $0.endedAt != nil && modes.contains($0.modeRaw) }
        }
        lifts.fetchLimit = limit
        cardio.fetchLimit = limit
        let someLifts = (try? context.fetch(lifts)) ?? [], someCardio = (try? context.fetch(cardio)) ?? []
        // Past the oldest one loaded of a kind, that kind may be missing: those wait for the next page.
        let from = max(someLifts.count == limit ? someLifts.last?.startedAt ?? .distantPast : .distantPast,
                       someCardio.count == limit ? someCardio.last?.startedAt ?? .distantPast : .distantPast)
        let visits = (someLifts.map(Visit.lift) + someCardio.map(Visit.cardio)).filter { $0.date >= from }.sorted { $0.date > $1.date }
        return (visits, from > .distantPast)
    }
}

public extension RecordKeeper {
    /// The record that stands for each exercise (or cardio activity) in a list: its heaviest weight (longest
    /// distance), or the newest of any kind when it has none. Sorted by name.
    func headlines(cardio: Bool) -> [PersonalRecord] {
        let primary = (cardio ? RecordKind.longestDistance : .heaviestWeight).rawValue
        var chosen: [String: PersonalRecord] = [:]
        func take(_ predicate: Predicate<PersonalRecord>) {
            let rows = (try? context.fetch(FetchDescriptor(predicate: predicate, sortBy: [SortDescriptor(\.achievedAt, order: .reverse)]))) ?? []
            for row in rows where row.subjectID.hasPrefix("cardio-") == cardio && chosen[row.subjectID] == nil { chosen[row.subjectID] = row }
        }
        take(#Predicate { $0.kindRaw == primary })
        let known = Array(chosen.keys)
        take(#Predicate { !known.contains($0.subjectID) })
        return chosen.values.sorted { $0.subjectName.localizedStandardCompare($1.subjectName) == .orderedAscending }
    }
}
