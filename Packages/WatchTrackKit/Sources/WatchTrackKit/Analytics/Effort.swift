import Foundation

/// The "grind" score: how hard a set was, from 0 (easy) to 100 (fought for every rep).
///
/// It blends what the heart did with what the arm did:
/// - **Heart load** – peak heart rate as a share of heart-rate reserve (Karvonen).
/// - **Heart rise** – how far the heart climbed during the set.
/// - **Slowdown** – the last reps against the *fastest* of the first three. Reps get slower as you near
///   failure; velocity-based training measures the same thing as velocity loss from the best rep
///   (González-Badillo et al. 2017). The first rep is often slow (unracking, settling), so it isn't the baseline.
/// - **Range loss** – the last reps moving less than the first ones (half reps).
/// - **Shake** – high-frequency tremor in the last reps against the first ones.
///
/// Any signal that is missing (e.g. a stationary machine exercise with no rep data) is left out
/// and the other weights are rescaled, so the score stays on the same 0–100 scale.
///
/// When the lifter rates the set themselves (1–10), that rating is half the score: research on velocity loss
/// finds individual differences are large, so the lifter's own sense of reps left is worth as much as the sensors.
public enum Effort {
    public struct Breakdown: Hashable, Sendable {
        public var heartLoad: Double?
        public var heartRise: Double?
        public var slowdown: Double?
        public var rangeLoss: Double?
        public var shake: Double?
        /// The lifter's own rating mapped to 0–1 (5 or less → 0, 10 → 1).
        public var felt: Double?
        public var grind: Double?
    }

    static let weights = (heartLoad: 0.30, heartRise: 0.10, slowdown: 0.30, rangeLoss: 0.15, shake: 0.15)

    public static func breakdown(metrics: SetMetrics, profile: AthleteProfile, feltEffort: Int? = nil) -> Breakdown {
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
            let ratio = tailRatio(metrics.repDurations, baseline: .fastest)
            // 0 % slower → 0, 60 % slower → 1.
            b.slowdown = clamp01((ratio - 1) / 0.6)
        }
        if metrics.repAmplitudes.count >= 4 {
            let ratio = tailRatio(metrics.repAmplitudes, baseline: .median)
            // Losing 40 % of range → 1.
            b.rangeLoss = clamp01((1 - ratio) / 0.4)
        }
        if metrics.repTremor.count >= 4 {
            let ratio = tailRatio(metrics.repTremor, baseline: .median)
            // Shake rising 150 % → 1.
            b.shake = clamp01((ratio - 1) / 1.5)
        }

        let parts: [(Double?, Double)] = [
            (b.heartLoad, weights.heartLoad), (b.heartRise, weights.heartRise), (b.slowdown, weights.slowdown),
            (b.rangeLoss, weights.rangeLoss), (b.shake, weights.shake),
        ]
        let present = parts.compactMap { value, weight in value.map { ($0, weight) } }
        let totalWeight = present.reduce(0) { $0 + $1.1 }
        let sensed = totalWeight > 0 ? present.reduce(0) { $0 + $1.0 * $1.1 } / totalWeight : nil
        if let feltEffort, (1...10).contains(feltEffort) {
            b.felt = clamp01(Double(feltEffort - 5) / 5)
        }
        switch (sensed, b.felt) {
        case let (s?, f?): b.grind = ((s + f) / 2 * 100).rounded()
        case let (s?, nil): b.grind = (s * 100).rounded()
        case let (nil, f?): b.grind = (f * 100).rounded()
        case (nil, nil): b.grind = nil
        }
        return b
    }

    public static func grind(metrics: SetMetrics, profile: AthleteProfile, feltEffort: Int? = nil) -> Double? {
        breakdown(metrics: metrics, profile: profile, feltEffort: feltEffort).grind
    }

    enum Baseline { case fastest, median }

    /// Mean of the last two values against a baseline from the first three: the smallest (for durations,
    /// i.e. the fastest rep) or the median (for range and shake, so one odd early rep doesn't skew it).
    static func tailRatio(_ values: [Double], baseline: Baseline) -> Double {
        let head = Array(values.prefix(3)).sorted()
        let base = baseline == .fastest ? head[0] : head[head.count / 2]
        let tail = (values[values.count - 1] + values[values.count - 2]) / 2
        return base > 0 ? tail / base : 1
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
