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
    case walk, run, sprintIntervals

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .walk: "Walk"
        case .run: "Run"
        case .sprintIntervals: "Sprints"
        }
    }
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
