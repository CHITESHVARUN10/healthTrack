import Foundation
import SwiftData

// Plain Codable copies of the SwiftData models. These are what travel between watch and phone.
// Each record is sent whole and the receiver keeps whichever copy has the newer `updatedAt`.

public struct SplitRecord: Codable, Hashable, Sendable {
    public struct Day: Codable, Hashable, Sendable {
        public var id: UUID
        public var index: Int
        public var title: String
        public var muscles: [MuscleGroup]
        public var exerciseIDs: [String]
        public var isRest: Bool
    }

    public var id: UUID
    public var name: String
    public var kind: SplitKind
    public var cycles: Bool
    public var isActive: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var days: [Day]
    /// Optional so records from older versions still decode.
    public var plan: RotationPlan?
}

public struct SetRecord: Codable, Hashable, Sendable {
    public var id: UUID
    public var order: Int
    public var startedAt: Date
    public var endedAt: Date
    public var reps: Int
    public var detectedReps: Int?
    public var weight: Double
    public var unit: WeightUnit
    public var feltEffort: Int?
    public var endReason: SetEndReason
    public var metrics: SetMetrics?
}

public struct EntryRecord: Codable, Hashable, Sendable {
    public var id: UUID
    public var order: Int
    public var exerciseID: String
    public var exerciseName: String
    public var muscle: MuscleGroup
    public var sets: [SetRecord]
}

public struct SessionRecord: Codable, Hashable, Sendable {
    public var id: UUID
    public var startedAt: Date
    public var endedAt: Date?
    public var splitID: UUID?
    public var splitDayIndex: Int?
    public var splitDayID: UUID?
    public var oneOff: Bool?
    public var dayTitle: String
    public var source: DeviceSource
    public var averageHeartRate: Double?
    public var maxHeartRate: Double?
    public var activeEnergyKcal: Double?
    public var updatedAt: Date
    public var entries: [EntryRecord]
}

public struct CardioRecord: Codable, Hashable, Sendable {
    public var id: UUID
    public var mode: CardioMode
    public var startedAt: Date
    public var endedAt: Date?
    public var distanceMeters: Double
    public var averageHeartRate: Double?
    public var maxHeartRate: Double?
    public var activeEnergyKcal: Double?
    public var intervals: [CardioInterval]
    public var source: DeviceSource
    public var reportedDistanceMeters: Double?
    public var steps: Double?
    public var updatedAt: Date
    public var route: [RoutePoint]?
}

public struct Tombstone: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case split, session, cardio, customExercise, measurement, personalRecord, tape }
    public var kind: Kind
    public var id: String
    public var deletedAt: Date

    public init(kind: Kind, id: String, deletedAt: Date = .now) {
        self.kind = kind
        self.id = id
        self.deletedAt = deletedAt
    }
}

/// One unit of sync traffic.
public enum SyncItem: Codable, Hashable, Sendable {
    case split(SplitRecord)
    case session(SessionRecord)
    case cardio(CardioRecord)
    case customExercise(ExerciseDefinition, updatedAt: Date)
    case profile(AthleteProfile)
    case measurement(BodyMeasurementRecord)
    case personalRecord(PersonalRecordRecord)
    case tape(TapeCheckInRecord)
    case delete(Tombstone)
}

// MARK: - Model → record

public extension TrainingSplit {
    var record: SplitRecord {
        SplitRecord(id: id, name: name, kind: kind, cycles: cycles, isActive: isActive, createdAt: createdAt, updatedAt: updatedAt,
                    days: orderedDays.map { .init(id: $0.id, index: $0.index, title: $0.title, muscles: $0.muscles,
                                                  exerciseIDs: $0.exerciseIDs, isRest: $0.isRest) },
                    plan: planData == nil ? nil : plan)
    }
}

public extension WorkoutSession {
    var record: SessionRecord { record(entries: orderedEntries.map { $0.record(sets: $0.sets) }) }

