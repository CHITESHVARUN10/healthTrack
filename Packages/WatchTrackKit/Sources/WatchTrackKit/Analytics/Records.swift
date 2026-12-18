import Foundation
import SwiftData

/// Pure personal-record rules. Weight-based values are compared in kilograms.
public enum RecordRules {
    public struct StrengthBests: Hashable, Sendable {
        public var heaviestKg: Double?
        public var estimatedMaxKg: Double?
        public var setVolumeKg: Double?
        /// Best reps and the weight they were done at.
        public var mostReps: (reps: Int, weightKg: Double)?

        public init(heaviestKg: Double? = nil, estimatedMaxKg: Double? = nil, setVolumeKg: Double? = nil, mostReps: (reps: Int, weightKg: Double)? = nil) {
            self.heaviestKg = heaviestKg
            self.estimatedMaxKg = estimatedMaxKg
            self.setVolumeKg = setVolumeKg
            self.mostReps = mostReps
        }

        public static func == (a: StrengthBests, b: StrengthBests) -> Bool {
            a.heaviestKg == b.heaviestKg && a.estimatedMaxKg == b.estimatedMaxKg && a.setVolumeKg == b.setVolumeKg
                && a.mostReps?.reps == b.mostReps?.reps && a.mostReps?.weightKg == b.mostReps?.weightKg
        }

        public func hash(into h: inout Hasher) {
            h.combine(heaviestKg); h.combine(estimatedMaxKg); h.combine(setVolumeKg); h.combine(mostReps?.reps); h.combine(mostReps?.weightKg)
        }
    }

    public struct Hit: Hashable, Sendable {
        public var kind: RecordKind
        public var value: Double
        /// Nil the first time an exercise is done: that sets a baseline rather than beating anything.
        public var previous: Double?
        public var isBaseline: Bool { previous == nil }
    }

    /// Records a set of `weightKg × reps` sets against the current bests.
    public static func strength(weightKg: Double, reps: Int, bests: StrengthBests) -> [Hit] {
        guard reps > 0 else { return [] }
        var hits: [Hit] = []
        let tolerance = 0.01
        if weightKg > 0 {
            if (bests.heaviestKg ?? -1) + tolerance < weightKg {
                hits.append(Hit(kind: .heaviestWeight, value: weightKg, previous: bests.heaviestKg))
            }
            let e1rm = Strength.estimatedOneRepMax(weight: weightKg, reps: reps)
            if (bests.estimatedMaxKg ?? -1) + tolerance < e1rm {
                hits.append(Hit(kind: .bestEstimatedMax, value: e1rm, previous: bests.estimatedMaxKg))
            }
            let volume = weightKg * Double(reps)
            if (bests.setVolumeKg ?? -1) + tolerance < volume {
                hits.append(Hit(kind: .bestSetVolume, value: volume, previous: bests.setVolumeKg))
            }
        }
        // Most reps counts only at the same weight or heavier than the previous best's weight.
        if let best = bests.mostReps {
            if weightKg + tolerance >= best.weightKg, reps > best.reps {
                hits.append(Hit(kind: .mostReps, value: Double(reps), previous: Double(best.reps)))
            }
        } else {
            hits.append(Hit(kind: .mostReps, value: Double(reps), previous: nil))
        }
        return hits
    }

    public struct CardioBests: Hashable, Sendable {
        public var longestMeters: Double?
        public var fastestPace: Double?
        public var topSprintSpeed: Double?

        public init(longestMeters: Double? = nil, fastestPace: Double? = nil, topSprintSpeed: Double? = nil) {
            self.longestMeters = longestMeters
            self.fastestPace = fastestPace
            self.topSprintSpeed = topSprintSpeed
        }
    }

