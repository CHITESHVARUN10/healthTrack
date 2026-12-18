import Foundation
import SwiftData

// MARK: - Body check-ins

/// One weigh-in (and optionally height, body fat, waist). Weight is always stored in kilograms, height in centimetres.
@Model
public final class BodyMeasurement {
    @Attribute(.unique) public var id: UUID
    public var date: Date
    public var weightKg: Double?
    public var heightCm: Double?
    public var bodyFatPercent: Double?
    public var waistCm: Double?
    public var note: String?
    /// "manual", "health" (imported from a smart scale via Health) or "watch".
    public var source: String
    public var updatedAt: Date

    public init(id: UUID = UUID(), date: Date = .now, weightKg: Double? = nil, heightCm: Double? = nil, bodyFatPercent: Double? = nil,
                waistCm: Double? = nil, note: String? = nil, source: String = "manual", updatedAt: Date = .now) {
        self.id = id
        self.date = date
        self.weightKg = weightKg
        self.heightCm = heightCm
        self.bodyFatPercent = bodyFatPercent
        self.waistCm = waistCm
        self.note = note
        self.source = source
        self.updatedAt = updatedAt
    }

    public var record: BodyMeasurementRecord {
        BodyMeasurementRecord(id: id, date: date, weightKg: weightKg, heightCm: heightCm, bodyFatPercent: bodyFatPercent,
                              waistCm: waistCm, note: note, source: source, updatedAt: updatedAt)
    }
}

public struct BodyMeasurementRecord: Codable, Hashable, Sendable {
    public var id: UUID
    public var date: Date
    public var weightKg: Double?
    public var heightCm: Double?
    public var bodyFatPercent: Double?
    public var waistCm: Double?
    public var note: String?
    public var source: String
    public var updatedAt: Date
}

// MARK: - Personal records

public enum RecordKind: String, Codable, CaseIterable, Sendable {
    /// Heaviest weight lifted for at least one rep.
    case heaviestWeight
    /// Best estimated one-rep max.
    case bestEstimatedMax
    /// Biggest single set (weight × reps).
    case bestSetVolume
    /// Most reps in one set at or above the weight of the previous best.
    case mostReps
    /// Longest distance in one session of a cardio mode (metres).
    case longestDistance
    /// Fastest average pace over at least 1 km (seconds per km, lower is better).
    case fastestPace
    /// Highest speed reached in a sprint (m/s).
    case topSprintSpeed
    /// Entered by hand (e.g. a competition lift).
    case manual

    public var lowerIsBetter: Bool { self == .fastestPace }

    public var displayName: String {
        switch self {
        case .heaviestWeight: "Heaviest weight"
        case .bestEstimatedMax: "Best estimated max"
        case .bestSetVolume: "Biggest set"
        case .mostReps: "Most reps"
        case .longestDistance: "Longest distance"
        case .fastestPace: "Fastest pace"
        case .topSprintSpeed: "Top sprint speed"
        case .manual: "Personal record"
        }
    }
}

/// A personal record. Records are never overwritten: each new best is a new row, so the history of PRs is kept.
@Model
public final class PersonalRecord {
    @Attribute(.unique) public var id: UUID
    public var kindRaw: String
    /// Exercise slug for strength records, or "cardio-<mode>" for cardio records.
    public var subjectID: String
    public var subjectName: String
    public var value: Double
    /// For strength records: weight lifted and reps (kept so the card can say "32.5 kg × 8").
    public var weight: Double?
    public var reps: Int?
    public var unitRaw: String?
    public var achievedAt: Date
    public var sessionID: UUID?
    public var setID: UUID?
    public var cardioID: UUID?
    /// The best this record beat, for "+2.5 kg" style labels.
    public var previousValue: Double?
    public var isManual: Bool
    public var note: String?
    public var updatedAt: Date

    public init(id: UUID = UUID(), kind: RecordKind, subjectID: String, subjectName: String, value: Double, weight: Double? = nil,
                reps: Int? = nil, unit: WeightUnit? = nil, achievedAt: Date, sessionID: UUID? = nil, setID: UUID? = nil,
                cardioID: UUID? = nil, previousValue: Double? = nil, isManual: Bool = false, note: String? = nil, updatedAt: Date = .now) {
        self.id = id
        self.kindRaw = kind.rawValue
        self.subjectID = subjectID
        self.subjectName = subjectName
        self.value = value
        self.weight = weight
        self.reps = reps
        self.unitRaw = unit?.rawValue
        self.achievedAt = achievedAt
        self.sessionID = sessionID
        self.setID = setID
        self.cardioID = cardioID
        self.previousValue = previousValue
        self.isManual = isManual
        self.note = note
        self.updatedAt = updatedAt
    }

