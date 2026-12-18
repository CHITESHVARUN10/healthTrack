import Foundation

/// Lengths are stored in centimetres; this is only how they are shown and typed.
public enum LengthUnit: String, Codable, CaseIterable, Sendable {
    case cm, inch

    public var symbol: String { self == .cm ? "cm" : "in" }
    /// Smallest change the entry controls step by.
    public var step: Double { self == .cm ? 0.1 : 0.125 }

    public func fromCentimetres(_ cm: Double) -> Double { self == .cm ? cm : cm / 2.54 }
    public func toCentimetres(_ value: Double) -> Double { self == .cm ? value : value * 2.54 }
}

public enum BodySide: String, Codable, Sendable {
    case left, right

    public var displayName: String { self == .left ? "Left" : "Right" }
}

/// A body part that is measured with a tape. Limbs are measured per side (see `BodySite`).
public enum BodyPart: String, Codable, CaseIterable, Sendable, Identifiable {
    case neck, shoulders, chest, upperArm, forearm, waist, hips, thigh, calf

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .neck: "Neck"
        case .shoulders: "Shoulders"
        case .chest: "Chest"
        case .upperArm: "Arm"
        case .forearm: "Forearm"
        case .waist: "Waist"
        case .hips: "Hips"
        case .thigh: "Thigh"
        case .calf: "Calf"
        }
    }

    public var isPaired: Bool { [.upperArm, .forearm, .thigh, .calf].contains(self) }

    public var sites: [BodySite] { BodySite.allCases.filter { $0.part == self } }

    /// How to take the measurement. Written for someone measuring themselves with a soft tape.
    public var guide: MeasureGuide {
        switch self {
        case .neck:
            MeasureGuide(
                landmark: "Just below the Adam's apple",
                steps: ["Stand tall and look straight ahead.",
                        "Wrap the tape around your neck just below the Adam's apple.",
                        "Keep it level all the way round and read it without pulling."],
                tip: "Don't tense your neck or tip your head back.")
        case .shoulders:
            MeasureGuide(
                landmark: "Widest point of both shoulders",
                steps: ["Stand relaxed with your arms by your sides.",
                        "Start at one shoulder and take the tape round your back, over the other shoulder and back across the chest.",
                        "Keep it over the widest part of both shoulders, level front and back.",
                        "Read it after a normal breath out."],
                tip: "This one is easiest with a helper or in front of a mirror.")
        case .chest:
            MeasureGuide(
                landmark: "Across the nipples, under the armpits",
                steps: ["Lift your arms a little and pass the tape behind you, across your shoulder blades.",
                        "Bring it round under your armpits and across your nipples.",
                        "Lower your arms and check the tape is level at the back.",
                        "Read it after a normal breath out. Don't puff your chest."],
                tip: "If the tape slips at the back, ask someone to check it or use a mirror.")
        case .upperArm:
            MeasureGuide(
                landmark: "Peak of the biceps, arm flexed",
                steps: ["Raise your arm to the side and bend it to flex the biceps hard.",
                        "Wrap the tape around the highest point of the biceps.",
                        "Keep the tape at a right angle to your arm and read it."],
                tip: "Measure the same side, flexed the same way, every time.")
        case .forearm:
            MeasureGuide(
                landmark: "Widest point, just below the elbow",
                steps: ["Hold your arm straight out, palm up, and make a tight fist.",
                        "Find the thickest part of the forearm, a few centimetres below the elbow.",
                        "Wrap the tape around it and read it."],
                tip: "Keep the fist clenched while you read.")
        case .waist:
            MeasureGuide(
                landmark: "Level with the belly button",
                steps: ["Stand relaxed with your feet together.",
                        "Wrap the tape around your stomach level with your belly button.",
                        "Breathe out normally and read it. Don't suck in."],
                tip: "Measure first thing in the morning, before eating, for the steadiest number.")
        case .hips:
            MeasureGuide(
                landmark: "Widest part of the glutes",
                steps: ["Stand with your feet together.",
                        "Wrap the tape around the widest part of your glutes.",
                        "Check it is level all the way round and read it."],
                tip: "Look side-on in a mirror to find the widest point.")
        case .thigh:
            MeasureGuide(
                landmark: "Just below the glutes",
                steps: ["Stand with your weight on both legs, feet hip-width apart.",
                        "Wrap the tape around the top of the thigh, just below the glute fold.",
                        "Keep it level and read it with the leg relaxed."],
                tip: "Same height every time: the widest part near the top.")
        case .calf:
            MeasureGuide(
                landmark: "Widest point of the calf",
                steps: ["Stand with your weight on both feet.",
                        "Wrap the tape around the thickest part of the calf.",
                        "Read it with the calf relaxed."],
                tip: "Slide the tape up and down a little to find the widest spot.")
        }
    }
}

public struct MeasureGuide: Hashable, Sendable {
    /// Where the tape goes, in a few words.
    public var landmark: String
    public var steps: [String]
    public var tip: String
}

/// One place the tape goes. Limbs have a left and a right site so differences between sides show up.
public enum BodySite: String, Codable, CaseIterable, Sendable, Identifiable {
    case neck, shoulders, chest
    case upperArmLeft, upperArmRight, forearmLeft, forearmRight
    case waist, hips
    case thighLeft, thighRight, calfLeft, calfRight

    public var id: String { rawValue }

    public var part: BodyPart {
        switch self {
        case .neck: .neck
        case .shoulders: .shoulders
        case .chest: .chest
        case .upperArmLeft, .upperArmRight: .upperArm
        case .forearmLeft, .forearmRight: .forearm
        case .waist: .waist
        case .hips: .hips
        case .thighLeft, .thighRight: .thigh
        case .calfLeft, .calfRight: .calf
        }
    }

    public var side: BodySide? {
        switch self {
        case .upperArmLeft, .forearmLeft, .thighLeft, .calfLeft: .left
        case .upperArmRight, .forearmRight, .thighRight, .calfRight: .right
        default: nil
        }
    }

    /// The other side of a paired site.
    public var mirror: BodySite? {
        switch self {
        case .upperArmLeft: .upperArmRight
        case .upperArmRight: .upperArmLeft
        case .forearmLeft: .forearmRight
        case .forearmRight: .forearmLeft
        case .thighLeft: .thighRight
        case .thighRight: .thighLeft
        case .calfLeft: .calfRight
        case .calfRight: .calfLeft
        default: nil
        }
    }

    public var displayName: String {
        guard let side else { return part.displayName }
        return "\(side.displayName) \(part.displayName.lowercased())"
    }

    /// For the waist and hips, a smaller number is usually the goal; for everything else, bigger is.
    public var growthIsGood: Bool { !(self == .waist || self == .hips) }

    /// Plausible adult range in centimetres. Entries outside it are almost certainly typos.
    public var plausibleRange: ClosedRange<Double> {
        switch part {
        case .neck: 25...65
        case .shoulders: 80...170
        case .chest: 60...160
        case .upperArm: 18...65
        case .forearm: 15...50
        case .waist: 50...170
        case .hips: 60...170
        case .thigh: 30...90
        case .calf: 22...60
        }
    }

    /// The order the guided check-in walks through: top of the body down, left before right.
    public static let guidedOrder: [BodySite] = [
        .neck, .shoulders, .chest, .upperArmLeft, .upperArmRight, .forearmLeft, .forearmRight,
        .waist, .hips, .thighLeft, .thighRight, .calfLeft, .calfRight,
    ]
}