    public static func cardio(distanceMeters: Double, duration: TimeInterval, topSprintSpeed: Double?, bests: CardioBests) -> [Hit] {
        var hits: [Hit] = []
        if distanceMeters >= 200, (bests.longestMeters ?? -1) < distanceMeters {
            hits.append(Hit(kind: .longestDistance, value: distanceMeters, previous: bests.longestMeters))
        }
        if distanceMeters >= 1000, duration > 0 {
            let pace = duration / (distanceMeters / 1000)
            if pace < (bests.fastestPace ?? .infinity) {
                hits.append(Hit(kind: .fastestPace, value: pace, previous: bests.fastestPace))
            }
        }
        if let top = topSprintSpeed, top > 0, (bests.topSprintSpeed ?? -1) < top {
            hits.append(Hit(kind: .topSprintSpeed, value: top, previous: bests.topSprintSpeed))
        }
        return hits
    }
}

/// Finds, stores and replays personal records.
@MainActor
public struct RecordKeeper {
    public let context: ModelContext

    public init(context: ModelContext) { self.context = context }

    public struct Outcome {
        /// New records that beat a previous best. Celebrate these.
        public var beaten: [PersonalRecord] = []
        /// Everything inserted, baselines included. Send these to the other device.
        public var sync: [SyncItem] = []
    }

    // MARK: Strength

    public func bests(exerciseID: String) -> RecordRules.StrengthBests {
        let rows = records(subjectID: exerciseID)
        func best(_ kind: RecordKind) -> PersonalRecord? { rows.filter { $0.kind == kind }.max { $0.value < $1.value } }
        let reps = best(.mostReps)
        return RecordRules.StrengthBests(
            heaviestKg: best(.heaviestWeight)?.value,
            estimatedMaxKg: best(.bestEstimatedMax)?.value,
            setVolumeKg: best(.bestSetVolume)?.value,
            mostReps: reps.map { (Int($0.value), ($0.weight ?? 0).inKg(from: $0.unit)) }
        )
    }

    /// Checks one just-logged set. Call after saving the set.
    public func evaluate(set: SetLog, exerciseID: String, exerciseName: String, sessionID: UUID?) -> Outcome {
        let weightKg = set.weight.inKg(from: set.unit)
        let hits = RecordRules.strength(weightKg: weightKg, reps: set.reps, bests: bests(exerciseID: exerciseID))
        var outcome = Outcome()
        for hit in hits {
            let row = PersonalRecord(kind: hit.kind, subjectID: exerciseID, subjectName: exerciseName, value: hit.value,
                                     weight: set.weight, reps: set.reps, unit: set.unit, achievedAt: set.endedAt,
                                     sessionID: sessionID, setID: set.id, previousValue: hit.previous)
            context.insert(row)
            outcome.sync.append(.personalRecord(row.record))
            if !hit.isBaseline { outcome.beaten.append(row) }
        }
        try? context.save()
        return outcome
    }

    // MARK: Cardio

    public func evaluate(cardio: CardioSession) -> Outcome {
        let subject = "cardio-\(cardio.mode.rawValue)"
        let rows = records(subjectID: subject)
        let bests = RecordRules.CardioBests(
            longestMeters: rows.filter { $0.kind == .longestDistance }.map(\.value).max(),
            fastestPace: rows.filter { $0.kind == .fastestPace }.map(\.value).min(),
            topSprintSpeed: rows.filter { $0.kind == .topSprintSpeed }.map(\.value).max()
        )
        let hits = RecordRules.cardio(distanceMeters: cardio.effectiveDistanceMeters, duration: cardio.duration,
                                      topSprintSpeed: cardio.intervals.map(\.peakSpeed).max(), bests: bests)
        var outcome = Outcome()
        for hit in hits {
            let row = PersonalRecord(kind: hit.kind, subjectID: subject, subjectName: cardio.mode.displayName, value: hit.value,
                                     achievedAt: cardio.endedAt ?? cardio.startedAt, cardioID: cardio.id, previousValue: hit.previous)
            context.insert(row)
            outcome.sync.append(.personalRecord(row.record))
            if !hit.isBaseline { outcome.beaten.append(row) }
        }
        try? context.save()
        return outcome
    }

