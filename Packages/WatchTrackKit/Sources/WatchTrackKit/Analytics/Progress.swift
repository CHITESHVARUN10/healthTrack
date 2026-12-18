import Foundation

/// One session's worth of numbers for a single exercise.
public struct ExercisePoint: Hashable, Sendable, Identifiable {
    public var id: UUID { sessionID }
    public var sessionID: UUID
    public var date: Date
    public var setCount: Int
    public var totalReps: Int
    /// Heaviest weight lifted, in the profile unit.
    public var topWeight: Double
    /// Best estimated 1RM of any set.
    public var bestE1RM: Double
    /// Σ weight × reps.
    public var volume: Double
    public var averageGrind: Double?
    public var averageRecovery60: Double?
    /// Average seconds per rep across all sets.
    public var averageRepSeconds: Double?
}

/// A compact verdict for one exercise over a window, compared with the window before it.
public struct ExerciseVerdict: Hashable, Sendable {
    public enum Trend: String, Sendable { case up, flat, down, unknown }

    public var exerciseID: String
    public var exerciseName: String
    public var sessions: Int
    /// % change in best estimated 1RM.
    public var strengthChange: Double?
    /// Grind points at matched weights. Negative = the same weights feel easier = endurance up.
    public var grindChangeAtMatchedWeight: Double?
    /// Change in bpm recovered in the 60 s after a set. Positive = recovering faster.
    public var recoveryChange: Double?
    /// % change in total volume.
    public var volumeChange: Double?

    public var strength: Trend { Self.trend(strengthChange, threshold: 2) }
    /// "Up" means less struggle at the same load.
    public var endurance: Trend {
        guard let g = grindChangeAtMatchedWeight else { return .unknown }
        return g <= -3 ? .up : (g >= 3 ? .down : .flat)
    }
    public var recovery: Trend { Self.trend(recoveryChange, threshold: 2) }

    static func trend(_ value: Double?, threshold: Double) -> Trend {
        guard let value else { return .unknown }
        return value >= threshold ? .up : (value <= -threshold ? .down : .flat)
    }

    /// Plain sentences for the UI.
    public var sentences: [String] {
        var out: [String] = []
        if let s = strengthChange {
            out.append(abs(s) < 2 ? "Strength held steady." :
                        String(format: "Estimated max %@ %.0f%%.", s > 0 ? "up" : "down", abs(s)))
        }
        if let g = grindChangeAtMatchedWeight {
            if g <= -3 { out.append(String(format: "Same weights, %.0f points less grind. Endurance is up.", abs(g))) }
            else if g >= 3 { out.append(String(format: "Same weights felt %.0f points harder. Check sleep and recovery.", g)) }
            else { out.append("Effort at the same weights is unchanged.") }
        }
        if let r = recoveryChange, abs(r) >= 2 {
            out.append(String(format: "Heart rate settles %.0f bpm %@ after a set.", abs(r), r > 0 ? "faster" : "slower"))
        }
        return out
    }
}

public enum ProgressAnalytics {
    /// Collapses sessions into one point per session for the given exercise, oldest first.
    public static func points(for exerciseID: String, in sessions: [SessionRecord], unit: WeightUnit) -> [ExercisePoint] {
        sessions.sorted { $0.startedAt < $1.startedAt }.compactMap { session in
            let sets = session.entries.filter { $0.exerciseID == exerciseID }.flatMap(\.sets)
            guard !sets.isEmpty else { return nil }
            let weights = sets.map { $0.unit.convert($0.weight, to: unit) }
            let grinds = sets.compactMap { $0.metrics?.grind }
            let recoveries = sets.compactMap { $0.metrics?.heartRateRecovery60 }
            let repSeconds = sets.flatMap { $0.metrics?.repDurations ?? [] }
            return ExercisePoint(
                sessionID: session.id,
                date: session.startedAt,
                setCount: sets.count,
                totalReps: sets.reduce(0) { $0 + $1.reps },
                topWeight: weights.max() ?? 0,
                bestE1RM: zip(sets, weights).map { Strength.estimatedOneRepMax(weight: $1, reps: $0.reps) }.max() ?? 0,
                volume: zip(sets, weights).reduce(0) { $0 + $1.1 * Double($1.0.reps) },
                averageGrind: mean(grinds),
                averageRecovery60: mean(recoveries),
                averageRepSeconds: mean(repSeconds)
            )
        }
    }

