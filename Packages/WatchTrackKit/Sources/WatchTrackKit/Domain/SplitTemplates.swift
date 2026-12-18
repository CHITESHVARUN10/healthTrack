import Foundation

/// A day in a split template before it is saved.
public struct SplitDayDraft: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var title: String
    public var muscles: [MuscleGroup]
    public var exerciseIDs: [String]
    public var isRest: Bool

    public init(id: UUID = UUID(), title: String, muscles: [MuscleGroup], exerciseIDs: [String] = [], isRest: Bool = false) {
        self.id = id
        self.title = title
        self.muscles = muscles
        self.exerciseIDs = exerciseIDs
        self.isRest = isRest
    }
}

public enum SplitTemplates {
    /// A starting point for each split kind. The lifter edits it in setup.
    public static func days(for kind: SplitKind) -> [SplitDayDraft] {
        switch kind {
        case .broSplit:
            // The arms / chest+back / legs+abs rotation, run twice a week.
            return [
                .init(title: "Arms", muscles: [.biceps, .triceps, .shoulders],
                      exerciseIDs: ["barbell-curl", "hammer-curl", "tricep-pushdown", "overhead-extension", "single-arm-extension", "lateral-raise"]),
                .init(title: "Chest & back", muscles: [.chest, .back],
                      exerciseIDs: ["bench-press", "incline-dumbbell-press", "cable-fly", "lat-pulldown", "barbell-row", "seated-cable-row"]),
                .init(title: "Legs & abs", muscles: [.quads, .hamstrings, .calves, .abs],
                      exerciseIDs: ["back-squat", "romanian-deadlift", "leg-press", "leg-curl", "calf-raise", "hanging-leg-raise"]),
            ]
        case .pushPullLegs:
            return [
                .init(title: "Push", muscles: [.chest, .shoulders, .triceps],
                      exerciseIDs: ["bench-press", "overhead-press", "incline-dumbbell-press", "lateral-raise", "tricep-pushdown"]),
                .init(title: "Pull", muscles: [.back, .biceps],
                      exerciseIDs: ["pull-up", "barbell-row", "lat-pulldown", "face-pull", "barbell-curl", "hammer-curl"]),
                .init(title: "Legs", muscles: [.quads, .hamstrings, .glutes, .calves],
                      exerciseIDs: ["back-squat", "romanian-deadlift", "leg-press", "leg-curl", "calf-raise"]),
            ]
        case .upperLower:
            return [
                .init(title: "Upper", muscles: [.chest, .back, .shoulders, .biceps, .triceps],
                      exerciseIDs: ["bench-press", "barbell-row", "overhead-press", "lat-pulldown", "barbell-curl", "tricep-pushdown"]),
                .init(title: "Lower", muscles: [.quads, .hamstrings, .glutes, .calves, .abs],
                      exerciseIDs: ["back-squat", "romanian-deadlift", "bulgarian-split-squat", "leg-curl", "calf-raise", "cable-crunch"]),
            ]
        case .fullBody:
            return [
                .init(title: "Full body A", muscles: [.quads, .chest, .back, .shoulders],
                      exerciseIDs: ["back-squat", "bench-press", "barbell-row", "lateral-raise"]),
                .init(title: "Full body B", muscles: [.hamstrings, .shoulders, .back, .biceps, .triceps],
                      exerciseIDs: ["deadlift", "overhead-press", "pull-up", "hammer-curl", "tricep-pushdown"]),
            ]
        case .custom:
            return [.init(title: "Day 1", muscles: [])]
        }
    }
}
