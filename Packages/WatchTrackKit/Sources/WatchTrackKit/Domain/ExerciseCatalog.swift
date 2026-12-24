import Foundation

public struct ExerciseDefinition: Codable, Hashable, Sendable, Identifiable {
    /// Stable slug. Built-ins use a readable slug, custom exercises use "custom-<uuid>".
    public var id: String
    public var name: String
    public var muscle: MuscleGroup
    public var equipment: Equipment
    public var pattern: MotionPattern
    /// True when the exercise is done one arm at a time. The watch only sees the arm it is worn on.
    public var unilateral: Bool

    /// Accept partial words in any order, including dictated punctuation.
    /// For example, “curl cable” and “cable bicep” can include equipment or muscle.
    public func matchesExerciseSearch(_ query: String) -> Bool {
        let terms = query.split { !$0.isLetter && !$0.isNumber }
        guard !terms.isEmpty else { return query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let fields = [name, muscle.displayName, equipment.rawValue]
        return terms.allSatisfy { term in
            fields.contains { $0.localizedStandardContains(String(term)) }
        }
    }

    public init(id: String, name: String, muscle: MuscleGroup, equipment: Equipment, pattern: MotionPattern, unilateral: Bool = false) {
        self.id = id
        self.name = name
        self.muscle = muscle
        self.equipment = equipment
        self.pattern = pattern
        self.unilateral = unilateral
    }
}

public enum ExerciseCatalog {
    public static let all: [ExerciseDefinition] = [
        // Biceps
        .init(id: "barbell-curl", name: "Barbell curl", muscle: .biceps, equipment: .barbell, pattern: .elbowHinge),
        .init(id: "dumbbell-curl", name: "Dumbbell curl", muscle: .biceps, equipment: .dumbbell, pattern: .elbowHinge),
        .init(id: "hammer-curl", name: "Hammer curl", muscle: .biceps, equipment: .dumbbell, pattern: .elbowHinge),
        .init(id: "incline-curl", name: "Incline dumbbell curl", muscle: .biceps, equipment: .dumbbell, pattern: .elbowHinge),
        .init(id: "preacher-curl", name: "Preacher curl", muscle: .biceps, equipment: .ezBar, pattern: .elbowHinge),
        .init(id: "cable-curl", name: "Cable curl", muscle: .biceps, equipment: .cable, pattern: .elbowHinge),
        .init(id: "concentration-curl", name: "Concentration curl", muscle: .biceps, equipment: .dumbbell, pattern: .elbowHinge, unilateral: true),
        .init(id: "ez-bar-curl", name: "EZ-bar curl", muscle: .biceps, equipment: .ezBar, pattern: .elbowHinge),
        // Triceps
        .init(id: "tricep-pushdown", name: "Tricep pushdown", muscle: .triceps, equipment: .cable, pattern: .elbowHinge),
        .init(id: "rope-pushdown", name: "Rope pushdown", muscle: .triceps, equipment: .cable, pattern: .elbowHinge),
        .init(id: "overhead-extension", name: "Overhead tricep extension", muscle: .triceps, equipment: .dumbbell, pattern: .elbowHinge),
        .init(id: "single-arm-extension", name: "Single-arm tricep extension", muscle: .triceps, equipment: .dumbbell, pattern: .elbowHinge, unilateral: true),
        .init(id: "skull-crusher", name: "Skull crusher", muscle: .triceps, equipment: .ezBar, pattern: .elbowHinge),
        .init(id: "close-grip-bench", name: "Close-grip bench press", muscle: .triceps, equipment: .barbell, pattern: .linearPush),
        .init(id: "dips", name: "Dips", muscle: .triceps, equipment: .bodyweight, pattern: .wholeBody),
        .init(id: "kickback", name: "Tricep kickback", muscle: .triceps, equipment: .dumbbell, pattern: .elbowHinge, unilateral: true),
        // Forearms
        .init(id: "wrist-curl", name: "Wrist curl", muscle: .forearms, equipment: .dumbbell, pattern: .elbowHinge),
        .init(id: "reverse-curl", name: "Reverse curl", muscle: .forearms, equipment: .ezBar, pattern: .elbowHinge),
        // Shoulders
        .init(id: "overhead-press", name: "Overhead press", muscle: .shoulders, equipment: .barbell, pattern: .linearPush),
        .init(id: "dumbbell-shoulder-press", name: "Dumbbell shoulder press", muscle: .shoulders, equipment: .dumbbell, pattern: .linearPush),
        .init(id: "lateral-raise", name: "Lateral raise", muscle: .shoulders, equipment: .dumbbell, pattern: .shoulderArc),
        .init(id: "cable-lateral-raise", name: "Cable lateral raise", muscle: .shoulders, equipment: .cable, pattern: .shoulderArc, unilateral: true),
        .init(id: "front-raise", name: "Front raise", muscle: .shoulders, equipment: .dumbbell, pattern: .shoulderArc),
        .init(id: "rear-delt-fly", name: "Dumbbell rear delt fly", muscle: .shoulders, equipment: .dumbbell, pattern: .shoulderArc),
        .init(id: "face-pull", name: "Face pull", muscle: .shoulders, equipment: .cable, pattern: .horizontalPull),
        .init(id: "upright-row", name: "Upright row", muscle: .shoulders, equipment: .barbell, pattern: .linearPush),
        .init(id: "shrug", name: "Dumbbell shrug", muscle: .shoulders, equipment: .dumbbell, pattern: .linearPush),
        .init(id: "barbell-shrug", name: "Barbell shrug", muscle: .shoulders, equipment: .barbell, pattern: .linearPush),
        .init(id: "reverse-pec-deck", name: "Machine rear delt fly", muscle: .shoulders, equipment: .machine, pattern: .horizontalArc),
        // Chest
        .init(id: "bench-press", name: "Bench press", muscle: .chest, equipment: .barbell, pattern: .linearPush),
        .init(id: "incline-bench", name: "Incline bench press", muscle: .chest, equipment: .barbell, pattern: .linearPush),
        .init(id: "dumbbell-press", name: "Flat dumbbell press", muscle: .chest, equipment: .dumbbell, pattern: .linearPush),
        .init(id: "incline-dumbbell-press", name: "Incline dumbbell press", muscle: .chest, equipment: .dumbbell, pattern: .linearPush),
        .init(id: "cable-fly", name: "Cable chest fly", muscle: .chest, equipment: .cable, pattern: .horizontalArc),
        .init(id: "pec-deck", name: "Machine chest fly", muscle: .chest, equipment: .machine, pattern: .horizontalArc),
        .init(id: "dumbbell-fly", name: "Dumbbell fly", muscle: .chest, equipment: .dumbbell, pattern: .shoulderArc),
        .init(id: "push-up", name: "Push-up", muscle: .chest, equipment: .bodyweight, pattern: .wholeBody),
        // Back
        .init(id: "pull-up", name: "Pull-up", muscle: .back, equipment: .bodyweight, pattern: .wholeBody),
        .init(id: "lat-pulldown", name: "Lat pulldown", muscle: .back, equipment: .cable, pattern: .linearPush),
        .init(id: "barbell-row", name: "Barbell row", muscle: .back, equipment: .barbell, pattern: .linearPush),
        .init(id: "dumbbell-row", name: "One-arm dumbbell row", muscle: .back, equipment: .dumbbell, pattern: .linearPush, unilateral: true),
        .init(id: "seated-cable-row", name: "Seated cable row", muscle: .back, equipment: .cable, pattern: .horizontalPull),
        .init(id: "machine-row", name: "Seated machine row", muscle: .back, equipment: .machine, pattern: .horizontalPull),
        .init(id: "t-bar-row", name: "T-bar row", muscle: .back, equipment: .barbell, pattern: .linearPush),
        .init(id: "deadlift", name: "Deadlift", muscle: .back, equipment: .barbell, pattern: .wholeBody),
        .init(id: "back-extension", name: "Back extension", muscle: .back, equipment: .bodyweight, pattern: .wholeBody),
        .init(id: "straight-arm-pulldown", name: "Straight-arm pulldown", muscle: .back, equipment: .cable, pattern: .shoulderArc),
        // Legs
        .init(id: "back-squat", name: "Back squat", muscle: .quads, equipment: .barbell, pattern: .wholeBody),
        .init(id: "front-squat", name: "Front squat", muscle: .quads, equipment: .barbell, pattern: .wholeBody),
        .init(id: "leg-press", name: "Leg press", muscle: .quads, equipment: .machine, pattern: .stationary),
        .init(id: "leg-extension", name: "Leg extension", muscle: .quads, equipment: .machine, pattern: .stationary),
        .init(id: "bulgarian-split-squat", name: "Bulgarian split squat", muscle: .quads, equipment: .dumbbell, pattern: .wholeBody),
        .init(id: "walking-lunge", name: "Walking lunge", muscle: .quads, equipment: .dumbbell, pattern: .wholeBody),
        .init(id: "romanian-deadlift", name: "Romanian deadlift", muscle: .hamstrings, equipment: .barbell, pattern: .wholeBody),
        .init(id: "leg-curl", name: "Leg curl", muscle: .hamstrings, equipment: .machine, pattern: .stationary),
        .init(id: "hip-thrust", name: "Hip thrust", muscle: .glutes, equipment: .barbell, pattern: .wholeBody),
        // The wrist only rises 5–10 cm, too little to count reliably, so reps are entered.
        .init(id: "calf-raise", name: "Standing calf raise", muscle: .calves, equipment: .machine, pattern: .stationary),
        .init(id: "seated-calf-raise", name: "Seated calf raise", muscle: .calves, equipment: .machine, pattern: .stationary),
        // Abs
        .init(id: "hanging-leg-raise", name: "Hanging leg raise", muscle: .abs, equipment: .bodyweight, pattern: .wholeBody),
        .init(id: "cable-crunch", name: "Cable crunch", muscle: .abs, equipment: .cable, pattern: .wholeBody),
        .init(id: "crunch", name: "Crunch", muscle: .abs, equipment: .bodyweight, pattern: .stationary),
        .init(id: "plank", name: "Plank", muscle: .abs, equipment: .bodyweight, pattern: .stationary),
        .init(id: "ab-wheel", name: "Ab wheel rollout", muscle: .abs, equipment: .bodyweight, pattern: .wholeBody),
        .init(id: "russian-twist", name: "Russian twist", muscle: .abs, equipment: .bodyweight, pattern: .wholeBody),
    ]

    private static let byID: [String: ExerciseDefinition] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    public static func definition(for id: String) -> ExerciseDefinition? { byID[id] }

    /// Use the selected split day, including custom lifts and groups with no planned lifts.
    /// Broader day names also cover older splits that omitted glutes or forearms.
    public static func browseMuscles(title: String, configured: [MuscleGroup],
                                     planned: [ExerciseDefinition]) -> [MuscleGroup] {
        var groups = Set(configured)
        groups.formUnion(planned.map(\.muscle))
        let words = Set(title.lowercased().split { !$0.isLetter }.map(String.init))
        func includes(_ region: String) -> Bool {
            words.contains(region + "s") || words == [region] || (words.contains(region) && words.contains("day"))
        }
        if includes("leg") || words == ["lower"] || words.isSuperset(of: ["lower", "body"]) {
            groups.formUnion([.quads, .hamstrings, .glutes, .calves])
        }
        if includes("arm") {
            groups.formUnion([.biceps, .triceps, .forearms])
        }
        return MuscleGroup.allCases.filter(groups.contains)
    }

    public static func exercises(for muscle: MuscleGroup) -> [ExerciseDefinition] {
        all.filter { $0.muscle == muscle }
    }
}
