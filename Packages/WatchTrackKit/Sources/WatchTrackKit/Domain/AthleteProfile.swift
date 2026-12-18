import Foundation

/// The few personal numbers the effort maths needs. Stored in UserDefaults on both devices and synced.
public struct AthleteProfile: Codable, Hashable, Sendable {
    public var birthYear: Int?
    /// Resting heart rate. Read from HealthKit when available, otherwise entered.
    public var restingHeartRate: Double
    /// Manual override for max heart rate. When nil it is estimated from age.
    public var maxHeartRateOverride: Double?
    public var unit: WeightUnit
    /// Seconds of rest the timer counts down after each set.
    public var defaultRestSeconds: Int
    public var updatedAt: Date

    public init(birthYear: Int? = nil, restingHeartRate: Double = 62, maxHeartRateOverride: Double? = nil,
                unit: WeightUnit = .kg, defaultRestSeconds: Int = 90, updatedAt: Date = .distantPast) {
        self.birthYear = birthYear
        self.restingHeartRate = restingHeartRate
        self.maxHeartRateOverride = maxHeartRateOverride
        self.unit = unit
        self.defaultRestSeconds = defaultRestSeconds
        self.updatedAt = updatedAt
    }

    /// Tanaka estimate (208 − 0.7 × age), falling back to 190 when age is unknown.
    public func maxHeartRate(now: Date = .now) -> Double {
        if let maxHeartRateOverride { return maxHeartRateOverride }
        guard let birthYear else { return 190 }
        let age = Double(Calendar.current.component(.year, from: now) - birthYear)
        return 208 - 0.7 * age
    }

    private static let key = "athleteProfile.v1"

    public static func load(from defaults: UserDefaults = .standard) -> AthleteProfile {
        guard let data = defaults.data(forKey: key),
              let profile = try? JSONDecoder().decode(AthleteProfile.self, from: data) else { return AthleteProfile() }
        return profile
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}
