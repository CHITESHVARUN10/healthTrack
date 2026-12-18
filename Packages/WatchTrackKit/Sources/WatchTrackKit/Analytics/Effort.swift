import Foundation

/// The "grind" score: how hard a set was, from 0 (easy) to 100 (fought for every rep).
///
/// It blends what the heart did with what the arm did:
/// - **Heart load** – peak heart rate as a share of heart-rate reserve (Karvonen).
/// - **Heart rise** – how far the heart climbed during the set.
/// - **Slowdown** – the last reps against the first reps. Reps get slower as you near failure;
///   this is the same idea velocity-based-training coaches use, measured from the wrist.
/// - **Range loss** – the last reps moving less than the first ones (half reps).
/// - **Shake** – high-frequency tremor in the last reps against the first ones.
///
/// Any signal that is missing (e.g. a stationary machine exercise with no rep data) is left out
/// and the other weights are rescaled, so the score stays on the same 0–100 scale.
public enum Effort {
    public struct Breakdown: Hashable, Sendable {
        public var heartLoad: Double?
        public var heartRise: Double?
        public var slowdown: Double?
        public var rangeLoss: Double?
        public var shake: Double?
        public var grind: Double?
    }

    static let weights = (heartLoad: 0.30, heartRise: 0.10, slowdown: 0.30, rangeLoss: 0.15, shake: 0.15)

    public static func breakdown(metrics: SetMetrics, profile: AthleteProfile) -> Breakdown {
        var b = Breakdown()
        let rest = profile.restingHeartRate
        let reserve = max(profile.maxHeartRate() - rest, 40)

        if let peak = metrics.heartRatePeak {
            b.heartLoad = clamp01((peak - rest) / reserve)
            if let start = metrics.heartRateAtStart {
                // A 25 %-of-reserve climb inside one set is about as steep as lifting gets.
                b.heartRise = clamp01((peak - start) / (reserve * 0.25))
            }
        }

        if metrics.repDurations.count >= 4 {
            let ratio = edgeRatio(metrics.repDurations)
            // 0 % slower → 0, 60 % slower → 1.
            b.slowdown = clamp01((ratio - 1) / 0.6)
        }
        if metrics.repAmplitudes.count >= 4 {
            let ratio = edgeRatio(metrics.repAmplitudes)
            // Losing 40 % of range → 1.
            b.rangeLoss = clamp01((1 - ratio) / 0.4)
        }
        if metrics.repTremor.count >= 4 {
            let ratio = edgeRatio(metrics.repTremor)
            // Shake rising 150 % → 1.
            b.shake = clamp01((ratio - 1) / 1.5)
        }

        let parts: [(Double?, Double)] = [
            (b.heartLoad, weights.heartLoad), (b.heartRise, weights.heartRise), (b.slowdown, weights.slowdown),
            (b.rangeLoss, weights.rangeLoss), (b.shake, weights.shake),
        ]
        let present = parts.compactMap { value, weight in value.map { ($0, weight) } }
        let totalWeight = present.reduce(0) { $0 + $1.1 }
        if totalWeight > 0 {
            b.grind = (present.reduce(0) { $0 + $1.0 * $1.1 } / totalWeight * 100).rounded()
        }
        return b
    }

    public static func grind(metrics: SetMetrics, profile: AthleteProfile) -> Double? {
        breakdown(metrics: metrics, profile: profile).grind
    }

    /// Mean of the last two values divided by the mean of the first two.
    static func edgeRatio(_ values: [Double]) -> Double {
        let head = (values[0] + values[1]) / 2
        let tail = (values[values.count - 1] + values[values.count - 2]) / 2
        return head > 0 ? tail / head : 1
    }

    static func clamp01(_ x: Double) -> Double { min(max(x, 0), 1) }
}

public enum Strength {
    /// Estimated one-rep max (Epley). Unreliable past ~12 reps, so reps are capped there.
    public static func estimatedOneRepMax(weight: Double, reps: Int) -> Double {
        guard reps > 0, weight > 0 else { return 0 }
        if reps == 1 { return weight }
        return weight * (1 + Double(min(reps, 12)) / 30)
    }
}