    internal func record(entries: [EntryRecord]) -> SessionRecord {
        SessionRecord(id: id, startedAt: startedAt, endedAt: endedAt, splitID: splitID, splitDayIndex: splitDayIndex,
                      splitDayID: splitDayID, oneOff: oneOff, dayTitle: dayTitle, source: source, averageHeartRate: averageHeartRate, maxHeartRate: maxHeartRate,
                      activeEnergyKcal: activeEnergyKcal, updatedAt: updatedAt, entries: entries)
    }
}

extension ExerciseEntry {
    func record(sets: [SetLog]) -> EntryRecord {
        EntryRecord(id: id, order: order, exerciseID: exerciseID, exerciseName: exerciseName, muscle: muscle,
                    sets: sets.map { s in
                        SetRecord(id: s.id, order: s.order, startedAt: s.startedAt, endedAt: s.endedAt, reps: s.reps,
                                  detectedReps: s.detectedReps, weight: s.weight, unit: s.unit, feltEffort: s.feltEffort,
                                  endReason: s.endReason, metrics: s.metrics)
                    }.sorted { $0.order < $1.order })
    }
}

public extension CardioSession {
    var record: CardioRecord {
        CardioRecord(id: id, mode: mode, startedAt: startedAt, endedAt: endedAt, distanceMeters: distanceMeters,
                     averageHeartRate: averageHeartRate, maxHeartRate: maxHeartRate, activeEnergyKcal: activeEnergyKcal,
                     intervals: intervals, source: DeviceSource(rawValue: sourceRaw) ?? .watch,
                     reportedDistanceMeters: reportedDistanceMeters, steps: steps, updatedAt: updatedAt,
                     route: routeData == nil ? nil : RouteMath.thinned(route))
    }
}

// MARK: - Applying records

/// Writes incoming records into a ModelContext. Newer `updatedAt` wins; equal or older copies are ignored.
public struct SyncApplier {
    public let context: ModelContext

    public init(context: ModelContext) { self.context = context }

    /// Returns true when the store changed.
    @discardableResult
    public func apply(_ item: SyncItem) throws -> Bool {
        let changed = try change(item)
        if changed { try context.save() }
        return changed
    }

    /// Applies a whole message with one save. If that save fails, the records go in one at a time, so a bad one
    /// can't take the others with it.
    public func apply(_ items: [SyncItem]) {
        var changed = false
        for item in items where (try? change(item)) == true { changed = true }
        guard changed else { return }
        do { try context.save() } catch {
            context.rollback()
            for item in items {
                do { try apply(item) } catch { context.rollback() }
            }
        }
    }

    private func change(_ item: SyncItem) throws -> Bool {
        let changed: Bool
        switch item {
        case .split(let r): changed = try apply(r)
        case .session(let r): changed = try apply(r)
        case .cardio(let r): changed = try apply(r)
        case .customExercise(let def, let updatedAt): changed = try apply(def, updatedAt: updatedAt)
        case .profile: changed = false // Profiles live in UserDefaults; the app layer handles them.
        case .measurement(let r): changed = try apply(r)
        case .personalRecord(let r): changed = try apply(r)
        case .tape(let r): changed = try apply(r)
        case .delete(let t): changed = try apply(t)
        }
        return changed
    }

