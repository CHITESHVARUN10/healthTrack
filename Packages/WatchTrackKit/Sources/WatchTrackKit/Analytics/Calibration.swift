import Foundation
import SwiftData

/// Learns the lifter's usual correction to the watch's rep count for one exercise.
///
/// If the lifter keeps changing 9 to 10 on lat pulldowns (the watch misses the first rep, say), the next
/// set should start at the right number. Only a consistent habit counts: at least three recent sets, most
/// of them corrected the same way. One-off corrections (a dropped rep, a mistap) change nothing.
public enum RepCalibration {
    /// When this device first ran the current way of counting. Corrections to an older one say nothing about it:
    /// they would add reps the watch no longer misses. Bump the number when `RepDetector`'s rules change.
    public static var trustedSince: Date {
        let key = "repCounting.since.v3"
        if let since = UserDefaults.standard.object(forKey: key) as? Date { return since }
        let now = Date.now
        UserDefaults.standard.set(now, forKey: key)
        return now
    }

    /// - Parameter pairs: (detected, logged) for recent sets of one exercise, newest first.
    /// - Returns: reps to add to the detected count (0 when there is no clear habit).
    public static func offset(_ pairs: [(detected: Int, logged: Int)]) -> Int {
        let recent = pairs.prefix(6).filter { $0.detected > 0 }
        guard recent.count >= 3 else { return 0 }
        let diffs = recent.map { $0.logged - $0.detected }.sorted()
        let median = diffs[diffs.count / 2]
        guard median != 0, abs(median) <= 3 else { return 0 }
        let agreeing = diffs.filter { $0 == median }.count
        return Double(agreeing) / Double(diffs.count) >= 0.6 ? median : 0
    }
}

/// Learns how far the watch's treadmill distance is from the console's, per mode.
///
/// Indoors the watch estimates distance from arm swing and stride, which Apple calibrates during outdoor
/// GPS walks and runs. Every console reading the lifter enters is a free calibration point: the median
/// ratio of recent ones corrects the next estimate.
public enum TreadmillCalibration {
    /// - Parameter pairs: (measured by watch, reported by console) in metres, newest first.
    /// - Returns: the factor to multiply the watch's distance by, or nil with fewer than two usable sessions.
    public static func factor(_ pairs: [(measured: Double, reported: Double)]) -> Double? {
        let ratios = pairs.prefix(5)
            .filter { $0.measured > 200 && $0.reported > 200 }
            .map { $0.reported / $0.measured }
            .filter { (0.6...1.6).contains($0) }
            .sorted()
        guard ratios.count >= 2 else { return nil }
        return ratios.count % 2 == 1 ? ratios[ratios.count / 2] : (ratios[ratios.count / 2 - 1] + ratios[ratios.count / 2]) / 2
    }
}

public extension TrainingQueries {
    /// (detected, logged) for the most recent sets of an exercise where the watch counted reps, newest first.
    /// Only sets since `since`, if given.
    func repCorrections(exerciseID: String, since: Date = .distantPast, limit: Int = 8) -> [(detected: Int, logged: Int)] {
        var counted: [SetLog] = []
        visitEntries(of: exerciseID) { entry, session in
            counted += entry.sets.filter { $0.detectedReps != nil && $0.endReason != .loggedOnly && $0.startedAt >= since }
            return counted.count < limit && session.startedAt >= since.addingTimeInterval(-86_400)
        }
        return counted
            .sorted { $0.startedAt > $1.startedAt }
            .prefix(limit)
            .map { ($0.detectedReps ?? 0, $0.reps) }
    }

    /// The learned treadmill factor for a mode, from sessions where the console distance was entered.
    func treadmillFactor(for mode: CardioMode) -> Double? {
        let raw = mode.rawValue
        var d = FetchDescriptor<CardioSession>(predicate: #Predicate { $0.modeRaw == raw && $0.reportedDistanceMeters != nil },
                                               sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 5
        let rows = (try? context.fetch(d)) ?? []
        return TreadmillCalibration.factor(rows.map { ($0.distanceMeters, $0.reportedDistanceMeters ?? 0) })
    }
}

/// Smooths noisy GPS fixes before distance is added up.
///
/// Raw fix-to-fix distances add every bit of position noise as if it were movement, so a slow walk in a city
/// measures long. This is the usual one-state Kalman filter for latitude and longitude: each fix is trusted in
/// proportion to its reported accuracy, and uncertainty grows with time at roughly running speed.
public struct LocationSmoother: Sendable {
    /// Metres per second the position may drift between fixes (process noise).
    public var drift: Double
    private var lat = 0.0
    private var lon = 0.0
    private var variance = -1.0
    private var time: Double = 0

    public init(drift: Double = 3) { self.drift = drift }

    public mutating func reset() { variance = -1 }

    /// Adds a fix and returns the smoothed position.
    public mutating func add(lat newLat: Double, lon newLon: Double, accuracy: Double, time newTime: Double) -> (lat: Double, lon: Double) {
        let accuracy = max(accuracy, 1)
        if variance < 0 {
            lat = newLat; lon = newLon; variance = accuracy * accuracy; time = newTime
            return (lat, lon)
        }
        let dt = max(newTime - time, 0)
        if dt > 0 { variance += dt * drift * drift; time = newTime }
        let gain = variance / (variance + accuracy * accuracy)
        lat += gain * (newLat - lat)
        lon += gain * (newLon - lon)
        variance *= 1 - gain
        return (lat, lon)
    }
}
