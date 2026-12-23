import Foundation

public enum MuscleGroup: String, Codable, CaseIterable, Sendable, Identifiable {
    case biceps, triceps, forearms, shoulders, chest, back, quads, hamstrings, glutes, calves, abs

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .biceps: "Biceps"
        case .triceps: "Triceps"
        case .forearms: "Forearms"
        case .shoulders: "Shoulders"
        case .chest: "Chest"
        case .back: "Back"
        case .quads: "Quads"
        case .hamstrings: "Hamstrings"
        case .glutes: "Glutes"
        case .calves: "Calves"
        case .abs: "Abs"
        }
    }
}

public enum Equipment: String, Codable, CaseIterable, Sendable {
    case barbell, dumbbell, cable, machine, bodyweight, kettlebell, ezBar, band
}

/// How the wrist moves during a rep. Used to tune the rep detector.
public enum MotionPattern: String, Codable, CaseIterable, Sendable {
    /// Forearm rotates around the elbow (curls, pushdowns, extensions). Strong wrist-tilt signal.
    case elbowHinge
    /// Arm rotates around the shoulder (raises, flyes). Strong wrist-tilt signal.
    case shoulderArc
    /// Wrist travels in a line without much tilt (presses, rows, pulldowns).
    case linearPush
    /// Whole body moves the wrist (squats, deadlifts, lunges).
    case wholeBody
    /// Arm sweeps around a vertical axis (cable fly, pec deck). Gravity barely moves; the gyroscope sees it.
    case horizontalArc
    /// Wrist slides forwards and back (seated cable row, face pull). Seen as travel across gravity.
    case horizontalPull
    /// Little wrist movement (leg machines, crunches). Reps must be entered manually.
    case stationary

    /// Whether the watch can reasonably count reps for this pattern.
    public var isTrackable: Bool { self != .stationary }
}

public enum SplitKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case broSplit, pushPullLegs, upperLower, fullBody, custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .broSplit: "Body-part split"
        case .pushPullLegs: "Push / Pull / Legs"
        case .upperLower: "Upper / Lower"
        case .fullBody: "Full body"
        case .custom: "Build my own"
        }
    }
}

public enum WeightUnit: String, Codable, CaseIterable, Sendable {
    case kg, lb

    public var step: Double { self == .kg ? 1.25 : 2.5 }

    public func convert(_ value: Double, to other: WeightUnit) -> Double {
        if self == other { return value }
        return self == .kg ? value * 2.20462 : value / 2.20462
    }
}

public enum CardioMode: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Outdoor walk (GPS).
    case walk
    /// Outdoor run (GPS). Sprint bursts inside a run are detected too.
    case run
    /// Outdoor sprint session: repeated all-out efforts with walk-back recovery (GPS).
    case sprintIntervals
    /// Treadmill walk. The watch estimates distance from arm swing; the console number can be entered after.
    case treadmillWalk
    /// Treadmill run.
    case treadmillRun

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .walk: "Outdoor walk"
        case .run: "Outdoor run"
        case .sprintIntervals: "Sprints"
        case .treadmillWalk: "Treadmill walk"
        case .treadmillRun: "Treadmill run"
        }
    }

    public var isIndoor: Bool { self == .treadmillWalk || self == .treadmillRun }
    public var isWalking: Bool { self == .walk || self == .treadmillWalk }
    /// Whether fast bursts are split out as sprint intervals. Treadmill speed is set by the machine, so it is not.
    public var detectsSprints: Bool { self == .run || self == .sprintIntervals }
    /// Speed (m/s) that opens a sprint interval. Sprint sessions use a lower bar so shorter accelerations count.
    public var sprintThreshold: Double { self == .sprintIntervals ? 4.2 : 4.8 }
}

public enum SetEndReason: String, Codable, Sendable {
    /// The watch saw the reps stop and the arm settle.
    case autoDetected
    /// The lifter tapped "End set" (on watch or phone).
    case manual
    /// Logged after the fact with no sensor data.
    case loggedOnly
}

public enum DeviceSource: String, Codable, Sendable {
    case watch, phone
}