    func apply(_ r: SplitRecord) throws -> Bool {
        let id = r.id
        let existing = try context.fetch(FetchDescriptor<TrainingSplit>(predicate: #Predicate { $0.id == id })).first
        if let existing, existing.updatedAt >= r.updatedAt { return false }
        if let existing { context.delete(existing); try context.save() }
        if r.isActive { try deactivateOtherSplits(except: r.id) }
        let split = TrainingSplit(id: r.id, name: r.name, kind: r.kind, cycles: r.cycles, isActive: r.isActive,
                                  createdAt: r.createdAt, updatedAt: r.updatedAt)
        split.planData = r.plan.flatMap(RotationPlan.encode)
        context.insert(split)
        split.days = r.days.map { SplitDay(id: $0.id, index: $0.index, title: $0.title, muscles: $0.muscles,
                                           exerciseIDs: $0.exerciseIDs, isRest: $0.isRest) }
        return true
    }

    func apply(_ r: SessionRecord) throws -> Bool {
        let id = r.id
        let existing = try context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })).first
        if let existing, existing.updatedAt >= r.updatedAt { return false }
        if let existing { context.delete(existing); try context.save() }
        let session = WorkoutSession(id: r.id, startedAt: r.startedAt, endedAt: r.endedAt, splitID: r.splitID,
                                     splitDayIndex: r.splitDayIndex, splitDayID: r.splitDayID, oneOff: r.oneOff ?? false, dayTitle: r.dayTitle, source: r.source, updatedAt: r.updatedAt)
        session.averageHeartRate = r.averageHeartRate
        session.maxHeartRate = r.maxHeartRate
        session.activeEnergyKcal = r.activeEnergyKcal
        context.insert(session)
        session.entries = r.entries.map { e in
            let def = ExerciseDefinition(id: e.exerciseID, name: e.exerciseName, muscle: e.muscle, equipment: .bodyweight, pattern: .stationary)
            let entry = ExerciseEntry(id: e.id, order: e.order, exercise: def)
            entry.sets = e.sets.map { s in
                SetLog(id: s.id, order: s.order, startedAt: s.startedAt, endedAt: s.endedAt, reps: s.reps, detectedReps: s.detectedReps,
                       weight: s.weight, unit: s.unit, feltEffort: s.feltEffort, endReason: s.endReason, metrics: s.metrics)
            }
            return entry
        }
        return true
    }

    func apply(_ r: CardioRecord) throws -> Bool {
        let id = r.id
        let existing = try context.fetch(FetchDescriptor<CardioSession>(predicate: #Predicate { $0.id == id })).first
        if let existing, existing.updatedAt >= r.updatedAt { return false }
        if let existing { context.delete(existing); try context.save() }
        let c = CardioSession(id: r.id, mode: r.mode, startedAt: r.startedAt, endedAt: r.endedAt, distanceMeters: r.distanceMeters,
                              intervals: r.intervals, source: r.source, updatedAt: r.updatedAt)
        c.averageHeartRate = r.averageHeartRate
        c.maxHeartRate = r.maxHeartRate
        c.activeEnergyKcal = r.activeEnergyKcal
        c.reportedDistanceMeters = r.reportedDistanceMeters
        c.steps = r.steps
        if let route = r.route { c.route = route }
        context.insert(c)
        return true
    }

    func apply(_ r: BodyMeasurementRecord) throws -> Bool {
        let id = r.id
        let existing = try context.fetch(FetchDescriptor<BodyMeasurement>(predicate: #Predicate { $0.id == id })).first
        if let existing, existing.updatedAt >= r.updatedAt { return false }
        if let existing { context.delete(existing); try context.save() }
        context.insert(BodyMeasurement(id: r.id, date: r.date, weightKg: r.weightKg, heightCm: r.heightCm, bodyFatPercent: r.bodyFatPercent,
                                       waistCm: r.waistCm, note: r.note, source: r.source, updatedAt: r.updatedAt))
        return true
    }

    func apply(_ r: PersonalRecordRecord) throws -> Bool {
        let id = r.id
        let existing = try context.fetch(FetchDescriptor<PersonalRecord>(predicate: #Predicate { $0.id == id })).first
        if let existing, existing.updatedAt >= r.updatedAt { return false }
        if let existing { context.delete(existing); try context.save() }
        context.insert(PersonalRecord(id: r.id, kind: r.kind, subjectID: r.subjectID, subjectName: r.subjectName, value: r.value,
                                      weight: r.weight, reps: r.reps, unit: r.unit, achievedAt: r.achievedAt, sessionID: r.sessionID,
                                      setID: r.setID, cardioID: r.cardioID, previousValue: r.previousValue, isManual: r.isManual,
                                      note: r.note, updatedAt: r.updatedAt))
        return true
    }

    func apply(_ r: TapeCheckInRecord) throws -> Bool {
        let id = r.id
        let existing = try context.fetch(FetchDescriptor<TapeCheckIn>(predicate: #Predicate { $0.id == id })).first
        if let existing, existing.updatedAt >= r.updatedAt { return false }
        let readings = r.readings.reduce(into: [BodySite: Double]()) { result, pair in
            if let site = BodySite(rawValue: pair.key) { result[site] = pair.value }
        }
        if let existing {
            existing.date = r.date
            existing.readings = readings
            existing.note = r.note
            existing.updatedAt = r.updatedAt
        } else {
            context.insert(TapeCheckIn(id: r.id, date: r.date, readings: readings, note: r.note, updatedAt: r.updatedAt))
        }
        return true
    }

    func apply(_ def: ExerciseDefinition, updatedAt: Date) throws -> Bool {
        let id = def.id
        let existing = try context.fetch(FetchDescriptor<CustomExercise>(predicate: #Predicate { $0.id == id })).first
        if let existing, existing.updatedAt >= updatedAt { return false }
        if let existing { context.delete(existing); try context.save() }
        context.insert(CustomExercise(definition: def, updatedAt: updatedAt))
        return true
    }

    func apply(_ t: Tombstone) throws -> Bool {
        switch t.kind {
        case .split:
            guard let uuid = UUID(uuidString: t.id) else { return false }
            let found = try context.fetch(FetchDescriptor<TrainingSplit>(predicate: #Predicate { $0.id == uuid }))
            found.forEach(context.delete)
            return !found.isEmpty
        case .session:
            guard let uuid = UUID(uuidString: t.id) else { return false }
            let found = try context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == uuid }))
            found.forEach(context.delete)
            return !found.isEmpty
        case .cardio:
            guard let uuid = UUID(uuidString: t.id) else { return false }
            let found = try context.fetch(FetchDescriptor<CardioSession>(predicate: #Predicate { $0.id == uuid }))
            found.forEach(context.delete)
            return !found.isEmpty
        case .customExercise:
            let sid = t.id
            let found = try context.fetch(FetchDescriptor<CustomExercise>(predicate: #Predicate { $0.id == sid }))
            found.forEach(context.delete)
            return !found.isEmpty
        case .measurement:
            guard let uuid = UUID(uuidString: t.id) else { return false }
            let found = try context.fetch(FetchDescriptor<BodyMeasurement>(predicate: #Predicate { $0.id == uuid }))
            found.forEach(context.delete)
            return !found.isEmpty
        case .personalRecord:
            guard let uuid = UUID(uuidString: t.id) else { return false }
            let found = try context.fetch(FetchDescriptor<PersonalRecord>(predicate: #Predicate { $0.id == uuid }))
            found.forEach(context.delete)
            return !found.isEmpty
        case .tape:
            guard let uuid = UUID(uuidString: t.id) else { return false }
            let found = try context.fetch(FetchDescriptor<TapeCheckIn>(predicate: #Predicate { $0.id == uuid }))
            found.forEach(context.delete)
            return !found.isEmpty
        }
    }

    private func deactivateOtherSplits(except id: UUID) throws {
        let active = try context.fetch(FetchDescriptor<TrainingSplit>(predicate: #Predicate { $0.isActive && $0.id != id }))
        for s in active { s.isActive = false }
    }

    /// Everything in the store, for a full resync (e.g. first pairing).
    public func snapshot() throws -> [SyncItem] {
        var items: [SyncItem] = []
        items += try context.fetch(FetchDescriptor<TrainingSplit>()).map { .split($0.record) }
        items += try context.fetch(FetchDescriptor<CustomExercise>()).map { .customExercise($0.definition, updatedAt: $0.updatedAt) }
        items += try context.fetch(FetchDescriptor<WorkoutSession>()).map { .session($0.record) }
        items += try context.fetch(FetchDescriptor<CardioSession>()).map { .cardio($0.record) }
        items += try context.fetch(FetchDescriptor<BodyMeasurement>()).map { .measurement($0.record) }
        items += try context.fetch(FetchDescriptor<PersonalRecord>()).map { .personalRecord($0.record) }
        items += try context.fetch(FetchDescriptor<TapeCheckIn>()).map { .tape($0.record) }
        return items
    }
}
