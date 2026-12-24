import Foundation
import SwiftData

// MARK: - Splits

@Model
public final class TrainingSplit {
    @Attribute(.unique) public var id: UUID
    public var name: String
    public var kindRaw: String
    /// When true the days repeat forever (day 3 → day 1). When false the plan stops after the last day.
    public var cycles: Bool
    public var isActive: Bool
    /// JSON `RotationPlan`: today's swap and any scheduled restart. Nil when there is neither.
    public var planData: Data?
    public var createdAt: Date
    public var updatedAt: Date
    @Relationship(deleteRule: .cascade, inverse: \SplitDay.split) public var days: [SplitDay]

    public init(id: UUID = UUID(), name: String, kind: SplitKind, cycles: Bool = true, isActive: Bool = true,
                createdAt: Date = .now, updatedAt: Date = .now, days: [SplitDay] = []) {
        self.id = id
        self.name = name
        self.kindRaw = kind.rawValue
        self.cycles = cycles
        self.isActive = isActive
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.days = days
    }

    public var kind: SplitKind { SplitKind(rawValue: kindRaw) ?? .custom }
    public var orderedDays: [SplitDay] { days.sorted { $0.index < $1.index } }

    public var plan: RotationPlan {
        get { RotationPlan.decode(planData) }
        set { planData = RotationPlan.encode(newValue) }
    }

    /// Days in the order the rotation runs at `date` (the scheduled order once a restart has begun).
    public func rotationDays(at date: Date = .now) -> [SplitDay] {
        let byID = Dictionary(uniqueKeysWithValues: days.map { ($0.id, $0) })
        return SplitScheduler.order(of: days.map(\.rotationDay), plan: plan, at: date).compactMap { byID[$0.id] }
    }

    /// Zero-based place of `day` in the rotation at `date`, for "Day 2 of 3".
    public func position(of day: SplitDay, at date: Date = .now) -> Int? {
        rotationDays(at: date).firstIndex { $0.id == day.id }
    }

    /// The day a session of this split was, matched by id, then index, then title.
    public func day(for session: WorkoutSession) -> SplitDay? {
        guard session.splitID == id else { return nil }
        guard let found = SplitScheduler.resolve(session.rotationItem, in: days.map(\.rotationDay)) else { return nil }
        return days.first { $0.id == found.id }
    }
}

@Model
public final class SplitDay {
    @Attribute(.unique) public var id: UUID
    public var index: Int
    public var title: String
    public var musclesRaw: [String]
    public var exerciseIDs: [String]
    public var isRest: Bool
    public var split: TrainingSplit?

    public init(id: UUID = UUID(), index: Int, title: String, muscles: [MuscleGroup], exerciseIDs: [String], isRest: Bool = false) {
        self.id = id
        self.index = index
        self.title = title
        self.musclesRaw = muscles.map(\.rawValue)
        self.exerciseIDs = exerciseIDs
        self.isRest = isRest
    }

    public var muscles: [MuscleGroup] { musclesRaw.compactMap(MuscleGroup.init(rawValue:)) }
    public var rotationDay: RotationDay { RotationDay(id: id, index: index, title: title) }
}

// MARK: - Custom exercises

@Model
public final class CustomExercise {
    @Attribute(.unique) public var id: String
    public var name: String
    public var muscleRaw: String
    public var equipmentRaw: String
    public var patternRaw: String
    public var unilateral: Bool
    public var updatedAt: Date

    public init(definition: ExerciseDefinition, updatedAt: Date = .now) {
        self.id = definition.id
        self.name = definition.name
        self.muscleRaw = definition.muscle.rawValue
        self.equipmentRaw = definition.equipment.rawValue
        self.patternRaw = definition.pattern.rawValue
        self.unilateral = definition.unilateral
        self.updatedAt = updatedAt
    }

    public var definition: ExerciseDefinition {
        ExerciseDefinition(id: id, name: name,
                           muscle: MuscleGroup(rawValue: muscleRaw) ?? .abs,
                           equipment: Equipment(rawValue: equipmentRaw) ?? .bodyweight,
                           pattern: MotionPattern(rawValue: patternRaw) ?? .stationary,
                           unilateral: unilateral)
    }
}

// MARK: - Strength sessions

