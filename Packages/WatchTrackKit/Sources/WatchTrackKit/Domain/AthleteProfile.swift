import Foundation

/// The few personal numbers the effort maths needs. Stored in UserDefaults on both devices and synced.
public struct AthleteProfile: Codable, Hashable, Sendable {
    public var birthYear: Int?
    /// Resting heart rate. Read from HealthKit when available, otherwise entered.
    public var restingHeartRate: Double
    /// Manual override for max heart rate. When nil it is estimated from age.
    public var maxHeartRateOverride: Double?
    public var unit: WeightUnit
    /// Unit for tape measurements.
    public var lengthUnit: LengthUnit
    /// Seconds of rest the timer counts down after each set.
    public var defaultRestSeconds: Int
    /// Days between weigh-in reminders (7 = weekly, 14 = every two weeks).
    public var weighInIntervalDays: Int
    /// Hour of the day (0–23) the weigh-in reminder appears.
    public var checkInHour: Int
    /// Highest heart rate actually seen in Health recently (a robust daily peak, not a single spike).
    /// Used when it is above the age estimate, which is off by ±10 bpm for many people.
    public var observedMaxHeartRate: Double?
    /// Visual theme, shared by phone, watch and Live Activity.
    public var theme: AppTheme
    public var updatedAt: Date

    public init(birthYear: Int? = nil, restingHeartRate: Double = 62, maxHeartRateOverride: Double? = nil,
                unit: WeightUnit = .kg, defaultRestSeconds: Int = 90, weighInIntervalDays: Int = 7, checkInHour: Int = 8,
                theme: AppTheme = .imprint, lengthUnit: LengthUnit = .cm, updatedAt: Date = .distantPast) {
        self.birthYear = birthYear
        self.restingHeartRate = restingHeartRate
        self.maxHeartRateOverride = maxHeartRateOverride
        self.unit = unit
        self.defaultRestSeconds = defaultRestSeconds
        self.weighInIntervalDays = weighInIntervalDays
        self.checkInHour = checkInHour
        self.theme = theme
        self.lengthUnit = lengthUnit
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case birthYear, restingHeartRate, maxHeartRateOverride, unit, defaultRestSeconds, weighInIntervalDays, checkInHour, theme, lengthUnit, observedMaxHeartRate, updatedAt
    }

    /// Tolerates profiles saved by older versions that lack newer fields.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AthleteProfile()
        birthYear = try c.decodeIfPresent(Int.self, forKey: .birthYear)
        restingHeartRate = try c.decodeIfPresent(Double.self, forKey: .restingHeartRate) ?? d.restingHeartRate
        maxHeartRateOverride = try c.decodeIfPresent(Double.self, forKey: .maxHeartRateOverride)
        unit = try c.decodeIfPresent(WeightUnit.self, forKey: .unit) ?? d.unit
        defaultRestSeconds = try c.decodeIfPresent(Int.self, forKey: .defaultRestSeconds) ?? d.defaultRestSeconds
        weighInIntervalDays = try c.decodeIfPresent(Int.self, forKey: .weighInIntervalDays) ?? d.weighInIntervalDays
        checkInHour = try c.decodeIfPresent(Int.self, forKey: .checkInHour) ?? d.checkInHour
        theme = (try? c.decodeIfPresent(AppTheme.self, forKey: .theme)) ?? d.theme
        lengthUnit = (try? c.decodeIfPresent(LengthUnit.self, forKey: .lengthUnit)) ?? d.lengthUnit
        observedMaxHeartRate = try? c.decodeIfPresent(Double.self, forKey: .observedMaxHeartRate)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? d.updatedAt
    }

    /// The manual value if set; otherwise the Tanaka estimate (208 − 0.7 × age, or 190 when age is unknown),
    /// raised to the highest rate actually seen when that is higher. A heart that has really reached 196 has a
    /// maximum of at least 196, whatever the formula says.
    public func maxHeartRate(now: Date = .now) -> Double {
        if let maxHeartRateOverride { return maxHeartRateOverride }
        var estimate = 190.0
        if let birthYear {
            estimate = 208 - 0.7 * Double(Calendar.current.component(.year, from: now) - birthYear)
        }
        if let seen = observedMaxHeartRate, (140...225).contains(seen) { return max(estimate, seen) }
        return estimate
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