    /// Compares `[end - window, end)` against the window before it.
    public static func verdict(for exerciseID: String, in sessions: [SessionRecord], unit: WeightUnit,
                               window: TimeInterval = 30 * 86_400, end: Date = .now) -> ExerciseVerdict {
        let name = sessions.lazy.flatMap(\.entries).first { $0.exerciseID == exerciseID }?.exerciseName ?? exerciseID
        let currentStart = end.addingTimeInterval(-window)
        let previousStart = currentStart.addingTimeInterval(-window)
        let current = sessions.filter { $0.startedAt >= currentStart && $0.startedAt < end }
        let previous = sessions.filter { $0.startedAt >= previousStart && $0.startedAt < currentStart }
        let cur = points(for: exerciseID, in: current, unit: unit)
        let prev = points(for: exerciseID, in: previous, unit: unit)

        var v = ExerciseVerdict(exerciseID: exerciseID, exerciseName: name, sessions: cur.count)
        if let a = prev.map(\.bestE1RM).max(), let b = cur.map(\.bestE1RM).max(), a > 0 {
            v.strengthChange = (b - a) / a * 100
        }
        let prevVolume = prev.reduce(0) { $0 + $1.volume }, curVolume = cur.reduce(0) { $0 + $1.volume }
        if prevVolume > 0, !cur.isEmpty { v.volumeChange = (curVolume - prevVolume) / prevVolume * 100 }
        if let a = mean(prev.compactMap(\.averageRecovery60)), let b = mean(cur.compactMap(\.averageRecovery60)) {
            v.recoveryChange = b - a
        }
        v.grindChangeAtMatchedWeight = matchedGrindChange(exerciseID: exerciseID, previous: previous, current: current, unit: unit)
        return v
    }

    /// Average grind difference for sets done at the same weight (± one plate step) and similar reps in both windows.
    static func matchedGrindChange(exerciseID: String, previous: [SessionRecord], current: [SessionRecord], unit: WeightUnit) -> Double? {
        func buckets(_ sessions: [SessionRecord]) -> [Int: [Double]] {
            var out: [Int: [Double]] = [:]
            for set in sessions.flatMap(\.entries).filter({ $0.exerciseID == exerciseID }).flatMap(\.sets) {
                guard let grind = set.metrics?.grind else { continue }
                let w = set.unit.convert(set.weight, to: unit)
                // Normalise grind per rep so 8 reps vs 10 reps at the same weight still compare fairly.
                let perRep = grind / Double(max(set.reps, 1)) * 10
                out[Int((w / (unit.step * 2)).rounded()), default: []].append(perRep)
            }
            return out
        }
        let a = buckets(previous), b = buckets(current)
        let diffs = Set(a.keys).intersection(b.keys).compactMap { key -> Double? in
            guard let x = mean(a[key] ?? []), let y = mean(b[key] ?? []) else { return nil }
            return y - x
        }
        return mean(diffs)
    }

    static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}

public enum SplitScheduler {
    /// Which day of the split comes next, given the index of the last completed day for this split.
    /// Returns nil when a non-cycling split has run out of days.
    public static func nextDayIndex(dayCount: Int, cycles: Bool, lastCompletedIndex: Int?) -> Int? {
        guard dayCount > 0 else { return nil }
        guard let last = lastCompletedIndex else { return 0 }
        let next = last + 1
        if next < dayCount { return next }
        return cycles ? 0 : nil
    }
}
