import Foundation

/// How much weight can actually be added to an exercise in one go, so the steppers, the crown and the suggested
/// weight only offer loads you can put on.
///
/// - Barbell and EZ-bar: the smallest plate (2.5 kg) goes on both sides, so 5 kg.
/// - Machines and cables (leg extension, leg press, lat pulldown, flyes): 5 kg stack plates.
/// - Dumbbells and kettlebells: the rack goes up 2.5 kg at a time (2.5, 5, 7.5 …).
/// - Seated calf raise: one loading peg, so a single 2.5 kg plate.
/// - Abs (cable crunch, weighted moves) and added bodyweight: 2.5 kg.
/// - Bands: 1 kg.
/// Pounds use the gym-standard equivalents (10, 5, 2).
public enum WeightSteps {
    /// Exercises that load differently from their equipment's usual step, in kilograms.
    static let overridesKg: [String: Double] = [
        "seated-calf-raise": 2.5,
    ]

    public static func step(for exercise: ExerciseDefinition?, unit: WeightUnit) -> Double {
        guard let exercise else { return unit == .kg ? 2.5 : 5 }
        let kg = overridesKg[exercise.id] ?? (exercise.muscle == .abs ? 2.5 : kilograms(for: exercise.equipment))
        guard unit == .lb else { return kg }
        switch kg {
        case 5: return 10
        case 2.5: return 5
        default: return 2
        }
    }

    static func kilograms(for equipment: Equipment) -> Double {
        switch equipment {
        case .barbell, .ezBar, .machine, .cable: 5
        case .dumbbell, .kettlebell, .bodyweight: 2.5
        case .band: 1
        }
    }

    /// The nearest load that can be made with this step (never below zero).
    public static func snap(_ weight: Double, step: Double) -> Double {
        guard step > 0 else { return weight }
        return max(0, (weight / step).rounded() * step)
    }
}

public extension ExerciseDefinition {
    func weightStep(in unit: WeightUnit) -> Double { WeightSteps.step(for: self, unit: unit) }
}