@Model
public final class WorkoutSession {
    @Attribute(.unique) public var id: UUID
    public var startedAt: Date
    public var endedAt: Date?
    public var splitID: UUID?
    public var splitDayIndex: Int?
    /// The split day's id. Index alone breaks when days are reordered; older sessions only have the index.
    public var splitDayID: UUID?
    /// True when this was a one-off swap that shouldn't move the rotation. Nil (older sessions) means false.
    public var oneOff: Bool?
    public var dayTitle: String
    public var sourceRaw: String
    public var averageHeartRate: Double?
    public var maxHeartRate: Double?
    public var activeEnergyKcal: Double?
    public var updatedAt: Date
    @Relationship(deleteRule: .cascade, inverse: \ExerciseEntry.session) public var entries: [ExerciseEntry]

    public init(id: UUID = UUID(), startedAt: Date = .now, endedAt: Date? = nil, splitID: UUID? = nil, splitDayIndex: Int? = nil,
                splitDayID: UUID? = nil, oneOff: Bool = false,
                dayTitle: String, source: DeviceSource, updatedAt: Date = .now, entries: [ExerciseEntry] = []) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.splitID = splitID
        self.splitDayIndex = splitDayIndex
        self.splitDayID = splitDayID
        self.oneOff = oneOff ? true : nil
        self.dayTitle = dayTitle
        self.sourceRaw = source.rawValue
        self.updatedAt = updatedAt
        self.entries = entries
    }

    public var source: DeviceSource { DeviceSource(rawValue: sourceRaw) ?? .watch }
    public var orderedEntries: [ExerciseEntry] { entries.sorted { $0.order < $1.order } }
    public var isFinished: Bool { endedAt != nil }
    public var countsInRotation: Bool { oneOff != true }
    public var rotationItem: RotationHistoryItem {
        RotationHistoryItem(dayID: splitDayID, dayIndex: splitDayIndex, title: dayTitle, startedAt: startedAt, countsInRotation: countsInRotation)
    }
}

@Model
public final class ExerciseEntry {
    @Attribute(.unique) public var id: UUID
    public var order: Int
    public var exerciseID: String
    public var exerciseName: String
    public var muscleRaw: String
    public var session: WorkoutSession?
    @Relationship(deleteRule: .cascade, inverse: \SetLog.entry) public var sets: [SetLog]

    public init(id: UUID = UUID(), order: Int, exercise: ExerciseDefinition, sets: [SetLog] = []) {
        self.id = id
        self.order = order
        self.exerciseID = exercise.id
        self.exerciseName = exercise.name
        self.muscleRaw = exercise.muscle.rawValue
        self.sets = sets
    }

    public var muscle: MuscleGroup { MuscleGroup(rawValue: muscleRaw) ?? .abs }
    public var orderedSets: [SetLog] { sets.sorted { $0.order < $1.order } }
}

@Model
public final class SetLog {
    @Attribute(.unique) public var id: UUID
    public var order: Int
    public var startedAt: Date
    public var endedAt: Date
    public var reps: Int
    /// What the watch counted, kept even when the lifter corrects `reps`. Helps tune the detector later.
    public var detectedReps: Int?
    public var weight: Double
    public var unitRaw: String
    /// Optional "how hard did that feel" from the lifter, 1–10.
    public var feltEffort: Int?
    public var endReasonRaw: String
    public var metrics: SetMetrics?
    public var entry: ExerciseEntry?

    public init(id: UUID = UUID(), order: Int, startedAt: Date, endedAt: Date, reps: Int, detectedReps: Int? = nil,
                weight: Double, unit: WeightUnit, feltEffort: Int? = nil, endReason: SetEndReason, metrics: SetMetrics? = nil) {
        self.id = id
        self.order = order
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.reps = reps
        self.detectedReps = detectedReps
        self.weight = weight
        self.unitRaw = unit.rawValue
        self.feltEffort = feltEffort
        self.endReasonRaw = endReason.rawValue
        self.metrics = metrics
    }

    public var unit: WeightUnit { WeightUnit(rawValue: unitRaw) ?? .kg }
    public var endReason: SetEndReason { SetEndReason(rawValue: endReasonRaw) ?? .manual }
    public var duration: TimeInterval { endedAt.timeIntervalSince(startedAt) }
}