    // MARK: Manual

    public func addManual(name: String, subjectID: String? = nil, value: Double, weight: Double?, reps: Int?, unit: WeightUnit?,
                          achievedAt: Date, note: String?) -> (PersonalRecord, SyncItem) {
        let row = PersonalRecord(kind: .manual, subjectID: subjectID ?? "manual-\(UUID().uuidString)", subjectName: name, value: value,
                                 weight: weight, reps: reps, unit: unit, achievedAt: achievedAt, isManual: true, note: note)
        context.insert(row)
        try? context.save()
        return (row, .personalRecord(row.record))
    }

    // MARK: Rebuild

    /// Deletes every automatic record and replays all history in date order. Use after bulk imports, deleted
    /// sessions, or edited sets. Manual records are kept. Returns sync items for the new state.
    @discardableResult
    public func rebuild() -> [SyncItem] {
        // Remember each old record's id by what it records, so a record that survives the replay keeps
        // its id and anything linked to it (e.g. a PR video) stays attached.
        func key(_ r: PersonalRecord) -> String {
            "\(r.kindRaw)|\(r.subjectID)|\(r.setID?.uuidString ?? "")|\(r.cardioID?.uuidString ?? "")"
        }
        var oldIDs: [String: UUID] = [:]
        for row in (try? context.fetch(FetchDescriptor<PersonalRecord>(predicate: #Predicate { !$0.isManual }))) ?? [] {
            oldIDs[key(row)] = row.id
            context.delete(row)
        }
        try? context.save()

        enum Event { case set(SetLog, ExerciseEntry, UUID), cardio(CardioSession) }
        var events: [(Date, Event)] = []
        for session in (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? [] {
            for entry in session.entries { for set in entry.sets { events.append((set.endedAt, .set(set, entry, session.id))) } }
        }
        for cardio in (try? context.fetch(FetchDescriptor<CardioSession>(predicate: #Predicate { $0.endedAt != nil }))) ?? [] {
            events.append((cardio.endedAt ?? cardio.startedAt, .cardio(cardio)))
        }
        for (_, event) in events.sorted(by: { $0.0 < $1.0 }) {
            switch event {
            case .set(let set, let entry, let sessionID):
                _ = evaluate(set: set, exerciseID: entry.exerciseID, exerciseName: entry.exerciseName, sessionID: sessionID)
            case .cardio(let cardio):
                _ = evaluate(cardio: cardio)
            }
        }
        var sync: [SyncItem] = []
        var kept = Set<UUID>()
        for row in (try? context.fetch(FetchDescriptor<PersonalRecord>(predicate: #Predicate { !$0.isManual }))) ?? [] {
            if let old = oldIDs[key(row)] {
                row.id = old
                kept.insert(old)
            }
            row.updatedAt = .now
        }
        try? context.save()
        for old in Set(oldIDs.values).subtracting(kept) {
            sync.append(.delete(Tombstone(kind: .personalRecord, id: old.uuidString)))
        }
        for row in (try? context.fetch(FetchDescriptor<PersonalRecord>(predicate: #Predicate { !$0.isManual }))) ?? [] {
            sync.append(.personalRecord(row.record))
        }
        return sync
    }

    /// The current best of each kind for a subject (newest row per kind).
    public func currentRecords(subjectID: String) -> [PersonalRecord] {
        let rows = records(subjectID: subjectID)
        return RecordKind.allCases.compactMap { kind in
            rows.filter { $0.kind == kind }.max { $0.achievedAt < $1.achievedAt }
        }
    }

    private func records(subjectID: String) -> [PersonalRecord] {
        (try? context.fetch(FetchDescriptor<PersonalRecord>(predicate: #Predicate { $0.subjectID == subjectID }))) ?? []
    }
}

extension Double {
    func inKg(from unit: WeightUnit?) -> Double { (unit ?? .kg).convert(self, to: .kg) }
}
