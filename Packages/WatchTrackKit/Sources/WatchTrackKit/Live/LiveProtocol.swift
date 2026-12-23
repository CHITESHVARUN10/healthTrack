import Foundation

// The live channel used while a workout is running. The watch owns the workout and broadcasts a
// snapshot whenever something changes; the phone renders the snapshot and sends commands back.
// Because the watch is the single authority, the two screens can never disagree.

public enum LivePhase: String, Codable, Sendable {
    /// Choosing the next exercise.
    case choosingExercise
    /// Exercise chosen, waiting for the first rep (or a tap on Start set).
    case ready
    /// Reps are being counted.
    case lifting
    /// Set finished, waiting for the weight and reps to be confirmed.
    case logging
    /// Between sets. Heart-rate recovery is being measured.
    case resting
    case finished
}

public struct PendingSet: Codable, Hashable, Sendable {
    public var setID: UUID
    public var detectedReps: Int
    public var suggestedWeight: Double
    public var durationSeconds: Double
    public var grind: Double?

    public init(setID: UUID, detectedReps: Int, suggestedWeight: Double, durationSeconds: Double, grind: Double?) {
        self.setID = setID
        self.detectedReps = detectedReps
        self.suggestedWeight = suggestedWeight
        self.durationSeconds = durationSeconds
        self.grind = grind
    }
}

public struct LoggedSetSummary: Codable, Hashable, Sendable {
    public var reps: Int
    public var weight: Double
    public var grind: Double?

    public init(reps: Int, weight: Double, grind: Double?) {
        self.reps = reps
        self.weight = weight
        self.grind = grind
    }
}

public struct LiveSnapshot: Codable, Hashable, Sendable {
    public var sessionID: UUID
    public var dayTitle: String
    public var startedAt: Date
    public var phase: LivePhase
    public var unit: WeightUnit
    public var heartRate: Double?
    public var activeEnergyKcal: Double?
    public var exerciseID: String?
    public var exerciseName: String?
    /// 1-based number of the set being done or logged.
    public var setNumber: Int
    public var liveReps: Int
    /// Older watches send only the count. Keep missing timing distinct from measured reps.
    public var repDurations: [Double]?
    public var pending: PendingSet?
    /// Sets already logged for the current exercise in this session.
    public var loggedSets: [LoggedSetSummary]
    public var restEndsAt: Date?
    public var plannedExerciseIDs: [String]
    /// Original day groups, independent of extra exercises picked mid-workout.
    /// Empty for free sessions and absent on older watches.
    public var dayMuscles: [MuscleGroup]?
    public var completedExerciseIDs: [String]
    /// Personal records the last saved set beat (empty when none).
    public var lastSetRecords: [RecordKind]?

    public init(sessionID: UUID, dayTitle: String, startedAt: Date, phase: LivePhase, unit: WeightUnit,
                heartRate: Double? = nil, activeEnergyKcal: Double? = nil, exerciseID: String? = nil, exerciseName: String? = nil,
                setNumber: Int = 1, liveReps: Int = 0, pending: PendingSet? = nil, loggedSets: [LoggedSetSummary] = [],
                restEndsAt: Date? = nil, plannedExerciseIDs: [String] = [], completedExerciseIDs: [String] = []) {
        self.sessionID = sessionID
        self.dayTitle = dayTitle
        self.startedAt = startedAt
        self.phase = phase
        self.unit = unit
        self.heartRate = heartRate
        self.activeEnergyKcal = activeEnergyKcal
        self.exerciseID = exerciseID
        self.exerciseName = exerciseName
        self.setNumber = setNumber
        self.liveReps = liveReps
        self.pending = pending
        self.loggedSets = loggedSets
        self.restEndsAt = restEndsAt
        self.plannedExerciseIDs = plannedExerciseIDs
        self.completedExerciseIDs = completedExerciseIDs
        self.lastSetRecords = nil
    }
}

public enum LiveCommand: Codable, Hashable, Sendable {
    case selectExercise(id: String)
    case startSet
    case endSet
    case logSet(setID: UUID, weight: Double, reps: Int, feltEffort: Int?)
    case discardSet(setID: UUID)
    case skipRest
    case finishExercise
    case endWorkout
}

/// "Start this day on the watch", sent by the phone together with its copy of the split, so the watch starts the
/// day the phone showed (including a swap made a moment ago) rather than working it out from data that may not
/// have synced yet.
public struct StartRequest: Codable, Hashable, Sendable {
    public var id: UUID
    public var requestedAt: Date
    public var split: SplitRecord?
    public var dayID: UUID?

    public init(id: UUID = UUID(), requestedAt: Date = .now, split: SplitRecord?, dayID: UUID?) {
        self.id = id
        self.requestedAt = requestedAt
        self.split = split
        self.dayID = dayID
    }

    /// Requests are only acted on for a couple of minutes (application context is kept by the system).
    public var isFresh: Bool { Date.now.timeIntervalSince(requestedAt) < 120 }
}

public enum LiveMessage: Codable, Hashable, Sendable {
    case snapshot(LiveSnapshot)
    case command(LiveCommand)
    /// Sent once by the watch when the workout ends, so the phone can close its live screen.
    case ended(sessionID: UUID)
    /// Phone → watch: start this day.
    case start(StartRequest)

    public func encoded() throws -> Data { try JSONEncoder().encode(self) }
    public static func decode(_ data: Data) throws -> LiveMessage { try JSONDecoder().decode(LiveMessage.self, from: data) }
}