    public var kind: RecordKind { RecordKind(rawValue: kindRaw) ?? .manual }
    public var unit: WeightUnit? { unitRaw.flatMap(WeightUnit.init(rawValue:)) }

    public var record: PersonalRecordRecord {
        PersonalRecordRecord(id: id, kind: kind, subjectID: subjectID, subjectName: subjectName, value: value, weight: weight, reps: reps,
                             unit: unit, achievedAt: achievedAt, sessionID: sessionID, setID: setID, cardioID: cardioID,
                             previousValue: previousValue, isManual: isManual, note: note, updatedAt: updatedAt)
    }
}

public struct PersonalRecordRecord: Codable, Hashable, Sendable {
    public var id: UUID
    public var kind: RecordKind
    public var subjectID: String
    public var subjectName: String
    public var value: Double
    public var weight: Double?
    public var reps: Int?
    public var unit: WeightUnit?
    public var achievedAt: Date
    public var sessionID: UUID?
    public var setID: UUID?
    public var cardioID: UUID?
    public var previousValue: Double?
    public var isManual: Bool
    public var note: String?
    public var updatedAt: Date
}

// MARK: - Progress photos and videos

public enum MediaKind: String, Codable, Sendable { case photo, video }

public enum BodyPose: String, Codable, CaseIterable, Sendable, Identifiable {
    case front, sideLeft, sideRight, back, frontDoubleBiceps, backDoubleBiceps, frontLatSpread, custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .front: "Front, relaxed"
        case .sideLeft: "Left side"
        case .sideRight: "Right side"
        case .back: "Back, relaxed"
        case .frontDoubleBiceps: "Front double biceps"
        case .backDoubleBiceps: "Back double biceps"
        case .frontLatSpread: "Front lat spread"
        case .custom: "Other"
        }
    }

    /// The poses the guided check-in walks through, in order.
    public static let guidedSequence: [BodyPose] = [.front, .sideLeft, .back, .sideRight, .frontDoubleBiceps, .backDoubleBiceps]
}

/// A photo or video of the lifter. The file itself lives in the Photos library (the "WatchTrack" album);
/// this row only keeps the Photos identifier plus what the photo is of.
///
/// Phone-only: Photos identifiers mean nothing on another device, so these rows are not synced to the watch.
@Model
public final class ProgressMedia {
    @Attribute(.unique) public var id: UUID
    public var kindRaw: String
    public var poseRaw: String
    /// `PHAsset.localIdentifier`.
    public var assetIdentifier: String
    public var capturedAt: Date
    public var durationSeconds: Double?
    /// Body weight at the time, copied from the nearest weigh-in so comparisons can show it.
    public var bodyWeightKg: Double?
    /// Groups the photos taken in one guided check-in.
    public var checkInID: UUID?
    public var linkedRecordID: UUID?
    public var linkedSessionID: UUID?
    public var exerciseID: String?
    public var note: String?
    /// Set when the asset was deleted from Photos. The row is kept so the gap shows in the timeline.
    public var isMissing: Bool
    public var updatedAt: Date

    public init(id: UUID = UUID(), kind: MediaKind, pose: BodyPose, assetIdentifier: String, capturedAt: Date = .now,
                durationSeconds: Double? = nil, bodyWeightKg: Double? = nil, checkInID: UUID? = nil, linkedRecordID: UUID? = nil,
                linkedSessionID: UUID? = nil, exerciseID: String? = nil, note: String? = nil) {
        self.id = id
        self.kindRaw = kind.rawValue
        self.poseRaw = pose.rawValue
        self.assetIdentifier = assetIdentifier
        self.capturedAt = capturedAt
        self.durationSeconds = durationSeconds
        self.bodyWeightKg = bodyWeightKg
        self.checkInID = checkInID
        self.linkedRecordID = linkedRecordID
        self.linkedSessionID = linkedSessionID
        self.exerciseID = exerciseID
        self.note = note
        self.isMissing = false
        self.updatedAt = .now
    }

    public var kind: MediaKind { MediaKind(rawValue: kindRaw) ?? .photo }
    public var pose: BodyPose { BodyPose(rawValue: poseRaw) ?? .custom }
}