/// Everything the watch measured about one set.
public struct SetMetrics: Codable, Hashable, Sendable {
    public var heartRateAtStart: Double?
    public var heartRatePeak: Double?
    public var heartRateAtEnd: Double?
    /// Beats per minute dropped in the 60 s after the set. Bigger is better conditioning.
    public var heartRateRecovery60: Double?
    /// Seconds per rep, in order.
    public var repDurations: [Double]
    /// Size of each rep's wrist movement, arbitrary units. A shrinking value means a shorter range of motion.
    public var repAmplitudes: [Double]
    /// Tremor energy per rep (high-frequency shake). Rises as muscles near failure.
    public var repTremor: [Double]
    /// The 0–100 "grind" score. See `Effort.grind`.
    public var grind: Double?

    public init(heartRateAtStart: Double? = nil, heartRatePeak: Double? = nil, heartRateAtEnd: Double? = nil,
                heartRateRecovery60: Double? = nil, repDurations: [Double] = [], repAmplitudes: [Double] = [],
                repTremor: [Double] = [], grind: Double? = nil) {
        self.heartRateAtStart = heartRateAtStart
        self.heartRatePeak = heartRatePeak
        self.heartRateAtEnd = heartRateAtEnd
        self.heartRateRecovery60 = heartRateRecovery60
        self.repDurations = repDurations
        self.repAmplitudes = repAmplitudes
        self.repTremor = repTremor
        self.grind = grind
    }
}

// MARK: - Cardio

public struct CardioInterval: Codable, Hashable, Sendable {
    public var startOffset: TimeInterval
    public var duration: TimeInterval
    public var distanceMeters: Double
    public var peakSpeed: Double
    public var isSprint: Bool

    public init(startOffset: TimeInterval, duration: TimeInterval, distanceMeters: Double, peakSpeed: Double, isSprint: Bool) {
        self.startOffset = startOffset
        self.duration = duration
        self.distanceMeters = distanceMeters
        self.peakSpeed = peakSpeed
        self.isSprint = isSprint
    }

    public var averageSpeed: Double { duration > 0 ? distanceMeters / duration : 0 }
}

@Model
public final class CardioSession {
    @Attribute(.unique) public var id: UUID
    public var modeRaw: String
    public var startedAt: Date
    public var endedAt: Date?
    public var distanceMeters: Double
    public var averageHeartRate: Double?
    public var maxHeartRate: Double?
    public var activeEnergyKcal: Double?
    public var intervals: [CardioInterval]
    public var sourceRaw: String
    /// Distance read off the treadmill console, entered after an indoor session. Overrides the watch's estimate.
    public var reportedDistanceMeters: Double?
    public var steps: Double?
    /// The GPS track of outdoor sessions (see `RouteMath.encode`). Kept outside the main store row because it can be large.
    @Attribute(.externalStorage) public var routeData: Data?
    public var updatedAt: Date

    public init(id: UUID = UUID(), mode: CardioMode, startedAt: Date = .now, endedAt: Date? = nil, distanceMeters: Double = 0,
                intervals: [CardioInterval] = [], source: DeviceSource = .watch, updatedAt: Date = .now) {
        self.id = id
        self.modeRaw = mode.rawValue
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.distanceMeters = distanceMeters
        self.intervals = intervals
        self.sourceRaw = source.rawValue
        self.updatedAt = updatedAt
    }

    public var mode: CardioMode { CardioMode(rawValue: modeRaw) ?? .run }
    public var duration: TimeInterval { (endedAt ?? .now).timeIntervalSince(startedAt) }
    /// The treadmill's number when entered, otherwise the watch's measurement.
    public var effectiveDistanceMeters: Double { reportedDistanceMeters ?? distanceMeters }
    /// Seconds per kilometre.
    public var averagePace: Double? { effectiveDistanceMeters > 50 ? duration / (effectiveDistanceMeters / 1000) : nil }

    /// The GPS track, oldest first. Empty for indoor sessions and sessions recorded before routes were kept.
    public var route: [RoutePoint] {
        get { RouteMath.decode(routeData) }
        set { routeData = RouteMath.encode(newValue) }
    }

    public var hasRoute: Bool { routeData != nil }
}

// MARK: - Container

public enum WatchTrackSchema {
    public static let models: [any PersistentModel.Type] = [
        TrainingSplit.self, SplitDay.self, CustomExercise.self,
        WorkoutSession.self, ExerciseEntry.self, SetLog.self, CardioSession.self,
        BodyMeasurement.self, PersonalRecord.self, ProgressMedia.self, TapeCheckIn.self,
    ]

    public static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(models)
        let config = ModelConfiguration("WatchTrack", schema: schema, isStoredInMemoryOnly: inMemory)
        return try ModelContainer(for: schema, configurations: [config])
    }
}
